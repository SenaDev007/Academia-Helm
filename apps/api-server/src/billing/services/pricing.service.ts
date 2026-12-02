/**
 * ============================================================================
 * PRICING SERVICE - MOTEUR DE CALCUL DE PRIX UNIFIÉ (PARAMÉTRABLE)
 * ============================================================================
 * 
 * Service centralisé pour calculer les prix de souscription.
 * Source unique de vérité pour :
 * - Landing page pricing
 * - Billing backend
 * - Onboarding pricing
 * 
 * ⚠️ CRITIQUE : Aucun prix codé en dur - tout vient de la DB
 * 
 * ============================================================================
 */

import { Injectable, Logger, NotFoundException, BadRequestException } from '@nestjs/common';
import { PrismaService } from '../../database/prisma.service';
import {
  getBilingualAddonPrice,
  type BilingualAddonPrice,
} from '../../common/utils/bilingual-addon-pricing';

export interface PricingInput {
  planId?: string;
  planCode?: string;
  schoolsCount: number;
  bilingual: boolean;
  cycle: 'MONTHLY' | 'YEARLY';
  tenantId?: string; // Pour appliquer overrides spécifiques
  promoCode?: string; // Pour appliquer codes promo
}

export interface PricingBreakdown {
  basePrice: number;
  schoolsCount: number;
  schoolsPrice: number;
  bilingual: boolean;
  bilingualPrice: number;
  subtotal: number;
  cycle: 'MONTHLY' | 'YEARLY';
  discount?: number;
  discountPercent?: number;
  overrideDiscount?: number;
  overrideCode?: string;
  total: number;
  currency: string;
}

export interface PricingResult {
  amount: number;
  breakdown: PricingBreakdown;
  plan: {
    id: string;
    code: string;
    name: string;
    maxSchools: number;
    bilingualAllowed: boolean;
    // ⭐ Prix du plan (pricing_plans) exposés aux consommateurs — le
    //    priceSnapshot d'onboarding les copie (montants HelmSubscription,
    //    contrat, paiement cash).
    monthlyPrice: number | null;
    yearlyPrice: number | null;
    initialFee: number | null;
  };
  configVersion: number; // Version de la config utilisée
}

@Injectable()
export class PricingService {
  private readonly logger = new Logger(PricingService.name);
  private activeConfigCache: any = null;
  private configCacheExpiry: number = 0;
  private readonly CONFIG_CACHE_TTL = 5 * 60 * 1000; // 5 minutes

  constructor(private readonly prisma: PrismaService) {}

  /**
   * Récupère la configuration pricing active (avec cache)
   */
  async getActiveConfig() {
    const now = Date.now();

    // Vérifier le cache
    if (this.activeConfigCache && now < this.configCacheExpiry) {
      return this.activeConfigCache;
    }

    // Récupérer depuis la DB
    const config = await this.prisma.pricingConfig.findFirst({
      where: { isActive: true },
      orderBy: { version: 'desc' },
    });

    if (!config) {
      // Fallback : créer une config par défaut si aucune n'existe
      this.logger.warn('⚠️  No active pricing config found. Using default values.');
      return this.getDefaultConfig();
    }

    // Mettre en cache
    this.activeConfigCache = config;
    this.configCacheExpiry = now + this.CONFIG_CACHE_TTL;

    return config;
  }

  /**
   * Configuration par défaut (fallback si aucune config active)
   *
   * ⭐ Alignée sur le contrat d'abonnement Academia Helm (Article 4) :
   *   - Frais d'activation uniques : 500 000 FCFA (uniforme)
   *   - Facturation annuelle uniquement (monthlyBasePrice = 0)
   *   - Base annuelle (Helm Essentiel) : 50 000 FCFA/an
   *   - Option bilingue : 100 000 FCFA/an (pas d'option mensuelle)
   */
  private getDefaultConfig() {
    return {
      id: 'default',
      initialSubscriptionFee: 500000, // 500 000 FCFA — frais d'activation uniformes
      monthlyBasePrice: 0, // 0 — plus d'option mensuelle
      yearlyBasePrice: 50000, // 50 000 FCFA/an (base Helm Essentiel)
      yearlyDiscountPercent: 0, // 0% — pas de remise (annuel = seul cycle)
      bilingualMonthlyAddon: 10000, // 10 000 FCFA/mois — référence (10 000 × 12 = 120 000 → 100 000 en annuel = 2 mois offerts)
      bilingualYearlyAddon: 100000, // 100 000 FCFA/an
      schoolAdditionalPrice: 0, // 0 — pricing par tranche d'élèves, pas par école
      trialDays: 30,
      graceDays: 15, // Contrat : 15 jours après échéance → suspension possible
      reminderDays: [15, 7, 3, 1],
      currency: 'XOF',
      isActive: true,
      version: 0,
    };
  }

