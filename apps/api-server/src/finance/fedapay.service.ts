/**
 * ============================================================================
 * FEDAPAY SERVICE — Intégration Fedapay Checkout + Webhook
 * ============================================================================
 *
 * Fedapay utilise un checkout côté client (JavaScript) avec la clé publique.
 * Le backend gère :
 *   - La vérification du statut d'une transaction
 *   - Le webhook de confirmation
 *
 * API Fedapay (https://docs-v1.fedapay.com) :
 *   GET /v1/transactions/{id} → vérifier le statut (avec secret key)
 *   Webhook → confirmation asynchrone
 *
 * Le checkout est initié côté frontend via :
 *   <script src="https://cdn.fedapay.com/checkout.js"></script>
 *   FedaPay.init('#btn', { public_key, transaction: { amount, description }, customer: { email } })
 *
 * ============================================================================
 */

import { Injectable, Logger, BadRequestException } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { PrismaService } from '../database/prisma.service';
import { TenantPaymentConfigService } from './tenant-payment-config.service';
import { PaymentInitiationService } from './payment-initiation.service';
import { FinanceTransactionService } from './finance-transaction.service';

const FEDAPAY_API_URL = 'https://api.fedapay.com/v1';

@Injectable()
export class FedapayService {
  private readonly logger = new Logger(FedapayService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly configService: ConfigService,
    private readonly paymentConfigService: TenantPaymentConfigService,
    private readonly paymentInitiationService: PaymentInitiationService,
    private readonly financeTransactionService: FinanceTransactionService,
  ) {}

  /**
   * Récupère la clé publique Fedapay pour le checkout côté frontend.
   */
  async getPublicKey(tenantId: string): Promise<{ publicKey: string | null; enabled: boolean }> {
    const config = await this.paymentConfigService.getFullConfig(tenantId);
    // Note : on ne vérifie plus config.provider === 'fedapay' — l'école peut
    // configurer BOTH FedaPay et Fedapay. On vérifie juste que la clé publique
    // Fedapay est présente et que isActive est vrai.
    if (!config || !config.isActive) {
      return { publicKey: null, enabled: false };
    }
    return {
      publicKey: config.fedapayPublicKey || null,
      enabled: !!(config.fedapayPublicKey && config.fedapaySecretKey),
    };
  }

