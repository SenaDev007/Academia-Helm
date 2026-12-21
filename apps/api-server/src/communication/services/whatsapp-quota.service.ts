/**
 * ============================================================================
 * WHATSAPP QUOTA SERVICE — Crédits, réservation atomique, blocage (CDC §3, §6, §7)
 * ============================================================================
 *
 * Règle exacte de réservation (CDC §7, copiée telle quelle) :
 *
 *   UPDATE school_whatsapp_subscriptions
 *   SET "credits_reserved" = "credits_reserved" + :cout
 *   WHERE "tenant_id" = :id
 *     AND "status" = 'ACTIVE'
 *     AND ("credits_quota" + "topup_credits" - "credits_used" - "credits_reserved") >= :cout
 *   RETURNING *
 *
 * Aucune ligne retournée = solde insuffisant → envoi bloqué, AUCUN appel Meta,
 * erreur WHATSAPP_QUOTA_EXCEEDED renvoyée au module appelant (CDC §5.4).
 *
 * Ordre de consommation : quota du plan d'abord, puis crédits de recharge (§7.1).
 * Le journal `whatsapp_credit_ledger` est en ajout seul (§6.3) : jamais modifié.
 *
 * Vie de la souscription :
 *   - activation (1re fois → 100 crédits de bienvenue, une seule fois) ;
 *   - changement de plan (montée immédiate, descente à l'échéance) ;
 *   - renouvellement / réactivation (nouvelle période, crédits non utilisés perdus) ;
 *   - expiration (periodEnd dépassé → status EXPIRED, quota à zéro) ;
 *   - recharge 500 crédits valable 90 jours, consommée après le quota du plan ;
 *   - déblocage au renouvellement / changement de plan / recharge (§7.4).
 * ============================================================================
 */

import { Injectable, Logger, Optional, Inject, forwardRef } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { PrismaService } from '../../database/prisma.service';
import { EmailService } from './email.service';
import { WHATSAPP_CLOUD_TEMPLATES } from './whatsapp-cloud-templates';

export interface QuotaSnapshot {
  hasSubscription: boolean;
  status: string;
  planCode?: string;
  planName?: string;
  billingCycle?: string;
  periodStart?: Date;
  periodEnd?: Date;
  creditsQuota: number;
  creditsUsed: number;
  creditsReserved: number;
  topupCredits: number;
  topupExpiresAt?: Date | null;
  remaining: number;
  blockedAt?: Date | null;
  emailFallback: boolean;
  welcomeCreditsGranted: boolean;
  /** ⭐ LOT 225 — envoi Cloud prioritaire sur le lien wa.me (préférence école) */
  cloudPreferred: boolean;
  /** ⭐ LOT 225 — envoi automatique du reçu à chaque encaissement */
  autoSendReceipts: boolean;
  /** ⭐ 2026-12-07 — essais gratuits API Cloud restants (2 par abonnement) */
  trialSendsRemaining: number;
}

/** Recharge officielle du CDC §3 : 500 crédits à 4 000 FCFA, valable 90 jours. */
export const TOPUP_CREDITS = 500;
export const TOPUP_PRICE_XOF = 4000;
export const TOPUP_VALIDITY_DAYS = 90;
/** Offre de bienvenue : 100 crédits, une seule fois à la première activation. */
export const WELCOME_CREDITS = 100;
/**
 * ⭐ 2026-12-07 (retour promoteur) — 2 essais GRATUITS d'envoi par API Cloud
 * accordés À CHAQUE abonnement (activation ou renouvellement) : 1 essai =
 * 1 message Cloud réel sans consommation de crédits, pour que chaque école
 * puisse tester l'API officielle à chaque souscription.
 */
export const TRIAL_SENDS_PER_SUBSCRIPTION = 2;

/** Les plans officiels du CDC §3 — seedés au boot, modifiables en base sans redéploiement. */
export const DEFAULT_PLANS = [
  {
    code: 'depart',
    name: 'Départ',
    targetAudience: "Jusqu'à 200 élèves",
    monthlyCredits: 300,
    priceMonthlyXof: 2500,
    priceAnnualXof: 25000,
    sortOrder: 1,
  },
  {
    code: 'standard',
    name: 'Standard',
    targetAudience: 'De 200 à 600 élèves',
    monthlyCredits: 800,
    priceMonthlyXof: 5500,
    priceAnnualXof: 55000,
    sortOrder: 2,
  },
  {
    code: 'etablissement',
    name: 'Établissement',
    targetAudience: 'De 600 à 1 800 élèves',
    monthlyCredits: 2500,
    priceMonthlyXof: 14000,
    priceAnnualXof: 140000,
    sortOrder: 3,
  },
  {
    code: 'reseau',
    name: 'Réseau',
    targetAudience: "Plus de 1 800 élèves ou groupes scolaires multi-sites",
    monthlyCredits: 8000,
    priceMonthlyXof: 40000,
    priceAnnualXof: 400000,
    sortOrder: 4,
  },
];

