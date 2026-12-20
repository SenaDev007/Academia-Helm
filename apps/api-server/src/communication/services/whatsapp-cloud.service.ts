/**
 * ============================================================================
 * WHATSAPP CLOUD SERVICE — Service central d'envoi (CDC YEHI OR Tech §5, §15)
 * ============================================================================
 *
 * Toute notification WhatsApp de l'application passe par `WhatsAppCloudService.send()`
 * avec tenantId, module, templateKey, to, variables. Aucun module n'appelle Meta
 * directement. Étapes d'un envoi (CDC §5) :
 *
 *   1. Vérifier le consentement du parent et l'absence de désinscription (STOP).
 *   2. Vérifier que le modèle existe, qu'il est approuvé et dans la bonne langue.
 *   3. Calculer le coût en crédits selon la catégorie déclarée du modèle.
 *   4. Réserver les crédits dans une transaction atomique (§7). Solde insuffisant :
 *      statut bloqué_quota, aucun appel à Meta, WHATSAPP_QUOTA_EXCEEDED renvoyé.
 *   5. Mettre le message en file (table whatsapp_logs, worker dédié) avec limite
 *      de débit globale et 6 s minimum entre deux messages au même destinataire.
 *   6. Appeler l'API Meta. Succès : enregistrer le wamid, statut accepté.
 *      Échec : appliquer la table des erreurs et libérer la réservation.
 *   7. Sur les webhooks : delivered débite définitivement selon la catégorie
 *      réellement facturée, failed libère la réservation.
 *
 * Modes (env WHATSAPP_CLOUD_MODE) :
 *   - `simulation` (défaut) : Meta est simulé — un wamid SIM.xxx est produit et
 *     les webhooks peuvent être injectés pour tester toute la chaîne sans
 *     credentials. Permet la mise en service progressive de chaque école.
 *   - `live` : appels réels https://graph.facebook.com/{WHATSAPP_API_VERSION}/…
 *     jeton permanent WHATSAPP_ACCESS_TOKEN uniquement (jamais en dur, §14.5).
 *
 * Numéro émetteur : sélectionné dans `whatsapp_senders` selon le pays de l'école
 * (CDC §17.6) avec repli sur la ligne par défaut puis sur les variables d'env.
 * ============================================================================
 */

import { Injectable, Logger } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { PrismaService } from '../../database/prisma.service';
import { WhatsappQuotaService } from './whatsapp-quota.service';
import { WhatsappPhoneService } from './whatsapp-phone.service';
import { WhatsAppQueueSignalService } from './whatsapp-queue-signal.service';
import {
  WhatsAppContactResolverService,
  CONTACT_AWARE_MODULES,
} from './whatsapp-contact-resolver.service';
import {
  getCloudTemplate,
  buildCloudSendComponents,
  renderCloudTemplateBody,
} from './whatsapp-cloud-templates';

/** Statuts de vie d'un message Cloud. */
export const WA_STATUS = {
  QUEUED: 'QUEUED',
  SENDING: 'SENDING',
  ACCEPTED: 'ACCEPTED', // wamid reçu de Meta (accusé d'acceptation, pas de livraison)
  SENT: 'SENT', // webhook
  DELIVERED: 'DELIVERED',
  READ: 'READ',
  FAILED: 'FAILED',
  BLOCKED_QUOTA: 'BLOCKED_QUOTA',
  BLOCKED_OPTOUT: 'BLOCKED_OPTOUT',
  INVALID_NUMBER: 'INVALID_NUMBER',
} as const;

export interface CloudSendParams {
  tenantId: string;
  /** finance | exams | pedagogy | students | hr | communication */
  module: string;
  templateKey: string;
  /** Numéro brut du destinataire (parent). */
  to: string;
  /** Variables du corps par nom (var_1…) ou position (1…). */
  variables: Record<string, string>;
  recipientName?: string;
  recipientType?: string; // PARENT | STAFF | ...
  recipientId?: string;
  relatedEntityId?: string;
  relatedEntityType?: string;
  triggeredBy?: string; // SYSTEM | STAFF | AUTOMATION
  triggeredByUserId?: string;
  urgent?: boolean;
  /** ⭐ 2026-12-20 — contexte de résolution du contact DYNAMIQUE (module/niveau)
   *  (directive promoteur : comptable/secrétaire comptable du niveau en finance,
   *  secrétaire en scolarité, directeur du niveau pour les bulletins, recruteur
   *  ou promoteur en RH — voir WhatsAppContactResolverService). */
  contactContext?: { studentId?: string; schoolLevelId?: string };
}

export interface CloudSendResult {
  success: boolean;
  status: string;
  logId?: string;
  error?: string;
  errorCode?: string;
  /** Invitation à activer un plan (CDC §12.1). */
  needsPlan?: boolean;
}

export interface MetaErrorInfo {
  code: string;
  message: string;
  /** true → réessayer plus tard (garde en file), false → échec définitif (libère). */
  retryable: boolean;
}

/**
 * Table de correspondance des erreurs Meta (CDC §2.7) :
 * statut du message, relance ou non, texte d'alerte pour l'administrateur.
 */
const META_ERROR_TABLE: Record<string, MetaErrorInfo> = {
  '131026': { code: '131026', message: 'Numéro absent de WhatsApp — proposer le repli par e-mail', retryable: false },
  '131047': { code: '131047', message: "Fenêtre de 24 heures expirée sans modèle approuvé", retryable: false },
  '131048': { code: '131048', message: 'Limite anti-spam atteinte', retryable: true },
  '131049': { code: '131049', message: 'Meta refuse de délivrer un message marketing à ce parent', retryable: false },
  '131056': { code: '131056', message: 'Trop de messages vers le même parent (espacement 6 s insuffisant)', retryable: true },
  '131042': { code: '131042', message: 'Problème de paiement du compte Meta WhatsApp Business', retryable: true },
  '132000': { code: '132000', message: 'Variables du modèle incorrectes', retryable: false },
  '132001': { code: '132001', message: 'Modèle introuvable', retryable: false },
  '130429': { code: '130429', message: 'Débit dépassé (limite de messagerie Meta)', retryable: true },
};