  /**
   * ⭐ 2026-12-14 — MOBILE (portail parent) : crée une transaction Fedapay
   * côté SERVEUR (API v1, secret key) et renvoie l'URL de paiement hébergée
   * (checkout.redirect_url) que l'app Flutter ouvre dans le navigateur
   * (url_launcher) — le pendant mobile du widget checkout.js du web.
   *
   * Flux complet :
   *   1. POST /v1/transactions (amount, description, customer)
   *   2. Réponse { "v1/transaction": { id, reference, ... } }
   *   3. PaymentInitiation stockée avec la référence FedaPay (comme
   *      /finance/payments/fedapay/initiate) → le webhook pourra créer
   *      la FinanceTransaction dès la confirmation (idempotent).
   *   4. Le mobile ouvre paymentUrl puis interroge GET :reference/status.
   *
   * Body : { amount, studentAccountId, academicYearId, studentFirstName,
   *          studentLastName, studentMatricule }
   */
  async createCheckoutLink(
    tenantId: string,
    body: {
      amount: number;
      studentAccountId: string;
      academicYearId: string;
      studentFirstName?: string;
      studentLastName?: string;
      studentMatricule?: string;
    },
  ): Promise<{ paymentUrl: string; reference: string; transactionId?: string }> {
    const config = await this.paymentConfigService.getFullConfig(tenantId);
    if (!config?.fedapaySecretKey) {
      throw new BadRequestException(
        "L'école n'a pas configuré FedaPay. Contactez l'administration pour activer le paiement en ligne.",
      );
    }

    const amount = Math.floor(Number(body.amount) || 0);
    if (amount <= 0) {
      throw new BadRequestException('Montant invalide');
    }

    const studentName = `${body.studentFirstName || ''} ${body.studentLastName || ''}`.trim() || 'Élève';

    // 1. Création de la transaction FedaPay (API v1 — enveloppe "v1/transaction")
    const createRes = await fetch(`${FEDAPAY_API_URL}/transactions`, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${config.fedapaySecretKey}`,
        'Content-Type': 'application/json',
        'X-Idempotency-Key': `mobile-${body.studentAccountId}-${Date.now()}`,
      },
      body: JSON.stringify({
        transaction: {
          amount,
          description: `Scolarité ${studentName}`.substring(0, 100),
          merchant_reference: `MOB-${Date.now()}-${Math.floor(Math.random() * 1e6)}`,
        },
        customer: {
          firstname: body.studentFirstName || 'Parent',
          lastname: body.studentLastName || '',
        },
        custom_metadata: {
          studentAccountId: body.studentAccountId,
          academicYearId: body.academicYearId,
          studentMatricule: body.studentMatricule || '',
          source: 'mobile-parent',
        },
      }),
    });

    const createJson: any = await createRes.json().catch(() => ({}));
    if (!createRes.ok) {
      this.logger.error(
        `FedaPay createCheckoutLink: HTTP ${createRes.status} — ${JSON.stringify(createJson).substring(0, 400)}`,
      );
      throw new BadRequestException(
        createJson?.message || 'Impossible de créer la transaction FedaPay',
      );
    }

    // Réponse v1 : {"v1/transaction": {...}} — on lit les deux niveaux.
    const tx = createJson?.['v1/transaction'] || createJson?.transaction || createJson;
    const reference: string = String(tx?.reference || tx?.id || '');
    const paymentUrl: string = String(
      tx?.payment_url || tx?.paymentUrl || tx?.payment_link || tx?.url || '',
    );

    if (!reference || !paymentUrl) {
      this.logger.error(
        `FedaPay createCheckoutLink: réponse inattendue — reference=${reference} paymentUrl=${paymentUrl}`,
      );
      throw new BadRequestException('Réponse FedaPay inattendue (URL de paiement manquante)');
    }

    // 2. Métadonnées d'initiation — le webhook crée la FinanceTransaction
    //    à la confirmation (même mécanique que le widget web).
    try {
      await this.paymentInitiationService.create({
        tenantId,
        reference,
        provider: 'fedapay',
        studentAccountId: body.studentAccountId,
        academicYearId: body.academicYearId,
        studentName,
        amount,
      });
    } catch (err: any) {
      // Non bloquant : le webhook échouera proprement (« initiation introuvable »)
      // et l'administration verra le paiement dans le tableau FedaPay.
      this.logger.warn(
        `FedaPay createCheckoutLink: initiation non stockée pour ref=${reference}: ${err?.message}`,
      );
    }

    this.logger.log(
      `FedaPay createCheckoutLink OK — ref=${reference} | montant=${amount} | élève=${studentName}`,
    );
    return { paymentUrl, reference, transactionId: tx?.id ? String(tx.id) : undefined };
  }

  /**
   * Vérifie le statut d'une transaction Fedapay.
   * GET /v1/transactions/{id} avec la secret key.
   */
  async verifyTransaction(tenantId: string, transactionRef: string): Promise<{
    status: 'pending' | 'approved' | 'declined' | 'cancelled' | 'unknown';
    amount?: number;
    raw?: any;
  }> {
    const config = await this.paymentConfigService.getFullConfig(tenantId);
    if (!config?.fedapaySecretKey) {
      throw new BadRequestException('Configuration Fedapay manquante (secret key)');
    }

    try {
      const url = `${FEDAPAY_API_URL}/transactions/${encodeURIComponent(transactionRef)}`;
      const response = await fetch(url, {
        method: 'GET',
        headers: {
          'Authorization': `Bearer ${config.fedapaySecretKey}`,
          'Content-Type': 'application/json',
        },
      });

      const result = await response.json().catch(() => ({}));
      this.logger.log(`Fedapay verify: ref=${transactionRef} | status=${result.status} | HTTP ${response.status}`);

      // Fedapay v1 utilise les statuts : pending, approved, declined, cancelled
      const fedapayStatus = (result.status || '').toLowerCase();
      let status: 'pending' | 'approved' | 'declined' | 'cancelled' | 'unknown' = 'unknown';
      if (fedapayStatus === 'approved' || fedapayStatus === 'success') {
        status = 'approved';
      } else if (fedapayStatus === 'declined' || fedapayStatus === 'failed') {
        status = 'declined';
      } else if (fedapayStatus === 'pending') {
        status = 'pending';
      } else if (fedapayStatus === 'cancelled' || fedapayStatus === 'canceled') {
        status = 'cancelled';
      }

      return {
        status,
        amount: result.amount ? Number(result.amount) : undefined,
        raw: result,
      };
    } catch (err: any) {
      this.logger.error(`Fedapay verify error: ${err.message}`);
      return { status: 'unknown', raw: { error: err.message } };
    }
  }

  /**
   * Webhook handler — appelé par Fedapay quand le paiement est confirmé.
   * Fedapay envoie un événement dans le body.
   *
   * Crée la FinanceTransaction via les métadonnées stockées dans PaymentInitiation.
   * Idempotent : si la transaction existe déjà, ne crée pas de doublon.
   */
  async handleWebhook(body: any, tenantId: string): Promise<{ success: boolean; message: string }> {
    this.logger.log(`Fedapay webhook reçu: tenant=${tenantId}`);
    this.logger.log(`Fedapay webhook body: ${JSON.stringify(body).substring(0, 500)}`);

    // Fedapay envoie un événement avec un type et des données
    const eventType = body?.event || body?.type || '';
    const transaction = body?.data?.object || body?.data || body?.transaction || {};

    if (eventType.includes('transaction') && eventType.includes('approved')) {
      // Paiement approuvé
      const ref = transaction.reference || transaction.id || body?.reference;
      const amount = Number(transaction.amount || 0);

      this.logger.log(`Fedapay webhook CONFIRMÉ: ref=${ref} | amount=${amount}`);

      // 1. Vérifier si une FinanceTransaction existe déjà avec cette référence (idempotence)
      const existingTx = await this.prisma.financeTransaction.findFirst({
        where: { reference: ref, tenantId },
      });
      if (existingTx) {
        this.logger.log(`Fedapay webhook: transaction ${existingTx.id} déjà existante pour ref=${ref}`);
        return { success: true, message: 'Transaction déjà enregistrée' };
      }

      // 2. Récupérer les métadonnées depuis PaymentInitiation
      const initiation = await this.paymentInitiationService.getForTransactionCreation(ref);
      if (!initiation) {
        // Déjà confirmée (initiation.statut === CONFIRMED) ou introuvable
        this.logger.log(`Fedapay webhook: initiation ${ref} déjà confirmée ou introuvable`);
        return { success: true, message: 'Initiation déjà confirmée ou introuvable' };
      }

      // 3. Créer la FinanceTransaction
      try {
        const tx = await this.financeTransactionService.create(tenantId, {
          academicYearId: initiation.academicYearId,
          studentAccountId: initiation.studentAccountId,
          amount: Number(initiation.amount),
          paymentMethod: 'FEDAPAY',
          reference: ref,
          cashierId: 'fedapay-webhook', // Le webhook agit comme caissier automatique
        });

        // 4. Marquer l'initiation comme confirmée
        await this.paymentInitiationService.markConfirmed(ref, tx.id);

        this.logger.log(
          `Fedapay webhook: FinanceTransaction ${tx.id} créée pour ref=${ref} | ` +
          `élève=${initiation.studentName} | montant=${initiation.amount}`,
        );

        return {
          success: true,
          message: `Transaction créée et confirmée — reçu ${tx.receiptNumber}`,
          transactionId: tx.id,
        };
      } catch (txErr: any) {
        this.logger.error(
          `Fedapay webhook: erreur création FinanceTransaction pour ref=${ref}: ${txErr.message}`,
        );
        await this.paymentInitiationService.markFailed(ref, `Erreur création transaction: ${txErr.message}`);
        return { success: false, message: `Erreur: ${txErr.message}` };
      }
    }

    if (eventType.includes('transaction') && eventType.includes('declined')) {
      this.logger.log(`Fedapay webhook: paiement DECLINED ref=${transaction.reference}`);
      // Marquer l'initiation comme échouée
      const ref = transaction.reference || transaction.id;
      if (ref) {
        try {
          await this.paymentInitiationService.markFailed(ref, 'Paiement refusé par Fedapay');
        } catch { /* ignore si initiation introuvable */ }
      }
      return { success: true, message: 'Paiement refusé' };
    }

    return { success: true, message: `Événement ${eventType} reçu` };
  }
}
