/**
 * ============================================================================
 * SUBSCRIPTION LIFECYCLE SERVICE
 * ============================================================================
 *
 * Gère le cycle de vie complet des abonnements Academia Helm :
 *
 *   1. Notifications avant expiration (J-7, J-3, J-1) → Email + WhatsApp
 *   2. Expiration silencieuse (Jour 0) → début période de grâce 7 jours
 *   3. Suspension (J+7) → accès lecture seule + bandeau "Abonnement expiré"
 *   4. Notification blocage (J+23) → "Votre compte sera bloqué dans 7 jours"
 *   5. Blocage définitif (J+30 après suspension = J+37) → plus aucun accès
 *   6. Réactivation → paiement 5 000 FCFA → compte réactivé
 *
 * Ce service est appelé par un cron job quotidien (runDailyCheck).
 * ============================================================================
 */

import { Injectable, Logger, BadRequestException } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { ModuleRef } from '@nestjs/core';
import { PrismaService } from '../../database/prisma.service';
import { scheduleBootCatchup } from '../../common/boot-catchup';
import { EmailService } from '../../communication/services/email.service';
import { WhatsAppService } from '../../communication/services/whatsapp.service';
import { StudentCountVerifierService } from './student-count-verifier.service';
import { PricingService } from './pricing.service';
import { TenantSuspensionCache } from '../../common/guards/tenant-suspension-cache';
import {
  TeacherSubscriptionService,
  TEACHER_MONTHLY_FEE,
} from '../../teacher-portal/services/teacher-subscription.service';

@Injectable()
export class SubscriptionLifecycleService {
  private readonly logger = new Logger(SubscriptionLifecycleService.name);

  // Délais (en jours)
  private readonly GRACE_PERIOD_DAYS = 7;        // Après expiration → grâce
  private readonly SUSPENSION_TO_BLOCK_DAYS = 30; // Après suspension → blocage
  private readonly BLOCK_WARNING_DAYS = 7;        // Avant blocage → notification

  // ⭐ Batch 210 — verrou anti-concurrence du rattrapage par tenant
  private readonly catchUpInFlight = new Set<string>();

  constructor(
    private readonly prisma: PrismaService,
    private readonly emailService: EmailService,
    private readonly whatsappService: WhatsAppService,
    private readonly configService: ConfigService,
    private readonly studentCountVerifier: StudentCountVerifierService,
    private readonly pricingService: PricingService,
    private readonly moduleRef: ModuleRef,
    private readonly suspensionCache: TenantSuspensionCache,
  ) {}

  /**
   * ⭐ BATCH 210 — Balayage interne du cycle de vie.
   *
   * Constat de production (2026-12-03) : le cron EXTERNE
   * (/billing/cron/daily-check, Vercel Cron 06:00) ne s'exécute pas — une
   * école expirée depuis le 2026-07-21 était toujours ACTIVE, la période de
   * grâce dépassée n'a jamais produit la suspension et la garantie
   * « lecture seule après grâce » (TenantSuspensionGuard) n'a jamais opéré.
   *
   * Trois dorures désormais — ⭐ STRICT §8 : la 1re est devenue un rattrapage
   *   au BOOT (scheduleBootCatchup, plus aucun @Cron dans l'API) ;
   *   2. le rattrapage paresseux catchUpTenant() sur chaque lecture du statut
   *      (GET /billing/subscription-status) — voir plus bas ;
   *   3. l'endpoint externe historique /billing/cron/daily-check reste
   *      appelable à la main mais n'est plus planifié nulle part.
   *
   * ⭐ AUDIT SOMMEIL STRICT (2026-12-20, docs/NEON-COST-AUDIT.md §8) — ex
   *    @Cron quart-horaire ('0 0,6,12,18 * * *', lui-même ex-EVERY_HOUR) : un
   *    balayage à heure fixe réveille Neon/Railway pour rien et ne s'exécute
   *    de toute façon JAMAIS quand le conteneur dort (Railway scale-to-zero).
   *    Le rattrapage paresseux catchUpTenant() (plus bas) garantit un statut à
   *    jour à chaque lecture ; en complément, un unique run au BOOT du
   *    conteneur (boot = utilisateur ou déploiement) matérialise les
   *    transitions.
   */
  onApplicationBootstrap(): void {
    scheduleBootCatchup(this.logger, 'BillingLifecycleSweep', 10_000, () =>
      this.hourlyLifecycleSweep(),
    );
  }

  async hourlyLifecycleSweep(): Promise<void> {
    try {
      await this.runDailyCheck();
    } catch (err: any) {
      this.logger.error(`Lifecycle sweep failed: ${err.message}`);
    }
  }

  /**
   * ⭐ BATCH 210 — Rattrapage paresseux pour UN tenant.
   *
   * Applique, à la demande, toutes les transitions d'échéance arrivées à terme
   * (expiration → grâce, fin de grâce → suspension, avertissement/blocage).
   * processSubscription n'avance que d'UNE transition par appel : on boucle
   * donc jusqu'à état stable (max 6 itérations) pour matérialiser le statut
   * FINAL en un seul appel — ex. une école expirée depuis 4 mois passe
   * d'ACTIVE directement à SUSPENDED (grâce dépassée depuis longtemps).
   *
   * Appelé par GET /billing/subscription-status/:tenantId (bandeau + page
   * Facturation + Helm Connect) : le statut lu par le frontend ET par la
   * TenantSuspensionGuard est ainsi TOUJOURS à jour, même sans cron.
   * Ne JAMAIS laisser remonter d'erreur (la lecture doit rester robuste).
   */
  async catchUpTenant(tenantId: string): Promise<{ applied: string[] }> {
    if (this.catchUpInFlight.has(tenantId)) {
      return { applied: [] }; // un rattrapage est déjà en cours pour ce tenant
    }
    this.catchUpInFlight.add(tenantId);
    try {
      const sub = await this.prisma.helmSubscription.findUnique({
        where: { tenantId },
        include: {
          tenant: { select: { id: true, name: true, subdomain: true, type: true } },
        },
      });
      if (!sub || !sub.currentPeriodEnd) {
        return { applied: [] };
      }

      const applied: string[] = [];
      for (let i = 0; i < 6; i++) {
        const fresh = await this.prisma.helmSubscription.findUnique({
          where: { tenantId },
          include: {
            tenant: { select: { id: true, name: true, subdomain: true, type: true } },
          },
        });
        if (!fresh) break;
        const result = await this.processSubscription(fresh, new Date());
        if (result.action) {
          applied.push(result.action);
        } else {
          break; // état stable atteint
        }
      }
      if (applied.length > 0) {
        this.logger.log(
          `Rattrapage cycle de vie tenant ${tenantId} (${sub.tenant?.name}) : ${applied.join(' → ')}`,
        );
      }
      return { applied };
    } catch (err: any) {
      this.logger.warn(
        `Rattrapage cycle de vie échoué pour tenant ${tenantId} (non bloquant) : ${err.message}`,
      );
      return { applied: [] };
    } finally {
      this.catchUpInFlight.delete(tenantId);
    }
  }

