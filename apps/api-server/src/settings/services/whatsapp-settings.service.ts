/**
 * ============================================================================
 * WHATSAPP SETTINGS SERVICE — Onglet WhatsApp de Paramètres (CDC YEHI OR Tech §4, §16)
 * ============================================================================
 *
 * Tout ce que l'école voit dans Paramètres → WhatsApp :
 *   - bandeau de statut : Actif / Quota atteint (envois bloqués) / Expiré / Aucun plan ;
 *   - jauge : crédits utilisés, réservés, restants + date de remise à zéro ;
 *   - catalogue des quatre plans (mensuel / annuel) + Activer / Changer de plan ;
 *   - paiement Mobile Money via FeexPay — l'activation suit la confirmation
 *     reçue par webhook FeexPay, JAMAIS le retour du navigateur (CDC §4.4) ;
 *   - bouton Acheter 500 crédits ;
 *   - historique de consommation par date, module, modèle et statut ;
 *   - liste des messages bloqués avec bouton Renvoyer (envoi MANUEL, jamais
 *     automatique — une information périmée ne doit pas être livrée, CDC §4.7) ;
 *   - seuils d'alerte 80 % / 100 % (banner + e-mail, CDC §4.8) ;
 *   - option Repli par e-mail (désactivée par défaut, CDC §4.9) ;
 *   - statistiques de consentement (CDC §4.11).
 *
 * CONFIDENTIALITÉ (CDC §16.4) : ce service ne renvoie JAMAIS de champ de coût
 * ou de marge (creditCostXof, usdPerMessage, marges) — ces données internes
 * YEHI OR Tech sont réservées au super administrateur (route plateforme).
 * ============================================================================
 */

import { Injectable, Logger, BadRequestException, ForbiddenException } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import * as crypto from 'crypto';
import { PrismaService } from '../../database/prisma.service';
import { WhatsappQuotaService, QuotaSnapshot, TOPUP_CREDITS, TOPUP_PRICE_XOF } from '../../communication/services/whatsapp-quota.service';
import { WhatsAppCloudService } from '../../communication/services/whatsapp-cloud.service';
import { WhatsappPhoneService } from '../../communication/services/whatsapp-phone.service';
import { WHATSAPP_CLOUD_TEMPLATES } from '../../communication/services/whatsapp-cloud-templates';
import { EmailService } from '../../communication/services/email.service';
import { FeexPayService, FeexPayOperator } from '../../billing/services/feexpay.service';
// ⭐ 2026-12-07 — paiement EN LIGNE de l'abonnement WhatsApp via FedaPay
// (même passerelle que le sign-up : l'argent est encaissé directement sur le
// compte YEHI OR Tech). FedaPayService est exporté par BillingModule.
import { FedaPayService } from '../../billing/services/fedapay.service';
import { TRIAL_SENDS_PER_SUBSCRIPTION } from '../../communication/services/whatsapp-quota.service';

const OPERATORS: FeexPayOperator[] = ['MTN', 'MOOV', 'CELTIIS', 'CORIS', 'ORANGE', 'WAVE'];

// ⭐ LOT 225 — abonnement/réabonnement MANUEL (paiement en espèces) : le code
// OTP est envoyé sur le COMPTE ACADEMIA HELM (email YEHI OR Tech), comme dans
// les autres onglets du module Paramètres (onglet Bilingue). L'école paie en
// espèces, demande le code, l'admin communique le code, l'école le saisit →
// le système vérifie, valide et active/renouvelle l'abonnement.
const WHATSAPP_OTP_RECIPIENT_EMAIL = 's.akpovitohou@gmail.com';
const WHATSAPP_OTP_VALIDITY_MINUTES = 30;
const WHATSAPP_OTP_MAX_ATTEMPTS = 5;

@Injectable()
export class WhatsappSettingsService {
  private readonly logger = new Logger(WhatsappSettingsService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly config: ConfigService,
    private readonly quota: WhatsappQuotaService,
    private readonly cloud: WhatsAppCloudService,
    private readonly phone: WhatsappPhoneService,
    private readonly feexpay: FeexPayService,
    private readonly emailService: EmailService,
    private readonly fedapay: FedaPayService,
  ) {}

  /* ═══════════════════════════ VUE D'ENSEMBLE ═══════════════════════════ */

  async getOverview(tenantId: string) {
    await this.quota.ensureSeedData();
    const snap = await this.quota.getSnapshot(tenantId);
    const total = snap.creditsQuota + snap.topupCredits;
    const usedPct = total > 0 ? Math.min(100, Math.round(((snap.creditsUsed + snap.creditsReserved) / total) * 100)) : 0;

    // Bandeau de statut (CDC §4.1) : actif / quota atteint / expiré / aucun plan.
    let banner: 'actif' | 'quota_atteint' | 'expire' | 'aucun_plan' = 'aucun_plan';
    if (!snap.hasSubscription || snap.status === 'NONE') banner = 'aucun_plan';
    else if (snap.status === 'EXPIRED') banner = 'expire';
    else if (snap.status === 'QUOTA_REACHED' || snap.remaining <= 0) banner = 'quota_atteint';
    else banner = 'actif';

    // Alerte seuils (CDC §4.8) — la notification e-mail est envoyée par le quota service.
    const alertLevel = banner === 'quota_atteint' ? 100 : usedPct >= 80 ? 80 : 0;

    const [optins, optouts, messagesCount, mode] = await Promise.all([
      this.prisma.whatsappOptin.count({ where: { tenantId, optedOutAt: null } }),
      this.prisma.whatsappOptin.count({ where: { tenantId, optedOutAt: { not: null } } }),
      this.prisma.whatsappLog.count({ where: { tenantId, provider: 'meta-cloud' } }),
      Promise.resolve(this.cloud.mode),
    ]);

    return {
      banner,
      alertLevel,
      mode, // simulation | live — affiché pour l'administrateur
      subscription: snap,
      gauge: {
        creditsQuota: snap.creditsQuota,
        creditsUsed: snap.creditsUsed,
        creditsReserved: snap.creditsReserved,
        topupCredits: snap.topupCredits,
        remaining: snap.remaining,
        usedPct,
        resetDate: snap.periodEnd, // date de remise à zéro (CDC §4.2)
        topupExpiresAt: snap.topupExpiresAt,
      },
      consentStats: {
        optedIn: optins,
        optedOut: optouts,
      },
      messagesTotal: messagesCount,
      // ⭐ 2026-12-07 — essais gratuits API Cloud (2 offerts par abonnement)
      trialSendsRemaining: snap.trialSendsRemaining ?? 0,
      trialSendsPerSubscription: TRIAL_SENDS_PER_SUBSCRIPTION,
    };
  }

  /* ═══════════════════════ CATALOGUE DES PLANS ══════════════════════════ */

  /** Catalogue école — SANS champ de coût/marge (CDC §16.4.4). tenantId null = site public. */
  async getPlans(tenantId: string | null) {
    await this.quota.ensureSeedData();
    const plans = await this.prisma.whatsappPlan.findMany({
      where: { isActive: true },
      orderBy: { sortOrder: 'asc' },
    });
    const snap = tenantId ? await this.quota.getSnapshot(tenantId) : null;
    return {
      plans: plans.map((p) => ({
        id: p.id,
        code: p.code,
        name: p.name,
        targetAudience: p.targetAudience, // public visé (CDC §16.2)
        monthlyCredits: p.monthlyCredits,
        priceMonthlyXof: p.priceMonthlyXof,
        priceAnnualXof: p.priceAnnualXof,
        benefits: p.benefits, // avantages stockés en base (CDC §16.2)
        isCurrent: snap ? snap.planCode === p.code : false,
      })),
      billingCycle: snap?.billingCycle ?? 'MONTHLY',
    };
  }

  /* ══════════ PAIEMENT EN LIGNE (FEDAPAY) — 2026-12-07 ══════════ */

  /**
   * ⭐ 2026-12-07 (retour promoteur) — Abonnement / recharge WhatsApp payés
   * EN LIGNE, exactement comme le paiement du sign-up Onboarding : une
   * session FedaPay est créée (page de paiement Mobile Money MTN / Moov /
   * Orange / Wave…), l'argent est encaissé directement sur le compte YEHI OR
   * Tech et l'activation suit la confirmation webhook / vérification de
   * statut — JAMAIS le retour du navigateur (même règle que le CDC §4.4).
   * L'option ESPÈCES + code reste disponible (requestManualPaymentOtp).
   */
  async createOnlinePayment(
    tenantId: string,
    body: { type: 'PLAN' | 'TOPUP'; planId?: string; billingCycle?: 'MONTHLY' | 'ANNUAL' },
    userId?: string,
  ) {
    // 1. Montant + description — même grille que l'espèces (aucun tarif côté frontend).
    let amount = 0;
    let description = '';
    let planName = '';
    if (body.type === 'TOPUP') {
      amount = TOPUP_PRICE_XOF;
      description = `Recharge WhatsApp ${TOPUP_CREDITS} crédits`;
    } else {
      if (!body.planId) throw new BadRequestException('Plan requis');
      const plan = await this.prisma.whatsappPlan.findUnique({ where: { id: body.planId } });
      if (!plan) throw new BadRequestException('Plan introuvable');
      const cycle = body.billingCycle === 'ANNUAL' ? 'ANNUAL' : 'MONTHLY';
      amount = cycle === 'ANNUAL' ? plan.priceAnnualXof : plan.priceMonthlyXof;
      planName = plan.name;
      description = `Plan WhatsApp ${plan.name} (${cycle === 'ANNUAL' ? 'annuel' : 'mensuel'})`;
    }
    if (amount <= 0) throw new BadRequestException('Montant invalide');

    // 2. Identité du payeur : demandeur connecté, sinon profil d'identité de l'école.
    const [userRow, profile] = await Promise.all([
      userId
        ? this.prisma.user.findUnique({
            where: { id: userId },
            select: { email: true, firstName: true, lastName: true },
          })
        : Promise.resolve(null),
      this.prisma.tenantIdentityProfile.findFirst({
        where: { tenantId, isActive: true },
        orderBy: { version: 'desc' },
        select: { email: true, phonePrimary: true, whatsapp: true, schoolName: true },
      }),
    ]);
    const customer = {
      email: userRow?.email || profile?.email || '',
      firstname: userRow?.firstName || undefined,
      lastname: userRow?.lastName || undefined,
      phone_number: profile?.whatsapp || profile?.phonePrimary || undefined,
      countryName: undefined as string | undefined,
    };
    if (!customer.email) {
      throw new BadRequestException("Adresse e-mail du payeur introuvable — renseignez l'e-mail de l'école dans les Paramètres");
    }

    // 3. Paiement PENDING en base (payment_mode 'fedapay') puis transaction FedaPay.
    const tenant = await this.prisma.tenant.findUnique({ where: { id: tenantId }, select: { name: true } });
    const tenantName = tenant?.name || profile?.schoolName || 'École';
    const reference = `WA-ONL-${Date.now()}-${Math.random().toString(36).slice(2, 10).toUpperCase()}`;
    const payment = await this.prisma.whatsappPlanPayment.create({
      data: {
        tenantId,
        planId: body.type === 'PLAN' ? body.planId : undefined,
        type: body.type === 'TOPUP' ? 'TOPUP' : 'PLAN',
        billingCycle: body.type === 'PLAN' ? (body.billingCycle === 'ANNUAL' ? 'ANNUAL' : 'MONTHLY') : undefined,
        amount,
        currency: 'XOF',
        reference,
        status: 'PENDING',
        operator: 'FEDAPAY',
        paymentMode: 'fedapay',
      },
    });

    try {
      const session = await this.fedapay.createWhatsappPaymentSession({
        tenantId,
        paymentId: payment.id,
        reference,
        amount,
        currency: 'XOF',
        description: `Abonnement WhatsApp Academia Helm — ${tenantName}`,
        customer,
      });
      await this.prisma.whatsappPlanPayment.update({
        where: { id: payment.id },
        data: {
          transactionId: session.transactionId ? String(session.transactionId) : null,
          paymentUrl: session.paymentUrl ?? null,
        },
      });
      this.logger.log(
        `[WHATSAPP] Paiement EN LIGNE créé ${reference} (${payment.type}, ${amount} FCFA) pour ${tenantName}${userId ? ` par user ${userId}` : ''}`,
      );
      return {
        paymentId: payment.id,
        reference,
        amount,
        currency: 'XOF',
        description,
        planName: planName || undefined,
        paymentUrl: session.paymentUrl,
        transactionId: session.transactionId,
        status: 'PENDING',
        message: session.paymentUrl
          ? 'Redirection vers la page de paiement sécurisée FedaPay…'
          : 'Session créée mais URL de paiement absente — contactez le support Academia Helm.',
      };
    } catch (err: any) {
      // Transaction FedaPay impossible → le paiement repasse en FAILED (jamais activé).
      await this.prisma.whatsappPlanPayment.update({
        where: { id: payment.id },
        data: { status: 'FAILED' },
      }).catch(() => undefined);
      this.logger.error(`[WHATSAPP] Échec session FedaPay ${reference} : ${err?.message}`, err?.stack);
      throw new BadRequestException(`Impossible d'initialiser le paiement en ligne : ${err?.message || 'erreur FedaPay'}`);
    }
  }

