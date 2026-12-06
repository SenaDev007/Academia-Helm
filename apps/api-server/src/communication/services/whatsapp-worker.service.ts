/**
 * ============================================================================
 * WHATSAPP WORKER — File d'attente, débit et gouverneur (CDC YEHI OR Tech §5.5)
 * ============================================================================
 *
 * Draine les messages QUEUED du service Cloud avec :
 *   - débit global : WHATSAPP_RATE_LIMIT_PER_SECOND messages/s (défaut 20, CDC §15.1)
 *     contre la limite Meta de 80 msg/s par numéro (§2.6.2) ;
 *   - espacement par destinataire : WHATSAPP_PAIR_DELAY_SECONDS (défaut 6 s,
 *     erreur Meta 131056 sinon — §2.6.3, §15.8.5) sur le numéro partagé
 *     (toutes écoles confondues, un seul numéro émetteur) ;
 *   - fenêtre d'envoi des messages non urgents : 07 h – 20 h heure locale de
 *     l'école (WHATSAPP_SEND_WINDOW_START/END, fuseau du pays — §15.1, §17.3) ;
 *   - gouverneur de limite de messagerie Meta : compte les destinataires
 *     distincts sur une fenêtre glissante de 24 h pour le numéro (§5) ;
 *     à 90 % de la limite, les envois non urgents sont reportés au lendemain ;
 *     répartition équitable : aucune école ne consomme plus de 40 % de la
 *     limite restante en une journée (§5) ;
 *   - un seul envoi par événement : jamais deux messages identiques au même
 *     parent (§15.8.3).
 *
 * Le claim atomique (UPDATE … WHERE status='QUEUED' RETURNING) garantit qu'un
 * message est envoyé par un seul worker, même avec plusieurs instances.
 * ============================================================================
 */

import { Injectable, Logger, OnModuleInit, OnModuleDestroy } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { PrismaService } from '../../database/prisma.service';
import { WhatsAppCloudService, WA_STATUS } from './whatsapp-cloud.service';
import { WhatsappPhoneService } from './whatsapp-phone.service';

/**Fuseaux par défaut par code ISO si la table countries n'a pas de timezone (CDC §17.3). */
const DEFAULT_TIMEZONES: Record<string, string> = {
  BJ: 'Africa/Porto-Novo', NE: 'Africa/Porto-Novo', // UTC+1
  CI: 'Africa/Abidjan', BF: 'Africa/Abidjan', ML: 'Africa/Bamako', SN: 'Africa/Dakar', TG: 'Africa/Lome', // UTC+0
};