  /**
   * Calcule le prix pour un tenant
   * 
   * ⚠️ CRITIQUE : Tous les prix viennent de la DB, jamais de constantes
   * 
   * @param input - Paramètres de calcul
   * @returns Résultat avec amount et breakdown détaillé
   */
  async calculateTenantPrice(input: PricingInput): Promise<PricingResult> {
    // 1. Récupérer la configuration active
    const config = await this.getActiveConfig();

    // 2. Récupérer le plan
    const plan = await this.getPlan(input.planId, input.planCode);

    if (!plan) {
      throw new NotFoundException('Subscription plan not found');
    }

    // 3. Valider les paramètres
    this.validatePricingInput(input, plan);

    // 4. Calculer le prix de base selon le cycle
    // ⭐ Source : le PLAN (pricing_plans.yearlyAmount / monthlyAmount — éditable
    //    depuis le back-office /platform/subscriptions, aligné sur le contrat
    //    Article 4) ; la config reste un FALLBACK si le plan n'a pas de prix
    //    pour ce cycle (ex. monthlyAmount NULL → facturation annuelle seule).
    const planMonthly = plan.monthlyAmount != null ? Number(plan.monthlyAmount) : null;
    const planYearly = plan.yearlyAmount != null ? Number(plan.yearlyAmount) : null;
    const basePrice = input.cycle === 'MONTHLY' 
      ? (planMonthly ?? (Number(config.monthlyBasePrice) || 0))
      : (planYearly ?? (Number(config.yearlyBasePrice) || 0));

    // 5. Calculer le prix des écoles supplémentaires (depuis config ou group tiers)
    // ⭐ Garde : pricing_plans n'a pas de colonne maxSchools — on utilise
    //    studentMax (nombre max d'élèves) comme proxy, sinon illimité.
    //    Sans cette garde, `schoolsCount <= undefined` est toujours faux et
    //    schoolsPrice remonte null → subtotal/total nulls dans le snapshot.
    const schoolsPrice = await this.calculateSchoolsPrice(
      plan.maxSchools ?? plan.studentMax ?? Infinity,
      input.schoolsCount,
      input.cycle,
      config
    );

    // 6. Calculer le prix de l'option bilingue
    // ⭐ Priorité : source CENTRALE (plan add-on BILINGUAL / pricing_configs,
    // pilotée depuis le back-office /platform/subscriptions) > prix bilingue du
    // PLAN (pricing_plans.bilingualMonthly/Yearly, legacy par plan) >
    // config.bilingualMonthlyAddon (fallback).
    const bilingualAddon = await getBilingualAddonPrice(this.prisma);
    const bilingualPrice = this.calculateBilingualPrice(
      input.bilingual,
      input.cycle,
      config,
      plan,
      bilingualAddon,
    );

    // 7. Calculer le sous-total
    const subtotal = basePrice + schoolsPrice + bilingualPrice;

    // 8. Calculer la remise annuelle (depuis config)
    // ⭐ basePrice est désormais le prix ANNUEL du plan : la remise est un
    //    simple pourcentage sur le sous-total annuel (plus de ×12 — l'ancienne
    //    formule supposait une base mensuelle et produisait des montants
    //    aberrants type 408 000 FCFA de remise sur 200 000 FCFA).
    let discount = 0;
    let discountPercent = 0;
    if (input.cycle === 'YEARLY' && config.yearlyDiscountPercent) {
      discount = Math.round(subtotal * (config.yearlyDiscountPercent / 100));
      discountPercent = config.yearlyDiscountPercent;
    }

    // 9. Appliquer les overrides (promo codes, tenant spécifique)
    const overrideResult = await this.applyOverrides(
      subtotal - discount,
      input.tenantId,
      input.promoCode
    );

    // 10. Total final
    const total = subtotal - discount - (overrideResult.discount || 0);

    // 11. Construire le breakdown
    const breakdown: PricingBreakdown = {
      basePrice,
      schoolsCount: input.schoolsCount,
      schoolsPrice,
      bilingual: input.bilingual,
      bilingualPrice,
      subtotal,
      cycle: input.cycle,
      discount: discount > 0 ? discount : undefined,
      discountPercent: discountPercent > 0 ? discountPercent : undefined,
      overrideDiscount: overrideResult.discount || undefined,
      overrideCode: overrideResult.code || undefined,
      total,
      currency: config.currency,
    };

    return {
      amount: total,
      breakdown,
      plan: {
        id: plan.id,
        code: plan.code,
        name: plan.name,
        maxSchools: plan.maxSchools,
        bilingualAllowed: plan.bilingualAllowed,
        // ⭐ Champs prix exposés aux consommateurs (onboarding selectPlan construit
        //    le priceSnapshot à partir de ces valeurs — elles doivent être
        //    présentes et correctes, sinon snapshot.yearlyPrice = 0).
        monthlyPrice: planMonthly,
        yearlyPrice: planYearly,
        initialFee: plan.initialFee != null ? Number(plan.initialFee) : null,
      },
      configVersion: config.version,
    };
  }