@Injectable()
export class WhatsappQuotaService {
  private readonly logger = new Logger(WhatsappQuotaService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly configService: ConfigService,
    @Optional() @Inject(forwardRef(() => EmailService)) private readonly emailService?: EmailService,
  ) {}

  /* ═════════════════════ VALVE DE SÉCURITÉ AU BOOT ══════════════════════ */

  /**
   * ⭐ 2026-12-21 (P0, retour promoteur CSP) — à l'ARRÊT du process
   * (redéploiement Railway, crash), les crédits RÉSERVÉS des envois en cours
   * restaient bloqués dans `credits_reserved` : le registre de jobs et la file
   * d'attente sont EN MÉMOIRE sur 1 seule instance, donc aucun drain ne peut
   * plus les libérer — l'école tombait à remaining=0 sans avoir envoyé
   * (cas réel : 248 crédits coincés → « Quota WhatsApp atteint » à 9 restants).
   * Au (re)démarrage, AUCUNE réservation ne peut être légitime → on libère
   * toutes les réservations orphelines et on redescend QUOTA_REACHED → ACTIVE
   * quand le solde redevient positif.
   */
  async onApplicationBootstrap(): Promise<void> {
    try {
      const rows: Array<{ tenant_id: string; credits_reserved: number }> | undefined =
        await this.prisma.$queryRawUnsafe(
          `UPDATE school_whatsapp_subscriptions
           SET "credits_reserved" = 0, "updated_at" = NOW()
           WHERE "credits_reserved" > 0
           RETURNING "tenant_id", "credits_reserved"`,
        );
      if (rows?.length) {
        await this.prisma.$executeRawUnsafe(
          `UPDATE school_whatsapp_subscriptions
           SET "status" = 'ACTIVE', "blocked_at" = NULL
           WHERE "status" = 'QUOTA_REACHED'
             AND "credits_quota" + "topup_credits" - "credits_used" - "credits_reserved" > 0`,
        );
        for (const r of rows) {
          this.logger.warn(
            `[WHATSAPP-QUOTA] Réservation orpheline libérée au boot : tenant ${r.tenant_id} → +${r.credits_reserved} crédits`,
          );
        }
      }
    } catch (e: any) {
      this.logger.warn(`releaseStaleReservations : ${e?.message}`);
    }
  }


  /* ═════════════════════════════════ SEED ═══════════════════════════════ */