  /**
   * Vérification quotidienne — appelée par le cron job.
   * Parcourt tous les abonnements et applique les transitions d'état.
   */
  async runDailyCheck(): Promise<void> {
    this.logger.log('🔄 Running daily subscription lifecycle check...');

    const now = new Date();
    let stats = { notified7: 0, notified3: 0, notified1: 0, expired: 0, suspended: 0, blockWarned: 0, blocked: 0 };

    try {
      const subscriptions = await this.prisma.helmSubscription.findMany({
        where: {
          status: { in: ['ACTIVE', 'GRACE_PERIOD', 'SUSPENDED', 'TRIALING'] },
        },
        include: {
          tenant: {
            select: {
              id: true,
              name: true,
              subdomain: true,
              type: true,
            },
          },
        },
      });

      this.logger.log(`Found ${subscriptions.length} active subscriptions to check`);

      for (const sub of subscriptions) {
        try {
          const result = await this.processSubscription(sub, now);
          if (result.action) {
            (stats as any)[result.action] = ((stats as any)[result.action] || 0) + 1;
          }
        } catch (err: any) {
          this.logger.error(`Error processing subscription ${sub.id} (${sub.tenant?.name}): ${err.message}`);
        }
      }

      this.logger.log(`✅ Daily check complete: ${JSON.stringify(stats)}`);
    } catch (err: any) {
      this.logger.error(`Daily check failed: ${err.message}`, err.stack);
    }
  }

  /**
   * Traite un abonnement individuel.
   */
  private async processSubscription(sub: any, now: Date): Promise<{ action: string | null }> {
    const periodEnd = sub.currentPeriodEnd;
    if (!periodEnd) return { action: null };

    // ⭐ BRANCHE ENSEIGNANT (Helm Enseignant — 2 000 FCFA/mois) :
    //    cycle dédié : rappels J-7 puis J-24h AVEC LIEN DE PAIEMENT, grâce de
    //    7 jours (compte actif), puis INACTIVATION — la réactivation se fait
    //    par paiement (page /prof/checkout à la connexion). Pas de blocage
    //    définitif : les données restent conservées, un paiement redémarre le
    //    compteur à tout moment.
    if (String(sub.tenant?.type ?? '') === 'TEACHER') {
      return this.processTeacherSubscription(sub, now);
    }

    // ─── 1. NOTIFICATIONS AVANT EXPIRATION (J-7, J-3, J-1) ───
    if (sub.status === 'ACTIVE' || sub.status === 'TRIALING') {
      const daysUntilExpiry = Math.ceil((periodEnd.getTime() - now.getTime()) / (1000 * 60 * 60 * 24));

      // J-7
      if (daysUntilExpiry <= 7 && daysUntilExpiry > 3 && !sub.notified7DaysBefore) {
        await this.sendExpirationNotification(sub, 7);
        await this.prisma.helmSubscription.update({
          where: { id: sub.id },
          data: { notified7DaysBefore: now },
        });
        return { action: 'notified7' };
      }

      // J-3
      if (daysUntilExpiry <= 3 && daysUntilExpiry > 1 && !sub.notified3DaysBefore) {
        await this.sendExpirationNotification(sub, 3);
        await this.prisma.helmSubscription.update({
          where: { id: sub.id },
          data: { notified3DaysBefore: now },
        });
        return { action: 'notified3' };
      }

      // J-1 (24h)
      if (daysUntilExpiry <= 1 && daysUntilExpiry > 0 && !sub.notified1DayBefore) {
        await this.sendExpirationNotification(sub, 1);
        await this.prisma.helmSubscription.update({
          where: { id: sub.id },
          data: { notified1DayBefore: now },
        });
        return { action: 'notified1' };
      }
    }

    // ─── 2. EXPIRATION SILENCIEUSE (Jour 0) ───
    if ((sub.status === 'ACTIVE' || sub.status === 'TRIALING') && now > periodEnd) {
      const gracePeriodEnd = new Date(periodEnd.getTime() + this.GRACE_PERIOD_DAYS * 24 * 60 * 60 * 1000);
      await this.prisma.helmSubscription.update({
        where: { id: sub.id },
        data: {
          status: 'GRACE_PERIOD',
          expiredAt: now,
          gracePeriodEnd,
        },
      });
      // Mettre à jour le tenant
      await this.prisma.tenant.update({
        where: { id: sub.tenantId },
        data: { subscriptionStatus: 'GRACE_PERIOD' },
      });
      this.logger.log(`Subscription ${sub.id} (${sub.tenant?.name}) expired silently → GRACE_PERIOD until ${gracePeriodEnd}`);
      return { action: 'expired' };
    }

    // ─── 3. SUSPENSION (J+7 — fin de grâce) ───
    if (sub.status === 'GRACE_PERIOD' && sub.gracePeriodEnd && now > sub.gracePeriodEnd) {
      await this.prisma.helmSubscription.update({
        where: { id: sub.id },
        data: {
          status: 'SUSPENDED',
          suspendedAt: now,
        },
      });
      await this.prisma.tenant.update({
        where: { id: sub.tenantId },
        data: { subscriptionStatus: 'SUSPENDED' },
      });
      // Notifier la suspension
      await this.sendSuspendedNotification(sub);
      this.logger.log(`Subscription ${sub.id} (${sub.tenant?.name}) → SUSPENDED`);
      return { action: 'suspended' };
    }

    // ─── 4. NOTIFICATION BLOCAGE (J+23 — 7 jours avant blocage) ───
    if (sub.status === 'SUSPENDED' && sub.suspendedAt && !sub.notifiedBlockWarning) {
      const daysSinceSuspension = Math.ceil((now.getTime() - sub.suspendedAt.getTime()) / (1000 * 60 * 60 * 24));
      const blockDate = new Date(sub.suspendedAt.getTime() + this.SUSPENSION_TO_BLOCK_DAYS * 24 * 60 * 60 * 1000);
      const daysUntilBlock = Math.ceil((blockDate.getTime() - now.getTime()) / (1000 * 60 * 60 * 24));

      if (daysUntilBlock <= this.BLOCK_WARNING_DAYS && !sub.notifiedBlockWarning) {
        await this.sendBlockWarningNotification(sub, daysUntilBlock);
        await this.prisma.helmSubscription.update({
          where: { id: sub.id },
          data: { notifiedBlockWarning: now },
        });
        return { action: 'blockWarned' };
      }
    }

    // ─── 5. BLOCAGE DÉFINITIF (J+37 — 30 jours après suspension) ───
    if (sub.status === 'SUSPENDED' && sub.suspendedAt) {
      const blockDate = new Date(sub.suspendedAt.getTime() + this.SUSPENSION_TO_BLOCK_DAYS * 24 * 60 * 60 * 1000);
      if (now > blockDate) {
        await this.prisma.helmSubscription.update({
          where: { id: sub.id },
          data: {
            status: 'BLOCKED',
            blockedAt: now,
          },
        });
        await this.prisma.tenant.update({
          where: { id: sub.tenantId },
          data: { subscriptionStatus: 'BLOCKED', status: 'suspended' },
        });
        await this.sendBlockedNotification(sub);
        this.logger.log(`Subscription ${sub.id} (${sub.tenant?.name}) → BLOCKED`);
        return { action: 'blocked' };
      }
    }

    return { action: null };
  }

