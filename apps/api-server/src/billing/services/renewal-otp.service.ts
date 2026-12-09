/**
 * ============================================================================
 * RENEWAL OTP SERVICE — RÉABONNEMENT EN ESPÈCES VALIDÉ PAR OTP
 * ============================================================================
 *
 * ⭐ 2026-12-03 (batch 210) — demande du promoteur :
 *    « Après avoir épuisé la période de grâce, l'application pour cette école
 *    tenante devait être bloquée. Ça doit rester seulement en lecture seule
 *    jusqu'à ce que la personne puisse souscrire à nouveau. Par rapport à la
 *    souscription, ça peut être manuel ou la personne a payé en espèces : quand
 *    elle clique qu'elle a payé en espèces, un code OTP sera envoyé à Academia
 *    Helm même et c'est Academia Helm qui va lui renvoyer ce code OTP pour
 *    qu'elle puisse le saisir. Ce code OTP peut rester valable jusqu'à 3 jours.
 *    Exactement comme on l'a fait dans le module paramètres (activation
 *    bilingue / groupes d'écoles). »
 *
 * Mécanique (clone assumé de l'OTP bilingue — bilingual-settings.service) :
 *   1. L'école (lecture seule) clique « J'ai payé en espèces » sur la page
 *      Facturation (/app/settings/billing) ou /reactivate.
 *   2. POST /billing/renewal-otp/request/:tenantId → un code à 6 chiffres est
 *      généré, son HASH SHA-256 est stocké (jamais en clair), validité 3 JOURS.
 *   3. Le code est envoyé PAR EMAIL à Academia Helm (Resend — la messagerie de
 *      la plateforme, pas le SMTP de l'école) avec le nom de l'école, son plan
 *      et le montant dû. Academia Helm vérifie l'encaissement en espèces puis
 *      communique le code à l'école (téléphone / WhatsApp / email).
 *   4. L'école saisit le code → POST /billing/renew-cash/:tenantId →
 *      vérification (hash + expiration + 5 tentatives max) → renouvellement
 *      complet de l'abonnement (statut ACTIVE, nouveau cycle, facture
 *      RENEWAL « espèces », événement de facturation) → l'application est
 *      rétablie immédiatement.
 *
 * Stockage : table subscription_renewal_otps (créée par le ensure idempotent
 * de main.ts — pattern tenant_website_sections ; accès $queryRaw/$executeRaw,
 * pas de régénération du client Prisma nécessaire).
 * ============================================================================
 */

import { Injectable, BadRequestException, Logger } from '@nestjs/common';
import * as crypto from 'crypto';
import { PrismaService } from '../../database/prisma.service';
import { EmailService } from '../../communication/services/email.service';
import { PricingService } from './pricing.service';
import { InvoiceService } from './invoice.service';
import { SubscriptionLifecycleService } from './subscription-lifecycle.service';
import { TEACHER_MONTHLY_FEE } from '../../teacher-portal/services/teacher-subscription.service';

/** Destinataire du code OTP côté Academia Helm (même canal que l'OTP bilingue). */
const RENEWAL_OTP_RECIPIENT_EMAIL =
  process.env.RENEWAL_OTP_RECIPIENT_EMAIL || 's.akpovitohou@gmail.com';
/** Validité du code : 3 jours (relais humain après vérification des espèces). */
const RENEWAL_OTP_VALIDITY_DAYS = 3;
/** Nombre maximal de tentatives avant de devoir redemander un code. */
const RENEWAL_OTP_MAX_ATTEMPTS = 5;
/** Délai minimum entre deux demandes de code pour un même tenant. */
const RENEWAL_OTP_MIN_REQUEST_INTERVAL_MS = 60_000;

interface RenewalOtpRow {
  id: string;
  tenant_id: string;
  code_hash: string;
  expires_at: Date;
  attempts: number;
  requested_by: string | null;
  requested_at: Date;
  /** ⭐ batch 211 — durée choisie (mois) et montant correspondant. */
  duration_months: number | null;
  amount_due: number | null;
}

@Injectable()
export class RenewalOtpService {
  private readonly logger = new Logger(RenewalOtpService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly emailService: EmailService,
    private readonly pricingService: PricingService,
    private readonly invoiceService: InvoiceService,
    private readonly lifecycleService: SubscriptionLifecycleService,
  ) {}

