/**
 * ============================================================================
 * PARENT ACCOUNT NOTIFICATION SERVICE (module Élèves)
 * ============================================================================
 *
 * ⭐ Why this service exists (demande promoteur, nov. 2026) :
 * Lors de l'inscription d'un élève (wizard Onglet Inscriptions) ou depuis
 * l'onglet Famille → sous-onglet « Création de compte », l'école peut créer
 * le compte parent (User role=PARENT) ET envoyer les informations de
 * connexion au parent — exactement comme le module Finance envoie le reçu
 * d'encaissement (pattern receipt-notification-finance.service.ts).
 *
 * ⭐ Canaux (même architecture que le modal d'encaissement) :
 *   - 'whatsapp'     — ⭐ déc. 2026 (demande promoteur) : CANAL PREMIER —
 *                      envoi AUTO par l'API Cloud WhatsApp Business de Meta
 *                      (WhatsAppCloudService, modèle approuvé
 *                      `compte_parent_identifiants`, crédits du plan de
 *                      l'école — même chaîne que bulletin_disponible). Le
 *                      parent reçoit portail + identifiant + mot de passe
 *                      SANS intervention manuelle. Repli : lien wa.me
 *                      pré-rempli (côté UI) si l'API est indisponible.
 *   - 'email'        — email HTML avec branding + URL du portail +
 *                      identifiant — transporté par la BOÎTE DE L'ÉCOLE
 *                      (CentralEmailService : SMTP/Gmail OAuth au nom de
 *                      l'école, même chaîne que le module RH).
 *   - 'sms'          — DÉPRÉCIÉ (déc. 2026, demande promoteur) : le SMS
 *                      Termii n'est plus fonctionnel et le canal est GRISÉ
 *                      dans les UI — conservé côté backend pour compat
 *                      (renvoi explicite channels:['sms'] toujours possible).
 *   - 'helm_connect' — message chat au compte parent (visible une fois
 *                      connecté — garde-fou anti « œuf et poule »)
 *
 * ⭐ déc. 2026 — CANAUX PAR DÉFAUT : ['whatsapp', 'email'] (WhatsApp
 *    Business d'abord + email de l'école) — le SMS est retiré du défaut.
 *
 * ⭐ nov. 2026 (demande promoteur) — MOT DE PASSE OBLIGATOIRE : le portail
 *    parent se connecte désormais par (téléphone OU email) + MOT DE PASSE.
 *    Les identifiants envoyés incluent donc un mot de passe SIMPLE (petit
 *    mot + 2-3 chiffres, ex : soleil42) — régénéré à chaque envoi par
 *    ParentUserProvisioningService.regeneratePasswordForGuardian (⭐ 16/11/2026
 *    fix 1.0.8 : un compte PARENT DÉDIÉ est créé si le guardian était lié à
 *    un compte staff → le mot de passe est TOUJOURS réel ; le cas
 *    password=null est un filet de sécurité rarissime → « contactez
 *    l'administration »).
 *
 * Règles : fire-and-forget, ne lève JAMAIS d'erreur — retourne un rapport
 * par canal (status sent/failed/skipped), pattern identique aux reçus.
 * ============================================================================
 */

import { Injectable, Logger } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { PrismaService } from '../../database/prisma.service';
import { EmailService } from '../../communication/services/email.service';
import { WhatsAppService } from '../../communication/services/whatsapp.service';
import { WhatsAppCloudService } from '../../communication/services/whatsapp-cloud.service';
import { SmsService } from '../../communication/services/sms.service';
import { ChatService } from '../../communication/services/chat.service';
import { ParentUserProvisioningService } from './parent-user-provisioning.service';
import { renderParentAccountEmail } from '../parent-account-email-templates';
// ⭐ 2026-12-22 (retour promoteur) — lien Play Store du promoteur lu À
//    L'EXÉCUTION (variables Railway) dans les messages de repli libre.
import { resolvePlayStoreUrl } from '../../common/utils/app-links';