  /**
   * Crée les plans, les modèles, les tarifs et la config de référence si absents.
   * Idempotent, appelé au boot et avant toute lecture du catalogue.
   * Aucun tarif codé en dur côté logique d'envoi : tout vit en base (CDC §2.4, §3).
   */
  async ensureSeedData(): Promise<void> {
    try {
      for (const plan of DEFAULT_PLANS) {
        await this.prisma.whatsappPlan.upsert({
          where: { code: plan.code },
          create: {
            code: plan.code,
            name: plan.name,
            targetAudience: plan.targetAudience,
            monthlyCredits: plan.monthlyCredits,
            priceMonthlyXof: plan.priceMonthlyXof,
            priceAnnualXof: plan.priceAnnualXof,
            sortOrder: plan.sortOrder,
            benefits: [
              'Notifications automatiques aux parents sur WhatsApp : reçus de paiement, rappels de scolarité, absences, bulletins et nouvelles notes.',
              "Envoi par l'API officielle de WhatsApp, depuis un numéro vérifié Academia Helm.",
              "Nom de l'école au début du message, numéro de l'école à la fin et bouton « Répondre à l'école ».",
              'Suivi en direct de la consommation, avec alertes à 80 % et 100 % du quota.',
              'Historique de chaque message avec son statut de livraison.',
              'Désinscription automatique des parents qui écrivent STOP.',
              'Recharge possible à tout moment.',
            ] as any,
            isActive: true,
          },
          update: {},
          // update: {} → les prix modifiés en base par YEHI OR Tech ne sont PAS écrasés au boot.
        });
      }

      // Tarifs Meta de référence (Rest of Africa) — revisités chaque trimestre en base.
      const rateCount = await this.prisma.whatsappRate.count();
      if (rateCount === 0) {
        await this.prisma.whatsappRate.createMany({
          data: [
            { category: 'UTILITY', region: 'Rest of Africa', usdPerMessage: 0.004, isActive: true },
            { category: 'MARKETING', region: 'Rest of Africa', usdPerMessage: 0.0225, isActive: true },
            { category: 'AUTHENTICATION', region: 'Rest of Africa', usdPerMessage: 0.004, isActive: true },
          ],
        });
      }

      // Config de référence (coût réel par crédit ≈ 2,6 FCFA, CDC §3) — réglable en base.
      const cfgCount = await this.prisma.whatsappConfig.count();
      if (cfgCount === 0) {
        await this.prisma.whatsappConfig.create({ data: {} });
      }

      // Modèles Meta du CDC §10 — seedés depuis le registre de code, statut PENDING
      // jusqu'à l'approbation Meta (sync via l'onglet WhatsApp, CDC §5.2).
      for (const def of WHATSAPP_CLOUD_TEMPLATES) {
        await this.prisma.whatsappTemplate.upsert({
          where: { templateKey: def.templateKey },
          create: {
            templateKey: def.templateKey,
            metaName: def.metaName,
            language: def.language,
            category: def.category,
            creditCost: def.creditCost,
            metaStatus: 'PENDING',
            bodyPreview: def.bodyText,
            variables: def.bodyVariables as any,
          },
          // ⭐ 2026-12-20 — le catalogue réel approuvé par Meta est rafraîchi au
          //    boot (corps positionnel + variables sémantiques + metaName — le
          //    modèle Famille pointe désormais compte_parent_actif) ; SEUL le
          //    statut d'approbation reste géré par syncTemplates (jamais écrasé).
          update: {
            metaName: def.metaName,
            category: def.category,
            creditCost: def.creditCost,
            bodyPreview: def.bodyText,
            variables: def.bodyVariables as any,
          },
        });
      }

      // Numéro émetteur par défaut (CDC §17.6) : la ligne est créée SANS identifiants
      // codés en dur — les identifiers viennent des variables d'environnement au boot.
      // Dès que YEHI OR Tech renseigne les env, la ligne par défaut est mise à jour.
      const envPhoneId = this.configService?.get?.('WHATSAPP_PHONE_NUMBER_ID', '') ?? '';
      const envWabaId = this.configService?.get?.('WHATSAPP_WABA_ID', '') ?? '';
      const envPhone = this.configService?.get?.('WHATSAPP_SENDER_PHONE', '') ?? '';
      const existingDefault = await this.prisma.whatsappSender.findFirst({ where: { isDefault: true } });
      if (!existingDefault) {
        await this.prisma.whatsappSender.create({
          data: {
            countryIso: 'BJ',
            phoneNumberId: envPhoneId || 'PENDING_CONFIG',
            wabaId: envWabaId || 'PENDING_CONFIG',
            phone: envPhone || undefined,
            status: envPhoneId ? 'ACTIVE' : 'PENDING',
            isDefault: true,
          },
        });
      } else if (envPhoneId && (existingDefault.phoneNumberId === 'PENDING_CONFIG' || !existingDefault.phoneNumberId)) {
        await this.prisma.whatsappSender.update({
          where: { id: existingDefault.id },
          data: { phoneNumberId: envPhoneId, wabaId: envWabaId || existingDefault.wabaId, phone: envPhone || existingDefault.phone, status: 'ACTIVE' },
        });
        this.logger.log('[WHATSAPP] Numéro émetteur par défaut configuré depuis les variables d\'environnement');
      } else if (envWabaId && existingDefault.wabaId !== envWabaId && existingDefault.phoneNumberId === envPhoneId) {
        // ⭐ 2026-12-20 — AUTO-RÉPARATION : le WABA du sender par défaut doit
        // être celui des variables d'env (le phone number 1422870957582615
        // appartient au WABA configuré 2379627572877752 ; la valeur historique
        // erronée 2031608634179909 — WABA inexistant côté jeton — perturbait
        // resolveSender et les diagnostics). Auto-corrigé à chaque boot.
        await this.prisma.whatsappSender.update({
          where: { id: existingDefault.id },
          data: { wabaId: envWabaId },
        });
        this.logger.log(`[WHATSAPP] wabaId du sender par défaut auto-corrigé → ${envWabaId}`);
      }
    } catch (e: any) {
      this.logger.warn(`ensureSeedData : ${e?.message}`);
    }
  }

  /* ═══════════════════════════ ÉTAT / JAUGE ══════════════════════════════ */

