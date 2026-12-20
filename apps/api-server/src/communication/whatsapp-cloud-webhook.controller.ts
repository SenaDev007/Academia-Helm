/**
 * ============================================================================
 * WHATSAPP CLOUD WEBHOOK — Meta Cloud API (CDC YEHI OR Tech §2.5, §9, §11, §15.7)
 * ============================================================================
 *
 * URL déclarée chez Meta : https://api.academiahelm.com/api/whatsapp/webhook
 *
 * GET  /api/whatsapp/webhook — vérification hub.challenge (WHATSAPP_VERIFY_TOKEN).
 * POST /api/whatsapp/webhook — événements Meta :
 *
 * Règles (CDC §2.5) :
 *   1. Répondre 200 en moins de 5 s et traiter en arrière-plan.
 *   2. Vérifier la signature X-Hub-Signature-256 avec WHATSAPP_APP_SECRET —
 *      requête SANS signature valide REFUSÉE en mode live (CDC §11.1).
 *      (Mode simulation : signature non exigée pour tester la chaîne complète.)
 *   3. Gérer les doublons et l'ordre inversé des événements :
 *      idempotence par eventKey unique dans whatsapp_webhook_events (CDC §6.7) ;
 *      un webhook rejoué deux fois ne débite qu'une fois (CDC §12.6).
 *   4. pricing (catégorie + caractère facturable) du webhook = source de vérité
 *      du débit (CDC §2.5.4) ; delivered débite, failed libère (CDC §5.7).
 *   5. Messages entrants : STOP → désinscrit aussitôt, plus aucun envoi (§12.7) ;
 *      réponse automatique du numéro de l'école, une fois par 24 h (§5, §12.10).
 *
 * Traitement asynchrone : l'événement est journalisé brut et 200 renvoyé
 * immédiatement, le traitement suit (CDC §2.5.1, §15.7.3).
 * ============================================================================
 */

import { Body, Controller, Get, HttpCode, Logger, Post, Query, Req, Res } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { Request, Response } from 'express';
import { PrismaService } from '../database/prisma.service';
import { WhatsAppCloudService, WA_STATUS, mapMetaError } from './services/whatsapp-cloud.service';
import { WhatsappQuotaService } from './services/whatsapp-quota.service';
import { Public } from '../auth/decorators/public.decorator';
import { createHmac, timingSafeEqual } from 'crypto';

/** Transitions de statut Meta → colonnes du log. */
const META_STATUS_MAP: Record<string, { status: string; tsField?: 'sentAt' | 'deliveredAt' | 'readAt' }> = {
  sent: { status: WA_STATUS.SENT, tsField: 'sentAt' },
  delivered: { status: WA_STATUS.DELIVERED, tsField: 'deliveredAt' },
  read: { status: WA_STATUS.READ, tsField: 'readAt' },
  failed: { status: WA_STATUS.FAILED },
};

@Controller('whatsapp')
export class WhatsappCloudWebhookController {
  private readonly logger = new Logger(WhatsappCloudWebhookController.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly config: ConfigService,
    private readonly cloud: WhatsAppCloudService,
    private readonly quota: WhatsappQuotaService,
  ) {}

  /* ═════════════════ VÉRIFICATION (hub.challenge) ═════════════════ */

  @Public()
  @Get('webhook')
  verify(
    @Query('hub.mode') mode: string,
    @Query('hub.verify_token') token: string,
    @Query('hub.challenge') challenge: string,
    @Res() res: Response,
  ): void {
    const expected = this.config.get<string>('WHATSAPP_VERIFY_TOKEN', '');
    if (mode === 'subscribe' && expected && token === expected) {
      this.logger.log('Webhook Meta vérifié (hub.challenge OK)');
      res.status(200).send(challenge);
      return;
    }
    this.logger.warn('Webhook Meta : vérification refusée (verify_token invalide)');
    res.sendStatus(403);
  }