  /* ══════════ PAIEMENT MANUEL (ESPÈCES + OTP) — LOT 225 ══════════ */

  /**
   * Demande d'activation / renouvellement par PAIEMENT EN ESPÈCES (manuel).
   * Aucun webhook de vérification : le système génère un code OTP à 6 chiffres
   * et l'envoie PAR EMAIL sur le COMPTE ACADEMIA HELM (YEHI OR Tech). L'école
   * paie en espèces, demande le code, l'admin communique le code après
   * vérification du paiement ; l'école saisit le code → verifyManualPaymentOtp
   * active ou renouvelle l'abonnement (pattern de l'onglet Bilingue des
   * Paramètres — même mécanique, même destinataire).
   */
  async requestManualPaymentOtp(
    tenantId: string,
    body: { type: 'PLAN' | 'TOPUP'; planId?: string; billingCycle?: 'MONTHLY' | 'ANNUAL' },
    userId?: string,
  ) {
    let amount = 0;
    let description = '';
    let planName = '';
    if (body.type === 'TOPUP') {
      amount = TOPUP_PRICE_XOF;
      description = `Recharge WhatsApp ${TOPUP_CREDITS} cr\u00e9dits`;
    } else {
      if (!body.planId) throw new BadRequestException('Plan requis');
      const plan = await this.prisma.whatsappPlan.findUnique({ where: { id: body.planId } });
      if (!plan) throw new BadRequestException('Plan introuvable');
      const cycle = body.billingCycle === 'ANNUAL' ? 'ANNUAL' : 'MONTHLY';
      amount = cycle === 'ANNUAL' ? plan.priceAnnualXof : plan.priceMonthlyXof;
      planName = plan.name;
      description = `Plan WhatsApp ${plan.name} (${cycle === 'ANNUAL' ? 'annuel' : 'mensuel'})`;
    }

    const code = crypto.randomInt(100000, 999999).toString();
    const codeHash = crypto.createHash('sha256').update(code).digest('hex');
    const expiresAt = new Date(Date.now() + WHATSAPP_OTP_VALIDITY_MINUTES * 60 * 1000);

    const payment = await this.prisma.whatsappPlanPayment.create({
      data: {
        tenantId,
        planId: body.type === 'PLAN' ? body.planId : undefined,
        type: body.type === 'TOPUP' ? 'TOPUP' : 'PLAN',
        billingCycle: body.type === 'PLAN' ? (body.billingCycle === 'ANNUAL' ? 'ANNUAL' : 'MONTHLY') : undefined,
        amount,
        currency: 'XOF',
        reference: `CASH-${Date.now()}-${Math.random().toString(36).slice(2, 10).toUpperCase()}`,
        status: 'PENDING',
        operator: 'CASH',
        paymentMode: 'cash',
        pendingOtpCode: codeHash,
        pendingOtpExpiresAt: expiresAt,
        pendingOtpAttempts: 0,
      },
    });

    // Email du code au compte Academia Helm (comme l'OTP bilingue)
    const tenant = await this.prisma.tenant.findUnique({ where: { id: tenantId }, select: { name: true } });
    const tenantName = tenant?.name || '\u00c9cole non identifi\u00e9e';
    try {
      await this.emailService.sendEmail({
        to: WHATSAPP_OTP_RECIPIENT_EMAIL,
        subject: `[Academia Helm] Code OTP WhatsApp Cloud \u2014 ${tenantName} (${description})`,
        html: `
          <div style="font-family: Arial, sans-serif; max-width: 560px; margin: 0 auto; padding: 24px;">
            <h2 style="color: #1e3a8a;">Abonnement WhatsApp Cloud \u2014 paiement en esp\u00e8ces</h2>
            <p>Une \u00e9cole d\u00e9clare avoir pay\u00e9 EN ESP\u00c8CES son abonnement WhatsApp Cloud API.</p>
            <p><strong>\u00c9cole :</strong> ${tenantName}</p>
            <p><strong>Objet :</strong> ${description}</p>
            <p><strong>Montant :</strong> ${amount} FCFA</p>
            <p><strong>R\u00e9f\u00e9rence :</strong> ${payment.reference}</p>
            <p>Code OTP \u00e0 communiquer \u00e0 l'\u00e9cole (apr\u00e8s v\u00e9rification du paiement) :</p>
            <div style="text-align: center; margin: 24px 0;">
              <span style="display: inline-block; font-size: 32px; font-weight: bold; letter-spacing: 6px; color: #1e3a8a; background: #eff6ff; padding: 12px 24px; border-radius: 12px;">${code}</span>
            </div>
            <p style="color: #6b7280; font-size: 13px;">Ce code est valable ${WHATSAPP_OTP_VALIDITY_MINUTES} minutes (${WHATSAPP_OTP_MAX_ATTEMPTS} tentatives maximum). Si vous n'\u00eates pas \u00e0 l'origine de cette demande, ignorez cet email.</p>
            <hr style="margin: 24px 0; border: none; border-top: 1px solid #e5e7eb;">
            <p style="color: #9ca3af; font-size: 12px;">Academia Helm \u2014 YEHI OR Tech</p>
          </div>
        `,
        text: `Abonnement WhatsApp Cloud (esp\u00e8ces) \u2014 \u00c9cole: ${tenantName} \u2014 ${description} \u2014 ${amount} FCFA \u2014 R\u00e9f ${payment.reference}. Code OTP: ${code} (valable ${WHATSAPP_OTP_VALIDITY_MINUTES} minutes).`,
      });
    } catch (err: any) {
      this.logger.error(`[WhatsApp OTP] \u00c9chec d'envoi \u00e0 ${WHATSAPP_OTP_RECIPIENT_EMAIL}: ${err.message}`, err.stack);
      await this.prisma.whatsappPlanPayment.delete({ where: { id: payment.id } });
      throw new BadRequestException(`Impossible d'envoyer le code OTP au compte Academia Helm. R\u00e9essayez. D\u00e9tail : ${err.message}`);
    }
    this.logger.log(`[WhatsApp OTP] Code envoy\u00e9 \u00e0 ${WHATSAPP_OTP_RECIPIENT_EMAIL} pour ${tenantName} (${payment.reference}, ${amount} FCFA${userId ? `, user ${userId}` : ''})`);

    return {
      paymentId: payment.id,
      reference: payment.reference,
      amount,
      description,
      planName: planName || undefined,
      expiresAt,
      message: `Un code de validation a \u00e9t\u00e9 envoy\u00e9 au compte Academia Helm. Contactez YEHI OR Tech pour l'obtenir (valable ${WHATSAPP_OTP_VALIDITY_MINUTES} minutes), puis saisissez-le ci-dessous.`,
    };
  }

  /**
   * V\u00e9rification du code OTP (paiement en esp\u00e8ces) \u2192 activation ou
   * renouvellement de l'abonnement WhatsApp Cloud. Idempotent : une
   * r\u00e9f\u00e9rence d\u00e9j\u00e0 valid\u00e9e est refus\u00e9e (le code est consomm\u00e9).
   */
  async verifyManualPaymentOtp(
    tenantId: string,
    body: { reference: string; code: string },
    userId?: string,
  ) {
    const payment = await this.prisma.whatsappPlanPayment.findFirst({
      where: { reference: body.reference, tenantId },
    });
    if (!payment) throw new BadRequestException('Paiement introuvable');
    if (payment.status === 'SUCCESSFUL') {
      throw new BadRequestException('Ce paiement a d\u00e9j\u00e0 \u00e9t\u00e9 valid\u00e9');
    }
    if (payment.status === 'FAILED') {
      throw new BadRequestException('Ce paiement a \u00e9t\u00e9 annul\u00e9 \u2014 faites une nouvelle demande');
    }
    if (!payment.pendingOtpCode || !payment.pendingOtpExpiresAt) {
      throw new BadRequestException('Aucun code OTP en attente pour ce paiement');
    }
    if (new Date(payment.pendingOtpExpiresAt).getTime() < Date.now()) {
      throw new BadRequestException(`Code expir\u00e9 \u2014 demandez un nouveau code (valable ${WHATSAPP_OTP_VALIDITY_MINUTES} minutes)`);
    }
    if (payment.pendingOtpAttempts >= WHATSAPP_OTP_MAX_ATTEMPTS) {
      await this.prisma.whatsappPlanPayment.update({
        where: { id: payment.id },
        data: { status: 'FAILED' },
      });
      throw new BadRequestException('Trop de tentatives \u2014 faites une nouvelle demande de code');
    }

    const hashedInput = crypto.createHash('sha256').update(String(body.code || '').trim()).digest('hex');
    if (hashedInput !== payment.pendingOtpCode) {
      await this.prisma.whatsappPlanPayment.update({
        where: { id: payment.id },
        data: { pendingOtpAttempts: payment.pendingOtpAttempts + 1 },
      });
      const left = WHATSAPP_OTP_MAX_ATTEMPTS - payment.pendingOtpAttempts - 1;
      throw new BadRequestException(
        left > 0
          ? `Code incorrect \u2014 ${left} tentative(s) restante(s)`
          : 'Code incorrect \u2014 trop de tentatives, faites une nouvelle demande',
      );
    }

    // Code valide \u2192 paiement confirm\u00e9 + activation / recharge (m\u00eame logique
    // que la confirmation webhook : activatePlan / applyTopup).
    await this.prisma.whatsappPlanPayment.update({
      where: { id: payment.id },
      data: {
        status: 'SUCCESSFUL',
        confirmedAt: new Date(),
        pendingOtpCode: null,
        pendingOtpExpiresAt: null,
        pendingOtpAttempts: 0,
      },
    });
    if (payment.type === 'TOPUP') {
      await this.quota.applyTopup(tenantId, payment.id);
    } else if (payment.planId) {
      await this.quota.activatePlan(tenantId, payment.planId, (payment.billingCycle as any) || 'MONTHLY', payment.id);
    }
    const snap = await this.quota.getSnapshot(tenantId);
    this.logger.log(`[WhatsApp OTP] Paiement ${payment.reference} valid\u00e9 par code OTP (${payment.type}, ${payment.amount} FCFA) \u2014 \u00e9cole ${tenantId}${userId ? ` par user ${userId}` : ''}`);
    return {
      status: 'SUCCESSFUL',
      subscription: snap,
      message: 'Paiement valid\u00e9 : l\'abonnement WhatsApp Cloud est actif avec son quota de cr\u00e9dits.',
    };
  }

