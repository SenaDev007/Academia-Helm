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
import { WhatsappInboxService } from './whatsapp-inbox.service';
import { ParentUserProvisioningService } from '../students/services/parent-user-provisioning.service';
// ⭐ 2026-12-23 (retour promoteur) — l'auto-réponse affiche le numéro du
//    secrétariat DU NIVEAU scolaire de l'élève (secrétaire / secrétaire
//    comptable maternel-primaire ou secondaire) et non le promoteur.
import { WhatsAppContactResolverService, ContactResolution } from './services/whatsapp-contact-resolver.service';
import { Public } from '../auth/decorators/public.decorator';
// ⭐ 2026-12-22 (retour promoteur) — lien Play Store du promoteur lu À
//    L'EXÉCUTION (variables Railway) dans le message libre d'identifiants.
import { resolvePlayStoreUrl } from '../common/utils/app-links';
import { createHmac, randomInt, timingSafeEqual } from 'crypto';
// ⭐ 2026-12-24 (demande promoteur) — identifiants du personnel à la demande
//    (bouton « Recevoir mes identifiants » du modèle compte_personnel_bienvenue_v1) :
//    le clic ouvre la fenêtre de service 24 h → mot de passe RÉGÉNÉRÉ (bcrypt)
//    + identifiant renvoyés en message LIBRE (conforme Meta — jamais de mot de
//    passe en clair dans un modèle).
import * as bcrypt from 'bcryptjs';

/**
 * ⭐ 2026-12-22 — bouton rapide « Recevoir mes identifiants » du modèle
 * compte_parent_bienvenue_v2 (identifiants parents). Le TEXTE DOIT rester en
 * phase avec le QUICK_REPLY soumis à Meta (la comparaison est insensible à la
 * casse mais pas aux accents).
 */