export function mapMetaError(code: string | number | undefined, raw?: string): MetaErrorInfo {
  const key = code != null ? String(code) : '';
  if (key && META_ERROR_TABLE[key]) return META_ERROR_TABLE[key];
  return {
    code: key || 'UNKNOWN',
    message: raw?.slice(0, 300) || 'Erreur Meta inconnue',
    retryable: false,
  };
}

@Injectable()
export class WhatsAppCloudService {
  private readonly logger = new Logger(WhatsAppCloudService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly config: ConfigService,
    private readonly quota: WhatsappQuotaService,
    private readonly phone: WhatsappPhoneService,
    // ⭐ Audit sommeil Neon (2026-12-20) : signal événementiel vers le worker
    //    à chaque enfilage — remplace le polling 2 s (docs/NEON-COST-AUDIT.md §7).
    private readonly queueSignal: WhatsAppQueueSignalService,
    private readonly contactResolver: WhatsAppContactResolverService,
  ) {}

  /** simulation (défaut) | live. */
  get mode(): 'simulation' | 'live' {
    return (this.config.get<string>('WHATSAPP_CLOUD_MODE', 'simulation') as any) === 'live' ? 'live' : 'simulation';
  }

  get enabled(): boolean {
    return this.config.get<string>('WHATSAPP_CLOUD_ENABLED', 'true') !== 'false';
  }

  get apiVersion(): string {
    return this.config.get<string>('WHATSAPP_API_VERSION', 'v25.0');
  }

  /* ═══════════════════════ ENVOI (chaîne CDC §5) ═══════════════════════ */