  /**
   * Confirmation d'un paiement — appelée par le webhook FeexPay (et par le
   * sondage de statut en repli). Idempotent : référence déjà confirmée → no-op.
   */
  async confirmPayment(reference: string, status: 'SUCCESSFUL' | 'FAILED'): Promise<{ processed: boolean }> {
    const payment = await this.prisma.whatsappPlanPayment.findUnique({ where: { reference } });
    if (!payment) return { processed: false };
    if (payment.status !== 'PENDING') return { processed: true }; // déjà confirmé

    if (status !== 'SUCCESSFUL') {
      await this.prisma.whatsappPlanPayment.update({
        where: { id: payment.id },
        data: { status: 'FAILED' },
      });
      return { processed: true };
    }

    await this.prisma.whatsappPlanPayment.update({
      where: { id: payment.id },
      data: { status: 'SUCCESSFUL', confirmedAt: new Date() },
    });

    if (payment.type === 'TOPUP') {
      await this.quota.applyTopup(payment.tenantId, payment.id);
    } else if (payment.type === 'REACTIVATION' && payment.planId) {
      await this.quota.activatePlan(payment.tenantId, payment.planId, (payment.billingCycle as any) || 'MONTHLY', payment.id);
    } else if (payment.planId) {
      await this.quota.activatePlan(payment.tenantId, payment.planId, (payment.billingCycle as any) || 'MONTHLY', payment.id);
    }
    this.logger.log(`[WHATSAPP] Paiement ${reference} confirmé (${payment.type}, ${payment.amount} FCFA) pour l'école ${payment.tenantId}`);
    return { processed: true };
  }

  /**
   * Sondage de statut d'un paiement (repli du webhook) : paiement EN LIGNE
   * FedaPay → statut réel interrogé auprès de FedaPay ; Mobile Money FeexPay
   * (historique) → statut FeexPay. Idempotent via confirmPayment.
   */
  async pollPayment(tenantId: string, reference: string) {
    const payment = await this.prisma.whatsappPlanPayment.findFirst({
      where: { reference, tenantId },
    });
    if (!payment) throw new BadRequestException('Paiement introuvable');
    if (payment.status === 'PENDING') {
      if (payment.paymentMode === 'fedapay') {
        // ⭐ 2026-12-07 — paiement EN LIGNE FedaPay (comme le sign-up).
        // verifyTransactionStatus peut échouer (réseau) : on ne casse pas le
        // sondage, le webhook reste la source de vérité première.
        if (payment.transactionId) {
          try {
            const remote = await this.fedapay.verifyTransactionStatus(payment.transactionId);
            const st = String(remote?.status || '').toLowerCase();
            if (st === 'approved' || st === 'completed') {
              await this.confirmPayment(reference, 'SUCCESSFUL');
            } else if (st === 'declined' || st === 'failed' || st === 'canceled') {
              await this.confirmPayment(reference, 'FAILED');
            }
          } catch (e: any) {
            this.logger.warn(`[WHATSAPP] Vérification FedaPay ${reference} : ${e?.message}`);
          }
        }
      } else {
        const remote = await this.feexpay.getTransactionStatus(reference);
        const remoteStatus = String(remote?.status || '').toUpperCase();
        if (remoteStatus === 'SUCCESSFUL') {
          await this.confirmPayment(reference, 'SUCCESSFUL');
        } else if (remoteStatus === 'FAILED') {
          await this.confirmPayment(reference, 'FAILED');
        }
      }
    }
    const fresh = await this.prisma.whatsappPlanPayment.findUnique({ where: { reference } });
    return {
      reference,
      status: fresh?.status,
      type: fresh?.type,
      amount: fresh?.amount,
      confirmedAt: fresh?.confirmedAt,
      paymentMode: fresh?.paymentMode,
    };
  }

  /** Historique des paiements de l'école (reçus PDF affichables, CDC §4.10). */
  async getPayments(tenantId: string) {
    const payments = await this.prisma.whatsappPlanPayment.findMany({
      where: { tenantId },
      orderBy: { createdAt: 'desc' },
      take: 50,
      include: { plan: { select: { name: true, code: true } } },
    });
    return payments.map((p) => ({
      id: p.id,
      type: p.type,
      planName: p.plan?.name,
      billingCycle: p.billingCycle,
      amount: p.amount,
      currency: p.currency,
      status: p.status,
      reference: p.reference,
      createdAt: p.createdAt,
      confirmedAt: p.confirmedAt,
    }));
  }

  /* ═════════════════════ HISTORIQUE + MESSAGES BLOQUÉS ══════════════════ */

  async getHistory(
    tenantId: string,
    page = 1,
    pageSize = 20,
  ) {
    const where = { tenantId, provider: 'meta-cloud' };
    const [total, logs] = await Promise.all([
      this.prisma.whatsappLog.count({ where }),
      this.prisma.whatsappLog.findMany({
        where,
        orderBy: { createdAt: 'desc' },
        skip: (page - 1) * pageSize,
        take: pageSize,
        select: {
          id: true, createdAt: true, recipient: true, recipientName: true, module: true,
          templateKey: true, categoryDeclared: true, categoryBilled: true, status: true,
          errorCode: true, errorMessage: true, blockedReason: true, creditsReserved: true,
          creditsBilled: true, message: true,
        },
      }),
    ]);
    return { total, page, pageSize, items: logs };
  }

  /** Messages bloqués ou échoués (CDC §4.7) — jamais perdus, renvoi MANUEL. */
  async getBlocked(tenantId: string) {
    const items = await this.prisma.whatsappLog.findMany({
      where: {
        tenantId,
        provider: 'meta-cloud',
        status: { in: ['BLOCKED_QUOTA', 'FAILED', 'BLOCKED_OPTOUT', 'INVALID_NUMBER'] },
      },
      orderBy: { createdAt: 'desc' },
      take: 50,
      select: {
        id: true, createdAt: true, recipient: true, recipientName: true, module: true,
        templateKey: true, status: true, errorCode: true, errorMessage: true, blockedReason: true,
        relatedEntityId: true, relatedEntityType: true, variables: true,
      },
    });
    return { items };
  }

  /** Renvoi manuel d'un message bloqué : re-joue l'envoi via la chaîne complète. */
  async resendBlocked(tenantId: string, logId: string, userId?: string) {
    const log = await this.prisma.whatsappLog.findFirst({
      where: { id: logId, tenantId, provider: 'meta-cloud' },
    });
    if (!log) throw new BadRequestException('Message introuvable');
    if (!log.templateKey || !log.variables) {
      throw new BadRequestException('Message sans modèle Cloud : renvoi impossible');
    }
    if (!['BLOCKED_QUOTA', 'FAILED'].includes(log.status)) {
      throw new BadRequestException(`Seuls les messages bloqués ou échoués peuvent être renvoyés (statut actuel : ${log.status})`);
    }
    const vars = { ...(log.variables as Record<string, string>) };
    delete vars.__button_suffix;
    // ⭐ 2026-12-07 — le marqueur d'essai gratuit ne doit PAS survivre au renvoi :
    // le message re-joué est re-jugé normalement (essai restant ou crédits payés).
    delete vars.__trial_send;
    const result = await this.cloud.send({
      tenantId,
      module: log.module || 'communication',
      templateKey: log.templateKey,
      to: log.recipient,
      variables: vars,
      recipientName: log.recipientName ?? undefined,
      recipientType: log.recipientType ?? undefined,
      recipientId: log.recipientId ?? undefined,
      relatedEntityId: log.relatedEntityId ?? undefined,
      relatedEntityType: log.relatedEntityType ?? undefined,
      triggeredBy: 'STAFF',
      triggeredByUserId: userId,
    });
    return result;
  }

  /* ═══════════ NUMÉROS NON WHATSAPP (registre 131026, avis Meta AI) ═══════════ */

  /**
   * ⭐ 2026-12-20 — Sous-onglet « Numéros non WhatsApp » (directive promoteur,
   * avis Meta AI) : liste des numéros consignés hors WhatsApp pour cette école.
   * Ces numéros sont bloqués EN AMONT par le filtre contacts (guardRecipientContact)
   * et par le filtre réactif (webhook 131026) — aucun crédit n'est consommé pour eux.
   */
  async getInvalidNumbers(tenantId: string) {
    const [items, total, last30d] = await Promise.all([
      this.prisma.whatsappInvalidNumber.findMany({
        where: { tenantId },
        orderBy: { lastAttemptAt: 'desc' },
        take: 200,
      }),
      this.prisma.whatsappInvalidNumber.count({ where: { tenantId } }),
      this.prisma.whatsappInvalidNumber.count({
        where: { tenantId, lastAttemptAt: { gte: new Date(Date.now() - 30 * 24 * 3600 * 1000) } },
      }),
    ]);
    return { total, last30d, items };
  }

  /**
   * Déblocage MANUEL d'un numéro consigné (ex. : le parent a installé WhatsApp
   * ou l'école a corrigé le numéro dans sa fiche). La suppression du registre
   * réactive le filtre contacts normal : le prochain envoi repasse par le
   * pré-check Meta (ou le filtre réactif 131026 si le numéro reste invalide) —
   * JAMAIS de retry automatique vers un numéro non validé.
   */
  async unlockInvalidNumber(tenantId: string, id: string) {
    const row = await this.prisma.whatsappInvalidNumber.findFirst({ where: { id, tenantId } });
    if (!row) throw new BadRequestException('Numéro introuvable dans le registre');
    await this.prisma.whatsappInvalidNumber.delete({ where: { id } });
    return { unlocked: true, phone: row.phone };
  }

