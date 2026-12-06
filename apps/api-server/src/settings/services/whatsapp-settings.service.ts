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
import { PrismaService } from '../../database/prisma.service';
import { WhatsappQuotaService, QuotaSnapshot, TOPUP_CREDITS, TOPUP_PRICE_XOF } from '../../communication/services/whatsapp-quota.service';
import { WhatsAppCloudService } from '../../communication/services/whatsapp-cloud.service';
import { WhatsappPhoneService } from '../../communication/services/whatsapp-phone.service';
import { WHATSAPP_CLOUD_TEMPLATES } from '../../communication/services/whatsapp-cloud-templates';
import { FeexPayService, FeexPayOperator } from '../../billing/services/feexpay.service';

const OPERATORS: FeexPayOperator[] = ['MTN', 'MOOV', 'CELTIIS', 'CORIS', 'ORANGE', 'WAVE'];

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

  /* ═══════════════════════════ CHECKOUT FEEXPAY ═════════════════════════ */

  /**
   * Initie le paiement Mobile Money (FeexPay) d'un plan ou d'une recharge.
   * L'activation n'a lieu qu'à la confirmation du webhook FeexPay (CDC §4.4, §11.5).
   */
  async checkout(
    tenantId: string,
    body: { type: 'PLAN' | 'TOPUP'; planId?: string; billingCycle?: 'MONTHLY' | 'ANNUAL'; operator: string; phone: string; email?: string },
    userId?: string,
  ) {
    const operator = String(body.operator || 'MTN').toUpperCase() as FeexPayOperator;
    if (!OPERATORS.includes(operator)) {
      throw new BadRequestException(`Opérateur non supporté : ${operator}`);
    }
    if (!body.phone) {
      throw new BadRequestException('Numéro Mobile Money requis');
    }

    let amount = 0;
    let description = '';
    if (body.type === 'PLAN') {
      if (!body.planId) throw new BadRequestException('Plan requis');
      const plan = await this.prisma.whatsappPlan.findUnique({ where: { id: body.planId } });
      if (!plan) throw new BadRequestException('Plan introuvable');
      const cycle = body.billingCycle === 'ANNUAL' ? 'ANNUAL' : 'MONTHLY';
      amount = cycle === 'ANNUAL' ? plan.priceAnnualXof : plan.priceMonthlyXof;
      description = `Academia Helm — Plan WhatsApp ${plan.name} (${cycle === 'ANNUAL' ? 'annuel' : 'mensuel'})`;
    } else {
      amount = TOPUP_PRICE_XOF;
      description = `Academia Helm — Recharge WhatsApp ${TOPUP_CREDITS} crédits`;
    }

    const payment = await this.prisma.whatsappPlanPayment.create({
      data: {
        tenantId,
        planId: body.type === 'PLAN' ? body.planId : undefined,
        type: body.type === 'TOPUP' ? 'TOPUP' : 'PLAN',
        billingCycle: body.type === 'PLAN' ? (body.billingCycle === 'ANNUAL' ? 'ANNUAL' : 'MONTHLY') : undefined,
        amount,
        currency: 'XOF',
        reference: `WA-${Date.now()}-${Math.random().toString(36).slice(2, 10).toUpperCase()}`,
        status: 'PENDING',
        operator,
        payerPhone: body.phone,
      },
    });

    // Paiement FeexPay depuis le compte marchand YEHI OR Tech (l'école paie la plateforme).
    const result = await this.feexpay.createMobileMoneyPayment(
      {
        amount,
        phoneNumber: body.phone,
        operator,
        email: body.email || `whatsapp+${tenantId}@academia-helm.com`,
        description,
      },
      undefined, // shop plateforme (credentials YEHI OR Tech)
      undefined, // pas de credentials tenant : c'est un paiement de plan plateforme
    );

    if (!result.success || !result.reference) {
      await this.prisma.whatsappPlanPayment.update({
        where: { id: payment.id },
        data: { status: 'FAILED' },
      });
      throw new BadRequestException(result.message || 'Échec de l\u2019initialisation du paiement FeexPay');
    }

    // La référence FeexPay devient la clé d'idempotence du webhook.
    await this.prisma.whatsappPlanPayment.update({
      where: { id: payment.id },
      data: { reference: result.reference },
    });

    return {
      paymentId: payment.id,
      reference: result.reference,
      status: 'PENDING',
      amount,
      description,
      message: 'Paiement Mobile Money initié : confirmez la transaction sur votre téléphone. L\u2019activation suivra la confirmation FeexPay.',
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

  /** Sondage de statut FeexPay (repli si le webhook traîne). */
  async pollPayment(tenantId: string, reference: string) {
    const payment = await this.prisma.whatsappPlanPayment.findFirst({
      where: { reference, tenantId },
    });
    if (!payment) throw new BadRequestException('Paiement introuvable');
    if (payment.status === 'PENDING') {
      const remote = await this.feexpay.getTransactionStatus(reference);
      const remoteStatus = String(remote?.status || '').toUpperCase();
      if (remoteStatus === 'SUCCESSFUL') {
        await this.confirmPayment(reference, 'SUCCESSFUL');
      } else if (remoteStatus === 'FAILED') {
        await this.confirmPayment(reference, 'FAILED');
      }
    }
    const fresh = await this.prisma.whatsappPlanPayment.findUnique({ where: { reference } });
    return {
      reference,
      status: fresh?.status,
      type: fresh?.type,
      amount: fresh?.amount,
      confirmedAt: fresh?.confirmedAt,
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

  /* ═══════════════════════════ DIVERS ═══════════════════════════════════ */

  async setEmailFallback(tenantId: string, enabled: boolean) {
    await this.quota.setEmailFallback(tenantId, !!enabled);
    return { emailFallback: !!enabled };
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
}