  // ─────────────────────────────────────────────────────────────────────────
  // ÉTAT (pour le frontend)
  // ─────────────────────────────────────────────────────────────────────────

  /**
   * GET /billing/renewal-otp/status/:tenantId
   * Statut de la demande OTP en cours (aucun secret : ni hash ni code).
   */
  async getStatus(tenantId: string): Promise<{
    pending: boolean;
    expiresAt: string | null;
    attempts: number;
    requestedAt: string | null;
    maxAttempts: number;
    validityDays: number;
    durationMonths: number | null;
    amountDue: number | null;
  }> {
    const row = await this.getRow(tenantId);
    const now = new Date();
    const pending = !!row && row.expires_at > now;
    return {
      pending,
      expiresAt: row ? row.expires_at.toISOString() : null,
      attempts: row ? row.attempts : 0,
      requestedAt: row ? row.requested_at.toISOString() : null,
      maxAttempts: RENEWAL_OTP_MAX_ATTEMPTS,
      validityDays: RENEWAL_OTP_VALIDITY_DAYS,
      durationMonths: row?.duration_months ?? null,
      amountDue: row?.amount_due ?? null,
    };
  }

  // ─────────────────────────────────────────────────────────────────────────
  // DEMANDE DE CODE
  // ─────────────────────────────────────────────────────────────────────────