  /**
   * Récupère un plan de tarification depuis pricing_plans.
   *
   * ⭐ Source unique de vérité : pricing_plans (SEED/GROW/LEAD/NETWORK).
   * L'ancienne table subscription_plans (BASIC_MONTHLY/GROUP_*) a été vidée
   * et n'est plus utilisée — le fallback a été retiré pour éviter toute
   * confusion avec d'anciens codes.
   */
  private async getPlan(planId?: string, planCode?: string) {
    if (planId && planId.includes('-')) {
      // planId est un UUID → chercher dans pricing_plans
      return await this.prisma.pricingPlan.findUnique({
        where: { id: planId },
      });
    }

    if (planCode) {
      // planCode est un code (SEED/GROW/LEAD/NETWORK)
      return await this.prisma.pricingPlan.findUnique({
        where: { code: planCode },
      });
    }

    return null;
  }

  /**
   * Valide les paramètres de pricing
   */
  private validatePricingInput(input: PricingInput, plan: any) {
    if (input.schoolsCount < 1) {
      throw new BadRequestException('schoolsCount must be at least 1');
    }

    // ⭐ Vérification maxSchools : pricing_plans n'a pas de colonne maxSchools
    // (c'était dans l'ancienne table subscription_plans). On utilise studentMax
    // à la place, ou on saute la vérification si absent.
    const maxSchools = plan.maxSchools ?? plan.studentMax ?? Infinity;
    if (input.schoolsCount > maxSchools) {
      throw new BadRequestException(
        `schoolsCount (${input.schoolsCount}) exceeds plan maxSchools (${maxSchools})`
      );
    }

    // ⭐ Vérification bilingue : TOUS les plans pricing_plans supportent le bilingue
    // (bilingualMonthly et bilingualYearly sont définis pour SEED/GROW/LEAD/NETWORK).
    // L'ancienne table subscription_plans avait un champ bilingualAllowed, mais
    // pricing_plans ne l'a pas — on ne bloque donc plus le bilingue.
    // Si un plan n'a pas de bilingualMonthly défini, on log un warning mais on
    // ne bloque pas (le prix sera 0 par défaut).
    if (input.bilingual && plan.bilingualMonthly == null && plan.bilingualYearly == null) {
      this.logger?.warn?.(
        `Plan ${plan.code} has no bilingual pricing defined (bilingualMonthly/bilingualYearly null). Bilingual option will be free.`,
      );
    }

    if (!['MONTHLY', 'YEARLY'].includes(input.cycle)) {
      throw new BadRequestException('cycle must be MONTHLY or YEARLY');
    }
  }

  /**
   * Calcule le prix des écoles supplémentaires
   * 
   * ⚠️ Priorité : Group tiers > Config > Calcul manuel
   */
  private async calculateSchoolsPrice(
    planMaxSchools: number,
    schoolsCount: number,
    cycle: 'MONTHLY' | 'YEARLY',
    config: any,
  ): Promise<number> {
    if (schoolsCount <= planMaxSchools) {
      return 0; // Pas d'écoles supplémentaires
    }

    // 1. Vérifier si un group tier existe pour ce nombre d'écoles
    const groupTier = await this.prisma.pricingGroupTier.findUnique({
      where: { schoolsCount },
    });

    if (groupTier && groupTier.isActive) {
      // Utiliser le prix du group tier
      const tierPrice = cycle === 'MONTHLY' 
        ? groupTier.monthlyPrice 
        : groupTier.yearlyPrice;
      
      // Le prix du tier inclut déjà toutes les écoles, donc on retourne 0
      // (le basePrice sera remplacé par le tierPrice dans le calcul principal)
      // Pour l'instant, on calcule la différence
      return tierPrice - config.monthlyBasePrice; // Approximation, à ajuster selon logique
    }

    // 2. Sinon, utiliser le prix additionnel depuis config
    const additionalSchools = schoolsCount - planMaxSchools;
    const pricePerSchool = cycle === 'MONTHLY' 
      ? config.schoolAdditionalPrice 
      : config.schoolAdditionalPrice * 10; // Annuel = mensuel × 10

    return additionalSchools * pricePerSchool;
  }