  /* ═════════════════ ÉVÉNEMENTS (statuts + entrants) ═════════════════ */

  @Public()
  @Post('webhook')
  @HttpCode(200)
  async receive(@Req() req: Request, @Body() body: any, @Res() res: Response): Promise<void> {
    // ── Signature X-Hub-Signature-256 (CDC §2.5.2, §11.1) ──
    const signatureOk = this.verifySignature(req);
    if (!signatureOk.ok) {
      if (!signatureOk.modeAllowsUnsigned) {
        this.logger.warn(`Webhook Meta REFUSÉ : signature invalide (${signatureOk.reason})`);
        res.sendStatus(401);
        return;
      }
      // Mode simulation : on accepte sans signature pour tester la chaîne complète.
    }

    // ── Réponse 200 immédiate, traitement en arrière-plan (CDC §2.5.1) ──
    res.status(200).json({ received: true });
    this.processAsync(body, signatureOk.eventKeyPrefix).catch((e) =>
      this.logger.error(`Traitement webhook : ${e?.message}`),
    );
  }

  /* ═════════════════════ Traitement complet ═════════════════════ */

  private async processAsync(body: any, eventKeyPrefix: string): Promise<void> {
    if (!body || body.object !== 'whatsapp_business_account') {
      // Format non Meta (autre fournisseur ?) — ignoré silencieusement.
      return;
    }

    const changes: any[] = [];
    for (const entry of body.entry ?? []) {
      for (const change of entry.changes ?? []) {
        if (change.field === 'messages') changes.push(change.value);
      }
    }

    for (const value of changes) {
      // ── 1. Statuts d'envoi (sent / delivered / read / failed) ──
      for (const st of value.statuses ?? []) {
        const eventKey = `${eventKeyPrefix}status:${st.id}:${st.status}`;
        const isNew = await this.registerEvent(eventKey, body);
        if (!isNew) continue; // doublon / ordre inversé : déjà traité (CDC §2.5.3)
        await this.handleStatus(st);
      }
      // ── 2. Messages entrants du parent (STOP, réponse auto) ──
      for (const msg of value.messages ?? []) {
        const eventKey = `${eventKeyPrefix}incoming:${msg.id}`;
        const isNew = await this.registerEvent(eventKey, body);
        if (!isNew) continue;
        await this.handleIncoming(msg).catch((e) =>
          this.logger.warn(`handleIncoming : ${e?.message}`),
        );
      }
    }
  }

  /** Journal brut + idempotence (eventKey unique, CDC §6.7, §12.6). */
  private async registerEvent(eventKey: string, payload: any): Promise<boolean> {
    try {
      await this.prisma.whatsappWebhookEvent.create({ data: { eventKey, payload } });
      return true;
    } catch {
      return false; // violation unique → événement déjà traité
    }
  }

  /** Signature HMAC-SHA256 du corps brut (CDC §2.5.2). */
  private verifySignature(req: Request): { ok: boolean; reason: string; modeAllowsUnsigned: boolean; eventKeyPrefix: string } {
    const mode = this.cloud.mode;
    const secret = this.config.get<string>('WHATSAPP_APP_SECRET', '');
    const raw: Buffer | undefined = (req as any).rawBody;
    const header = (req.headers['x-hub-signature-256'] as string) || '';
    if (mode === 'simulation') {
      // Simulation : les tests peuvent poster sans clé HMAC. L'événement reste journalisé.
      return { ok: true, reason: 'simulation', modeAllowsUnsigned: true, eventKeyPrefix: 'sim.' };
    }
    if (!secret) {
      return { ok: false, reason: 'WHATSAPP_APP_SECRET manquant en mode live', modeAllowsUnsigned: false, eventKeyPrefix: '' };
    }
    if (!raw || !header.startsWith('sha256=')) {
      return { ok: false, reason: 'corps brut ou en-tête de signature absent', modeAllowsUnsigned: false, eventKeyPrefix: '' };
    }
    const expected = createHmac('sha256', secret).update(raw).digest('hex');
    const got = header.slice('sha256='.length);
    const a = Buffer.from(expected, 'utf8');
    const b = Buffer.from(got, 'utf8');
    const equal = a.length === b.length && timingSafeEqual(a, b);
    return {
      ok: equal,
      reason: equal ? 'signature valide' : 'signature invalide',
      modeAllowsUnsigned: false,
      eventKeyPrefix: 'meta.',
    };
  }