export const WHATSAPP_BUTTON_RECEIVE_CREDENTIALS = 'Recevoir mes identifiants';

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
    private readonly inbox: WhatsappInboxService,
    private readonly parentProvisioning: ParentUserProvisioningService,
    private readonly contactResolver: WhatsAppContactResolverService,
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

  /* ═════════════════ DIAGNOSTIC (lecture seule, sans secrets) ═════════════════ */

  /**
   * ⭐ 2026-12-22 — Diagnostic du webhook WhatsApp (réponses parents invisibles).
   *
   *   GET /api/whatsapp/webhook/diagnostic
   *
   * Retourne SANS aucun secret :
   *   - la configuration côté API (mode live/simulation, verify token et app
   *     secret configurés — booléens uniquement) ;
   *   - les DERNIERS événements Meta reçus (table whatsapp_webhook_events) :
   *     type (status:<wamid>:<statut> / incoming:<wamid>), préfixe (meta. =
   *     signé live, sim. = test), date de réception — 24 dernières entrées ;
   *   - des comptes par type sur 24 h et 7 jours.
   *
   * Usage : si le parent répond mais qu'AUCUN événement `incoming:` n'apparaît,
   * Meta n'ENVOIE pas le message entrant → vérifier côté Meta Business Manager
   * que le champ « messages » est bien ABONNÉ au webhook (et l'URL callback).
   * Si l'événement `incoming:` est présent mais que l'inbox reste vide, le
   * problème est dans le traitement (logs Railway : [WHATSAPP IN] ...).
   */
  @Public()
  @Get('webhook/diagnostic')
  async diagnostic() {
    const verifyTokenSet = !!this.config.get<string>('WHATSAPP_VERIFY_TOKEN', '');
    const appSecretSet = !!this.config.get<string>('WHATSAPP_APP_SECRET', '');
    const [last24, last7d, recent] = await Promise.all([
      this.prisma.whatsappWebhookEvent.count({
        where: { createdAt: { gte: new Date(Date.now() - 24 * 3600 * 1000) } },
      }),
      this.prisma.whatsappWebhookEvent.count({
        where: { createdAt: { gte: new Date(Date.now() - 7 * 24 * 3600 * 1000) } },
      }),
      this.prisma.whatsappWebhookEvent.findMany({
        orderBy: { createdAt: 'desc' },
        take: 24,
        select: { eventKey: true, createdAt: true },
      }),
    ]);
    const incoming24 = await this.prisma.whatsappWebhookEvent.count({
      where: {
        eventKey: { contains: 'incoming:' },
        createdAt: { gte: new Date(Date.now() - 24 * 3600 * 1000) },
      },
    });
    const status24 = await this.prisma.whatsappWebhookEvent.count({
      where: {
        eventKey: { contains: 'status:' },
        createdAt: { gte: new Date(Date.now() - 24 * 3600 * 1000) },
      },
    });
    return {
      config: {
        mode: this.cloud.mode,
        verifyTokenSet,
        appSecretSet,
        note: 'Si appSecretSet=false en mode live, Meta reçoit 401 pour CHAQUE webhook → aucun message entrant traité.',
      },
      events: {
        last24h: last24,
        last7d: last7d,
        incomingLast24h: incoming24,
        statusLast24h: status24,
        recent: recent.map((e) => ({ eventKey: e.eventKey, receivedAt: e.createdAt })),
      },
      serverTime: new Date().toISOString(),
    };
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
      // ── 2. Messages entrants du parent (boîte de réception, STOP, réponse auto) ──
      for (const msg of value.messages ?? []) {
        const eventKey = `${eventKeyPrefix}incoming:${msg.id}`;
        const isNew = await this.registerEvent(eventKey, body);
        if (!isNew) continue;
        await this.handleIncoming(msg, value?.contacts?.[0]?.profile?.name).catch((e) =>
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

  /* ═════════════════ Messages entrants : inbox + STOP + réponse auto ═════════════════ */

  private async handleIncoming(msg: any, profileName?: string): Promise<void> {
    const from: string = msg.from; // sans « + »
    const text: string = msg?.text?.body
      ?? msg?.button?.text
      ?? msg?.interactive?.button_reply?.title
      ?? msg?.interactive?.list_reply?.title
      ?? '';
    const e164 = `+${from}`;
    // ⭐ 2026-12-22 — observabilité : chaque message entrant reçu de Meta est
    //    tracé AVANT tout traitement (diagnostic « rien n'arrive dans Helm
    //    Connect » : sans ce log, un entrant non traité était invisible).
    this.logger.log(`[WHATSAPP IN] message entrant reçu de ${e164} (type=${msg?.type ?? '?'}, wamid=${msg?.id ?? '?'})`);
    const tenantId = await this.resolveTenantForPhone(from);
    this.logger.log(`[WHATSAPP IN] ${e164} → tenant ${tenantId || '(aucun résolu)'}`);

    // ⭐ 2026-12-21 — Boîte de réception WhatsApp (Helm Connect) : chaque réponse
    // du parent alimente la conversation de son numéro (parent résolu depuis le
    // module RH, élèves liés, notification temps réel du staff connecté).
    // ⭐ 2026-12-22 — plus d'échec SILENCIEUX : toute erreur est tracée (le
    // promoteur ne voyait RIEN arriver — il fallait savoir pourquoi).
    await this.inbox
      .ingestIncoming({ tenantId, fromDigits: from, profileName, msg })
      .catch((e) => this.logger.warn(`inbox.ingestIncoming(${tenantId || '?'}, ${e164}) : ${e?.message}`));

    // Journal brut du message entrant (consultable, hors crédits).
    await this.prisma.whatsappLog.create({
      data: {
        tenantId,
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
    }).catch((e) =>
      // ⭐ 2026-12-22 — trace explicite : un journal INCOMING manquant dans
      //    whatsapp_logs (tenant vide ?) était totalement invisible.
      this.logger.warn(`journal INCOMING ${e164} (tenant ${tenantId || '?'}) : ${e?.message}`),
    );

    // ── ⭐ 2026-12-22 — Bouton rapide « Recevoir mes identifiants » (compte_parent_bienvenue_v2) ──
    // Meta INTERDIT les identifiants/mots de passe en clair dans un modèle
    // (rejets automatiques prouvés le 22/12 : identifiants_parent_v2..v6,
    // notification_portail_v2, compte_parent_identifiants historique). Le
    // parent doit donc ACTIONNER : son clic sur le bouton rapide ouvre la
    // fenêtre de service 24 h → les identifiants partent en message LIBRE
    // (conforme Meta, consentement explicite du titulaire du numéro).
    // Ce message apparaît aussi dans le fil Helm Connect (sendAutoReply).
    if (text.trim().toLowerCase() === WHATSAPP_BUTTON_RECEIVE_CREDENTIALS.toLowerCase()) {
      await this.sendParentCredentialsOnDemand(tenantId, from, e164).catch((e) =>
        this.logger.warn(`sendParentCredentialsOnDemand(${tenantId || '?'}, ${e164}) : ${e?.message}`),
      );
      return; // le clic n'est ni un STOP ni un message libre → pas d'auto-réponse standard
    }

    // ── STOP (sans tenir compte des majuscules ni des espaces, CDC §15.7.2) ──
    // ⭐ 2026-12-22 — correspondance par SUFFIXE (8 derniers chiffres) : Meta
    //    livre parfois le numéro sans le « 01 » mobile local alors que les
    //    optins sont enregistrés au nouveau format (cf. resolveTenantForPhone).
    const normalizedText = text.replace(/\s+/g, '').toUpperCase();
    if (normalizedText.includes('STOP')) {
      const stopSuffix = from.replace(/\D+/g, '').slice(-8);
      const updated = await this.prisma.whatsappOptin.updateMany({
        where: { phone: { endsWith: stopSuffix }, optedOutAt: null },
        data: { optedOutAt: new Date() },
      });
      if (updated.count > 0) {
        this.logger.log(`[WHATSAPP] STOP reçu de ${e164} — désinscription de ${updated.count} ligne(s)`);
      } else {
        // Parent non connu des optins : créer une ligne de désinscription globale
        // sur le tenant résolu pour bloquer tout envoi futur (CDC §12.7).
        await this.prisma.whatsappOptin.upsert({
          where: { tenantId_phone: { tenantId, phone: e164 } },
          create: { tenantId, phone: e164, source: 'stop', optedInAt: new Date(), optedOutAt: new Date() },
          update: { optedOutAt: new Date() },
        }).catch(() => undefined);
      }
      return;
    }

    // ── Réponse automatique : numéro de l'école, une fois par 24 h (CDC §5, §12.10) ──
    // ⭐ 2026-12-22 — throttle par SUFFIXE : un même parent peut être vu sous
    //    deux formats (22995722234 chez Meta vs 2290195722234 en base) — une
    //    seule auto-réponse par 24 h dans tous les cas.
    // ⭐ 2026-12-22 v3 — throttle NON BLOQUANT : un échec de cette requête
    //    (timeout, DB en cold start…) ne doit JAMAIS empêcher l'auto-réponse
    //    ni tuer handleIncoming (c'est exactement ce qui s'est passé pour le
    //    message « Merci » de 18:31 : journal INCOMING ok, auto-réponse
    //    jamais tentée). Pire cas si le throttle échoue : une auto-réponse
    //    supplémentaire — acceptable ; un crash : aucune — inacceptable.
    const since = new Date(Date.now() - 24 * 3600 * 1000);
    const autoSuffix = from.replace(/\D+/g, '').slice(-8);
    let autoBlocked = false;
    try {
      const lastAuto = await this.prisma.whatsappLog.findFirst({
        where: {
          recipient: { endsWith: autoSuffix },
          message: { startsWith: '[réponse automatique]' },
          createdAt: { gte: since },
        },
        select: { id: true },
      });
      autoBlocked = !!lastAuto;
    } catch (e: any) {
      this.logger.warn(`throttle auto-réponse ${e164} : ${e?.message} — envoi tenté quand même`);
    }
    if (autoBlocked) return;

    const branding = await this.cloud.resolveBranding(tenantId);
    // ⭐ 2026-12-23 (retour promoteur) — le numéro à appeler est celui du
    //    SECRÉTARIAT DU NIVEAU de l'enfant du parent (secrétaire / secrétaire
    //    comptable maternel-primaire ou secondaire — résolu par le resolver :
    //    poste staff du niveau → user secrétariat du groupe de niveaux →
    //    établissement), JAMAIS le promoteur. Repli historique : numéro de
    //    l'école du profil d'identité (bon français validé le 21/12 conservé).
    const secretariat = await this.resolveSecretariatContact(tenantId, from).catch(() => null);
    const secretariatPhone = (secretariat?.phoneDisplay || '').trim();
    const schoolPhone = (branding.schoolPhoneDisplay || '').trim();
    const contactPhone = secretariatPhone || schoolPhone;
    if (secretariatPhone) {
      this.logger.log(
        `[WHATSAPP IN] auto-réponse → contact secrétariat du niveau ${secretariat.contactName} (${secretariat.source})`,
      );
    }
    const reply = contactPhone
      ? `Merci pour votre message. Pour joindre l'école, appelez ou écrivez au ${contactPhone}.`
      : `Merci pour votre message. Pour joindre l'école, appelez ou écrivez au numéro de l'école.`;
    // ⭐ Boîte de réception : la réponse auto apparaît aussi dans le fil de la
    // conversation (isAutoReply=true) pour que le secrétariat voie l'accusé.
    this.logger.log(`[WHATSAPP IN] envoi auto-réponse → ${e164} (tenant ${tenantId || '?'})`);
    await this.inbox.sendAutoReply(tenantId, e164, reply).catch((e) =>
      this.logger.warn(`sendAutoReply(${tenantId || '?'}, ${e164}) : ${e?.message}`),
    );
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
    }).catch((e) =>
      this.logger.warn(`journal auto-réponse ${e164} (tenant ${tenantId || '?'}) : ${e?.message}`),
    );
  }

  /**
   * ⭐ 2026-12-23 — résout le contact SECRÉTARIAT du niveau scolaire de
   * l'enfant du parent qui écrit (auto-réponse WhatsApp).
   * Chaîne : numéro entrant → responsable (même règle des SUFFIXES 8 chiffres
   * que sendParentCredentialsOnDemand — Meta livre parfois le numéro sans le
   * « 01 » mobile local) → élève principal → niveau scolaire → resolver
   * (module students : secrétaire / secrétaire comptable du niveau, user
   * secrétariat du groupe de niveaux, établissement, Responsable Scolarité).
   * Retourne null si le parent ou le niveau est introuvable — l'appelant
   * retombe sur le numéro de l'école.
   */
  private async resolveSecretariatContact(
    tenantId: string,
    fromDigits: string,
  ): Promise<ContactResolution | null> {
    if (!tenantId) return null;
    const digitsOnly = (fromDigits || '').replace(/\D+/g, '');
    const suffix = digitsOnly.slice(-8);
    if (!suffix || suffix.length !== 8) return null;

    // Responsable par numéro WhatsApp (suffixe 8 chiffres) + repli local
    // sans indicatif pays (exactement comme sendParentCredentialsOnDemand).
    let guardian = await this.prisma.guardian.findFirst({
      where: { tenantId, phone: { endsWith: suffix } },
      select: {
        studentGuardians: {
          orderBy: [{ isPrimary: 'desc' }],
          take: 1,
          select: { student: { select: { schoolLevelId: true } } },
        },
      },
    });
    if (!guardian) {
      const localNumber = digitsOnly.startsWith('229') && digitsOnly.length > 8
        ? digitsOnly.slice(3)
        : digitsOnly;
      if (localNumber.length >= 8) {
        guardian = await this.prisma.guardian.findFirst({
          where: { tenantId, phone: { endsWith: localNumber.slice(-8) } },
          select: {
            studentGuardians: {
              orderBy: [{ isPrimary: 'desc' }],
              take: 1,
              select: { student: { select: { schoolLevelId: true } } },
            },
          },
        });
      }
    }
    const schoolLevelId = guardian?.studentGuardians?.[0]?.student?.schoolLevelId || null;
    return await this.contactResolver.resolve({
      tenantId,
      module: 'students',
      schoolLevelId,
    });
  }

  /**
   * ⭐ 2026-12-22 — IDENTIFIANTS À LA DEMANDE (bouton « Recevoir mes
   * identifiants » du modèle compte_parent_bienvenue_v2).
   *
   * Meta interdit les mots de passe en clair dans un modèle (rejets
   * automatiques v2..v6, cf. registre). Le parent clique donc le bouton
   * rapide : son message de clic ouvre la fenêtre de service 24 h et CETTE
   * méthode répond en message LIBRE avec :
   *   - l'identifiant de connexion (téléphone du responsable, sinon email) ;
   *   - le mot de passe REGÉNÉRÉ (ParentUserProvisioningService
   *     .regeneratePasswordForGuardian — même chaîne que l'envoi d'identifiants
   *     du module Élèves → Famille → Création de compte).
   * Le message part via inbox.sendAutoReply → envoyé par l'API Graph ET
   * alimenté dans le fil Helm Connect (le secrétariat voit la demande).
   *
   * Robustesse numéro : même règle des SUFFIXES que resolveTenantForPhone
   * (Meta livre parfois 22995722234 alors que la base porte 2290195722234).
   */
  private async sendParentCredentialsOnDemand(tenantId: string, fromDigits: string, e164: string): Promise<void> {
    if (!tenantId) {
      this.logger.warn(`[WHATSAPP IN] clic identifiants ${e164} : aucun tenant résolu — demande ignorée`);
      return;
    }

    // 1. Résoudre le responsable par numéro WhatsApp (suffixe 8 chiffres).
    const digitsOnly = (fromDigits || '').replace(/\D+/g, '');
    const suffix = digitsOnly.slice(-8);
    const phoneMatch = suffix.length === 8 ? { endsWith: suffix } : e164;
    const guardian = await this.prisma.guardian.findFirst({
      where: { tenantId, phone: phoneMatch },
      include: {
        studentGuardians: {
          take: 1,
          orderBy: [{ isPrimary: 'desc' }],
          include: { student: { select: { firstName: true, lastName: true } } },
        },
      },
    });
    // Repli : le champ phone du guardian peut porter un préfixe national
    // (« 01… ») — cherche aussi sur le numéro SANS indicatif pays.
    const localNumber = digitsOnly.startsWith('229') && digitsOnly.length > 8
      ? digitsOnly.slice(3)
      : digitsOnly;
    const guardianAlt = !guardian && localNumber.length >= 8
      ? await this.prisma.guardian.findFirst({
          where: { tenantId, phone: { endsWith: localNumber.slice(-8) } },
          include: {
            studentGuardians: {
              take: 1,
              orderBy: [{ isPrimary: 'desc' }],
              include: { student: { select: { firstName: true, lastName: true } } },
            },
          },
        })
      : null;
    const resolved = guardian || guardianAlt;

    if (!resolved) {
      // ⭐ 2026-12-24 (demande promoteur) — CE NUMÉRO EST PEUT-ÊTRE CELUI D'UN
      //    MEMBRE DU PERSONNEL : le modèle compte_personnel_bienvenue_v1 (module
      //    RH) porte le MÊME bouton rapide. Essai de résolution staff (suffixe
      //    8 chiffres, même robustesse que les guardians) avant le repli
      //    « aucun compte trouvé ».
      const staffServed = await this.sendStaffCredentialsOnDemand(tenantId, fromDigits, e164).catch((e: any) => {
        this.logger.warn(`sendStaffCredentialsOnDemand(${tenantId || '?'}, ${e164}) : ${e?.message}`);
        return false;
      });
      if (staffServed) return;
      const notice =
        `Nous n'avons pas trouvé de compte lié à ce numéro. Merci de vous présenter au secrétariat ou de contacter l'école pour vérifier votre fiche.`;
      this.logger.warn(`[WHATSAPP IN] clic identifiants ${e164} (tenant ${tenantId}) : aucun responsable trouvé`);
      await this.inbox.sendAutoReply(tenantId, e164, notice).catch((e) =>
        this.logger.warn(`sendAutoReply (aucun responsable) ${e164} : ${e?.message}`),
      );
      await this.prisma.whatsappLog.create({
        data: {
          tenantId,
          category: 'COMMUNICATION',
          module: 'students',
          recipient: e164,
          recipientType: 'PARENT',
          message: `[identifiants à la demande] ${notice}`,
          status: 'SENT',
          provider: 'meta-cloud',
          sentAt: new Date(),
        },
      }).catch(() => undefined);
      return;
    }

    // 2. Régénérer le mot de passe (simple, communiquable) — même chaîne que
    //    l'envoi d'identifiants du module Élèves.
    const provisioned = await this.parentProvisioning.regeneratePasswordForGuardian(resolved.id).catch((e: any) => {
      this.logger.warn(`regeneratePasswordForGuardian(${resolved.id}) : ${e?.message}`);
      return { userId: '', password: null as string | null };
    });

    // 3. Construire le message libre avec les identifiants.
    const branding = await this.cloud.resolveBranding(tenantId);
    const schoolName = branding.schoolName || "l'établissement";
    const studentName = resolved.studentGuardians?.[0]?.student
      ? `${resolved.studentGuardians[0].student.firstName} ${resolved.studentGuardians[0].student.lastName}`
      : 'votre enfant';
    const parentName = `${resolved.firstName || ''} ${resolved.lastName || ''}`.trim();
    const phone = (resolved.phone || '').trim();
    const email = (resolved.email || '').trim();
    const identifier = phone || email || 'contactez l\'administration';
    const password = provisioned.password
      ? provisioned.password
      : 'contactez l\'administration (mot de passe indisponible)';

    const message = [
      `Bonjour ${parentName ? `Mme/M. *${parentName}*` : ''},`,
      '',
      `Voici les identifiants du compte parent de *${studentName}* chez *${schoolName}* :`,
      '',
      `Identifiant : *${identifier}*`,
      `Mot de passe : *${password}*`,
      '',
      `Téléchargez l'application Academia Helm : ${resolvePlayStoreUrl()}`,
      `Ouvrez l'application, sélectionnez votre école, puis le profil Parent/Élève, et connectez-vous avec ces accès.`,
      '',
      'Cordialement,',
      'Le secrétariat',
    ].join('\n');

    // 4. Envoi libre (fenêtre 24 h ouverte par le clic) + fil Helm Connect.
    await this.inbox.sendAutoReply(tenantId, e164, message).catch((e) =>
      this.logger.warn(`sendAutoReply (identifiants) ${e164} : ${e?.message}`),
    );
    await this.prisma.whatsappLog.create({
      data: {
        tenantId,
        category: 'COMMUNICATION',
        module: 'students',
        recipient: e164,
        recipientType: 'PARENT',
        recipientId: resolved.id,
        message: `[identifiants à la demande] ${message}`,
        status: 'SENT',
        provider: 'meta-cloud',
        sentAt: new Date(),
      },
    }).catch((e) =>
      this.logger.warn(`journal identifiants ${e164} (tenant ${tenantId || '?'}) : ${e?.message}`),
    );
    this.logger.log(
      `[WHATSAPP IN] identifiants envoyés à la demande → ${e164} (guardian ${resolved.id}, tenant ${tenantId})`,
    );
  }

  /**
   * ⭐ 2026-12-24 (demande promoteur) — IDENTIFIANTS DU PERSONNEL À LA DEMANDE
   * (bouton rapide « Recevoir mes identifiants » du modèle
   * compte_personnel_bienvenue_v1 — module RH > Administration).
   *
   * Meta interdit les mots de passe en clair dans un modèle (rejets automatiques
   * prouvés le 22/12 — même règle que les parents). Le membre du personnel
   * clique donc le bouton rapide : son message de clic ouvre la fenêtre de
   * service 24 h et CETTE méthode répond en message LIBRE avec :
   *   - l'identifiant de connexion (matricule pour un enseignant, sinon email) ;
   *   - le mot de passe RÉGÉNÉRÉ (bcrypt — politique forte : majuscule +
   *     minuscule + chiffres, copiable depuis la conversation WhatsApp).
   *
   * Robustesse numéro : même règle des SUFFIXES 8 chiffres que le flux parent
   * (Meta livre parfois 22995722234 alors que la base porte 2290195722234).
   * Sécurité : le mot de passe n'est régénéré QUE si le compte User du staff
   * appartient au tenant résolu (jamais de bascule cross-tenant depuis le
   * webhook — c'est une action administrative explicite dans le module RH).
   *
   * @returns true si le numéro a été servi comme membre du personnel (un staff
   *          a été trouvé — le repli « aucun compte trouvé » est court-circuité).
   */
  private async sendStaffCredentialsOnDemand(tenantId: string, fromDigits: string, e164: string): Promise<boolean> {
    if (!tenantId) return false;

    // 1. Résoudre le staff par numéro WhatsApp (suffixe 8 chiffres) + repli
    //    sans indicatif pays (exactement comme la résolution des guardians).
    const digitsOnly = (fromDigits || '').replace(/\D+/g, '');
    const suffix = digitsOnly.slice(-8);
    const phoneMatch = suffix.length === 8 ? { endsWith: suffix } : e164;
    let staff = await this.prisma.staff.findFirst({
      where: {
        tenantId,
        phone: phoneMatch,
        status: { in: ['ACTIVE', 'PENDING_SIGNATURE'] },
        roleType: { not: 'PROMOTEUR' },
      },
      select: {
        id: true, firstName: true, lastName: true, email: true, phone: true,
        roleType: true, tenantMatricule: true, globalMatricule: true, employeeNumber: true,
      },
    });
    if (!staff) {
      const localNumber = digitsOnly.startsWith('229') && digitsOnly.length > 8
        ? digitsOnly.slice(3)
        : digitsOnly;
      if (localNumber.length >= 8) {
        staff = await this.prisma.staff.findFirst({
          where: {
            tenantId,
            phone: { endsWith: localNumber.slice(-8) },
            status: { in: ['ACTIVE', 'PENDING_SIGNATURE'] },
            roleType: { not: 'PROMOTEUR' },
          },
          select: {
            id: true, firstName: true, lastName: true, email: true, phone: true,
            roleType: true, tenantMatricule: true, globalMatricule: true, employeeNumber: true,
          },
        });
      }
    }
    if (!staff) return false;

    this.logger.log(
      `[WHATSAPP IN] clic identifiants ${e164} (tenant ${tenantId}) : membre du personnel reconnu — ${staff.firstName} ${staff.lastName} (${staff.id})`,
    );

    // 2. Compte User du staff (adossé à l'email de la fiche RH).
    const normalizedEmail = (staff.email || '').trim().toLowerCase();
    if (!normalizedEmail) {
      const notice = `Votre fiche ne porte pas d'adresse email — contactez l'administration pour créer votre compte de connexion.`;
      await this.inbox.sendAutoReply(tenantId, e164, notice).catch(() => undefined);
      return true;
    }
    const user = await this.prisma.user.findFirst({
      where: { email: normalizedEmail },
      select: { id: true, tenantId: true, status: true, role: true },
    });
    if (!user || (user.tenantId && user.tenantId !== tenantId) || user.role === 'PARENT') {
      // Compte inexistant, rattaché à un AUTRE établissement, ou collision
      // d'email avec un compte parent (architecture multi-écoles) : on ne
      // touche à RIEN — action administrative requise dans le module RH.
      const notice = `Aucun compte de connexion actif trouvé pour ce numéro. Contactez l'administration de l'école pour vérifier votre compte.`;
      await this.inbox.sendAutoReply(tenantId, e164, notice).catch(() => undefined);
      await this.prisma.whatsappLog.create({
        data: {
          tenantId,
          category: 'COMMUNICATION',
          module: 'hr',
          recipient: e164,
          recipientType: 'STAFF',
          recipientId: staff.id,
          message: `[identifiants à la demande] ${notice}`,
          status: 'SENT',
          provider: 'meta-cloud',
          sentAt: new Date(),
        },
      }).catch(() => undefined);
      return true;
    }

    // 3. Mot de passe RÉGÉNÉRÉ (politique forte — 12 caractères, au moins une
    //    majuscule, une minuscule et un chiffre ; copiable depuis WhatsApp).
    //    Alphabet sans caractères ambigus (0/O, 1/l/I) pour la lecture.
    const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789';
    const pick = (chars: string) => chars[randomInt(chars.length)];
    let password = Array.from({ length: 12 }, () => pick(alphabet)).join('');
    if (!/[A-Z]/.test(password)) password = pick('ABCDEFGHJKLMNPQRSTUVWXYZ') + password.slice(1);
    if (!/[a-z]/.test(password)) password = password.slice(0, 6) + pick('abcdefghijkmnopqrstuvwxyz') + password.slice(7);
    if (!/[0-9]/.test(password)) password = password.slice(0, 9) + pick('23456789') + password.slice(10);
    await this.prisma.user.update({
      where: { id: user.id },
      data: { passwordHash: await bcrypt.hash(password, 10), status: 'active' },
    });
    this.logger.log(`🔐 Mot de passe staff régénéré (clic WhatsApp) : user ${user.id} (${normalizedEmail})`);

    // 4. Message libre avec les identifiants (fenêtre 24 h ouverte par le clic).
    const branding = await this.cloud.resolveBranding(tenantId);
    const schoolName = branding.schoolName || "l'établissement";
    const staffName = `${staff.firstName || ''} ${staff.lastName || ''}`.trim();
    const isTeacher = staff.roleType === 'TEACHER';
    const identifier = isTeacher
      ? (staff.tenantMatricule || staff.globalMatricule || staff.employeeNumber || normalizedEmail)
      : normalizedEmail;
    const subdomain = (branding.schoolSubdomain || '').trim();
    const loginUrl = subdomain
      ? `https://${subdomain}.academiahelm.com/login`
      : 'https://academiahelm.com/login';

    const message = [
      `Bonjour ${staffName ? `Mme/M. *${staffName}*` : ''},`,
      '',
      `Voici vos identifiants de connexion chez *${schoolName}* :`,
      '',
      `Identifiant : *${identifier}*`,
      `Mot de passe : *${password}*`,
      '',
      `Connectez-vous sur le site de l'école : ${loginUrl}`,
      `Ou dans l'application mobile Academia Helm (profil École${isTeacher ? ' / Enseignant' : ''}).`,
      '',
      'Pour la sécurité de votre compte, changez ce mot de passe après votre première connexion.',
      '',
      'Cordialement,',
      'La Direction',
    ].join('\n');

    // 5. Envoi libre + fil Helm Connect + journal.
    await this.inbox.sendAutoReply(tenantId, e164, message).catch((e) =>
      this.logger.warn(`sendAutoReply (identifiants staff) ${e164} : ${e?.message}`),
    );
    await this.prisma.whatsappLog.create({
      data: {
        tenantId,
        category: 'COMMUNICATION',
        module: 'hr',
        recipient: e164,
        recipientType: 'STAFF',
        recipientId: staff.id,
        message: `[identifiants à la demande] ${message}`,
        status: 'SENT',
        provider: 'meta-cloud',
        sentAt: new Date(),
      },
    }).catch((e) =>
      this.logger.warn(`journal identifiants staff ${e164} (tenant ${tenantId || '?'}) : ${e?.message}`),
    );
    this.logger.log(
      `[WHATSAPP IN] identifiants du personnel envoyés à la demande → ${e164} (staff ${staff.id}, tenant ${tenantId})`,
    );
    return true;
  }

  /**
   * Tenant le plus probable pour un numéro.
   *
   * ⭐ 2026-12-22 (retour promoteur « rien n'arrive dans Helm Connect ») —
   *    L'ordre historique (optin d'abord) pouvait envoyer la réponse au
   *    MAUVAIS tenant : un optin vieux de semaines sur une autre école
   *    l'emportait sur la conversation ACTIVE de l'école qui vient d'envoyer
   *    un bulletin. Nouvel ordre :
   *
   *    1. école qui a envoyé le dernier message Cloud (72 h) à ce numéro —
   *       c'est LA conversation en cours (le parent répond à CE message) ;
   *    2. optin le plus récent (comportement historique) ;
   *    3. dernier message Cloud quelconque (repli élargi) ;
   *    4. première école (jamais utilisé en pratique).
   */
  private async resolveTenantForPhone(digits: string): Promise<string> {
    const e164 = `+${digits.replace(/\+/g, '')}`;
    // ⭐ 2026-12-22 (v2 — CAUSE RACINE TROUVÉE) — MÊME NUMÉRO, DEUX FORMATS :
    //    Meta livre le numéro SANS le « 01 » mobile local (ex. 22995722234,
    //    visible dans les wamids entrants) alors que l'école a saisi le
    //    nouveau format (2290195722234). La recherche EXACTE échouait pour
    //    TOUTES les réponses parents → repli « première école » → l'entrant
    //    partait au mauvais tenant : inbox Helm Connect vide + pas d'auto-
    //    réponse. La correspondance se fait désormais par SUFFIXE des 8
    //    derniers chiffres (identifiant unique d'un mobile après indicatif) :
    //    22995722234 et +2290195722234 partagent le suffixe 95722234.
    const digitsOnly = digits.replace(/\D+/g, '');
    const suffix = digitsOnly.slice(-8);
    const suffixRecipient: any = suffix.length === 8 ? { endsWith: suffix } : e164;
    const suffixPhone: any = suffix.length === 8 ? { endsWith: suffix } : e164;
    // 1. Conversation active : dernier envoi Cloud récent vers ce parent.
    const active = await this.prisma.whatsappLog.findFirst({
      where: {
        recipient: suffixRecipient,
        provider: 'meta-cloud',
        status: { in: ['SENT', 'DELIVERED', 'READ', 'ACCEPTED'] },
        createdAt: { gte: new Date(Date.now() - 72 * 3600 * 1000) },
      },
      orderBy: { createdAt: 'desc' },
      select: { tenantId: true },
    });
    if (active?.tenantId) return active.tenantId;
    // 2. Optin le plus récent.
    const optin = await this.prisma.whatsappOptin.findFirst({
      where: { phone: suffixPhone },
      orderBy: { optedInAt: 'desc' },
      select: { tenantId: true },
    });
    if (optin) return optin.tenantId;
    // 3. Repli élargi : dernier message Cloud reçu par ce parent.
    const log = await this.prisma.whatsappLog.findFirst({
      where: { recipient: suffixRecipient, provider: 'meta-cloud' },
      orderBy: { createdAt: 'desc' },
      select: { tenantId: true },
    });
    if (log) return log.tenantId;
    // 4. Dernier repli : première école (jamais utilisé en pratique).
    const t = await this.prisma.tenant.findFirst({ select: { id: true } });
    return t?.id ?? '';
  }
}
