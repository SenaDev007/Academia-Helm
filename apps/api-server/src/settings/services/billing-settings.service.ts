import { prismaCreateDefaults, prismaCreateNoUpdatedAt, prismaUpdateDefaults } from '../../common/utils/prisma-helpers';
import { Injectable, BadRequestException, NotFoundException } from '@nestjs/common';
import { BillingEventType } from '@prisma/client';
import { PrismaService } from '../../database/prisma.service';
import { SettingsHistoryService } from './settings-history.service';

/**
 * ============================================================================
 * SERVICE FACTURATION SaaS
 * ============================================================================
 * Gestion des paramètres d'abonnement et de facturation pour le tenant
 *
 * ⭐ 2026-12-02 (batch 208, retour promoteur) — « les vraies tarifications sont
 * celles de la page /tarification » : ce service ne doit PLUS présenter
 * l'ancien catalogue (tables legacy SubscriptionPlan « Plan Mensuel - 1 École »
 * 15 000/mois · 150 000/an, 2 écoles 25 000/250 000…). Source de vérité :
 * pricing_plans (Helm Essentiel 50k · Croissance 75k · Performance 100k ·
 * Institution 150k/an, activation 500 000 uniforme, annuel uniquement) et
 * HelmSubscription (statut/montant réels, alignés batch 206/207).
 */
