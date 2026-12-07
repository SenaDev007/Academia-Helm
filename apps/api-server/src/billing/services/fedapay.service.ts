/**
 * ============================================================================
 * FEDAPAY SERVICE - INTÉGRATION FEDAPAY
 * ============================================================================
 * 
 * Service pour gérer les paiements via FedaPay
 * 
 * IMPORTANT : Utiliser la documentation officielle FedaPay
 * https://docs.fedapay.com
 * 
 * ============================================================================
 */

import { Injectable, Logger, BadRequestException, Inject, forwardRef, OnModuleInit } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { PrismaService } from '../../database/prisma.service';
import { OnboardingService } from '../../onboarding/services/onboarding.service';
import { PricingService } from './pricing.service';
import { EmailService } from '../../communication/services/email.service';
import { emailTemplates, type PaymentTransactionalEmailConfig } from '../email-templates';
import { BillingService } from '../billing.service';
import { FedaPay, Transaction, Webhook } from 'fedapay';

function isValidUrl(url: string): boolean {
  try {
    const parsed = new URL(url);
    return (
      parsed.protocol === 'https:' ||
      parsed.hostname === 'localhost' ||
      parsed.hostname.includes('ngrok') ||
      parsed.hostname.includes('localtunnel')
    );
  } catch {
    return false;
  }
}

@Injectable()
export class FedaPayService implements OnModuleInit {
  private readonly logger = new Logger(FedaPayService.name);
  private readonly apiKey: string;
  private readonly publicKey: string;
  private apiBaseUrl: string;
  private isLiveMode: boolean;