  async send(params: CloudSendParams): Promise<CloudSendResult> {
    if (!this.enabled) {
      return { success: false, status: 'DISABLED', error: 'Service WhatsApp Cloud désactivé (WHATSAPP_CLOUD_ENABLED=false)' };
    }

    const templateDef = getCloudTemplate(params.templateKey);
    if (!templateDef) {
      return { success: false, status: 'FAILED', error: `Modèle inconnu : ${params.templateKey}` };
    }

    /* ── 0. Numéro destinataire : normalisation multi-pays (CDC §17) ── */
    const countryIso = await this.phone.resolveTenantCountryIso(params.tenantId);
    const normalized = this.phone.normalize(params.to, countryIso);
    if (!normalized.ok || !normalized.e164) {
      await this.persistBlocked(params, templateDef, WA_STATUS.INVALID_NUMBER, normalized.reason || 'Numéro invalide');
      return { success: false, status: WA_STATUS.INVALID_NUMBER, error: normalized.reason };
    }

    /* ── 1. Consentement + désinscription (CDC §5.1, §12.7) ── */
    const optin = await this.assertOptin(params.tenantId, normalized.e164);
    if (!optin.ok) {
      await this.persistBlocked(params, templateDef, WA_STATUS.BLOCKED_OPTOUT, optin.reason!);
      return { success: false, status: WA_STATUS.BLOCKED_OPTOUT, error: optin.reason };
    }

    /* ── 2. Modèle approuvé dans la bonne langue (CDC §5.2) ── */
    const templateRow = await this.prisma.whatsappTemplate.findUnique({
      where: { templateKey: params.templateKey },
    });
    const metaStatus = templateRow?.metaStatus ?? 'PENDING';
    if (this.mode === 'live' && metaStatus !== 'APPROVED') {
      return {
        success: false,
        status: 'FAILED',
        error: `Modèle ${params.templateKey} non approuvé par Meta (statut : ${metaStatus}). Synchronisez les modèles depuis l'onglet WhatsApp.`,
        errorCode: '132001',
      };
    }

    /* ── 2.bis Modèles avec PDF joint (header DOCUMENT) : pièce jointe OBLIGATOIRE ──
     * ⭐ FIX #132012 (test réel CSP 20/12) — Meta rejette « (#132012) Parameter
     * format does not match format in the created template » quand le composant
     * header est absent. On échoue ICI, AVANT la réservation de crédits, avec un
     * message explicite — aucun message voué à l'échec en file. */
    if (
      templateDef.headerType === 'DOCUMENT' &&
      !params.variables.__header_document_handle &&
      !params.variables.__header_document_link
    ) {
      await this.persistBlocked(params, templateDef, WA_STATUS.FAILED,
        'Pièce jointe PDF indisponible — le modèle exige un document en en-tête');
      return {
        success: false,
        status: WA_STATUS.FAILED,
        error: 'Pièce jointe PDF indisponible : le message exige le document en en-tête. Réessayez ou contactez l\'administration.',
        errorCode: 'HEADER_DOCUMENT_MISSING',
      };
    }

    /* ── 3. Coût en crédits selon la catégorie déclarée (CDC §5.3) ── */
    const cost = templateRow?.creditCost ?? templateDef.creditCost;

    /* ── 4. Essais gratuits puis réservation atomique (CDC §5.4, §7) ──
     * ⭐ 2026-12-07 (retour promoteur) : À CHAQUE abonnement, 2 essais GRATUITS
     * d'envoi par API Cloud. Ils partent EN PREMIER (1 essai = 1 message réel
     * sans consommation de crédits) ; ensuite seulement le quota payé est
     * réservé. Si aucun essai et aucun crédit → envoi bloqué, aucun appel Meta. */
    const snapshot = await this.quota.getSnapshot(params.tenantId);
    let trialSend = false;
    if (snapshot.hasSubscription && (snapshot.trialSendsRemaining ?? 0) > 0) {
      trialSend = await this.quota.consumeTrialSend(params.tenantId);
    }
    if (!trialSend && (!snapshot.hasSubscription || snapshot.status === 'EXPIRED' || snapshot.status === 'NONE')) {
      await this.persistBlocked(params, templateDef, WA_STATUS.BLOCKED_QUOTA, 'Aucun plan WhatsApp actif — activez un plan dans Paramètres');
      return {
        success: false,
        status: WA_STATUS.BLOCKED_QUOTA,
        needsPlan: true,
        error: "Aucun plan WhatsApp actif pour cette école. Activez un plan dans Paramètres → WhatsApp.",
        errorCode: 'WHATSAPP_QUOTA_EXCEEDED',
      };
    }
    const reservation = trialSend
      ? { ok: true, remaining: snapshot.remaining }
      : await this.quota.reserveCredits(params.tenantId, cost);
    if (!trialSend && !reservation.ok) {
      await this.persistBlocked(params, templateDef, WA_STATUS.BLOCKED_QUOTA, 'Quota WhatsApp atteint — crédits épuisés');
      return {
        success: false,
        status: WA_STATUS.BLOCKED_QUOTA,
        needsPlan: true,
        error: 'Quota WhatsApp atteint : achetez des crédits ou changez de plan (Paramètres → WhatsApp).',
        errorCode: 'WHATSAPP_QUOTA_EXCEEDED',
      };
    }

    /* ── 5. Mise en file (worker : débit, espacement, fenêtre) (CDC §5.5) ── */
    const branding = await this.resolveBranding(params.tenantId);
    // ⭐ 2026-12-07 — purge du marqueur d'essai entrant (un renvoi est re-jugé
    // à l'étape 4 : jamais hérité du message d'origine).
    const incomingVars: Record<string, string> = { ...params.variables };
    delete incomingVars.__trial_send;
    // ⭐ 2026-12-20 — CONTACT DYNAMIQUE par module/niveau (directive promoteur) :
    //    le numéro affiché (« WhatsApp de l'école » / « Appeler l'école ») est
    //    celui du bon interlocuteur selon le module émetteur et le niveau
    //    scolaire de l'élève (RH : secrétaire comptable / comptable / secrétaire
    //    / directeur / recruteur-promoteur). Une valeur passée explicitement
    //    par l'appelant reste prioritaire ; sinon repli numéro de l'école.
    let contactWhatsappLink = params.variables.school_whatsapp_link || '';
    let contactPhoneDisplay = params.variables.school_phone_number || '';
    if (CONTACT_AWARE_MODULES.includes(params.module)
        && (!contactWhatsappLink || !contactPhoneDisplay)) {
      const contact = await this.contactResolver.resolve({
        tenantId: params.tenantId,
        module: params.module,
        studentId: params.contactContext?.studentId,
        schoolLevelId: params.contactContext?.schoolLevelId,
      }).catch(() => null);
      if (contact) {
        if (!contactWhatsappLink) contactWhatsappLink = contact.whatsappLink;
        if (!contactPhoneDisplay) contactPhoneDisplay = contact.phoneDisplay;
      }
    }
    const fullVariables: Record<string, string> = {
      ...incomingVars,
      // CDC §10 + catalogue v2.1 : nom de l'école + contacts injectés
      // automatiquement (bloc contact école + bouton « Consulter le site »).
      school_name: params.variables.school_name || branding.schoolName,
      contact_ecole: params.variables.contact_ecole || contactPhoneDisplay || branding.schoolPhoneDisplay,
      school_whatsapp_link: contactWhatsappLink || branding.schoolWhatsappLink,
      school_phone_number: contactPhoneDisplay || branding.schoolPhoneDisplay,
      school_subdomain: params.variables.school_subdomain || branding.schoolSubdomain,
    };
    const messagePreview = renderCloudTemplateBody(templateDef, fullVariables);

    const log = await this.prisma.whatsappLog.create({
      data: {
        tenantId: params.tenantId,
        category: templateDef.category === 'MARKETING' ? 'COMMUNICATION' : 'SYSTEM',
        subCategory: params.module,
        module: params.module,
        recipient: normalized.e164,
        recipientName: params.recipientName,
        recipientType: params.recipientType ?? 'PARENT',
        recipientId: params.recipientId,
        fromPhone: branding.senderPhoneDisplay,
        message: messagePreview,
        templateId: templateDef.metaName,
        templateKey: params.templateKey,
        templateLanguage: templateDef.language,
        categoryDeclared: templateDef.category,
        status: WA_STATUS.QUEUED,
        provider: 'meta-cloud',
        // ⭐ 2026-12-07 — essai gratuit : 0 crédit réservé → aucun débit au
        // webhook delivered (1 essai = 1 message sans consommation de crédits).
        creditsReserved: trialSend ? 0 : cost,
        variables: {
          ...fullVariables,
          __button_suffix: branding.schoolPhoneSuffix,
          // ⭐ 2026-12-07 — marqueur d'essai gratuit : le webhook « delivered »
          // saute le débit de crédits pour ce message (lecture par le contrôleur).
          ...(trialSend ? { __trial_send: '1' } : {}),
        } as any,
        triggeredBy: params.triggeredBy ?? 'SYSTEM',
        triggeredByUserId: params.triggeredByUserId,
        relatedEntityId: params.relatedEntityId,
        relatedEntityType: params.relatedEntityType,
        urgent: params.urgent ?? false,
      },
    });

    // Trace la réservation dans le journal (append-only).
    await this.quota.appendLedger({
      tenantId: params.tenantId,
      type: 'reserve',
      credits: trialSend ? 0 : cost,
      messageId: log.id,
      category: templateDef.category,
      balanceAfter: reservation.remaining ?? 0,
      note: trialSend
        ? `Essai gratuit API Cloud (2 offerts par abonnement) — ${params.templateKey}`
        : `Réservation ${params.templateKey}`,
    });

    // ⭐ Audit sommeil Neon (2026-12-20) : drain immédiat piloté par événement
    //    (le worker ne poll plus la file toutes les 2 s).
    this.queueSignal.notify();

    return { success: true, status: WA_STATUS.QUEUED, logId: log.id };
  }

