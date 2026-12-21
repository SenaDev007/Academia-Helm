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
 *   - fenêtre d'envoi des messages non urgents : ⭐ SUPPRIMÉE PAR DÉFAUT
 *     (directive promoteur 2026-12-21 : « l'envoi doit être instantané »).
 *     Défaut = 00 h – 24 h (24 h/24). WHATSAPP_SEND_WINDOW_START/END restent
 *     disponibles pour réimposer une plage si Meta l'exige un jour ;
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
 *
 * ============================================================================
 * ⭐ AUDIT SOMMEIL NEON (2026-12-20, docs/NEON-COST-AUDIT.md §7) — boucle
 *    événementielle adaptative (ex-setInterval 2 s) :
 *    l'ancien `setInterval(drain, 2 000)` interrogeait whatsapp_logs 43 200
 *    fois/jour MÊME FILE VIDE et maintenait le compute Neon éveillé 24h/24
 *    (autosuspend 5 min jamais atteint) — avec le backend Railway et Neon en
 *    mode « sommeil » activé côté utilisateur. Désormais :
 *      1. ÉVÉNEMENTIEL — chaque enfilage (whatsappLog.create QUEUED) notifie
 *         le worker via WhatsAppQueueSignalService → drain immédiat, latence
 *         d'envoi inchangée (la cadence 2 s ne tourne que pendant une fenêtre
 *         active bornée de 2 min après le dernier enfilage/envoi) ;
 *      2. FENÊTRE D'ENVOI — si tous les candidats attendent l'ouverture de la
 *         fenêtre 07-20 h (nuit), le prochain tick est programmé À L'HEURE
 *         D'OUVERTURE de la fenêtre (aucune requête entre-temps) ; s'il y a
 *         des messages réellement en attente, leur traitement n'est PAS
 *         « pour rien » (usage WhatsApp réel) ;
 *      3. BACKLOG BLOQUÉ (gouverneur/limite Meta) → dégradation à 15 min
 *         pendant 4 essais (~1 h) puis ARRÊT — réarmé par le prochain
 *         enfilage ou le prochain boot ;
 *      4. ⭐ MODE STRICT (§8, même jour) — FILE VIDE + fenêtre active
 *         expirée → ARRÊT COMPLET (aucun timer) : le balayage 6 h (4
 *         réveils Neon/jour SANS AUCUN usage WhatsApp) est SUPPRIMÉ. Le
 *         rattrapage d'une file héritée d'un crash ne se fait qu'au boot
 *         (conteneur réveillé par un utilisateur/déploiement) ou au
 *         prochain enfilage. Exigence promoteur : « tant que l'utilisateur
 *         n'utilise pas WhatsApp, le WhatsApp ne doit rien réveiller ».
 *    Ordre de vérification inversé : la fenêtre d'envoi est testée AVANT
 *    l'espacement et le gouverneur → la nuit, un message non urgent est
 *    écarté sans consommer les requêtes de gouverneur.
 * ============================================================================
 * ⭐ INCIDENT 2026-12-21 — FILE GELÉE (bulletins/reçus bloqués en QUEUED) :
 *    deux défauts conjoints, corrigés ici :
 *      a) PLAFOND ÉQUITABLE AUTO-ÉTRANGLEUR — cap = 40 % de « remaining »
 *         (limite − usage global) : dès que l'école envoie, remaining
 *         rétrécit et le cap rétrécit avec elle → blocage garanti vers
 *         4/14 de la limite (71/250 observés). Le cap est désormais calculé
 *         sur la capacité des AUTRES écoles : limite − usage des autres.
 *      b) ARRÊT DÉFINITIF PENDANT UN BACKLOG — après 4 essais dégradés
 *         (~1 h) le worker s'arrêtait TOTALEMENT alors que des messages
 *         restaient en QUEUED : quand la fenêtre glissante 24 h libère de
 *         la capacité (plus tard dans la journée), PLUS PERSONNE ne consultait
 *         la file → gel jusqu'au boot suivant. Désormais : UN réveil unique
 *         programmé à l'instant où le plafond se libère (envoi le plus ancien
 *         de la fenêtre + 24 h), à l'image du réveil à l'ouverture de la
 *         fenêtre 07-20 h — jamais de balayage périodique.
 *    + la limite Meta est lue dans whatsapp_config (réglable sans
 *      redéploiement, comme prévu par le schéma), cache 5 min.
 * ============================================================================
 * ⭐ INCIDENT 2026-12-21 (BIS) — RÉGRESSION DU FIX 7462da84 :
 *    les getters windowStart/windowEnd avaient été SUPPRIMÉS par erreur alors
 *    que isWithinSendWindow() et minWindowOpenDelayMs() les utilisent toujours
 *    (this.windowStart.split → TypeError → catch → « true » : la fenêtre
 *    échouait silencieusement en « ouvert »). Getters restaurés avec le NOUVEAU
 *    défaut 00 h – 24 h (envoi instantané 24 h/24, directive promoteur) ;
 *      + résilience : une exception dans tick() ne tue plus la chaîne de
 *        setTimeout (re-programmation bornée) ;
 *      + reprise au boot des « SENDING » orphelins (crash après claim) ;
 *      + gouverneur équitable : le plafond école n'est plus un abattement
 *        aveugle de 40 % (étranglement observé : 98/98 bloqués pendant que
 *        152 créneaux Meta dormaient) mais la capacité réelle restante pour
 *        les AUTRES écoles − 10 % de réserve.
 * ============================================================================
 */