  /**
   * Réactive un abonnement bloqué après paiement des frais de réactivation.
   */
  async reactivateSubscription(tenantId: string): Promise<{ success: boolean; message: string }> {
    const sub = await this.prisma.helmSubscription.findUnique({
      where: { tenantId },
      include: { tenant: { select: { name: true } } },
    });

    if (!sub) {
      return { success: false, message: 'Abonnement introuvable' };
    }

    if (sub.status !== 'BLOCKED') {
      return { success: false, message: 'L\'abonnement n\'est pas bloqué' };
    }

    const now = new Date();
    const newPeriodEnd = new Date(now.getTime() + 30 * 24 * 60 * 60 * 1000); // +30 jours

    await this.prisma.helmSubscription.update({
      where: { id: sub.id },
      data: {
        status: 'ACTIVE',
        currentPeriodStart: now,
        currentPeriodEnd: newPeriodEnd,
        expiredAt: null,
        gracePeriodEnd: null,
        suspendedAt: null,
        blockedAt: null,
        notified7DaysBefore: null,
        notified3DaysBefore: null,
        notified1DayBefore: null,
        notifiedBlockWarning: null,
        lastPaymentDate: now,
        lastPaymentAmount: sub.reactivationFee,
      },
    });

    await this.prisma.tenant.update({
      where: { id: tenantId },
      data: { subscriptionStatus: 'ACTIVE', status: 'active' },
    });

    // ⭐ Batch 211 — lecture seule levée immédiatement après réactivation.
    this.suspensionCache.markActive(tenantId);

    this.logger.log(`Subscription ${sub.id} (${sub.tenant?.name}) reactivated`);

    return { success: true, message: 'Abonnement réactivé avec succès' };
  }

  /**
   * Renouvelle un abonnement (après paiement de l'abonnement mensuel/annuel).
   *
   * ⭐ 2026-12-04 (batch 211) — durée au choix : le back-office peut
   *    renouveler pour N mois / N années (l'école a payé en avance) — le
   *    système fait le calcul de la durée ; le montant reste fourni par
   *    l'appelant (règlement encaissé par la plateforme). Sans durée : le
   *    comportement historique (1 cycle) est conservé. La lecture seule est
   *    levée immédiatement (cache suspension invalidé).
   */
  async renewSubscription(
    tenantId: string,
    amount: number,
    opts?: { months?: number; years?: number },
  ): Promise<{ success: boolean; message: string; newPeriodEnd?: Date; durationMonths?: number }> {
    const sub = await this.prisma.helmSubscription.findUnique({
      where: { tenantId },
    });

    if (!sub) {
      return { success: false, message: 'Abonnement introuvable' };
    }

    const now = new Date();
    // ⭐ Durée : N années + N mois choisis (sinon 1 cycle historique).
    const years = Math.max(0, Math.floor(Number(opts?.years ?? 0) || 0));
    const months = Math.max(0, Math.floor(Number(opts?.months ?? 0) || 0));
    let durationMonths = years * 12 + months;
    if (!durationMonths) {
      durationMonths = sub.billingCycle === 'ANNUAL' ? 12 : 1;
    }
    if (durationMonths < 1 || durationMonths > 120) {
      return { success: false, message: 'Durée de renouvellement invalide (1 mois à 10 ans).' };
    }

    // ⭐ Prolonger depuis l'échéance courante si l'abonnement est encore
    //    actif — payer en avance ne fait perdre aucun mois restant.
    const from =
      sub.currentPeriodEnd && sub.currentPeriodEnd > now && sub.status !== 'SUSPENDED' && sub.status !== 'BLOCKED'
        ? sub.currentPeriodEnd
        : now;
    const newPeriodEnd = new Date(from);
    newPeriodEnd.setMonth(newPeriodEnd.getMonth() + durationMonths);

    await this.prisma.helmSubscription.update({
      where: { id: sub.id },
      data: {
        status: 'ACTIVE',
        currentPeriodStart: now,
        currentPeriodEnd: newPeriodEnd,
        expiredAt: null,
        gracePeriodEnd: null,
        suspendedAt: null,
        blockedAt: null,
        notified7DaysBefore: null,
        notified3DaysBefore: null,
        notified1DayBefore: null,
        notifiedBlockWarning: null,
        lastPaymentDate: now,
        lastPaymentAmount: amount,
      },
    });

    await this.prisma.tenant.update({
      where: { id: tenantId },
      data: { subscriptionStatus: 'ACTIVE', status: 'active' },
    });

    // ⭐ Batch 211 — lecture seule levée immédiatement.
    this.suspensionCache.markActive(tenantId);

    this.logger.log(
      `Subscription ${sub.id} renewed for ${durationMonths} month(s) (until ${newPeriodEnd.toISOString().slice(0, 10)})`,
    );

    return {
      success: true,
      message: 'Abonnement renouvelé avec succès',
      newPeriodEnd,
      durationMonths,
    };
  }