  /* ═══════════════════════════ DIVERS ═══════════════════════════════════ */

  async setEmailFallback(tenantId: string, enabled: boolean) {
    await this.quota.setEmailFallback(tenantId, !!enabled);
    return { emailFallback: !!enabled };
  }

  /* ══════════ PRÉFÉRENCES D'ENVOI (LOT 225) ══════════ */

  /**
   * Préférences d'envoi de l'école : envoi par API Cloud PRIORITAIRE sur le
   * lien WhatsApp + envoi automatique du reçu à l'encaissement. Le tout ne
   * prend effet qu'avec un plan actif et sous réserve du quota restant —
   * sinon le système refuse l'envoi Cloud et propose le lien WhatsApp.
   */
  async getPreferences(tenantId: string) {
    const snap = await this.quota.getSnapshot(tenantId);
    return {
      cloudPreferred: snap.cloudPreferred !== false,
      autoSendReceipts: !!snap.autoSendReceipts,
      emailFallback: !!snap.emailFallback,
      planActive: snap.hasSubscription && ['ACTIVE', 'QUOTA_REACHED'].includes(snap.status),
      remaining: snap.remaining,
      mode: this.cloud.mode,
    };
  }

  async setPreferences(
    tenantId: string,
    prefs: { cloudPreferred?: boolean; autoSendReceipts?: boolean },
  ) {
    await this.quota.setSendPreferences(tenantId, prefs);
    return this.getPreferences(tenantId);
  }

  /**
   * Synchronise le statut d'approbation des modèles depuis Meta (live) ou
   * réinitialise les définitions du registre (simulation). Le statut APPROVED
   * débloque l'envoi réel (CDC §5.2).
   */
  async syncTemplates(): Promise<{ templates: Array<{ templateKey: string; metaName: string; category: string; creditCost: number; metaStatus: string }>; syncedFromMeta: boolean }> {
    await this.quota.ensureSeedData();
    let syncedFromMeta = false;
    const token = this.config.get<string>('WHATSAPP_ACCESS_TOKEN', '');
    const wabaId = this.config.get<string>('WHATSAPP_WABA_ID', '');
    if (this.cloud.mode === 'live' && token && wabaId) {
      try {
        const controller = new AbortController();
        const timeout = setTimeout(() => controller.abort(), 15000);
        const res = await fetch(`https://graph.facebook.com/${this.cloud.apiVersion}/${wabaId}/message_templates?limit=100`, {
          headers: { Authorization: `Bearer ${token}` },
          signal: controller.signal,
        });
        clearTimeout(timeout);
        if (res.ok) {
          const data: any = await res.json();
          for (const t of data?.data ?? []) {
            const def = WHATSAPP_CLOUD_TEMPLATES.find((x) => x.metaName === t.name);
            if (!def) continue;
            const status = String(t.status || 'PENDING').toUpperCase();
            await this.prisma.whatsappTemplate.updateMany({
              where: { templateKey: def.templateKey },
              data: { metaStatus: status === 'APPROVED' ? 'APPROVED' : status === 'REJECTED' ? 'REJECTED' : status === 'PAUSED' ? 'PAUSED' : 'PENDING' },
            });
          }
          syncedFromMeta = true;
        }
      } catch (e: any) {
        this.logger.warn(`syncTemplates Meta : ${e?.message}`);
      }
    }
    const templates = await this.prisma.whatsappTemplate.findMany({
      orderBy: { templateKey: 'asc' },
    });
    return {
      syncedFromMeta,
      templates: templates.map((t) => ({
        templateKey: t.templateKey,
        metaName: t.metaName,
        category: t.category,
        creditCost: t.creditCost,
        metaStatus: t.metaStatus,
      })),
    };
  }

  /** Garde serveur : lecture plateforme uniquement (marges/coûts, CDC §16.4.3). */
  assertPlatformAdmin(user: any): void {
    const role = user?.role || user?.platformRole;
    if (!['PLATFORM_SUPER_ADMIN', 'PLATFORM_OWNER', 'PLATFORM_ADMIN', 'SUPER_ADMIN'].includes(role)) {
      throw new ForbiddenException('Accès réservé au super administrateur YEHI OR Tech');
    }
  }

  /* ═══════════════════════════════════════════════════════════════════════
   * ⭐ DIAGNOSTIC META (2026-12-19) — définitions RÉELLES + envoi de test.
   *
   * Pendant l'attente d'approbation des 7 modèles du registre Cloud, Meta a
   * déjà validé l'ancienne génération (ex. bulletin_published). Le test et le
   * câblage doivent s'appuyer sur la définition TELLE QU'APPROUVÉE par Meta —
   * corps, variables nommées/positionnelles, en-tête, pied de page, boutons —
   * sinon Meta répond 132000/132001.
   * ═══════════════════════════════════════════════════════════════════════ */