import { Injectable, Logger, OnModuleInit, OnModuleDestroy } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { PrismaService } from '../../database/prisma.service';
import { WhatsAppCloudService, WA_STATUS } from './whatsapp-cloud.service';
import { WhatsappPhoneService } from './whatsapp-phone.service';
import { WhatsAppQueueSignalService } from './whatsapp-queue-signal.service';

/** Fuseaux par défaut par code ISO si la table countries n'a pas de timezone (CDC §17.3). */
const DEFAULT_TIMEZONES: Record<string, string> = {
  BJ: 'Africa/Porto-Novo', NE: 'Africa/Porto-Novo', // UTC+1
  CI: 'Africa/Abidjan', BF: 'Africa/Abidjan', ML: 'Africa/Bamako', SN: 'Africa/Dakar', TG: 'Africa/Lome', // UTC+0
};

/** Cadence active : drain toutes les 2 s pendant la fenêtre qui suit un enfilage. */
const ACTIVE_INTERVAL_MS_DEFAULT = 2_000;
/** Durée de la fenêtre active après le dernier enfilage ou le dernier envoi. */
const ACTIVE_WINDOW_MS_DEFAULT = 120_000;
/** Cadence dégradée quand un backlog est bloqué sans progresser (gouverneur Meta…). */
const STALLED_INTERVAL_MS_DEFAULT = 15 * 60 * 1000;
/** Nb de ticks actifs consécutifs sans aucun envoi avant de dégrader (~30 s). */
const STALLED_TICKS_THRESHOLD = 15;
/** ⭐ STRICT : nb max de ticks dégradés consécutifs (4 × 15 min ≈ 1 h) avant arrêt total. */
const STALLED_MAX_CHECKS = 4;

/** Statuts comptés dans la fenêtre glissante du gouverneur (destinataires « consommés »). */
const GOVERNOR_QUALIFYING = [WA_STATUS.ACCEPTED, WA_STATUS.SENT, WA_STATUS.DELIVERED, WA_STATUS.READ];

/** Résultat d'un tick de drain — pilote la programmation du tick suivant. */
interface DrainOutcome {
  /** Nombre de candidats QUEUED vus ce tick. */
  queued: number;
  /** Nombre d'appels Meta tentés (claim réussi). */
  sent: number;
  /** Candidats écartés uniquement pour attendre la fenêtre d'envoi 07-20 h. */
  windowBlocked: number;
  /** fuseaux distincts concernés par l'attente de fenêtre (pour programmer l'ouverture). */
  windowTimezones: Set<string>;
  /** ⭐ écoles dont des candidats restent bloqués gouverneur/espacement. */
  blockedTenantIds: Set<string>;
}