  /**
   * ⭐ 2026-12-04 (batch 211) — État EFFECTIF de l'option bilingue.
   *
   * La vérité opérationnelle du bilingue vit dans settings_bilingual
   * (isEnabled + expiresAt — ex. CSPEB : activé jusqu'au 30/08/2036) ;
   * HelmSubscription.bilingualEnabled n'est que le drapeau de facturation.
   * Toute la facturation/affichage doit s'appuyer sur l'état EFFECTIF :
   * une école dont le bilingue est VALIDE ne doit NI voir « option non
   * activée » sur sa page de règlement, NI payer le supplément bilingue
   * lors d'un renouvellement couvert par la validité en cours.
   */
  async getBilingualEffectiveState(tenantId: string): Promise<{
    active: boolean;
    expiresAt: Date | null;
    /** Le drapeau HelmSubscription (facturation) — informatif. */
    subscriptionFlag: boolean;
  }> {
    const settings = await this.prisma.settingsBilingual.findUnique({
      where: { tenantId },
      select: { isEnabled: true, expiresAt: true, isExpired: true },
    }).catch(() => null);
    const sub = await this.prisma.helmSubscription.findUnique({
      where: { tenantId },
      select: { bilingualEnabled: true },
    }).catch(() => null);

    const now = new Date();
    const valid = !!settings
      && !!settings.isEnabled
      && (!settings.expiresAt || settings.expiresAt > now);
    // État effectif : les réglages priment ; à défaut on regarde le drapeau
    // d'abonnement (écoles sans ligne settings_bilingual).
    const active = settings ? valid : !!sub?.bilingualEnabled;
    return {
      active,
      expiresAt: settings?.expiresAt ?? null,
      subscriptionFlag: !!sub?.bilingualEnabled,
    };
  }

  /**
   * ⭐ 2026-12-04 (batch 211) — DEVIS de renouvellement (calcul partagé).
   *
   * L'école peut avancer et payer pour un nombre de MOIS ou d'ANNÉES de son
   * choix (2, 3, 5 ans…) : le système fait le calcul.
   *   - durée en mois = années×12 + mois (1..120) ;
   *   - montant abonnement = tarif annuel × durée/12 (prorata au mois) pour
   *     les écoles annuelles ; mensualité × durée pour les enseignants ;
   *   - supplément bilingue UNIQUEMENT si l'option est activée ET que sa
   *     validité actuelle n couvre pas la nouvelle période (ex. CSPEB,
   *     bilingue valable jusqu'en 2036 → AUCUN supplément lors d'un
   *     renouvellement 1 an) — « les choses doivent être alignées et
   *     concordantes » ;
   *   - nouvelle échéance = max(aujourd'hui, échéance en cours) + durée
   *     (payer en avance ne fait pas perdre les mois restants).
   */
  async computeRenewalQuote(
    tenantId: string,
    opts?: { months?: number; years?: number },
  ): Promise<{
    durationMonths: number;
    isAnnual: boolean;
    baseAmount: number;
    bilingualFee: number;
    amount: number;
    bilingualActive: boolean;
    bilingualExpiresAt: Date | null;
    bilingualCharged: boolean;
    currentPeriodEnd: Date | null;
    newPeriodEnd: Date;
    planName: string;
    planCode: string;
  }> {
    const sub = await this.prisma.helmSubscription.findUnique({
      where: { tenantId },
      include: { tenant: { select: { name: true } } },
    });
    if (!sub) {
      throw new BadRequestException('Abonnement introuvable.');
    }

    const isAnnual = sub.billingCycle !== 'MONTHLY'; // annuel par défaut (batch 206)
    const planDisplay = await this.pricingService
      .resolvePlanDisplay(String(sub.plan || ''))
      .catch(() => null as any);

    // ── Durée choisie (mois) ──
    const years = Math.max(0, Math.floor(Number(opts?.years ?? 0) || 0));
    const months = Math.max(0, Math.floor(Number(opts?.months ?? 0) || 0));
    let durationMonths = years * 12 + months;
    if (!durationMonths) {
      durationMonths = isAnnual ? 12 : 1; // défaut : 1 an (écoles) / 1 mois (enseignants)
    }
    if (durationMonths < 1 || durationMonths > 120) {
      throw new BadRequestException(
        'Durée de renouvellement invalide : choisissez entre 1 mois et 10 ans.',
      );
    }

    // ── Montant de l'abonnement (grille officielle en priorité) ──
    const baseAmount = isAnnual
      ? Math.round(
          (planDisplay?.yearlyAmount ?? sub.annualAmount ?? 0) * durationMonths / 12,
        )
      : Math.round(
          (sub.monthlyAmount && sub.monthlyAmount > 0 ? sub.monthlyAmount : TEACHER_MONTHLY_FEE)
          * durationMonths,
        );

    // ── Supplément bilingue : seulement si NON couvert par la validité ──
    const bilingual = await this.getBilingualEffectiveState(tenantId);
    const now = new Date();
    const currentPeriodEnd =
      sub.currentPeriodEnd && sub.currentPeriodEnd > now && sub.status !== 'SUSPENDED' && sub.status !== 'BLOCKED'
        ? sub.currentPeriodEnd
        : now;
    const newPeriodEnd = new Date(currentPeriodEnd);
    newPeriodEnd.setMonth(newPeriodEnd.getMonth() + durationMonths);

    let bilingualFee = 0;
    let bilingualCharged = false;
    if (isAnnual && sub.bilingualEnabled && !bilingual.active) {
      // drapeau facturation actif mais option expirée/inactive → à renouveler
      const fee = await this.pricingService.getBilingualYearlyFee().catch(() => 0);
      bilingualFee = Math.round(fee * durationMonths / 12);
      bilingualCharged = bilingualFee > 0;
    } else if (isAnnual && sub.bilingualEnabled && bilingual.active && bilingual.expiresAt) {
      // option active mais sa validité s'arrête AVANT la fin de la nouvelle
      // période → le supplément est dû pour couvrir la suite
      if (bilingual.expiresAt < newPeriodEnd) {
        const fee = await this.pricingService.getBilingualYearlyFee().catch(() => 0);
        bilingualFee = Math.round(fee * durationMonths / 12);
        bilingualCharged = bilingualFee > 0;
      }
    }

    return {
      durationMonths,
      isAnnual,
      baseAmount,
      bilingualFee,
      amount: baseAmount + bilingualFee,
      bilingualActive: bilingual.active,
      bilingualExpiresAt: bilingual.expiresAt,
      bilingualCharged,
      currentPeriodEnd: sub.currentPeriodEnd ?? null,
      newPeriodEnd,
      planName: planDisplay?.name || String(sub.plan || 'votre plan'),
      planCode: planDisplay?.code || String(sub.plan || ''),
    };
  }