  /**
   * Calcule le prix de l'option bilingue.
   *
   * ⭐ Priorité : source CENTRALE (plan add-on BILINGUAL → pricing_configs,
   * éditable depuis le back-office /platform/subscriptions — 10 000 F CFA/mois
   * de référence, 100 000 F CFA/an, 2 mois offerts) > prix bilingue du PLAN
   * (pricing_plans.bilingualMonthly/Yearly, legacy) > config (fallback).
   */
  private calculateBilingualPrice(
    bilingual: boolean,
    cycle: 'MONTHLY' | 'YEARLY',
    config: any,
    plan?: any,
    centralAddon?: BilingualAddonPrice,
  ): number {
    if (!bilingual) {
      return 0;
    }

    // 1. Source centrale DB (plan BILINGUAL ou pricing_configs) — back-office
    if (centralAddon && centralAddon.source !== 'DEFAULT') {
      if (cycle === 'MONTHLY') {
        return centralAddon.monthly ?? 0;
      }
      return centralAddon.yearly;
    }

    // 2. Prix bilingue du plan (pricing_plans) — legacy par plan
    if (plan) {
      if (cycle === 'MONTHLY' && plan.bilingualMonthly != null) {
        return Number(plan.bilingualMonthly) || 0;
      }
      if (cycle === 'YEARLY' && plan.bilingualYearly != null) {
        return Number(plan.bilingualYearly) || 0;
      }
    }

    // 3. Fallback : config.bilingualMonthlyAddon
    return cycle === 'MONTHLY'
      ? (config.bilingualMonthlyAddon || 0)
      : (config.bilingualYearlyAddon || 0);
  }

  /**
   * Applique les overrides (promo codes, tenant spécifique)
   */
  private async applyOverrides(
    baseAmount: number,
    tenantId?: string,
    promoCode?: string,
  ): Promise<{ discount: number; code?: string }> {
    const now = new Date();
    let discount = 0;
    let code: string | undefined;

    // 1. Vérifier override tenant spécifique
    if (tenantId) {
      const tenantOverride = await this.prisma.pricingOverride.findFirst({
        where: {
          tenantId,
          isActive: true,
          OR: [
            { expiresAt: null },
            { expiresAt: { gt: now } },
          ],
        },
        orderBy: { createdAt: 'desc' },
      });

      if (tenantOverride) {
        if (tenantOverride.percentDiscount) {
          discount = Math.round(baseAmount * (tenantOverride.percentDiscount / 100));
        } else if (tenantOverride.fixedPrice !== null) {
          discount = baseAmount - tenantOverride.fixedPrice;
        }
        code = tenantOverride.code || 'TENANT_OVERRIDE';
        return { discount, code };
      }
    }

    // 2. Vérifier code promo
    if (promoCode) {
      const promoOverride = await this.prisma.pricingOverride.findFirst({
        where: {
          code: promoCode,
          tenantId: null, // Code promo global
          isActive: true,
          OR: [
            { expiresAt: null },
            { expiresAt: { gt: now } },
          ],
        },
      });

      if (promoOverride) {
        if (promoOverride.percentDiscount) {
          discount = Math.round(baseAmount * (promoOverride.percentDiscount / 100));
        } else if (promoOverride.fixedPrice !== null) {
          discount = baseAmount - promoOverride.fixedPrice;
        }
        code = promoCode;
        return { discount, code };
      }
    }

    return { discount: 0 };
  }