@Injectable()
export class BillingSettingsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly historyService: SettingsHistoryService,
  ) {}

  /**
   * Grille tarifaire officielle (pricing_plans — même source que la page
   * /tarification du site et l'onboarding signup).
   */
  private async getOfficialPlans() {
    return this.prisma.pricingPlan.findMany({
      where: { isActive: true },
      orderBy: { sortOrder: 'asc' },
    });
  }

  /**
   * Récupère l'abonnement actuel du tenant.
   * Les champs décisionnels (plan, statut, cycle, montant) viennent de
   * HelmSubscription — la table legacy `subscriptions` ne sert qu'à
   * l'historique (factures legacy, dates de départ).
   */
  async getSubscription(tenantId: string) {
    const [subscription, helm, plans] = await Promise.all([
      this.prisma.subscription.findUnique({
        where: { tenantId },
        include: {
          subscriptionPlan: true,
          invoices: {
            orderBy: { issueDate: 'desc' },
            take: 10,
          },
        },
      }),
      this.prisma.helmSubscription.findUnique({ where: { tenantId } }),
      this.getOfficialPlans(),
    ]);

    const official = plans.find((p) => p.code === (helm?.plan ?? subscription?.plan));

    // Cas 1 — aucune trace du tenant : null (front affiche « souscrivez »)
    if (!subscription && !helm) {
      return null;
    }

    // Cas 2 — HelmSubscription seule (écoles onboarding récentes, ex. CSPEB)
    if (!subscription && helm) {
      return {
        id: helm.id,
        plan: helm.plan,
        planDetails: official
          ? { code: official.code, name: official.name, yearlyPrice: official.yearlyAmount, monthlyPrice: null, initialFee: official.initialFee, studentMin: official.studentMin, studentMax: official.studentMax }
          : null,
        status: helm.status,
        billingCycle: helm.billingCycle,
        amount: helm.annualAmount ?? helm.monthlyAmount ?? 0,
        currency: 'XOF',
        startDate: helm.createdAt,
        endDate: null,
        trialEndsAt: null,
        nextPaymentDueAt: helm.currentPeriodEnd,
        currentPeriodStart: null,
        currentPeriodEnd: helm.currentPeriodEnd,
        autoRenew: false,
        bilingualEnabled: helm.bilingualEnabled,
        schoolsCount: null,
        recentInvoices: [],
      };
    }

    // Cas 3 — legacy présente : on SURCHARGE les champs décisionnels avec
    // HelmSubscription/pricing_plans (l'école ne doit JAMAIS voir un ancien
    // montant « GROW 100 000 TRIAL » alors que HelmSubscription dit
    // NETWORK 150 000 ACTIVE).
    const effectivePlan = helm?.plan ?? subscription.plan;
    const officialPlan = official ?? null;
    return {
      id: subscription.id,
      plan: effectivePlan,
      planDetails: officialPlan
        ? { code: officialPlan.code, name: officialPlan.name, yearlyPrice: officialPlan.yearlyAmount, monthlyPrice: null, initialFee: officialPlan.initialFee, studentMin: officialPlan.studentMin, studentMax: officialPlan.studentMax }
        : subscription.subscriptionPlan,
      status: helm?.status ?? subscription.status,
      billingCycle: helm?.billingCycle ?? subscription.billingCycle,
      amount: helm ? (helm.annualAmount ?? helm.monthlyAmount ?? subscription.amount) : subscription.amount,
      currency: subscription.currency,
      startDate: subscription.startDate,
      endDate: subscription.endDate,
      trialEndsAt: subscription.trialEndsAt,
      nextPaymentDueAt: helm?.currentPeriodEnd ?? subscription.nextPaymentDueAt,
      currentPeriodStart: subscription.currentPeriodStart,
      currentPeriodEnd: helm?.currentPeriodEnd ?? subscription.currentPeriodEnd,
      autoRenew: subscription.autoRenew,
      bilingualEnabled: helm?.bilingualEnabled ?? subscription.bilingualEnabled,
      schoolsCount: subscription.schoolsCount,
      recentInvoices: subscription.invoices,
    };
  }

  /**
   * Récupère tous les plans d'abonnement disponibles.
   * ⭐ Catalogue OFFICIEL (pricing_plans) — l'ancien catalogue legacy
   * (« Plan Mensuel - 1 École », « 2 Écoles 25 000/250 000 »…) ne doit plus
   * être proposé au changement de plan.
   */
  async getAvailablePlans() {
    const plans = await this.getOfficialPlans();
    return plans.map((p) => ({
      id: p.id,
      code: p.code,
      name: p.name,
      // Annuel uniquement (contrat Article 4) — plus d'option mensuelle
      monthlyPrice: null,
      yearlyPrice: p.yearlyAmount,
      initialFee: p.initialFee,
      studentMin: p.studentMin,
      studentMax: p.studentMax,
      maxSchools: p.studentMax == null ? null : 1,
      bilingualAllowed: true,
      isPopular: p.isPopular,
      features: p.features,
    }));
  }

  /**
   * Met à jour les paramètres d'abonnement
   */
  async updateSubscription(
    tenantId: string,
    data: {
      billingCycle?: string;
      autoRenew?: boolean;
      bilingualEnabled?: boolean;
    },
    userId: string,
    ipAddress?: string,
    userAgent?: string,
  ) {
    const existing = await this.prisma.subscription.findUnique({
      where: { tenantId },
    });

    if (!existing) {
      throw new NotFoundException('Aucun abonnement trouvé pour ce tenant');
    }

    const oldData = {
      billingCycle: existing.billingCycle,
      autoRenew: existing.autoRenew,
      bilingualEnabled: existing.bilingualEnabled,
    };

    const updated = await this.prisma.subscription.update({
      where: { tenantId },
      data: {
        ...prismaUpdateDefaults(),
        billingCycle: data.billingCycle ?? existing.billingCycle,
        autoRenew: data.autoRenew ?? existing.autoRenew,
        bilingualEnabled: data.bilingualEnabled ?? existing.bilingualEnabled,
      },
      include: {
        subscriptionPlan: true,
      },
    });

    const changedFields: string[] = [];
    if (data.billingCycle !== undefined && data.billingCycle !== oldData.billingCycle) {
      changedFields.push('billingCycle');
      await this.historyService.logSettingChange(
        tenantId,
        updated.id,
        'subscription.billingCycle',
        'billing',
        { billingCycle: { old: oldData.billingCycle, new: data.billingCycle } },
        userId,
        ipAddress,
        userAgent,
      );
    }
    if (data.autoRenew !== undefined && data.autoRenew !== oldData.autoRenew) {
      changedFields.push('autoRenew');
      await this.historyService.logSettingChange(
        tenantId,
        updated.id,
        'subscription.autoRenew',
        'billing',
        { autoRenew: { old: oldData.autoRenew, new: data.autoRenew } },
        userId,
        ipAddress,
        userAgent,
      );
    }
    if (data.bilingualEnabled !== undefined && data.bilingualEnabled !== oldData.bilingualEnabled) {
      changedFields.push('bilingualEnabled');
      await this.historyService.logSettingChange(
        tenantId,
        updated.id,
        'subscription.bilingualEnabled',
        'billing',
        { bilingualEnabled: { old: oldData.bilingualEnabled, new: data.bilingualEnabled } },
        userId,
        ipAddress,
        userAgent,
      );
    }

    return updated;
  }

  /**
   * Change de plan d'abonnement.
   * ⭐ 2026-12-02 (batch 208) — validation contre pricing_plans (catalogue
   * officiel /tarification) au lieu de l'ancienne table subscription_plans ;
   * MAJ de HelmSubscription (source opérationnelle) ET de la ligne legacy
   * (cohérence) ; cycle forcé ANNUAL (Article 4 — plus de mensuel).
   */
  async changePlan(
    tenantId: string,
    newPlanCode: string,
    userId: string,
    ipAddress?: string,
    userAgent?: string,
  ) {
    const newPlan = await this.prisma.pricingPlan.findFirst({
      where: { code: newPlanCode, isActive: true },
    });

    if (!newPlan) {
      throw new NotFoundException(`Plan "${newPlanCode}" non trouvé dans le catalogue officiel`);
    }
    if (newPlan.code === 'BILINGUAL') {
      throw new BadRequestException('L\'option bilingue est un add-on, pas un plan');
    }
    const newAmount = newPlan.yearlyAmount ?? 0;

    const existing = await this.prisma.subscription.findUnique({
      where: { tenantId },
    });

    if (!existing) {
      throw new NotFoundException('Aucun abonnement trouvé');
    }

    const oldPlan = existing.plan;

    const updated = await this.prisma.subscription.update({
      where: { tenantId },
      data: {
        ...prismaUpdateDefaults(),
        plan: newPlan.code,
        planId: newPlan.id,
        billingCycle: 'YEARLY',
        amount: newAmount,
      },
    });

    // HelmSubscription = source opérationnelle (suspensions, upgrades,
    // vérificateur d'effectif, bandeaux) — maintenue en cohérence.
    const helm = await this.prisma.helmSubscription.findUnique({ where: { tenantId } });
    if (helm) {
      await this.prisma.helmSubscription.update({
        where: { tenantId },
        data: {
          plan: newPlan.code as any,
          annualAmount: newAmount,
          monthlyAmount: null,
          billingCycle: 'ANNUAL',
          pendingUpgradePlan: null,
          upgradeGraceEnd: null,
        },
      });
      await this.prisma.billingEvent.create({
        data: {
          ...prismaCreateNoUpdatedAt(),
          tenantId,
          subscriptionId: helm.id,
          type: BillingEventType.ADJUSTMENT,
          amount: newAmount,
          channel: 'SYSTEM',
          description: `Changement de plan vers ${newPlan.name} (${newAmount.toLocaleString('fr-FR')} FCFA/an)`,
          metadata: {
            oldPlan,
            newPlan: newPlan.name,
            changedBy: userId,
          },
        },
      });
    }

    await this.historyService.logSettingChange(
      tenantId,
      updated.id,
      'subscription.plan',
      'billing',
      { plan: { old: oldPlan, new: newPlan.code } },
      userId,
      ipAddress,
      userAgent,
    );

    await this.prisma.billingEvent.create({
      data: {
        ...prismaCreateNoUpdatedAt(),
        tenantId,
        subscriptionId: updated.id,
        type: BillingEventType.ADJUSTMENT,
        amount: newAmount,
        channel: 'SYSTEM',
        metadata: {
          oldPlan,
          newPlan: newPlan.name,
          changedBy: userId,
        },
      },
    });

    return updated;
  }

  /**
   * Récupère l'historique de facturation
   */
  async getBillingHistory(tenantId: string, options?: { limit?: number; offset?: number }) {
    const limit = options?.limit || 50;
    const offset = options?.offset || 0;

    const [events, total] = await Promise.all([
      this.prisma.billingEvent.findMany({
        where: { tenantId },
        orderBy: { createdAt: 'desc' },
        take: limit,
        skip: offset,
      }),
      this.prisma.billingEvent.count({
        where: { tenantId },
      }),
    ]);

    return { events, total, limit, offset };
  }

  /**
   * Récupère les factures
   */
  async getInvoices(tenantId: string, options?: { status?: string; limit?: number }) {
    const where: any = { tenantId };
    if (options?.status) {
      where.status = options.status;
    }

    return this.prisma.subscriptionInvoice.findMany({
      where,
      orderBy: { issueDate: 'desc' },
      take: options?.limit || 20,
    });
  }

  /**
   * Calcule l'impact financier des features activées
   */
  async calculateFeaturesBillingImpact(tenantId: string) {
    const features = await this.prisma.tenantFeature.findMany({
      where: { tenantId, isEnabled: true },
    });

    const [subscription, helm] = await Promise.all([
      this.prisma.subscription.findUnique({
        where: { tenantId },
      }),
      this.prisma.helmSubscription.findUnique({ where: { tenantId } }),
    ]);

    // ⭐ Montant de base = frais annuels RÉELS (HelmSubscription) — jamais un
    //    montant legacy périmé du type « GROW 100 000 ».
    let baseAmount = helm
      ? (helm.annualAmount ?? helm.monthlyAmount ?? 0)
      : subscription?.amount || 0;
    let additionalCost = 0;
    const featuresCosts: { feature: string; cost: number }[] = [];

    for (const feature of features) {
      if (feature.billingImpact) {
        const impact = parseFloat(feature.billingImpact) || 0;
        additionalCost += impact;
        featuresCosts.push({ feature: feature.featureCode, cost: impact });
      }
    }

    if (subscription?.bilingualEnabled) {
      const bilingualCost = baseAmount * 0.2;
      additionalCost += bilingualCost;
      featuresCosts.push({ feature: 'BILINGUAL', cost: bilingualCost });
    }

    return {
      baseAmount,
      additionalCost,
      totalAmount: baseAmount + additionalCost,
      breakdown: featuresCosts,
    };
  }

  /**
   * Annule l'abonnement
   */
  async cancelSubscription(
    tenantId: string,
    reason: string,
    userId: string,
    ipAddress?: string,
    userAgent?: string,
  ) {
    const existing = await this.prisma.subscription.findUnique({
      where: { tenantId },
    });

    if (!existing) {
      throw new NotFoundException('Aucun abonnement trouvé');
    }

    if (existing.status === 'CANCELLED') {
      throw new BadRequestException('Abonnement déjà annulé');
    }

    const updated = await this.prisma.subscription.update({
      where: { tenantId },
      data: {
        ...prismaUpdateDefaults(),
        status: 'CANCELLED',
        cancelledAt: new Date(),
        cancelledBy: userId,
        cancellationReason: reason,
        autoRenew: false,
      },
    });

    await this.historyService.logSettingChange(
      tenantId,
      updated.id,
      'subscription.status',
      'billing',
      { status: { old: existing.status, new: 'CANCELLED' } },
      userId,
      ipAddress,
      userAgent,
    );

    await this.prisma.billingEvent.create({
      data: {
        ...prismaCreateNoUpdatedAt(),
        tenantId,
        subscriptionId: updated.id,
        type: BillingEventType.ADJUSTMENT,
        amount: 0,
        channel: 'SYSTEM',
        metadata: {
          reason,
          cancelledBy: userId,
        },
      },
    });

    return updated;
  }

  /**
   * Réactive l'abonnement
   */
  async reactivateSubscription(
    tenantId: string,
    userId: string,
    ipAddress?: string,
    userAgent?: string,
  ) {
    const existing = await this.prisma.subscription.findUnique({
      where: { tenantId },
    });

    if (!existing) {
      throw new NotFoundException('Aucun abonnement trouvé');
    }

    if (existing.status !== 'CANCELLED') {
      throw new BadRequestException('L\'abonnement n\'est pas annulé');
    }

    const updated = await this.prisma.subscription.update({
      where: { tenantId },
      data: {
        ...prismaUpdateDefaults(),
        status: 'ACTIVE',
        cancelledAt: null,
        cancelledBy: null,
        cancellationReason: null,
        autoRenew: true,
      },
    });

    await this.historyService.logSettingChange(
      tenantId,
      updated.id,
      'subscription.status',
      'billing',
      { status: { old: 'CANCELLED', new: 'ACTIVE' } },
      userId,
      ipAddress,
      userAgent,
    );

    return updated;
  }

  /**
   * Récupère le résumé de facturation pour le dashboard
   */
  async getBillingSummary(tenantId: string) {
    const subscription = await this.getSubscription(tenantId);
    const impact = await this.calculateFeaturesBillingImpact(tenantId);
    const pendingInvoices = await this.prisma.subscriptionInvoice.count({
      where: { tenantId, status: 'PENDING' },
    });

    return {
      subscription,
      billingImpact: impact,
      pendingInvoicesCount: pendingInvoices,
      isTrialActive: subscription?.status === 'TRIAL' && 
        subscription.trialEndsAt && 
        new Date(subscription.trialEndsAt) > new Date(),
      daysUntilNextPayment: subscription?.nextPaymentDueAt
        ? Math.ceil((new Date(subscription.nextPaymentDueAt).getTime() - Date.now()) / (1000 * 60 * 60 * 24))
        : null,
    };
  }
}