  /**
   * Renouvellement « espèces » (validé par OTP côté RenewalOtpService) :
   *   - durée au choix de l'école : N mois ou N années (2, 3, 5 ans…) — le
   *     système fait le calcul (computeRenewalQuote) ;
   *   - montant = grille officielle en priorité, prorata au mois ; enseignants
   *     = mensualité × nombre de mois ;
   *   - supplément bilingue UNIQUEMENT si l'option n'est pas déjà couverte
   *     par sa validité (ex. CSPEB valable jusqu'en 2036 → 0 FCFA) ; quand
   *     il est dû, la validité bilingue est prolongée d'autant ;
   *   - nouveau cycle démarrant à l'échéance en cours si l'abonnement est
   *     encore actif (payer en avance ne perd aucun mois), sinon aujourd'hui ;
   *   - statut ACTIVE + remise à zéro COMPLÈTE des jalons du cycle de vie
   *     (expiration, grâce, suspension, blocage, notifications) — l'application
   *     de l'école est rétablie IMMÉDIATEMENT (cache suspension invalidé) ;
   *   - tenant repositionné (subscriptionStatus ACTIVE, status active).
   *
   * La facture RENEWAL et l'événement de facturation sont créés par l'appelant
   * (RenewalOtpService) à partir des valeurs renvoyées ici.
   */
  async renewFromCash(
    tenantId: string,
    opts?: { months?: number; years?: number },
  ): Promise<{
    success: boolean;
    message: string;
    amount: number;
    baseAmount: number;
    bilingualFee: number;
    durationMonths: number;
    newPeriodEnd: Date;
    planName: string;
    planCode: string;
    isAnnual: boolean;
    bilingualEnabled: boolean;
    bilingualExpiresAt: Date | null;
    promoterEmail: string | null;
  }> {
    const quote = await this.computeRenewalQuote(tenantId, opts);
    const { durationMonths, amount, baseAmount, bilingualFee, newPeriodEnd } = quote;

    const sub = await this.prisma.helmSubscription.findUnique({
      where: { tenantId },
      include: { tenant: { select: { name: true } } },
    });
    if (!sub) {
      throw new BadRequestException('Abonnement introuvable.');
    }

    const now = new Date();
    await this.prisma.helmSubscription.update({
      where: { id: sub.id },
      data: {
        status: 'ACTIVE',
        currentPeriodStart: now,
        currentPeriodEnd: newPeriodEnd,
        expiredAt: null,
        gracePeriodEnd: null,
        suspendedAt: null,
        blockedAt: null,
        notified7DaysBefore: null,
        notified3DaysBefore: null,
        notified1DayBefore: null,
        notifiedBlockWarning: null,
        lastPaymentDate: now,
        lastPaymentAmount: amount,
      },
    });

    await this.prisma.tenant.update({
      where: { id: tenantId },
      data: { subscriptionStatus: 'ACTIVE', status: 'active' },
    });

    // ⭐ Supplément bilingue réglé → prolonger la validité de l'option
    //    d'autant de mois (même référence calendaires que l'abonnement).
    if (bilingualFee > 0) {
      try {
        const settings = await this.prisma.settingsBilingual.findUnique({
          where: { tenantId },
        });
        if (settings) {
          const from = settings.expiresAt && settings.expiresAt > now
            ? settings.expiresAt
            : now;
          const newExpiry = new Date(from);
          newExpiry.setMonth(newExpiry.getMonth() + durationMonths);
          await this.prisma.settingsBilingual.update({
            where: { tenantId },
            data: { expiresAt: newExpiry, isExpired: false },
          });
        }
      } catch (err: any) {
        this.logger.warn(
          `Renouvellement espèces : validité bilingue non prolongée pour ${tenantId} (non bloquant) : ${err?.message}`,
        );
      }
    }

    // ⭐ Batch 211 — lever la lecture seule IMMÉDIATEMENT (sans attendre le
    //    TTL de 30 s du cache de la TenantSuspensionGuard).
    this.suspensionCache.markActive(tenantId);

    const durationLabel =
      durationMonths % 12 === 0
        ? `${durationMonths / 12} an${durationMonths / 12 > 1 ? 's' : ''}`
        : `${durationMonths} mois`;
    this.logger.log(
      `Renouvellement espèces (OTP) tenant ${tenantId} (${sub.tenant?.name}) : ` +
        `${amount.toLocaleString('fr-FR')} FCFA pour ${durationLabel} (abonnement ${baseAmount.toLocaleString('fr-FR')}` +
        `${bilingualFee > 0 ? ` + bilingue ${bilingualFee.toLocaleString('fr-FR')}` : ''}) ` +
        `— nouveau cycle jusqu'au ${newPeriodEnd.toISOString().slice(0, 10)}`,
    );

    return {
      success: true,
      message: 'Abonnement renouvelé avec succès',
      amount,
      baseAmount,
      bilingualFee,
      durationMonths,
      newPeriodEnd,
      planName: quote.planName,
      planCode: quote.planCode,
      isAnnual: quote.isAnnual,
      bilingualEnabled: !!sub.bilingualEnabled,
      bilingualExpiresAt: quote.bilingualExpiresAt,
      promoterEmail: await this.getPromoterEmail(tenantId),
    };
  }

  // ─── ENSEIGNANT (Helm Enseignant — 2 000 FCFA/mois) ───────────────────────