@Injectable()
export class WhatsAppWorkerService implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger(WhatsAppWorkerService.name);
  private timer: NodeJS.Timeout | null = null;
  private running = false;

  constructor(
    private readonly prisma: PrismaService,
    private readonly config: ConfigService,
    private readonly cloud: WhatsAppCloudService,
    private readonly phone: WhatsappPhoneService,
  ) {}

  onModuleInit(): void {
    // Drain toutes les 2 s — léger, indexé sur (status, createdAt).
    const intervalMs = Number(this.config.get<string>('WHATSAPP_WORKER_INTERVAL_MS', '2000'));
    this.timer = setInterval(() => {
      this.drain().catch((e) => this.logger.warn(`drain : ${e?.message}`));
    }, intervalMs);
    this.logger.log(`WhatsApp worker démarré (mode ${this.cloud.mode}, drain ${intervalMs} ms)`);
  }

  onModuleDestroy(): void {
    if (this.timer) clearInterval(this.timer);
  }

  private get ratePerSecond(): number {
    return Math.max(1, Number(this.config.get<string>('WHATSAPP_RATE_LIMIT_PER_SECOND', '20')));
  }

  private get pairDelaySeconds(): number {
    return Math.max(0, Number(this.config.get<string>('WHATSAPP_PAIR_DELAY_SECONDS', '6')));
  }

  private get metaDailyLimit(): number {
    return Math.max(1, Number(this.config.get<string>('WHATSAPP_META_DAILY_LIMIT', '250')));
  }

  private get windowStart(): string {
    return this.config.get<string>('WHATSAPP_SEND_WINDOW_START', '07:00');
  }

  private get windowEnd(): string {
    return this.config.get<string>('WHATSAPP_SEND_WINDOW_END', '20:00');
  }

  async drain(): Promise<void> {
    if (this.running) return;
    this.running = true;
    try {
      // Débit global de ce tick : ratePerSecond / (intervalle réel en s) ≈ 1 tick = 2 s.
      const maxPerTick = Math.max(1, Math.floor(this.ratePerSecond / 2));
      const candidates = await this.prisma.whatsappLog.findMany({
        where: { status: WA_STATUS.QUEUED, provider: 'meta-cloud' },
        orderBy: { createdAt: 'asc' },
        take: maxPerTick,
        select: {
          id: true, tenantId: true, recipient: true, urgent: true, retryCount: true, createdAt: true,
        },
      });
      for (const msg of candidates) {
        const decision = await this.shouldSendNow(msg.tenantId, msg.recipient, msg.urgent);
        if (!decision.ok) {
          continue; // reporté : fenêtre, gouverneur ou espacement
        }
        const result = await this.cloud.callMeta(msg.id);
        if (!result.ok && result.error?.includes('déjà pris')) {
          continue;
        }
        // échecs non récupérables déjà gérés par callMeta (FAILED + libération).
      }
    } finally {
      this.running = false;
    }
  }

  /** Décision d'envoi : fenêtre locale, gouverneur 24 h, espacement par parent. */
  private async shouldSendNow(
    tenantId: string,
    recipientE164: string,
    urgent: boolean,
  ): Promise<{ ok: boolean; reason?: string }> {
    // ── 1. Espacement par destinataire (6 s, toutes écoles — numéro partagé) ──
    if (this.pairDelaySeconds > 0) {
      const since = new Date(Date.now() - this.pairDelaySeconds * 1000);
      const recent = await this.prisma.whatsappLog.findFirst({
        where: {
          recipient: recipientE164,
          status: { in: [WA_STATUS.ACCEPTED, WA_STATUS.SENT, WA_STATUS.DELIVERED, WA_STATUS.READ, WA_STATUS.SENDING] },
          sentAt: { gte: since },
        },
        select: { id: true },
      });
      if (recent) {
        return { ok: false, reason: `espacement ${this.pairDelaySeconds}s par destinataire` };
      }
    }

    // ── 2. Gouverneur de limite de messagerie Meta (fenêtre glissante 24 h) ──
    const limit = this.metaDailyLimit;
    const since24h = new Date(Date.now() - 24 * 3600 * 1000);
    const distinctGlobal = await this.prisma.$queryRawUnsafe<Array<{ n: bigint }>>(
      `SELECT COUNT(DISTINCT "recipient") AS n FROM whatsapp_logs
       WHERE "provider" = 'meta-cloud' AND "sentAt" >= $1 AND "status" IN ('ACCEPTED','SENT','DELIVERED','READ')`,
      since24h,
    );
    const usedGlobal = Number(distinctGlobal?.[0]?.n ?? 0);
    if (usedGlobal >= limit) {
      return { ok: false, reason: 'limite de messagerie Meta atteinte (24 h)' };
    }
    if (usedGlobal >= Math.floor(limit * 0.9) && !urgent) {
      return { ok: false, reason: '90 % de la limite Meta : envois non urgents reportés au lendemain' };
    }
    // Répartition équitable : aucune école > 40 % de la limite restante par jour (CDC §5).
    const remaining = Math.max(1, limit - usedGlobal);
    const perSchoolCap = Math.ceil(remaining * 0.4);
    const distinctSchool = await this.prisma.$queryRawUnsafe<Array<{ n: bigint }>>(
      `SELECT COUNT(DISTINCT "recipient") AS n FROM whatsapp_logs
       WHERE "provider" = 'meta-cloud' AND "tenantId" = $1 AND "sentAt" >= $2
         AND "status" IN ('ACCEPTED','SENT','DELIVERED','READ')`,
      tenantId,
      since24h,
    );
    const usedSchool = Number(distinctSchool?.[0]?.n ?? 0);
    if (usedSchool >= perSchoolCap && !urgent) {
      return { ok: false, reason: 'quotient équitable de l\u2019école atteint (40 % de la limite restante)' };
    }

    // ── 3. Fenêtre d'envoi locale 07 h – 20 h (messages non urgents) ──
    if (!urgent) {
      const timezone = await this.resolveTimezone(tenantId);
      const inWindow = this.isWithinSendWindow(timezone);
      if (!inWindow) {
        return { ok: false, reason: `hors fenêtre d'envoi ${this.windowStart}–${this.windowEnd} (${timezone})` };
      }
    }
    return { ok: true };
  }

  /** Fuseau de l'école : countries.timezone → défaut ISO (CDC §17.3). */
  private async resolveTimezone(tenantId: string): Promise<string> {
    const iso = await this.phone.resolveTenantCountryIso(tenantId);
    try {
      const country = await this.prisma.country.findFirst({
        where: { code: iso },
        select: { timezone: true },
      });
      if (country?.timezone) return country.timezone;
    } catch { /* table absente → défaut */ }
    return DEFAULT_TIMEZONES[iso] ?? 'Africa/Porto-Novo';
  }

  /** 07 h – 20 h heure locale de l'école (bornes incluses côté début, exclusive côté fin). */
  private isWithinSendWindow(timezone: string): boolean {
    const start = this.windowStart;
    const end = this.windowEnd;
    try {
      // Intl construit l'heure locale de l'école sans dépendance externe.
      const parts = new Intl.DateTimeFormat('fr-FR', {
        timeZone: timezone,
        hour: '2-digit',
        minute: '2-digit',
        hour12: false,
      }).format(new Date());
      const [h, m] = parts.split(':').map((x) => parseInt(x, 10));
      const minutes = h * 60 + m;
      const [sh, sm] = start.split(':').map((x) => parseInt(x, 10));
      const [eh, em] = end.split(':').map((x) => parseInt(x, 10));
      const startMin = sh * 60 + sm;
      const endMin = eh * 60 + em;
      return minutes >= startMin && minutes < endMin;
    } catch {
      return true; // fuseau inconnu : ne pas bloquer les envois
    }
  }
}