  /**
   * État courant de la souscription d'une école. Expire la période si dépassée
   * (quota à zéro + envois bloqués, CDC §3.5) et fait expirer la recharge échue.
   */
  async getSnapshot(tenantId: string): Promise<QuotaSnapshot> {
    await this.expireIfNeeded(tenantId);
    const sub = await this.prisma.schoolWhatsappSubscription.findUnique({
      where: { tenantId },
      include: { plan: true },
    });
    if (!sub) {
      return {
        hasSubscription: false,
        status: 'NONE',
        creditsQuota: 0,
        creditsUsed: 0,
        creditsReserved: 0,
        topupCredits: 0,
        remaining: 0,
        emailFallback: false,
        welcomeCreditsGranted: false,
        cloudPreferred: true,
        autoSendReceipts: false,
        trialSendsRemaining: 0,
      };
    }
    const remaining = Math.max(
      0,
      sub.creditsQuota + sub.topupCredits - sub.creditsUsed - sub.creditsReserved,
    );
    return {
      hasSubscription: true,
      status: sub.status,
      planCode: sub.plan?.code,
      planName: sub.plan?.name,
      billingCycle: sub.billingCycle,
      periodStart: sub.periodStart,
      periodEnd: sub.periodEnd,
      creditsQuota: sub.creditsQuota,
      creditsUsed: sub.creditsUsed,
      creditsReserved: sub.creditsReserved,
      topupCredits: sub.topupCredits,
      topupExpiresAt: sub.topupExpiresAt,
      remaining,
      blockedAt: sub.blockedAt,
      emailFallback: sub.emailFallback,
      welcomeCreditsGranted: sub.welcomeCreditsGranted,
      // ⭐ LOT 225 — préférences d'envoi de l'école
      cloudPreferred: sub.cloudPreferred,
      autoSendReceipts: sub.autoSendReceipts,
      // ⭐ 2026-12-07 — essais gratuits API Cloud restants
      trialSendsRemaining: sub.trialSendsRemaining ?? 0,
    };
  }

  /* ══════════════════════ RÉSERVATION ATOMIQUE ═══════════════════════════ */

  /**
   * Réserve `cost` crédits de façon atomique (CDC §7). Retourne true si la
   * réservation a réussi, false si l'école est bloquée (aucun appel Meta).
   */
  async reserveCredits(tenantId: string, cost: number): Promise<{ ok: boolean; remaining?: number; status?: string }> {
    if (cost <= 0) cost = 1;
    const rows: Array<{ credits_quota: number; topup_credits: number; credits_used: number; credits_reserved: number; status: string } | undefined> =
      await this.prisma.$queryRawUnsafe(
        `UPDATE school_whatsapp_subscriptions
         SET "credits_reserved" = "credits_reserved" + $2,
             "blocked_at" = CASE
               WHEN ("credits_quota" + "topup_credits" - "credits_used" - "credits_reserved" - $2) <= 0
               THEN COALESCE("blocked_at", NOW()) ELSE "blocked_at" END,
             "status" = CASE
               WHEN ("credits_quota" + "topup_credits" - "credits_used" - "credits_reserved" - $2) <= 0
               THEN 'QUOTA_REACHED' ELSE "status" END,
             "updated_at" = NOW()
         WHERE "tenant_id" = $1
           AND "status" IN ('ACTIVE', 'QUOTA_REACHED')
           AND ("credits_quota" + "topup_credits" - "credits_used" - "credits_reserved") >= $2
         RETURNING "credits_quota", "topup_credits", "credits_used", "credits_reserved", "status"`,
        tenantId,
        cost,
      );
    const row = rows?.[0];
    if (!row) {
      return { ok: false };
    }
    const remaining =
      row.credits_quota + row.topup_credits - row.credits_used - row.credits_reserved;
    // Alertes 80 % / 100 % : notification dans l'application + e-mail (CDC §4.8).
    const total = row.credits_quota + row.topup_credits;
    if (total > 0) {
      const usedPct = (row.credits_used + row.credits_reserved) / total;
      if (row.status === 'QUOTA_REACHED') {
        await this.sendQuotaAlert(tenantId, 100, remaining);
      } else if (usedPct >= 0.8) {
        await this.sendQuotaAlert(tenantId, 80, remaining);
      }
    }
    return { ok: true, remaining, status: row.status };
  }