  /**
   * Cycle de vie dédié aux espaces enseignant autonomes (tenant type TEACHER) :
   *
   *   J-7   → email « préparez-vous à renouveler » (même système de
   *           notification que le reste d'Academia Helm) ;
   *   J-1   → second rappel AVEC LIEN/BOUTON de paiement (24 h) ;
   *   J0    → expiration silencieuse → GRÂCE DE 7 JOURS (compte actif) ;
   *   J+7   → SUSPENDED : compte inactif — à la connexion, l'enseignant est
   *           redirigé vers la page de paiement (/prof/checkout) ; un
   *           paiement réactive immédiatement (+30 jours) ;
   *   (∞)   → PAS de blocage définitif : les données sont conservées
   *           indéfiniment, la réactivation reste possible à tout moment.
   */
  private async processTeacherSubscription(sub: any, now: Date): Promise<{ action: string | null }> {
    const periodEnd = sub.currentPeriodEnd;

    // ─── 1. RAPPELS AVANT EXPIRATION (J-7 puis J-24h — spécification) ───
    if (sub.status === 'ACTIVE' || sub.status === 'TRIALING') {
      const daysUntilExpiry = Math.ceil(
        (periodEnd.getTime() - now.getTime()) / (1000 * 60 * 60 * 24),
      );

      // J-7
      if (daysUntilExpiry <= 7 && daysUntilExpiry > 1 && !sub.notified7DaysBefore) {
        await this.sendTeacherReminder(sub, 7);
        await this.prisma.helmSubscription.update({
          where: { id: sub.id },
          data: { notified7DaysBefore: now },
        });
        return { action: 'notified7' };
      }

      // J-1 (24 h) — avec lien/bouton de paiement
      if (daysUntilExpiry <= 1 && daysUntilExpiry > 0 && !sub.notified1DayBefore) {
        await this.sendTeacherReminder(sub, 1);
        await this.prisma.helmSubscription.update({
          where: { id: sub.id },
          data: { notified1DayBefore: now },
        });
        return { action: 'notified1' };
      }
    }

    // ─── 2. EXPIRATION SILENCIEUSE (J0) → grâce de 7 jours ───
    if ((sub.status === 'ACTIVE' || sub.status === 'TRIALING') && now > periodEnd) {
      const gracePeriodEnd = new Date(
        periodEnd.getTime() + this.GRACE_PERIOD_DAYS * 24 * 60 * 60 * 1000,
      );
      await this.prisma.helmSubscription.update({
        where: { id: sub.id },
        data: {
          status: 'GRACE_PERIOD',
          expiredAt: now,
          gracePeriodEnd,
        },
      });
      await this.prisma.tenant.update({
        where: { id: sub.tenantId },
        data: { subscriptionStatus: 'GRACE_PERIOD' },
      });
      this.logger.log(
        `Abonnement enseignant ${sub.id} expiré → grâce jusqu'au ${gracePeriodEnd.toISOString().slice(0, 10)}`,
      );
      return { action: 'expired' };
    }

    // ─── 3. INACTIVATION (J+7 — fin de grâce) ───
    if (sub.status === 'GRACE_PERIOD' && sub.gracePeriodEnd && now > sub.gracePeriodEnd) {
      await this.prisma.helmSubscription.update({
        where: { id: sub.id },
        data: {
          status: 'SUSPENDED',
          suspendedAt: now,
        },
      });
      // ⚆ Le compte devient inactif : la connexion renverra l'enseignant vers
      //    la page de paiement pour réactiver (middleware + layout /prof).
      await this.prisma.tenant.update({
        where: { id: sub.tenantId },
        data: { subscriptionStatus: 'SUSPENDED' },
      });
      await this.sendTeacherSuspendedNotification(sub);
      this.logger.log(`Abonnement enseignant ${sub.id} → SUSPENDED (compte inactif)`);
      return { action: 'suspended' };
    }

    // ⚆ Pas de blocage définitif pour les enseignants : suspension indéfinie
    //    jusqu'au paiement de réactivation (données conservées).

    return { action: null };
  }

  /**
   * Rappel d'expiration enseignant (J-7 / J-24h) — délégué au
   * TeacherSubscriptionService via ModuleRef (résolution lazy : évite la
   * dépendance circulaire BillingModule ↔ TeacherPortalModule, même pattern
   * que EmailService → EmailLogService).
   */
  private async sendTeacherReminder(sub: any, daysLeft: number): Promise<void> {
    try {
      const teacherSvc = this.moduleRef.get(TeacherSubscriptionService, { strict: false });
      // ⭐ Realm enseignant (isolation des identifiants) : l'utilisateur peut
      //    être partagé avec les portails Academia Helm (users.tenantId ≠
      //    tenant enseignant) → résolution via UserTenant OU tenantId.
      const teacher = await this.prisma.user.findFirst({
        where: {
          OR: [{ userTenants: { some: { tenantId: sub.tenantId } } }, { tenantId: sub.tenantId }],
        },
        orderBy: { createdAt: 'asc' },
        select: { email: true, firstName: true, lastName: true },
      });
      if (!teacher?.email) {
        this.logger.warn(`Aucun email enseignant pour le tenant ${sub.tenantId}`);
        return;
      }
      await teacherSvc.sendExpirationReminder({
        tenantId: sub.tenantId,
        teacherEmail: teacher.email,
        teacherName:
          [teacher.firstName, teacher.lastName].filter(Boolean).join(' ') || 'cher enseignant',
        daysLeft,
        currentPeriodEnd: sub.currentPeriodEnd,
        subscriptionId: sub.id,
      });
    } catch (err: any) {
      this.logger.error(`Rappel enseignant J-${daysLeft} échoué : ${err.message}`);
    }
  }

  /** Notification d'inactivation du compte enseignant (fin de grâce J+7). */
  private async sendTeacherSuspendedNotification(sub: any): Promise<void> {
    // ⭐ Realm enseignant : résolution via UserTenant OU tenantId (email
    //    partagé entre Academia Helm et le portail enseignant).
    const teacher = await this.prisma.user.findFirst({
      where: {
        OR: [{ userTenants: { some: { tenantId: sub.tenantId } } }, { tenantId: sub.tenantId }],
      },
      orderBy: { createdAt: 'asc' },
      select: { email: true, firstName: true, lastName: true },
    });
    if (!teacher?.email) return;

    const frontendUrl = (
      this.configService.get<string>('FRONTEND_URL') || 'https://academiahelm.com'
    )
      .trim()
      .replace(/\/$/, '');
    const checkoutUrl = `${frontendUrl}/prof/checkout`;

    const subject = '🔒 Votre compte Helm Enseignant est inactif — réactivez-le';
    const html = `<div style="font-family:Arial,Helvetica,sans-serif;max-width:560px;margin:0 auto;color:#0f172a;">
<p>Bonjour ${teacher.firstName || 'cher enseignant'},</p>
<p>La période de grâce de 7 jours suivant l'expiration de votre abonnement <strong>Helm Enseignant</strong> est arrivée à son terme : votre compte est désormais <strong>inactif</strong>.</p>
<div style="background:#fef2f2;border:1px solid #fecaca;border-radius:12px;padding:16px;margin:20px 0;">
<p style="margin:0;color:#991b1b;"><strong>Vos données sont intégralement conservées</strong> : cahier journal, fiches pédagogiques, évaluations, notes et bulletins. Rien n'est perdu.</p>
</div>
<p>Pour réactiver votre compte, il suffit de régler votre mensualité de <strong>${TEACHER_MONTHLY_FEE.toLocaleString('fr-FR')} FCFA</strong> — un nouveau compteur de 30 jours démarre immédiatement :</p>
<div style="text-align:center;margin:28px 0;">
<a href="${checkoutUrl}" style="display:inline-block;background:#0d9488;color:#ffffff;text-decoration:none;font-weight:bold;padding:14px 32px;border-radius:12px;font-size:16px;">Réactiver mon compte — ${TEACHER_MONTHLY_FEE.toLocaleString('fr-FR')} FCFA / mois</a>
</div>
<p style="text-align:center;font-size:13px;color:#64748b;">Ou copiez ce lien : ${checkoutUrl}</p>
<p>Vous pouvez également réactiver directement à votre prochaine connexion : une page de paiement vous sera proposée automatiquement.</p>
<p>Cordialement,<br/>L'équipe Academia Helm</p>
</div>`;

    try {
      await this.emailService.sendCategorized({
        tenantId: sub.tenantId,
        category: 'FINANCE',
        subCategory: 'suspension_abonnement_enseignant',
        module: 'teacher-portal',
        to: teacher.email,
        subject,
        html,
        text: subject,
        recipientType: 'TEACHER',
        triggeredBy: 'AUTOMATION',
        // ⭐ 2026-12-02 (batch 207) — notification PLATEFORME → enseignant
        // abonné (Helm Enseignant) : Resend — le tenant enseignant n'a de
        // toute façon pas de SMTP d'école configuré.
        platformOrigin: true,
        relatedEntityType: 'HelmSubscription',
        relatedEntityId: sub.id,
      });
    } catch (err: any) {
      this.logger.error(`Email inactivation enseignant échoué : ${err.message}`);
    }
  }