  /**
   * POST /settings/whatsapp/meta-templates — liste brute des modèles réels du
   * WABA (tous, y compris hors registre Cloud) avec leur définition complète :
   * statut réel d'approbation, langue, corps, en-tête, pied de page, boutons.
   * Lecture seule — aucun envoi.
   */
  async listMetaTemplates(wabaOverride?: string): Promise<{
    mode: string;
    wabaConfigured: boolean;
    wabaId: string;
    templates: Array<Record<string, any>>;
  }> {
    const token = this.config.get<string>('WHATSAPP_ACCESS_TOKEN', '');
    const wabaId = (wabaOverride || '').trim() || this.config.get<string>('WHATSAPP_WABA_ID', '');
    if (!token || !wabaId) {
      throw new BadRequestException(
        'WHATSAPP_ACCESS_TOKEN / WHATSAPP_WABA_ID non configurés côté serveur — synchronisation Meta impossible.',
      );
    }
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), 15000);
    const res = await fetch(
      `https://graph.facebook.com/${this.cloud.apiVersion}/${wabaId}/message_templates?limit=200&fields=name,status,language,category,rejected_reason,components`,
      { headers: { Authorization: `Bearer ${token}` }, signal: controller.signal },
    );
    clearTimeout(timeout);
    const bodyText = await res.text();
    if (!res.ok) {
      throw new BadRequestException(`Meta message_templates : ${bodyText.slice(0, 400)}`);
    }
    const data = JSON.parse(bodyText);
    const templates = (data?.data ?? []).map((t: any) => {
      const comps: any[] = t.components ?? [];
      const header = comps.find((c) => String(c.type).toUpperCase() === 'HEADER');
      const body = comps.find((c) => String(c.type).toUpperCase() === 'BODY');
      const footer = comps.find((c) => String(c.type).toUpperCase() === 'FOOTER');
      const buttonsComp = comps.find((c) => String(c.type).toUpperCase() === 'BUTTONS');
      const buttons = (buttonsComp?.buttons ?? []).map((b: any) => ({
        type: b.type,
        text: b.text,
        url: b.url,
        hasVariable: /\{\{[^}]+\}\}/.test(String(b.url || '')),
        urlVariable: (String(b.url || '').match(/\{\{([^}]+)\}\}/) || [])[1] || null,
      }));
      const bodyTextVal = String(body?.text ?? '');
      const bodyVariables = (bodyTextVal.match(/\{\{([a-z0-9_]+)\}\}/gi) || []).map((v: string) => v.slice(2, -2));
      return {
        name: t.name,
        status: String(t.status || '').toUpperCase(),
        // ⭐ 2026-12-20 — motif de rejet Meta (visibilité promoteur + diagnostic)
        rejectedReason: t.rejected_reason ?? null,
        language: t.language,
        category: t.category,
        header: header ? { format: header.format || 'TEXT', text: header.text ?? null, hasVariable: /\{\{[^}]+\}\}/.test(String(header.text ?? '')) } : null,
        bodyText: bodyTextVal,
        bodyVariableCount: bodyVariables.length,
        bodyVariables,
        footer: footer?.text ?? null,
        buttons,
      };
    });
    return { mode: this.cloud.mode, wabaConfigured: true, wabaId, templates };
  }

  /**
   * POST /settings/whatsapp/meta-accounts — DÉCOUVERTE complète de l'espace
   * Meta accessible au jeton : entreprises (businesses), WABA détenus, numéros
   * de téléphone de chaque WABA, modèles résumés par WABA, et comparaison avec
   * la configuration applicative actuelle (WHATSAPP_WABA_ID / resolveSender).
   * Diagnostic du cas « WABA pointé ≠ WABA réel des modèles approuvés ».
   */
  async listMetaAccounts(tenantId: string): Promise<Record<string, any>> {
    const token = this.config.get<string>('WHATSAPP_ACCESS_TOKEN', '');
    if (!token) throw new BadRequestException('WHATSAPP_ACCESS_TOKEN non configuré côté serveur.');
    const api = this.cloud.apiVersion;
    const gFetch = async (path: string): Promise<Record<string, any>> => {
      const ctrl = new AbortController();
      const t = setTimeout(() => ctrl.abort(), 15000);
      const r = await fetch(`https://graph.facebook.com/${api}/${path}`, {
        headers: { Authorization: `Bearer ${token}` }, signal: ctrl.signal,
      });
      clearTimeout(t);
      const txt = await r.text();
      let json: any = {};
      try { json = JSON.parse(txt); } catch { /* non JSON */ }
      return { ok: r.ok, status: r.status, body: json, raw: txt.slice(0, 300) };
    };

    const me = await gFetch('me?fields=id,name');
    const tokenType = String(me.body?.name || '');

    // ⭐ Sonde 1 : les WABA assignés AU JETON (utilisateur système) — ne
    //    nécessite PAS business_management, contrairement à me/businesses.
    const meId = String(me.body?.id || '');
    const assigned = meId ? await gFetch(`${meId}/assigned_whatsapp_business_accounts?fields=id,name,account_review_status&limit=50`) : { ok: false, status: 0, body: {}, raw: 'me.id inconnu' };

    // Sonde 2 : détails du WABA configuré + ses numéros + son numéro émetteur.
    const envWabaPre = this.config.get<string>('WHATSAPP_WABA_ID', '');
    const envWabaDetails = envWabaPre ? await gFetch(`${envWabaPre}?fields=id,name,account_review_status,business_verification_status,ownership_type,messaging_tier`) : { ok: false, status: 0, body: {}, raw: 'WHATSAPP_WABA_ID vide' };
    const envWabaPhones = envWabaPre ? await gFetch(`${envWabaPre}/phone_numbers?fields=id,display_phone_number,verified_name,quality_rating,code_verification_status&limit=50`) : { ok: false, status: 0, body: {}, raw: '' };
    const envPhoneId = this.config.get<string>('WHATSAPP_PHONE_NUMBER_ID', '');
    const envPhoneDetails = envPhoneId ? await gFetch(`${envPhoneId}?fields=id,display_phone_number,verified_name,quality_rating,platform_type`) : { ok: false, status: 0, body: {}, raw: 'WHATSAPP_PHONE_NUMBER_ID vide' };

    // Sonde 3 : si des WABA assignés existent, détails + modèles de CHACUN.
    const wabas: Array<Record<string, any>> = [];
    for (const w of (assigned.body?.data ?? [])) {
      const wabaIdStr = String(w.id);
      const phones = await gFetch(`${wabaIdStr}/phone_numbers?fields=id,display_phone_number,verified_name,quality_rating,code_verification_status&limit=50`);
      const tpl = await gFetch(`${wabaIdStr}/message_templates?limit=100&fields=name,status,language`);
      wabas.push({
        id: wabaIdStr,
        name: w.name,
        accountReviewStatus: w.account_review_status,
        source: 'assigned_whatsapp_business_accounts',
        phones: (phones.body?.data ?? []).map((p: any) => ({
          id: p.id, display: p.display_phone_number, name: p.verified_name,
          quality: p.quality_rating, codeStatus: p.code_verification_status,
        })),
        phonesError: phones.ok ? undefined : phones.raw,
        templates: (tpl.body?.data ?? []).map((x: any) => ({ name: x.name, status: String(x.status || '').toUpperCase(), language: x.language })),
        templatesError: tpl.ok ? undefined : tpl.raw,
      });
    }

    const businesses = await gFetch('me/businesses?limit=50&fields=id,name,verification_status');
    const bizList: any[] = businesses.body?.data ?? [];
    for (const biz of bizList) {
      const owned = await gFetch(`${biz.id}/whatsapp_business_accounts?limit=50&fields=id,name,account_review_status,business_verification_status,currency,timezone_id`);
      for (const w of (owned.body?.data ?? [])) {
        const wabaIdStr = String(w.id);
        if (wabas.some((x) => x.id === wabaIdStr)) continue;
        const phones = await gFetch(`${wabaIdStr}/phone_numbers?fields=id,display_phone_number,verified_name,quality_rating,code_verification_status&limit=50`);
        const tpl = await gFetch(`${wabaIdStr}/message_templates?limit=100&fields=name,status,language`);
        wabas.push({
          id: wabaIdStr,
          name: w.name,
          accountReviewStatus: w.account_review_status,
          businessVerificationStatus: w.business_verification_status,
          source: `business:${biz.name}`,
          phones: (phones.body?.data ?? []).map((p: any) => ({
            id: p.id, display: p.display_phone_number, name: p.verified_name,
            quality: p.quality_rating, codeStatus: p.code_verification_status,
          })),
          phonesError: phones.ok ? undefined : phones.raw,
          templates: (tpl.body?.data ?? []).map((x: any) => ({ name: x.name, status: String(x.status || '').toUpperCase(), language: x.language })),
          templatesError: tpl.ok ? undefined : tpl.raw,
        });
      }
    }

    // Configuration applicative actuelle pour comparaison.
    const envWaba = this.config.get<string>('WHATSAPP_WABA_ID', '');
    let senderInUse: { phoneNumberId: string; wabaId: string } | null = null;
    try { senderInUse = await this.cloud.resolveSender(tenantId); } catch { /* ignore */ }

    const envWabaSeen = wabas.some((w) => w.id === envWaba);
    let envWabaTemplates: Array<Record<string, any>> | null = null;
    if (!envWabaSeen && envWaba) {
      // Le WABA configuré n'est PAS dans les WABA découverts : sonder quand
      // même ses modèles directement (le jeton peut avoir l'accès modèle).
      const tplDirect = await gFetch(`${envWaba}/message_templates?limit=100&fields=name,status,language`);
      envWabaTemplates = tplDirect.ok
        ? (tplDirect.body?.data ?? []).map((x: any) => ({ name: x.name, status: String(x.status || '').toUpperCase(), language: x.language }))
        : [{ error: tplDirect.raw }];
    }

    return {
      tokenType,
      me: { id: me.body?.id ?? null, name: me.body?.name ?? null, raw: me.ok ? undefined : me.raw },
      assignedError: assigned.ok ? undefined : assigned.raw,
      envWabaDetails: envWabaDetails.ok ? envWabaDetails.body : { error: envWabaDetails.raw },
      envWabaPhones: envWabaPhones.ok ? (envWabaPhones.body?.data ?? []) : { error: envWabaPhones.raw },
      envPhoneDetails: envPhoneDetails.ok ? envPhoneDetails.body : { error: envPhoneDetails.raw },
      businesses: bizList.map((b) => ({ id: b.id, name: b.name, verificationStatus: b.verification_status })),
      businessesError: businesses.ok ? undefined : businesses.raw,
      wabas,
      envWabaTemplates,
      appConfig: {
        envWabaId: envWaba || null,
        envPhoneNumberId: envPhoneId || null,
        senderPhoneNumberIdInUse: senderInUse?.phoneNumberId || null,
        senderWabaIdInUse: senderInUse?.wabaId || null,
      },
      note: envWaba && wabas.length > 0 && !envWabaSeen
        ? `ATTENTION : WHATSAPP_WABA_ID (${envWaba}) ne fait PAS partie des WABA assignés au jeton — les modèles approuvés sont probablement sur un AUTRE WABA (voir wabas[]).`
        : undefined,
    };
  }

  /**
   * POST /settings/whatsapp/test-template — envoi de test RÉEL d'un modèle
   * approuvé par Meta, construit depuis la définition TELLE QU'APPROUVÉE
   * (et non depuis le registre local) : composants garantis conformes.
   *
   * body : { templateName, to, values?: string[], namedValues?: Record<string,string>,
   *          buttonValues?: string[], preview?: boolean }
   *   - values      : valeurs du corps + en-tête variable, ORDRE D'APPARITION ;
   *   - namedValues : valeurs par nom de variable ({{parent_name}}) ou par
   *     bouton (subdomain, whatsapp_number, phone_number) ;
   *   - buttonValues: valeurs des boutons URL variables, ordre d'apparition.
   * preview=true → retourne le payload sans appeler Meta (aucun envoi).
   */
  async testMetaTemplate(
    tenantId: string,
    input: { templateName: string; to: string; values?: string[]; namedValues?: Record<string, string>; buttonValues?: string[]; preview?: boolean; wabaId?: string; phoneNumberId?: string; headerDocumentLink?: string; headerDocumentId?: string },
    userId?: string,
  ) {
    // ⭐ 2026-12-23 (directive promoteur) — INTERDICTION ABSOLUE d'envoyer des
    //    messages de test au numéro du promoteur d'école (+229 01 95 28 00 86)
    //    — quel que soit le format (22995280086 / 2290195280086 : même
    //    suffixe). Les tests partent sur le numéro personnel du promoteur :
    //    +229 01 95 72 22 34 (suffixe 95722234).
    const BLOCKED_TEST_SUFFIXES = ['95280086'];
    const TEST_RECIPIENT_HINT = '+229 01 95 72 22 34';
    const toDigits = String(input.to || '').replace(/\D+/g, '');
    const toSuffix = toDigits.slice(-8);
    if (toSuffix && BLOCKED_TEST_SUFFIXES.includes(toSuffix)) {
      throw new BadRequestException(
        `Envoi de test interdit vers ${input.to} (numéro du promoteur d'école). ` +
          `Utilisez le numéro personnel du promoteur : ${TEST_RECIPIENT_HINT}.`,
      );
    }
    const token = this.config.get<string>('WHATSAPP_ACCESS_TOKEN', '');
    if (!token) {
      throw new BadRequestException('WHATSAPP_ACCESS_TOKEN non configuré côté serveur.');
    }
    const wabaId = (input.wabaId || '').trim() || this.config.get<string>('WHATSAPP_WABA_ID', '');
    if (!wabaId) {
      throw new BadRequestException('WHATSAPP_WABA_ID manquant (et aucun wabaId fourni).');
    }
    const name = String(input.templateName || '').trim();
    if (!name) throw new BadRequestException('templateName requis.');
    if (!input.to) throw new BadRequestException('to (numéro destinataire) requis.');

    // ── 1. Définition réelle depuis Meta (source de vérité) ──
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), 15000);
    const res = await fetch(
      `https://graph.facebook.com/${this.cloud.apiVersion}/${wabaId}/message_templates?limit=200&fields=name,status,language,category,parameter_format,components`,
      { headers: { Authorization: `Bearer ${token}` }, signal: controller.signal },
    );
    clearTimeout(timeout);
    if (!res.ok) {
      throw new BadRequestException(`Meta message_templates : ${(await res.text()).slice(0, 300)}`);
    }
    const data = JSON.parse(await res.text());
    const tpl = (data?.data ?? []).find((t: any) => t.name === name);
    if (!tpl) {
      throw new BadRequestException(`Modèle « ${name} » introuvable sur ce WABA Meta.`);
    }
    const metaStatus = String(tpl.status || '').toUpperCase();
    const paramFormat = String(tpl.parameter_format || 'POSITIONAL').toUpperCase();
    const comps: any[] = tpl.components ?? [];
    const headerComp = comps.find((c) => String(c.type).toUpperCase() === 'HEADER');
    const bodyComp = comps.find((c) => String(c.type).toUpperCase() === 'BODY');
    const buttonsComp = comps.find((c) => String(c.type).toUpperCase() === 'BUTTONS');
    const bodyText = String(bodyComp?.text ?? '');
    const bodyPlaceholders = (bodyText.match(/\{\{([a-z0-9_]+)\}\}/gi) || []).map((v: string) => v.slice(2, -2));

    // ── 2. Résolution des valeurs (nommé > positionnel > ordre d'apparition) ──
    const named = input.namedValues || {};
    const ordered = input.values || [];
    const resolveValue = (placeholder: string, idx: number): string | undefined =>
      named[placeholder] ?? named[`var_${idx + 1}`] ?? named[String(idx + 1)] ?? ordered[idx];

    // ⬟ FIX 2026-12-19 (erreur "Parameter name is missing or empty") : les
    //    modèles à parameter_format NAMED exigent "parameter_name" sur CHAQUE
    //    paramètre texte ; les POSITIONAL l'acceptent aussi quand il correspond
    //    au nom interne ('1','2'…). On construit les composants selon le
    //    format du modèle, et en cas d'échec #100 on retente avec l'autre forme.
    const buildComponents = (useParameterName: boolean): Record<string, any>[] => {
      const compsOut: Record<string, any>[] = [];
      if (bodyPlaceholders.length > 0) {
        compsOut.push({
          type: 'body',
          parameters: bodyPlaceholders.map((ph, idx) => ({
            type: 'text',
            text: resolveValue(ph, idx) ?? '',
            ...(useParameterName ? { parameter_name: ph } : {}),
          })),
        });
      }
      const headerFormat = String(headerComp?.format ?? '').toUpperCase();
      const headerTextV = String(headerComp?.text ?? '');
      const headerPlaceholderV = (headerTextV.match(/\{\{([a-z0-9_]+)\}\}/i) || [])[1];
      if (headerPlaceholderV) {
        compsOut.push({
          type: 'header',
          parameters: [{
            type: 'text',
            text: resolveValue(headerPlaceholderV, bodyPlaceholders.length) ?? '',
            ...(useParameterName ? { parameter_name: headerPlaceholderV } : {}),
          }],
        });
      } else if (headerFormat === 'DOCUMENT') {
        // ⭐ 2026-12-20 (1.0.136) — header DOCUMENT (PDF joint) : paramètre
        //    OBLIGATOIRE à l'envoi — lien public OU id média Meta.
        if (input.headerDocumentLink) {
          compsOut.push({ type: 'header', parameters: [{ type: 'document', document: { link: input.headerDocumentLink } }] });
        } else if (input.headerDocumentId) {
          compsOut.push({ type: 'header', parameters: [{ type: 'document', document: { id: input.headerDocumentId } }] });
        }
      }
      compsOut.push(...buttonComponents);
      return compsOut;
    };

    const missing: string[] = [];
    bodyPlaceholders.forEach((ph, idx) => {
      const value = resolveValue(ph, idx);
      if (value === undefined || value === '') missing.push(ph);
    });
    const headerText0 = String(headerComp?.text ?? '');
    const headerPlaceholder0 = (headerText0.match(/\{\{([a-z0-9_]+)\}\}/i) || [])[1];
    if (headerPlaceholder0) {
      const value = resolveValue(headerPlaceholder0, bodyPlaceholders.length);
      if (value === undefined || value === '') missing.push(`header:${headerPlaceholder0}`);
    }
    if (String(headerComp?.format ?? '').toUpperCase() === 'DOCUMENT' && !input.headerDocumentLink && !input.headerDocumentId) {
      missing.push('header:document (headerDocumentLink ou headerDocumentId requis — le modèle Meta joint un PDF)');
    }

    // Boutons : paramètre UNIQUEMENT pour les boutons URL à variable.
    const buttonComponents: Record<string, any>[] = [];
    const urlButtons = (buttonsComp?.buttons ?? []).filter((b: any) => String(b.type) === 'URL');
    const variableButtons = urlButtons.filter((b: any) => /\{\{[^}]+\}\}/.test(String(b.url || '')));
    variableButtons.forEach((b: any, j: number) => {
      const ph = (String(b.url).match(/\{\{([^}]+)\}\}/) || [])[1] || '';
      const value = (ph ? named[ph] : undefined)
        ?? (input.buttonValues || [])[j]
        ?? ordered[bodyPlaceholders.length + j];
      if (value === undefined || value === '') missing.push(`button:${b.text}`);
      buttonComponents.push({ type: 'button', sub_type: 'url', index: String((urlButtons as any[]).indexOf(b)), parameters: [{ type: 'text', text: value ?? '' }] });
    });

    // ── 3. Numéro destinataire + émetteur ──
    const iso = await this.phone.resolveTenantCountryIso(tenantId);
    const normalized = this.phone.normalize(input.to, iso);
    if (!normalized.ok || !normalized.e164) {
      throw new BadRequestException(`Numéro destinataire invalide : ${input.to}`);
    }
    // Émetteur : override explicite (diagnostic multi-WABA) sinon chaîne normale.
    const sender = (input.phoneNumberId || '').trim()
      ? { phoneNumberId: input.phoneNumberId!.trim(), wabaId }
      : await this.cloud.resolveSender(tenantId);
    const branding = await this.cloud.resolveBranding(tenantId);

    const payload: Record<string, any> = {
      messaging_product: 'whatsapp',
      to: normalized.e164.replace(/\+/g, ''),
      type: 'template',
      template: { name, language: { code: tpl.language || 'fr' }, components: buildComponents(paramFormat === 'NAMED') },
    };

    // Rendu du corps pour l'aperçu / le log (audit).
    let rendered = bodyText;
    bodyPlaceholders.forEach((ph, idx) => {
      rendered = rendered.split(`{{${ph}}}`).join(resolveValue(ph, idx) ?? `«${ph}»`);
    });

    const result: Record<string, any> = {
      mode: this.cloud.mode,
      templateName: name,
      metaStatus,
      parameterFormat: paramFormat,
      language: tpl.language,
      category: tpl.category,
      to: normalized.e164,
      wabaIdUsed: wabaId,
      senderPhoneId: sender.phoneNumberId ? sender.phoneNumberId : 'MANQUANT',
      bodyPlaceholders,
      componentsSent: payload.template.components,
      renderedBody: rendered,
      missingValues: missing,
    };

    if (input.preview) {
      result.preview = true;
      result.payload = payload;
      return result;
    }

    if (!sender.phoneNumberId) {
      throw new BadRequestException('WHATSAPP_PHONE_NUMBER_ID manquant côté serveur (ou whatsapp_senders non configuré) — envoi réel impossible.');
    }
    if (missing.length > 0) {
      throw new BadRequestException(`Valeurs manquantes pour le modèle ${name} : ${missing.join(', ')}`);
    }

    // ── 3bis. ⭐ FILTRE CONTACTS (avis Meta AI 20/12) : blocage des numéros
    // hors WhatsApp (131026) — enregistrement dans « Numéros non WhatsApp ».
    const contactGate = await this.cloud.guardRecipientContact(tenantId, normalized.e164, sender.phoneNumberId, {
      metaName: name,
    });
    if (!contactGate.ok) {
      try {
        await this.prisma.whatsappLog.create({
          data: {
            tenantId,
            category: 'SYSTEM',
            subCategory: 'settings',
            module: 'settings',
            recipient: normalized.e164,
            recipientType: 'TEST',
            fromPhone: branding.senderPhoneDisplay,
            message: rendered,
            templateId: name,
            templateKey: name,
            templateLanguage: tpl.language || 'fr',
            categoryDeclared: String(tpl.category || 'UTILITY').toUpperCase(),
            status: 'INVALID_NUMBER',
            errorCode: '131026',
            errorMessage: contactGate.error?.slice(0, 500),
            blockedReason: contactGate.reason || 'not_whatsapp',
            provider: 'meta-cloud',
            creditsReserved: 0,
            triggeredBy: 'STAFF',
            triggeredByUserId: userId,
            urgent: true,
          },
        });
      } catch (e: any) {
        this.logger.warn(`testMetaTemplate log (blocage contacts) : ${e?.message}`);
      }
      return {
        ...result,
        success: false,
        blocked: true,
        errorCode: '131026',
        errorMessage: contactGate.error,
        contactCheck: {
          checked: contactGate.contactChecked ?? false,
          status: contactGate.contactStatus ?? null,
          error: contactGate.contactError ?? null,
        },
      };
    }

    result.contactCheck = {
      checked: contactGate.contactChecked ?? false,
      status: contactGate.contactStatus ?? null,
      error: contactGate.contactError ?? null,
    };

    // ── 4. Appel réel Meta (avec auto-retry inversé sur l'erreur #100
    //      « Parameter name is missing or empty » : forme paramétrée opposée) ──
    const postMeta = async (useParameterName: boolean) => {
      const body = JSON.stringify({ ...payload, template: { ...payload.template, components: buildComponents(useParameterName) } });
      const ctrl = new AbortController();
      const t = setTimeout(() => ctrl.abort(), 20000);
      const r = await fetch(
        `https://graph.facebook.com/${this.cloud.apiVersion}/${sender.phoneNumberId}/messages`,
        {
          method: 'POST',
          headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
          body,
          signal: ctrl.signal,
        },
      );
      clearTimeout(t);
      const txt = await r.text();
      let json: any = {};
      try { json = JSON.parse(txt); } catch { /* non JSON */ }
      return { status: r.status, ok: r.ok, json, txt };
    };

    let attempt = paramFormat === 'NAMED'; // forme paramétrée initiale
    let sendRes = await postMeta(attempt);
    const nameMissing = (j: any) => JSON.stringify(j || {}).includes('Parameter name is missing or empty');
    if (!sendRes.ok && nameMissing(sendRes.json)) {
      this.logger.warn(`testMetaTemplate(${name}) : #100 parameter_name — nouvelle tentative avec parameter_name=${!attempt}`);
      attempt = !attempt;
      sendRes = await postMeta(attempt);
    }
    const sendBody = sendRes.txt;
    const parsed = sendRes.json;

    let logStatus = 'FAILED';
    let wamid: string | undefined;
    let errorCode: string | undefined;
    let errorMessage: string | undefined;
    if (sendRes.ok && parsed?.messages?.[0]?.id) {
      wamid = parsed.messages[0].id;
      logStatus = 'ACCEPTED';
    } else {
      errorCode = String(parsed?.error?.code ?? parsed?.error?.error_subcode ?? sendRes.status);
      errorMessage = String(parsed?.error?.message ?? sendBody.slice(0, 400));
    }

    // ── 5. Trace dans l'Historique (statut FINAL — jamais repris par le worker) ──
    try {
      await this.prisma.whatsappLog.create({
        data: {
          tenantId,
          category: 'SYSTEM',
          subCategory: 'settings',
          module: 'settings',
          recipient: normalized.e164,
          recipientType: 'TEST',
          fromPhone: branding.senderPhoneDisplay,
          message: rendered,
          templateId: name,
          templateKey: name,
          templateLanguage: tpl.language || 'fr',
          categoryDeclared: String(tpl.category || 'UTILITY').toUpperCase(),
          status: logStatus,
          provider: 'meta-cloud',
          providerId: wamid,
          errorCode: errorCode,
          errorMessage: errorMessage?.slice(0, 500),
          creditsReserved: 0,
          variables: { ...(input.namedValues || {}), ...(input.values ? { __values: input.values } : {}), ...(input.buttonValues ? { __button_values: input.buttonValues } : {}) } as any,
          triggeredBy: 'STAFF',
          triggeredByUserId: userId,
          urgent: true,
        },
      });
    } catch (e: any) {
      this.logger.warn(`testMetaTemplate log : ${e?.message}`);
    }

    result.success = logStatus === 'ACCEPTED';
    result.wamid = wamid;
    result.metaHttpStatus = sendRes.status;
    result.metaResponse = parsed;
    result.parameterFormUsed = attempt ? 'parameter_name' : 'positional';
    if (errorCode) result.errorCode = errorCode;
    if (errorMessage) result.errorMessage = errorMessage;
    return result;
  }

  /**
   * POST /settings/whatsapp/create-template — CRÉATION d'un modèle sur le WABA
   * via l'API Graph (contourne l'erreur UI de création signalée par le
   * promoteur). Corps/variables/boutons passés tels quels ; exemples requis
   * par Meta pour les variables. deleteFirst=true supprime un modèle du même
   * nom existant (PENDING/REJECTED) avant recréation.
   */
  async createMetaTemplate(
    input: {
      wabaId?: string; name: string; language?: string; category?: string;
      bodyText: string; bodyExample?: string[];
      headerText?: string; headerExample?: string[];
      /** ⭐ 2026-12-20 — header DOCUMENT : PDF joint au message (échantillon base64). */
      headerDocumentBase64?: string; headerDocumentFilename?: string; headerDocumentMime?: string;
      footerText?: string;
      buttons?: Array<{ type: string; text: string; url: string; example?: string }>;
      deleteFirst?: boolean;
    },
  ) {
    const token = this.config.get<string>('WHATSAPP_ACCESS_TOKEN', '');
    const wabaId = (input.wabaId || '').trim() || this.config.get<string>('WHATSAPP_WABA_ID', '');
    if (!token || !wabaId) {
      throw new BadRequestException('WHATSAPP_ACCESS_TOKEN / WHATSAPP_WABA_ID non configurés côté serveur.');
    }
    const name = String(input.name || '').trim().toLowerCase();
    if (!/^[a-z][a-z0-9_]{2,40}$/.test(name)) {
      throw new BadRequestException('Nom de modèle invalide (minuscules, chiffres, tirets bas, 3-40 caractères).');
    }
    if (!input.bodyText) throw new BadRequestException('bodyText requis.');
    const language = String(input.language || 'fr');
    const category = String(input.category || 'UTILITY').toUpperCase();

    const api = this.cloud.apiVersion;
    const gCall = async (method: string, path: string, payload?: Record<string, any>): Promise<{ ok: boolean; status: number; body: any; raw: string }> => {
      const ctrl = new AbortController();
      const t = setTimeout(() => ctrl.abort(), 20000);
      const r = await fetch(`https://graph.facebook.com/${api}/${path}`, {
        method,
        headers: { Authorization: `Bearer ${token}`, ...(payload ? { 'Content-Type': 'application/json' } : {}) },
        body: payload ? JSON.stringify(payload) : undefined,
        signal: ctrl.signal,
      });
      clearTimeout(t);
      const txt = await r.text();
      let json: any = {};
      try { json = JSON.parse(txt); } catch { /* non JSON */ }
      return { ok: r.ok, status: r.status, body: json, raw: txt.slice(0, 500) };
    };

    const steps: Array<Record<string, any>> = [];
    if (input.deleteFirst) {
      const del = await gCall('DELETE', `${wabaId}/message_templates?name=${encodeURIComponent(name)}`);
      steps.push({ step: 'deleteFirst', ok: del.ok, body: del.ok ? del.body : del.raw });
    }

    const components: Record<string, any>[] = [];
    // ⬟ FIX 2026-12-19 : les corps à variables NOMMÉES {{snake_case}} exigent
    //    les exemples au format « body_text_named_params » ([{param_name,
    //    example}…]) — le format positionnel body_text renvoie
    //    « composant de type BODY présente un ou des champs manquants (example) ».
    const bodyVars = (String(input.bodyText).match(/\{\{([a-z0-9_]+)\}\}/g) || []).map((v: string) => v.slice(2, -2));
    const isNamedBody = bodyVars.some((v) => !/^\d+$/.test(v));
    if (input.headerDocumentBase64) {
      // ⭐ 2026-12-20 — PDF JOINT : upload de l'échantillon vers Meta media puis
      //    header_handle (fiche v2.1 « un PDF sera joint »). UN header max : le
      //    document REMPLACE l'en-tête texte.
      const handle = await this.uploadMetaMedia(
        wabaId,
        input.headerDocumentBase64,
        input.headerDocumentFilename || 'exemple.pdf',
        input.headerDocumentMime || 'application/pdf',
      );
      components.push({ type: 'HEADER', format: 'DOCUMENT', example: { header_handle: [handle] } });
    } else if (input.headerText) {
      const h: Record<string, any> = { type: 'HEADER', format: 'TEXT', text: input.headerText };
      if (input.headerExample?.length) {
        const headerVars = (String(input.headerText).match(/\{\{([a-z0-9_]+)\}\}/g) || []).map((v: string) => v.slice(2, -2));
        h.example = headerVars.length > 0 && headerVars.some((v) => !/^\d+$/.test(v))
          ? { header_text_named_params: headerVars.map((v, i) => ({ param_name: v, example: input.headerExample![i] ?? '' })) }
          : { header_text: [input.headerExample] };
      }
      components.push(h);
    }
    const bodyComp: Record<string, any> = { type: 'BODY', text: input.bodyText };
    if (input.bodyExample?.length) {
      bodyComp.example = isNamedBody
        ? { body_text_named_params: bodyVars.map((v, i) => ({ param_name: v, example: input.bodyExample![i] ?? '' })) }
        : { body_text: [input.bodyExample] };
    }
    components.push(bodyComp);
    if (input.footerText) components.push({ type: 'FOOTER', text: input.footerText });
    if (input.buttons?.length) {
      components.push({
        type: 'BUTTONS',
        buttons: input.buttons.map((b) => {
          // ⭐ 2026-12-22 — respect du TYPE du bouton : QUICK_REPLY (aucun
          //    champ requis) / URL (text + url + example). Auparavant tous les
          //    boutons étaient forcés en URL → « Le bouton à l'indice 1 a un
          //    ou plusieurs champ(s) attendu(s) manquants (url) » dès qu'un
          //    bouton rapide était soumis (cas « Recevoir mes identifiants »).
          if (String(b.type).toUpperCase() === 'QUICK_REPLY') {
            return { type: 'QUICK_REPLY', text: b.text };
          }
          const btn: Record<string, any> = { type: 'URL', text: b.text, url: b.url };
          if (b.example) btn.example = [b.example];
          return btn;
        }),
      });
    }

    const res = await gCall('POST', `${wabaId}/message_templates`, {
      name, language, category, components,
    });
    return {
      wabaId,
      name,
      created: res.ok,
      metaStatus: res.ok ? String(res.body?.status || 'PENDING').toUpperCase() : undefined,
      metaResponse: res.ok ? res.body : undefined,
      error: res.ok ? undefined : res.raw,
      steps,
      componentsSent: components,
    };
  }

  /**
   * ⭐ FIX 2026-12-20 (1.0.136) — upload d'un média d'ÉCHANTILLON de template
   * (header DOCUMENT) via l'API RESUMABLE UPLOAD de Meta — la SEULE voie qui
   * produit un handle valable pour example.header_handle. Les endpoints
   * /{WABA}/media et /{PHONE_NUMBER_ID}/media renvoient des ids réservés À
   * L'ENVOI de messages ; Meta refuse ces ids sur les modèles avec
   * 131009/2494102 « L'alias du contenu multimédia importé n'est pas valide ».
   * Flux documenté : (1) POST /{APP_ID}/uploads?file_length=&file_type= →
   * { id: session } ; (2) octets bruts vers upload.facebook.com/graph/{api}/
   * {session} (header file_offset: 0, Authorization OAuth) → { h: handle }.
   */
  private async uploadMetaMedia(_wabaId: string, base64: string, _filename: string, mime: string): Promise<string> {
    const token = this.config.get<string>('WHATSAPP_ACCESS_TOKEN', '');
    const api = this.cloud.apiVersion;
    const buf = Buffer.from(base64, 'base64');
    const attempts: string[] = [];

    // 1. APP_ID : env sinon découverte via le jeton — plusieurs chemins :
    //    /{me}/applications → /{me}/businesses → /{biz}/applications|/apps →
    //    /{WABA} owner_business(_info) → /{biz}/applications|/apps.
    let appId = this.config.get<string>('WHATSAPP_APP_ID', '').trim();
    if (!appId) {
      const gGet = async (path: string): Promise<any> => {
        const c = new AbortController();
        const t = setTimeout(() => c.abort(), 15000);
        const r = await fetch(`https://graph.facebook.com/${api}/${path}`, { headers: { Authorization: `Bearer ${token}` }, signal: c.signal });
        clearTimeout(t);
        const txt = await r.text();
        attempts.push(`${path.split('?')[0]}: ${txt.slice(0, 200)}`);
        try { return JSON.parse(txt); } catch { return {}; }
      };
      const pick = (j: any): string => {
        const id = String(j?.data?.[0]?.id || '');
        return /^\d+$/.test(id) ? id : '';
      };
      const tryList = async (paths: string[]): Promise<string> => {
        for (const p of paths) {
          const id = pick(await gGet(p));
          if (id) return id;
        }
        return '';
      };
      const me = await gGet('me?fields=id,name');
      const meId = String(me?.id || '');
      // ⭐ Chemin PREFERÉ : les apps abonnées aux webhooks du WABA — c'est
      //    exactement l'app WhatsApp de l'établissement, lisible au jeton
      //    whatsapp_business_messaging (sans permission business_management).
      //    Si AUCUNE app n'est abonnée (data vide = webhooks Meta NON livrés),
      //    on ABONNE l'app du jeton (POST subscribed_apps) — cela répare au
      //    passage la livraison des statuts messages/statuses — puis relit.
      let sub = await gGet(`${_wabaId}/subscribed_apps?fields=id,name&limit=5`);
      if (!pick(sub)) {
        const c = new AbortController();
        const t = setTimeout(() => c.abort(), 15000);
        const r = await fetch(`https://graph.facebook.com/${api}/${_wabaId}/subscribed_apps`, {
          method: 'POST',
          headers: { Authorization: `Bearer ${token}` },
          signal: c.signal,
        });
        clearTimeout(t);
        const txt = await r.text();
        attempts.push(`subscribed_apps POST: ${txt.slice(0, 160)}`);
        sub = await gGet(`${_wabaId}/subscribed_apps?fields=id,name&limit=5`);
      }
      appId = pick(sub);
      if (meId && !appId) {
        appId = await tryList([`${meId}/applications?fields=id,name&limit=5`]);
        if (!appId) {
          const bizs = await gGet(`${meId}/businesses?fields=id,name&limit=5`);
          for (const biz of (bizs?.data || []).slice(0, 2)) {
            const bid = String(biz?.id || '');
            if (!bid) continue;
            appId = await tryList([`${bid}/applications?fields=id,name&limit=5`, `${bid}/apps?fields=id,name&limit=5`]);
            if (appId) break;
          }
        }
        if (!appId) {
          const waba = await gGet(`${_wabaId}?fields=owner_business,owner_business_info`);
          const oid = String(waba?.owner_business?.id || waba?.owner_business_info?.id || waba?.owner_business || '');
          if (oid && /^\d+$/.test(oid)) {
            appId = await tryList([`${oid}/applications?fields=id,name&limit=5`, `${oid}/apps?fields=id,name&limit=5`]);
          }
        }
      }
    }
    // ⭐ 1.0.140 — si l'APP_ID reste introuvable (aucun chemin de découverte),
    //    le nœud littéral « app » (l'app qui a émis le jeton) accepte aussi
    //    /uploads — variante documentée de la Resumable Upload API.

    // 2. Session d'upload (file_length en octets + file_type MIME).
    //    Cible : /{APP_ID}/uploads si APP_ID connu, sinon le nœud littéral
    //    « app/uploads » (l'app émettrice du jeton).
    const sessionUrls = appId
      ? [`https://graph.facebook.com/${api}/${appId}/uploads`]
      : [`https://graph.facebook.com/${api}/app/uploads`];
    let sessionId = '';
    let sTxt = '';
    for (const sUrl of sessionUrls) {
      const sCtrl = new AbortController();
      const sT = setTimeout(() => sCtrl.abort(), 20000);
      const sRes = await fetch(
        `${sUrl}?file_length=${buf.length}&file_type=${encodeURIComponent(mime)}&access_token=${encodeURIComponent(token)}`,
        { method: 'POST', signal: sCtrl.signal },
      );
      clearTimeout(sT);
      sTxt = await sRes.text();
      let sJson: any = {};
      try { sJson = JSON.parse(sTxt); } catch { /* non JSON */ }
      sessionId = String(sJson?.id || '');
      attempts.push(`session ${new URL(sUrl).pathname}: ${sTxt.slice(0, 200)}`);
      if (sessionId) break;
    }
    if (!sessionId) {
      throw new BadRequestException(`Meta uploads session échouée [${attempts.join(' | ')}]`);
    }

    // 3. Octets bruts → handle { h } (upload.facebook.com, repli graph.facebook.com).
    const postBytes = async (host: 'upload' | 'graph'): Promise<{ ok: boolean; raw: string; handle: string }> => {
      const url = host === 'upload'
        ? `https://upload.facebook.com/graph/${api}/${sessionId}`
        : `https://graph.facebook.com/${api}/${sessionId}`;
      const ctrl = new AbortController();
      const t = setTimeout(() => ctrl.abort(), 30000);
      const r = await fetch(url, {
        method: 'POST',
        headers: {
          file_offset: '0',
          Authorization: `OAuth ${token}`,
          'Content-Type': mime,
        },
        body: buf,
        signal: ctrl.signal,
      });
      clearTimeout(t);
      const txt = await r.text();
      let json: any = {};
      try { json = JSON.parse(txt); } catch { /* non JSON */ }
      return { ok: r.ok, raw: txt.slice(0, 300), handle: String(json?.h || '') };
    };
    let up = await postBytes('upload');
    if (!up.handle) {
      attempts.push(`upload.facebook.com: ${up.raw}`);
      up = await postBytes('graph');
    }
    if (!up.handle) {
      attempts.push(`graph.facebook.com: ${up.raw}`);
      throw new BadRequestException(`Meta resumable upload échoué [${attempts.join(' | ')}]`);
    }
    return up.handle;
  }

  /**
   * ⭐ 2026-12-20 — POST /settings/whatsapp/edit-template — ÉDITION d'un modèle
   * existant (même nom) vers un nouveau contenu/catégorie (catalogue v2.1 :
   * bulletin_published, annonce_ecole). Pendant la revue le contenu précédent
   * reste la référence ; en cas de rejet Meta conserve la version approuvée.
   */
  async editMetaTemplate(
    input: {
      wabaId?: string; templateName: string; language?: string; category?: string;
      bodyText: string; bodyExample?: string[];
      headerText?: string; headerExample?: string[];
      headerDocumentBase64?: string; headerDocumentFilename?: string; headerDocumentMime?: string;
      footerText?: string;
      buttons?: Array<{ type: string; text: string; url: string; example?: string }>;
    },
  ) {
    const token = this.config.get<string>('WHATSAPP_ACCESS_TOKEN', '');
    const wabaId = (input.wabaId || '').trim() || this.config.get<string>('WHATSAPP_WABA_ID', '');
    if (!token || !wabaId) {
      throw new BadRequestException('WHATSAPP_ACCESS_TOKEN / WHATSAPP_WABA_ID non configurés côté serveur.');
    }
    const name = String(input.templateName || '').trim().toLowerCase();
    if (!input.bodyText) throw new BadRequestException('bodyText requis.');
    const api = this.cloud.apiVersion;
    const gCall = async (method: string, path: string, payload?: Record<string, any>): Promise<{ ok: boolean; status: number; body: any; raw: string }> => {
      const ctrl = new AbortController();
      const t = setTimeout(() => ctrl.abort(), 30000);
      const r = await fetch(`https://graph.facebook.com/${api}/${path}`, {
        method,
        headers: { Authorization: `Bearer ${token}`, ...(payload ? { 'Content-Type': 'application/json' } : {}) },
        body: payload ? JSON.stringify(payload) : undefined,
        signal: ctrl.signal,
      });
      clearTimeout(t);
      const txt = await r.text();
      let json: any = {};
      try { json = JSON.parse(txt); } catch { /* non JSON */ }
      return { ok: r.ok, status: r.status, body: json, raw: txt.slice(0, 500) };
    };

    // 1) retrouver l'ID du modèle (même nom, même langue)
    const language = String(input.language || 'fr');
    const lst = await gCall('GET', `${wabaId}/message_templates?name=${encodeURIComponent(name)}&fields=id,name,status,language&limit=200`);
    const rows: any[] = lst.body?.data || [];
    const row = rows.find((x) => x.name === name && x.language === language) || rows.find((x) => x.name === name);
    if (!row?.id) {
      throw new BadRequestException(`Modèle « ${name} » introuvable sur le WABA ${wabaId} (édition impossible).`);
    }

    // 2) reconstruire les composants (même logique que la création)
    const components: Record<string, any>[] = [];
    if (input.headerDocumentBase64) {
      const handle = await this.uploadMetaMedia(wabaId, input.headerDocumentBase64, input.headerDocumentFilename || 'exemple.pdf', input.headerDocumentMime || 'application/pdf');
      components.push({ type: 'HEADER', format: 'DOCUMENT', example: { header_handle: [handle] } });
    } else if (input.headerText) {
      components.push({ type: 'HEADER', format: 'TEXT', text: input.headerText });
    }
    const bodyComp: Record<string, any> = { type: 'BODY', text: input.bodyText };
    if (input.bodyExample?.length) {
      bodyComp.example = { body_text: [input.bodyExample] };
    }
    components.push(bodyComp);
    if (input.footerText) components.push({ type: 'FOOTER', text: input.footerText });
    if (input.buttons?.length) {
      components.push({
        type: 'BUTTONS',
        buttons: input.buttons.map((b) => {
          // ⭐ 2026-12-22 — QUICK_REPLY supporté à l'édition aussi (même fix
          //    que createMetaTemplate).
          if (String(b.type).toUpperCase() === 'QUICK_REPLY') {
            return { type: 'QUICK_REPLY', text: b.text };
          }
          const btn: Record<string, any> = { type: 'URL', text: b.text, url: b.url };
          if (b.example) btn.example = [b.example];
          return btn;
        }),
      });
    }

    // 3) soumettre l'édition (le modèle repasse PENDING)
    const payload: Record<string, any> = { components };
    if (input.category) payload.category = String(input.category).toUpperCase();
    const res = await gCall('POST', `${row.id}`, payload);
    return {
      wabaId,
      templateName: name,
      templateId: row.id,
      edited: res.ok,
      metaStatus: res.ok ? String(res.body?.status || 'PENDING').toUpperCase() : undefined,
      metaResponse: res.ok ? res.body : undefined,
      error: res.ok ? undefined : res.raw,
      componentsSent: components,
    };
  }

  /**
   * ⭐ 2026-12-20 — POST /settings/whatsapp/contacts-probe — diagnostic du
   * filtre contacts Meta (le POST /{phone_number_id}/contacts renvoyait
   * 400 « Unsupported post request » sous la forme standard). Tente plusieurs
   * variantes de requête et renvoie les réponses BRUTES de Meta pour choisir
   * la forme qui fonctionne (lecture seule côté école, aucun envoi).
   * body : { to (obligatoire), wabaId?, phoneNumberId? }
   */
  async probeContacts(
    tenantId: string,
    input: { to: string; wabaId?: string; phoneNumberId?: string },
  ): Promise<Record<string, any>> {
    const token = this.config.get<string>('WHATSAPP_ACCESS_TOKEN', '');
    if (!token) throw new BadRequestException('WHATSAPP_ACCESS_TOKEN non configuré côté serveur.');
    const sender = (input.phoneNumberId || '').trim()
      ? { phoneNumberId: input.phoneNumberId!.trim(), wabaId: (input.wabaId || '').trim() }
      : await this.cloud.resolveSender(tenantId);
    const api = this.cloud.apiVersion;
    const digits = String(input.to || '').replace(/\+/g, '').trim();
    if (!digits) throw new BadRequestException('to requis.');

    const variants = [
      { name: 'standard', body: { blocking: 'wait', contacts: [digits], force_check: true } },
      { name: 'messaging_product', body: { messaging_product: 'whatsapp', blocking: 'wait', contacts: [digits], force_check: true } },
      { name: 'sans_force_check', body: { blocking: 'wait', contacts: [digits] } },
      { name: 'avec_plus', body: { blocking: 'wait', contacts: ['+' + digits], force_check: true } },
      { name: 'v3_contacts', body: { contacts: [digits] } },
    ];
    const results: Array<Record<string, any>> = [];
    for (const v of variants) {
      const ctrl = new AbortController();
      const t = setTimeout(() => ctrl.abort(), 20000);
      try {
        const r = await fetch(`https://graph.facebook.com/${api}/${sender.phoneNumberId}/contacts`, {
          method: 'POST',
          headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
          body: JSON.stringify(v.body),
          signal: ctrl.signal,
        });
        const txt = await r.text();
        results.push({ variant: v.name, http: r.status, response: txt.slice(0, 600) });
      } catch (e: any) {
        results.push({ variant: v.name, http: 0, response: e?.message });
      } finally {
        clearTimeout(t);
      }
    }

    // Contexte : l'objet émetteur réellement résolu
    const ctrl2 = new AbortController();
    const t2 = setTimeout(() => ctrl2.abort(), 15000);
    let phoneInfo: any = null;
    try {
      const r = await fetch(`https://graph.facebook.com/${api}/${sender.phoneNumberId}?fields=id,display_phone_number,verified_name,quality_rating`, {
        headers: { Authorization: `Bearer ${token}` }, signal: ctrl2.signal,
      });
      phoneInfo = await r.json();
    } catch (e: any) {
      phoneInfo = { error: e?.message };
    }
    clearTimeout(t2);

    return { sender, phoneInfo, variants: results };
  }

  /**
   * ⭐ 2026-12-20 — POST /settings/whatsapp/delete-template — suppression d'un
   * modèle du WABA (nettoyage des modèles hors catalogue v2.1).
   */
  async deleteMetaTemplate(input: { wabaId?: string; name: string }) {
    const token = this.config.get<string>('WHATSAPP_ACCESS_TOKEN', '');
    const wabaId = (input.wabaId || '').trim() || this.config.get<string>('WHATSAPP_WABA_ID', '');
    if (!token || !wabaId) {
      throw new BadRequestException('WHATSAPP_ACCESS_TOKEN / WHATSAPP_WABA_ID non configurés côté serveur.');
    }
    const name = String(input.name || '').trim().toLowerCase();
    const api = this.cloud.apiVersion;
    const ctrl = new AbortController();
    const t = setTimeout(() => ctrl.abort(), 20000);
    const r = await fetch(`https://graph.facebook.com/${api}/${wabaId}/message_templates?name=${encodeURIComponent(name)}`, {
      method: 'DELETE',
      headers: { Authorization: `Bearer ${token}` },
      signal: ctrl.signal,
    });
    clearTimeout(t);
    const txt = await r.text();
    let json: any = {};
    try { json = JSON.parse(txt); } catch { /* non JSON */ }
    return { wabaId, name, deleted: r.ok, metaResponse: json, error: r.ok ? undefined : txt.slice(0, 400) };
  }
}