  /* ═════════════════════ Statuts + crédits ═════════════════════ */

  private async handleStatus(st: any): Promise<void> {
    const wamid: string = st.id;
    const metaStatus: string = st.status;
    const mapping = META_STATUS_MAP[metaStatus];
    if (!mapping) return;

    const log = await this.prisma.whatsappLog.findFirst({ where: { providerId: wamid, provider: 'meta-cloud' } });
    if (!log) {
      this.logger.warn(`Statut ${metaStatus} pour wamid inconnu : ${wamid}`);
      return;
    }

    // Anti-ordre inversé : ne jamais rétrograder DELIVERED/READ (CDC §2.5.3).
    const rank: Record<string, number> = {
      QUEUED: 0, SENDING: 1, ACCEPTED: 2, SENT: 3, DELIVERED: 4, READ: 5,
    };
    const currentRank = rank[log.status] ?? 0;
    const nextRank = rank[mapping.status] ?? 0;
    if (nextRank <= currentRank && mapping.status !== WA_STATUS.FAILED) {
      return;
    }

    const pricing = st.pricing ?? {};
    const billedCategory = (pricing.category || log.categoryDeclared || 'UTILITY').toUpperCase();
    const billable = pricing.billable !== false;

    if (mapping.status === WA_STATUS.FAILED) {
      const err0 = st.errors?.[0];
      const err = mapMetaError(err0?.code, err0?.message || err0?.title);
      await this.prisma.whatsappLog.update({
        where: { id: log.id },
        data: {
          status: WA_STATUS.FAILED,
          errorCode: err.code,
          errorMessage: err.message.slice(0, 500),
          categoryBilled: billedCategory,
        },
      });
      // Échec → libération de la réservation (CDC §5.7, §12.5).
      await this.quota.releaseReserved(log.tenantId, log.creditsReserved ?? 0, log.id, `Webhook failed ${err.code}`);
      // ⭐ FILTRE CONTACTS RÉACTIF (avis Meta AI 20/12) : échec 131026
      // (Undeliverable — numéro HORS WhatsApp) → consigner le numéro dans
      // whatsapp_invalid_numbers afin de bloquer TOUT nouvel envoi vers lui
      // AVANT l'appel Meta (gate dans callMeta + test-template). Meta ne
      // facture pas un 131026 ; aucun crédit n'est conservé.
      const rawCode = String(err0?.code ?? '');
      const rawMsg = String(err0?.message || err0?.title || '');
      if (rawCode === '131026' || /undeliverable/i.test(rawMsg)) {
        const vars = (log.variables as Record<string, string>) || {};
        const pick = (...keys: string[]) => {
          for (const k of keys) {
            const v = vars[k];
            if (v !== undefined && v !== null && String(v).trim()) return String(v).trim();
          }
          return undefined;
        };
        await this.cloud
          .recordInvalidNumber(log.tenantId, log.recipient, {
            templateKey: log.templateKey ?? undefined,
            metaName: log.templateId ?? undefined,
            studentName: pick('eleve', 'student_name', 'nom_eleve', 'parent_name', 'candidate_name', 'employee_name', 'teacher_name'),
            className: pick('classe', 'class_name', 'niveau'),
            metaStatus: 'undeliverable_131026',
            reason: 'not_whatsapp',
          })
          .catch(() => undefined);
        this.logger.warn(`[WHATSAPP] 131026 — numéro ${log.recipient} consigné hors WhatsApp (école ${log.tenantId}) — prochains envois bloqués`);
      }
      return;
    }

    // sent / delivered / read
    // ⭐ 2026-12-07 — message d'ESSAI GRATUIT (2 offerts par abonnement) :
    // marqué __trial_send à la mise en file, 0 crédit réservé → AUCUN débit
    // définitif au delivered (l'essai est totalement gratuit pour l'école).
    const isTrialSend = String((log.variables as any)?.__trial_send || '') === '1' || (log.creditsReserved ?? 0) === 0;
    const data: any = { status: mapping.status, categoryBilled: billedCategory };
    if (mapping.tsField) data[mapping.tsField] = new Date();

    if (!isTrialSend && mapping.status === WA_STATUS.DELIVERED && log.status !== WA_STATUS.DELIVERED && log.status !== WA_STATUS.READ) {
      // delivered débite DÉFINITIVEMENT selon la catégorie réellement facturée (CDC §5.7).
      const declared = (log.categoryDeclared || 'UTILITY').toUpperCase();
      const declaredCost = log.creditsReserved ?? 1;
      const billedCost = billedCategory === 'MARKETING' ? 6 : billedCategory === 'UTILITY' || billedCategory === 'AUTHENTICATION' ? 1 : declaredCost;
      data.creditsBilled = billable ? billedCost : 0;
    }

    await this.prisma.whatsappLog.update({ where: { id: log.id }, data });

    if (!isTrialSend && mapping.status === WA_STATUS.DELIVERED && log.status !== WA_STATUS.DELIVERED && log.status !== WA_STATUS.READ) {
      const declared = (log.categoryDeclared || 'UTILITY').toUpperCase();
      const declaredCost = log.creditsReserved ?? 1;
      const billedCost = billedCategory === 'MARKETING' ? 6 : billedCategory === 'UTILITY' || billedCategory === 'AUTHENTICATION' ? 1 : declaredCost;
      const billed = (data.creditsBilled as number) ?? billedCost;
      await this.quota.debitReserved(log.tenantId, billed, log.id, billedCategory);
      // Alerte marge : taux de reclassement Marketing (CDC §8).
      if (billedCategory !== declared && billedCategory === 'MARKETING') {
        this.logger.warn(`[WHATSAPP] Message ${log.id} reclassé UTILITY → MARKETING (6 crédits) pour l'école ${log.tenantId}`);
      }
    }
  }