  /**
   * Débite définitivement des crédits réservés — sur le webhook `delivered`,
   * selon la catégorie réellement facturée (CDC §5.7).
   */
  async debitReserved(
    tenantId: string,
    cost: number,
    messageId: string,
    category: string,
    note?: string,
  ): Promise<number> {
    if (cost <= 0) return 0;
    const before = await this.prisma.schoolWhatsappSubscription.findUnique({ where: { tenantId } });
    if (!before) return 0;
    const reservedToTake = Math.min(before.creditsReserved, cost);
    const extra = cost - reservedToTake; // reclassement Marketing : débiter la différence (CDC §5.7)
    const available = before.creditsQuota + before.topupCredits - before.creditsUsed - before.creditsReserved;
    const extraCharged = Math.max(0, Math.min(extra, Math.max(0, available)));
    const newReserved = Math.max(0, before.creditsReserved - reservedToTake);
    const newUsed = before.creditsUsed + reservedToTake + extraCharged;
    await this.prisma.schoolWhatsappSubscription.update({
      where: { tenantId },
      data: { creditsReserved: newReserved, creditsUsed: newUsed },
    });
    const remainingAfter = before.creditsQuota + before.topupCredits - newUsed - newReserved;
    await this.appendLedger({
      tenantId,
      type: 'debit',
      credits: reservedToTake + extraCharged,
      messageId,
      category,
      balanceAfter: remainingAfter,
      note: note ?? (extraCharged > 0 ? `Reclassement catégorie facturée : +${extraCharged} crédit(s)` : undefined),
    });
    // Journalise l'écart de reclassement (audit marge, CDC §5.7, §8).
    if (extraCharged > 0) {
      this.logger.warn(
        `[WHATSAPP] Reclassement catégorie : message ${messageId} facturé ${category} → +${extraCharged} crédit(s) pour l'école ${tenantId}`,
      );
    }
    return reservedToTake + extraCharged;
  }

  /**
   * Libère une réservation — sur échec Meta définitif (CDC §5.6, §7 : un message
   * failed libère ses crédits).
   */
  async releaseReserved(tenantId: string, cost: number, messageId: string, note?: string): Promise<void> {
    if (cost <= 0) return;
    const sub = await this.prisma.schoolWhatsappSubscription.findUnique({ where: { tenantId } });
    if (!sub) return;
    const taken = Math.min(sub.creditsReserved, cost);
    await this.prisma.schoolWhatsappSubscription.update({
      where: { tenantId },
      data: {
        creditsReserved: Math.max(0, sub.creditsReserved - taken),
        // Redescend QUOTA_REACHED → ACTIVE si le solde redevient positif (ex. échec libéré).
        status:
          sub.status === 'QUOTA_REACHED' && sub.creditsQuota + sub.topupCredits - sub.creditsUsed - (sub.creditsReserved - taken) > 0
            ? 'ACTIVE'
            : sub.status,
        blockedAt:
          sub.status === 'QUOTA_REACHED' && sub.creditsQuota + sub.topupCredits - sub.creditsUsed - (sub.creditsReserved - taken) > 0
            ? null
            : sub.blockedAt,
      },
    });
    const remainingAfter = sub.creditsQuota + sub.topupCredits - sub.creditsUsed - (sub.creditsReserved - taken);
    await this.appendLedger({
      tenantId,
      type: 'release',
      credits: taken,
      messageId,
      category: undefined,
      balanceAfter: remainingAfter,
      note,
    });
  }

  /* ════════════════════════ ACTIVATION / PLANS ════════════════════════════ */