  /**
   * POST /billing/renewal-otp/request/:tenantId
   *
   * ⭐ Batch 211 — l'école choisit sa durée de renouvellement : N mois ou
   * N années (2, 3, 5 ans…) — le système fait le calcul (devis partagé
   * computeRenewalQuote : prorata du tarif annuel, supplément bilingue
   * UNIQUEMENT si la validité bilingue ne couvre pas la nouvelle période).
   * La durée et le montant sont stockés avec la demande : le code validé
   * renouvelle exactement pour ce qui a été annoncé à Academia Helm.
   *
   * Génère un code à 6 chiffres, le hash en base (jamais en clair), et
   * l'envoie à Academia Helm par la messagerie de la plateforme (Resend).
   */
  async requestRenewalOtp(
    tenantId: string,
    opts?: { months?: number; years?: number },
  ): Promise<{
    sent: boolean;
    expiresAt: string;
    message: string;
    durationMonths: number;
    amountDue: number;
    baseAmount: number;
    bilingualFee: number;
    newPeriodEnd: string;
  }> {
    const sub = await this.prisma.helmSubscription.findUnique({
      where: { tenantId },
      include: { tenant: { select: { name: true, type: true } } },
    });
    if (!sub) {
      throw new BadRequestException('Aucun abonnement trouvé pour cette école.');
    }

    // Anti-spam : minimum 60 s entre deux demandes pour un même tenant.
    const existing = await this.getRow(tenantId);
    if (existing) {
      const since = Date.now() - existing.requested_at.getTime();
      if (since < RENEWAL_OTP_MIN_REQUEST_INTERVAL_MS) {
        const wait = Math.ceil((RENEWAL_OTP_MIN_REQUEST_INTERVAL_MS - since) / 1000);
        throw new BadRequestException(
          `Un code vient d'être demandé. Merci de patienter ${wait} seconde(s) avant d'en redemander un.`,
        );
      }
    }

    // ── Devis officiel pour la durée choisie (montant + dates + bilingue) ──
    const quote = await this.lifecycleService.computeRenewalQuote(tenantId, opts);
    const {
      durationMonths, amount: amountDue, baseAmount, bilingualFee, newPeriodEnd,
      isAnnual, bilingualActive, bilingualExpiresAt, planName,
    } = quote;
    const schoolName = sub.tenant?.name || 'École non identifiée';
    const durationLabel =
      durationMonths % 12 === 0
        ? `${durationMonths / 12} an${durationMonths / 12 > 1 ? 's' : ''}`
        : `${durationMonths} mois`;

    // ── Génération + stockage (hash + durée + montant) ──
    const code = Math.floor(100000 + Math.random() * 900000).toString();
    const codeHash = this.hashCode(code);
    const expiresAt = new Date(Date.now() + RENEWAL_OTP_VALIDITY_DAYS * 24 * 60 * 60 * 1000);
    const id = crypto.randomUUID();
    const attempts = 0;

    await this.prisma.$executeRaw`
      INSERT INTO subscription_renewal_otps (id, tenant_id, code_hash, expires_at, attempts, requested_at, duration_months, amount_due)
      VALUES (${id}, ${tenantId}, ${codeHash}, ${expiresAt}, ${attempts}, now(), ${durationMonths}, ${amountDue})
      ON CONFLICT (tenant_id) DO UPDATE SET
        code_hash = EXCLUDED.code_hash,
        expires_at = EXCLUDED.expires_at,
        attempts = 0,
        requested_at = now(),
        duration_months = EXCLUDED.duration_months,
        amount_due = EXCLUDED.amount_due,
        updated_at = now()
    `;
    // (la table et ses colonnes duration_months/amount_due sont créées par le
    //  ensure idempotent de main.ts au boot API — batch 211)

    // ── Email à Academia Helm (messagerie plateforme — Resend) ──
    const subject = `[Academia Helm] Code OTP de renouvellement — ${schoolName}`;
    const html = `
<div style="font-family: Arial, sans-serif; max-width: 560px; margin: 0 auto; padding: 24px;">
  <h2 style="color: #1e3a8a; margin-top: 0;">Demande de renouvellement en espèces</h2>
  <p>Une école déclare avoir <strong>payé son renouvellement en espèces</strong> et demande l'activation de son abonnement Academia Helm.</p>
  <table style="border-collapse: collapse; margin: 16px 0;">
    <tr><td style="padding: 4px 12px 4px 0; color: #6b7280;">École</td><td style="padding: 4px 0;"><strong>${schoolName}</strong></td></tr>
    <tr><td style="padding: 4px 12px 4px 0; color: #6b7280;">Plan</td><td style="padding: 4px 0;"><strong>${planName}</strong> (${isAnnual ? 'annuel' : 'mensuel'})</td></tr>
    <tr><td style="padding: 4px 12px 4px 0; color: #6b7280;">Durée choisie</td><td style="padding: 4px 0;"><strong>${durationLabel}</strong> — jusqu'au ${newPeriodEnd.toISOString().slice(0, 10)}</td></tr>
    <tr><td style="padding: 4px 12px 4px 0; color: #6b7280;">Montant dû</td><td style="padding: 4px 0;"><strong>${amountDue.toLocaleString('fr-FR')} FCFA</strong>${bilingualFee > 0 ? ` (dont supplément bilingue ${bilingualFee.toLocaleString('fr-FR')} FCFA)` : ''}</td></tr>
    ${bilingualActive ? `<tr><td style="padding: 4px 12px 4px 0; color: #6b7280;">Option bilingue</td><td style="padding: 4px 0;">déjà valide${bilingualExpiresAt ? ` jusqu'au ${bilingualExpiresAt.toISOString().slice(0, 10)}` : ''} — aucun supplément facturé</td></tr>` : ''}
    <tr><td style="padding: 4px 12px 4px 0; color: #6b7280;">Tenant</td><td style="padding: 4px 0;">${tenantId}</td></tr>
    <tr><td style="padding: 4px 12px 4px 0; color: #6b7280;">Statut actuel</td><td style="padding: 4px 0;">${sub.status}</td></tr>
  </table>
  <p>Code OTP à communiquer à l'école <strong>après vérification de l'encaissement en espèces</strong> :</p>
  <div style="text-align: center; margin: 24px 0;">
    <span style="display: inline-block; font-size: 32px; font-weight: bold; letter-spacing: 6px; color: #1e3a8a; background: #eff6ff; padding: 12px 24px; border-radius: 12px;">${code}</span>
  </div>
  <p style="color: #6b7280; font-size: 13px;">
    Ce code est valable <strong>${RENEWAL_OTP_VALIDITY_DAYS} jours</strong> et permet à l'école de finaliser
    seule son renouvellement (page Facturation ou /reactivate). Il ne peut être utilisé qu'une fois ;
    5 tentatives de saisie maximum avant blocage de la demande.
  </p>
  <hr style="margin: 24px 0; border: none; border-top: 1px solid #e5e7eb;">
  <p style="color: #9ca3af; font-size: 12px;">Academia Helm — notification automatique (renouvellement en espèces)</p>
</div>`;
    const text =
      `Demande de renouvellement en espèces — École : ${schoolName} (Tenant: ${tenantId}). ` +
      `Plan : ${planName} — durée : ${durationLabel} — montant dû : ${amountDue.toLocaleString('fr-FR')} FCFA. ` +
      `Code OTP à communiquer après vérification du paiement : ${code}. Valable ${RENEWAL_OTP_VALIDITY_DAYS} jours.`;

    try {
      await this.emailService.sendEmail({
        to: RENEWAL_OTP_RECIPIENT_EMAIL,
        subject,
        html,
        text,
        fromName: 'Academia Helm — Renouvellements',
      });
      this.logger.log(
        `[Renewal OTP] Code envoyé à Academia Helm (${RENEWAL_OTP_RECIPIENT_EMAIL}) pour ${schoolName} — ` +
          `${durationLabel}, ${amountDue.toLocaleString('fr-FR')} FCFA, valable jusqu'au ${expiresAt.toISOString()}`,
      );
    } catch (err: any) {
      this.logger.error(`[Renewal OTP] Échec de l'envoi du mail : ${err.message}`, err.stack);
      throw new BadRequestException(
        `Impossible d'envoyer le code OTP à Academia Helm. Veuillez réessayer dans un instant. Détail : ${err.message}`,
      );
    }

    return {
      sent: true,
      expiresAt: expiresAt.toISOString(),
      message:
        `Code OTP envoyé à Academia Helm pour un renouvellement de ${durationLabel} ` +
        `(${amountDue.toLocaleString('fr-FR')} FCFA). Après vérification de votre paiement en espèces, ` +
        `Academia Helm vous communiquera ce code (il reste valable ${RENEWAL_OTP_VALIDITY_DAYS} jours).`,
      durationMonths,
      amountDue,
      baseAmount,
      bilingualFee,
      newPeriodEnd: newPeriodEnd.toISOString(),
    };
  }