@Injectable()
export class WhatsAppWorkerService implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger(WhatsAppWorkerService.name);
  private timer: NodeJS.Timeout | null = null;
  private running = false;
  private activeUntil = 0;
  private stalledTicks = 0;
  private stalledChecks = 0;
  private stopped = false;
  /** Cache de la limite Meta lue en base (whatsapp_config) — 5 min. */
  private limitCache: { value: number; at: number } | null = null;

  constructor(
    private readonly prisma: PrismaService,
    private readonly config: ConfigService,
    private readonly cloud: WhatsAppCloudService,
    private readonly phone: WhatsappPhoneService,
    private readonly queueSignal: WhatsAppQueueSignalService,
  ) {}

  onModuleInit(): void {
    // Rattrapage au boot (déploiement/restart) : la file peut contenir des
    // messages enfilés avant l'arrêt → un drain 20 s après le démarrage.
    // ⭐ Le boot n'a lieu que si un utilisateur a réveillé Railway ou lors
    // d'un déploiement — jamais périodiquement (mode strict sommeil).
    this.stopped = false;
    this.activeUntil = Date.now() + this.activeWindowMs;
    this.queueSignal.register(() => this.notifyEnqueued());
    this.scheduleNext(20_000);
    // ⭐ INCIDENT 2026-12-21 — reprise des « SENDING » orphelins : un message
    //    claimé (UPDATE→SENDING) puis interrompu par un crash/redéploiement
    //    restait SENDING pour toujours (ni envoyé, ni réessayé, crédits
    //    réservés coincés). Remis en QUEUED au boot → re-claim par le drain.
    void this.recoverOrphanSending();
    this.logger.log(
      `WhatsApp worker démarré (mode ${this.cloud.mode}) — boucle strictement événementielle ` +
      `(active ${this.activeIntervalMs} ms, arrêt total quand la file est vide), audit sommeil strict §8`,
    );
  }

  onModuleDestroy(): void {
    if (this.timer) clearTimeout(this.timer);
  }

  /**
   * ⭐ Incident 2026-12-21 — remet en file les « SENDING » orphelins : un
   *    claim jamais résolu (crash du process entre l'UPDATE et l'appel Meta).
   *    Garde-fou 3 min : un claim EN COURS dans une autre instance n'est pas
   *    touché. Fire-and-forget — ne bloque jamais le boot.
   */
  private async recoverOrphanSending(): Promise<void> {
    try {
      const cutoff = new Date(Date.now() - 3 * 60 * 1000);
      const requeued = await this.prisma.$executeRawUnsafe(
        `UPDATE whatsapp_logs SET "status" = 'QUEUED', "updatedAt" = NOW()
         WHERE "status" = 'SENDING' AND "provider" = 'meta-cloud' AND "updatedAt" < $1`,
        cutoff,
      );
      if (requeued > 0) {
        this.logger.log(
          `WhatsApp worker : ${requeued} message(s) SENDING orphelin(s) remis en file au boot`,
        );
        this.notifyEnqueued();
      }
    } catch (e: any) {
      this.logger.warn(`reprise SENDING orphelins : ${e?.message}`);
    }
  }

  /** Signal produit par WhatsAppCloudService à chaque enfilage QUEUED. */
  private notifyEnqueued(): void {
    this.activeUntil = Date.now() + this.activeWindowMs;
    this.stalledTicks = 0;
    this.stalledChecks = 0;
    this.stopped = false;
    if (!this.running) this.scheduleNext(0);
  }

  private get activeIntervalMs(): number {
    return Math.max(500, Number(this.config.get<string>('WHATSAPP_WORKER_ACTIVE_INTERVAL_MS', String(ACTIVE_INTERVAL_MS_DEFAULT))));
  }

  private get activeWindowMs(): number {
    return Math.max(10_000, Number(this.config.get<string>('WHATSAPP_WORKER_ACTIVE_WINDOW_MS', String(ACTIVE_WINDOW_MS_DEFAULT))));
  }

  private get stalledIntervalMs(): number {
    return Math.max(60_000, Number(this.config.get<string>('WHATSAPP_WORKER_STALLED_INTERVAL_MS', String(STALLED_INTERVAL_MS_DEFAULT))));
  }

  /** Programme le prochain tick — une seule chaîne de setTimeout auto-réarmée. */
  private scheduleNext(delayMs: number): void {
    if (this.timer) clearTimeout(this.timer);
    this.timer = setTimeout(() => {
      this.timer = null;
      this.tick().catch((e) => this.logger.warn(`tick : ${e?.message}`));
    }, Math.max(0, delayMs));
    this.timer.unref?.(); // ne doit pas empêcher le process de sortir
  }

  /** ⭐ STRICT : arrêt complet — plus AUCUN timer tant qu'aucun enfilage/boot ne réarme. */
  private stop(): void {
    if (this.timer) {
      clearTimeout(this.timer);
      this.timer = null;
    }
    this.stopped = true;
    this.activeUntil = 0;
    this.stalledTicks = 0;
    this.stalledChecks = 0;
    this.logger.log(
      'WhatsApp worker en arrêt complet (file vide ou backlog bloqué) — ' +
      'aucune requête périodique ; réarmement au prochain enfilage ou au boot.',
    );
  }

  /** Un tick : drain puis programmation du tick suivant selon l'issue. */
  private async tick(): Promise<void> {
    let outcome: DrainOutcome;
    try {
      outcome = await this.drain();
    } catch (e: any) {
      // ⭐ INCIDENT 2026-12-21 — RÉSILIENCE : une erreur passagère (réseau,
      //    Prisma) arrivait ici via le .catch de scheduleNext qui SEULEMENT
      //    loguait → la chaîne de timers MOURAIT → file gelée jusqu'au
      //    prochain enfilage. Désormais : re-tic immédiat pendant la fenêtre
      //    active, sinon essais dégradés bornés puis arrêt (mode strict).
      this.logger.warn(`tick : ${e?.message}`);
      if (Date.now() < this.activeUntil) {
        this.scheduleNext(this.activeIntervalMs);
      } else if (++this.stalledChecks < STALLED_MAX_CHECKS) {
        this.scheduleNext(this.stalledIntervalMs);
      } else {
        this.stop();
      }
      return;
    }

    // ── 1. File vide (ou devenue vide) → ⭐ ARRÊT COMPLET (mode strict §8) ──
    //    Aucun balayage de rattrapage : tant que personne n'utilise WhatsApp,
    //    le worker ne doit rien réveiller. Course possible : un enfilage
    //    (notifyEnqueued) survenu pendant CE drain (après le findMany) → la
    //    fenêtre active est armée : on re-tique à la cadence active pour ne
    //    pas perdre ce message, sinon ARRÊT TOTAL.
    if (outcome.queued === 0) {
      if (Date.now() < this.activeUntil) {
        this.scheduleNext(this.activeIntervalMs);
        return;
      }
      this.stop();
      return;
    }

    // ── 2. Tous les candidats attendent la fenêtre 07-20 h (nuit) →
    //      programmer le tick À L'OUVERTURE de la fenêtre, zéro requête
    //      entre-temps (messages réellement en attente = usage réel). ──
    if (outcome.windowBlocked === outcome.queued && outcome.sent === 0) {
      const delay = this.minWindowOpenDelayMs(outcome.windowTimezones);
      // Fallback : sans fuseau exploitable, essais dégradés bornés puis arrêt.
      if (delay === null) {
        if (++this.stalledChecks >= STALLED_MAX_CHECKS) {
          this.stop();
          return;
        }
        this.scheduleNext(this.stalledIntervalMs);
        return;
      }
      this.stopped = false;
      this.scheduleNext(delay);
      return;
    }

    // ── 3. Backlog qui ne progresse pas (gouverneur/limite Meta) →
    //      cadence dégradée 15 min, BORNÉE à 4 essais (~1 h) puis — au lieu
    //      d'un arrêt définitif (⭐ INCIDENT 2026-12-21 : la file restait
    //      gelée même quand la fenêtre 24 h libérait de la capacité) — UN
    //      réveil unique programmé à l'instant où le plafond se libère.
    //      La limite Meta ne se lève qu'au fil de la fenêtre glissante :
    //      ce réveil est un usage réel (messages en attente), pas un
    //      balayage périodique — l'exigence promoteur « sommeil strict »
    //      reste respectée (aucun tick quand la file est vide). ──
    if (outcome.sent === 0) {
      this.stalledTicks += 1;
    } else {
      this.stalledTicks = 0;
      this.stalledChecks = 0;
      this.activeUntil = Date.now() + this.activeWindowMs;
    }
    const withinActiveWindow = Date.now() < this.activeUntil;
    if (!withinActiveWindow && this.stalledTicks >= STALLED_TICKS_THRESHOLD) {
      if (++this.stalledChecks >= STALLED_MAX_CHECKS) {
        const releaseAt = await this.governorReleaseAt(outcome.blockedTenantIds);
        if (releaseAt !== null) {
          const delay = Math.min(Math.max(releaseAt - Date.now() + 30_000, 60_000), 24 * 3600 * 1000);
          this.stopped = false;
          this.stalledChecks = 0;
          this.logger.log(
            `WhatsApp worker : backlog bloqué par le gouverneur — réveil unique programmé dans ` +
            `${Math.round(delay / 60_000)} min (${outcome.blockedTenantIds.size} école(s) en attente, ` +
            `${outcome.queued}+ message(s) QUEUED)`,
          );
          this.scheduleNext(delay);
          return;
        }
        this.stop();
        return;
      }
      this.scheduleNext(this.stalledIntervalMs);
      return;
    }
    this.scheduleNext(this.activeIntervalMs);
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

  /**
   * ⭐ Incident 2026-12-21 — limite de messagerie Meta lue en base
   * (whatsapp_config.meta_daily_limit, réglable sans redéploiement),
   * repli sur l'env/250 si aucune ligne. Cache 5 min pour ne pas
   * interroger Neon à chaque tick.
   */
  private async resolveDailyLimit(): Promise<number> {
    const now = Date.now();
    if (this.limitCache && now - this.limitCache.at < 5 * 60_000) return this.limitCache.value;
    let value = this.metaDailyLimit;
    try {
      const cfg = await this.prisma.whatsappConfig.findFirst({ select: { metaDailyLimit: true } });
      if (cfg?.metaDailyLimit && cfg.metaDailyLimit > 0) value = cfg.metaDailyLimit;
    } catch { /* table absente → défaut env */ }
    this.limitCache = { value, at: now };
    return value;
  }

  /**
   * ⭐ Incident 2026-12-21 — instant (ms epoch) où la fenêtre glissante 24 h
   * libère assez de capacité pour qu'une école bloquée repasse sous son
   * plafond : l'envoi éligible le plus ANCIENT sort de la fenêtre à
   * sentAt + 24 h et décrémente les compteurs de 1. On retourne le réveil
   * le plus tôt parmi les écoles en attente (et le dégagement global si la
   * limite Meta globale est atteinte). null = aucun dégagement calculable.
   */
  private async governorReleaseAt(tenantIds: Set<string>): Promise<number | null> {
    if (!tenantIds.size) return null;
    const limit = await this.resolveDailyLimit();
    const since24h = new Date(Date.now() - 24 * 3600 * 1000);
    const wakeCandidates: number[] = [];

    // Global : si la limite est atteinte, le (n − limite + 1)-ème envoi
    // éligible le plus ancien libère une place à sentAt + 24 h.
    const globalRows = await this.prisma.whatsappLog.findMany({
      where: { provider: 'meta-cloud', sentAt: { gte: since24h }, status: { in: GOVERNOR_QUALIFYING } },
      orderBy: { sentAt: 'asc' },
      select: { sentAt: true },
    });
    const usedGlobal = globalRows.length;
    if (usedGlobal >= limit) {
      const idx = Math.min(usedGlobal - limit, usedGlobal - 1);
      wakeCandidates.push(globalRows[idx].sentAt.getTime() + 24 * 3600 * 1000);
    }

    // Par école : plafond équitable sur la capacité des AUTRES (formule corrigée).
    for (const tenantId of tenantIds) {
      const schoolRows = await this.prisma.whatsappLog.findMany({
        where: { provider: 'meta-cloud', tenantId, sentAt: { gte: since24h }, status: { in: GOVERNOR_QUALIFYING } },
        orderBy: { sentAt: 'asc' },
        select: { sentAt: true },
      });
      const usedSchool = schoolRows.length;
      const usedOthers = Math.max(0, usedGlobal - usedSchool);
      // ⭐ Même formule que shouldSendNow (plafond = capacité réelle des
      //    autres − réserve 10 %) — sinon le réveil calculé contredit le filtre.
      const reserveForOthers = Math.ceil(limit * 0.1);
      const perSchoolCap = Math.max(10, limit - usedOthers - reserveForOthers);
      if (usedSchool >= perSchoolCap) {
        const idx = Math.min(usedSchool - perSchoolCap, usedSchool - 1);
        wakeCandidates.push(schoolRows[idx].sentAt.getTime() + 24 * 3600 * 1000);
      }
    }

    if (!wakeCandidates.length) return null;
    return Math.min(...wakeCandidates);
  }

  async drain(): Promise<DrainOutcome> {
    const outcome: DrainOutcome = {
      queued: 0,
      sent: 0,
      windowBlocked: 0,
      windowTimezones: new Set<string>(),
      blockedTenantIds: new Set<string>(),
    };
    if (this.running) return outcome;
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
      outcome.queued = candidates.length;
      const timezoneCache = new Map<string, string>();
      const dailyLimit = await this.resolveDailyLimit();
      for (const msg of candidates) {
        const decision = await this.shouldSendNow(msg.tenantId, msg.recipient, msg.urgent, timezoneCache, dailyLimit);
        if (!decision.ok) {
          if (decision.reason?.startsWith('hors fenêtre')) {
            outcome.windowBlocked += 1;
            outcome.windowTimezones.add(decision.timezone ?? 'Africa/Porto-Novo');
          } else {
            // école/destinataire bloqué par le gouverneur ou l'espacement :
            // mémorisé pour le réveil unique à la libération du plafond.
            outcome.blockedTenantIds.add(msg.tenantId);
          }
          continue; // reporté : fenêtre, gouverneur ou espacement
        }
        const result = await this.cloud.callMeta(msg.id);
        if (!result.ok && result.error?.includes('déjà pris')) {
          continue;
        }
        outcome.sent += 1;
        // échecs non récupérables déjà gérés par callMeta (FAILED + libération).
      }
    } finally {
      this.running = false;
    }
    return outcome;
  }

  /** Décision d'envoi : fenêtre locale, gouverneur 24 h, espacement par parent. */
  private async shouldSendNow(
    tenantId: string,
    recipientE164: string,
    urgent: boolean,
    timezoneCache?: Map<string, string>,
    dailyLimit?: number,
  ): Promise<{ ok: boolean; reason?: string; timezone?: string }> {
    // ── 1. Fenêtre d'envoi locale 07 h – 20 h (messages non urgents) ──
    //    ⭐ Testée EN PREMIER (audit sommeil 2026-12-20) : la nuit, un message
    //    non urgent est écarté sans consommer les requêtes d'espacement et de
    //    gouverneur — et le worker peut programmer son tick à l'ouverture.
    if (!urgent) {
      let timezone = timezoneCache?.get(tenantId);
      if (!timezone) {
        timezone = await this.resolveTimezone(tenantId);
        timezoneCache?.set(tenantId, timezone);
      }
      const inWindow = this.isWithinSendWindow(timezone);
      if (!inWindow) {
        return {
          ok: false,
          reason: `hors fenêtre d'envoi ${this.windowStart}–${this.windowEnd} (${timezone})`,
          timezone,
        };
      }
    }

    // ── 2. Espacement par destinataire (6 s, toutes écoles — numéro partagé) ──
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

    // ── 3. Gouverneur de limite de messagerie Meta (fenêtre glissante 24 h) ──
    const limit = Math.max(1, dailyLimit ?? this.metaDailyLimit);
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
    // Répartition équitable — ⭐ INCIDENT 2026-12-21 : l'ancienne formule
    // (40 % de « remaining » = limite − usage global) faisait rétrécir le
    // plafond à mesure que L'ÉCOLE ELLE-MÊME envoyait → auto-étranglement
    // garanti vers 4/14 de la limite (71/250 observés ce jour). Le plafond
    // est désormais calculé sur la capacité des AUTRES écoles uniquement :
    // limite − usage des autres. L'usage de l'école ne se compte pas contre
    // elle-même ; la limite globale 24 h reste l'arbitre final.
    const distinctSchool = await this.prisma.$queryRawUnsafe<Array<{ n: bigint }>>(
      `SELECT COUNT(DISTINCT "recipient") AS n FROM whatsapp_logs
       WHERE "provider" = 'meta-cloud' AND "tenantId" = $1 AND "sentAt" >= $2
         AND "status" IN ('ACCEPTED','SENT','DELIVERED','READ')`,
      tenantId,
      since24h,
    );
    const usedSchool = Number(distinctSchool?.[0]?.n ?? 0);
    const usedOthers = Math.max(0, usedGlobal - usedSchool);
    // ⭐ BIS (même jour, directive « envoi instantané ») : le fix 7462da84
    //    gardait un abattement aveugle de 40 % → 98/98 destinataires bloqués
    //    pendant que 152 créneaux Meta dormaient (84 bulletins gelés en
    //    QUEUED). Le plafond devient la capacité RÉELLE restante pour les
    //    AUTRES écoles, moins une réserve de 10 % pour que les petites
    //    écoles gardent toujours de la place :
    //    limite − usage des autres − 10 % de la limite (plancher 10).
    //    L'usage de l'école ne se compte pas contre elle-même ; la limite
    //    globale 24 h reste l'arbitre final.
    const reserveForOthers = Math.ceil(limit * 0.1);
    const perSchoolCap = Math.max(10, limit - usedOthers - reserveForOthers);
    if (usedSchool >= perSchoolCap && !urgent) {
      return {
        ok: false,
        reason: 'quotient équitable de l\'école atteint (capacité restante réservée aux autres écoles)',
      };
    }

    return { ok: true };
  }

  /**
   * ⭐ INCIDENT 2026-12-21 (BIS) — getters restaurés (supprimés par erreur
   *    dans 7462da84 alors que le code les utilise toujours). Défaut NOUVEAU :
   *    00 h – 24 h = envoi INSTANTANÉ 24 h/24 (directive promoteur). Les env
   *    WHATSAPP_SEND_WINDOW_START/END restent disponibles pour réimposer une
   *    plage horaire si nécessaire (ex. 07:00/20:00).
   */
  private get windowStart(): string {
    return this.config.get<string>('WHATSAPP_SEND_WINDOW_START', '00:00');
  }

  private get windowEnd(): string {
    return this.config.get<string>('WHATSAPP_SEND_WINDOW_END', '24:00');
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

  /**
   * Délai (ms) jusqu'à la prochaine ouverture de la fenêtre d'envoi, fuseau le
   * plus tôt parmi les tenants en attente (borne 24 h ; +30 s de marge pour
   * être sûr d'être DANS la fenêtre au réveil).
   */
  private minWindowOpenDelayMs(timezones: Set<string>): number | null {
    if (!timezones.size) return null;
    let best: number | null = null;
    for (const timezone of timezones) {
      try {
        const parts = new Intl.DateTimeFormat('fr-FR', {
          timeZone: timezone, hour: '2-digit', minute: '2-digit', hour12: false,
        }).format(new Date());
        const [h, m] = parts.split(':').map((x) => parseInt(x, 10));
        const nowMin = h * 60 + m;
        const [sh, sm] = this.windowStart.split(':').map((x) => parseInt(x, 10));
        const startMin = sh * 60 + sm;
        let deltaMin = (startMin - nowMin + 1440) % 1440;
        if (deltaMin === 0) deltaMin = 1440; // ouverture = maintenant (déjà passée au filtre) → demain
        const delayMs = deltaMin * 60_000 + 30_000;
        if (best === null || delayMs < best) best = delayMs;
      } catch { /* fuseau inconnu → ignoré */ }
    }
    return best;
  }
}