  /* ═════════════════ Messages entrants : STOP + réponse auto ═════════════════ */

  private async handleIncoming(msg: any): Promise<void> {
    const from: string = msg.from; // sans « + »
    const text: string = msg?.text?.body ?? '';
    const e164 = `+${from}`;

    // Journal brut du message entrant (consultable, hors crédits).
    await this.prisma.whatsappLog.create({
      data: {
        tenantId: await this.resolveTenantForPhone(from),
        category: 'COMMUNICATION',
        module: 'communication',
        recipient: 'incoming',
        recipientType: 'PARENT',
        fromPhone: e164,
        message: `[entrant WhatsApp] ${text.slice(0, 500)}`,
        status: 'INCOMING',
        provider: 'meta-cloud',
        providerId: msg.id,
      },
    }).catch(() => undefined);

    // ── STOP (sans tenir compte des majuscules ni des espaces, CDC §15.7.2) ──
    const normalizedText = text.replace(/\s+/g, '').toUpperCase();
    if (normalizedText.includes('STOP')) {
      const updated = await this.prisma.whatsappOptin.updateMany({
        where: { phone: e164, optedOutAt: null },
        data: { optedOutAt: new Date() },
      });
      if (updated.count > 0) {
        this.logger.log(`[WHATSAPP] STOP reçu de ${e164} — désinscription de ${updated.count} ligne(s)`);
      } else {
        // Parent non connu des optins : créer une ligne de désinscription globale
        // sur le tenant résolu pour bloquer tout envoi futur (CDC §12.7).
        const tenantId = await this.resolveTenantForPhone(from);
        await this.prisma.whatsappOptin.upsert({
          where: { tenantId_phone: { tenantId, phone: e164 } },
          create: { tenantId, phone: e164, source: 'stop', optedInAt: new Date(), optedOutAt: new Date() },
          update: { optedOutAt: new Date() },
        }).catch(() => undefined);
      }
      return;
    }

    // ── Réponse automatique : numéro de l'école, une fois par 24 h (CDC §5, §12.10) ──
    const since = new Date(Date.now() - 24 * 3600 * 1000);
    const lastAuto = await this.prisma.whatsappLog.findFirst({
      where: { recipient: e164, message: { startsWith: '[réponse automatique]' }, createdAt: { gte: since } },
      select: { id: true },
    });
    if (lastAuto) return;

    const tenantId = await this.resolveTenantForPhone(from);
    const branding = await this.cloud.resolveBranding(tenantId);
    const schoolPhone = branding.schoolPhoneDisplay || 'le numéro de l\u2019école';
    const reply = `Merci pour votre message. Pour joindre l'école, appelez ou écrivez au ${schoolPhone}.`;
    await this.sendFreeText(e164, reply, tenantId, branding.schoolPhoneDisplay);
    await this.prisma.whatsappLog.create({
      data: {
        tenantId,
        category: 'COMMUNICATION',
        module: 'communication',
        recipient: e164,
        recipientType: 'PARENT',
        message: `[réponse automatique] ${reply}`,
        status: 'SENT',
        provider: 'meta-cloud',
        sentAt: new Date(),
      },
    }).catch(() => undefined);
  }