  /**
   * Active (ou réactive / change) le plan d'une école — appelé à la confirmation
   * FeexPay, JAMAIS au retour navigateur (CDC §4.4).
   * - Première activation → 100 crédits de bienvenue (une seule fois, §16.3.1).
   * - Réactivation/changement → nouvelle période à la confirmation, crédits
   *   non utilisés de la période expirée perdus (§16.3.2).
   * - Montée de plan immédiate avec différence au prorata gérée par le paiement
   *   FeexPay correspondant (§3.4).
   */
  async activatePlan(
    tenantId: string,
    planId: string,
    billingCycle: 'MONTHLY' | 'ANNUAL',
    paymentId?: string,
  ): Promise<QuotaSnapshot> {
    const plan = await this.prisma.whatsappPlan.findUnique({ where: { id: planId } });
    if (!plan || !plan.isActive) {
      throw new Error('Plan introuvable ou inactif');
    }
    await this.expireIfNeeded(tenantId);
    const existing = await this.prisma.schoolWhatsappSubscription.findUnique({ where: { tenantId } });

    const now = new Date();
    const periodEnd = new Date(now);
    if (billingCycle === 'ANNUAL') {
      periodEnd.setFullYear(periodEnd.getFullYear() + 1);
    } else {
      periodEnd.setMonth(periodEnd.getMonth() + 1);
    }

    let creditsQuota = plan.monthlyCredits;
    if (billingCycle === 'ANNUAL') {
      // 2 mois offerts → 12 mois de crédits pour le prix de 10 (les crédits restent mensuels :
      // on crédite la valeur annuelle = monthlyCredits × 12, remise à zéro mensuelle non applicable
      // pour l'annuel : une seule remise à zéro à l'échéance annuelle).
      creditsQuota = plan.monthlyCredits * 12;
    }

    const welcomeCredits = existing ? (existing.welcomeCreditsGranted ? 0 : WELCOME_CREDITS) : WELCOME_CREDITS;
    const welcomeGranted = welcomeCredits > 0;

    const sub = await this.prisma.schoolWhatsappSubscription.upsert({
      where: { tenantId },
      create: {
        tenantId,
        planId,
        billingCycle,
        status: 'ACTIVE',
        periodStart: now,
        periodEnd,
        creditsQuota: creditsQuota + welcomeCredits,
        creditsUsed: 0,
        creditsReserved: 0,
        topupCredits: 0,
        welcomeCreditsGranted: true,
        // ⭐ 2026-12-07 — 2 essais gratuits à CHAQUE abonnement
        trialSendsRemaining: TRIAL_SENDS_PER_SUBSCRIPTION,
        blockedAt: null,
      },
      update: {
        planId,
        billingCycle,
        status: 'ACTIVE',
        periodStart: now,
        periodEnd,
        creditsQuota: creditsQuota + welcomeCredits,
        creditsUsed: 0,
        creditsReserved: 0,
        welcomeCreditsGranted: existing?.welcomeCreditsGranted || true,
        // ⭐ 2026-12-07 — remis à 2 à chaque activation / renouvellement
        trialSendsRemaining: TRIAL_SENDS_PER_SUBSCRIPTION,
        blockedAt: null,
      },
    });

    await this.appendLedger({
      tenantId,
      type: 'grant',
      credits: creditsQuota,
      messageId: undefined,
      category: 'UTILITY',
      balanceAfter: creditsQuota + welcomeCredits + sub.topupCredits,
      note: `${existing ? 'Renouvellement' : 'Activation'} plan ${plan.name} (${billingCycle === 'ANNUAL' ? 'annuel' : 'mensuel'})${paymentId ? ` — paiement ${paymentId}` : ''}`,
    });
    if (welcomeGranted) {
      await this.appendLedger({
        tenantId,
        type: 'grant',
        credits: WELCOME_CREDITS,
        category: 'UTILITY',
        balanceAfter: creditsQuota + WELCOME_CREDITS + sub.topupCredits,
        note: 'Offre de bienvenue (100 crédits, une seule fois)',
      });
    }
    // ⭐ 2026-12-07 — trace des 2 essais gratuits remis à chaque abonnement
    await this.appendLedger({
      tenantId,
      type: 'adjust',
      credits: 0,
      category: 'UTILITY',
      balanceAfter: creditsQuota + welcomeCredits + sub.topupCredits,
      note: `${TRIAL_SENDS_PER_SUBSCRIPTION} essais gratuits d'envoi API Cloud remis à l'abonnement`,
    });
    this.logger.log(`[WHATSAPP] Plan ${plan.code} activé pour l'école ${tenantId} (${billingCycle})`);
    return this.getSnapshot(tenantId);
  }

  /**
   * ⭐ 2026-12-07 — consomme 1 essai gratuit d'envoi API Cloud (2 offerts par
   * abonnement). Atomique : renvoie true si un essai était disponible et a été
   * décrémenté, false sinon (aucun effet de bord).
   */
  async consumeTrialSend(tenantId: string): Promise<boolean> {
    const rows: Array<{ trial_sends_remaining: number }> | undefined = await this.prisma.$queryRawUnsafe(
      `UPDATE school_whatsapp_subscriptions
       SET "trial_sends_remaining" = "trial_sends_remaining" - 1, "updated_at" = NOW()
       WHERE "tenant_id" = $1 AND "trial_sends_remaining" > 0
       RETURNING "trial_sends_remaining"`,
      tenantId,
    );
    const ok = !!rows && rows.length > 0;
    if (ok) {
      await this.appendLedger({
        tenantId,
        type: 'adjust',
        credits: 0,
        category: 'UTILITY',
        balanceAfter: -1,
        note: `Essai gratuit d'envoi API Cloud consommé (${rows![0].trial_sends_remaining} restant(s))`,
      });
      this.logger.log(`[WHATSAPP] Essai gratuit consommé pour ${tenantId} — ${rows![0].trial_sends_remaining} restant(s)`);
    }
    return ok;
  }