  // ─── NOTIFICATIONS ──────────────────────────────────────────────────────────

  /**
   * Notification d'expiration (J-7 / J-3 / J-1)
   *
   * ⭐ ALIGNÉE SUR LES NOUVEAUX PLANS D'ABONNEMENT (page tarification + contrat
   * d'abonnement de l'onboarding sign-up) :
   *   - nom OFFICIEL du plan (« Helm Performance »…), jamais le code brut ;
   *   - grille tarifaire des 4 plans (contrat Article 3) ;
   *   - règles de renouvellement du contrat (Articles 4 et 5) : seuls les
   *     frais annuels sont dus au renouvellement (activation déjà réglée à la
   *     signature), option bilingue en supplément ;
   *   - lien direct vers la page Facturation (Paramètres → Facturation).
   */
  private async sendExpirationNotification(sub: any, daysLeft: number): Promise<void> {
    const schoolName = sub.tenant?.name || 'votre établissement';

    // ── Résolution du plan courant + grille (source pricing_plans) ──
    const planDisplay = await this.pricingService
      .resolvePlanDisplay(String(sub.plan || ''))
      .catch(() => null);
    const plansGrid = await this.pricingService
      .getActivePlansGrid()
      .catch(() => [] as Awaited<ReturnType<PricingService['getActivePlansGrid']>>);
    const bilingualYearlyFee = sub.bilingualEnabled
      ? await this.pricingService.getBilingualYearlyFee().catch(() => null)
      : null;

    const planName = planDisplay?.name || String(sub.plan || 'votre plan');
    const planCode = planDisplay?.code || String(sub.plan || '');
    const planRange = planDisplay
      ? planDisplay.studentMax == null
        ? `${planDisplay.studentMin} élèves et plus`
        : `${planDisplay.studentMin} à ${planDisplay.studentMax} élèves`
      : null;
    // Frais annuels du plan : prix COURANT de la grille (source de vérité,
    // comme la page tarification) ; repli sur le montant souscrit.
    const planAnnualFee = planDisplay?.yearlyAmount ?? sub.annualAmount ?? null;
    const planActivationFee = planDisplay?.initialFee ?? sub.setupFee ?? null;
    const renewalFee =
      planAnnualFee != null
        ? planAnnualFee + (bilingualYearlyFee ?? 0)
        : null;

    // Lien de renouvellement : page Facturation réelle de l'application
    const frontendUrl = (this.configService.get<string>('FRONTEND_URL') || 'https://app.academiahelm.com').trim().replace(/\/$/, '');
    const renewalUrl = `${frontendUrl}/app/settings/billing`;

    // ── Email riche (template partagé, conforme contrat) ──
    const emailContent = this.emailService.formatBillingReminderEmail({
      schoolName,
      planName,
      planCode,
      planRange,
      planAnnualFee,
      planActivationFee,
      bilingualEnabled: !!sub.bilingualEnabled,
      bilingualYearlyFee,
      renewalFee,
      daysRemaining: daysLeft,
      status: sub.status === 'TRIALING' ? 'TRIAL_ACTIVE' : sub.status,
      renewalUrl,
      plansGrid,
    });

    try {
      const promoterEmail = await this.getPromoterEmail(sub.tenantId);
      if (promoterEmail) {
        await this.emailService.sendCategorized({
          tenantId: sub.tenantId,
          category: 'FINANCE',
          subCategory: 'rappel_expiration_abonnement',
          module: 'billing',
          to: promoterEmail,
          subject: emailContent.subject,
          html: emailContent.html,
          text: emailContent.text,
          recipientType: 'STAFF',
          triggeredBy: 'AUTOMATION',
          // ⭐ 2026-12-02 (batch 207) — notification PLATEFORME → école
          // tenante : Resend, pas le SMTP de l'école.
          platformOrigin: true,
          relatedEntityType: 'HelmSubscription',
          relatedEntityId: sub.id,
        });
        this.logger.log(`Email expiration J-${daysLeft} sent to ${promoterEmail} (plan: ${planName})`);
      }
    } catch (err: any) {
      this.logger.error(`Email notification failed: ${err.message}`);
    }

    // ── WhatsApp (aligné : plan + montant des frais annuels) ──
    try {
      const promoterPhone = await this.getPromoterPhone(sub.tenantId);
      if (promoterPhone) {
        const feeText = renewalFee != null
          ? `Frais annuels à régler : ${renewalFee.toLocaleString('fr-FR').replace(/\u202f|\u00a0/g, ' ')} FCFA`
          : '';
        await this.whatsappService.sendWhatsApp({
          to: promoterPhone,
          message: `🎓 Academia Helm\n\nBonjour,\nVotre ${sub.status === 'TRIALING' ? 'période d\'essai' : 'abonnement'} pour ${schoolName} expire dans ${daysLeft} jour${daysLeft > 1 ? 's' : ''}.\n\nPlan actuel : ${planName}${planRange ? ` (${planRange})` : ''}\n${feeText}\n\nAu renouvellement, seuls les frais annuels sont dus (activation déjà réglée à la signature).\n\nRenouvelez ici : ${renewalUrl}`,
        });
        this.logger.log(`WhatsApp expiration J-${daysLeft} sent to ${promoterPhone}`);
      }
    } catch (err: any) {
      this.logger.error(`WhatsApp notification failed: ${err.message}`);
    }
  }