export type ParentAccountChannel = 'email' | 'whatsapp' | 'sms' | 'helm_connect';

/**
 * Informations de connexion envoyées au parent — ⭐ nov. 2026 :
 * `password` = mot de passe SIMPLE régénéré à l'envoi (⭐ 16/11/2026 fix
 * 1.0.8 : compte PARENT dédié créé si besoin → toujours réel ; null est un
 * filet de sécurité rarissime → « contactez l'administration »).
 */
export interface ParentAccountCredentials {
  portalUrl: string;
  identifier: string;
  identifierType: 'PHONE' | 'EMAIL';
  password?: string | null;
}

export interface ParentAccountNotificationReport
  extends Record<string, { status: 'sent' | 'failed' | 'skipped'; to?: string; error?: string } | undefined> {}

@Injectable()
export class ParentAccountNotificationService {
  private readonly logger = new Logger(ParentAccountNotificationService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly emailService: EmailService,
    private readonly whatsappService: WhatsAppService,
    private readonly whatsappCloudService: WhatsAppCloudService,
    private readonly smsService: SmsService,
    private readonly chatService: ChatService,
    private readonly configService: ConfigService,
    private readonly parentProvisioningService: ParentUserProvisioningService,
  ) {}

  /**
   * Construit les « informations de connexion » du parent :
   * URL du portail parent + identifiant (téléphone, sinon email).
   */
  async buildCredentials(
    tenantId: string,
    guardian: { phone?: string | null; email?: string | null },
  ): Promise<{ portalUrl: string; identifier: string; identifierType: 'PHONE' | 'EMAIL' }> {
    const tenant = await this.prisma.tenant.findUnique({
      where: { id: tenantId },
      select: { slug: true, subdomain: true },
    });

    // ⭐ Domaine du FRONT (web-app) — même logique que staff-credential.service.ts
    //    (emails d'identifiants RH) : FRONTEND_URL puis APP_PUBLIC_URL puis défaut.
    //    Si l'URL configurée pointe vers l'API (api.xxx), on retire le préfixe
    //    « api. » pour retrouver le domaine web.
    const frontendUrl =
      process.env.FRONTEND_URL ||
      process.env.APP_PUBLIC_URL ||
      'https://academiahelm.com';
    let domain = frontendUrl.replace(/^https?:\/\//, '').replace(/\/.*$/, '').replace(/\/$/, '');
    if (domain.startsWith('api.')) {
      domain = domain.substring('api.'.length);
    }

    const subdomain = tenant?.subdomain || tenant?.slug || '';
    let portalUrl: string;
    if (subdomain) {
      portalUrl = `https://${subdomain}.${domain}/login?portal=parent`;
    } else {
      // Pas de sous-domaine — mode query params (le middleware résout ?tenant=)
      portalUrl = `https://${domain}/login?portal=parent&tenant=${tenantId}`;
    }

    // Identifiant : téléphone d'abord (mode de connexion principal du portail
    // parent — cf. loginParentByPhone), sinon email.
    const phone = (guardian.phone || '').trim();
    const email = (guardian.email || '').trim();
    const identifierType: 'PHONE' | 'EMAIL' = phone ? 'PHONE' : 'EMAIL';
    const identifier = phone || email;

    return { portalUrl, identifier, identifierType };
  }

  /**
   * Envoie les informations de connexion du compte parent sur les canaux
   * demandés. Ne lance JAMAIS d'erreur — retourne un rapport par canal.
   *
   * @param senderUserId — utilisateur qui déclenche l'envoi (expéditeur du
   *        message Helm Connect — la secrétaire/directeur qui a créé le compte).
   *        Repli automatique : le promoteur/directeur du tenant.
   */
  async sendAccountCredentials(params: {
    tenantId: string;
    guardianId: string;
    studentId?: string;
    channels: ParentAccountChannel[];
    senderUserId?: string;
    /** ⭐ nov. 2026 — mot de passe simple (régénéré par l'appelant) inclus
     * dans TOUS les messages. null = compte staff partagé (mot de passe
     * habituel, non communiqué). */
    password?: string | null;
  }): Promise<ParentAccountNotificationReport> {
    const results: ParentAccountNotificationReport = {};

    try {
      // 1. Charger le guardian (+ nom d'un élève lié pour personnaliser).
      //    ⭐ 2026-12-23 — l'ID et le NIVEAU SCOLAIRE de l'élève sont aussi
      //    chargés : ils alimentent le contact dynamique du secrétariat
      //    (numéro du secrétaire / secrétaire comptable DU NIVEAU — maternel
      //    primaire ou secondaire — jamais le promoteur).
      const guardian = await this.prisma.guardian.findFirst({
        where: { id: params.guardianId, tenantId: params.tenantId },
        include: {
          studentGuardians: {
            take: 1,
            orderBy: [{ isPrimary: 'desc' }],
            include: {
              student: { select: { id: true, firstName: true, lastName: true, schoolLevelId: true } },
            },
          },
        },
      });
      if (!guardian) {
        this.logger.warn(`Guardian ${params.guardianId} introuvable (tenant ${params.tenantId}) — notification annulée`);
        return { error: { status: 'failed', error: 'Guardian introuvable' } };
      }

      const studentName = guardian.studentGuardians?.[0]?.student
        ? `${guardian.studentGuardians[0].student.firstName} ${guardian.studentGuardians[0].student.lastName}`
        : undefined;
      // ⭐ 2026-12-23 — contact secrétariat DU NIVEAU : élève porteur du niveau
      // (paramètre explicite sinon premier élève lié au responsable).
      const contactStudentId =
        params.studentId || guardian.studentGuardians?.[0]?.student?.id || undefined;
      // ⭐ 2026-12-23 (retour promoteur — « numéro figé au primaire ») — le
      // NIVEAU est celui de l'ÉLÈVE VISÉ (params.studentId), JAMAIS celui d'un
      // AUTRE enfant du responsable : une famille avec enfants au primaire ET
      // au secondaire doit recevoir le secrétariat du niveau de l'enfant ciblé.
      // (Cause du bug : contactSchoolLevelId venait toujours du 1er élève lié
      // `take: 1, isPrimary desc` — dès que le 1er enfant était au primaire,
      // TOUT envoi, même pour un élève secondaire, portait ce niveau.)
      let contactSchoolLevelId: string | undefined;
      const firstStudent = guardian.studentGuardians?.[0]?.student;
      if (params.studentId && firstStudent?.id && firstStudent.id !== params.studentId) {
        const target = await this.prisma.student
          .findUnique({ where: { id: params.studentId }, select: { schoolLevelId: true } })
          .catch(() => null);
        contactSchoolLevelId = target?.schoolLevelId || undefined;
      } else {
        contactSchoolLevelId = firstStudent?.schoolLevelId || undefined;
      }
      const parentName = `${guardian.firstName || ''} ${guardian.lastName || ''}`.trim() || undefined;

      // 2. Informations de connexion (URL portail + identifiant + mot de passe)
      const credentials: ParentAccountCredentials = {
        ...(await this.buildCredentials(params.tenantId, guardian)),
        password: params.password ?? null,
      };
      if (!credentials.identifier) {
        this.logger.warn(
          `Guardian ${params.guardianId} sans téléphone NI email — identifiants non envoyables (tenant ${params.tenantId})`,
        );
        return { error: { status: 'failed', error: 'Aucun téléphone ni email pour ce parent' } };
      }

      // 3. Branding (pattern receipt-notification-finance.service.ts)
      const branding = await this.getTenantBranding(params.tenantId);

      // 4. Envoyer sur chaque canal demandé
      for (const channel of params.channels) {
        try {
          if (channel === 'email') {
            results.email = await this.sendByEmail({
              tenantId: params.tenantId,
              guardianId: guardian.id,
              to: (guardian.email || '').trim() || undefined,
              parentName,
              studentName,
              credentials,
              branding,
            });
          } else if (channel === 'whatsapp') {
            results.whatsapp = await this.sendByWhatsApp({
              tenantId: params.tenantId,
              guardianId: guardian.id,
              to: (guardian.phone || '').trim() || undefined,
              parentName,
              studentName,
              credentials,
              branding,
              studentId: contactStudentId,
              schoolLevelId: contactSchoolLevelId,
            });
          } else if (channel === 'sms') {
            results.sms = await this.sendBySMS({
              to: (guardian.phone || '').trim() || undefined,
              parentName,
              studentName,
              credentials,
              branding,
            });
          } else if (channel === 'helm_connect') {
            results.helm_connect = await this.sendByHelmConnect({
              tenantId: params.tenantId,
              guardianId: guardian.id,
              parentUserId: guardian.userId || undefined,
              senderUserId: params.senderUserId,
              parentName,
              studentName,
              credentials,
              branding,
            });
          }
        } catch (err: any) {
          results[channel] = { status: 'failed', error: err?.message || String(err) };
          this.logger.error(`Échec envoi identifiants (${channel}) guardian ${params.guardianId}: ${err?.message}`);
        }
      }
    } catch (outerErr: any) {
      this.logger.error(`sendAccountCredentials (guardian ${params.guardianId}) a échoué: ${outerErr?.message}`);
      results.error = { status: 'failed', error: outerErr?.message };
    }

    return results;
  }

  /**
   * Email avec les identifiants — pièce du pattern « reçu encaissement » :
   * EmailService.sendCategorized + template HTML avec branding.
   */
  private async sendByEmail(params: {
    tenantId: string;
    guardianId: string;
    to?: string;
    parentName?: string;
    studentName?: string;
    credentials: ParentAccountCredentials;
    branding: any;
  }): Promise<{ status: 'sent' | 'failed' | 'skipped'; to?: string; error?: string }> {
    if (!params.to) {
      return { status: 'skipped', error: 'Aucun email parent disponible' };
    }

    const { subject, html, text } = renderParentAccountEmail({
      branding: params.branding,
      parentName: params.parentName,
      studentName: params.studentName,
      portalUrl: params.credentials.portalUrl,
      identifier: params.credentials.identifier,
      identifierType: params.credentials.identifierType,
      password: params.credentials.password ?? null,
    });

    const result = await this.emailService.sendCategorized({
      tenantId: params.tenantId,
      category: 'ADMINISTRATIF',
      subCategory: 'PARENT_ACCOUNT',
      module: 'students',
      to: params.to,
      toName: params.parentName,
      recipientType: 'PARENT',
      recipientId: params.guardianId,
      subject,
      html,
      text,
      fromName: params.branding.schoolName || 'Academia Helm',
      triggeredBy: 'SYSTEM',
      relatedEntityId: params.guardianId,
      relatedEntityType: 'Guardian',
    } as any);

    if (result.success) {
      return { status: 'sent', to: params.to };
    }
    return { status: 'failed', to: params.to, error: result.error };
  }

  /**
   * ⭐ 2026-12-22 (retour promoteur) — résout le modèle bienvenue compte
   * parent à utiliser : la v3 (compte_parent_identifiants_v3 — bouton
   * « Télécharger l'application » → https://academiahelm.com/dl, redirection
   * vers le lien Play Store du promoteur piloté par variable Railway) dès
   * qu'elle est APPROVED chez Meta, sinon la v2 (lien /downloads en dur).
   * Lecture DB locale (whatsappTemplate.metaStatus — statut synchronisé par
   * Paramètres → WhatsApp → Synchroniser) ; en cas d'incertitude → v2
   * (jamais d'interruption du flux parents).
   */
  private async resolveParentWelcomeTemplateKey(): Promise<string> {
    try {
      const row = await this.prisma.whatsappTemplate.findUnique({
        where: { templateKey: 'compte_parent_identifiants_v3' },
        select: { metaStatus: true },
      });
      if (row?.metaStatus === 'APPROVED') {
        return 'compte_parent_identifiants_v3';
      }
    } catch (e: any) {
      this.logger.warn(`resolveParentWelcomeTemplateKey : ${e?.message} — repli v2`);
    }
    return 'compte_parent_identifiants';
  }

  /**
   * ⭐ déc. 2026 (demande promoteur) — CANAL PREMIER des identifiants :
   * envoi AUTO par l'API Cloud WhatsApp Business (WhatsAppCloudService —
   * modèle approuvé `compte_parent_identifiants` ou v3 — cf.
   * resolveParentWelcomeTemplateKey, crédits du plan WhatsApp
   * de l'école, quota/consentement/journal traçés dans Paramètres →
   * WhatsApp → Historique — EXACTEMENT la même chaîne que
   * `bulletin_disponible` du module Examens).
   *
   * Statuts renvoyés (mappés sur le rapport UI) :
   *   QUEUED            → sent (file d'attente, worker Meta)
   *   BLOCKED_QUOTA     → failed (« plan WhatsApp » — activer un plan)
   *   BLOCKED_OPTOUT    → failed (parent désinscrit STOP)
   *   INVALID_NUMBER    → failed (numéro invalide)
   *   FAILED / DISABLED → failed (repli UI : lien wa.me pré-rempli)
   */
  private async sendByWhatsApp(params: {
    tenantId: string;
    guardianId: string;
    to?: string;
    parentName?: string;
    studentName?: string;
    credentials: ParentAccountCredentials;
    branding: any;
    /** ⭐ 2026-12-23 — élève porteur du niveau : alimente le contact
     * secrétariat DU NIVEAU (secrétaire / secrétaire comptable maternel
     * primaire ou secondaire — jamais le promoteur). */
    studentId?: string;
    schoolLevelId?: string;
  }): Promise<{ status: 'sent' | 'failed' | 'skipped'; to?: string; error?: string }> {
    if (!params.to) {
      return { status: 'skipped', error: 'Aucun téléphone parent disponible' };
    }

    // ⭐ 2026-12-22 — modèle `compte_parent_identifiants` (Meta :
    // compte_parent_bienvenue_v2 — bienvenue + 5 étapes d'installation de
    // l'application mobile + bouton rapide « Recevoir mes identifiants »).
    // ⭐ RETOUR PROMOTEUR 22/12 (v3) : le corps v2 porte le lien /downloads EN
    //   DUR (contrainte Meta : URL complète en variable = rejet). La v3
    //   (compte_parent_bienvenue_v3) remplace ce lien par le BOUTON
    //   « Télécharger l'application » → https://academiahelm.com/dl qui
    //   redirige à l'exécution vers le lien Play Store du promoteur
    //   (variable Railway, modifiable sans resoumission Meta).
    //   ⇒ BASCULE AUTOMATIQUE : on envoie la v3 si elle est APPROVED, sinon
    //   repli v2 (jamais d'interruption du flux parents).
    // ⚠ CONFORMITÉ META : Meta REFUSE les identifiants/mots de passe en clair
    //   dans un modèle (6 rejets automatiques prouvés le 22/12). Le parent
    //   clique donc le bouton rapide → fenêtre de service 24 h ouverte → le
    //   webhook répond en message LIBRE avec identifiant + mot de passe
    //   régénéré (WhatsappCloudWebhookController.sendParentCredentialsOnDemand).
    //   L'email du même envoi porte toujours les identifiants complets.
    // school_name (nom réel de la base) et contacts du secrétariat sont
    // injectés automatiquement par le service central (CONTACT_AWARE_MODULES
    // inclut « students » — même chaîne que bulletin_disponible).
    // ⭐ 2026-12-23 — contactContext : le niveau scolaire de l'élève est passé
    // au resolver → le « WhatsApp de l'école » / « Appeler l'école » du modèle
    // porte le numéro du SECRÉTAIRE ou SECRÉTAIRE COMPTABLE du niveau
    // (maternel-primaire vs secondaire), JAMAIS le promoteur (retour
    // promoteur du 23/12 : le message montrait son propre numéro).
    const templateKey = await this.resolveParentWelcomeTemplateKey();
    const cloud = await this.whatsappCloudService.send({
      tenantId: params.tenantId,
      module: 'students',
      templateKey,
      to: params.to,
      variables: {
        parent_name: params.parentName || 'Monsieur/Madame',
        eleve: params.studentName || 'votre enfant',
      },
      contactContext: {
        studentId: params.studentId,
        schoolLevelId: params.schoolLevelId,
      },
      recipientName: params.parentName,
      recipientType: 'PARENT',
      recipientId: params.guardianId,
      relatedEntityId: params.guardianId,
      relatedEntityType: 'Guardian',
      triggeredBy: 'STAFF',
    });

    if (cloud.success) {
      return { status: 'sent', to: params.to };
    }

    // Filet : si le service Cloud est volontairement désactivé côté
    // école/plateforme (WHATSAPP_CLOUD_ENABLED=false), repli sur l'ancien
    // service WhatsApp multi-providers (texte libre) — sinon rapport failed
    // honnête (jamais de faux ✓).
    if (cloud.status === 'DISABLED') {
      const message = this.buildPlainText(params.parentName, params.studentName, params.credentials, params.branding);
      const result = await this.whatsappService.sendCategorized({
        tenantId: params.tenantId,
        category: 'ADMINISTRATIF',
        module: 'students',
        to: params.to,
        toName: params.parentName,
        recipientType: 'PARENT',
        message,
        triggeredBy: 'SYSTEM',
        relatedEntityId: params.guardianId,
        relatedEntityType: 'Guardian',
      } as any);
      if (result.success) {
        return { status: 'sent', to: params.to };
      }
      return { status: 'failed', to: params.to, error: result.error };
    }

    return { status: 'failed', to: params.to, error: cloud.error };
  }

  /**
   * ⭐ SMS — canal de PREMIER contact (demande promoteur nov. 2026) :
   * envoi réel via Termii (SmsService, SMS_PROVIDER=termii + TERMII_API_KEY).
   * Si aucun vrai provider SMS n'est configuré (mock/gateway ou clés
   * absentes), le canal est « skipped » avec un message explicite — JAMAIS un
   * faux ✓ (le mock renvoie success:true sans rien envoyer).
   */
  private async sendBySMS(params: {
    to?: string;
    parentName?: string;
    studentName?: string;
    credentials: ParentAccountCredentials;
    branding: any;
  }): Promise<{ status: 'sent' | 'failed' | 'skipped'; to?: string; error?: string }> {
    if (!params.to) {
      return { status: 'skipped', error: 'Aucun téléphone parent disponible' };
    }
    if (!this.smsService.isRealProviderConfigured()) {
      return {
        status: 'skipped',
        to: params.to,
        error: 'Service SMS non configuré — définissez SMS_PROVIDER=termii et TERMII_API_KEY (variables d\u2019environnement Railway)',
      };
    }

    // Message court, sans caractères spéciaux (1 page SMS = 160 caractères ;
    // les caractères accentués réduisent la page à 70 — encodage GSM-7)
    const schoolName = (params.branding.schoolName || 'Etablissement').substring(0, 25);
    const identifierWord = params.credentials.identifierType === 'PHONE' ? 'votre numero' : 'votre email';
    const passwordPart = params.credentials.password
      ? ` - Mot de passe: ${params.credentials.password}`
      : ' - Mot de passe: contactez l\'administration';
    const message = `${schoolName}: Votre compte parent est actif. Portail: ${params.credentials.portalUrl} - Connectez-vous (onglet Parent) avec ${identifierWord} (${params.credentials.identifier})${passwordPart}.`;

    try {
      const result = await this.smsService.sendSMS(params.to, message);
      if (result.success) {
        return { status: 'sent', to: params.to };
      }
      return { status: 'failed', to: params.to, error: 'Échec envoi SMS' };
    } catch (smsErr: any) {
      return { status: 'failed', to: params.to, error: smsErr?.message || String(smsErr) };
    }
  }

  /**
   * ⭐ Helm Connect — message chat au compte du parent (remplace WhatsApp+SMS,
   * même architecture que helm-connect-finance-notification.service.ts).
   * L'expéditeur est l'utilisateur qui crée le compte (ex: la secrétaire),
   * avec repli sur le promoteur/directeur du tenant.
   */
  private async sendByHelmConnect(params: {
    tenantId: string;
    guardianId: string;
    parentUserId?: string;
    senderUserId?: string;
    parentName?: string;
    studentName?: string;
    credentials: ParentAccountCredentials;
    branding: any;
  }): Promise<{ status: 'sent' | 'failed' | 'skipped'; to?: string; error?: string }> {
    try {
      // 1. Garantir le User parent (idempotent)
      let parentUserId = params.parentUserId;
      if (!parentUserId) {
        const provisioned = await this.parentProvisioningService.ensureUserForGuardian(params.guardianId);
        parentUserId = provisioned.userId;
      }

      // 2. Expéditeur : utilisateur déclencheur, sinon promoteur/directeur
      //    (pattern recovery-notification-finance.service.ts)
      let senderId = params.senderUserId;
      if (!senderId) {
        senderId = await this.resolveTenantDirectorId(params.tenantId);
      }
      if (!senderId) {
        return { status: 'skipped', error: 'Aucun expéditeur (directeur/promoteur) trouvé pour ce tenant' };
      }
      if (senderId === parentUserId) {
        return { status: 'skipped', error: 'Le compte du parent est le même que celui de l\u2019expéditeur' };
      }

      // 3. Conversation directe staff ↔ parent (auto-créée)
      const conversation = await this.chatService.createOrGetDirectConversation(
        params.tenantId,
        senderId,
        parentUserId,
      );

      // 4. Message (même structure que le message du reçu — gras + listes)
      const isPhone = params.credentials.identifierType === 'PHONE';
      const identifierLabel = isPhone ? 'Numero de telephone' : 'Adresse email';
      const messageText = [
        `🔑 <b>Compte parent activé</b>`,
        ``,
        `Bonjour Monsieur/Madame,`,
        ``,
        params.studentName
          ? `Le compte de l'espace parent de ${escapeHtml(params.studentName)} est désormais actif.`
          : `Votre compte pour l'espace parent est désormais actif.`,
        ``,
        `<b>Adresse du portail :</b> ${escapeHtml(params.credentials.portalUrl)}`,
        `<b>${identifierLabel} :</b> ${escapeHtml(params.credentials.identifier)}`,
        params.credentials.password
          ? `<b>Mot de passe :</b> <b>${escapeHtml(params.credentials.password)}</b>`
          : `<b>Mot de passe :</b> contactez l\'administration`,
        ``,
        `Ouvrez l'adresse ci-dessus, onglet « Parent », puis connectez-vous avec votre ${isPhone ? 'numero de telephone' : 'adresse email'} ET votre mot de passe.`,
        ``,
        `Cordialement,`,
        `L'administration — ${escapeHtml(params.branding.schoolName || "l'établissement")}`,
        ``,
        `<i>— Academia Helm — Helm Connect</i>`,
      ].join('\n');

      const message = await this.chatService.sendTextMessage(
        params.tenantId,
        senderId,
        conversation.id,
        { content: messageText },
      );

      this.logger.log(
        `✅ Identifiants du compte parent envoyés (guardian ${params.guardianId}) — conversation ${conversation.id}, message ${message.id}`,
      );
      return { status: 'sent', to: conversation.id };
    } catch (err: any) {
      return { status: 'failed', error: err?.message || String(err) };
    }
  }

  /**
   * Résout le promoteur/directeur du tenant — expéditeur de repli pour
   * Helm Connect (pattern recovery-notification-finance.service.ts).
   */
  private async resolveTenantDirectorId(tenantId: string): Promise<string | null> {
    const rows: any[] = await this.prisma.$queryRawUnsafe<any[]>(`
      SELECT id FROM "users"
      WHERE "tenantId" = $1 AND status = 'active'
        AND ("role" IN ('PROMOTER', 'SCHOOL_OWNER', 'SCHOOL_ADMIN',
                        'SUPER_DIRECTOR', 'DIRECTEUR_GENERAL', 'DIRECTEUR_ETABLISSEMENT',
                        'DIRECTEUR', 'DIRECTOR', 'ADMIN', 'admin'))
      ORDER BY
        CASE
          WHEN "role" IN ('PROMOTER', 'SCHOOL_OWNER') THEN 1
          WHEN "role" IN ('SUPER_DIRECTOR', 'DIRECTEUR_GENERAL') THEN 2
          ELSE 3
        END,
        "createdAt" ASC
      LIMIT 1
    `, tenantId).catch(() => [] as any[]);
    return rows?.[0]?.id || null;
  }

  /**
   * Message texte court (WhatsApp/SMS) — même contenu que l'email.
   */
  private buildPlainText(
    parentName?: string,
    studentName: string | undefined,
    credentials: ParentAccountCredentials,
    branding: any,
  ): string {
    const schoolName = branding.schoolName || "l'établissement";
    const isPhone = credentials.identifierType === 'PHONE';
    return [
      `Bonjour Monsieur/Madame,`,
      ``,
      studentName
        ? `Le compte parent de ${studentName} est actif.`
        : `Votre compte parent est actif.`,
      ``,
      `Portail : ${credentials.portalUrl}`,
      `Identifiant : ${credentials.identifier} (${isPhone ? 'numero de telephone' : 'email'})`,
      credentials.password
        ? `Mot de passe : ${credentials.password}`
        : `Mot de passe : contactez l'administration`,
      ``,
      `Onglet « Parent » puis connexion avec votre ${isPhone ? 'numero' : 'email'} et votre mot de passe.`,
      ``,
      `Téléchargez l'application mobile Academia Helm : ${resolvePlayStoreUrl()}`,
      ``,
      `Cordialement, l'administration — ${schoolName}`,
    ].join('\n');
  }

  /**
   * Branding du tenant — copie du pattern receipt-notification-finance.service.ts.
   */
  private async getTenantBranding(tenantId: string) {
    try {
      const profile = await this.prisma.tenantIdentityProfile.findFirst({
        where: { tenantId, isActive: true },
        select: {
          schoolName: true,
          logoUrl: true,
          address: true,
          phonePrimary: true,
          email: true,
        },
      });
      if (profile?.schoolName) {
        const apiBaseUrl = this.configService.get<string>('APP_PUBLIC_URL')
          || 'https://api.academiahelm.com';
        const schoolLogo = profile.logoUrl
          ? `${apiBaseUrl}/api/tenants/${tenantId}/logo`
          : null;
        return {
          schoolName: profile.schoolName,
          schoolLogo,
          schoolAddress: profile.address,
          schoolPhone: profile.phonePrimary,
          schoolEmail: profile.email,
        };
      }
      const tenant = await this.prisma.tenant.findUnique({
        where: { id: tenantId },
        select: { name: true },
      });
      return { schoolName: tenant?.name || 'Établissement' };
    } catch {
      return { schoolName: 'Établissement' };
    }
  }
}

function escapeHtml(text: string): string {
  return String(text || '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}