  /**
   * Consentement du parent (CDC §5.1, §11.2).
   * - STOP n'importe quand → bloqué, plus rien ne part (§12.7).
   * - Un envoi effectué par l'école depuis l'application vaut consentement de
   *   source « envoi_ecole » (les écoles joignent déjà leurs parents sur WhatsApp) ;
   *   la désinscription reste immédiate et globale par numéro.
   */
  private async assertOptin(tenantId: string, e164: string): Promise<{ ok: boolean; reason?: string }> {
    const globalOptout = await this.prisma.whatsappOptin.findFirst({
      where: { phone: e164, optedOutAt: { not: null } },
      select: { id: true },
    });
    if (globalOptout) {
      return { ok: false, reason: 'Parent désinscrit (STOP) — plus aucun envoi WhatsApp' };
    }
    const existing = await this.prisma.whatsappOptin.findUnique({
      where: { tenantId_phone: { tenantId, phone: e164 } },
    });
    if (existing) return { ok: true };
    // Consentement de source école, daté et traçable (CDC §11.2 : date + source).
    await this.prisma.whatsappOptin.create({
      data: { tenantId, phone: e164, source: 'envoi_ecole', optedInAt: new Date() },
    }).catch(() => undefined);
    return { ok: true };
  }

  /** Numéro de l'école + nom (variables des modèles, CDC §10) + émetteur Meta. */
  async resolveBranding(tenantId: string): Promise<{
    schoolName: string;
    schoolPhoneDisplay: string;
    schoolPhoneSuffix: string;
    senderPhoneDisplay: string;
    schoolSubdomain: string;
    schoolWhatsappLink: string;
  }> {
    let schoolName = 'L\u2019établissement';
    let schoolPhoneDisplay = '';
    let schoolSubdomain = '';
    try {
      // ⭐ FIX « Consulter le site » (retour promoteur 20/12) — le bouton des
      //    modèles pointe vers https://app.academiahelm.com/s/<sous-domaine>
      //    qui redirige vers https://<sous-domaine>.academiahelm.com. Le vrai
      //    sous-domaine est celui du TENANT (tenants.subdomain, ex.
      //    csp-mon-avenir-plus-ndali) — PAS un slug recalculé du sigle :
      //    « cspmonavenirplusndali » ne correspond à aucun site → bouton mort.
      const tenant = await this.prisma.tenant.findUnique({
        where: { id: tenantId },
        select: { subdomain: true, slug: true },
      }).catch(() => null);
      if (tenant?.subdomain) schoolSubdomain = tenant.subdomain;
      else if (tenant?.slug) schoolSubdomain = tenant.slug;
      const profile = await this.prisma.tenantIdentityProfile.findFirst({
        where: { tenantId, isActive: true },
        orderBy: { version: 'desc' },
        select: { schoolName: true, schoolAcronym: true, whatsapp: true, phonePrimary: true },
      });
      if (profile?.schoolName) schoolName = profile.schoolAcronym || profile.schoolName;
      // Repli : sigle de l'école en minuscules si le tenant n'a pas de
      // sous-domaine renseigné (ex. CSPEB → cspeb).
      if (!schoolSubdomain) {
        const slugSrc = profile?.schoolAcronym || profile?.schoolName || '';
        schoolSubdomain = slugSrc.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[^a-z0-9]+/g, '').slice(0, 30);
      }
      const rawPhone = profile?.whatsapp || profile?.phonePrimary || '';
      if (rawPhone) {
        const iso = await this.phone.resolveTenantCountryIso(tenantId);
        const norm = this.phone.normalize(rawPhone, iso);
        if (norm.ok && norm.e164) {
          schoolPhoneDisplay = norm.e164;
        }
      }
    } catch (e: any) {
      this.logger.warn(`resolveBranding(${tenantId}) : ${e?.message}`);
    }

    // Émetteur : whatsapp_senders par pays (CDC §17.6) → défaut → env.
    let senderPhoneDisplay = '';
    try {
      const iso = await this.phone.resolveTenantCountryIso(tenantId);
      const sender = (await this.prisma.whatsappSender.findFirst({
        where: { countryIso: iso, status: 'ACTIVE' },
      })) ?? (await this.prisma.whatsappSender.findFirst({ where: { isDefault: true } }));
      const envPhone = this.config.get<string>('WHATSAPP_SENDER_PHONE', '');
      senderPhoneDisplay = sender?.phone || envPhone || '';
    } catch (e: any) {
      this.logger.warn(`resolveBranding sender(${tenantId}) : ${e?.message}`);
    }