  // ─────────────────────────────────────────────────────────────────────────
  // CONFIRMATION (saisie du code → renouvellement)
  // ─────────────────────────────────────────────────────────────────────────

  /**
   * POST /billing/renew-cash/:tenantId  { otpCode, months?, years? }
   *
   * Vérifie le code (hash + expiration + tentatives) puis déclenche le
   * renouvellement complet : abonnement ACTIVE sur un nouveau cycle DE LA
   * DURÉE CHOISIE à la demande du code (batch 211 — repli : durée passée au
   * body, sinon 1 an/1 mois), facture RENEWAL « espèces », événement de
   * facturation, effacement du code. La lecture seule est levée
   * immédiatement (cache suspension invalidé dans renewFromCash).
   */
  async confirmRenewalWithOtp(
    tenantId: string,
    otpCode: string,
    durationOverride?: { months?: number; years?: number },
  ): Promise<{
    success: boolean;
    message: string;
    newPeriodEnd?: string;
    durationMonths?: number;
    amount?: number;
    baseAmount?: number;
    bilingualFee?: number;
    invoiceNumber?: string | null;
  }> {
    const code = String(otpCode || '').trim();
    if (!/^\d{6}$/.test(code)) {
      throw new BadRequestException('Le code OTP doit contenir 6 chiffres.');
    }

    const row = await this.getRow(tenantId);
    if (!row) {
      throw new BadRequestException(
        'Aucun code OTP en cours. Cliquez sur « J’ai payé en espèces » pour en demander un.',
      );
    }
    const now = new Date();
    if (row.expires_at <= now) {
      throw new BadRequestException(
        'Code OTP expiré. Demandez un nouveau code (bouton « J’ai payé en espèces »).',
      );
    }
    if (row.attempts >= RENEWAL_OTP_MAX_ATTEMPTS) {
      throw new BadRequestException(
        'Trop de tentatives incorrectes. Demandez un nouveau code (bouton « J’ai payé en espèces »).',
      );
    }

    const hashedInput = this.hashCode(code);
    if (hashedInput !== row.code_hash) {
      await this.prisma.$executeRaw`
        UPDATE subscription_renewal_otps
        SET attempts = attempts + 1, updated_at = now()
        WHERE tenant_id = ${tenantId}
      `;
      const left = RENEWAL_OTP_MAX_ATTEMPTS - (row.attempts + 1);
      throw new BadRequestException(
        left > 0
          ? `Code OTP incorrect. Il vous reste ${left} tentative(s).`
          : 'Code OTP incorrect. Trop de tentatives — demandez un nouveau code.',
      );
    }

    // ── Code valide → renouvellement complet du cycle d'abonnement ──
    //    ⭐ Batch 211 : durée stockée à la demande du code (ce qui a été
    //    annoncé à Academia Helm dans l'email) ; repli sur la durée du body.
    const storedDuration = row.duration_months && row.duration_months > 0
      ? { months: row.duration_months }
      : (durationOverride && ((durationOverride.months ?? 0) > 0 || (durationOverride.years ?? 0) > 0)
          ? durationOverride
          : undefined);
    const renewal = await this.lifecycleService.renewFromCash(tenantId, storedDuration);
    if (!renewal.success) {
      throw new BadRequestException(renewal.message || 'Renouvellement impossible.');
    }

    // ── Facture RENEWAL « espèces » + événement de facturation (best-effort) ──
    let invoiceNumber: string | null = null;
    try {
      const invoice = await this.invoiceService.createAndSendInvoice({
        tenantId,
        amount: renewal.amount,
        customerEmail: renewal.promoterEmail || RENEWAL_OTP_RECIPIENT_EMAIL,
        customerName: undefined,
        description: `Renouvellement d'abonnement ${renewal.planName} — paiement en espèces validé par code OTP (code communiqué par Academia Helm)`,
        type: 'RENEWAL',
        paymentMethod: 'MANUAL',
        paymentOperator: 'ESPÈCES',
        paymentReference: `OTP-${row.id.slice(0, 8).toUpperCase()}`,
        plan: String(renewal.planCode || ''),
        billingCycle: renewal.isAnnual ? 'YEARLY' : 'MONTHLY',
        bilingualEnabled: renewal.bilingualEnabled,
      } as any);
      invoiceNumber = invoice?.invoiceNumber ?? null;
    } catch (invErr: any) {
      this.logger.error(`[Renewal OTP] Facture RENEWAL échouée (non bloquant) : ${invErr.message}`);
    }

    try {
      await this.prisma.billingEvent.create({
        data: {
          tenantId,
          type: 'MANUAL_PAYMENT',
          amount: renewal.amount,
          channel: 'CASH',
          reference: `OTP-${row.id.slice(0, 8).toUpperCase()}`,
        },
      });
    } catch (evtErr: any) {
      this.logger.warn(`[Renewal OTP] BillingEvent non journalisé : ${evtErr.message}`);
    }

    // ── Consommer le code (une seule utilisation) ──
    await this.prisma.$executeRaw`
      DELETE FROM subscription_renewal_otps WHERE tenant_id = ${tenantId}
    `;

    this.logger.log(
      `[Renewal OTP] Renouvellement espèces VALIDÉ pour tenant ${tenantId} — ` +
        `${renewal.amount.toLocaleString('fr-FR')} FCFA pour ${renewal.durationMonths} mois, ` +
        `nouveau cycle jusqu'au ${renewal.newPeriodEnd.toISOString()}` +
        (invoiceNumber ? ` — facture ${invoiceNumber}` : ''),
    );

    const durationLabel =
      renewal.durationMonths % 12 === 0
        ? `${renewal.durationMonths / 12} an${renewal.durationMonths / 12 > 1 ? 's' : ''}`
        : `${renewal.durationMonths} mois`;

    return {
      success: true,
      message:
        `Paiement en espèces validé. Votre abonnement est renouvelé pour ${durationLabel} ` +
        `(jusqu'au ${renewal.newPeriodEnd.toLocaleDateString('fr-FR')}) et votre application est rétablie.`,
      newPeriodEnd: renewal.newPeriodEnd.toISOString(),
      durationMonths: renewal.durationMonths,
      amount: renewal.amount,
      baseAmount: renewal.baseAmount,
      bilingualFee: renewal.bilingualFee,
      invoiceNumber,
    };
  }

  // ─────────────────────────────────────────────────────────────────────────
  // HELPERS
  // ─────────────────────────────────────────────────────────────────────────

  private async getRow(tenantId: string): Promise<RenewalOtpRow | null> {
    const rows = await this.prisma.$queryRaw<RenewalOtpRow[]>`
      SELECT id, tenant_id, code_hash, expires_at, attempts, requested_by, requested_at, duration_months, amount_due
      FROM subscription_renewal_otps
      WHERE tenant_id = ${tenantId}
      LIMIT 1
    `;
    return rows && rows.length > 0 ? rows[0] : null;
  }

  /** Hash SHA-256 du code — jamais stocké en clair (même convention que l'OTP bilingue). */
  private hashCode(code: string): string {
    return crypto.createHash('sha256').update(code).digest('hex');
  }
}