  /**
   * Récupère tous les plans disponibles avec leurs prix calculés
   * Utile pour la landing page
   *
   * ⭐ 2026-12-02 (batch 208, retour promoteur) — chaque plan porte SON tarif
   * depuis pricing_plans (source de vérité page /tarification : Helm Essentiel
   * 50 000 · Croissance 75 000 · Performance 100 000 · Institution 150 000/an).
   * Avant : un prix GLOBAL unique (config.yearlyBasePrice) était plaqué sur
   * tous les plans → la landing calculateur affichait 50 000 pour tout le monde.
   * La config ne sert plus que de FALLBACK si un plan n'a pas de prix.
   */
  async getAllPlansWithPricing(): Promise<any[]> {
    const [config, officialPlans] = await Promise.all([
      this.getActiveConfig(),
      this.prisma.pricingPlan.findMany({
        where: { isActive: true },
        orderBy: { sortOrder: 'asc' },
      }),
    ]);
    const officialByCode = new Map(officialPlans.map((p) => [p.code, p]));
    const plans = await this.prisma.subscriptionPlan.findMany({
      orderBy: {
        monthlyPrice: 'asc',
      },
    });

    return plans.map((plan) => {
      // ⭐ Tarif du plan (pricing_plans) — fallback config uniquement si absent
      const official = officialByCode.get(plan.code);
      const monthlyBase = official?.monthlyAmount != null
        ? official.monthlyAmount
        : (plan.monthlyPrice != null ? plan.monthlyPrice : 0); // annuel uniquement → 0
      const yearlyBase = official?.yearlyAmount != null
        ? official.yearlyAmount
        : (plan.yearlyPrice != null ? plan.yearlyPrice : (config.yearlyBasePrice || 0));

      // Prix mensuel avec bilingue
      const monthlyWithBilingual = monthlyBase + config.bilingualMonthlyAddon;
      const yearlyWithBilingual = yearlyBase + config.bilingualYearlyAddon;

      return {
        id: plan.id,
        code: plan.code,
        name: plan.name,
        maxSchools: plan.maxSchools,
        bilingualAllowed: plan.bilingualAllowed,
        pricing: {
          monthly: {
            base: monthlyBase,
            withBilingual: monthlyWithBilingual,
          },
          yearly: {
            base: yearlyBase,
            withBilingual: yearlyWithBilingual,
            discountPercent: config.yearlyDiscountPercent,
          },
        },
        // Prix pour groupes (depuis PricingGroupTier)
        groupPricing: [], // Sera rempli par les group tiers actifs
      };
    });
  }

  /**
   * Calcule le prix initial (depuis config)
   * 
   * ⚠️ Plus de constante 100000 - vient de la DB
   * 
   * @param schoolsCount - Nombre d'écoles gérées (pour appliquer la réduction multi-écoles si applicable)
   */
  async calculateInitialPaymentPrice(schoolsCount: number = 1): Promise<number> {
    const config = await this.getActiveConfig();
    let amount = config.initialSubscriptionFee;

    // Appliquer la réduction pour les promoteurs gérant plusieurs écoles
    if (schoolsCount > 1 && config.multiSchoolInitialDiscountPercent) {
      const discountPercent = config.multiSchoolInitialDiscountPercent;
      const discount = Math.round((amount * discountPercent) / 100);
      amount = amount - discount;
      
      this.logger.log(
        `💰 Applied multi-school discount: ${discountPercent}% (${discount} XOF) for ${schoolsCount} schools. ` +
        `Original: ${config.initialSubscriptionFee} XOF → Final: ${amount} XOF`
      );
    }

    return amount;
  }

  /**
   * Récupère les jours de trial (depuis config)
   */
  async getTrialDays(): Promise<number> {
    const config = await this.getActiveConfig();
    return config.trialDays;
  }

  /**
   * Récupère les jours de grace (depuis config)
   */
  async getGraceDays(): Promise<number> {
    const config = await this.getActiveConfig();
    return config.graceDays;
  }

  /**
   * Récupère les jours de rappel (depuis config)
   */
  async getReminderDays(): Promise<number[]> {
    const config = await this.getActiveConfig();
    return (config.reminderDays as number[]) || [7, 3, 1];
  }

  // ─── ⭐ EMAILS D'EXPIRATION — ALIGNEMENT NOUVEAUX PLANS (contrat Article 3/4) ──