    const suffix = (schoolPhoneDisplay || senderPhoneDisplay || '').replace(/\+/g, '');
    return {
      schoolName,
      schoolPhoneDisplay,
      schoolPhoneSuffix: suffix,
      senderPhoneDisplay,
      schoolSubdomain,
      schoolWhatsappLink: suffix ? `https://wa.me/${suffix}` : '',
    };
  }

  /** Message bloqué tracé (quota/consentement/numéro) — jamais perdu (CDC §4.7, §7.5). */
  private async persistBlocked(
    params: CloudSendParams,
    templateDef: { metaName: string; category: string; language: string; bodyText: string },
    status: string,
    reason: string,
  ): Promise<void> {
    try {
      await this.prisma.whatsappLog.create({
        data: {
          tenantId: params.tenantId,
          category: 'SYSTEM',
          subCategory: params.module,
          module: params.module,
          recipient: params.to,
          recipientName: params.recipientName,
          recipientType: params.recipientType ?? 'PARENT',
          recipientId: params.recipientId,
          message: renderCloudTemplateBody(templateDef as any, params.variables),
          templateId: templateDef.metaName,
          templateKey: params.templateKey,
          templateLanguage: templateDef.language,
          categoryDeclared: templateDef.category,
          status,
          blockedReason: reason,
          provider: 'meta-cloud',
          triggeredBy: params.triggeredBy ?? 'SYSTEM',
          triggeredByUserId: params.triggeredByUserId,
          relatedEntityId: params.relatedEntityId,
          relatedEntityType: params.relatedEntityType,
          urgent: params.urgent ?? false,
        },
      });
    } catch (e: any) {
      this.logger.warn(`persistBlocked : ${e?.message}`);
    }
  }

  /* ═══════════════════════ APPEL META (worker) ══════════════════════════ */

  /**
   * ⭐ 2026-12-20 — UPLOAD RESUMABLE d'un PDF RÉEL à joindre au message
   * (header DOCUMENT des modèles _pdf : bulletin_published_pdf,
   * recu_paiement_pdf, recu_boutique_pdf, recapitulatif_pedagogique_pdf).
   * Flux Meta (même API que les échantillons de création) :
   *   (1) POST /{WABA}/uploads?file_length=&file_type= → { id: "upload:…" }
   *   (2) POST /{upload:id} + binaire (Authorization: OAuth …, file_offset: 0)
   *       → { h: "4::…" } — handle à passer via variables.__header_document_handle.
   * Retourne null si l'upload échoue (l'appelant continue sans header —
   * l'erreur Meta #132000 sera tracée dans l'historique).
   */
  async uploadDocumentHandle(
    buffer: Buffer,
    filename: string,
    mime = 'application/pdf',
  ): Promise<string | null> {
    const token = this.config.get<string>('WHATSAPP_ACCESS_TOKEN', '');
    const wabaId = this.config.get<string>('WHATSAPP_WABA_ID', '');
    if (!token || !wabaId || !buffer?.length) return null;
    try {
      const sessRes = await fetch(
        `https://graph.facebook.com/${this.apiVersion}/${wabaId}/uploads?file_name=${encodeURIComponent(filename)}&file_length=${buffer.length}&file_type=${encodeURIComponent(mime)}`,
        { method: 'POST', headers: { Authorization: `Bearer ${token}` } },
      );
      const sess: any = await sessRes.json();
      const uploadId: string | undefined = sess?.id;
      if (!uploadId) {
        this.logger.warn(`uploadDocumentHandle : session refusée (${JSON.stringify(sess).slice(0, 200)})`);
        return null;
      }
      const upRes = await fetch(`https://graph.facebook.com/${this.apiVersion}/${uploadId}`, {
        method: 'POST',
        headers: { Authorization: `OAuth ${token}`, 'file_offset': '0' },
        body: new Uint8Array(buffer),
      });
      const up: any = await upRes.json();
      if (!up?.h) {
        this.logger.warn(`uploadDocumentHandle : binaire refusé (${JSON.stringify(up).slice(0, 200)})`);
        return null;
      }
      return String(up.h);
    } catch (e: any) {
      this.logger.warn(`uploadDocumentHandle : ${e?.message}`);
      return null;
    }
  }

  /* ═══════════ FILTRE CONTACTS META (avis Meta AI du 20/12) ═══════════
   *
   * Les numéros NON WhatsApp déclenchent Undeliverable / erreur 131026 chez
   * Meta — le message n'est jamais livré (aucun crédit facturé côté Meta,
   * mais un upload PDF et un envoi gaspillés côté école). Meta recommande la
   * pré-validation : POST /{phone_number_id}/contacts avec
   * { blocking: "wait", contacts: [numéro], force_check: true } → statut
   * « valid » / « invalid ».
   *
   * Intégration :
   *   1. gate AVANT le POST /messages dans callMeta (statut INVALID_NUMBER,
   *      crédits libérés, numéro consigné dans whatsapp_invalid_numbers) ;
   *   2. relecture du registre whatsapp_invalid_numbers AVANT l'appel contacts
   *      (numéro déjà détecté → blocage immédiat, aucune tentative Meta) ;
   *   3. gate identique dans l'envoi de test (Paramètres → WhatsApp).
   * AUCUNE nouvelle tentative automatique vers un numéro hors WhatsApp.
   * Le registre alimentera le sous-onglet « Numéros non WhatsApp ».
   */

  /**
   * Pré-validation d'un numéro auprès de Meta (contacts, blocking=wait).
   * Fail-open : si Meta est injoignable (réseau/timeout/droit), on laisse
   * passer l'envoi pour ne jamais bloquer la production — l'erreur 131026
   * restera visible dans l'Historique le cas échéant.
   */
  async checkMetaContact(
    phoneNumberId: string,
    to: string,
  ): Promise<{ checked: boolean; valid: boolean; status: string | null; error?: string }> {
    const token = this.config.get<string>('WHATSAPP_ACCESS_TOKEN', '');
    const phone = String(to || '').replace(/\+/g, '').trim();
    if (!token || !phoneNumberId || !phone) {
      return { checked: false, valid: true, status: null, error: 'configuration/jeton manquant' };
    }
    try {
      const controller = new AbortController();
      const timeout = setTimeout(() => controller.abort(), 15000);
      const res = await fetch(`https://graph.facebook.com/${this.apiVersion}/${phoneNumberId}/contacts`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${token}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ blocking: 'wait', contacts: [phone], force_check: true }),
        signal: controller.signal,
      });
      clearTimeout(timeout);
      const txt = await res.text();
      let parsed: any = {};
      try { parsed = JSON.parse(txt); } catch { /* corps non JSON */ }
      if (!res.ok) {
        return { checked: false, valid: true, status: null, error: `Meta contacts ${res.status} : ${txt.slice(0, 200)}` };
      }
      const contact = parsed?.contacts?.[0];
      const status = String(contact?.status || '').toLowerCase();
      return { checked: true, valid: status === 'valid', status: status || null };
    } catch (e: any) {
      return { checked: false, valid: true, status: null, error: e?.message };
    }
  }

  /** Contexte élève/classe extrait au mieux des variables du modèle (onglet « Numéros non WhatsApp »). */
  private extractStudentContext(variables: Record<string, string> | null | undefined): { studentName?: string; className?: string } {
    const vars = variables || {};
    const pick = (...keys: string[]): string | undefined => {
      for (const k of keys) {
        const v = vars[k];
        if (v !== undefined && v !== null && String(v).trim()) return String(v).trim();
      }
      return undefined;
    };
    return {
      studentName: pick('eleve', 'student_name', 'nom_eleve', 'candidate_name', 'employee_name', 'teacher_name', 'parent_name'),
      className: pick('classe', 'class_name', 'niveau'),
    };
  }

  /** Consigne (upsert) d'un numéro détecté hors WhatsApp — attempts incrémentés si déjà connu. */
  async recordInvalidNumber(
    tenantId: string,
    phone: string,
    opts: { templateKey?: string; metaName?: string; studentName?: string; className?: string; metaStatus?: string; reason?: string } = {},
  ): Promise<void> {
    const digits = String(phone || '').replace(/\+/g, '').trim();
    if (!tenantId || !digits) return;
    try {
      await this.prisma.whatsappInvalidNumber.upsert({
        where: { tenantId_phone: { tenantId, phone: digits } },
        create: {
          tenantId,
          phone: digits,
          templateKey: opts.templateKey ?? null,
          metaName: opts.metaName ?? null,
          studentName: opts.studentName ?? null,
          className: opts.className ?? null,
          metaStatus: opts.metaStatus ?? 'invalid',
          reason: opts.reason ?? 'not_whatsapp',
        },
        update: {
          attempts: { increment: 1 },
          lastAttemptAt: new Date(),
          templateKey: opts.templateKey ?? undefined,
          metaName: opts.metaName ?? undefined,
          studentName: opts.studentName ?? undefined,
          className: opts.className ?? undefined,
          metaStatus: opts.metaStatus ?? undefined,
        },
      });
    } catch (e: any) {
      this.logger.warn(`recordInvalidNumber : ${e?.message}`);
    }
  }

  /** Gate complet d'un destinataire : registre local puis pré-check Meta contacts. */
  async guardRecipientContact(
    tenantId: string,
    recipient: string,
    phoneNumberId: string,
    ctx: { templateKey?: string; metaName?: string; variables?: Record<string, string> } = {},
  ): Promise<{ ok: boolean; error?: string; reason?: string; contactChecked?: boolean; contactStatus?: string | null; contactError?: string }> {
    const phone = String(recipient || '').replace(/\+/g, '').trim();
    if (!phone) return { ok: true };
    const { studentName, className } = this.extractStudentContext(ctx.variables);

    // 1) Déjà connu hors WhatsApp → blocage immédiat, aucun appel Meta.
    const known = await this.prisma.whatsappInvalidNumber
      .findUnique({ where: { tenantId_phone: { tenantId, phone } } })
      .catch(() => null);
    if (known) {
      await this.prisma.whatsappInvalidNumber
        .update({ where: { id: known.id }, data: { attempts: { increment: 1 }, lastAttemptAt: new Date() } })
        .catch(() => undefined);
      return {
        ok: false,
        reason: 'not_whatsapp',
        error: `Numéro hors WhatsApp (détecté le ${known.detectedAt.toISOString().slice(0, 10)}) — consigné dans « Numéros non WhatsApp », aucune nouvelle tentative`,
        contactChecked: false,
        contactStatus: known.metaStatus || 'invalid',
      };
    }

    // 2) Pré-check Meta (contacts blocking=wait force_check=true).
    const check = await this.checkMetaContact(phoneNumberId, phone);
    if (check.checked && !check.valid) {
      await this.recordInvalidNumber(tenantId, phone, {
        templateKey: ctx.templateKey,
        metaName: ctx.metaName,
        studentName,
        className,
        metaStatus: check.status || 'invalid',
        reason: 'not_whatsapp',
      });
      return {
        ok: false,
        reason: 'not_whatsapp',
        error: `Numéro hors WhatsApp (statut Meta : ${check.status || 'invalid'}) — envoi bloqué (131026), numéro consigné dans « Numéros non WhatsApp »`,
        contactChecked: check.checked,
        contactStatus: check.status,
        contactError: check.error,
      };
    }
    if (check.checked && check.valid) {
      // Le numéro est devenu joignable (WhatsApp installé entre-temps) → purge du registre.
      await this.prisma.whatsappInvalidNumber
        .deleteMany({ where: { tenantId, phone } })
        .catch(() => undefined);
      return { ok: true, contactChecked: true, contactStatus: check.status };
    }

    // 3) Pré-check indisponible (Meta injoignable) → fail-open, ne pas bloquer la production.
    this.logger.warn(`guardRecipientContact : pré-check indisponible (${check.error}) — envoi autorisé pour ${phone}`);
    return { ok: true, contactChecked: false, contactStatus: null, contactError: check.error };
  }

  /* ═════════════════════════════════════════════════════════════════════
   * ⭐ LOT 226 — ENVOI GROUPÉ BULLETINS : pré-check AVANT envoi, pour la
   * barre de progression + le bilan final « X numéros non WhatsApp / Y
   * bulletins réellement envoyés » (exigence promoteur 21/12).
   *
   * Le gate `guardRecipientContact` n'était appelé que par le WORKER
   * (callMeta) — donc APRÈS le rendu PDF et l'enfilage : l'envoi groupé ne
   * pouvait pas compter les invalides pendant sa boucle. Cette méthode
   * réutilise EXACTEMENT le même gate (registre local whatsapp_invalid_numbers
   * + contacts Meta blocking=wait) mais peut être appelée PAR L'APPELANT,
   * avant sendOneBulletinCloud — un numéro invalide ne consomme ni rendu PDF,
   * ni upload, ni crédit.
   * Mode simulation : aucun gate (retour ok immédiat) — l'envoi de test
   * passe toujours, la progression reste visible.
   * Fail-open : Meta injoignable ⇒ ok=true (l'erreur 131026 réelle restera
   * visible dans l'Historique des envois + « Numéros non WhatsApp »).
   * ═════════════════════════════════════════════════════════════════════ */

  async precheckRecipientForGroup(
    tenantId: string,
    recipient: string,
    ctx: { templateKey?: string; metaName?: string; variables?: Record<string, string> } = {},
  ): Promise<{ ok: boolean; checked: boolean; error?: string; contactStatus?: string | null }> {
    if (this.mode !== 'live') return { ok: true, checked: false };
    let phoneNumberId = '';
    try {
      const sender = await this.resolveSender(tenantId);
      phoneNumberId = sender?.phoneNumberId || '';
    } catch {
      phoneNumberId = '';
    }
    if (!phoneNumberId) {
      // Fail-open : sans phone_number_id le worker fera le gate au drain.
      return { ok: true, checked: false };
    }
    const gate = await this.guardRecipientContact(tenantId, recipient, phoneNumberId, ctx).catch(
      () => ({ ok: true }) as { ok: boolean; error?: string; contactStatus?: string | null },
    );
    return {
      ok: gate.ok !== false,
      checked: true,
      error: (gate as any).error,
      contactStatus: (gate as any).contactStatus ?? null,
    };
  }

  /**
   * Appel réel ou simulé vers Meta pour un message de la file.
   * Retourne le wamid en cas d'acceptation (200) — CDC §15.5.
   */
  async callMeta(logId: string): Promise<{ ok: boolean; wamid?: string; error?: string; errorCode?: string }> {
    const log = await this.prisma.whatsappLog.findUnique({ where: { id: logId } });
    if (!log || !log.templateKey || !log.variables) {
      return { ok: false, error: 'Message introuvable en file' };
    }

    // Claim atomique : un seul worker peut envoyer un message donné.
    // ⭐ FIX 2026-12-19 (test API Cloud promoteur) : la table whatsapp_logs a
    //    une colonne camelCase « "updatedAt" » (Prisma sans @map) — le SQL
    //    brut visait « "updated_at" » (inexistant) → le claim levait
    //    « column "updated_at" does not exist » à CHAQUE drain et AUCUN
    //    message (simulation comme live) n'était jamais pris en charge.
    const claimed: Array<{ id: string }> | undefined = await this.prisma.$queryRawUnsafe(
      `UPDATE whatsapp_logs SET "status" = 'SENDING', "updatedAt" = NOW()
       WHERE "id" = $1 AND "status" = 'QUEUED' RETURNING "id"`,
      logId,
    );
    if (!claimed || claimed.length === 0) {
      return { ok: false, error: 'déjà pris par un autre worker' };
    }

    const branding = await this.resolveBranding(log.tenantId);
    const def = getCloudTemplate(log.templateKey);
    if (!def) {
      await this.failLog(logId, log.tenantId, log.creditsReserved ?? 1, '132001', 'Modèle inconnu');
      return { ok: false, error: 'Modèle inconnu', errorCode: '132001' };
    }

    const sender = await this.resolveSender(log.tenantId);
    if (this.mode === 'live' && !sender.phoneNumberId) {
      await this.failLog(logId, log.tenantId, log.creditsReserved ?? 1, 'CONFIG', 'WHATSAPP_PHONE_NUMBER_ID manquant (mode live)');
      return { ok: false, error: 'WHATSAPP_PHONE_NUMBER_ID manquant', errorCode: 'CONFIG' };
    }

    const variables = (log.variables as Record<string, string>) || {};

    // ── ⭐ FIX #132012 (20/12) — garde-fou worker : modèle PDF joint SANS pièce
    // jointe dans les variables persistées ⇒ échec explicite immédiat (crédits
    // libérés) au lieu d'un rejet Meta cryptique #132012.
    if (
      def.headerType === 'DOCUMENT' &&
      !variables.__header_document_handle &&
      !variables.__header_document_link
    ) {
      await this.failLog(logId, log.tenantId, log.creditsReserved ?? 1, 'HEADER_DOCUMENT_MISSING',
        'Pièce jointe PDF indisponible (header document manquant) — modèle PDF joint');
      return { ok: false, error: 'header document manquant', errorCode: 'HEADER_DOCUMENT_MISSING' };
    }

    // ── ⭐ FILTRE CONTACTS (avis Meta AI 20/12) : ne JAMAIS poster vers un
    // numéro hors WhatsApp. Statut « invalid » (ou déjà consigné) ⇒ statut
    // INVALID_NUMBER + erreur 131026 + crédits libérés + numéro enregistré
    // dans whatsapp_invalid_numbers — AUCUNE nouvelle tentative.
    if (this.mode === 'live') {
      const gate = await this.guardRecipientContact(log.tenantId, log.recipient, sender.phoneNumberId, {
        templateKey: log.templateKey,
        metaName: def.metaName,
        variables,
      });
      if (!gate.ok) {
        await this.prisma.whatsappLog
          .update({
            where: { id: logId },
            data: {
              status: WA_STATUS.INVALID_NUMBER,
              errorCode: '131026',
              errorMessage: gate.error?.slice(0, 500),
              blockedReason: gate.reason || 'not_whatsapp',
            },
          })
          .catch(() => undefined);
        await this.quota.releaseReserved(log.tenantId, log.creditsReserved ?? 1, logId, 'Numéro hors WhatsApp');
        return { ok: false, error: gate.error, errorCode: '131026' };
      }
    }

    const payload: Record<string, any> = {
      messaging_product: 'whatsapp',
      recipient_type: 'individual',
      to: log.recipient.replace(/\+/g, ''),
      type: 'template',
      template: {
        name: def.metaName,
        language: { code: def.language },
        components: buildCloudSendComponents(def, variables, branding.schoolSubdomain),
      },
    };

    if (this.mode === 'simulation') {
      // Simulation : acceptation immédiate, wamid factice — le webhook peut être
      // injecté pour enchaîner sent/delivered/failed (chaîne complète testable).
      const wamid = `SIM.${logId.replace(/-/g, '').slice(0, 20)}`;
      await this.prisma.whatsappLog.update({
        where: { id: logId },
        data: { status: WA_STATUS.ACCEPTED, providerId: wamid, sentAt: new Date(), fromPhone: branding.senderPhoneDisplay },
      });
      return { ok: true, wamid };
    }

    // ── Mode live : POST https://graph.facebook.com/{version}/{PHONE_NUMBER_ID}/messages ──
    const token = this.config.get<string>('WHATSAPP_ACCESS_TOKEN', '');
    if (!token) {
      await this.failLog(logId, log.tenantId, log.creditsReserved ?? 1, 'CONFIG', 'WHATSAPP_ACCESS_TOKEN manquant (mode live)');
      return { ok: false, error: 'WHATSAPP_ACCESS_TOKEN manquant', errorCode: 'CONFIG' };
    }
    try {
      const controller = new AbortController();
      const timeout = setTimeout(() => controller.abort(), 20000);
      const res = await fetch(
        `https://graph.facebook.com/${this.apiVersion}/${sender.phoneNumberId}/messages`,
        {
          method: 'POST',
          headers: {
            // En-têtes CDC §15.2 : Bearer + application/json.
            Authorization: `Bearer ${token}`,
            'Content-Type': 'application/json',
          },
          body: JSON.stringify(payload),
          signal: controller.signal,
        },
      );
      clearTimeout(timeout);
      const bodyText = await res.text();
      if (res.ok) {
        let parsed: any = {};
        try { parsed = JSON.parse(bodyText); } catch { /* corps non JSON */ }
        const wamid = parsed?.messages?.[0]?.id;
        if (!wamid) {
          // 200 sans wamid : réponse inattendue — échec définitif conservateur.
          await this.failLog(logId, log.tenantId, log.creditsReserved ?? 1, 'META_RESPONSE', 'Réponse 200 sans wamid');
          return { ok: false, error: 'Réponse Meta 200 sans wamid', errorCode: 'META_RESPONSE' };
        }
        await this.prisma.whatsappLog.update({
          where: { id: logId },
          data: { status: WA_STATUS.ACCEPTED, providerId: wamid, sentAt: new Date(), fromPhone: branding.senderPhoneDisplay },
        });
        return { ok: true, wamid };
      }

      // ── Erreur Meta : table de correspondance (CDC §2.7) ──
      let code: string | undefined;
      let message = bodyText.slice(0, 300);
      try {
        const parsed = JSON.parse(bodyText);
        code = parsed?.error?.code ?? parsed?.error?.error_subcode;
        message = parsed?.error?.message ?? message;
      } catch { /* corps non JSON */ }
      const err = mapMetaError(code, message);
      if (err.retryable) {
        // Réessai : remettre en file (le worker applique l'espacement), max 3 fois.
        const retries = (log.retryCount ?? 0) + 1;
        if (retries <= 3) {
          await this.prisma.whatsappLog.update({
            where: { id: logId },
            data: { status: WA_STATUS.QUEUED, errorCode: err.code, errorMessage: err.message, retryCount: retries },
          });
          // Ré-arme le drain événementiel (le message redevient drainable).
          this.queueSignal.notify();
          return { ok: false, error: err.message, errorCode: err.code };
        }
      }
      await this.failLog(logId, log.tenantId, log.creditsReserved ?? 1, err.code, err.message);
      return { ok: false, error: err.message, errorCode: err.code };
    } catch (e: any) {
      const retries = (log.retryCount ?? 0) + 1;
      if (retries <= 3) {
        await this.prisma.whatsappLog.update({
          where: { id: logId },
          data: { status: WA_STATUS.QUEUED, errorMessage: e?.message?.slice(0, 300), retryCount: retries },
        });
        // Ré-arme le drain événementiel (le message redevient drainable).
        this.queueSignal.notify();
        return { ok: false, error: e?.message };
      }
      await this.failLog(logId, log.tenantId, log.creditsReserved ?? 1, 'NETWORK', e?.message?.slice(0, 300));
      return { ok: false, error: e?.message, errorCode: 'NETWORK' };
    }
  }

  /** Échec définitif : statut FAILED + libération des crédits réservés (CDC §5.6, §7). */
  private async failLog(logId: string, tenantId: string, credits: number, errorCode: string, errorMessage: string): Promise<void> {
    await this.prisma.whatsappLog.update({
      where: { id: logId },
      data: { status: WA_STATUS.FAILED, errorCode, errorMessage: errorMessage?.slice(0, 500) },
    }).catch(async () => {
      await this.prisma.whatsappLog.updateMany({
        where: { id: logId },
        data: { status: WA_STATUS.FAILED, errorCode, errorMessage: errorMessage?.slice(0, 500) },
      });
    });
    await this.quota.releaseReserved(tenantId, credits, logId, `Échec Meta ${errorCode}`);
  }

  /** Numéro émetteur : senders par pays → défaut → env (CDC §17.6, §14).
   * Les lignes non configurées (« PENDING_CONFIG ») sont ignorées : les variables
   * d'environnement priment dès que YEHI OR Tech les renseigne. */
  async resolveSender(tenantId: string): Promise<{ phoneNumberId: string; wabaId: string }> {
    const iso = await this.phone.resolveTenantCountryIso(tenantId);
    const isUsable = (s?: { phoneNumberId: string; wabaId: string; status: string } | null) =>
      !!s && s.status === 'ACTIVE' && s.phoneNumberId !== 'PENDING_CONFIG' && s.wabaId !== 'PENDING_CONFIG';
    const byCountry = await this.prisma.whatsappSender.findFirst({ where: { countryIso: iso, status: 'ACTIVE' } });
    const byDefault = isUsable(byCountry as any)
      ? null
      : await this.prisma.whatsappSender.findFirst({ where: { isDefault: true, status: 'ACTIVE' } });
    const sender = isUsable(byCountry as any) ? byCountry : isUsable(byDefault as any) ? byDefault : null;
    const phoneNumberId =
      (sender && sender.phoneNumberId !== 'PENDING_CONFIG' ? sender.phoneNumberId : '') ||
      this.config.get<string>('WHATSAPP_PHONE_NUMBER_ID', '') ||
      '';
    const wabaId =
      (sender && sender.wabaId !== 'PENDING_CONFIG' ? sender.wabaId : '') ||
      this.config.get<string>('WHATSAPP_WABA_ID', '') ||
      '';
    return { phoneNumberId, wabaId };
  }
}