  /** Recharge de 500 crédits à 4 000 FCFA, valable 90 jours, consommée après le quota (CDC §3). */
  async applyTopup(tenantId: string, paymentId?: string): Promise<QuotaSnapshot> {
    const sub = await this.prisma.schoolWhatsappSubscription.findUnique({ where: { tenantId } });
    if (!sub) {
      throw new Error('Aucun plan actif : la recharge nécessite un plan (activez un plan WhatsApp)');
    }
    const topupExpiresAt = new Date();
    topupExpiresAt.setDate(topupExpiresAt.getDate() + TOPUP_VALIDITY_DAYS);
    await this.prisma.schoolWhatsappSubscription.update({
      where: { tenantId },
      data: {
        topupCredits: sub.topupCredits + TOPUP_CREDITS,
        topupExpiresAt,
        status: sub.status === 'QUOTA_REACHED' ? 'ACTIVE' : sub.status,
        blockedAt: sub.status === 'QUOTA_REACHED' ? null : sub.blockedAt,
      },
    });
    await this.appendLedger({
      tenantId,
      type: 'topup',
      credits: TOPUP_CREDITS,
      category: 'UTILITY',
      balanceAfter: sub.creditsQuota + sub.topupCredits + TOPUP_CREDITS - sub.creditsUsed - sub.creditsReserved,
      note: `Recharge ${TOPUP_CREDITS} crédits (90 jours)${paymentId ? ` — paiement ${paymentId}` : ''}`,
    });
    return this.getSnapshot(tenantId);
  }

  /**
   * ⭐ LOT 225 — préférences d'envoi de l'école (Paramètres → WhatsApp) :
   *   - cloudPreferred   : envoi via l'API Cloud PRIORITAIRE sur le lien wa.me ;
   *   - autoSendReceipts : envoi automatique du reçu à chaque encaissement.
   * Le tout ne prend effet que si un plan est actif (sinon, tout envoi Cloud
   * est bloqué et le système propose le lien WhatsApp).
   */
  async setSendPreferences(
    tenantId: string,
    prefs: { cloudPreferred?: boolean; autoSendReceipts?: boolean },
  ): Promise<void> {
    const data: any = {};
    if (prefs.cloudPreferred !== undefined) data.cloudPreferred = !!prefs.cloudPreferred;
    if (prefs.autoSendReceipts !== undefined) data.autoSendReceipts = !!prefs.autoSendReceipts;
    if (Object.keys(data).length === 0) return;
    await this.prisma.schoolWhatsappSubscription.upsert({
      where: { tenantId },
      // Pas de plan : les préférences s'appliqueront dès l'activation d'un plan.
      create: {
        tenantId,
        planId: (await this.prisma.whatsappPlan.findFirst({ where: { code: 'depart' } }))?.id ?? '',
        billingCycle: 'MONTHLY',
        status: 'EXPIRED',
        periodStart: new Date(),
        periodEnd: new Date(),
        creditsQuota: 0,
        ...data,
      },
      update: data,
    });
    this.logger.log(`[WHATSAPP] Préférences d'envoi mises à jour pour ${tenantId} : ${JSON.stringify(data)}`);
  }

  /** Bascule du repli e-mail (CDC §4.9). */
  async setEmailFallback(tenantId: string, enabled: boolean): Promise<void> {
    await this.prisma.schoolWhatsappSubscription.upsert({
      where: { tenantId },
      // Pas de plan : le repli e-mail s'appliquera dès l'activation.
      create: {
        tenantId,
        planId: (await this.prisma.whatsappPlan.findFirst({ where: { code: 'depart' } }))?.id ?? '',
        billingCycle: 'MONTHLY',
        status: 'EXPIRED',
        periodStart: new Date(),
        periodEnd: new Date(),
        creditsQuota: 0,
        emailFallback: enabled,
      },
      update: { emailFallback: enabled },
    });
  }

  /* ═══════════════════════════ EXPIRATION ════════════════════════════════ */

  /** Échéance dépassée sans renouvellement → quota à zéro et envois bloqués (CDC §3.5, §16.3). */
  async expireIfNeeded(tenantId: string): Promise<void> {
    try {
      const now = new Date();
      const expired: Array<{ topup_credits: number }> | undefined = await this.prisma.$queryRawUnsafe(
        `UPDATE school_whatsapp_subscriptions
         SET "status" = 'EXPIRED', "credits_quota" = 0, "topup_credits" = 0,
             "credits_reserved" = 0, "blocked_at" = COALESCE("blocked_at", NOW()), "updated_at" = NOW()
         WHERE "tenant_id" = $1 AND "status" IN ('ACTIVE', 'QUOTA_REACHED') AND "period_end" < $2
         RETURNING "topup_credits"`,
        tenantId,
        now,
      );
      if (expired && expired.length > 0) {
        // Les crédits non utilisés de la période expirée sont perdus (CDC §16.3.2).
        await this.appendLedger({
          tenantId,
          type: 'expire',
          credits: 0,
          balanceAfter: 0,
          note: 'Période expirée sans renouvellement : quota à zéro, envois bloqués',
        });
      }
      // Recharge échue (90 jours) → crédits de recharge perdus (CDC §3).
      const topupExpired: Array<{ topup_credits: number }> | undefined = await this.prisma.$queryRawUnsafe(
        `UPDATE school_whatsapp_subscriptions
         SET "topup_credits" = 0, "updated_at" = NOW()
         WHERE "tenant_id" = $1 AND "topup_credits" > 0 AND "topup_expires_at" IS NOT NULL AND "topup_expires_at" < $2
         RETURNING "topup_credits"`,
        tenantId,
        now,
      );
      if (topupExpired && topupExpired.length > 0) {
        await this.appendLedger({
          tenantId,
          type: 'expire',
          credits: topupExpired[0].topup_credits,
          balanceAfter: 0,
          note: `Recharge échue (90 jours) : ${topupExpired[0].topup_credits} crédits perdus`,
        });
      }
    } catch (e: any) {
      this.logger.warn(`expireIfNeeded(${tenantId}) : ${e?.message}`);
    }
  }