  constructor(
    private readonly configService: ConfigService,
    private readonly prisma: PrismaService,
    private readonly pricingService: PricingService,
    private readonly emailService: EmailService,
    @Inject(forwardRef(() => BillingService))
    private readonly billingService: BillingService,
    @Inject(forwardRef(() => OnboardingService))
    private readonly onboardingService: OnboardingService,
  ) {
    // Récupérer et nettoyer la clé API
    const rawApiKey = this.configService.get<string>('FEDAPAY_API_KEY') || '';
    this.apiKey = rawApiKey.trim();
    this.publicKey = (this.configService.get<string>('FEDAPAY_PUBLIC_KEY') || '').trim();
    
    // Normaliser l'URL de base de l'API FedaPay
    let baseUrl = this.configService.get<string>('FEDAPAY_API_URL') || 'https://api.fedapay.com';
    
    // Gérer différents formats d'URL :
    // - https://sandbox-api.fedapay.com (sandbox/test)
    // - https://sandbox.fedapay.com/api (format alternatif sandbox)
    // - https://api.fedapay.com (production/live)
    // - https://live.fedapay.com (production/live - format alternatif)
    
    // Si l'URL contient "live.fedapay.com", la convertir en "api.fedapay.com" (pour production)
    if (baseUrl.includes('live.fedapay.com')) {
      baseUrl = baseUrl.replace('live.fedapay.com', 'api.fedapay.com');
      this.logger.warn('⚠️  Converted live.fedapay.com URL to api.fedapay.com (LIVE/PRODUCTION mode)');
    }
    // Si l'URL contient "sandbox.fedapay.com/api", la convertir en "sandbox-api.fedapay.com"
    else if (baseUrl.includes('sandbox.fedapay.com/api')) {
      baseUrl = baseUrl.replace('sandbox.fedapay.com/api', 'sandbox-api.fedapay.com');
      this.logger.warn('⚠️  Converted sandbox URL format: sandbox.fedapay.com/api → sandbox-api.fedapay.com');
    }
    // Si l'URL contient "sandbox.fedapay.com" sans "/api", la convertir en "sandbox-api.fedapay.com"
    else if (baseUrl.includes('sandbox.fedapay.com') && !baseUrl.includes('sandbox-api.fedapay.com')) {
      baseUrl = baseUrl.replace('sandbox.fedapay.com', 'sandbox-api.fedapay.com');
      this.logger.warn('⚠️  Converted sandbox URL format: sandbox.fedapay.com → sandbox-api.fedapay.com');
    }
    
    // IMPORTANT: Retirer /api de l'URL si présent (car on ajoute /v1/transactions après)
    // L'URL de base doit être: https://sandbox-api.fedapay.com (sandbox) ou https://api.fedapay.com (live)
    // Vérifier d'abord si l'URL contient sandbox-api.fedapay.com/api
    if (baseUrl.includes('sandbox-api.fedapay.com/api')) {
      baseUrl = baseUrl.replace('sandbox-api.fedapay.com/api', 'sandbox-api.fedapay.com');
      this.logger.warn('⚠️  Removed /api from sandbox-api.fedapay.com/api URL');
    }
    // Vérifier si l'URL contient api.fedapay.com/api (pour live/production)
    if (baseUrl.includes('api.fedapay.com/api') && !baseUrl.includes('sandbox')) {
      baseUrl = baseUrl.replace('api.fedapay.com/api', 'api.fedapay.com');
      this.logger.warn('⚠️  Removed /api from api.fedapay.com/api URL (LIVE mode)');
    }
    // Si l'URL se termine par /api (pour toutes les URLs), enlever /api
    if (baseUrl.endsWith('/api')) {
      baseUrl = baseUrl.replace(/\/api$/, '');
      this.logger.warn('⚠️  Removed trailing /api from URL');
    }
    // Si l'URL contient /api/ au milieu, le remplacer par /
    if (baseUrl.includes('/api/')) {
      baseUrl = baseUrl.replace(/\/api\//g, '/');
      this.logger.warn('⚠️  Removed /api/ from middle of URL');
    }
    
    // S'assurer qu'il n'y a pas de slash à la fin
    baseUrl = baseUrl.replace(/\/$/, '');

    const fedapayEnvExplicit = (this.configService.get<string>('FEDAPAY_ENVIRONMENT') || '').trim().toLowerCase();
    if (fedapayEnvExplicit === 'sandbox') {
      baseUrl = 'https://sandbox-api.fedapay.com';
    } else if (fedapayEnvExplicit === 'live') {
      baseUrl = 'https://api.fedapay.com';
    }
    
    // Détecter le mode sandbox : FEDAPAY_SANDBOX=true, ou URL "sandbox", ou clé sk_sandbox_/sk_test_/pk_test_
    const envSandbox = this.configService.get<string>('FEDAPAY_SANDBOX') === 'true';
    const urlIsSandbox = baseUrl.includes('sandbox');
    const keyIsSandbox = this.apiKey.startsWith('sk_sandbox_') || this.apiKey.startsWith('sk_test_') || this.apiKey.startsWith('pk_test_');
    if (fedapayEnvExplicit === 'sandbox') {
      this.isLiveMode = false;
    } else if (fedapayEnvExplicit === 'live') {
      this.isLiveMode = true;
    } else {
      this.isLiveMode = !envSandbox && !urlIsSandbox && !keyIsSandbox;
    }
    if (envSandbox) {
      baseUrl = 'https://sandbox-api.fedapay.com';
      this.logger.warn('⚠️  FEDAPAY_SANDBOX=true : mode sandbox forcé, montant plafonné à 20 000 XOF');
    } else if (keyIsSandbox && !urlIsSandbox) {
      baseUrl = 'https://sandbox-api.fedapay.com';
      this.logger.warn('⚠️  Clé sandbox détectée : utilisation de sandbox-api.fedapay.com');
    }
    const mode = this.isLiveMode ? 'LIVE/PRODUCTION' : 'SANDBOX/TEST';
    
    this.apiBaseUrl = baseUrl;
    this.logger.log(`🔧 FedaPay API Base URL configured: ${this.apiBaseUrl} (${mode})`);
    
    // Avertissement si on utilise le mode live
    if (this.isLiveMode) {
      this.logger.warn('⚠️  ⚠️  ⚠️  MODE LIVE/PRODUCTION ACTIVÉ - Les transactions seront réelles ! ⚠️  ⚠️  ⚠️');
    }
    
    // Valider et logger la clé API
    if (!this.apiKey) {
      this.logger.warn('⚠️  FEDAPAY_API_KEY not configured');
    } else {
      // Vérifier le format de la clé API
      // Formats acceptés : sk_sandbox_..., sk_test_..., sk_live_..., pk_test_..., pk_live_...
      const isValidFormat = 
        this.apiKey.startsWith('sk_') || 
        this.apiKey.startsWith('pk_') ||
        this.apiKey.startsWith('sk_sandbox_') ||
        this.apiKey.startsWith('sk_test_') ||
        this.apiKey.startsWith('sk_live_') ||
        this.apiKey.startsWith('pk_test_') ||
        this.apiKey.startsWith('pk_live_');
      
      if (!isValidFormat) {
        const apiKeyPrefix = this.apiKey.substring(0, Math.min(15, this.apiKey.length));
        this.logger.warn(`⚠️  FEDAPAY_API_KEY format may be incorrect. Expected format: sk_sandbox_..., sk_test_..., or sk_live_... (current: ${apiKeyPrefix}...)`);
      } else {
        // Masquer partiellement la clé pour les logs (sécurité)
        const maskedKey = this.apiKey.length > 14 
          ? this.apiKey.substring(0, 12) + '...' + this.apiKey.substring(this.apiKey.length - 4)
          : '***';
        this.logger.log(`✅ FedaPay API Key configured: ${maskedKey}`);
      }
    }
  }

  /**
   * ⭐ Batch 212 — Mode FedaPay courant (aucun secret exposé).
   *
   * Permet au promoteur de vérifier que le flux de souscription du signup
   * opère en LIVE (ex. GET /api/billing/fedapay/mode → { mode: 'live' }).
   * Le mode est déduit des variables Railway au boot (FEDAPAY_ENVIRONMENT,
   * FEDAPAY_SANDBOX, FEDAPAY_API_URL, préfixe de la clé).
   */
  getMode(): {
    mode: 'live' | 'sandbox';
    isLiveMode: boolean;
    apiBaseUrl: string;
    amountCap: number | null;
    /** ⭐ Batch 212 — la CAUSE du mode (sans aucun secret) pour corriger les variables Railway. */
    reason: string;
  } {
    const envSandbox = this.configService.get<string>('FEDAPAY_SANDBOX') === 'true';
    const envExplicit = (this.configService.get<string>('FEDAPAY_ENVIRONMENT') || '').trim().toLowerCase();
    const keyIsSandbox =
      this.apiKey.startsWith('sk_sandbox_') || this.apiKey.startsWith('sk_test_') || this.apiKey.startsWith('pk_test_');
    const urlIsSandbox = this.apiBaseUrl.includes('sandbox');

    let reason: string;
    if (this.isLiveMode) {
      reason = 'FEDAPAY_ENVIRONMENT=live (ou aucune variable sandbox détectée)';
    } else if (envExplicit === 'sandbox') {
      reason = 'variable Railway FEDAPAY_ENVIRONMENT=sandbox';
    } else if (envSandbox) {
      reason = 'variable Railway FEDAPAY_SANDBOX=true';
    } else if (keyIsSandbox) {
      reason = 'FEDAPAY_API_KEY est une clé SANDBOX (préfixe sk_sandbox_/sk_test_/pk_test_) — remplacer par la clé LIVE sk_live_…';
    } else if (urlIsSandbox) {
      reason = `FEDAPAY_API_URL pointe vers le sandbox (${this.apiBaseUrl})`;
    } else {
      reason = 'aucune variable détectée — configuration par défaut considérée sandbox';
    }

    return {
      mode: this.isLiveMode ? 'live' : 'sandbox',
      isLiveMode: this.isLiveMode,
      apiBaseUrl: this.apiBaseUrl,
      // Le sandbox plafonne les montants (voir constructor) — exposé pour clarté
      amountCap: this.isLiveMode ? null : 20000,
      reason,
    };
  }

  /**
   * Configure le SDK FedaPay au démarrage du module
   * 
   * Cette méthode est appelée automatiquement par NestJS après l'initialisation
   * de tous les modules et dépendances.
   */
  onModuleInit() {
    if (!this.apiKey) {
      this.logger.warn('⚠️  FedaPay SDK not configured: FEDAPAY_API_KEY is missing.');
      return;
    }

    // ⭐ Vérification critique : FEDAPAY_API_KEY doit être une clé SECRÈTE (sk_...)
    // Les clés publiques (pk_...) ne peuvent PAS créer de transactions côté serveur
    // → FedaPay retourne 401 Unauthorized.
    if (this.apiKey.startsWith('pk_')) {
      this.logger.error(
        `🚨 FEDAPAY_API_KEY commence par 'pk_' (clé publique). Une clé SÉCRÈTE (sk_sandbox_... ou sk_live_...) est obligatoire pour les opérations serveur. FedaPay retournera 401 Unauthorized.`,
      );
    }

    // Configurer la clé API du SDK (clé uniquement via variables d’environnement, jamais en dur)
    FedaPay.setApiKey(this.apiKey);

    // ⭐ Détection d'incohérence : le SDK FedaPay détermine son endpoint via le
    // préfixe de la clé, PAS via setEnvironment(). Si FEDAPAY_ENVIRONMENT=live
    // mais la clé est sk_sandbox_, le SDK utilise sandbox-api.fedapay.com
    // (limite 20000 XOF) même si setEnvironment('live') est appelé.
    const keyPrefixLive = this.apiKey.substring(0, Math.min(12, this.apiKey.length));
    if (
      (this.configService.get<string>('FEDAPAY_ENVIRONMENT') || '').trim().toLowerCase() === 'live' &&
      (this.apiKey.startsWith('sk_sandbox_') || this.apiKey.startsWith('sk_test_'))
    ) {
      this.logger.error(
        `🚨 INCOHÉRENCE : FEDAPAY_ENVIRONMENT=live mais FEDAPAY_API_KEY commence par '${keyPrefixLive}...' (clé sandbox). ` +
        `Le SDK FedaPay utilise l'endpoint sandbox (limite 20000 XOF) malgré setEnvironment('live'). ` +
        `→ Remplacez FEDAPAY_API_KEY par une clé sk_live_... dans le dashboard FedaPay > Settings > API Keys > Live.`
      );
    }

    // ⭐ Détection de l'environnement cohérente avec le constructor.
    // AVANT : ce bloc écrasait la détection du constructor et passait en 'live'
    // si NODE_ENV=production ET FEDAPAY_ENVIRONMENT non défini — même si
    // FEDAPAY_SANDBOX=true ou si la clé commence par sk_sandbox_/sk_test_.
    // Cela envoyait une clé sandbox à l'endpoint live → 401 Unauthorized.
    // APRÈS : on respecte l'ordre de priorité suivant :
    //   1. FEDAPAY_ENVIRONMENT explicite (sandbox|live)
    //   2. FEDAPAY_SANDBOX=true
    //   3. Préfixe de la clé (sk_sandbox_/sk_test_ → sandbox, sk_live_ → live)
    //   4. Fallback : NODE_ENV=production → live, sinon sandbox
    const explicit = (this.configService.get<string>('FEDAPAY_ENVIRONMENT') || '').trim().toLowerCase();
    const envSandbox = this.configService.get<string>('FEDAPAY_SANDBOX') === 'true';
    const keyIsSandbox =
      this.apiKey.startsWith('sk_sandbox_') ||
      this.apiKey.startsWith('sk_test_') ||
      this.apiKey.startsWith('pk_test_');
    const keyIsLive = this.apiKey.startsWith('sk_live_') || this.apiKey.startsWith('pk_live_');

    let environment: 'live' | 'sandbox';
    // ⭐ FedaPay live réactivé — la restriction 20000 XOF a été levée par FedaPay
    //    sur le compte. On force le mode live si FEDAPAY_ENVIRONMENT=live ou si
    //    la clé commence par sk_live_.
    if (explicit === 'sandbox') {
      environment = 'sandbox';
    } else if (explicit === 'live') {
      environment = 'live';
    } else if (keyIsLive) {
      environment = 'live';
    } else if (envSandbox || keyIsSandbox) {
      environment = 'sandbox';
    } else {
      // ⭐ Par défaut en production : LIVE (la restriction 20000 a été levée)
      environment = 'live';
    }

    FedaPay.setEnvironment(environment);

    // Aligner fetch direct et logique montants avec le SDK
    this.isLiveMode = environment === 'live';
    this.apiBaseUrl = this.isLiveMode ? 'https://api.fedapay.com' : 'https://sandbox-api.fedapay.com';

    this.logger.log(`✅ FedaPay SDK configured for ${environment.toUpperCase()} environment (isLiveMode=${this.isLiveMode}).`);

    if (environment === 'sandbox' && process.env.NODE_ENV === 'production') {
      this.logger.log('🧪 Mode sandbox sur hôte production : paiements de test FedaPay (non live). Montant plafonné à 20 000 XOF.');
    }
    
    if (this.isLiveMode) {
      this.logger.warn('⚠️  ⚠️  ⚠️  MODE LIVE/PRODUCTION ACTIVÉ - Les transactions seront réelles ! ⚠️  ⚠️  ⚠️');
    }
  }

  /**
   * Mode live RÉSOLU par ce service (source unique de vérité pour tout
   * l'écosystème : Helm signup/renouvellement ET Federis checkout). Le SDK
   * Fedapay étant un singleton configuré dans onModuleInit, les modules
   * satellites (Federis) doivent demander le mode ICI plutôt que de le
   * re-déduire de leur côté (risque de divergence → montant plafonné
   * sandbox 20 000 XOF alors que le SDK est en live, ou l'inverse).
   */
  isLiveModeResolved(): boolean {
    return this.isLiveMode;
  }

  /**
   * Vérifie le statut d'une transaction FedaPay via l'API
   * 
   * ⚠️ CRITIQUE : Cette méthode vérifie le statut réel depuis FedaPay
   * et enregistre le résultat dans la base de données
   * 
   * Documentation : https://docs.fedapay.com/api/transactions#retrieve-a-transaction
   */
  async verifyTransactionStatus(transactionId: string): Promise<{
    status: string;
    amount: number;
    verified: boolean;
    paymentId?: string;
    reference?: string;
  }> {
    if (!this.apiKey) {
      throw new BadRequestException('FEDAPAY_API_KEY not configured');
    }

    try {
      const apiUrl = `${this.apiBaseUrl}/v1/transactions/${transactionId}`;
      this.logger.log(`🔍 Verifying FedaPay transaction at: ${apiUrl}`);
      
      let response: Response;
      try {
        // Timeout de 30 secondes pour les requêtes FedaPay
        const controller = new AbortController();
        const timeoutId = setTimeout(() => controller.abort(), 30000);
        
        response = await fetch(apiUrl, {
          method: 'GET',
          headers: {
            'Content-Type': 'application/json',
            'Authorization': `Bearer ${this.apiKey}`,
            'Accept': 'application/json',
          },
          signal: controller.signal,
        });
        
        clearTimeout(timeoutId);
      } catch (fetchError: any) {
        // Vérifier si c'est un timeout
        if (fetchError.name === 'AbortError' || fetchError.code === 'UND_ERR_CONNECT_TIMEOUT') {
          this.logger.error('❌ FedaPay connection timeout during verification:', {
            apiUrl,
            message: 'Connection timeout after 30 seconds',
          });
          throw new BadRequestException(
            `Connection timeout to FedaPay API. Please check your network connection.`
          );
        }
        
        this.logger.error('❌ FedaPay fetch error during verification:', {
          message: fetchError.message,
          code: fetchError.code,
          name: fetchError.name,
          cause: fetchError.cause,
          apiUrl,
        });
        throw new BadRequestException(
          `Failed to connect to FedaPay API: ${fetchError.message}`
        );
      }

      if (!response.ok) {
        const errorText = await response.text();
        let error: any;
        try {
          error = JSON.parse(errorText);
        } catch {
          error = { message: errorText || 'Unknown error', status: response.status };
        }
        
        // Gestion spécifique de l'erreur 401 (Unauthorized)
        if (response.status === 401) {
          const maskedKey = this.apiKey ? (this.apiKey.substring(0, 10) + '...' + this.apiKey.substring(this.apiKey.length - 4)) : 'NOT SET';
          this.logger.error('❌ FedaPay authentication failed during verification (401 Unauthorized):', {
            status: response.status,
            statusText: response.statusText,
            error: error.message || error.error?.message || 'Erreur d\'authentification',
            apiUrl,
            apiKeyConfigured: !!this.apiKey,
            apiKeyPreview: maskedKey,
          });
          throw new BadRequestException(
            `Erreur d'authentification FedaPay. Veuillez vérifier que FEDAPAY_API_KEY est correctement configurée.`
          );
        }
        
        this.logger.error('❌ FedaPay transaction verification failed:', {
          status: response.status,
          statusText: response.statusText,
          error,
          apiUrl,
        });
        throw new BadRequestException(
          error.message || error.error?.message || `Failed to verify transaction status (${response.status})`
        );
      }

      const result = await response.json();
      // ⭐ FedaPay peut renvoyer la transaction sous différentes formes :
      //   - { "v1/transaction": { id, reference, status, ... } } (format RÉEL du
      //     retrieve — confirmé par le SDK officiel : Resource._retrieve lit
      //     object['transaction'] après que refreshFrom a retiré le préfixe
      //     "v1/" des clés ; cf. Util.convertToFedaPayObject → 'v1/transaction')
      //   - { transaction: { id, reference, status, ... } }  (format standard)
      //   - { id, reference, status, ... }                    (format direct)
      //   - { data: { id, reference, status, ... } }          (format SDK)
      //   - { v1/transactions: [...] }                        (format liste)
      // On essaie tous ces chemins.
      // ⚠️ BUG HISTORIQUE (28-29/09/2026) : la clé SINGULIÈRE "v1/transaction"
      //    manquait → TOUT verify réel renvoyait « Invalid response from
      //    FedaPay API » (le fallback `result` = enveloppe sans id/reference).
      //    Dans le signup Helm l'erreur était masquée par le try/catch de
      //    verifyPaymentStatus (fallback DB) ; dans Federis elle remontait en
      //    400 « Paiement non confirmé » après un paiement réel.
      const transaction =
        result?.transaction ||
        result?.data ||
        result?.['v1/transaction'] ||
        result?.['v1/transactions']?.[0] ||
        result;

      // Log de la réponse brute pour diagnostic (en cas d'erreur de parsing)
      if (!transaction || (!transaction.id && !transaction.reference)) {
        this.logger.error(
          '❌ Invalid FedaPay response — no transaction.id or transaction.reference:',
          JSON.stringify(result).substring(0, 500),
        );
        this.logger.error(
          `❌ Response top-level keys: ${Object.keys(result ?? {}).join(', ')}`,
        );
        throw new BadRequestException('Invalid response from FedaPay API');
      }

      this.logger.log(`✅ FedaPay transaction parsed: id=${transaction.id}, reference=${transaction.reference}, status=${transaction.status}`);

      const status = transaction.status || 'pending';
      const amount = transaction.amount || 0;

      // ⭐ Si le paiement est approuvé, traiter comme un webhook (activation).
      // C'est ce bloc qui déclenche l'activation du tenant + l'email au promoteur.
      // Il est idempotent : si le webhook a déjà traité, handlePaymentSuccess
      // détecte 'already processed' et ne refait rien.
      if (status === 'approved' || status === 'completed') {
        // Chercher le paiement correspondant dans notre base
        const payment = await this.prisma.onboardingPayment.findFirst({
          where: {
            OR: [
              { reference: transaction.reference || transaction.id },
              { metadata: { path: ['transactionId'], equals: transactionId } },
            ],
          },
        });

        if (payment && payment.status !== 'SUCCESS') {
          try {
            await this.billingService.handlePaymentSuccess(transaction);
            this.logger.log(`✅ Transaction verified and processed: ${transactionId}`);
          } catch (error: any) {
            if (error.message?.includes('already processed') || error.message?.includes('alreadyProcessed')) {
              this.logger.log(`✅ Transaction already processed: ${transactionId}`);
            } else {
              throw error;
            }
          }
        }
      }

      return {
        status,
        amount,
        verified: true,
        paymentId: transaction.id,
        // ⭐ Référence réelle FedaPay (ex: 'ONB-XXXX-XXXX' ou ID FedaPay).
        // Avant, ce champ n'était pas exposé → la page de confirmation affichait
        // un ID numérique aléatoire au lieu de la vraie référence marchand.
        reference: transaction.reference || transaction.id || undefined,
      };
    } catch (error: any) {
      if (error instanceof BadRequestException) {
        throw error;
      }
      this.logger.error('FedaPay transaction verification error:', error);
      throw new BadRequestException('Failed to verify transaction status');
    }
  }

  /**
   * Normalise le pays vers le code ISO 3166-1 alpha-2 attendu par FedaPay (ex: Bénin -> BJ).
   * Référence: https://docs.fedapay.com/api-reference/transactions/create (customer.phone_number.country)
   */
  private normalizeCountryForFedaPay(country: string | undefined): string {
    if (!country || typeof country !== 'string') return 'BJ';
    const s = country.trim().toUpperCase();
    if (s.length === 2) return s;
    const map: Record<string, string> = {
      'BENIN': 'BJ', 'BÉNIN': 'BJ',
      'TOGO': 'TG', 'NIGER': 'NE', 'BURKINA': 'BF', 'BURKINA FASO': 'BF',
      'SENEGAL': 'SN', 'MALI': 'ML', 'NIGERIA': 'NG', 'GHANA': 'GH',
    };
    return map[s] || s.substring(0, 2);
  }

  /**
   * Convertit un numéro (string) au format FedaPay: { number, country }.
   * API: phone_number doit être un objet avec number (sans préfixe international) et country (code ISO).
   * https://docs.fedapay.com/api-reference/transactions/create
   */
  private normalizePhoneForFedaPay(phone: string | undefined, countryCode: string): { number: string; country: string } | null {
    if (!phone || typeof phone !== 'string') return null;
    let digits = phone.replace(/\D/g, '');
    // Préfixe d'accès international « 00 » (ex : 00229…) → retirer avant tout
    if (digits.startsWith('00')) digits = digits.slice(2);
    if (digits.length < 8) return null;
    const code = countryCode.toUpperCase();
    const prefixes: Record<string, string> = { BJ: '229', TG: '228', NE: '227', BF: '226', SN: '221', ML: '223', NG: '234', GH: '233' };
    let num = digits;
    const prefix = prefixes[code];
    if (prefix && num.startsWith(prefix)) {
      // ⭐ Bénin : ne retirer l'indicatif 229 QUE si le reste est un numéro
      //    national plausible (≥ 8 chiffres) — sinon « 2290199887766 » sans
      //    indicatif serait amputé par erreur. Les autres pays gardent le
      //    comportement historique (retrait inconditionnel).
      if (code !== 'BJ' || num.length - prefix.length >= 8) num = num.slice(prefix.length);
    }

    if (code === 'BJ') {
      // ⭐ NOUVEAU PLAN DE NUMÉROTAGE BÉNINOIS (ARCEP — 30/11/2024) : les
      //    numéros nationaux passent à 10 chiffres commençant par 01 (mobile),
      //    02 (fixe), 05… Le 0 INITIAL FAIT PARTIE du numéro (E.164 :
      //    +229 01 97 22 23 34) — ce n'est PAS un préfixe trunk.
      //    L'ancien code retirait ce 0 (« 0199887766 » → « 199887766 », 9
      //    chiffres) et l'API FedaPay rejetait TOUTE la transaction avec un
      //    400 silencieux (reproduit en production 28/09/2026 : tout patronat
      //    dont le responsable a un numéro 01XXXXXXXX ne pouvait pas payer).
      if (num.length === 9 && /^[125]/.test(num)) {
        num = `0${num}`; // 0 omis après l'indicatif : 199887766 → 0199887766
      } else if (num.length === 9 && num.startsWith('0')) {
        num = num.slice(1); // ancien format 8 chiffres + trunk 0 : 097123456 → 97123456
      }
      // Formats réellement acceptés par FedaPay pour le Bénin : 8 chiffres
      // (ancien plan, vérifié) ou 10 chiffres commençant par 0 (nouveau plan,
      // vérifié). Tout autre format → on n'envoie PAS le numéro : le formulaire
      // FedaPay laisse l'utilisateur le saisir, plutôt que de risquer un rejet
      // 400 de la transaction complète (même philosophie que Helm : « la
      // transaction est toujours créée même si les infos client sont
      // incomplètes »).
      const valid = num.length === 8 || (num.length === 10 && num.startsWith('0'));
      if (!valid) return null;
      return { number: num, country: code };
    }

    if (num.startsWith('0')) num = num.slice(1);
    if (num.length < 8) return null;
    return { number: num, country: code };
  }

  /**
   * Base publique de l’API pour les webhooks FedaPay (joignable depuis Internet).
   * Ordre : FEDAPAY_WEBHOOK_BASE_URL → PUBLIC_API_URL → API_URL.
   * Ex. prod : https://api.academiahelm.com → https://api.academiahelm.com/api/billing/fedapay/webhook
   */
  private getFedaPayWebhookApiBaseUrl(): string {
    return (
      this.configService.get<string>('FEDAPAY_WEBHOOK_BASE_URL') ||
      this.configService.get<string>('PUBLIC_API_URL') ||
      this.configService.get<string>('API_URL') ||
      ''
    )
      .trim()
      .replace(/\/$/, '');
  }

  /** URL complète du webhook (identique à celle déclarée dans le dashboard FedaPay). */
  private buildFedaPayWebhookUrl(): string {
    return `${this.getFedaPayWebhookApiBaseUrl()}/api/billing/fedapay/webhook`;
  }

  /**
   * Crée une transaction FedaPay en utilisant le SDK officiel.
   * 
   * Important : la transaction est toujours créée même si les infos client sont incomplètes
   * (ex. pas de téléphone ou numéro invalide). Le formulaire FedaPay s'ouvre et l'utilisateur
   * peut remplir ou modifier les informations (ex. utiliser un autre numéro Mobile Money).
   * Référence : https://github.com/fedapay-samples/sample-node
   * 
   * SDK: https://docs.fedapay.com/sdks/fr/nodejs-fr
   * API: https://docs.fedapay.com/api/transactions#create-a-transaction
   */
  async createTransaction(data: {
    amount: number;
    description: string;
    callbackUrl: string;
    cancelUrl?: string;
    currency?: string;
    metadata?: Record<string, any>;
    customer?: {
      email: string;
      firstname?: string;
      lastname?: string;
      phone_number?: string;
      /** Code pays ISO (ex: BJ) ou nom (ex: Bénin) pour formater phone_number pour FedaPay */
      countryCode?: string;
      countryName?: string;
    };
    imageUrl?: string;
  }) {
    if (!this.apiKey) {
      throw new BadRequestException('FEDAPAY_API_KEY not configured');
    }

    // Déclarer transactionData en dehors du try pour qu'il soit accessible dans le catch
    let transactionData: any;

    try {
      // Normaliser currency (XOF par défaut) — accepter string ou number depuis la DB
      let currencyCode = String(data.currency || 'XOF').trim().toUpperCase();
      if (currencyCode.length !== 3) {
        this.logger.warn(`⚠️  Invalid currency code: "${currencyCode}", using XOF as default`);
        currencyCode = 'XOF';
      }

      // Préparer les données selon le format du SDK officiel
      // Le SDK attend directement les paramètres, pas la structure { transaction: { ... } }
      // IMPORTANT: Vérifier que tous les paramètres requis sont présents
      // Documentation: https://docs.fedapay.com/sdks/fr/nodejs-fr
      // FedaPay API attend amount en entier.
      // ⭐ FIX DETTE : le montant n'est PLUS hardcodé à 100 XOF — on envoie le
      //    montant RÉEL de la transaction (arrondi). L'ancien hardcode "TEST LIVE"
      //    faisait débiter 100 FCFA alors que la DB enregistrait le montant réel.
      //    Le plafonnement sandbox (max 20 000 XOF) reste géré en amont dans
      //    createOnboardingPaymentSession / createRenewalPaymentSession.
      let amountInteger = Math.max(1, Math.round(Number(data.amount) || 0));
      if (!Number.isFinite(amountInteger) || amountInteger <= 0) {
        throw new BadRequestException('Transaction amount must be greater than 0');
      }
      transactionData = {
        description: data.description,
        amount: amountInteger,
        currency: { iso: currencyCode }, // Format SDK: { iso: 'XOF' }
        callback_url: data.callbackUrl,
        ...(data.cancelUrl?.trim() && { cancel_url: data.cancelUrl.trim() }),
        // ⭐ NE PAS inclure 'mode' dans la création de transaction.
        // Selon la documentation FedaPay (https://docs.fedapay.com/integration-api/fr/collects-management-fr),
        // le champ 'mode' n'est PAS un paramètre de création de transaction.
        // Il est utilisé uniquement avec sendNow() / sendNowWithToken() pour
        // l'envoi direct de paiement (push). Les modes valides sont :
        // 'mtn', 'moov', 'mtn_ci', 'moov_tg'.
        // En incluant 'mode' dans la création, FedaPay peut interpréter la
        // transaction différemment et appliquer des restrictions (ex: limite 20000).
        // L'utilisateur choisira son mode de paiement sur la page de checkout FedaPay.
      };

      // Validation des paramètres requis
      if (!Number.isFinite(transactionData.amount) || transactionData.amount <= 0) {
        throw new BadRequestException('Transaction amount must be greater than 0');
      }
      if (!transactionData.description || transactionData.description.trim() === '') {
        throw new BadRequestException('Transaction description is required');
      }
      if (!transactionData.callback_url || transactionData.callback_url.trim() === '') {
        throw new BadRequestException('Transaction callback_url is required');
      }
      if (!transactionData.currency || !transactionData.currency.iso) {
        throw new BadRequestException('Transaction currency is required');
      }

      // Ajouter customer si présent (format FedaPay: phone_number = { number, country })
      if (data.customer?.email) {
        const countryCode = data.customer.countryCode
          ? this.normalizeCountryForFedaPay(data.customer.countryCode)
          : this.normalizeCountryForFedaPay(data.customer.countryName);
        const phoneObj = data.customer.phone_number
          ? this.normalizePhoneForFedaPay(data.customer.phone_number, countryCode)
          : null;
        transactionData.customer = {
          email: String(data.customer.email).trim(),
          ...(data.customer.firstname && { firstname: String(data.customer.firstname).trim() }),
          ...(data.customer.lastname && { lastname: String(data.customer.lastname).trim() }),
          ...(phoneObj && { phone_number: phoneObj }),
        };
      }

      // Ajouter metadata si présent (+ custom_metadata pour les webhooks FedaPay qui renvoient ce champ)
      if (data.metadata || data.imageUrl) {
        const meta = {
          ...(data.metadata || {}),
          ...(data.imageUrl && {
            image_url: data.imageUrl,
            logo_url: data.imageUrl,
          }),
        };
        transactionData.metadata = meta;
        // Répercuter dans custom_metadata tout ce qui doit réapparaître dans les webhooks FedaPay
        const cm: Record<string, unknown> = {};
        const webhookKeys = [
          'draftId',
          'paymentId',
          'type',
          'billingEventId',
          'reference',
          'etablissementNom',
          'plan',
          'promoteurEmail',
        ] as const;
        for (const k of webhookKeys) {
          const v = (meta as Record<string, unknown>)[k];
          if (v !== undefined && v !== null && v !== '') {
            cm[k] = v;
          }
        }
        if (Object.keys(cm).length > 0) {
          transactionData.custom_metadata = cm;
        }
      }

      // Ajouter webhook_url si présent dans metadata
      // Le SDK FedaPay peut nécessiter webhook_url en plus de callback_url
      if (data.metadata?.webhookUrl) {
        transactionData.webhook_url = data.metadata.webhookUrl;
      }

      // Log détaillé des données avant envoi au SDK
      this.logger.log(`📤 Creating transaction via FedaPay SDK`);
      this.logger.log(`💰 Amount: ${transactionData.amount}, Currency: ${JSON.stringify(transactionData.currency)}`);
      this.logger.log(`📝 Description: ${transactionData.description}`);
      this.logger.log(`🔗 Callback URL: ${transactionData.callback_url}`);
      this.logger.log(`📦 Full transaction data: ${JSON.stringify(transactionData, null, 2)}`);

      // ⭐ Utiliser le SDK officiel FedaPay (Transaction.create).
      // Le SDK gère automatiquement :
      //   - L'endpoint (sandbox ou live selon setEnvironment)
      //   - La génération du payment_url
      //   - Le format de la réponse
      // Au commit 1020d762, c'est ce qui fonctionnait en sandbox.
      // Le SDK est configuré en mode live via setEnvironment('live') dans onModuleInit().
      const transaction = await Transaction.create(transactionData);

      this.logger.log(`✅ Transaction created successfully with SDK: id=${transaction.id}, reference=${transaction.reference}, payment_url=${transaction.payment_url || transaction.url || 'N/A'}`);

      // Retourner les données dans le format attendu
      return {
        transactionId: transaction.id,
        reference: transaction.reference || transaction.id,
        paymentUrl: transaction.payment_url || transaction.url || transaction.paymentUrl,
        status: transaction.status || 'pending',
        amount: transaction.amount || data.amount,
      };
    } catch (error: any) {
      if (error instanceof BadRequestException) {
        throw error;
      }

      // ⭐ Structure RÉELLE de l'erreur levée par le SDK Fedapay
      //    (Requestor.handleRequestException + Error.Base.fetchErrors) :
      //      error.message       = "Request error: Request failed with status code 400"
      //      error.httpStatus    = 400                    ← PAS error.status / error.statusCode
      //      error.httpResponse  = { data: {…} }          ← PAS error.response
      //      error.errorMessage  = data.message           ← ex. "The given data was invalid"
      //      error.errors        = { champ: ["msg"] }     ← OBJET, PAS un tableau
      //    L'ancien code lisait error.response?.data / error.status /
      //    Array.isArray(error.errors) → le motif de rejet RÉEL de Fedapay
      //    était perdu et l'utilisateur ne voyait qu'un « status code 400 »
      //    générique (bug téléphone béninois 01XXXXXXXX invisible pendant des
      //    semaines). On lit désormais les vraies propriétés du SDK.
      const fedapayStatus: number | undefined =
        error?.httpStatus ?? error?.status ?? error?.statusCode ?? undefined;
      const responseData =
        error?.httpResponse?.data ?? error?.response?.data ?? error?.data ?? error?.body;

      this.logger.error('❌ FedaPay SDK error:', {
        message: error.message,
        fedapayMessage: error.errorMessage,
        code: error.code,
        errors: error.errors,
        cause: error.cause,
        httpStatus: fedapayStatus,
        responseBody: responseData,
      });
      if (responseData && typeof responseData === 'object') {
        this.logger.error('❌ FedaPay API response body: ' + JSON.stringify(responseData, null, 2));
      }

      // Log des données qui ont été envoyées (pour déboguer)
      // Vérifier que transactionData existe avant de logger
      if (transactionData) {
        this.logger.error('❌ Transaction data that was sent:', {
          amount: transactionData.amount,
          currency: transactionData.currency,
          description: transactionData.description,
          callback_url: transactionData.callback_url,
          customer: transactionData.customer,
          metadata: transactionData.metadata,
        });
      } else {
        this.logger.error('❌ Transaction data was not initialized before error occurred');
      }

      // ⭐ Extraire le VRAI motif de rejet Fedapay : message global + erreurs
      //    par champ (errors = objet { champ: [messages] } ou liste).
      let errorMessage = error?.errorMessage || error.message || 'Unknown error';
      const rawErrors = error?.errors ?? responseData?.errors;
      let fieldErrors: string[] = [];
      if (Array.isArray(rawErrors)) {
        fieldErrors = rawErrors
          .map((e: any) => (typeof e === 'string' ? e : e?.message || JSON.stringify(e)))
          .filter((s: any): s is string => typeof s === 'string' && s.length > 0);
      } else if (rawErrors && typeof rawErrors === 'object') {
        fieldErrors = Object.entries(rawErrors).flatMap(([field, msgs]) =>
          Array.isArray(msgs)
            ? msgs.map((m) => `${field}: ${m}`)
            : [`${field}: ${String(msgs)}`],
        );
      }
      if (fieldErrors.length > 0) {
        errorMessage = `${errorMessage} [${fieldErrors.join(' ; ')}]`;
      }

      // Erreur 400 "montant maximum 20000" = limite compte FedaPay
      const amountErr = rawErrors?.amount?.[0] ?? '';
      if (
        fedapayStatus === 400 &&
        typeof amountErr === 'string' &&
        amountErr.includes('20000')
      ) {
        errorMessage += ' Le compte FedaPay a une limite de 20 000 XOF par transaction. Contactez support@fedapay.com pour augmenter la limite.';
      }

      // ⭐ Erreur 401/403 = authentification FedaPay refusée.
      // Causes les plus fréquentes :
      //   1. FEDAPAY_API_KEY est une clé publique (pk_...) au lieu de sk_...
      //   2. La clé sandbox (sk_sandbox_...) est envoyée à l'endpoint live (api.fedapay.com)
      //      — se produit quand NODE_ENV=production ET FEDAPAY_ENVIRONMENT n'est pas défini.
      //   3. La clé a expiré ou a été révoquée dans le dashboard FedaPay.
      //   4. Mauvaise valeur de TWILIO... non, c'est FedaPay ici.
      const httpStatus = fedapayStatus;
      if (httpStatus === 401 || httpStatus === 403) {
        this.logger.error(`🚨 FedaPay authentification refusée (HTTP ${httpStatus}). Diagnostic :`);
        this.logger.error(`   → isLiveMode=${this.isLiveMode}, apiBaseUrl=${this.apiBaseUrl}`);
        this.logger.error(`   → FEDAPAY_API_KEY prefix='${this.apiKey.substring(0, Math.min(12, this.apiKey.length))}...' (attendu: sk_sandbox_... ou sk_live_...)`);
        this.logger.error(`   → FEDAPAY_ENVIRONMENT=${process.env.FEDAPAY_ENVIRONMENT || '(non défini)'}, FEDAPAY_SANDBOX=${process.env.FEDAPAY_SANDBOX || '(non défini)'}, NODE_ENV=${process.env.NODE_ENV}`);
        if (this.apiKey.startsWith('pk_')) {
          this.logger.error(`   → 🚨 CAUSE PROBABLE : FEDAPAY_API_KEY est une clé PUBLIQUE (pk_...). Utilisez une clé SÉCRÈTE (sk_...).`);
        }
        if (!this.isLiveMode && this.apiBaseUrl.includes('api.fedapay.com') && !this.apiBaseUrl.includes('sandbox')) {
          this.logger.error(`   → 🚨 CAUSE PROBABLE : clé sandbox envoyée à l'endpoint LIVE. Définissez FEDAPAY_ENVIRONMENT=sandbox.`);
        }
        errorMessage =
          `Erreur d'authentification FedaPay (HTTP ${httpStatus}). ` +
          `Vérifiez que FEDAPAY_API_KEY est une clé secrète (sk_...) et non publique (pk_...), ` +
          `et que FEDAPAY_ENVIRONMENT=sandbox est défini si vous testez. ` +
          `Détail technique: ${errorMessage}`;
      }

      // Si c'est une erreur 500, ajouter plus de détails
      if (fedapayStatus === 500) {
        this.logger.error('❌ FedaPay server error (500). Possible causes:');
        this.logger.error('  - callback_url : FedaPay peut refuser localhost. En dev, essayer FRONTEND_URL=https://votre-tunnel.ngrok.io');
        this.logger.error('  - Invalid transaction data structure or missing required parameters');
        this.logger.error('  - Clé API sandbox invalide ou compte FedaPay (vérifier FEDAPAY_API_URL et FEDAPAY_API_KEY)');
        if (responseData) {
          this.logger.error('  - Voir responseBody ci-dessus pour le détail renvoyé par FedaPay');
        }
      }

      // ⭐ Erreur 400 = données invalides. Log détaillé pour diagnostic.
      // En mode LIVE, les causes les plus fréquentes de 400 :
      //   1. FEDAPAY_SANDBOX=true encore défini → mode sandbox forcé avec clé live
      //      → amount plafonné à 20000 + mode 'momo_test' (sandbox-only) → 400
      //   2. mode 'mtn_open' non supporté par le compte FedaPay live
      //   3. Numéro de téléphone du promoteur invalide pour le live
      //      (ex : nouveau plan béninois 01XXXXXXXX mal normalisé)
      //   4. callback_url rejetée par FedaPay live (domaine non whitelisté)
      const httpStatus400 = fedapayStatus;
      if (httpStatus400 === 400) {
        this.logger.error(`🚨 FedaPay 400 Bad Request. Motif extrait: ${errorMessage}`);
        this.logger.error(`🚨 FedaPay 400 Bad Request. Diagnostic mode LIVE :`);
        this.logger.error(`   → isLiveMode=${this.isLiveMode} (doit être 'true' en live)`);
        this.logger.error(`   → apiBaseUrl=${this.apiBaseUrl} (doit être 'https://api.fedapay.com' en live)`);
        this.logger.error(`   → amount envoyé=${transactionData?.amount} (ne doit PAS être plafonné à 20000 en live)`);
        this.logger.error(`   → customer envoyé=${JSON.stringify(transactionData?.customer)}`);
        this.logger.error(`   → mode envoyé=${transactionData?.mode} (doit être 'mtn_open' ou 'moov_open' en live, PAS 'momo_test')`);
        this.logger.error(`   → FEDAPAY_ENVIRONMENT=${process.env.FEDAPAY_ENVIRONMENT || '(non défini)'}`);
        this.logger.error(`   → FEDAPAY_SANDBOX=${process.env.FEDAPAY_SANDBOX || '(non défini)'} — doit être ABSENT ou 'false' en live`);
        this.logger.error(`   → Réponse FedaPay: ${JSON.stringify(responseData)}`);
        if (process.env.FEDAPAY_SANDBOX === 'true') {
          this.logger.error(`   → 🚨 CAUSE PROBABLE : FEDAPAY_SANDBOX=true force le mode sandbox. Supprimez cette variable : fly secrets unset FEDAPAY_SANDBOX`);
        }
        if (transactionData?.mode === 'momo_test' && this.isLiveMode) {
          this.logger.error(`   → 🚨 CAUSE PROBABLE : mode 'momo_test' est sandbox-only. Le code devrait utiliser 'mtn_open' en live.`);
        }
      }

      throw new BadRequestException(
        `Failed to create payment transaction: ${errorMessage}`
      );
    }
  }

  /**
   * Crée une session de paiement pour l'onboarding
   * 
   * ⚠️ CRITIQUE : Le montant est calculé côté serveur
   * 
   * Support deux modes :
   * 1. Pages statiques FedaPay (si FEDAPAY_STATIC_PAGE_URL configuré)
   * 2. Transactions dynamiques via API (par défaut)
   */
  async createOnboardingPaymentSession(draftId: string) {
    const draft = await this.prisma.onboardingDraft.findUnique({
      where: { id: draftId },
      include: { payments: true },
    });

    if (!draft) {
      throw new BadRequestException(`Onboarding draft not found: ${draftId}`);
    }

    if (draft.status !== 'PENDING_PAYMENT') {
      throw new BadRequestException(
        `Cannot create payment session for draft in status: ${draft.status}`
      );
    }

    // Montant depuis PricingService. En sandbox FedaPay, plafonner à 20 000 XOF (limite API test).
    // ⭐ Le montant RÉEL (amountFromPricing) est stocké en DB pour la facturation.
    // Le montant envoyé à FedaPay peut être plafonné via FEDAPAY_MAX_AMOUNT.
    // En sandbox, plafond automatique à 20 000 XOF (limite API test).
    // En live, plafond via FEDAPAY_MAX_AMOUNT (ex: 20000 si le compte a une limite).
    const amountFromPricing = await this.pricingService.calculateInitialPaymentPrice(draft.schoolsCount || 1);
    const SANDBOX_MAX = 20000;
    const fedapayMaxAmount = parseInt(this.configService.get<string>('FEDAPAY_MAX_AMOUNT') || '0', 10);
    let amount = this.isLiveMode ? amountFromPricing : Math.min(amountFromPricing, SANDBOX_MAX);
    // ⭐ Si FEDAPAY_MAX_AMOUNT est défini, plafonner même en live (limite compte FedaPay).
    if (fedapayMaxAmount > 0 && amount > fedapayMaxAmount) {
      amount = fedapayMaxAmount;
      this.logger.warn(`⚠️  FEDAPAY_MAX_AMOUNT=${fedapayMaxAmount} : montant FedaPay plafonné de ${amountFromPricing} → ${amount} XOF. DB stocke le montant réel ${amountFromPricing} XOF.`);
    }
    const isSandboxCapped = !this.isLiveMode && amountFromPricing > SANDBOX_MAX;
    if (isSandboxCapped) {
      this.logger.log(`🧪 Sandbox : montant réel ${amountFromPricing} XOF → montant FedaPay ${amount} XOF (plafonné). DB stocke le montant réel ${amountFromPricing} XOF.`);
    }

    // Récupérer la devise dynamiquement depuis priceSnapshot ou utiliser XOF par défaut
    const priceSnapshot = draft.priceSnapshot as any;
    
    // S'assurer que currency est toujours valide et non vide
    let currency = 'XOF'; // Valeur par défaut
    
    if (priceSnapshot?.currency && 
        typeof priceSnapshot.currency === 'string' && 
        priceSnapshot.currency.trim() !== '' &&
        priceSnapshot.currency.length === 3) {
      currency = priceSnapshot.currency.trim().toUpperCase();
    } else {
      // Récupérer depuis PricingConfig si disponible
      try {
        const pricingConfig = await this.pricingService.getActiveConfig();
        if (pricingConfig?.currency && 
            typeof pricingConfig.currency === 'string' && 
            pricingConfig.currency.trim() !== '' &&
            pricingConfig.currency.length === 3) {
          currency = pricingConfig.currency.trim().toUpperCase();
          this.logger.log(`💰 Currency from PricingConfig: ${currency}`);
        }
      } catch (error) {
        this.logger.warn(`⚠️  Could not retrieve currency from PricingConfig, using XOF`);
      }
    }
    
    // Validation finale
    if (!currency || currency.length !== 3) {
      this.logger.error(`❌ Invalid currency: "${currency}", forcing XOF`);
      currency = 'XOF';
    }
    
    this.logger.log(`💰 Payment currency: ${currency} (from priceSnapshot: ${priceSnapshot?.currency || 'not set'})`);

    // Vérifier s'il existe déjà un paiement en cours
    const existingPayment = draft.payments.find(
      (p) => p.status === 'PENDING' || p.status === 'PROCESSING'
    );

    if (existingPayment) {
      // Si une transaction FedaPay existe déjà, la récupérer
      const existingTransaction = (existingPayment.metadata as any)?.transactionId;
      
      if (existingTransaction) {
        // Retourner l'URL de paiement existante avec les données de checkout si disponibles
        const metadata = existingPayment.metadata as any;
        return {
          paymentId: existingPayment.id,
          reference: existingPayment.reference,
          paymentUrl: metadata?.paymentUrl,
          amount: existingPayment.amount,
          status: existingPayment.status,
          // Inclure les données de checkout si disponibles
          checkout: metadata?.checkout || null,
        };
      }
    }

    // Générer une référence unique
    const reference = `ONB-${draftId.substring(0, 8).toUpperCase()}-${Date.now()}`;

    // Créer le paiement dans notre base avec la devise récupérée dynamiquement
    // ⭐ Stocker le montant RÉEL (amountFromPricing) en DB, pas le montant plafonné.
    // Le montant plafonné (amount) est seulement envoyé à FedaPay pour la transaction.
    // L'email de bienvenue et les records de facturation utilisent amountFromPricing.
    const payment = await this.prisma.onboardingPayment.create({
      data: {
        draftId,
        provider: 'fedapay',
        reference,
        amount: amountFromPricing, // ⭐ Montant RÉEL (pas plafonné)
        currency, // Devise récupérée dynamiquement depuis priceSnapshot
        status: 'PENDING',
        metadata: {
          draftId,
          amount: amountFromPricing, // ⭐ Montant RÉEL en metadata aussi
          amountFedapay: amount, // Montant envoyé à FedaPay (plafonné en sandbox)
          isSandboxCapped,
          currency,
          createdAt: new Date().toISOString(),
        },
      },
    });

    // Vérifier si on utilise une page statique FedaPay
    const staticPageUrl = this.configService.get<string>('FEDAPAY_STATIC_PAGE_SUBSCRIPTION_URL');
    
    if (staticPageUrl) {
      // Mode page statique : utiliser l'URL de la page pré-configurée
      // Ajouter les paramètres dans l'URL pour identifier le paiement
      const frontendUrl = this.configService.get<string>('FRONTEND_URL', 'http://localhost:3001');
      const callbackUrl = `${frontendUrl}/onboarding/callback?draftId=${draftId}&paymentId=${payment.id}&reference=${reference}`;
      
      // Construire l'URL avec les paramètres de callback
      const paymentUrl = `${staticPageUrl}?callback_url=${encodeURIComponent(callbackUrl)}&reference=${reference}&metadata=${encodeURIComponent(JSON.stringify({ draftId, paymentId: payment.id }))}`;

      // Mettre à jour le paiement avec l'URL de la page statique
      await this.prisma.onboardingPayment.update({
        where: { id: payment.id },
        data: {
          metadata: {
            ...(payment.metadata as any),
            paymentUrl,
            staticPage: true,
            callbackUrl,
          },
        },
      });

      this.logger.log(`💳 Payment session created (static page): ${payment.id} - Reference: ${reference} - URL: ${paymentUrl}`);

      return {
        paymentId: payment.id,
        reference,
        paymentUrl,
        amount,
        status: 'PENDING',
      };
    }

    // Mode API : Créer la transaction FedaPay (toujours, même si infos promoteur incomplètes).
    // Le formulaire FedaPay s'ouvrira et l'utilisateur pourra remplir/modifier (ex. autre numéro).
    const frontendUrl = (this.configService.get<string>('FRONTEND_URL') || '').trim().replace(/\/$/, '');
    const apiUrl = (this.configService.get<string>('API_URL') || '').trim().replace(/\/$/, '');

    if (!frontendUrl || !apiUrl || !isValidUrl(frontendUrl) || !isValidUrl(apiUrl)) {
      throw new BadRequestException('FRONTEND_URL et API_URL doivent être configurés');
    }

    const callbackUrl = `${frontendUrl}/signup/confirmation?draftId=${encodeURIComponent(draftId)}&paymentId=${encodeURIComponent(payment.id)}`;
    const cancelUrl = `${frontendUrl}/signup/annulation?draftId=${encodeURIComponent(draftId)}`;
    const webhookUrl = this.buildFedaPayWebhookUrl();

    const imageUrl = `${frontendUrl}/images/Souscription%20initiale.jpg`;

    // Validation finale du currency avant l'appel
    if (!currency || typeof currency !== 'string' || currency.trim() === '' || currency.length !== 3) {
      this.logger.error(`❌ CRITICAL: Invalid currency before createTransaction: "${currency}", forcing XOF`);
      currency = 'XOF';
    }
    
    this.logger.log(`🔍 DEBUG createOnboardingPaymentSession - currency before createTransaction: "${currency}"`);

    // Préparer le contexte Helm à partir du priceSnapshot (plan/code + période)
    const helmPlanFromSnapshot =
      typeof priceSnapshot?.planCode === 'string'
        ? String(priceSnapshot.planCode).toUpperCase()
        : undefined;
    const helmBillingCycleFromSnapshot =
      typeof priceSnapshot?.periodType === 'string' &&
      String(priceSnapshot.periodType).toUpperCase() === 'YEARLY'
        ? 'ANNUAL'
        : 'MONTHLY';

    const transaction = await this.createTransaction({
      amount,
      currency, // Devise récupérée dynamiquement
      description: `Paiement initial Academia Helm - ${draft.schoolName}`,
      callbackUrl,
      cancelUrl,
      imageUrl, // Image pour la page de paiement
      metadata: {
        draftId,
        paymentId: payment.id,
        reference,
        // Type utilisé par handlePaymentSuccess → handleOnboardingPaymentSuccess
        type: 'onboarding',
        // Champs explicites pour les webhooks (metadata + custom_metadata)
        etablissementNom: draft.schoolName,
        plan: helmPlanFromSnapshot || 'HELM',
        promoteurEmail: draft.promoterEmail || draft.email || '',
        webhookUrl,
        // Contexte Helm pour la création de HelmSubscription/HelmInvoice après paiement
        helmPlan: helmPlanFromSnapshot || null,
        helmBillingCycle: helmBillingCycleFromSnapshot,
        helmBilingualAddon: !!draft.bilingual,
        helmSchoolsCount: draft.schoolsCount || 1,
        // Note: currency ne doit PAS être dans metadata, il doit être uniquement dans transaction.currency
      },
      customer: {
        email: draft.promoterEmail || draft.email,
        firstname: draft.promoterFirstName || '',
        lastname: draft.promoterLastName || '',
        phone_number: draft.promoterPhone || draft.phone,
        countryName: draft.country,
      },
    });

    // Mettre à jour le paiement avec les infos de la transaction
    await this.prisma.onboardingPayment.update({
      where: { id: payment.id },
      data: {
        metadata: {
          ...(payment.metadata as any),
          transactionId: transaction.transactionId,
          paymentUrl: transaction.paymentUrl,
          webhookUrl,
          staticPage: false,
        },
      },
    });

    this.logger.log(`💳 Payment session created (API): ${payment.id} - Reference: ${reference} - URL: ${transaction.paymentUrl}`);

    const paymentPageUrl = transaction.paymentUrl;
    if (!paymentPageUrl) {
      this.logger.warn('⚠️ FedaPay n\'a pas renvoyé d\'URL de paiement (transaction.paymentUrl)');
    }
    // Retourner les données pour le checkout intégré + URL pleine page (éviter iframe tronquée)
    return {
      paymentId: payment.id,
      reference,
      paymentUrl: paymentPageUrl,
      payment_url: paymentPageUrl,
      amount,
      status: 'PENDING',
      // Données pour le checkout intégré (FedaPay). Même avec infos partielles, le popup
      // s'ouvre et l'utilisateur peut compléter/modifier (ex. autre numéro Mobile Money).
      // Retourner public_key (snake_case) et publicKey pour compatibilité frontend.
      checkout: {
        publicKey: this.publicKey,
        public_key: this.publicKey,
        transaction: {
          id: transaction.transactionId,
          amount: transaction.amount || amount,
          description: `Paiement initial Academia Helm - ${draft.schoolName}`,
        },
        customer: {
          email: draft.promoterEmail || draft.email || '',
          firstname: draft.promoterFirstName || '',
          lastname: draft.promoterLastName || '',
          phone_number: draft.promoterPhone || draft.phone || '',
        },
        transactionId: transaction.transactionId,
        paymentId: payment.id,
      },
    };
  }

  /**
   * ⭐ 2026-12-07 (retour promoteur) — Crée une session de paiement FedaPay
   * pour l'abonnement / la recharge WhatsApp Cloud d'une école
   * (Paramètres → WhatsApp). MÊME PASSERELLE que le sign-up :
   *   - l'argent est encaissé directement sur le compte YEHI OR Tech ;
   *   - la confirmation arrive par le webhook FedaPay (metadata.type =
   *     'whatsapp_plan', routé dans BillingController) + vérification de
   *     statut (poll) — JAMAIS le retour du navigateur.
   * Le paiement (whatsapp_plan_payments) est DÉJÀ créé en PENDING par
   * WhatsappSettingsService.createOnlinePayment ; cette méthode ouvre la
   * transaction FedaPay et renvoie l'URL de checkout pleine page.
   */
  async createWhatsappPaymentSession(input: {
    tenantId: string;
    paymentId: string;
    reference: string;
    /** Montant RÉEL en FCFA/XOF (DB) — plafonné côté FedaPay en sandbox. */
    amount: number;
    currency: string;
    description: string;
    customer: {
      email: string;
      firstname?: string;
      lastname?: string;
      phone_number?: string;
      countryName?: string;
    };
  }): Promise<{ transactionId: number | string; reference: string; paymentUrl?: string; amount: number; status: string }> {
    const frontendUrl = (this.configService.get<string>('FRONTEND_URL') || '').trim().replace(/\/$/, '');
    const apiUrl = (this.configService.get<string>('API_URL') || '').trim().replace(/\/$/, '');

    if (!frontendUrl || !apiUrl || !isValidUrl(frontendUrl) || !isValidUrl(apiUrl)) {
      throw new BadRequestException('FRONTEND_URL et API_URL doivent être configurés');
    }

    const webhookUrl = this.buildFedaPayWebhookUrl();
    const imageUrl = `${frontendUrl}/images/Souscription%20initiale.jpg`;

    // Plafonnement sandbox : même règle que le sign-up (limite API test
    // 20 000 XOF). Le montant RÉEL reste en DB (whatsapp_plan_payments.amount).
    const SANDBOX_MAX = 20000;
    let fedapayAmount = Math.max(1, Math.round(Number(input.amount) || 0));
    if (!this.isLiveMode && fedapayAmount > SANDBOX_MAX) {
      fedapayAmount = SANDBOX_MAX;
      this.logger.warn(
        `⚠️ WhatsApp payment ${input.reference} : sandbox cap ${input.amount} → ${fedapayAmount} XOF (montant réel conservé en DB)`,
      );
    }

    // Retour navigateur → onglet WhatsApp des Paramètres ; la référence porte
    // le composant en charge du reprise de sondage (wa_payment=...).
    const callbackUrl = `${frontendUrl}/app/settings?tab=whatsapp&wa_payment=${encodeURIComponent(input.reference)}`;
    const cancelUrl = `${frontendUrl}/app/settings?tab=whatsapp&wa_payment=${encodeURIComponent(`cancelled:${input.reference}`)}`;

    // metadata.type='whatsapp_plan' est répercuté dans custom_metadata
    // (webhookKeys de createTransaction) → routage du webhook BillingController.
    const transaction = await this.createTransaction({
      amount: fedapayAmount,
      currency: input.currency || 'XOF',
      description: input.description,
      callbackUrl,
      cancelUrl,
      imageUrl,
      metadata: {
        type: 'whatsapp_plan',
        reference: input.reference,
        paymentId: input.paymentId,
        tenantId: input.tenantId,
        webhookUrl,
      },
      customer: input.customer,
    });

    this.logger.log(
      `💳 WhatsApp payment session created: ${input.reference} → FedaPay tx ${transaction.transactionId} (${transaction.paymentUrl || 'sans URL'})`,
    );

    return {
      transactionId: transaction.transactionId,
      reference: transaction.reference,
      paymentUrl: transaction.paymentUrl,
      amount: fedapayAmount,
      status: transaction.status || 'pending',
    };
  }

  /**
   * Crée une session de paiement pour le renouvellement mensuel/annuel
   *
   * ⚠️ CRITIQUE : Le montant est calculé côté serveur via PricingService
   *
   * Documentation FedaPay : https://docs.fedapay.com/api/transactions#create-a-transaction
   */
  async createRenewalPaymentSession(subscriptionId: string) {
    const subscription = await this.prisma.subscription.findUnique({
      where: { id: subscriptionId },
      include: {
        subscriptionPlan: true,
        tenant: {
          include: {
            users: {
              where: { role: 'PROMOTER' },
              take: 1,
            },
          },
        },
      },
    });

    if (!subscription) {
      throw new BadRequestException(`Subscription not found: ${subscriptionId}`);
    }

    if (subscription.status === 'SUSPENDED' || subscription.status === 'CANCELLED') {
      throw new BadRequestException(
        `Cannot create renewal payment for subscription in status: ${subscription.status}`
      );
    }

    // ⚠️ Calculer le montant via PricingService (paramétrable)
    const pricingResult = await this.pricingService.calculateRenewalPrice(subscriptionId);
    const amount = pricingResult.amount;

    // ⚠️ Récupérer la devise dynamiquement depuis la subscription
    // S'assurer que currency n'est jamais vide ou undefined
    const currency = (subscription.currency && subscription.currency.trim() !== '') 
      ? subscription.currency.trim() 
      : 'XOF';
    
    this.logger.log(`💰 Renewal payment currency: ${currency} (from subscription: ${subscription.currency || 'not set'})`);

    // Déterminer le cycle (MONTHLY ou YEARLY)
    const cycle = subscription.currentPeriodEnd && subscription.currentPeriodStart
      ? (subscription.currentPeriodEnd.getFullYear() - subscription.currentPeriodStart.getFullYear() >= 1 ? 'YEARLY' : 'MONTHLY')
      : 'MONTHLY';

    // Générer une référence unique
    const reference = `REN-${subscriptionId.substring(0, 8).toUpperCase()}-${Date.now()}`;

    // Créer l'événement de facturation
    const billingEvent = await this.prisma.billingEvent.create({
      data: {
        tenantId: subscription.tenantId,
        subscriptionId: subscription.id,
        type: 'RENEWAL',
        amount,
        channel: 'fedapay',
        reference,
        metadata: {
          subscriptionId,
          cycle,
          pricingBreakdown: pricingResult.breakdown as any,
          configVersion: pricingResult.configVersion,
        } as any,
      },
    });

    // Vérifier si on utilise une page statique pour les renouvellements
    const staticPageUrl = this.configService.get<string>('FEDAPAY_STATIC_PAGE_MONTHLY_URL');
    
    if (staticPageUrl) {
      // Mode page statique : utiliser l'URL de la page pré-configurée
      const frontendUrl = this.configService.get<string>('FRONTEND_URL', 'http://localhost:3001');
      const callbackUrl = `${frontendUrl}/billing/renewal/callback?subscriptionId=${subscriptionId}&billingEventId=${billingEvent.id}`;
      
      // Construire l'URL avec les paramètres de callback
      const paymentUrl = `${staticPageUrl}?callback_url=${encodeURIComponent(callbackUrl)}&reference=${reference}&metadata=${encodeURIComponent(JSON.stringify({ subscriptionId, billingEventId: billingEvent.id }))}`;

      // Mettre à jour l'événement avec l'URL de la page statique
      await this.prisma.billingEvent.update({
        where: { id: billingEvent.id },
        data: {
          metadata: {
            ...(billingEvent.metadata as any),
            paymentUrl,
            staticPage: true,
            callbackUrl,
          },
        },
      });

      this.logger.log(`💳 Renewal payment session created (static page): ${billingEvent.id} - Reference: ${reference} - URL: ${paymentUrl}`);

      return {
        billingEventId: billingEvent.id,
        reference,
        paymentUrl,
        amount,
        cycle,
        status: 'PENDING',
      };
    }

    // Mode API : Créer la transaction FedaPay dynamiquement
    const frontendUrl = (this.configService.get<string>('FRONTEND_URL') || '').trim().replace(/\/$/, '');
    const apiUrl = (this.configService.get<string>('API_URL') || '').trim().replace(/\/$/, '');
    if (!frontendUrl || !apiUrl || !isValidUrl(frontendUrl) || !isValidUrl(apiUrl)) {
      throw new BadRequestException('FRONTEND_URL et API_URL doivent être configurés');
    }
    const callbackUrl = `${frontendUrl}/billing/renewal/callback?subscriptionId=${subscriptionId}&billingEventId=${billingEvent.id}`;
    const webhookUrl = this.buildFedaPayWebhookUrl();

    // URL de l'image pour l'abonnement mensuel
    const imageUrl = `${frontendUrl}/images/Abonnement%20mensuel.jpg`;

    // Récupérer les infos du promoteur pour le customer
    const promoter = subscription.tenant.users[0];
    const schoolSettings = await this.prisma.schoolSettings.findUnique({
      where: { tenantId: subscription.tenantId },
      select: { phone: true },
    });
    const contactPhone = schoolSettings?.phone ?? '';

    const transaction = await this.createTransaction({
      amount,
      currency, // Devise récupérée dynamiquement depuis la subscription
      description: `Renouvellement ${cycle === 'MONTHLY' ? 'mensuel' : 'annuel'} Academia Helm - ${subscription.tenant.name}`,
      callbackUrl,
      imageUrl, // Image pour la page de paiement
      metadata: {
        subscriptionId,
        billingEventId: billingEvent.id,
        reference,
        type: 'subscription_renewal',
        cycle,
        webhookUrl,
        currency,
      },
      customer: promoter ? {
        email: promoter.email,
        firstname: promoter.firstName || '',
        lastname: promoter.lastName || '',
        phone_number: contactPhone,
      } : undefined,
    });

    // Mettre à jour l'événement de facturation avec les infos de la transaction
    await this.prisma.billingEvent.update({
      where: { id: billingEvent.id },
      data: {
        metadata: {
          ...(billingEvent.metadata as any),
          transactionId: transaction.transactionId,
          paymentUrl: transaction.paymentUrl,
          webhookUrl,
          staticPage: false,
        },
      },
    });

    this.logger.log(`💳 Renewal payment session created (API): ${billingEvent.id} - Reference: ${reference} - URL: ${transaction.paymentUrl}`);

    return {
      billingEventId: billingEvent.id,
      reference,
      paymentUrl: transaction.paymentUrl,
      amount,
      cycle,
      status: 'PENDING',
    };
  }

  /**
   * Gère les webhooks FedaPay pour les paiements
   * 
   * ⚠️ CRITIQUE : Vérification de signature obligatoire
   * 
   * Documentation : https://docs.fedapay.com/webhooks
   * 
   * Validations effectuées :
   * 1. Signature HMAC
   * 2. Transaction ID valide
   * 3. Transaction status
   * 4. Montant
   * 5. Reference connue
   * 6. Idempotence
   */
  async handleWebhookLegacy(payload: any, signatureHeader: string, rawBody?: string) {
    // 1. Vérifier la signature (OBLIGATOIRE) – FedaPay signe le body brut exact
    const payloadString = rawBody != null && rawBody.length > 0
      ? rawBody
      : (typeof payload === 'string' ? payload : JSON.stringify(payload));
    const skipVerify = this.configService.get<string>('FEDAPAY_WEBHOOK_SKIP_VERIFY') === 'true' && process.env.NODE_ENV !== 'production';
    let isValid = await this.verifyWebhookSignature(payloadString, signatureHeader);
    if (!isValid && skipVerify) {
      this.logger.warn('⚠️  FedaPay webhook signature verification SKIPPED (FEDAPAY_WEBHOOK_SKIP_VERIFY=true, dev only)');
      isValid = true;
    }
    if (!isValid) {
      this.logger.error('❌ Invalid FedaPay webhook signature. Vérifiez FEDAPAY_WEBHOOK_SECRET (secret du webhook dans le dashboard FedaPay pour cette URL).');
      this.logger.error(`   rawBody length: ${payloadString.length}, header prefix: ${(signatureHeader || '').substring(0, 40)}...`);
      throw new BadRequestException('Invalid webhook signature');
    }

    // 2. Extraire l'événement et la transaction (FedaPay envoie name + entity)
    const event = payload.name || payload.event || payload.type;
    const transaction = payload.entity || payload.data || payload.transaction || payload;

    if (!event) {
      throw new BadRequestException('Missing event type in webhook payload');
    }

    if (!transaction) {
      throw new BadRequestException('Missing transaction data in webhook payload');
    }

    const transactionId = transaction.id || transaction.transaction_id;
    const transactionReference = transaction.reference || transaction.reference_id || transactionId;

    if (!transactionReference) {
      throw new BadRequestException('Missing transaction reference in webhook payload');
    }

    this.logger.log(
      `📥 FedaPay webhook received: ${event} - Transaction ID: ${transactionId} - Reference: ${transactionReference}`
    );

    // 3. Traiter selon le type d'événement
    try {
      switch (event) {
        case 'transaction.approved':
        case 'transaction.completed':
          return await this.billingService.handlePaymentSuccess(transaction);

        case 'transaction.declined':
        case 'transaction.failed':
          await this.billingService.handlePaymentFailed(transaction);
          return { received: true, processed: false };

        case 'transaction.canceled':
          await this.billingService.handlePaymentCanceled(transaction);
          return { received: true, processed: false };

        default:
          this.logger.warn(`⚠️  Unhandled FedaPay event: ${event}`);
          return { received: true, processed: false, event };
      }
    } catch (error: any) {
      this.logger.error(`❌ Error processing webhook: ${error.message}`, error.stack);
      
      // Enregistrer l'erreur dans le log
      try {
        await this.prisma.paymentWebhookLog.create({
          data: {
            reference: transactionReference,
            provider: 'fedapay',
            eventType: event,
            payload: payload as any,
            processedAt: new Date(),
            metadata: {
              status: 'ERROR',
              errorMessage: error.message,
            },
          },
        });
      } catch (logError) {
        this.logger.error('Failed to log webhook error:', logError);
      }

      throw error;
    }
  }

  /**
   * Crée une session de paiement pour le renouvellement mensuel/annuel
   * 
   * ⚠️ CRITIQUE : Le montant est calculé côté serveur via PricingService
   * 
   * Documentation FedaPay : https://docs.fedapay.com/api/transactions#create-a-transaction
   */
  async createRenewalPaymentSessionLegacy(subscriptionId: string) {
    const subscription = await this.prisma.subscription.findUnique({
      where: { id: subscriptionId },
      include: {
        subscriptionPlan: true,
        tenant: {
          include: {
            users: {
              where: { role: 'PROMOTER' },
              take: 1,
            },
          },
        },
      },
    });

    if (!subscription) {
      throw new BadRequestException(`Subscription not found: ${subscriptionId}`);
    }

    if (subscription.status === 'SUSPENDED' || subscription.status === 'CANCELLED') {
      throw new BadRequestException(
        `Cannot create renewal payment for subscription in status: ${subscription.status}`
      );
    }

    // ⚠️ Calculer le montant via PricingService (paramétrable)
    const pricingResult = await this.pricingService.calculateRenewalPrice(subscriptionId);
    const amount = pricingResult.amount;

    // ⚠️ Récupérer la devise dynamiquement depuis la subscription
    // S'assurer que currency n'est jamais vide ou undefined
    const currency = (subscription.currency && subscription.currency.trim() !== '') 
      ? subscription.currency.trim() 
      : 'XOF';
    
    this.logger.log(`💰 Renewal payment currency: ${currency} (from subscription: ${subscription.currency || 'not set'})`);

    // Déterminer le cycle (MONTHLY ou YEARLY)
    const cycle = subscription.currentPeriodEnd && subscription.currentPeriodStart
      ? (subscription.currentPeriodEnd.getFullYear() - subscription.currentPeriodStart.getFullYear() >= 1 ? 'YEARLY' : 'MONTHLY')
      : 'MONTHLY';

    // Générer une référence unique
    const reference = `REN-${subscriptionId.substring(0, 8).toUpperCase()}-${Date.now()}`;

    // Créer l'événement de facturation
    const billingEvent = await this.prisma.billingEvent.create({
      data: {
        tenantId: subscription.tenantId,
        subscriptionId: subscription.id,
        type: 'RENEWAL',
        amount,
        channel: 'fedapay',
        reference,
        metadata: {
          subscriptionId,
          cycle,
          pricingBreakdown: pricingResult.breakdown as any,
          configVersion: pricingResult.configVersion,
        } as any,
      },
    });

    // Vérifier si on utilise une page statique pour les renouvellements
    const staticPageUrl = this.configService.get<string>('FEDAPAY_STATIC_PAGE_MONTHLY_URL');
    
    if (staticPageUrl) {
      // Mode page statique : utiliser l'URL de la page pré-configurée
      const frontendUrl = this.configService.get<string>('FRONTEND_URL', 'http://localhost:3001');
      const callbackUrl = `${frontendUrl}/billing/renewal/callback?subscriptionId=${subscriptionId}&billingEventId=${billingEvent.id}`;
      
      // Construire l'URL avec les paramètres de callback
      const paymentUrl = `${staticPageUrl}?callback_url=${encodeURIComponent(callbackUrl)}&reference=${reference}&metadata=${encodeURIComponent(JSON.stringify({ subscriptionId, billingEventId: billingEvent.id }))}`;

      // Mettre à jour l'événement avec l'URL de la page statique
      await this.prisma.billingEvent.update({
        where: { id: billingEvent.id },
        data: {
          metadata: {
            ...(billingEvent.metadata as any),
            paymentUrl,
            staticPage: true,
            callbackUrl,
          },
        },
      });

      this.logger.log(`💳 Renewal payment session created (static page): ${billingEvent.id} - Reference: ${reference} - URL: ${paymentUrl}`);

      return {
        billingEventId: billingEvent.id,
        reference,
        paymentUrl,
        amount,
        cycle,
        status: 'PENDING',
      };
    }

    // Mode API : Créer la transaction FedaPay dynamiquement
    const frontendUrl = (this.configService.get<string>('FRONTEND_URL') || '').trim().replace(/\/$/, '');
    const apiUrl = (this.configService.get<string>('API_URL') || '').trim().replace(/\/$/, '');
    if (!frontendUrl || !apiUrl || !isValidUrl(frontendUrl) || !isValidUrl(apiUrl)) {
      throw new BadRequestException('FRONTEND_URL et API_URL doivent être configurés');
    }
    const callbackUrl = `${frontendUrl}/billing/renewal/callback?subscriptionId=${subscriptionId}&billingEventId=${billingEvent.id}`;
    const webhookUrl = this.buildFedaPayWebhookUrl();

    // URL de l'image pour l'abonnement mensuel
    const imageUrl = `${frontendUrl}/images/Abonnement%20mensuel.jpg`;

    // Récupérer les infos du promoteur pour le customer
    const promoter = subscription.tenant.users[0];
    const schoolSettings = await this.prisma.schoolSettings.findUnique({
      where: { tenantId: subscription.tenantId },
      select: { phone: true },
    });
    const contactPhone = schoolSettings?.phone ?? '';

    const transaction = await this.createTransaction({
      amount,
      currency, // Devise récupérée dynamiquement depuis la subscription
      description: `Renouvellement ${cycle === 'MONTHLY' ? 'mensuel' : 'annuel'} Academia Helm - ${subscription.tenant.name}`,
      callbackUrl,
      imageUrl, // Image pour la page de paiement
      metadata: {
        subscriptionId,
        billingEventId: billingEvent.id,
        reference,
        type: 'subscription_renewal',
        cycle,
        webhookUrl,
        currency,
      },
      customer: promoter ? {
        email: promoter.email,
        firstname: promoter.firstName || '',
        lastname: promoter.lastName || '',
        phone_number: contactPhone,
      } : undefined,
    });

    // Mettre à jour l'événement de facturation avec les infos de la transaction
    await this.prisma.billingEvent.update({
      where: { id: billingEvent.id },
      data: {
        metadata: {
          ...(billingEvent.metadata as any),
          transactionId: transaction.transactionId,
          paymentUrl: transaction.paymentUrl,
          webhookUrl,
          staticPage: false,
        },
      },
    });

    this.logger.log(`💳 Renewal payment session created (API): ${billingEvent.id} - Reference: ${reference} - URL: ${transaction.paymentUrl}`);

    return {
      billingEventId: billingEvent.id,
      reference,
      paymentUrl: transaction.paymentUrl,
      amount,
      cycle,
      status: 'PENDING',
    };
  }

  /**
   * Vérifie la signature d'un webhook FedaPay via le SDK officiel.
   * Nécessite le body brut exact (rawBody) pour que la signature corresponde.
   */
  async verifyWebhookSignature(
    rawPayload: string,
    header: string,
  ): Promise<boolean> {
    const webhookSecret = (this.configService.get<string>('FEDAPAY_WEBHOOK_SECRET') || '').trim();
    if (!webhookSecret) {
      this.logger.warn('⚠️  FEDAPAY_WEBHOOK_SECRET is not set');
      return false;
    }
    try {
      Webhook.constructEvent(rawPayload, header, webhookSecret, 600);
      return true;
    } catch {
      return false;
    }
  }

  /**
   * Vérifie la signature HMAC FedaPay (body brut + en-tête). Lève si invalide.
   * Le secret est lu via ConfigService (variable FEDAPAY_WEBHOOK_SECRET sur Railway, jamais en dur).
   */
  async assertValidFedaPayWebhookSignature(
    payloadString: string,
    signatureHeader: string | undefined,
  ): Promise<void> {
    const webhookSecret = (this.configService.get<string>('FEDAPAY_WEBHOOK_SECRET') || '').trim();
    const isProduction = process.env.NODE_ENV === 'production';
    const skipVerify =
      this.configService.get<string>('FEDAPAY_WEBHOOK_SKIP_VERIFY') === 'true' && !isProduction;
    /** Jamais en production : uniquement debug local / staging */
    const skipSignatureDebug =
      this.configService.get<string>('SKIP_WEBHOOK_SIGNATURE') === 'true' && !isProduction;

    // ⭐ SÉCURITÉ (fail-closed) : en PRODUCTION, un webhook sans signature ou
    //    sans secret configuré est REJETÉ — plus de « mode permissif » qui
    //    permettait à quiconque connaissant l'URL de déclencher des activations
    //    factices. Hors production (dev/staging), le mode permissif reste
    //    toléré avec un warning pour ne pas bloquer le développement local.
    if (!signatureHeader || typeof signatureHeader !== 'string') {
      if (!webhookSecret) {
        if (isProduction) {
          this.logger.error(
            '❌ FedaPay webhook received WITHOUT signature and FEDAPAY_WEBHOOK_SECRET is not set (production). REJECTED — configure FEDAPAY_WEBHOOK_SECRET.',
          );
          throw new BadRequestException('Webhook signature required (production)');
        }
        this.logger.warn(
          '⚠️  FedaPay webhook received WITHOUT signature and FEDAPAY_WEBHOOK_SECRET is not set. Accepting webhook (permissive mode, dev only). Configure FEDAPAY_WEBHOOK_SECRET for security.',
        );
        return; // Accept (dev uniquement)
      }
      this.logger.error('❌ Missing webhook signature header but FEDAPAY_WEBHOOK_SECRET is set.');
      throw new BadRequestException('Missing webhook signature');
    }

    if (!webhookSecret) {
      if (isProduction) {
        this.logger.error(
          '❌ FEDAPAY_WEBHOOK_SECRET is not set (production) — impossible de vérifier la signature. REJECTED.',
        );
        throw new BadRequestException('Webhook secret not configured (production)');
      }
      this.logger.warn(
        '⚠️  FEDAPAY_WEBHOOK_SECRET is not set. Accepting webhook (permissive mode, dev only).',
      );
      return; // Accept (dev uniquement)
    }

    let isValid = await this.verifyWebhookSignature(payloadString, signatureHeader);
    if (!isValid && skipVerify) {
      this.logger.warn(
        '⚠️  FedaPay webhook signature verification SKIPPED (FEDAPAY_WEBHOOK_SKIP_VERIFY=true, dev only)',
      );
      isValid = true;
    }
    if (!isValid && skipSignatureDebug) {
      this.logger.warn(
        '⚠️  FedaPay webhook signature SKIPPED (SKIP_WEBHOOK_SIGNATURE=true, NODE_ENV≠production). À désactiver après debug.',
      );
      isValid = true;
    }
    if (!isValid) {
      this.logger.error(
        '❌ Invalid FedaPay webhook signature. Vérifiez FEDAPAY_WEBHOOK_SECRET (secret du webhook dans le dashboard FedaPay pour cette URL).',
      );
      this.logger.error(
        `   rawBody length: ${payloadString.length}, header prefix: ${(signatureHeader || '').substring(0, 40)}...`,
      );
      throw new BadRequestException('Invalid webhook signature');
    }
  }

  /** Appelé après vérification de signature (ex. depuis BillingService). */
  async processApprovedWebhookEntity(transaction: any) {
    return this.handlePaymentSuccess(transaction);
  }

  /** @deprecated Préférer BillingService.handlePaymentSuccess */
  async handlePaymentSuccessWebhook(transaction: any) {
    return this.billingService.handlePaymentSuccess(transaction);
  }

  async processFailedWebhookEntity(transaction: any) {
    await this.handlePaymentFailure(transaction);
  }

  async processCanceledWebhookEntity(transaction: any) {
    await this.handlePaymentCanceled(transaction);
  }

  /** Échec / refus — équivalent handlePaymentFailure. */
  async handlePaymentFailedWebhook(transaction: any) {
    await this.handlePaymentFailure(transaction);
  }

  /** Annulation côté FedaPay. */
  async handlePaymentCanceledWebhook(transaction: any) {
    await this.handlePaymentCanceled(transaction);
  }

  /**
   * Extrait et valide name/type + entity depuis le JSON webhook FedaPay.
   */
  parseFedaPayWebhookPayload(body: any): {
    event: string;
    transaction: any;
    transactionId: string | undefined;
    transactionReference: string;
  } {
    const event = body.name || body.event || body.type;
    const transaction = body.entity || body.data || body.transaction || body;

    if (!event) {
      throw new BadRequestException('Missing event type in webhook payload');
    }

    if (!transaction) {
      throw new BadRequestException('Missing transaction data in webhook payload');
    }

    const transactionId = transaction.id || transaction.transaction_id;
    const transactionReference = transaction.reference || transaction.reference_id || transactionId;

    if (!transactionReference) {
      throw new BadRequestException('Missing transaction reference in webhook payload');
    }

    return { event, transaction, transactionId, transactionReference };
  }

  /**
   * Traite le corps du webhook une fois la signature validée (transaction.approved | declined | canceled).
   */
  async processVerifiedFedaPayWebhook(payload: any) {
    const { event, transaction, transactionId, transactionReference } =
      this.parseFedaPayWebhookPayload(payload);

    this.logger.log(
      `📥 FedaPay webhook received: ${event} - Transaction ID: ${transactionId} - Reference: ${transactionReference}`,
    );

    try {
      return await this.dispatchFedaPayWebhookByEventType(event, transaction, payload);
    } catch (error: any) {
      this.logger.error(`❌ Error processing webhook: ${error.message}`, error.stack);

      try {
        await this.prisma.paymentWebhookLog.create({
          data: {
            reference: transactionReference,
            provider: 'fedapay',
            eventType: event,
            payload: payload as any,
            processedAt: new Date(),
            metadata: {
              status: 'ERROR',
              errorMessage: error.message,
            },
          },
        });
      } catch (logError) {
        this.logger.error('Failed to log webhook error:', logError);
      }

      throw error;
    }
  }

  /**
   * Routage des événements FedaPay (utilisé par processVerifiedFedaPayWebhook et par le contrôleur).
   */
  async dispatchFedaPayWebhookByEventType(
    event: string,
    transaction: any,
    _payload?: any,
  ): Promise<any> {
    switch (event) {
      case 'transaction.approved':
      case 'transaction.completed':
        return await this.billingService.handlePaymentSuccess(transaction);

      case 'transaction.declined':
      case 'transaction.failed':
        await this.billingService.handlePaymentFailed(transaction);
        return { received: true, processed: false };

      case 'transaction.canceled':
        await this.billingService.handlePaymentCanceled(transaction);
        return { received: true, processed: false };

      default:
        this.logger.warn(`⚠️  Unhandled FedaPay event: ${event}`);
        return { received: true, processed: false, event };
    }
  }

  /**
   * Traite un webhook FedaPay
   * 
   * ⚠️ CRITIQUE : Vérifications de sécurité obligatoires
   * 1. Signature webhook
   * 2. Event type
   * 3. Transaction status
   * 4. Montant
   * 5. Reference connue
   * 6. Idempotence
   */
  async handleWebhook(payload: any, signatureHeader: string, rawBody?: string) {
    const payloadString =
      rawBody != null && rawBody.length > 0
        ? rawBody
        : typeof payload === 'string'
          ? payload
          : JSON.stringify(payload);
    await this.assertValidFedaPayWebhookSignature(payloadString, signatureHeader);
    return this.processVerifiedFedaPayWebhook(payload);
  }

  /**
   * Simule un webhook transaction.approved pour un paiement onboarding (DEV uniquement).
   * Utile pour tester la création du tenant sans refaire un vrai paiement FedaPay.
   * En production cette méthode lève une exception.
   */
  async simulateOnboardingApproved(paymentId: string) {
    const nodeEnv = this.configService.get<string>('NODE_ENV', 'development');
    if (nodeEnv === 'production') {
      this.logger.warn('simulateOnboardingApproved called in production - rejected');
      throw new BadRequestException('Simulation is not available in production');
    }

    const payment = await this.prisma.onboardingPayment.findUnique({
      where: { id: paymentId },
    });

    if (!payment) {
      throw new BadRequestException(`Payment not found: ${paymentId}`);
    }

    if (payment.status === 'COMPLETED') {
      this.logger.warn(`Payment ${paymentId} already COMPLETED`);
      return { received: true, processed: false, reason: 'already_completed' };
    }

    const reference = payment.reference;
    const simulatedTransaction = {
      id: `sim-${Date.now()}`,
      reference,
      metadata: {
        paymentId: payment.id,
        draftId: payment.draftId,
        type: 'onboarding',
      },
    };

    this.logger.log(`🧪 Simulating transaction.approved for payment ${paymentId} (ref: ${reference})`);
    return this.billingService.handlePaymentSuccess(simulatedTransaction);
  }

  /**
   * Traite un paiement réussi
   * 
   * ⚠️ CRITIQUE : Cette méthode doit être idempotente et transactionnelle
   */
  private async handlePaymentSuccess(transaction: any) {
    this.logger.log('=== PAYMENT SUCCESS WEBHOOK ===');
    this.logger.log(`Transaction ID: ${transaction?.id}`);
    const rawMeta = transaction?.metadata;
    const rawCustom = transaction?.custom_metadata;
    this.logger.log(`Metadata (raw): ${typeof rawMeta === 'string' ? rawMeta : JSON.stringify(rawMeta)}`);
    this.logger.log(
      `Custom metadata (raw): ${typeof rawCustom === 'string' ? rawCustom : JSON.stringify(rawCustom)}`,
    );
    const normalizedMeta = this.billingService.normalizeFedaPayTransactionMetadata(transaction);
    this.logger.log(`Metadata (normalized): ${JSON.stringify(normalizedMeta)}`);

    const paymentReference = transaction.reference || transaction.id;

    // 1. Vérifier l'idempotence via PaymentWebhookLog
    const existingLog = await this.prisma.paymentWebhookLog.findUnique({
      where: { reference: paymentReference },
    });

    if (existingLog && existingLog.processed) {
      this.logger.warn(`⚠️  Payment already processed: ${paymentReference}`);
      return { received: true, processed: false, reason: 'already_processed' };
    }

    // 2. Résoudre onboarding (paymentId) ou renouvellement (billingEventId) — ne pas dépendre seul de metadata.paymentId
    const resolved = await this.billingService.resolveWebhookPayment(transaction);
    if (!resolved) {
      this.logger.error(
        `❌ Impossible de résoudre le paiement (metadata normalisée): ${JSON.stringify(normalizedMeta)} — ref=${paymentReference}`,
      );
      throw new BadRequestException(
        'Cannot resolve payment from webhook: missing paymentId, draftId, or matching reference',
      );
    }

    if (resolved.paymentType === 'onboarding') {
      return await this.handleOnboardingPaymentSuccess(transaction, resolved.paymentId);
    }
    return await this.handleRenewalPaymentSuccess(transaction, resolved.billingEventId);
  }

  /**
   * Gère le succès d'un paiement d'onboarding
   */
  private async handleOnboardingPaymentSuccess(transaction: any, paymentId: string) {
    const paymentReference = transaction.reference || transaction.id;
    
    // Enregistrer le webhook
    await this.prisma.paymentWebhookLog.create({
      data: {
        reference: paymentReference,
        provider: 'fedapay',
        eventType: 'transaction.approved',
        processed: true,
        payload: transaction,
        metadata: {
          paymentId,
          type: 'onboarding',
        },
      },
    });

    // Récupérer le paiement existant
    const existingPayment = await this.prisma.onboardingPayment.findUnique({
      where: { id: paymentId },
    });

    if (!existingPayment) {
      throw new BadRequestException(`Payment not found: ${paymentId}`);
    }

    // Mettre à jour le paiement
    const payment = await this.prisma.onboardingPayment.update({
      where: { id: paymentId },
      data: {
        status: 'COMPLETED',
        metadata: {
          ...(existingPayment.metadata as any || {}),
          transactionReference: paymentReference,
          transactionData: transaction,
          transactionId: transaction.id,
          completedAt: new Date().toISOString(),
        },
      },
    });

    // Mettre à jour le draft
    await this.prisma.onboardingDraft.update({
      where: { id: payment.draftId },
      data: {
        status: 'PAYMENT_COMPLETED',
      },
    });

    this.logger.log(`✅ Onboarding payment completed: ${paymentId} - Reference: ${paymentReference}`);

    const emailCfg = this.getPaymentTransactionalEmailConfig();

    // Créer le tenant, la subscription et l'utilisateur promoteur (idempotent)
    try {
      const activation = await this.onboardingService.activateTenantAfterPayment(paymentId);
      this.logger.log(`✅ Tenant activated for onboarding payment: ${paymentId}`);
      if (
        emailCfg &&
        !(activation as { alreadyActivated?: boolean }).alreadyActivated
      ) {
        // ⭐ Envoi de l'email de bienvenue avec sous-domaine + loginUrl.
        try {
          await this.sendOnboardingPaymentSuccessEmail(paymentId, transaction, emailCfg);
          const payMeta = (await this.prisma.onboardingPayment.findUnique({
            where: { id: paymentId },
            select: { metadata: true },
          }))?.metadata as any;
          this.logger.log(
            `📧 Email bienvenue envoyé pour paymentId=${paymentId} (subdomain=${payMeta?.firstTenantSubdomain || 'N/A'})`,
          );
        } catch (emailErr: any) {
          this.logger.error(
            `❌ ÉCHEC envoi email bienvenue (paymentId=${paymentId}): ${emailErr?.message}`,
            emailErr?.stack,
          );
        }
      } else if (!emailCfg) {
        this.logger.error(
          `❌ Email bienvenue NON envoyé pour paymentId=${paymentId} : config transactionnelle manquante. Vérifiez EMAIL_FROM_NOREPLY, EMAIL_FROM_SUPPORT, FRONTEND_URL sur Fly.io.`,
        );
      } else if ((activation as { alreadyActivated?: boolean }).alreadyActivated) {
        this.logger.log(`ℹ️  Email bienvenue non renvoyé pour paymentId=${paymentId} (tenant déjà activé — idempotence)`);
      }
    } catch (err: any) {
      const msg = err?.message || err?.response?.message || '';
      if (msg.includes('already activated') || msg.includes('status: SUCCESS')) {
        this.logger.log(`✅ Tenant already activated for payment ${paymentId} (idempotent)`);
      } else {
        // ⭐ Log détaillé de l'erreur d'activation pour diagnostic.
        // L'erreur n'est PAS re-thrown pour ne pas casser le webhook FedaPay
        // (qui retryait indéfiniment). Le payment reste COMPLETED et l'activation
        // sera retentée au prochain appel verify (page confirmation).
        this.logger.error(
          `❌ ÉCHEC activation tenant pour paymentId=${paymentId}: ${msg}`,
          err?.stack,
        );
        this.logger.error(`❌ Détails erreur: code=${err?.code}, meta=${JSON.stringify(err?.meta || {})}`);
      }
    }

    return { received: true, processed: true, paymentId };
  }

  /**
   * Gère le succès d'un paiement de renouvellement
   */
  private async handleRenewalPaymentSuccess(transaction: any, billingEventId: string) {
    const paymentReference = transaction.reference || transaction.id;
    
    // Enregistrer le webhook
    await this.prisma.paymentWebhookLog.create({
      data: {
        reference: paymentReference,
        provider: 'fedapay',
        eventType: 'transaction.approved',
        processed: true,
        payload: transaction,
        metadata: {
          billingEventId,
          type: 'subscription_renewal',
        },
      },
    });

    // Récupérer l'événement de facturation existant
    const existingBillingEvent = await this.prisma.billingEvent.findUnique({
      where: { id: billingEventId },
    });

    if (!existingBillingEvent) {
      throw new BadRequestException(`Billing event not found: ${billingEventId}`);
    }

    // Mettre à jour l'événement de facturation
    const billingEvent = await this.prisma.billingEvent.update({
      where: { id: billingEventId },
      data: {
        metadata: {
          ...(existingBillingEvent.metadata as any || {}),
          transactionReference: paymentReference,
          transactionData: transaction,
          status: 'COMPLETED',
          completedAt: new Date().toISOString(),
        },
      },
    });

    // Mettre à jour l'abonnement
    if (billingEvent.subscriptionId) {
      const eventMeta = (existingBillingEvent.metadata as any) || {};
      const cycle = eventMeta.cycle === 'YEARLY' ? 'YEARLY' : 'MONTHLY';
      const days = cycle === 'YEARLY' ? 365 : 30;
      await this.prisma.subscription.update({
        where: { id: billingEvent.subscriptionId },
        data: {
          status: 'ACTIVE',
          currentPeriodStart: new Date(),
          currentPeriodEnd: new Date(Date.now() + days * 24 * 60 * 60 * 1000),
        },
      });
    }

    this.logger.log(`✅ Renewal payment completed: ${billingEventId} - Reference: ${paymentReference}`);

    return { received: true, processed: true, billingEventId };
  }

  /**
   * Gère l'échec d'un paiement FedaPay
   */
  private async handlePaymentFailure(transaction: any) {
    const paymentReference = transaction.reference || transaction.id;
    const transactionId = transaction.id || transaction.transaction_id;
    const errorMessage = transaction.error || transaction.message || transaction.status_message || 'Payment failed';
    const errorCode = transaction.error_code || transaction.code;
    
    // Log détaillé de l'échec
    this.logger.error(`❌ Payment failed - Reference: ${paymentReference}, Transaction ID: ${transactionId}`);
    this.logger.error(`❌ Error message: ${errorMessage}`);
    if (errorCode) {
      this.logger.error(`❌ Error code: ${errorCode}`);
    }
    this.logger.error(`❌ Full transaction data: ${JSON.stringify(transaction, null, 2)}`);
    
    // Enregistrer le webhook avec plus de détails
    await this.prisma.paymentWebhookLog.create({
      data: {
        reference: paymentReference,
        provider: 'fedapay',
        eventType: 'transaction.failed',
        processed: false,
        payload: transaction,
        metadata: {
          error: errorMessage,
          errorCode,
          transactionId,
          // Raisons possibles de l'échec
          possibleCauses: [
            'Callback URL inaccessible (localhost)',
            'Webhook URL inaccessible',
            'Numéro de téléphone invalide',
            'Opérateur Mobile Money non disponible',
            'Fonds insuffisants',
            'Transaction expirée',
          ],
        },
      },
    });

    this.logger.warn(`⚠️  Payment failed: ${paymentReference} - ${errorMessage}`);
    
    // Suggestions de résolution
    if (errorMessage.includes('callback') || errorMessage.includes('redirect')) {
      this.logger.error(`💡 Suggestion: Vérifier que FRONTEND_URL est accessible publiquement (utiliser ngrok en dev)`);
    }
    if (errorMessage.includes('webhook') || errorMessage.includes('notification')) {
      this.logger.error(`💡 Suggestion: Vérifier que API_URL est accessible publiquement et que le webhook est configuré dans FedaPay`);
    }
    if (errorMessage.includes('phone') || errorMessage.includes('mobile')) {
      this.logger.error(`💡 Suggestion: Vérifier que le numéro de téléphone est valide pour le sandbox FedaPay`);
    }

    const emailCfg = this.getPaymentTransactionalEmailConfig();
    if (emailCfg) {
      await this.sendOnboardingPaymentFailedEmailIfApplicable(transaction, emailCfg).catch((err: any) =>
        this.logger.error(`Échec envoi email paiement refusé: ${err?.message}`, err?.stack),
      );
    }
  }

  private async handlePaymentCanceled(transaction: any) {
    const paymentReference = transaction.reference || transaction.id;
    const transactionId = transaction.id || transaction.transaction_id;

    await this.prisma.paymentWebhookLog.create({
      data: {
        reference: paymentReference,
        provider: 'fedapay',
        eventType: 'transaction.canceled',
        processed: false,
        payload: transaction,
        metadata: {
          transactionId,
          status: 'CANCELED',
        },
      },
    });

    this.logger.warn(`⚠️  Payment canceled: ${paymentReference}`);

    const emailCfg = this.getPaymentTransactionalEmailConfig();
    if (emailCfg) {
      await this.sendOnboardingPaymentCanceledEmailIfApplicable(transaction, emailCfg).catch((err: any) =>
        this.logger.error(`Échec envoi email paiement annulé: ${err?.message}`, err?.stack),
      );
    }
  }

  private getPaymentTransactionalEmailConfig(): PaymentTransactionalEmailConfig | null {
    const noreplyFrom = (this.configService.get<string>('EMAIL_FROM_NOREPLY') || '').trim();
    const supportFrom = (this.configService.get<string>('EMAIL_FROM_SUPPORT') || '').trim();
    const frontend = (this.configService.get<string>('FRONTEND_URL') || '').trim().replace(/\/$/, '');
    if (!noreplyFrom || !supportFrom || !frontend) {
      this.logger.warn(
        'Emails transactionnels désactivés : EMAIL_FROM_NOREPLY, EMAIL_FROM_SUPPORT ou FRONTEND_URL manquant.',
      );
      return null;
    }
    return {
      noreplyFrom,
      supportFrom,
      supportEmail: supportFrom,
      siteUrl: frontend,
      portalUrl: `${frontend}/portal`,
      signupUrl: `${frontend}/signup`,
    };
  }

  private async findOnboardingPaymentForFedaPayTransaction(transaction: any) {
    const ref = transaction?.reference ?? transaction?.id;
    const rawMeta = transaction?.metadata;
    const meta =
      rawMeta && typeof rawMeta === 'object' && !Array.isArray(rawMeta)
        ? (rawMeta as Record<string, unknown>)
        : {};
    if (meta.type === 'subscription_renewal') {
      return null;
    }
    const paymentId = typeof meta.paymentId === 'string' ? meta.paymentId : undefined;
    if (paymentId) {
      const p = await this.prisma.onboardingPayment.findUnique({
        where: { id: paymentId },
        include: { draft: true },
      });
      if (p) {
        return p;
      }
    }
    if (ref) {
      return this.prisma.onboardingPayment.findFirst({
        where: { reference: String(ref) },
        include: { draft: true },
      });
    }
    return null;
  }

  /**
   * URL du site institutionnel du tenant : https://{subdomain}.{domaine}/
   * Exemple : https://cspeb-eveildafriqueeducation.academiahelm.com/
   *
   * C'est la page d'accueil publique de l'école, accessible sans authentification.
   */
  private buildTenantSiteUrl(frontendBaseUrl: string, subdomain: string | undefined | null): string {
    const fallback = frontendBaseUrl.replace(/\/$/, '');
    if (!subdomain || !String(subdomain).trim()) {
      return fallback;
    }
    try {
      const u = new URL(frontendBaseUrl);
      let host = u.hostname;
      if (host.startsWith('www.')) {
        host = host.slice(4);
      }
      return `${u.protocol}//${String(subdomain).trim().toLowerCase()}.${host}/`;
    } catch {
      return fallback;
    }
  }

  /**
   * URL de connexion au portail école du tenant.
   * Format : https://{subdomain}.{domaine}/login?portal=SCHOOL&tenant={subdomain}&school_name={encoded}
   *
   * Exemple :
   * https://cspeb-eveildafriqueeducation.academiahelm.com/login?portal=SCHOOL&tenant=cspeb-eveildafriqueeducation&school_name=Complexe%20Scolaire%20...
   *
   * Cette URL est celle obtenue quand l'utilisateur clique sur le bouton "École"
   * sur la page https://{subdomain}.{domaine}/#portails
   */
  private buildTenantPortalUrl(
    frontendBaseUrl: string,
    subdomain: string | undefined | null,
    schoolName?: string | undefined | null,
  ): string {
    const fallback = `${frontendBaseUrl.replace(/\/$/, '')}/login?portal=SCHOOL`;
    if (!subdomain || !String(subdomain).trim()) {
      return fallback;
    }
    try {
      const u = new URL(frontendBaseUrl);
      let host = u.hostname;
      if (host.startsWith('www.')) {
        host = host.slice(4);
      }
      const baseUrl = `${u.protocol}//${String(subdomain).trim().toLowerCase()}.${host}`;
      const params = new URLSearchParams({
        portal: 'SCHOOL',
        tenant: String(subdomain).trim().toLowerCase(),
      });
      if (schoolName && String(schoolName).trim()) {
        params.set('school_name', String(schoolName).trim());
      }
      return `${baseUrl}/login?${params.toString()}`;
    } catch {
      return fallback;
    }
  }

  async sendOnboardingPaymentSuccessEmail(
    paymentId: string,
    transaction: any,
    cfg: PaymentTransactionalEmailConfig,
  ) {
    const payment = await this.prisma.onboardingPayment.findUnique({
      where: { id: paymentId },
      include: { draft: true },
    });
    if (!payment?.draft) {
      return;
    }
    const draft = payment.draft;
    const to = (draft.promoterEmail || draft.email || '').trim();
    if (!to) {
      return;
    }
    const payMeta = (payment.metadata as Record<string, unknown>) || {};
    const firstSub =
      typeof payMeta.firstTenantSubdomain === 'string' ? payMeta.firstTenantSubdomain : undefined;
    // ⭐ loginUrl = URL de connexion directe au portail école avec paramètres.
    // Format : https://{subdomain}.{domaine}/login?portal=SCHOOL&tenant={subdomain}&school_name={encoded}
    // siteUrl = URL du site institutionnel (page d'accueil publique).
    // Format : https://{subdomain}.{domaine}/
    const loginUrl = this.buildTenantPortalUrl(cfg.siteUrl, firstSub, draft.schoolName);
    const tenantSiteUrl = this.buildTenantSiteUrl(cfg.siteUrl, firstSub);
    const snap = (draft.priceSnapshot as Record<string, unknown>) || {};

    // ⭐ Déterminer le nom affichable du plan.
    // On ne fait PLUS confiance à snap.planName car il peut contenir un ancien
    // nom périmé (ex: "Plan Mensuel - 1 École" pour les drafts créés avant la
    // migration vers SEED/GROW/LEAD/NETWORK).
    //
    // Stratégie (par ordre de priorité) :
    //   1. Fetch DB pricing_plans par planId (le plus fiable)
    //   2. Fetch DB pricing_plans par planCode
    //   3. Conversion planCode → nom affichable via map hardcodée
    //   4. Fallback "Academia Helm"
    //
    // On ajoute aussi la range d'élèves (ex: "Helm Essentiel · 1 à 50 élèves").
    // ⭐ Pricing mis à jour — août 2026
    const planDisplayMap: Record<string, { name: string; range: string }> = {
      SEED: { name: 'Helm Essentiel', range: '1 à 50 élèves' },
      GROW: { name: 'Helm Croissance', range: '51 à 150 élèves' },
      LEAD: { name: 'Helm Performance', range: '151 à 400 élèves' },
      NETWORK: { name: 'Helm Institution', range: '401 élèves et plus' },
    };

    let planName = 'Academia Helm';
    let planRange = '';

    // 1. Fetch DB par planId (le plus fiable)
    const snapPlanId = typeof snap.planId === 'string' ? snap.planId : undefined;
    const snapPlanCode = typeof snap.planCode === 'string' ? snap.planCode : undefined;
    try {
      const dbPlan = snapPlanId
        ? await this.prisma.pricingPlan.findUnique({
            where: { id: snapPlanId },
            select: { code: true, name: true, studentMin: true, studentMax: true },
          })
        : snapPlanCode
          ? await this.prisma.pricingPlan.findFirst({
              where: { code: snapPlanCode },
              select: { code: true, name: true, studentMin: true, studentMax: true },
            })
          : null;
      if (dbPlan?.name) {
        planName = dbPlan.name;
        // Construire la range d'élèves
        const min = dbPlan.studentMin ?? 0;
        const max = dbPlan.studentMax;
        if (max) {
          planRange = `${min} à ${max} élèves`;
        } else if (min > 0) {
          planRange = `${min} élèves et plus`;
        }
      } else if (snapPlanCode && planDisplayMap[snapPlanCode.toUpperCase()]) {
        // 2. Fallback : conversion planCode → nom affichable
        const mapped = planDisplayMap[snapPlanCode.toUpperCase()];
        planName = mapped.name;
        planRange = mapped.range;
      }
    } catch (err: any) {
      this.logger.warn(`⚠️  Could not fetch pricing plan from DB: ${err.message}. Using fallback.`);
      if (snapPlanCode && planDisplayMap[snapPlanCode.toUpperCase()]) {
        const mapped = planDisplayMap[snapPlanCode.toUpperCase()];
        planName = mapped.name;
        planRange = mapped.range;
      }
    }

    // Format final : "Helm Essentiel" ou "Helm Essentiel · 1 à 50 élèves"
    const plan = planRange ? `${planName} · ${planRange}` : planName;
    const links = {
      siteUrl: cfg.siteUrl,
      portalUrl: cfg.portalUrl,
      signupUrl: cfg.signupUrl,
      supportEmail: cfg.supportEmail,
    };
    const tmpl = emailTemplates.paymentSuccess(links, {
      promoteurPrenom: draft.promoterFirstName || draft.email?.split('@')[0] || 'Promoteur',
      etablissementNom: draft.schoolName,
      plan,
      transactionRef: String(transaction.reference || transaction.id || payment.reference),
      // ⭐ Flux espèces (mode YEHI OR Tech / signature de contrat) : le libellé
      //    de la référence s'adapte — même email, même template que le flux
      //    self-service FedaPay.
      referenceLabel: payment.provider === 'cash' ? 'Référence de paiement' : undefined,
      // ⭐ Utiliser payment.amount (montant RÉEL stocké en DB) et NON
      // transaction.amount (qui peut être plafonné à 20000 en sandbox FedaPay).
      montant: Number(payment.amount) || 0,
      loginUrl,
      tenantSiteUrl,
      email: to,
      motDePasse: null,
    });
    await this.emailService.sendEmail({
      to,
      from: cfg.noreplyFrom,
      subject: tmpl.subject,
      html: tmpl.html,
    });
  }

  private async sendOnboardingPaymentFailedEmailIfApplicable(
    transaction: any,
    cfg: PaymentTransactionalEmailConfig,
  ) {
    const pay = await this.findOnboardingPaymentForFedaPayTransaction(transaction);
    if (!pay?.draft) {
      return;
    }
    const draft = pay.draft;
    const to = (draft.promoterEmail || draft.email || '').trim();
    if (!to) {
      return;
    }
    const links = {
      siteUrl: cfg.siteUrl,
      portalUrl: cfg.portalUrl,
      signupUrl: cfg.signupUrl,
      supportEmail: cfg.supportEmail,
    };
    const tmpl = emailTemplates.paymentFailed(links, {
      promoteurPrenom: draft.promoterFirstName || 'Bonjour',
      etablissementNom: draft.schoolName,
      transactionRef: String(transaction.reference || transaction.id || pay.reference),
      montant: Number(transaction.amount ?? pay.amount) || 0,
      retryUrl: cfg.signupUrl,
    });
    await this.emailService.sendEmail({
      to,
      from: cfg.supportFrom,
      subject: tmpl.subject,
      html: tmpl.html,
    });
  }

  private async sendOnboardingPaymentCanceledEmailIfApplicable(
    transaction: any,
    cfg: PaymentTransactionalEmailConfig,
  ) {
    const pay = await this.findOnboardingPaymentForFedaPayTransaction(transaction);
    if (!pay?.draft) {
      return;
    }
    const draft = pay.draft;
    const to = (draft.promoterEmail || draft.email || '').trim();
    if (!to) {
      return;
    }
    const links = {
      siteUrl: cfg.siteUrl,
      portalUrl: cfg.portalUrl,
      signupUrl: cfg.signupUrl,
      supportEmail: cfg.supportEmail,
    };
    const tmpl = emailTemplates.paymentCanceled(links, {
      promoteurPrenom: draft.promoterFirstName || 'Bonjour',
      etablissementNom: draft.schoolName,
      retryUrl: cfg.signupUrl,
    });
    await this.emailService.sendEmail({
      to,
      from: cfg.noreplyFrom,
      subject: tmpl.subject,
      html: tmpl.html,
    });
  }
}