  private async sendSuspendedNotification(sub: any): Promise<void> {
    const schoolName = sub.tenant?.name || 'votre établissement';
    const subject = `⚠️ Abonnement suspendu — ${schoolName}`;
    const message = `Bonjour,\n\nVotre abonnement Academia Helm pour ${schoolName} a été suspendu. Vous avez désormais accès en lecture seule à vos données.\n\nPour réactiver votre abonnement, veuillez effectuer le paiement de votre abonnement mensuel ou annuel.\n\nVotre compte sera bloqué définitivement dans 30 jours si vous ne renouvelez pas.\n\nCordialement,\nL'équipe Academia Helm`;

    try {
      const promoterEmail = await this.getPromoterEmail(sub.tenantId);
      if (promoterEmail) {
        await this.emailService.sendEmail({
          to: promoterEmail,
          subject,
          html: `<p>Bonjour,</p><p>Votre abonnement Academia Helm pour <strong>${schoolName}</strong> a été <strong>suspendu</strong>. Vous avez désormais accès en lecture seule à vos données.</p><p>Pour réactiver votre abonnement, veuillez effectuer le paiement de votre abonnement mensuel ou annuel.</p><div style="background:#fef3c7;border:1px solid #fcd34d;border-radius:8px;padding:12px;margin:16px 0;"><p style="margin:0;color:#92400e;"><strong>⚠️ Important :</strong> Votre compte sera bloqué définitivement dans 30 jours si vous ne renouvelez pas.</p></div><p>Cordialement,<br>L'équipe Academia Helm</p>`,
          fromName: 'Academia Helm',
        });
      }
    } catch (err: any) {
      this.logger.error(`Email suspended notification failed: ${err.message}`);
    }

    try {
      const promoterPhone = await this.getPromoterPhone(sub.tenantId);
      if (promoterPhone) {
        await this.whatsappService.sendWhatsApp({
          to: promoterPhone,
          message: `⚠️ Academia Helm\n\nBonjour,\nVotre abonnement pour ${schoolName} a été SUSPENDU.\n\nVous êtes en mode lecture seule.\n\nRenouvelez maintenant pour réactiver l'accès complet.\nVotre compte sera bloqué dans 30 jours sans renouvellement.\n\nConnectez-vous: https://academiahelm.com/login`,
        });
      }
    } catch (err: any) {
      this.logger.error(`WhatsApp suspended notification failed: ${err.message}`);
    }
  }

  private async sendBlockWarningNotification(sub: any, daysLeft: number): Promise<void> {
    const schoolName = sub.tenant?.name || 'votre établissement';
    const subject = `🔒 Blocage imminent — ${schoolName}`;

    try {
      const promoterEmail = await this.getPromoterEmail(sub.tenantId);
      if (promoterEmail) {
        await this.emailService.sendEmail({
          to: promoterEmail,
          subject,
          html: `<p>Bonjour,</p><p>Votre compte Academia Helm pour <strong>${schoolName}</strong> sera <strong>bloqué définitivement dans ${daysLeft} jour${daysLeft > 1 ? 's' : ''}</strong>.</p><div style="background:#fee2e2;border:1px solid #fca5a5;border-radius:8px;padding:12px;margin:16px 0;"><p style="margin:0;color:#991b1b;"><strong>🔒 Après blocage :</strong> Vous ne pourrez plus accéder à votre compte. Pour le réactiver, des frais de 5 000 FCFA seront appliqués. Vos données seront préservées.</p></div><p>Renouvelez maintenant pour éviter le blocage.</p><p>Cordialement,<br>L'équipe Academia Helm</p>`,
          fromName: 'Academia Helm',
        });
      }
    } catch (err: any) {
      this.logger.error(`Email block warning failed: ${err.message}`);
    }

    try {
      const promoterPhone = await this.getPromoterPhone(sub.tenantId);
      if (promoterPhone) {
        await this.whatsappService.sendWhatsApp({
          to: promoterPhone,
          message: `🔒 Academia Helm\n\nATTENTION\n\nVotre compte pour ${schoolName} sera BLOQUÉ dans ${daysLeft} jour${daysLeft > 1 ? 's' : ''}.\n\nAprès blocage: frais de réactivation de 5000 FCFA.\nVos données seront préservées.\n\nRenouvelez URGENT: https://academiahelm.com/login`,
        });
      }
    } catch (err: any) {
      this.logger.error(`WhatsApp block warning failed: ${err.message}`);
    }
  }

  private async sendBlockedNotification(sub: any): Promise<void> {
    const schoolName = sub.tenant?.name || 'votre établissement';
    const subject = `🔒 Compte bloqué — ${schoolName}`;

    try {
      const promoterEmail = await this.getPromoterEmail(sub.tenantId);
      if (promoterEmail) {
        await this.emailService.sendEmail({
          to: promoterEmail,
          subject,
          html: `<p>Bonjour,</p><p>Votre compte Academia Helm pour <strong>${schoolName}</strong> a été <strong>bloqué</strong>.</p><p>Pour réactiver votre compte, des frais de <strong>5 000 FCFA</strong> sont applicables. Vos données sont préservées et seront à nouveau accessibles après réactivation.</p><p>Pour réactiver, connectez-vous à votre compte et suivez les instructions.</p><p>Cordialement,<br>L'équipe Academia Helm</p>`,
          fromName: 'Academia Helm',
        });
      }
    } catch (err: any) {
      this.logger.error(`Email blocked notification failed: ${err.message}`);
    }
  }

  // ─── HELPERS ────────────────────────────────────────────────────────────────

  private async getPromoterEmail(tenantId: string): Promise<string | null> {
    try {
      const user = await this.prisma.user.findFirst({
        where: {
          tenantId,
          role: { in: ['PROMOTER', 'SCHOOL_OWNER', 'SUPER_DIRECTOR'] },
        },
        select: { email: true },
      });
      return user?.email || null;
    } catch {
      return null;
    }
  }

  private async getPromoterPhone(tenantId: string): Promise<string | null> {
    try {
      // D'abord chercher dans Staff (qui a le numéro de téléphone)
      const staff = await this.prisma.staff.findFirst({
        where: { tenantId, role: { in: ['PROMOTER', 'SUPER_DIRECTOR', 'DIRECTOR'] } },
        select: { phone: true },
      });
      if (staff?.phone) {
        // Normaliser le numéro (enlever espaces, ajouter + si manquant)
        let phone = staff.phone.replace(/[\s\-()]/g, '');
        if (!phone.startsWith('+')) phone = '+' + phone;
        return phone;
      }

      // Fallback: chercher dans User
      const user = await this.prisma.user.findFirst({
        where: {
          tenantId,
          role: { in: ['PROMOTER', 'SCHOOL_OWNER', 'SUPER_DIRECTOR'] },
        },
        select: { phone: true },
      });
      if (user?.phone) {
        let phone = user.phone.replace(/[\s\-()]/g, '');
        if (!phone.startsWith('+')) phone = '+' + phone;
        return phone;
      }
      return null;
    } catch {
      return null;
    }
  }
}