  /**
   * Alerte 80 % ou 100 % du quota — e-mail à l'administrateur de l'école,
   * une seule fois par seuil et par période (trace dans le journal, type 'adjust').
   */
  private async sendQuotaAlert(tenantId: string, threshold: 80 | 100, remaining: number): Promise<void> {
    try {
      const note = `alerte-${threshold}`;
      const sub = await this.prisma.schoolWhatsappSubscription.findUnique({
        where: { tenantId },
        include: { plan: true },
      });
      if (!sub) return;
      const alreadySent = await this.prisma.whatsappCreditLedger.findFirst({
        where: {
          tenantId,
          type: 'adjust',
          note: { contains: note },
          createdAt: { gte: sub.periodStart },
        },
        select: { id: true },
      });
      if (alreadySent) return;
      const profile = await this.prisma.tenantIdentityProfile.findFirst({
        where: { tenantId, isActive: true },
        orderBy: { version: 'desc' },
        select: { email: true, schoolName: true },
      });
      const to = profile?.email;
      const schoolName = profile?.schoolName || 'Votre établissement';
      const remainingStr = String(Math.max(0, remaining));
      const subject =
        threshold === 100
          ? `WhatsApp : quota atteint — envois bloqués (${schoolName})`
          : `WhatsApp : 80 % du quota consommé (${schoolName})`;
      const html =
        threshold === 100
          ? `<p>Bonjour,</p><p>Le quota WhatsApp de <b>${schoolName}</b> est atteint. Tous les envoi WhatsApp de votre école sont bloqués jusqu'au renouvellement du plan, à l'achat d'une recharge ou à un changement de plan.</p><p>Connectez-vous à Academia Helm → Paramètres → WhatsApp pour recharger.</p>`
          : `<p>Bonjour,</p><p>Votre école <b>${schoolName}</b> a consommé 80 % de son quota WhatsApp. Il reste environ <b>${remainingStr} crédit(s)</b>. Pensez à recharger avant épuisement.</p>`;
      if (this.emailService && to) {
        await this.emailService.sendEmail({ to, subject, html, fromName: 'Academia Helm' });
      }
      await this.appendLedger({
        tenantId,
        type: 'adjust',
        credits: 0,
        category: 'UTILITY',
        balanceAfter: Math.max(0, remaining),
        note,
      });
    } catch (e: any) {
      this.logger.warn(`sendQuotaAlert(${threshold}%) : ${e?.message}`);
    }
  }

  /* ═══════════════════════════ JOURNAL ═══════════════════════════════════ */

  /**
   * Ajout seul dans le journal (CDC §6.3 : « jamais modifié »).
   * Aucun update/delete du ledger n'existe dans ce service.
   */
  async appendLedger(entry: {
    tenantId: string;
    type: 'grant' | 'topup' | 'reserve' | 'debit' | 'release' | 'adjust' | 'expire';
    credits: number;
    messageId?: string | undefined;
    category?: string | undefined;
    balanceAfter: number;
    note?: string | undefined;
  }): Promise<void> {
    try {
      await this.prisma.whatsappCreditLedger.create({
        data: {
          tenantId: entry.tenantId,
          type: entry.type,
          credits: entry.credits,
          messageId: entry.messageId,
          category: entry.category,
          balanceAfter: entry.balanceAfter,
          note: entry.note,
        },
      });
    } catch (e: any) {
      // Le journal ne doit jamais bloquer un envoi ; on journalise l'erreur.
      this.logger.error(`ledger append failed (${entry.type}, ${entry.credits} cr) : ${e?.message}`);
    }
  }
}