  /** Tenant le plus probable pour un numéro : optin le plus récent (réponse auto). */
  private async resolveTenantForPhone(digits: string): Promise<string> {
    const e164 = `+${digits.replace(/\+/g, '')}`;
    const optin = await this.prisma.whatsappOptin.findFirst({
      where: { phone: e164 },
      orderBy: { optedInAt: 'desc' },
      select: { tenantId: true },
    });
    if (optin) return optin.tenantId;
    // Repli : dernier message Cloud reçu par ce parent.
    const log = await this.prisma.whatsappLog.findFirst({
      where: { recipient: e164, provider: 'meta-cloud' },
      orderBy: { createdAt: 'desc' },
      select: { tenantId: true },
    });
    if (log) return log.tenantId;
    // Dernier repli : première école (jamais utilisé en pratique).
    const t = await this.prisma.tenant.findFirst({ select: { id: true } });
    return t?.id ?? '';
  }

  /** Message libre — autorisé uniquement dans la fenêtre 24 h après un message du parent (CDC §2.3). */
  private async sendFreeText(to: string, text: string, tenantId: string, schoolPhoneDisplay: string): Promise<void> {
    const sender = await this.cloud.resolveSender(tenantId);
    if (this.cloud.mode === 'simulation') {
      this.logger.log(`[WHATSAPP][SIMULATION] message libre → ${to} : ${text}`);
      return;
    }
    const token = this.config.get<string>('WHATSAPP_ACCESS_TOKEN', '');
    if (!token || !sender.phoneNumberId) return;
    try {
      const controller = new AbortController();
      const timeout = setTimeout(() => controller.abort(), 15000);
      await fetch(`https://graph.facebook.com/${this.cloud.apiVersion}/${sender.phoneNumberId}/messages`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({
          messaging_product: 'whatsapp',
          to: to.replace(/\+/g, ''),
          type: 'text',
          text: { preview_url: false, body: text },
        }),
        signal: controller.signal,
      });
      clearTimeout(timeout);
    } catch (e: any) {
      this.logger.warn(`sendFreeText : ${e?.message}`);
    }
  }
}