  /**
   * Grille des 4 plans du contrat (Helm Essentiel / Croissance / Performance /
   * Institution) pour l'email de rappel d'expiration — même source que la page
   * tarification : `pricing_plans` (éditable back-office, dynamique).
   * Exclut le pseudo-plan BILINGUAL (add-on, pas un plan).
   */
  async getActivePlansGrid(): Promise<
    Array<{
      code: string;
      name: string;
      studentMin: number;
      studentMax: number | null;
      initialFee: number;
      yearlyAmount: number | null;
    }>
  > {
    const plans = await this.prisma.pricingPlan.findMany({
      where: { isActive: true, code: { not: 'BILINGUAL' } },
      orderBy: { sortOrder: 'asc' },
      select: {
        code: true,
        name: true,
        studentMin: true,
        studentMax: true,
        initialFee: true,
        yearlyAmount: true,
      },
    });
    return plans;
  }

  /**
   * Résout le nom lisible d'un plan depuis `pricing_plans` (source de vérité
   * des NOUVEAUX plans : « Helm Essentiel », « Helm Croissance », « Helm
   * Performance », « Helm Institution »).
   *
   * ⚠️ Ne JAMAIS afficher le code brut (SEED/GROW/LEAD/NETWORK) ni l'ancienne
   * table `subscription_plans` (plans obsolètes « Plan Mensuel - 1 École »).
   *
   * @param planCode code du plan (SEED, GROW, LEAD, NETWORK) — accepte aussi
   *                 un nom déjà lisible (« Helm Performance ») pour robustesse
   */
  async resolvePlanDisplay(planCode: string): Promise<{
    code: string;
    name: string;
    studentMin: number;
    studentMax: number | null;
    initialFee: number;
    yearlyAmount: number | null;
    bilingualYearly: number | null;
  } | null> {
    if (!planCode) return null;

    // 1. Résolution directe par code (SEED/GROW/LEAD/NETWORK)
    const byCode = await this.prisma.pricingPlan.findFirst({
      where: { code: planCode, isActive: true },
      select: {
        code: true,
        name: true,
        studentMin: true,
        studentMax: true,
        initialFee: true,
        yearlyAmount: true,
        bilingualYearly: true,
      },
    });
    if (byCode) return byCode;

    // 2. La valeur passée est peut-être déjà un nom lisible (« Helm Performance »)
    const byName = await this.prisma.pricingPlan.findFirst({
      where: { name: planCode, isActive: true },
      select: {
        code: true,
        name: true,
        studentMin: true,
        studentMax: true,
        initialFee: true,
        yearlyAmount: true,
        bilingualYearly: true,
      },
    });
    if (byName) return byName;

    // 3. Fallback statique (codes du contrat — noms officiels)
    const fallback: Record<string, string> = {
      SEED: 'Helm Essentiel',
      GROW: 'Helm Croissance',
      LEAD: 'Helm Performance',
      NETWORK: 'Helm Institution',
    };
    const name = fallback[planCode];
    if (!name) return null;
    return {
      code: planCode,
      name,
      studentMin: 0,
      studentMax: null,
      initialFee: null,
      yearlyAmount: null,
      bilingualYearly: null,
    };
  }

  /**
   * Prix de l'option bilingue FR/EN (cycle annuel) — depuis le pseudo-plan
   * BILINGUAL de `pricing_plans`, sinon la config active.
   */
  async getBilingualYearlyFee(): Promise<number | null> {
    const bilingual = await this.prisma.pricingPlan.findFirst({
      where: { code: 'BILINGUAL', isActive: true },
      select: { bilingualYearly: true, yearlyAmount: true },
    });
    if (bilingual?.bilingualYearly != null) return bilingual.bilingualYearly;
    if (bilingual?.yearlyAmount != null) return bilingual.yearlyAmount;
    const config = await this.getActiveConfig();
    return config.bilingualYearlyAddon ?? null;
  }

  /**
   * Calcule le prix de renouvellement pour une souscription existante
   */
  async calculateRenewalPrice(subscriptionId: string): Promise<PricingResult> {
    const subscription = await this.prisma.subscription.findUnique({
      where: { id: subscriptionId },
      include: { subscriptionPlan: true },
    });

    if (!subscription) {
      throw new NotFoundException(`Subscription not found: ${subscriptionId}`);
    }

    // Déterminer le cycle actuel
    const cycle = subscription.billingCycle === 'YEARLY' ? 'YEARLY' : 'MONTHLY';

    return this.calculateTenantPrice({
      planId: subscription.planId,
      schoolsCount: subscription.schoolsCount,
      bilingual: subscription.bilingualEnabled,
      cycle,
      tenantId: subscription.tenantId,
    });
  }
}
