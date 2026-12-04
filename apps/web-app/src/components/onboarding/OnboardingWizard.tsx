/**
 * ============================================================================
 * ONBOARDING WIZARD - WIZARD 4 PHASES
 * ============================================================================
 * 
 * Composant React pour l'onboarding complet en 4 phases :
 * 1. Établissement (nom, type, pays, ville, téléphone, email, bilingue, logo)
 * 2. Promoteur (nom, prénom, téléphone, email, password + credentials plateforme YEHI OR Tech)
 * 3. Plan & Options (plan SEED/GROW/LEAD/NETWORK, paiement espèces marqué)
 * 4. Contrat d'abonnement (signature + création de l'école)
 * 5. Écran de succès (école créée, URL du portail)
 *
 * ⭐ MODE PAR DÉFAUT : YEHI OR TECH (création par l'équipe YEHI OR Tech).
 *    Le mode self-service (OTP + paiement FedaPay en ligne) est VERROUILLÉ :
 *    - masqué dans l'UI (le sélecteur de mode n'apparaît plus) ;
 *    - le backend le rejette aussi (ENABLE_SELF_SIGNUP ≠ 'true').
 *    Pour le réactiver : NEXT_PUBLIC_ENABLE_SELF_SIGNUP=true (frontend)
 *    + ENABLE_SELF_SIGNUP=true (api-server).
 * ============================================================================
 */

'use client';

import { useState, useEffect } from 'react';
import Link from 'next/link';
import {
  Building,
  User,
  CreditCard,
  CheckCircle,
  ArrowRight,
  ArrowLeft,
  Loader,
  AlertCircle,
  Check,
  X,
  Eye,
  EyeOff,
  Globe,
  Languages,
  School,
  Calendar,
  Clock,
  Upload,
  X as XIcon,
  AlertTriangle,
  Trash2,
  RotateCcw,
  MessageSquare,
  Phone,
  Briefcase,
  DollarSign,
  Sparkles,
  TrendingDown,
  GraduationCap,
  Compass,
  Send,
  Crown,
  Lock,
  FileText,
  Building2 as Building2Icon,
  Plus as PlusIcon,
  Trash2 as TrashIcon,
} from 'lucide-react';
import { HELM_PLANS, BILINGUAL_ADDON, HELM_ACTIVATION_FEE, fetchPricingPlans, getGroupActivationTiers, type DynamicPricingPlan } from '@/lib/services/HelmPricingService';
import { formatCurrency } from '@/lib/utils';
import { compressImageFileToDataUrl } from '@/lib/media';
import FedaPayCheckout from './FedaPayCheckout';
import OnboardingAnimation from './OnboardingAnimation';
import ContractStep from './ContractStep';

// ⭐ Paiement échelonné par tranches (espèces — mode YEHI OR Tech).
//    Saisi à l'étape 3, repris dans le contrat (Article 4) à l'étape 4.
interface InstallmentDraft {
  label: string;
  amount: number | '';
  dueDate: string; // ISO — vide = à la signature (acompte)
}
const MAX_INSTALLMENTS = 5;
const defaultInstallments = (): InstallmentDraft[] => [
  { label: 'Acompte à la signature', amount: '', dueDate: '' },
  { label: 'Tranche 2', amount: '', dueDate: '' },
  { label: 'Tranche 3', amount: '', dueDate: '' },
];

/**
 * ⭐ Décision promoteur 02/12/2026 : le TYPE d'établissement est « École »
 * (SCHOOL) pour TOUTES les écoles de la plateforme — maternelle seule,
 * primaire seul, secondaire seul ou les trois à la fois. La question posée
 * ci-dessous concerne donc les NIVEAUX SCOLAIRES à activer à la création
 * (les valeurs maternelle/primaire/secondaire/mixte restent envoyées telles
 * quelles au backend, qui s'en sert UNIQUEMENT pour pré-remplir les niveaux
 * et stocke type='SCHOOL').
 */
const SCHOOL_TYPE_LABELS: Record<string, string> = {
  maternelle: 'Maternelle uniquement',
  primaire: 'Primaire uniquement',
  secondaire: 'Secondaire uniquement',
  mixte: 'Tous les niveaux (Maternelle → Secondaire)',
};
const schoolTypeLabel = (v?: string | null): string =>
  (v && SCHOOL_TYPE_LABELS[v.toLowerCase()]) || v || '—';

interface OnboardingData {
  // Phase 1: Établissement
  schoolName: string;
  schoolType: string;
  city: string;
  country: string;
  phone: string;
  email: string;
  bilingual: boolean;
  estimatedStudentCount: number;
  // ⭐ MULTI-ÉCOLES dès le signup : écoles annexes du même promoteur —
  //    chacune a son PROPRE nom et sa PROPRE ville (quartier/ville différente)
  //    et sera créée comme un tenant isolé (miroir mono-école).
  annexes: { name: string; city?: string }[];
  logoUrl?: string;
  /** Sous-domaine personnalisé (ex: mon-ecole → mon-ecole.academiahelm.com) */
  preferredSubdomain?: string;

  // Phase 2: Promoteur
  firstName: string;
  lastName: string;
  promoterPhone: string;
  promoterEmail: string;
  password: string;
  confirmPassword: string;
  otp: string;

  // Phase 3: Plan
  planCode: string;
  billingPeriod: 'monthly' | 'yearly';

  // Draft ID
  draftId?: string;
}

interface FormErrors {
  [key: string]: string;
}

// ⭐ VERROUILLAGE DU MODE SELF-SERVICE : désactivé par défaut.
//    NEXT_PUBLIC_ENABLE_SELF_SIGNUP=true pour le réactiver (dev / futur).
//    Par défaut, seul le mode YEHI OR Tech est proposé.
const SELF_SIGNUP_ENABLED = process.env.NEXT_PUBLIC_ENABLE_SELF_SIGNUP === 'true';

export default function OnboardingWizard() {
  const [step, setStep] = useState(1);
  const [isSubmitting, setIsSubmitting] = useState(false);
  const [errors, setErrors] = useState<FormErrors>({});
  const [showPassword, setShowPassword] = useState(false);
  const [showConfirmPassword, setShowConfirmPassword] = useState(false);
  const [otpSent, setOtpSent] = useState(false);
  const [otpVerified, setOtpVerified] = useState(false);
  const [otpCode, setOtpCode] = useState<string | null>(null); // Code OTP affiché en dev
  const [otpMethod, setOtpMethod] = useState<'sms' | 'voice' | 'whatsapp' | 'email'>('sms'); // Méthode d'envoi OTP
  const [showMethodPicker, setShowMethodPicker] = useState(false); // ⭐ Afficher le sélecteur de méthode après clic sur "Envoyer le code"
  const [otpExpiresAt, setOtpExpiresAt] = useState<Date | null>(null); // Expiration OTP
  const [resendCooldown, setResendCooldown] = useState(0); // Compteur pour renvoyer l'OTP (en secondes)
  const [showCheckout, setShowCheckout] = useState(false); // Afficher le checkout intégré
  const [checkoutData, setCheckoutData] = useState<{
    public_key: string;
    transaction: { amount: number; description: string }; // currency n'est PAS dans transaction pour le checkout intégré
    customer: { email: string; lastname: string; firstname?: string; phone_number?: string };
    transactionId?: string; // ID de la transaction FedaPay
    paymentId?: string; // ID du paiement dans notre base
  } | null>(null); // Données pour le checkout intégré (conformes à la doc FedaPay)
  const [isUploadingLogo, setIsUploadingLogo] = useState(false); // État de l'upload du logo
  const [logoPreview, setLogoPreview] = useState<string | null>(null); // Aperçu du logo

  // ⭐ MODE DE CRÉATION : 'yehi-or-tech' (YEHI OR Tech crée l'école — MODE PAR
  //    DÉFAUT, le seul visible) ou 'self-service' (verrouillé derrière
  //    NEXT_PUBLIC_ENABLE_SELF_SIGNUP). En mode yehi-or-tech : pas d'OTP,
  //    validation des credentials plateforme, paiement en espèces marqué
  //    payé, puis signature du contrat.
  const [creationMode, setCreationMode] = useState<'self-service' | 'yehi-or-tech'>(
    SELF_SIGNUP_ENABLED ? 'self-service' : 'yehi-or-tech'
  );
  // ⭐ Credentials admin back-office (pour mode 'yehi-or-tech')
  const [adminEmail, setAdminEmail] = useState('');
  const [adminPassword, setAdminPassword] = useState('');
  const [adminVerified, setAdminVerified] = useState(false);
  const [adminDisplayName, setAdminDisplayName] = useState<string | null>(null);
  const [isValidatingAdmin, setIsValidatingAdmin] = useState(false);
  // ⭐ Paiement en espèces (mode yehi-or-tech) : cases marquées par l'agent
  //    (paiement intégral) OU échéancier de tranches (paiement échelonné)
  const [paymentMarked, setPaymentMarked] = useState<{
    subscriptionPaid: boolean;
    bilingualPaid: boolean;
    paymentPlan: 'full' | 'installments';
    installments: InstallmentDraft[];
    downPaymentReceived: boolean;
  }>({
    subscriptionPaid: false,
    bilingualPaid: false,
    paymentPlan: 'full',
    installments: defaultInstallments(),
    downPaymentReceived: false,
  });
  // ⭐ Résultat de la création (écran de succès)
  const [creationResult, setCreationResult] = useState<{
    schoolName: string;
    subdomain?: string;
    hostname?: string;
    portalUrl?: string;
    contractUrl?: string;
    // ⭐ État réel du sous-domaine (created / partial / failed / not_configured)
    domainStatus?: string;
    // ⭐ Reçus d'encaissement + facture émis automatiquement à la signature
    //    (numéros REC-AH / FAC-AH — PDF joints à l'email du promoteur).
    receiptNumbers?: string[];
    invoiceNumber?: string | null;
  } | null>(null);
  const [passwordStrength, setPasswordStrength] = useState<{
    score: number; // 0-4
    label: string; // 'Très faible', 'Faible', 'Moyen', 'Fort', 'Très fort'
    color: string; // Couleur de l'indicateur
  }>({ score: 0, label: '', color: 'gray' });
  const [passwordFocused, setPasswordFocused] = useState(false); // Suivre si le champ password est focus
  const [paymentUrl, setPaymentUrl] = useState<string | null>(null);
  const [priceCalculation, setPriceCalculation] = useState<{
    monthly: {
    basePrice: number;
    bilingualPrice: number;
    total: number;
    } | null;
    yearly: {
      basePrice: number;
      bilingualPrice: number;
      total: number;
    } | null;
    isLoading: boolean;
    error: string | null;
  }>({
    monthly: null,
    yearly: null,
    isLoading: false,
    error: null,
  });
  const [initialPayment, setInitialPayment] = useState<number | null>(null);
  const [pricingPlans, setPricingPlans] = useState<DynamicPricingPlan[]>([]);
  const [showDraftChoiceModal, setShowDraftChoiceModal] = useState(false);
  const [existingDraftInfo, setExistingDraftInfo] = useState<{
    id: string;
    status: string;
    data?: any;
  } | null>(null);
  const [showDeleteConfirmModal, setShowDeleteConfirmModal] = useState(false);
  const [showDraftRestoreBanner, setShowDraftRestoreBanner] = useState(false);
  const [pendingDraftInfo, setPendingDraftInfo] = useState<{
    id: string;
    data?: any;
  } | null>(null);

  const [subdomainSuggestions, setSubdomainSuggestions] = useState<{ subdomain: string; available: boolean }[]>([]);
  const [subdomainSuggestionsLoading, setSubdomainSuggestionsLoading] = useState(false);
  const [subdomainCheckStatus, setSubdomainCheckStatus] = useState<'idle' | 'checking' | 'available' | 'taken' | 'invalid'>('idle');

  // État initial vide - ne pas charger automatiquement les données
  const [data, setData] = useState<OnboardingData>({
    schoolName: '',
    schoolType: '',
    city: '',
    country: 'Bénin',
    phone: '',
    email: '',
    bilingual: false,
    estimatedStudentCount: 0,
    annexes: [],
    firstName: '',
    lastName: '',
    promoterPhone: '',
    promoterEmail: '',
    password: '',
    confirmPassword: '',
    otp: '',
    planCode: 'SEED',
    billingPeriod: 'yearly', // Contrat Article 4 : facturation annuelle uniquement
    preferredSubdomain: '',
  });

  // ⭐ MULTI-ÉCOLES : nombre d'établissements déclarés (1 école principale +
  //    N annexes valides). Source unique du facteur de facturation — chaque
  //    école paie sa propre souscription (activation + annuel + bilingue).
  //    ⭐ Plafond libre-service : 3 annexes (4 écoles) — au-delà, tarification
  //    négociée (le backend bloque selectPlan dès la 5e école).
  const MAX_ANNEXES = 3;
  const annexSchoolsCount = Math.max(1, 1 + (data.annexes || []).filter((a) => String(a?.name || '').trim().length >= 2).length);
  // Annexes nettoyées (transmises au draft + au contrat)
  const annexCleanList = (data.annexes || [])
    .map((a) => ({ name: String(a?.name || '').trim(), city: a?.city ? String(a.city).trim() : undefined }))
    .filter((a) => a.name.length >= 2);
  // ⭐ Barème progressif du coût d'activation (contrat Article 4) : total
  //    d'activation du groupe — 1re école plein tarif (500 000 F CFA),
  //    2e −15 % (425 000), 3e −20 % (400 000), 4e −25 % (375 000).
  //    (annexSchoolsCount ≤ 4 : plafond du wizard ; fallback défensif × N.)
  const activationTiers = getGroupActivationTiers(annexSchoolsCount, HELM_ACTIVATION_FEE);
  const groupActivationTotal = activationTiers.total ?? HELM_ACTIVATION_FEE * annexSchoolsCount;

  // ⭐ Lire les query params au montage (?plan=seed&bilingual=true)
  //    Permet à la page /tarification de pré-remplir l'onboarding quand
  //    l'utilisateur clique sur "Choisir" un plan ou "Ajouter l'option" bilingue.
  useEffect(() => {
    if (typeof window === 'undefined') return;
    const params = new URLSearchParams(window.location.search);
    const bilingualParam = params.get('bilingual');
    const planParam = params.get('plan');

    if (bilingualParam === 'true') {
      setData((prev) => ({ ...prev, bilingual: true }));
    }
    if (planParam) {
      const planUpper = planParam.toUpperCase();
      if (['SEED', 'GROW', 'LEAD', 'NETWORK'].includes(planUpper)) {
        setData((prev) => ({ ...prev, planCode: planUpper }));
      }
    }
  }, []);

  // ⭐ NOTE : plus de persistance localStorage « onboarding-draft » — elle était
  //    écrite 4× mais jamais relue (persistance morte). La reprise de
  //    l'inscription passe par la détection serveur du draft par email
  //    (bannière « Un brouillon a été trouvé » + modal).

  // Vérifier si un draft existe pour l'email quand l'utilisateur saisit l'email
  useEffect(() => {
    // Ne vérifier que si on est à l'étape 1 et que l'email est valide
    if (step !== 1 || !data.email || !data.email.includes('@')) {
      // Si l'email n'est plus valide, cacher la bannière
      if (!data.email || !data.email.includes('@')) {
        setShowDraftRestoreBanner(false);
        setPendingDraftInfo(null);
      }
      return;
    }

    // Ne pas vérifier si on a déjà un draftId (pour éviter les vérifications inutiles)
    if (data.draftId) {
      return;
    }

    // Debounce : attendre 1 seconde après la dernière modification
    const timeoutId = setTimeout(async () => {
      try {
        // Encoder l'email pour l'URL
        const encodedEmail = encodeURIComponent(data.email);
        const response = await fetch(`/api/onboarding/draft/check/${encodedEmail}`);
        
        if (response.ok) {
          const result = await response.json();
          
          if (result.exists && result.draft) {
            // Un draft existe pour cet email
            setPendingDraftInfo({
              id: result.draft.id,
              data: result.draft,
            });
            setShowDraftRestoreBanner(true);
          } else {
            // Aucun draft pour cet email
            setShowDraftRestoreBanner(false);
            setPendingDraftInfo(null);
          }
        }
      } catch (error) {
        console.error('Erreur lors de la vérification du draft:', error);
        // En cas d'erreur, ne pas afficher la bannière
        setShowDraftRestoreBanner(false);
        setPendingDraftInfo(null);
      }
    }, 1000); // Debounce de 1 seconde

    // Nettoyer le timeout si l'email change avant la fin du délai
    return () => clearTimeout(timeoutId);
  }, [data.email, step, data.draftId]); // Vérifier quand l'email change

  // ⭐ Plus besoin de générer le planCode à partir de estimatedStudentCount :
  // l'utilisateur sélectionne directement son plan (SEED / GROW / LEAD) sur
  // l'étape 3, ce qui remplit planCode ET estimatedStudentCount simultanément.

  // Charger les plans dynamiques depuis l'API au montage
  useEffect(() => {
    const loadPlans = async () => {
      const plans = await fetchPricingPlans();
      setPricingPlans(plans);
      // L'initial fee vient du plan SEED par défaut
      const seedPlan = plans.find(p => p.code === 'SEED');
      if (seedPlan) {
        setInitialPayment(seedPlan.initialFee);
      }
    };
    loadPlans();
  }, []);

  // Calculer les prix dynamiquement depuis les plans (pas d'API call — tout est en mémoire)
  useEffect(() => {
    if (step >= 3 && data.planCode && pricingPlans.length > 0) {
      calculatePrices();
    }
  }, [data.estimatedStudentCount, data.bilingual, data.planCode, data.billingPeriod, step, pricingPlans]);

  // Mettre à jour le code téléphonique quand le pays change
  useEffect(() => {
    // Le placeholder des champs téléphone sera automatiquement mis à jour
  }, [data.country]);

  // Charger les propositions de sous-domaine quand le nom d'établissement change
  useEffect(() => {
    if (step !== 1 || !data.schoolName || data.schoolName.trim().length < 2) {
      setSubdomainSuggestions([]);
      return;
    }
    const t = setTimeout(async () => {
      setSubdomainSuggestionsLoading(true);
      try {
        const res = await fetch(`/api/onboarding/subdomain/suggest?schoolName=${encodeURIComponent(data.schoolName.trim())}`);
        if (res.ok) {
          const json = await res.json();
          setSubdomainSuggestions(json.suggestions || []);
        } else {
          setSubdomainSuggestions([]);
        }
      } catch {
        setSubdomainSuggestions([]);
      } finally {
        setSubdomainSuggestionsLoading(false);
      }
    }, 500);
    return () => clearTimeout(t);
  }, [data.schoolName, step]);

  // Vérifier la disponibilité du sous-domaine saisi (debounce)
  useEffect(() => {
    const raw = (data.preferredSubdomain || '').trim().toLowerCase();
    if (!raw) {
      setSubdomainCheckStatus('idle');
      return;
    }
    if (raw.length < 3) {
      setSubdomainCheckStatus('invalid');
      return;
    }
    if (!/^[a-z0-9-]+$/.test(raw) || raw.startsWith('-') || raw.endsWith('-') || raw.includes('--')) {
      setSubdomainCheckStatus('invalid');
      return;
    }
    const t = setTimeout(async () => {
      setSubdomainCheckStatus('checking');
      try {
        const res = await fetch(`/api/onboarding/subdomain/check/${encodeURIComponent(raw)}`);
        const json = await res.json();
        if (json.available) setSubdomainCheckStatus('available');
        else if (json.error) setSubdomainCheckStatus('invalid');
        else setSubdomainCheckStatus('taken');
      } catch {
        setSubdomainCheckStatus('idle');
      }
    }, 400);
    return () => clearTimeout(t);
  }, [data.preferredSubdomain]);

  // Gérer le compteur pour renvoyer l'OTP
  useEffect(() => {
    if (resendCooldown <= 0) return;

    const timer = setTimeout(() => {
      setResendCooldown(resendCooldown - 1);
    }, 1000);
    return () => clearTimeout(timer);
  }, [resendCooldown]);

  // Vérifier les règles du mot de passe
  const checkPasswordRules = (password: string) => {
    if (!password) {
      return {
        minLength: false,
        hasLowercase: false,
        hasUppercase: false,
        hasNumbers: false,
        hasSpecialChars: false,
        hasThreeOfFour: false,
        noConsecutiveChars: false,
        isValid: false,
      };
    }

    const minLength = password.length >= 8;
    const hasLowercase = /[a-z]/.test(password);
    const hasUppercase = /[A-Z]/.test(password);
    const hasNumbers = /[0-9]/.test(password);
    const hasSpecialChars = /[!@#$%^&*(),.?":{}|<>]/.test(password);
    
    // Vérifier qu'au moins 3 des 4 types sont présents
    const typeCount = [hasLowercase, hasUppercase, hasNumbers, hasSpecialChars].filter(Boolean).length;
    const hasThreeOfFour = typeCount >= 3;
    
    // Vérifier qu'il n'y a pas plus de 2 caractères identiques consécutifs
    const noConsecutiveChars = !/(.)\1{2,}/.test(password);
    
    const isValid = minLength && hasThreeOfFour && noConsecutiveChars;

    return {
      minLength,
      hasLowercase,
      hasUppercase,
      hasNumbers,
      hasSpecialChars,
      hasThreeOfFour,
      noConsecutiveChars,
      isValid,
    };
  };

  // Calculer la force du mot de passe
  const calculatePasswordStrength = (password: string) => {
    if (!password) {
      setPasswordStrength({ score: 0, label: '', color: 'gray' });
      return;
    }

    const rules = checkPasswordRules(password);
    
    // Calculer un score basé sur les règles
    let score = 0;
    if (rules.minLength) score++;
    if (rules.hasThreeOfFour) score++;
    if (rules.noConsecutiveChars) score++;
    if (rules.hasLowercase && rules.hasUppercase && rules.hasNumbers && rules.hasSpecialChars) score++;
    
    // Limiter le score à 4 (0-4)
    score = Math.min(score, 4);
    
    // Déterminer le label et la couleur
    let label = '';
    let color = 'gray';
    
    if (score === 0) {
      label = '';
      color = 'gray';
    } else if (score === 1) {
      label = 'Très faible';
      color = 'red';
    } else if (score === 2) {
      label = 'Faible';
      color = 'orange';
    } else if (score === 3) {
      label = 'Moyen';
      color = 'yellow';
    } else if (score === 4) {
      label = 'Fort';
      color = 'green';
    }
    
    setPasswordStrength({ score, label, color });
  };

  // Mettre à jour la force du mot de passe quand il change
  useEffect(() => {
    if (step === 2) {
      calculatePasswordStrength(data.password);
      
      // Vérifier que le draft existe toujours (peut avoir expiré)
      if (data.draftId) {
        fetch(`/api/onboarding/draft?draftId=${data.draftId}`)
          .then(res => {
            if (!res.ok && res.status === 404) {
              setErrors({ 
                submit: 'Votre session d\'inscription a expiré (4 heures d\'inactivité). Veuillez recommencer depuis l\'étape 1.' 
              });
            }
          })
          .catch(() => {
            // Ignorer les erreurs de réseau silencieusement
          });
      }
    }
  }, [data.password, step, data.draftId]);

  // Fonction pour obtenir le code téléphonique selon le pays
  // ⭐ Batch 212 — sous-région : les 7 pays + longueur nationale exacte
  // (BJ 10 · TG 8 · CI 10 · SN 9 · ML 8 · NE 8 · BF 8 chiffres)
  const COUNTRY_PHONE_SPECS_WIZARD: { [key: string]: { prefix: string; nationalLength: number } } = {
    'Bénin': { prefix: '+229', nationalLength: 10 },
    'Togo': { prefix: '+228', nationalLength: 8 },
    'Côte d\'Ivoire': { prefix: '+225', nationalLength: 10 },
    'Sénégal': { prefix: '+221', nationalLength: 9 },
    'Mali': { prefix: '+223', nationalLength: 8 },
    'Niger': { prefix: '+227', nationalLength: 8 },
    'Burkina Faso': { prefix: '+226', nationalLength: 8 },
  };

  const getCountryPhoneCode = (country: string): string => {
    const spec = COUNTRY_PHONE_SPECS_WIZARD[country];
    return spec?.prefix || '+229'; // Par défaut Bénin
  };

  /** Longueur du numéro NATIONAL du pays (hors indicatif) — validation par pays. */
  const getCountryPhoneLength = (country: string): number => {
    return COUNTRY_PHONE_SPECS_WIZARD[country]?.nationalLength || 10;
  };

  // Fonction pour normaliser le numéro de téléphone
  const normalizePhoneNumber = (phone: string, country: string): string => {
    if (!phone) return phone;
    
    // Nettoyer le numéro (supprimer espaces, tirets, etc.)
    const cleaned = phone.trim().replace(/[\s\-\(\)]/g, '');
    
    // Si le numéro commence déjà par un code pays, le retourner tel quel
    if (cleaned.startsWith('+')) {
      return cleaned;
    }
    
    // Obtenir le code du pays
    const countryCode = getCountryPhoneCode(country);
    
    // Si le numéro commence par le code sans le +, l'ajouter
    const codeWithoutPlus = countryCode.substring(1);
    if (cleaned.startsWith(codeWithoutPlus)) {
      return '+' + cleaned;
    }
    
    // Sinon, ajouter le code du pays
    return countryCode + cleaned;
  };

  const calculatePrices = async () => {
    if (!data.planCode) {
      return;
    }

    // ⭐ Utiliser les valeurs du CONTRAT (HELM_PLANS), pas de la DB
    //    La DB peut avoir d'anciennes valeurs non mises à jour.
    //    Le contrat est la source de vérité.
    const planKey = data.planCode as keyof typeof HELM_PLANS;
    const plan = HELM_PLANS[planKey];
    if (!plan) {
      setPriceCalculation(prev => ({ ...prev, isLoading: false, error: 'Plan introuvable' }));
      return;
    }

    // ⭐ Frais d'activation : 500 000 FCFA (uniforme, contrat Article 4)
    setInitialPayment(HELM_ACTIVATION_FEE);

    // Prix de base annuel (contrat : pas d'option mensuelle)
    const yearlyBase = plan.annualPrice;

    // Prix de l'option bilingue — dynamique (pricing_plans via API publique,
    // tarif central piloté depuis le back-office), fallback BILINGUAL_ADDON
    // (10 000 F CFA/mois de référence → 100 000 F CFA/an, 2 mois offerts)
    const bilingualYearly = data.bilingual
      ? Number(
          pricingPlans.find((p: any) => p.code === data.planCode)?.bilingualYearly
            ?? BILINGUAL_ADDON.annual
            ?? 100000,
        )
      : 0;

    setPriceCalculation({
      monthly: {
        basePrice: 0,
        bilingualPrice: 0,
        total: 0,
      },
      yearly: {
        basePrice: yearlyBase,
        bilingualPrice: bilingualYearly,
        total: yearlyBase + bilingualYearly,
      },
      isLoading: false,
      error: null,
    });
  };

  const validateStep = (stepNumber: number): boolean => {
    const newErrors: FormErrors = {};

    if (stepNumber === 1) {
      if (!data.schoolName.trim()) newErrors.schoolName = 'Le nom de l\'établissement est requis';
      if (!data.schoolType) newErrors.schoolType = 'Les niveaux scolaires sont requis';
      if (!data.country) newErrors.country = 'Le pays est requis';
      if (!data.city) newErrors.city = 'La ville est requise';
      if (!data.phone.trim()) {
        newErrors.phone = 'Le téléphone est requis';
      } else {
        // Normaliser le numéro avec le code du pays
        const normalizedPhone = normalizePhoneNumber(data.phone, data.country);
        const countryCode = getCountryPhoneCode(data.country);
        const codeWithoutPlus = countryCode.substring(1);

        // ⭐ Batch 212 — validation par PAYS : longueur nationale exacte
        // (Bénin/Côte d'Ivoire 10 · Sénégal 9 · Togo/Mali/Niger/Burkina 8)
        const nationalLength = getCountryPhoneLength(data.country);
        const phoneRegex = new RegExp(`^\\${countryCode}\\d{${nationalLength}}$`);
        const cleanedPhone = normalizedPhone.replace(/[\s\-\(\)]/g, '');

        if (!phoneRegex.test(cleanedPhone)) {
          // Vérifier si c'est juste les chiffres nationaux sans le code
          const digitsOnly = cleanedPhone.replace(/\D/g, '');
          if (digitsOnly.length === nationalLength) {
            // C'est valide, on normalisera lors de la soumission
          } else if (cleanedPhone.startsWith(countryCode) && digitsOnly.length === codeWithoutPlus.length + nationalLength) {
            // Format correct avec code pays
          } else {
            newErrors.phone = `Le numéro doit contenir ${nationalLength} chiffres après l'indicatif ${countryCode} (format: ${countryCode}${'X'.repeat(nationalLength)} ou juste ${'X'.repeat(nationalLength)})`;
          }
        }
      }
      if (!data.email.trim()) newErrors.email = 'L\'email est requis';
      if (data.email && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(data.email)) {
        newErrors.email = 'Format d\'email invalide';
      }
      const sub = (data.preferredSubdomain || '').trim();
      if (sub) {
        if (subdomainCheckStatus === 'checking') {
          newErrors.preferredSubdomain = 'Vérification du sous-domaine en cours...';
        } else if (subdomainCheckStatus === 'taken') {
          newErrors.preferredSubdomain = 'Ce sous-domaine est déjà utilisé. Choisissez-en un autre.';
        } else if (subdomainCheckStatus === 'invalid' || (sub.length > 0 && sub.length < 3)) {
          newErrors.preferredSubdomain = 'Sous-domaine invalide (min. 3 caractères, lettres minuscules, chiffres, tirets).';
        }
      }
    }

    if (stepNumber === 2) {
      if (!data.firstName.trim()) newErrors.firstName = 'Le prénom est requis';
      if (!data.lastName.trim()) newErrors.lastName = 'Le nom est requis';
      if (!data.promoterEmail.trim()) newErrors.promoterEmail = 'L\'email est requis';
      if (data.promoterEmail && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(data.promoterEmail)) {
        newErrors.promoterEmail = 'Format d\'email invalide';
      }
      if (!data.promoterPhone.trim()) {
        newErrors.promoterPhone = 'Le téléphone est requis';
      } else {
        // ⭐ Batch 212 — validation par PAYS : longueur nationale exacte
        const digitsOnly = data.promoterPhone.replace(/\D/g, '');
        const countryCode = getCountryPhoneCode(data.country);
        const codeDigits = countryCode.substring(1); // Code sans le +
        const nationalLength = getCountryPhoneLength(data.country);

        // Si le numéro commence par le code pays, vérifier la longueur nationale après
        if (digitsOnly.startsWith(codeDigits) && digitsOnly.length === codeDigits.length + nationalLength) {
          // Format correct avec code pays
        } else if (digitsOnly.length === nationalLength) {
          // Format correct sans code pays (sera ajouté automatiquement)
        } else {
          newErrors.promoterPhone = `Le numéro doit contenir ${nationalLength} chiffres après l'indicatif ${countryCode} (format: ${countryCode}${'X'.repeat(nationalLength)} ou juste ${'X'.repeat(nationalLength)})`;
        }
      }
      if (!data.password) {
        newErrors.password = 'Le mot de passe est requis';
      } else {
        const passwordRules = checkPasswordRules(data.password);
        
        if (!passwordRules.minLength) {
        newErrors.password = 'Le mot de passe doit contenir au moins 8 caractères';
        } else if (!passwordRules.hasThreeOfFour) {
          newErrors.password = 'Le mot de passe doit contenir au moins 3 des 4 types suivants : minuscules, majuscules, chiffres, caractères spéciaux';
        } else if (!passwordRules.noConsecutiveChars) {
          newErrors.password = 'Le mot de passe ne doit pas contenir plus de 2 caractères identiques consécutifs';
        }
      }
      if (!data.confirmPassword) newErrors.confirmPassword = 'La confirmation du mot de passe est requise';
      if (data.password && data.confirmPassword && data.password !== data.confirmPassword) {
        newErrors.confirmPassword = 'Les mots de passe ne correspondent pas';
      }
      // ⭐ Mode self-service (verrouillé) : OTP requis. Mode yehi-or-tech :
      //    credentials plateforme validés requis.
      if (creationMode === 'self-service') {
        if (!otpVerified) newErrors.otp = 'Veuillez vérifier votre code OTP';
      } else {
        if (!adminEmail) newErrors.admin = 'Email plateforme requis';
        else if (!adminPassword) newErrors.admin = 'Mot de passe plateforme requis';
        else if (!adminVerified) newErrors.admin = 'Veuillez valider vos identifiants plateforme (bouton « Valider mes accès »)';
      }
    }

    if (stepNumber === 3) {
      if (!data.planCode) newErrors.planCode = 'Veuillez sélectionner un plan';
      // ⭐ Mode YEHI OR Tech : le paiement est encaissé en espèces — l'agent
      //    doit confirmer ce qui a été payé avant de continuer.
      if (creationMode === 'yehi-or-tech' && data.planCode) {
        if (paymentMarked.paymentPlan === 'installments') {
          // ⭐ Paiement échelonné : valider l'échéancier (total × nombre d'écoles)
          const list = paymentMarked.installments;
          const planAnnual = HELM_PLANS[data.planCode as keyof typeof HELM_PLANS]?.annualPrice || 50000;
          const cashTotal = groupActivationTotal + (planAnnual + (data.bilingual ? (BILINGUAL_ADDON.annual || 100000) : 0)) * annexSchoolsCount;
          const allocated = list.reduce((s, t) => s + (Number(t.amount) || 0), 0);
          if (list.length < 2) {
            newErrors.paymentMarked = 'Un paiement par tranches comporte au moins deux (2) tranches.';
          } else if (list.some((t) => !t.amount || Number(t.amount) <= 0)) {
            newErrors.paymentMarked = 'Chaque tranche doit comporter un montant supérieur à zéro.';
          } else if (list.slice(1).some((t) => !t.dueDate)) {
            newErrors.paymentMarked = "Chaque tranche (hors acompte) doit avoir une date d'échéance.";
          } else if (allocated !== cashTotal) {
            newErrors.paymentMarked = `La somme des tranches (${formatCurrency(allocated)}) doit être égale au total à régler (${formatCurrency(cashTotal)} — barème progressif : activation ${formatCurrency(groupActivationTotal)} + ${annexSchoolsCount} × frais annuels). Utilisez « Répartir équitablement » puis ajustez.`;
          } else if (!paymentMarked.downPaymentReceived) {
            newErrors.paymentMarked = "Veuillez confirmer que l'acompte (tranche 1) a été encaissé à la signature.";
          }
        } else {
          // ⭐ Paiement intégral : cases existantes
          if (!paymentMarked.subscriptionPaid) {
            newErrors.paymentMarked = 'Veuillez confirmer que la souscription a été payée (paiement en espèces).';
          }
          if (data.bilingual && !paymentMarked.bilingualPaid) {
            newErrors.paymentMarked = 'Veuillez confirmer que les frais de l\'option bilingue (annuels) ont été payés.';
          }
        }
      }
    }

    setErrors(newErrors);
    return Object.keys(newErrors).length === 0;
  };

  const handleChange = (field: keyof OnboardingData, value: any) => {
    setData({ ...data, [field]: value });
    if (errors[field]) {
      setErrors({ ...errors, [field]: '' });
    }
  };

  const handleLogoUpload = async (event: React.ChangeEvent<HTMLInputElement>) => {
    const file = event.target.files?.[0];
    if (!file) return;

    // Vérifier la taille (max 5MB)
    if (file.size > 5 * 1024 * 1024) {
      setErrors({ logo: 'Le fichier est trop volumineux. Taille maximale : 5MB' });
      return;
    }

    // Vérifier le type
    if (!file.type.startsWith('image/')) {
      setErrors({ logo: 'Format invalide. Seules les images sont acceptées' });
      return;
    }

    setIsUploadingLogo(true);
    setErrors({ logo: '' });

    try {
      // ─── Pattern data URL (identique au module Paramètres identité) ──────
      // Compresser le logo côté navigateur et stocker le data URL directement
      // comme logoUrl. Plus besoin de BFF upload route ni de stockage local.
      const logoDataUrl = await compressImageFileToDataUrl(file, {
        maxEdge: 1024,
        quality: 0.82,
        mimeType: 'image/jpeg',
      });

      setLogoPreview(logoDataUrl);
      handleChange('logoUrl', logoDataUrl);
    } catch (error: any) {
      setErrors({ logo: error.message || 'Erreur lors du traitement du logo' });
      setLogoPreview(null);
    } finally {
      setIsUploadingLogo(false);
    }
  };

  const handleRemoveLogo = () => {
    setLogoPreview(null);
    handleChange('logoUrl', undefined);
    // Réinitialiser l'input file
    const fileInput = document.getElementById('logo-upload') as HTMLInputElement;
    if (fileInput) {
      fileInput.value = '';
    }
  };

  // ⭐ Valide les credentials plateforme (mode YEHI OR Tech) avant de continuer.
  //    Appelle POST /api/onboarding/validate-admin qui vérifie le compte
  //    SUPER_ADMIN / Platform Owner contre la base (bcrypt). Le résultat
  //    est revalidé côté backend à la soumission du promoteur.
  const handleValidateAdmin = async () => {
    if (!adminEmail || !adminPassword) {
      setErrors({ admin: 'Renseignez votre email et mot de passe plateforme.' });
      return;
    }
    setIsValidatingAdmin(true);
    setErrors((prev) => ({ ...prev, admin: '' }));
    try {
      const response = await fetch('/api/onboarding/validate-admin', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ email: adminEmail, password: adminPassword }),
      });
      const result = await response.json();
      if (response.ok && result.valid) {
        setAdminVerified(true);
        setAdminDisplayName(result.admin?.name || adminEmail);
        setErrors((prev) => ({ ...prev, admin: '' }));
      } else {
        setAdminVerified(false);
        setAdminDisplayName(null);
        setErrors({ admin: result.message || 'Identifiants plateforme invalides.' });
      }
    } catch (error: any) {
      setAdminVerified(false);
      setAdminDisplayName(null);
      setErrors({ admin: error.message || 'Erreur lors de la validation des identifiants.' });
    } finally {
      setIsValidatingAdmin(false);
    }
  };

  const handleNext = async () => {
    if (!validateStep(step)) {
      return;
    }

    // ⭐ Helper pour changer d'étape ET remonter en haut de page.
    // Sans le scrollTo, l'utilisateur reste à la position du bouton "Continuer"
    // (en bas de page) et voit le footer au lieu du haut de la nouvelle étape.
    const goToStep = (nextStep: number) => {
      setStep(nextStep);
      // Scroll fluide vers le haut — utilise requestAnimationFrame pour
      // s'assurer que le DOM est mis à jour avant le scroll.
      requestAnimationFrame(() => {
        window.scrollTo({ top: 0, behavior: 'smooth' });
      });
    };

    if (step === 1) {
      // ⭐ Un draft existe déjà (retour à l'étape 1 pour CORRIGER) : propager
      //    les corrections au DRAFT avant de continuer — sinon le backend
      //    (activation du tenant, emails, signature différée, contrat généré
      //    du draft) gardait les ANCIENNES valeurs (ex : option bilingue non
      //    corrigée) alors que le contrat affiché montrait les corrections.
      if (data.draftId) {
        setIsSubmitting(true);
        try {
          const normalizedPhone = normalizePhoneNumber(data.phone, data.country);
          const annexCount = annexCleanList.length;
          const res = await fetch(`/api/onboarding/draft/${data.draftId}/school`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({
              schoolName: data.schoolName,
              schoolType: data.schoolType,
              city: data.city,
              country: data.country,
              phone: normalizedPhone,
              email: data.email,
              bilingual: data.bilingual,
              estimatedStudentCount: data.estimatedStudentCount,
              ...(annexCount > 0
                ? { schoolsCount: 1 + annexCount, annexes: annexCleanList }
                : { schoolsCount: 1, annexes: [] }),
              preferredSubdomain: (data.preferredSubdomain || '').trim() || null,
              ...(data.logoUrl ? { logoUrl: data.logoUrl } : {}),
            }),
          });
          if (!res.ok) {
            const err = await res.json().catch(() => null);
            throw new Error(err?.message || err?.error?.message || `Erreur HTTP ${res.status}`);
          }
          goToStep(2);
        } catch (error: any) {
          setErrors({ submit: `Corrections non enregistrées : ${error.message}` });
        } finally {
          setIsSubmitting(false);
        }
        return;
      }

      // Créer le draft
      setIsSubmitting(true);
      try {
        // Normaliser le numéro de téléphone avant l'envoi
        const normalizedPhone = normalizePhoneNumber(data.phone, data.country);
        // ⭐ MULTI-ÉCOLES : annexes nettoyées (annexCleanList — même source que
        //    le facteur de facturation annexSchoolsCount)
        const annexCount = annexCleanList.length;
        
        const response = await fetch('/api/onboarding/draft', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            schoolName: data.schoolName,
            schoolType: data.schoolType,
            city: data.city,
            country: data.country,
            phone: normalizedPhone,
            email: data.email,
            bilingual: data.bilingual,
            // ⭐ Effectif estimé (élèves) — fiche de souscription (Article 1) :
            //    envoyé dès la création ET mis à jour au choix du plan (étape 3).
            estimatedStudentCount: data.estimatedStudentCount || 0,
            // ⭐ MULTI-ÉCOLES : 1 école principale + N annexes déclarées
            //    (cohérence vérifiée côté backend — schoolsCount = 1 + N).
            ...(annexCount > 0
              ? {
                  schoolsCount: 1 + annexCount,
                  annexes: annexCleanList,
                }
              : {}),
            preferredSubdomain: (data.preferredSubdomain || '').trim() || undefined,
            logoUrl: data.logoUrl || undefined,
          }),
        });

        if (!response.ok) {
          const error = await response.json();
          console.error('❌ [Onboarding Draft] Error response:', error);
          
          // Si un draft existe déjà, afficher une modal de choix
          const errorMsg = error.message || error.data?.message || '';
          if (errorMsg.includes('déjà en cours')) {
            // Vérifier si l'ID du draft existant est dans l'erreur
            const existingDraftId = error.existingDraftId || error.data?.existingDraftId;
            const existingDraftStatus = error.status || error.data?.status;
            
            if (existingDraftId) {
              console.log('📝 [Onboarding Draft] Draft existant trouvé, affichage de la modal de choix...', existingDraftId);
              try {
                // Charger les données du draft existant pour les afficher dans la modal
                const existingDraftResponse = await fetch(`/api/onboarding/draft?draftId=${existingDraftId}`);
                if (existingDraftResponse.ok) {
                  const existingDraft = await existingDraftResponse.json();
                  setExistingDraftInfo({
                    id: existingDraftId,
                    status: existingDraftStatus || existingDraft.status,
                    data: existingDraft,
                  });
                  setShowDraftChoiceModal(true);
                  setIsSubmitting(false);
                  return; // Ne pas lancer d'erreur, afficher la modal
                }
              } catch (loadError) {
                console.error('❌ [Onboarding Draft] Erreur lors du chargement du draft existant:', loadError);
              }
            }
          }
          
          // Afficher le message d'erreur du backend ou un message par défaut
          const errorMessage = error.message || error.error || 'Erreur lors de la création du draft';
          throw new Error(errorMessage);
        }

        const result = await response.json();
        const newDraftId = result.id;
        setData({ ...data, draftId: newDraftId });
        // Le logo est déjà stocké comme data URL dans data.logoUrl (pattern data URL)
        // Plus besoin d'upload différé via BFF route.

        setStep(2);
        requestAnimationFrame(() => window.scrollTo({ top: 0, behavior: 'smooth' }));
      } catch (error: any) {
        setErrors({ submit: error.message });
      } finally {
        setIsSubmitting(false);
      }
    } else if (step === 2) {
      // Ajouter les infos promoteur
      if (!data.draftId) {
        setErrors({ submit: 'Draft ID manquant' });
        return;
      }

      setIsSubmitting(true);
      try {
        // Normaliser le numéro de téléphone du promoteur avant l'envoi
        const normalizedPromoterPhone = normalizePhoneNumber(data.promoterPhone, data.country);

        // ⭐ Mode YEHI OR Tech : skip OTP, envoyer les credentials admin à la place
        const payload: any = {
          draftId: data.draftId,
          firstName: data.firstName,
          lastName: data.lastName,
          email: data.promoterEmail,
          phone: normalizedPromoterPhone,
          password: data.password,
        };

        if (creationMode === 'self-service') {
          payload.otp = data.otp;
        } else {
          // Mode YEHI OR Tech : envoyer les credentials admin pour validation backend
          payload.adminEmail = adminEmail;
          payload.adminPassword = adminPassword;
          payload.creationMode = 'yehi-or-tech';
        }

        const response = await fetch('/api/onboarding/promoter', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify(payload),
        });

        if (!response.ok) {
          const error = await response.json();
          throw new Error(error.message || 'Erreur lors de l\'ajout des informations promoteur');
        }

        setStep(3);
        requestAnimationFrame(() => window.scrollTo({ top: 0, behavior: 'smooth' }));
      } catch (error: any) {
        setErrors({ submit: error.message });
      } finally {
        setIsSubmitting(false);
      }
    } else if (step === 3) {
      // Sélectionner le plan
      if (!data.draftId) {
        setErrors({ submit: 'Draft ID manquant' });
        return;
      }

      setIsSubmitting(true);
      try {
        const response = await fetch('/api/onboarding/plan', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            draftId: data.draftId,
            planCode: data.planCode,
            billingPeriod: data.billingPeriod, // Ajouté pour conversion planCode -> planId
            // ⭐ Effectif estimé (élèves) — fixé au moment du choix du plan
            //    (l'étape 3 remplit planCode ET estimatedStudentCount ensemble) :
            //    persisté pour le contrat (Article 1) et la signature différée.
            estimatedStudentCount: data.estimatedStudentCount || 0,
          }),
        });

        if (!response.ok) {
          const error = await response.json();
          throw new Error(error.message || 'Erreur lors de la sélection du plan');
        }

        setStep(4);
        requestAnimationFrame(() => window.scrollTo({ top: 0, behavior: 'smooth' }));
      } catch (error: any) {
        setErrors({ submit: error.message });
      } finally {
        setIsSubmitting(false);
      }
    }
  };

  const handleSendOtp = async (methodOverride?: 'sms' | 'voice' | 'whatsapp' | 'email') => {
    // ⭐ Accepter un paramètre methodOverride car setOtpMethod + handleSendOtp()
    // appelés séquentiellement ne voient pas la nouvelle valeur (React batch updates).
    const effectiveMethod = methodOverride || otpMethod;

    // ⭐ Pour SMS : le téléphone est obligatoire.
    // Pour Email : l'email est obligatoire (pas besoin de téléphone).
    if (effectiveMethod === 'sms' && !data.promoterPhone) {
      setErrors({ promoterPhone: 'Veuillez entrer votre numéro de téléphone' });
      return;
    }
    if (effectiveMethod === 'email' && !data.promoterEmail) {
      setErrors({ promoterEmail: 'Veuillez entrer votre email' });
      return;
    }

    if (!data.draftId) {
      setErrors({ submit: 'Draft ID manquant. Veuillez compléter l\'étape précédente.' });
      return;
    }

    setIsSubmitting(true);
    setErrors({});
    
    try {
      // Normaliser le numéro de téléphone
      const normalizedPhone = data.promoterPhone
        ? normalizePhoneNumber(data.promoterPhone, data.country)
        : '';
      
      const response = await fetch('/api/onboarding/otp/generate', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          draftId: data.draftId,
          phone: normalizedPhone || 'N/A', // Le backend exige un phone, mais pour email on met N/A
          method: effectiveMethod,
          promoterEmail: data.promoterEmail || undefined,
        }),
      });

      if (!response.ok) {
        const error = await response.json();
        const errorMessage = error.message || 'Erreur lors de l\'envoi du code OTP';
        // Si le draft n'existe pas, suggérer de recommencer
        if (errorMessage.includes('introuvable') || errorMessage.includes('expiré') || response.status === 404) {
          throw new Error(`${errorMessage} Veuillez retourner à l'étape 1 pour créer un nouveau draft.`);
        }
        throw new Error(errorMessage);
      }

      const result = await response.json();
      
      // En mode développement, afficher le code OTP
      if (result.code) {
        setOtpCode(result.code);
      }
      
      // Définir l'expiration depuis la réponse du backend
      if (result.expiresAt) {
        setOtpExpiresAt(new Date(result.expiresAt));
      } else {
        // Fallback : 3 minutes par défaut
        setOtpExpiresAt(new Date(Date.now() + 3 * 60 * 1000));
      }
      
      setOtpSent(true);
      setShowMethodPicker(false); // ⭐ Masquer le sélecteur de méthode après envoi
      setOtpVerified(false); // Réinitialiser la vérification
      setData({ ...data, otp: '' }); // Réinitialiser le champ OTP
      setResendCooldown(30); // Démarrer le compteur de 30 secondes
      setErrors({});
    } catch (error: any) {
      setErrors({ otp: error.message || 'Erreur lors de l\'envoi du code OTP' });
    } finally {
      setIsSubmitting(false);
    }
  };

  const handleVerifyOtp = async () => {
    if (!data.otp || data.otp.length !== 6) {
      setErrors({ otp: 'Le code OTP doit contenir 6 chiffres' });
      return;
    }

    if (!data.draftId) {
      setErrors({ submit: 'Draft ID manquant' });
      return;
    }

    // Vérifier si l'OTP n'a pas expiré
    if (otpExpiresAt && new Date() > otpExpiresAt) {
      setErrors({ otp: 'Le code OTP a expiré. Veuillez en demander un nouveau.' });
      setOtpSent(false);
      setOtpExpiresAt(null);
      return;
    }

    setIsSubmitting(true);
    setErrors({});
    
    try {
      // Normaliser le numéro de téléphone
      const normalizedPhone = normalizePhoneNumber(data.promoterPhone, data.country);
      
      const response = await fetch('/api/onboarding/otp/verify', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          draftId: data.draftId,
          phone: normalizedPhone,
          code: data.otp,
        }),
      });

      if (!response.ok) {
        const error = await response.json();
        throw new Error(error.message || 'Code OTP invalide');
      }

      const result = await response.json();
      
      if (result.valid) {
        setOtpVerified(true);
        setErrors({});
      } else {
        throw new Error(result.message || 'Code OTP invalide ou expiré');
      }
    } catch (error: any) {
      const errorMessage = error.message || 'Code OTP invalide';
      setErrors({ otp: errorMessage });
      setOtpVerified(false);
      
      // Si le code est invalide ou expiré, réinitialiser l'état pour permettre un nouvel envoi
      if (errorMessage.includes('invalide') || errorMessage.includes('expiré')) {
        setOtpSent(false);
        setOtpExpiresAt(null);
        setOtpCode(null);
        setData({ ...data, otp: '' }); // Réinitialiser le champ OTP
        setResendCooldown(0); // Réinitialiser le compteur
      }
    } finally {
      setIsSubmitting(false);
    }
  };

  const handlePayment = async () => {
    if (!data.draftId) {
      setErrors({ submit: 'Draft ID manquant' });
      return;
    }

    setIsSubmitting(true);
    setErrors({});
    try {
      const response = await fetch('/api/onboarding/payment', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          draftId: data.draftId,
        }),
      });

      if (!response.ok) {
        const error = await response.json();
        throw new Error(error.message || 'Erreur lors de la création de la session de paiement');
      }

      const result = await response.json();
      
      // ⚠️ Mettre à jour le montant affiché avec la valeur réelle du backend
      // Priorité : amount depuis result, puis checkout.transaction.amount, puis initialPayment existant
      if (result.amount) {
        setInitialPayment(result.amount);
      } else if (result.checkout?.transaction?.amount) {
        setInitialPayment(result.checkout.transaction.amount);
      }
      
      // Toujours ouvrir en pleine page pour éviter le checkout intégré tronqué (scroll)
      const paymentPageUrl = result.paymentUrl ?? result.payment_url;
      if (paymentPageUrl) {
        window.location.href = paymentPageUrl;
        return;
      }
      const hasCheckout = result.checkout && (result.checkout.public_key ?? result.checkout.publicKey);
      if (hasCheckout) {
        setCheckoutData({
          ...result.checkout,
          public_key: result.checkout.public_key ?? result.checkout.publicKey,
          transactionId: result.checkout.transactionId,
          paymentId: result.paymentId,
        });
        setShowCheckout(true);
        setIsSubmitting(false);
      } else {
        throw new Error('Données de paiement non reçues');
      }
    } catch (error: any) {
      setErrors({ submit: error.message });
      setIsSubmitting(false);
    }
  };

  const handlePaymentComplete = async (transactionData: any) => {
    console.log('📥 Callback FedaPay reçu:', transactionData);
    
    // ⚠️ CRITIQUE : Ne pas faire confiance au callback frontend
    // Vérifier le statut réel depuis le backend qui interroge FedaPay
    if (!data.draftId) {
      setErrors({ submit: 'Draft ID manquant' });
      return;
    }

    setIsSubmitting(true);
    setErrors({});

    try {
      // Récupérer le paymentId depuis les données du checkout
      const paymentId = checkoutData?.paymentId;

      if (!paymentId) {
        // Si pas de paymentId, récupérer depuis le draft
        const response = await fetch(`/api/onboarding/draft/${data.draftId}`);
        if (response.ok) {
          const draft = await response.json();
          const payments = draft.payments || [];
          const lastPayment = payments[payments.length - 1];
          if (lastPayment) {
            await verifyPaymentStatus(lastPayment.id);
            return;
          }
        }
        throw new Error('Payment ID introuvable');
      }

      await verifyPaymentStatus(paymentId);
    } catch (error: any) {
      console.error('❌ Erreur lors de la vérification du paiement:', error);
      setErrors({ submit: error.message || 'Erreur lors de la vérification du paiement' });
      setIsSubmitting(false);
    }
  };

  const verifyPaymentStatus = async (paymentId: string) => {
    try {
      // Appeler le backend pour vérifier le statut réel depuis FedaPay
      const response = await fetch(`/api/onboarding/payment/${paymentId}/verify`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
      });

      if (!response.ok) {
        const error = await response.json();
        throw new Error(error.message || 'Erreur lors de la vérification du paiement');
      }

      const result = await response.json();
      
      console.log('✅ Statut du paiement vérifié:', result);

      if (result.status === 'SUCCESS' || result.tenantActivated) {
        // Paiement confirmé par le backend, rediriger vers la page de succès
        const frontendUrl = typeof window !== 'undefined' ? window.location.origin : '';
        let callbackUrl = `${frontendUrl}/onboarding/callback?draftId=${data.draftId}&paymentId=${paymentId}&status=success`;
        if (result.firstTenantSubdomain) {
          callbackUrl += `&subdomain=${encodeURIComponent(result.firstTenantSubdomain)}`;
        }
        window.location.href = callbackUrl;
      } else if (result.status === 'PENDING' || result.status === 'PROCESSING') {
        // Le paiement est en cours, attendre un peu et réessayer
        setTimeout(() => {
          verifyPaymentStatus(paymentId);
        }, 3000); // Réessayer après 3 secondes
      } else {
        // Paiement échoué ou annulé
        setErrors({ submit: 'Le paiement n\'a pas été confirmé. Veuillez réessayer.' });
        setIsSubmitting(false);
      }
    } catch (error: any) {
      console.error('❌ Erreur lors de la vérification du paiement:', error);
      setErrors({ submit: error.message || 'Erreur lors de la vérification du paiement' });
      setIsSubmitting(false);
    }
  };

  const handlePaymentError = (error: any) => {
    console.error('❌ Erreur de paiement:', error);
    setErrors({ submit: error.message || 'Erreur lors du paiement. Veuillez réessayer.' });
    setShowCheckout(false);
  };

  const handleBack = () => {
    if (step > 1) {
      setStep(step - 1);
      setErrors({});
      // ⭐ Remonter en haut de page (même logique que handleNext).
      requestAnimationFrame(() => window.scrollTo({ top: 0, behavior: 'smooth' }));
    }
  };

  // Fonction helper pour obtenir les infos de progression
  const getProgressInfo = (draft: any) => {
    if (draft.promoterEmail && draft.selectedPlanId) {
      return { step: 4, label: 'Prêt pour le paiement', progress: 100 };
    } else if (draft.promoterEmail) {
      return { step: 3, label: 'Plan à sélectionner', progress: 75 };
    } else if (draft.promoterFirstName) {
      return { step: 2, label: 'Informations promoteur incomplètes', progress: 50 };
    } else {
      return { step: 1, label: 'Informations établissement', progress: 25 };
    }
  };

  // Fonction helper pour vérifier si le draft expire bientôt
  // ⭐ TTL backend réel : 4 heures (DRAFT_EXPIRY_HOURS) → avertir si moins
  //    d'une heure reste (draft créé depuis plus de 3 h).
  const isExpiringSoon = (createdAt: string) => {
    if (!createdAt) return false;
    const hoursSinceCreation = (Date.now() - new Date(createdAt).getTime()) / (1000 * 60 * 60);
    return hoursSinceCreation > 3;
  };

  // Restaurer le draft depuis la bannière
  const handleRestoreDraft = async () => {
    if (!pendingDraftInfo) return;
    
    try {
      // Recharger le draft depuis l'API pour avoir les données à jour
      const response = await fetch(`/api/onboarding/draft?draftId=${pendingDraftInfo.id}`);
      if (!response.ok) {
        throw new Error('Erreur lors du chargement du draft');
      }
      
      const existingDraft = await response.json();
      
      // ⭐ Restaurer le plan sélectionné depuis le draft (priceSnapshot.planCode)
      //    — sinon l'étape 4 pouvait s'afficher avec un plan/prix différent de
      //    celui réellement enregistré côté serveur.
      const restoredSnapshot = (existingDraft.priceSnapshot as any) || {};
      const restoredPlanCode = ['SEED', 'GROW', 'LEAD', 'NETWORK'].includes(restoredSnapshot.planCode)
        ? restoredSnapshot.planCode
        : existingDraft.selectedPlanId || data.planCode;
      
      // Charger toutes les données du draft existant
      const updatedData = {
        ...data,
        draftId: existingDraft.id,
        // Phase 1: Établissement
        schoolName: existingDraft.schoolName || '',
        schoolType: existingDraft.schoolType || '',
        city: existingDraft.city || '',
        country: existingDraft.country || 'Bénin',
        phone: existingDraft.phone || '',
        email: existingDraft.email || '',
        bilingual: existingDraft.bilingual ?? false,
        preferredSubdomain: existingDraft.preferredSubdomain || '',
        // Phase 2: Promoteur
        firstName: existingDraft.promoterFirstName || '',
        lastName: existingDraft.promoterLastName || '',
        promoterPhone: existingDraft.promoterPhone || '',
        promoterEmail: existingDraft.promoterEmail || '',
        // Phase 3: Plan
        planCode: restoredPlanCode,
        billingPeriod: restoredSnapshot.periodType === 'MONTHLY' ? 'monthly' : 'yearly',
      };
      
      setData(updatedData);
      
      // Déterminer l'étape à afficher selon l'état du draft
      let targetStep = 1;
      if (existingDraft.promoterEmail && existingDraft.selectedPlanId) {
        targetStep = 4; // Promoteur + Plan sélectionné = Étape 4 (Paiement/Contrat)
      } else if (existingDraft.promoterEmail) {
        targetStep = 3; // Promoteur renseigné = Étape 3 (Plan)
      } else if (existingDraft.promoterFirstName) {
        targetStep = 2; // Promoteur partiellement renseigné = Étape 2
      }
      
      setStep(targetStep);
      
      // Fermer la bannière
      setShowDraftRestoreBanner(false);
      setPendingDraftInfo(null);
      
      // Afficher un message informatif
      setErrors({
        info: `✅ Votre brouillon a été restauré. Vous êtes à l'étape ${targetStep} sur 4.`,
      });
    } catch (error) {
      console.error('Erreur lors de la restauration du draft:', error);
      setErrors({ submit: 'Erreur lors de la restauration du draft' });
    }
  };

  // Ignorer le draft et commencer une nouvelle inscription
  const handleStartNewDraft = () => {
    // Réinitialiser le formulaire
    setData({
      schoolName: '',
      schoolType: '',
      city: '',
      country: 'Bénin',
      phone: '',
      email: '',
      bilingual: false,
      estimatedStudentCount: 0,
      preferredSubdomain: '',
      firstName: '',
      lastName: '',
      promoterPhone: '',
      promoterEmail: '',
      password: '',
      confirmPassword: '',
      otp: '',
      planCode: 'SEED',
      billingPeriod: 'yearly', // Contrat Article 4 : facturation annuelle uniquement
    });

    setSubdomainSuggestions([]);
    setSubdomainCheckStatus('idle');
    setStep(1);
    setErrors({});
    setShowDraftRestoreBanner(false);
    setPendingDraftInfo(null);
    setPaymentMarked({
      subscriptionPaid: false,
      bilingualPaid: false,
      paymentPlan: 'full',
      installments: defaultInstallments(),
      downPaymentReceived: false,
    });
    setAdminVerified(false);
    setAdminDisplayName(null);
  };

  // Gérer le choix de l'utilisateur pour le draft existant
  const handleContinueWithExistingDraft = async () => {
    if (!existingDraftInfo) return;
    
    try {
      // Recharger le draft depuis l'API pour avoir les données à jour
      const response = await fetch(`/api/onboarding/draft?draftId=${existingDraftInfo.id}`);
      if (!response.ok) {
        throw new Error('Erreur lors du chargement du draft');
      }
      
      const existingDraft = await response.json();
      
      // ⭐ Restaurer le plan sélectionné depuis le draft (priceSnapshot.planCode)
      const restoredSnapshot = (existingDraft.priceSnapshot as any) || {};
      const restoredPlanCode = ['SEED', 'GROW', 'LEAD', 'NETWORK'].includes(restoredSnapshot.planCode)
        ? restoredSnapshot.planCode
        : existingDraft.selectedPlanId || data.planCode;
      
      // Charger toutes les données du draft existant
      const updatedData = {
        ...data,
        draftId: existingDraft.id,
        // Phase 1: Établissement
        schoolName: existingDraft.schoolName || data.schoolName,
        schoolType: existingDraft.schoolType || data.schoolType,
        city: existingDraft.city || data.city,
        country: existingDraft.country || data.country,
        phone: existingDraft.phone || data.phone,
        email: existingDraft.email || data.email,
        bilingual: existingDraft.bilingual ?? data.bilingual,
        preferredSubdomain: existingDraft.preferredSubdomain || data.preferredSubdomain || '',
        // Phase 2: Promoteur
        firstName: existingDraft.promoterFirstName || data.firstName,
        lastName: existingDraft.promoterLastName || data.lastName,
        promoterPhone: existingDraft.promoterPhone || data.promoterPhone,
        promoterEmail: existingDraft.promoterEmail || data.promoterEmail,
        // Phase 3: Plan
        planCode: restoredPlanCode,
        billingPeriod: restoredSnapshot.periodType === 'MONTHLY' ? 'monthly' : 'yearly',
      };
      
      setData(updatedData);
      
      // Déterminer l'étape à afficher selon l'état du draft
      let targetStep = 1;
      if (existingDraft.promoterEmail && existingDraft.selectedPlanId) {
        targetStep = 4; // Promoteur + Plan sélectionné = Étape 4 (Paiement/Contrat)
      } else if (existingDraft.promoterEmail) {
        targetStep = 3; // Promoteur renseigné = Étape 3 (Plan)
      } else if (existingDraft.promoterFirstName) {
        targetStep = 2; // Promoteur partiellement renseigné = Étape 2
      }
      
      setStep(targetStep);
      
      // Afficher un message informatif
      setErrors({
        info: `✅ Votre brouillon a été restauré. Vous êtes à l'étape ${targetStep} sur 4.`,
      });
      
      setShowDraftChoiceModal(false);
      setExistingDraftInfo(null);
    } catch (error) {
      console.error('Erreur lors du chargement du draft existant:', error);
      setErrors({ submit: 'Erreur lors du chargement du draft existant' });
    }
  };

  const handleCancelExistingDraft = () => {
    if (!existingDraftInfo) return;
    // Afficher la modal de confirmation au lieu de window.confirm()
    setShowDeleteConfirmModal(true);
  };

  const handleConfirmDeleteDraft = async () => {
    if (!existingDraftInfo) return;
    
    setShowDeleteConfirmModal(false);
    setIsSubmitting(true);
    try {
      // Supprimer le draft existant
      const deleteResponse = await fetch(`/api/onboarding/draft/${existingDraftInfo.id}`, {
        method: 'POST',
      });

      if (!deleteResponse.ok) {
        throw new Error('Erreur lors de la suppression du draft existant');
      }

      // Créer un nouveau draft avec les données actuelles
      const normalizedPhone = normalizePhoneNumber(data.phone, data.country);
      const response = await fetch('/api/onboarding/draft', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          schoolName: data.schoolName,
          schoolType: data.schoolType,
          city: data.city,
          country: data.country,
          phone: normalizedPhone,
          email: data.email,
          bilingual: data.bilingual,
          preferredSubdomain: (data.preferredSubdomain || '').trim() || undefined,
        }),
      });

      if (!response.ok) {
        const error = await response.json();
        throw new Error(error.message || 'Erreur lors de la création du draft');
      }

      const result = await response.json();
      setData({ ...data, draftId: result.id });
      
      setShowDraftChoiceModal(false);
      setExistingDraftInfo(null);
    } catch (error: any) {
      console.error('Erreur lors de l\'annulation du draft:', error);
      setErrors({ submit: error.message || 'Erreur lors de l\'annulation du draft existant' });
    } finally {
      setIsSubmitting(false);
    }
  };

  return (
    <div className="min-h-screen bg-gradient-to-br from-slate-50 via-white to-blue-50/30">
      {/* Header animé — palette Academia Helm avec particules école + ondes */}
      <div className="relative bg-gradient-to-br from-blue-900 via-blue-800 to-blue-900 pt-14 md:pt-16 pb-6 overflow-hidden">
        {/* Animation particules + ondes en arrière-plan */}
        <OnboardingAnimation />

        {/* Contenu du header par-dessus l'animation */}
        <div className="relative max-w-4xl mx-auto px-4 sm:px-6 lg:px-8 pb-4">
          {/* Titre centré — texte blanc sur fond navy avec animation */}
          <div className="text-center mb-5">
            <h1 className="text-2xl md:text-3xl font-bold text-white leading-tight tracking-tight drop-shadow-sm">
              {step === 5 ? 'École créée avec succès' : 'Créez votre école sur Academia Helm'}
            </h1>
            <p className="text-sm md:text-base text-gold-400 mt-2 font-medium tracking-wide">
              {step === 5 ? "L'établissement est actif sur la plateforme" : 'Prenez le gouvernail de votre institution'}
            </p>
          </div>

          {/* Progress Steps — dots navy/gold (masqués à l'écran de succès) */}
          {step < 5 && (
          <div className="flex items-center justify-between">
            {[1, 2, 3, 4].map((s) => (
              <div key={s} className="flex items-center flex-1">
                <div className="flex flex-col items-center flex-1">
                  <div className={`flex items-center justify-center w-11 h-11 rounded-full border-2 transition-all font-semibold ${
                    step >= s
                      ? 'bg-gold-500 border-gold-500 text-blue-900 shadow-lg shadow-gold-500/30'
                      : 'bg-white/10 border-white/40 text-white/70 backdrop-blur-sm'
                  }`}>
                    {step > s ? <CheckCircle className="w-5 h-5 text-blue-900" /> : <span className="text-sm font-bold">{s}</span>}
                  </div>
                  <span className={`mt-1.5 text-xs font-medium text-center ${
                    step >= s ? 'text-gold-400' : 'text-white/60'
                  }`}>
                    {s === 1 && 'Établissement'}
                    {s === 2 && 'Promoteur'}
                    {s === 3 && 'Plan & Paiement'}
                    {s === 4 && (creationMode === 'yehi-or-tech' ? 'Contrat' : 'Paiement')}
                  </span>
                </div>
                {s < 4 && (
                  <div className={`flex-1 h-1 mx-2 transition-all rounded-full ${
                    step > s ? 'bg-gold-500' : 'bg-white/20'
                  }`} />
                )}
              </div>
            ))}
          </div>
          )}
        </div>
      </div>

      {/* Step Content */}
      <section className="py-12 px-4 sm:px-6 lg:px-8">
        <div className="max-w-3xl mx-auto">
          {/* Bouton Retour */}
          <div className="mb-4">
            <Link
              href="/"
              className="inline-flex items-center gap-2 text-sm font-medium text-blue-700 hover:text-blue-900 hover:underline transition-colors"
            >
              <ArrowLeft className="w-4 h-4" />
              Retour à l'accueil
            </Link>
          </div>
          
          {/* PHASE 1: Établissement */}
          {step === 1 && (
            <div className="bg-white rounded-xl shadow-lg border border-slate-100 p-8">
              <div className="flex items-center mb-6">
                <div className="p-3 bg-gradient-to-br from-blue-900 to-blue-800 rounded-lg mr-4 shadow-sm">
                  <Building className="w-6 h-6 text-white" />
                </div>
                <div>
                  <h2 className="text-2xl font-bold text-blue-900">Informations de l'établissement</h2>
                  <p className="text-sm text-slate-500 mt-1">Renseignez les informations de votre établissement scolaire</p>
                </div>
              </div>
              
              <div className="space-y-6">
                <div>
                  <label className="block text-sm font-medium text-gray-900 mb-2">
                    Nom officiel de l'établissement <span className="text-red-600">*</span>
                  </label>
                  <input
                    type="text"
                    value={data.schoolName}
                    onChange={(e) => handleChange('schoolName', e.target.value)}
                    className={`w-full px-4 py-3 border rounded-md focus:ring-2 focus:ring-blue-600 focus:border-blue-600 ${
                      errors.schoolName ? 'border-red-500' : 'border-gray-300'
                    }`}
                    placeholder="Ex: École Primaire Les Étoiles"
                  />
                  {errors.schoolName && (
                    <p className="mt-1 text-sm text-red-600">{errors.schoolName}</p>
                  )}
                </div>

                <div>
                  <label className="block text-sm font-medium text-gray-900 mb-2">
                    Niveaux scolaires proposés <span className="text-red-600">*</span>
                  </label>
                  <select
                    value={data.schoolType}
                    onChange={(e) => handleChange('schoolType', e.target.value)}
                    aria-label="Niveaux scolaires proposés"
                    title="Niveaux scolaires proposés"
                    className={`w-full px-4 py-3 border rounded-md focus:ring-2 focus:ring-blue-600 ${
                      errors.schoolType ? 'border-red-500' : 'border-gray-300'
                    }`}
                  >
                    <option value="">Sélectionner les niveaux</option>
                    <option value="maternelle">Maternelle uniquement</option>
                    <option value="primaire">Primaire uniquement</option>
                    <option value="secondaire">Secondaire uniquement</option>
                    <option value="mixte">Tous les niveaux (Maternelle → Secondaire)</option>
                  </select>
                  {errors.schoolType && (
                    <p className="mt-1 text-sm text-red-600">{errors.schoolType}</p>
                  )}
                  <p className="mt-1 text-xs text-slate-500">
                    Les niveaux choisis seront activés dans votre école après la création (modifiable ensuite dans Paramètres → Structure de l'école). Toutes les écoles Academia Helm sont de type « École ».
                  </p>
                </div>

                {/* Sous-domaine personnalisé */}
                <div>
                  <label className="block text-sm font-medium text-gray-900 mb-2">
                    Sous-domaine de votre espace <span className="text-gray-500 text-xs">(optionnel)</span>
                  </label>
                  <p className="text-xs text-slate-500 mb-2">
                    Votre espace sera accessible à <strong>votre-sous-domaine.academiahelm.com</strong>. Choisissez une proposition ou saisissez le vôtre (lettres minuscules, chiffres, tirets).
                  </p>
                  <input
                    type="text"
                    value={data.preferredSubdomain || ''}
                    onChange={(e) => {
                      const v = e.target.value
                        .toLowerCase()
                        .replace(/[^a-z0-9-]/g, '-')
                        .replace(/-+/g, '-')
                        .replace(/^-|-$/g, '');
                      handleChange('preferredSubdomain', v);
                    }}
                    placeholder="Ex: mon-ecole"
                    className={`w-full px-4 py-3 border rounded-md focus:ring-2 focus:ring-blue-600 focus:border-blue-600 ${
                      errors.preferredSubdomain ? 'border-red-500' : subdomainCheckStatus === 'taken' || subdomainCheckStatus === 'invalid' ? 'border-amber-500' : 'border-gray-300'
                    }`}
                  />
                  <div className="mt-1 flex items-center gap-2 flex-wrap">
                    {subdomainCheckStatus === 'checking' && (
                      <span className="text-sm text-slate-500 flex items-center gap-1">
                        <Loader className="w-4 h-4 animate-spin" /> Vérification...
                      </span>
                    )}
                    {subdomainCheckStatus === 'available' && (data.preferredSubdomain || '').trim().length >= 3 && (
                      <span className="text-sm text-green-600 flex items-center gap-1">
                        <Check className="w-4 h-4" /> Disponible
                      </span>
                    )}
                    {subdomainCheckStatus === 'taken' && (
                      <span className="text-sm text-red-600 flex items-center gap-1">
                        <X className="w-4 h-4" /> Déjà utilisé
                      </span>
                    )}
                    {subdomainCheckStatus === 'invalid' && (data.preferredSubdomain || '').trim().length > 0 && (
                      <span className="text-sm text-amber-600">Min. 3 caractères, lettres minuscules, chiffres ou tirets</span>
                    )}
                  </div>
                  {subdomainSuggestions.length > 0 && (
                    <div className="mt-3">
                      <p className="text-xs font-medium text-gray-700 mb-2">Propositions :</p>
                      <div className="flex flex-wrap gap-2">
                        {subdomainSuggestions.map((s) => (
                          <button
                            key={s.subdomain}
                            type="button"
                            onClick={() => handleChange('preferredSubdomain', s.subdomain)}
                            className={`inline-flex items-center gap-1.5 px-3 py-1.5 rounded-md text-sm border transition-colors ${
                              data.preferredSubdomain === s.subdomain
                                ? 'bg-blue-100 border-blue-600 text-blue-900'
                                : s.available
                                  ? 'bg-green-50 border-green-300 text-green-800 hover:bg-green-100'
                                  : 'bg-slate-50 border-slate-300 text-slate-600'
                            }`}
                          >
                            {s.available ? <Check className="w-4 h-4 text-green-600" /> : <X className="w-4 h-4 text-slate-400" />}
                            <span>{s.subdomain}</span>
                            {s.available ? <span className="text-xs">Choisir</span> : <span className="text-xs">Indisponible</span>}
                          </button>
                        ))}
                      </div>
                    </div>
                  )}
                  {subdomainSuggestionsLoading && subdomainSuggestions.length === 0 && data.schoolName.trim().length >= 2 && (
                    <p className="mt-2 text-sm text-slate-500 flex items-center gap-1">
                      <Loader className="w-4 h-4 animate-spin" /> Chargement des propositions...
                    </p>
                  )}
                  {errors.preferredSubdomain && (
                    <p className="mt-1 text-sm text-red-600">{errors.preferredSubdomain}</p>
                  )}
                </div>

                <div className="grid grid-cols-1 md:grid-cols-2 gap-6">
                  <div>
                    <label className="block text-sm font-medium text-gray-900 mb-2">Pays <span className="text-red-600">*</span></label>
                    <select
                      value={data.country}
                      onChange={(e) => handleChange('country', e.target.value)}
                      aria-label="Pays"
                      title="Pays"
                      className={`w-full px-4 py-3 border rounded-md focus:ring-2 focus:ring-blue-600 ${
                        errors.country ? 'border-red-500' : 'border-gray-300'
                      }`}
                    >
                      {/* ⭐ Batch 212 — les 7 pays de la sous-région */}
                      <option value="Bénin">Bénin</option>
                      <option value="Burkina Faso">Burkina Faso</option>
                      <option value="Côte d'Ivoire">Côte d'Ivoire</option>
                      <option value="Mali">Mali</option>
                      <option value="Niger">Niger</option>
                      <option value="Sénégal">Sénégal</option>
                      <option value="Togo">Togo</option>
                    </select>
                    {errors.country && (
                      <p className="mt-1 text-sm text-red-600">{errors.country}</p>
                    )}
                  </div>

                  <div>
                    <label className="block text-sm font-medium text-gray-900 mb-2">Ville <span className="text-red-600">*</span></label>
                    <input
                      type="text"
                      value={data.city}
                      onChange={(e) => handleChange('city', e.target.value)}
                      className={`w-full px-4 py-3 border rounded-md focus:ring-2 focus:ring-blue-600 ${
                        errors.city ? 'border-red-500' : 'border-gray-300'
                      }`}
                      placeholder="Ex: Cotonou"
                    />
                    {errors.city && (
                      <p className="mt-1 text-sm text-red-600">{errors.city}</p>
                    )}
                  </div>
                </div>

                <div className="grid grid-cols-1 md:grid-cols-2 gap-6">
                  <div>
                    <label className="block text-sm font-medium text-gray-900 mb-2">
                      Téléphone de l'établissement <span className="text-red-600">*</span>
                    </label>
                    <input
                      type="tel"
                      value={data.phone}
                      onChange={(e) => handleChange('phone', e.target.value)}
                      className={`w-full px-4 py-3 border rounded-md focus:ring-2 focus:ring-blue-600 ${
                        errors.phone ? 'border-red-500' : 'border-gray-300'
                      }`}
                      placeholder={getCountryPhoneCode(data.country) + "XXXXXXXXXX ou XXXXXXXXXX"}
                    />
                    {errors.phone && (
                      <p className="mt-1 text-sm text-red-600">{errors.phone}</p>
                    )}
                  </div>

                  <div>
                    <label className="block text-sm font-medium text-gray-900 mb-2">
                      Email de l'établissement <span className="text-red-600">*</span>
                    </label>
                    <input
                      type="email"
                      value={data.email}
                      onChange={(e) => handleChange('email', e.target.value)}
                      className={`w-full px-4 py-3 border rounded-md focus:ring-2 focus:ring-blue-600 ${
                        errors.email ? 'border-red-500' : 'border-gray-300'
                      }`}
                      placeholder="contact@ecole.com"
                    />
                    {errors.email && (
                      <p className="mt-1 text-sm text-red-600">{errors.email}</p>
                    )}
                  </div>
                </div>

                {/* Upload Logo */}
                <div>
                  <label className="block text-sm font-medium text-gray-900 mb-2">
                    Logo de l'établissement <span className="text-gray-500 text-xs">(optionnel)</span>
                  </label>
                  <div className="space-y-3">
                    {logoPreview || data.logoUrl ? (
                      <div className="relative inline-block">
                        <img
                          src={logoPreview || data.logoUrl}
                          alt="Logo preview"
                          className="h-32 w-32 object-contain border-2 border-gray-300 rounded-lg p-2 bg-white"
                        />
                        <button
                          type="button"
                          onClick={handleRemoveLogo}
                          className="absolute -top-2 -right-2 bg-red-500 text-white rounded-full p-1 hover:bg-red-600 transition-colors"
                          aria-label="Supprimer le logo"
                        >
                          <XIcon className="w-4 h-4" />
                        </button>
                      </div>
                    ) : (
                      <label
                        htmlFor="logo-upload"
                        className="flex flex-col items-center justify-center w-full h-32 border-2 border-dashed border-gray-300 rounded-lg cursor-pointer hover:border-blue-500 hover:bg-blue-50 transition-colors"
                      >
                        <div className="flex flex-col items-center justify-center pt-5 pb-6">
                          <Upload className="w-8 h-8 text-gray-400 mb-2" />
                          <p className="mb-2 text-sm text-gray-500">
                            <span className="font-semibold">Cliquez pour uploader</span> ou glissez-déposez
                          </p>
                          <p className="text-xs text-gray-500">PNG, JPG, GIF jusqu'à 5MB</p>
                        </div>
                        <input
                          id="logo-upload"
                          type="file"
                          className="hidden"
                          accept="image/*"
                          onChange={handleLogoUpload}
                          disabled={isUploadingLogo}
                        />
                      </label>
                    )}
                    {isUploadingLogo && (
                      <div className="flex items-center gap-2 text-sm text-blue-600">
                        <Loader className="w-4 h-4 animate-spin" />
                        Upload en cours...
                      </div>
                    )}
                    {errors.logo && (
                      <p className="text-sm text-red-600">{errors.logo}</p>
                    )}
                  </div>
                </div>

                <div className="border-t pt-6">
                  <div className="flex items-center justify-between mb-4">
                    <label className="flex items-center text-sm font-medium text-gray-900">
                      <Languages className="w-5 h-5 mr-2" />
                      Option bilingue (Français + Anglais)
                    </label>
                    <button
                      type="button"
                      onClick={() => handleChange('bilingual', !data.bilingual)}
                      aria-label={data.bilingual ? "Désactiver l'option bilingue" : "Activer l'option bilingue"}
                      title={data.bilingual ? "Désactiver l'option bilingue" : "Activer l'option bilingue"}
                      className={`relative inline-flex h-6 w-11 items-center rounded-full transition-colors ${
                        data.bilingual ? 'bg-blue-900' : 'bg-gray-300'
                      }`}
                    >
                      <span
                        className={`inline-block h-4 w-4 transform rounded-full bg-white transition-transform ${
                          data.bilingual ? 'translate-x-6' : 'translate-x-1'
                        }`}
                      />
                    </button>
                  </div>
                  {data.bilingual && (
                    <div className="mt-2 space-y-1">
                      <p className="text-sm font-semibold text-blue-600">
                        +{formatCurrency(pricingPlans.find((p: any) => p.code === data.planCode)?.bilingualYearly ?? BILINGUAL_ADDON.annual)} / an pour l'option bilingue
                        <span className="text-xs text-slate-500 font-normal ml-1">
                          (FR/EN — facturée annuellement, contrat Article 4)
                        </span>
                      </p>
                      <p className="text-xs text-slate-500">
                        Le mode bilingue activera les parcours académiques en Français et en Anglais pour votre école.
                        Les modules concernés (matières, classes, évaluations) pourront être configurés dans les deux langues.
                      </p>
                    </div>
                  )}
                </div>

                {/* ⭐ MULTI-ÉCOLES dès le signup : écoles annexes du même promoteur.
                    Chaque annexe a son PROPRE nom et sa PROPRE ville (quartier/ville
                    différente) et sera créée comme un tenant ISOLÉ (miroir
                    mono-école). Facturation : chaque école paie sa souscription
                    (activation + frais annuels + option bilingue le cas échéant). */}
                <div className="border-t pt-6">
                  <div className="flex items-center justify-between mb-2">
                    <label className="flex items-center text-sm font-medium text-gray-900">
                      <Building2Icon className="w-5 h-5 mr-2" />
                      Gérez-vous plusieurs établissements ?
                    </label>
                    <button
                      type="button"
                      onClick={() => {
                        if ((data.annexes || []).length >= MAX_ANNEXES) return;
                        setData({ ...data, annexes: [...(data.annexes || []), { name: '', city: '' }] });
                      }}
                      disabled={(data.annexes || []).length >= MAX_ANNEXES}
                      className="px-3 py-1.5 text-xs font-semibold rounded-md border border-blue-300 text-blue-700 hover:bg-blue-50 transition-colors disabled:opacity-40 disabled:cursor-not-allowed flex items-center gap-1"
                      title={(data.annexes || []).length >= MAX_ANNEXES
                        ? "Au-delà de 4 écoles, la tarification du coût d'activation est négociée (contactez support@academiahelm.com)"
                        : 'Ajouter une école annexe'}
                    >
                      <PlusIcon className="w-3.5 h-3.5" />
                      Ajouter une école annexe
                    </button>
                  </div>
                  <p className="text-xs text-slate-500 mb-3">
                    Laissez vide si vous gérez une seule école. Chaque annexe dispose de son espace propre
                    (élèves, personnels, frais de scolarité séparés) avec une vue d&apos;ensemble de votre groupe.
                    Chaque établissement est facturé séparément (frais d&apos;activation + frais annuels du plan,
                    le cas échéant option bilingue).
                  </p>
                  {(data.annexes || []).length > 0 && (
                    <div className="space-y-3">
                      {data.annexes.map((annex, idx) => (
                        <div key={idx} className="p-3 rounded-lg border border-blue-200 bg-blue-50/50">
                          <div className="flex items-center justify-between mb-2">
                            <span className="text-xs font-bold text-blue-900 flex items-center">
                              <Building2Icon className="w-3.5 h-3.5 mr-1" />
                              École annexe {idx + 2}
                            </span>
                            <button
                              type="button"
                              onClick={() => setData({ ...data, annexes: data.annexes.filter((_, i) => i !== idx) })}
                              className="text-red-500 hover:text-red-700 text-xs flex items-center gap-1"
                              aria-label={`Retirer l'annexe ${idx + 2}`}
                            >
                              <TrashIcon className="w-3.5 h-3.5" /> Retirer
                            </button>
                          </div>
                          <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
                            <div>
                              <label className="block text-xs font-medium text-gray-700 mb-1">
                                Nom de l&apos;établissement <span className="text-red-600">*</span>
                              </label>
                              <input
                                type="text"
                                value={annex.name}
                                onChange={(e) => {
                                  const next = [...data.annexes];
                                  next[idx] = { ...next[idx], name: e.target.value };
                                  setData({ ...data, annexes: next });
                                }}
                                className="w-full px-3 py-2 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-600 focus:border-blue-600"
                                placeholder="Ex : École Les Étoiles — Annexe N'Dali"
                              />
                            </div>
                            <div>
                              <label className="block text-xs font-medium text-gray-700 mb-1">
                                Ville / quartier
                              </label>
                              <input
                                type="text"
                                value={annex.city || ''}
                                onChange={(e) => {
                                  const next = [...data.annexes];
                                  next[idx] = { ...next[idx], city: e.target.value };
                                  setData({ ...data, annexes: next });
                                }}
                                className="w-full px-3 py-2 text-sm border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-600 focus:border-blue-600"
                                placeholder="Peut différer de l'école principale"
                              />
                            </div>
                          </div>
                        </div>
                      ))}
                      <p className="text-xs text-amber-700 bg-amber-50 border border-amber-200 rounded-md px-3 py-2">
                        <strong>Facturation multi-écoles :</strong> {data.annexes.length + 1} établissements seront
                        créés — le coût d&apos;activation suit le <strong>barème progressif</strong> : 1re école{' '}
                        {formatCurrency(HELM_ACTIVATION_FEE)}, 2e −15 % ({formatCurrency(425000)}), 3e −20 % ({formatCurrency(400000)}),
                        4e −25 % ({formatCurrency(375000)}) — soit <strong>{formatCurrency(groupActivationTotal)}</strong>
                        d&apos;activation pour le groupe, en plus des frais annuels du plan choisi (par école).
                        Le contrat détaillera la souscription par établissement au barème.
                      </p>
                      {(data.annexes || []).length >= MAX_ANNEXES && (
                        <p className="text-xs text-slate-500">
                          Au-delà de 4 écoles, la tarification du coût d&apos;activation est <strong>négociée</strong> avec
                          Academia Helm (contactez support@academiahelm.com) — l&apos;ajout d&apos;annexes supplémentaires
                          est réservé aux groupes de 4 écoles maximum en libre-service.
                        </p>
                      )}
                    </div>
                  )}
                </div>
              </div>

              {errors.info && (
                <div className="mt-6 p-4 bg-blue-50 border border-blue-200 rounded-md flex items-start">
                  <CheckCircle className="w-5 h-5 text-blue-600 mr-2 flex-shrink-0 mt-0.5" />
                  <p className="text-sm text-blue-800">{errors.info}</p>
                </div>
              )}
              {errors.submit && (
                <div className="mt-6 p-4 bg-red-50 border border-red-200 rounded-md flex items-start">
                  <AlertCircle className="w-5 h-5 text-red-600 mr-2 flex-shrink-0 mt-0.5" />
                  <p className="text-sm text-red-800">{errors.submit}</p>
                </div>
              )}

              <div className="flex justify-end mt-8">
                <button
                  onClick={handleNext}
                  disabled={isSubmitting}
                  className="px-6 py-3 bg-gold-600 text-blue-900 rounded-md font-semibold hover:bg-gold-500 transition-all duration-300 flex items-center disabled:opacity-50 shadow-sm hover:shadow-md"
                >
                  {isSubmitting ? (
                    <>
                      <Loader className="w-5 h-5 mr-2 animate-spin" />
                      Enregistrement...
                    </>
                  ) : (
                    <>
                      Continuer <ArrowRight className="w-5 h-5 ml-2" />
                    </>
                  )}
                </button>
              </div>

              {/* Bannière de restauration du draft - Affichée en bas après le bouton Continuer */}
              {showDraftRestoreBanner && pendingDraftInfo && step === 1 && (
                <div className="mt-6 bg-blue-50 border border-blue-200 rounded-lg shadow-sm">
                  <div className="p-4">
                    <div className="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-4">
                      <div className="flex items-start gap-3 flex-1 min-w-0">
                        <RotateCcw className="w-5 h-5 text-blue-600 flex-shrink-0 mt-0.5" />
                        <div className="flex-1 min-w-0">
                          <p className="text-sm font-semibold text-blue-900 mb-1">
                            Un brouillon d'inscription a été trouvé
                          </p>
                          <div className="text-xs text-blue-700 space-y-1">
                            {pendingDraftInfo.data?.schoolName && (
                              <p className="break-words">
                                <span className="font-medium">Établissement :</span>{' '}
                                <strong className="break-all">{pendingDraftInfo.data.schoolName}</strong>
                              </p>
                            )}
                            {pendingDraftInfo.data?.createdAt && (
                              <p>
                                <span className="font-medium">Créé le</span>{' '}
                                {new Date(pendingDraftInfo.data.createdAt).toLocaleDateString('fr-FR', {
                                  day: '2-digit',
                                  month: '2-digit',
                                  year: 'numeric',
                                })}
                              </p>
                            )}
                          </div>
                        </div>
                      </div>
                      <div className="flex items-center gap-2 flex-shrink-0">
                        <button
                          onClick={handleRestoreDraft}
                          className="px-4 py-2 bg-blue-600 text-white text-sm font-semibold rounded-md hover:bg-blue-700 transition-colors whitespace-nowrap"
                        >
                          Restaurer
                        </button>
                        <button
                          onClick={handleStartNewDraft}
                          className="px-4 py-2 bg-white text-blue-600 text-sm font-semibold rounded-md border border-blue-300 hover:bg-blue-50 transition-colors whitespace-nowrap"
                        >
                          Nouveau
                        </button>
                      </div>
                    </div>
                  </div>
                </div>
              )}
            </div>
          )}

          {/* PHASE 2: Promoteur */}
          {step === 2 && (
            <div className="bg-white rounded-xl shadow-lg border border-slate-100 p-8">
              <div className="flex items-center mb-6">
                <div className="p-3 bg-gradient-to-br from-blue-900 to-blue-800 rounded-lg mr-4 shadow-sm">
                  <User className="w-6 h-6 text-white" />
                </div>
                <div>
                  <h2 className="text-2xl font-bold text-blue-900">Informations du promoteur</h2>
                  <p className="text-sm text-slate-500 mt-1">Créez le compte administrateur principal</p>
                </div>
              </div>
              
              <div className="space-y-6">
                <div className="grid grid-cols-1 md:grid-cols-2 gap-6">
                  <div>
                    <label className="block text-sm font-medium text-gray-900 mb-2">
                      Prénom <span className="text-red-600">*</span>
                    </label>
                    <input
                      type="text"
                      value={data.firstName}
                      onChange={(e) => handleChange('firstName', e.target.value)}
                      className={`w-full px-4 py-3 border rounded-md focus:ring-2 focus:ring-blue-600 ${
                        errors.firstName ? 'border-red-500' : 'border-gray-300'
                      }`}
                      placeholder="Koffi"
                    />
                    {errors.firstName && (
                      <p className="mt-1 text-sm text-red-600">{errors.firstName}</p>
                    )}
                  </div>

                  <div>
                    <label className="block text-sm font-medium text-gray-900 mb-2">
                      Nom <span className="text-red-600">*</span>
                    </label>
                    <input
                      type="text"
                      value={data.lastName}
                      onChange={(e) => handleChange('lastName', e.target.value)}
                      className={`w-full px-4 py-3 border rounded-md focus:ring-2 focus:ring-blue-600 ${
                        errors.lastName ? 'border-red-500' : 'border-gray-300'
                      }`}
                      placeholder="ADÉKAMBI"
                    />
                    {errors.lastName && (
                      <p className="mt-1 text-sm text-red-600">{errors.lastName}</p>
                    )}
                  </div>
                </div>

                <div className="grid grid-cols-1 md:grid-cols-2 gap-6">
                  <div>
                    <label className="block text-sm font-medium text-gray-900 mb-2">
                      Email <span className="text-red-600">*</span>
                    </label>
                    <input
                      type="email"
                      value={data.promoterEmail}
                      onChange={(e) => handleChange('promoterEmail', e.target.value)}
                      className={`w-full px-4 py-3 border rounded-md focus:ring-2 focus:ring-blue-600 ${
                        errors.promoterEmail ? 'border-red-500' : 'border-gray-300'
                      }`}
                      placeholder="koffi.adekambi@ecole.bj"
                    />
                    {errors.promoterEmail && (
                      <p className="mt-1 text-sm text-red-600">{errors.promoterEmail}</p>
                    )}
                  </div>

                  <div>
                    <label className="block text-sm font-medium text-gray-900 mb-2">
                      Téléphone <span className="text-red-600">*</span>
                    </label>
                    <input
                      type="tel"
                      value={data.promoterPhone}
                      onChange={(e) => handleChange('promoterPhone', e.target.value)}
                      className={`w-full px-4 py-3 border rounded-md focus:ring-2 focus:ring-blue-600 ${
                        errors.promoterPhone ? 'border-red-500' : 'border-gray-300'
                      }`}
                      placeholder={getCountryPhoneCode(data.country) + "XXXXXXXXXX ou XXXXXXXXXX"}
                    />
                    {errors.promoterPhone && (
                      <p className="mt-1 text-sm text-red-600">{errors.promoterPhone}</p>
                    )}
                  </div>
                </div>

                <div>
                  <label className="block text-sm font-medium text-gray-900 mb-2">
                    Mot de passe <span className="text-red-600">*</span>
                  </label>
                  <div className="relative">
                    <input
                      type={showPassword ? 'text' : 'password'}
                      value={data.password}
                      onChange={(e) => handleChange('password', e.target.value)}
                      onFocus={() => setPasswordFocused(true)}
                      onBlur={() => setPasswordFocused(false)}
                      className={`w-full px-4 py-3 border rounded-md focus:ring-2 focus:ring-blue-600 pr-10 ${
                        errors.password ? 'border-red-500' : 'border-gray-300'
                      }`}
                      placeholder="Minimum 8 caractères"
                    />
                    <button
                      type="button"
                      onClick={() => setShowPassword(!showPassword)}
                      aria-label={showPassword ? "Masquer le mot de passe" : "Afficher le mot de passe"}
                      title={showPassword ? "Masquer le mot de passe" : "Afficher le mot de passe"}
                      className="absolute right-3 top-1/2 -translate-y-1/2 text-slate-500"
                    >
                      {showPassword ? <EyeOff className="w-5 h-5" /> : <Eye className="w-5 h-5" />}
                    </button>
                  </div>
                  {errors.password && (
                    <p className="mt-1 text-sm text-red-600">{errors.password}</p>
                  )}
                  
                  {/* Règles du mot de passe - Afficher tant que le champ est focus OU le mot de passe n'est pas valide */}
                  {data.password && (passwordFocused || !checkPasswordRules(data.password).isValid) && (
                    <div className="mt-4 p-4 bg-gray-50 border border-gray-200 rounded-lg">
                      <h4 className="text-sm font-medium text-gray-900 mb-3">
                        Votre mot de passe doit contenir :
                      </h4>
                      <ul className="space-y-2">
                        {/* Règle 1: Longueur minimale */}
                        <li className="flex items-start">
                          {checkPasswordRules(data.password).minLength ? (
                            <CheckCircle className="w-5 h-5 text-green-600 mr-2 flex-shrink-0 mt-0.5" />
                          ) : (
                            <XIcon className="w-5 h-5 text-red-600 mr-2 flex-shrink-0 mt-0.5" />
                          )}
                          <span className={`text-sm ${checkPasswordRules(data.password).minLength ? 'text-gray-900' : 'text-red-600'}`}>
                            Au moins 8 caractères
                          </span>
                        </li>
                        
                        {/* Règle 2: Au moins 3 des 4 types */}
                        <li className="flex items-start">
                          {checkPasswordRules(data.password).hasThreeOfFour ? (
                            <CheckCircle className="w-5 h-5 text-green-600 mr-2 flex-shrink-0 mt-0.5" />
                          ) : (
                            <XIcon className="w-5 h-5 text-red-600 mr-2 flex-shrink-0 mt-0.5" />
                          )}
                          <span className={`text-sm ${checkPasswordRules(data.password).hasThreeOfFour ? 'text-gray-900' : 'text-red-600'}`}>
                            Au moins 3 des éléments suivants :
                          </span>
                        </li>
                        
                        {/* Sous-liste des types */}
                        <li className="ml-7 space-y-1.5">
                          <div className="flex items-start">
                            {checkPasswordRules(data.password).hasLowercase ? (
                              <CheckCircle className="w-4 h-4 text-green-600 mr-2 flex-shrink-0 mt-0.5" />
                            ) : (
                              <XIcon className="w-4 h-4 text-red-600 mr-2 flex-shrink-0 mt-0.5" />
                            )}
                            <span className={`text-xs ${checkPasswordRules(data.password).hasLowercase ? 'text-gray-900' : 'text-red-600'}`}>
                              Lettres minuscules (a-z)
                            </span>
                        </div>
                          <div className="flex items-start">
                            {checkPasswordRules(data.password).hasUppercase ? (
                              <CheckCircle className="w-4 h-4 text-green-600 mr-2 flex-shrink-0 mt-0.5" />
                            ) : (
                              <XIcon className="w-4 h-4 text-red-600 mr-2 flex-shrink-0 mt-0.5" />
                            )}
                            <span className={`text-xs ${checkPasswordRules(data.password).hasUppercase ? 'text-gray-900' : 'text-red-600'}`}>
                              Lettres majuscules (A-Z)
                        </span>
                      </div>
                          <div className="flex items-start">
                            {checkPasswordRules(data.password).hasNumbers ? (
                              <CheckCircle className="w-4 h-4 text-green-600 mr-2 flex-shrink-0 mt-0.5" />
                            ) : (
                              <XIcon className="w-4 h-4 text-red-600 mr-2 flex-shrink-0 mt-0.5" />
                            )}
                            <span className={`text-xs ${checkPasswordRules(data.password).hasNumbers ? 'text-gray-900' : 'text-red-600'}`}>
                              Chiffres (0-9)
                            </span>
                    </div>
                          <div className="flex items-start">
                            {checkPasswordRules(data.password).hasSpecialChars ? (
                              <CheckCircle className="w-4 h-4 text-green-600 mr-2 flex-shrink-0 mt-0.5" />
                            ) : (
                              <XIcon className="w-4 h-4 text-red-600 mr-2 flex-shrink-0 mt-0.5" />
                            )}
                            <span className={`text-xs ${checkPasswordRules(data.password).hasSpecialChars ? 'text-gray-900' : 'text-red-600'}`}>
                              Caractères spéciaux (e.g. !@#$%^&*)
                            </span>
                          </div>
                        </li>
                        
                        {/* Règle 3: Pas plus de 2 caractères identiques consécutifs */}
                        <li className="flex items-start">
                          {checkPasswordRules(data.password).noConsecutiveChars ? (
                            <CheckCircle className="w-5 h-5 text-green-600 mr-2 flex-shrink-0 mt-0.5" />
                          ) : (
                            <XIcon className="w-5 h-5 text-red-600 mr-2 flex-shrink-0 mt-0.5" />
                          )}
                          <span className={`text-sm ${checkPasswordRules(data.password).noConsecutiveChars ? 'text-gray-900' : 'text-red-600'}`}>
                            Pas plus de 2 caractères identiques consécutifs
                          </span>
                        </li>
                      </ul>
                    </div>
                  )}
                </div>

                <div>
                  <label className="block text-sm font-medium text-gray-900 mb-2">
                    Confirmer le mot de passe <span className="text-red-600">*</span>
                  </label>
                  <div className="relative">
                    <input
                      type={showConfirmPassword ? 'text' : 'password'}
                      value={data.confirmPassword}
                      onChange={(e) => handleChange('confirmPassword', e.target.value)}
                      className={`w-full px-4 py-3 border rounded-md focus:ring-2 focus:ring-blue-600 pr-10 ${
                        errors.confirmPassword ? 'border-red-500' : 'border-gray-300'
                      }`}
                      placeholder="Répétez le mot de passe"
                    />
                    <button
                      type="button"
                      onClick={() => setShowConfirmPassword(!showConfirmPassword)}
                      aria-label={showConfirmPassword ? "Masquer la confirmation" : "Afficher la confirmation"}
                      title={showConfirmPassword ? "Masquer la confirmation" : "Afficher la confirmation"}
                      className="absolute right-3 top-1/2 -translate-y-1/2 text-slate-500"
                    >
                      {showConfirmPassword ? <EyeOff className="w-5 h-5" /> : <Eye className="w-5 h-5" />}
                    </button>
                  </div>
                  {errors.confirmPassword && (
                    <p className="mt-1 text-sm text-red-600">{errors.confirmPassword}</p>
                  )}
                  {data.confirmPassword && data.password === data.confirmPassword && (
                    <p className="mt-1 text-sm text-green-600 flex items-center">
                      <Check className="w-4 h-4 mr-1" /> Les mots de passe correspondent
                    </p>
                  )}
                </div>

                {/* ⭐ TOGGLE MODE DE CRÉATION — masqué : le mode self-service est
                    VERROUILLÉ (NEXT_PUBLIC_ENABLE_SELF_SIGNUP≠true). Seul le mode
                    YEHI OR Tech est disponible — pas de sélection à l'écran. */}
                {SELF_SIGNUP_ENABLED && (
                <div className="border-t pt-6 mb-6">
                  <label className="block text-sm font-medium text-gray-900 mb-3">
                    Mode de création <span className="text-red-600">*</span>
                  </label>
                  <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
                    <button
                      type="button"
                      onClick={() => setCreationMode('self-service')}
                      className={`p-4 rounded-xl border-2 text-left transition-all ${
                        creationMode === 'self-service'
                          ? 'border-blue-600 bg-blue-50 shadow-sm'
                          : 'border-slate-200 hover:border-slate-300'
                      }`}
                    >
                      <div className="flex items-center gap-2 mb-1">
                        <User className="w-4 h-4 text-blue-600" />
                        <span className="font-semibold text-sm">Création en ligne (self-service)</span>
                      </div>
                      <p className="text-xs text-slate-500">Le promoteur finalise lui-même : OTP, paiement, activation</p>
                    </button>
                    <button
                      type="button"
                      onClick={() => setCreationMode('yehi-or-tech')}
                      className={`p-4 rounded-xl border-2 text-left transition-all ${
                        creationMode === 'yehi-or-tech'
                          ? 'border-amber-600 bg-amber-50 shadow-sm'
                          : 'border-slate-200 hover:border-slate-300'
                      }`}
                    >
                      <div className="flex items-center gap-2 mb-1">
                        <Crown className="w-4 h-4 text-amber-600" />
                        <span className="font-semibold text-sm">Création par YEHI OR Tech</span>
                      </div>
                      <p className="text-xs text-slate-500">L'entreprise crée l'école : credentials admin, contrat, pas de paiement en ligne</p>
                    </button>
                  </div>
                </div>
                )}

                {/* ⭐ MODE SELF-SERVICE : OTP normal (flux existant) */}
                {creationMode === 'self-service' && (
                  <div className="border-t pt-6">
                  <label className="block text-sm font-medium text-gray-900 mb-3">
                    {otpMethod === 'email' ? 'Vérification de l\'email' : 'Vérification du numéro'} <span className="text-red-600">*</span>
                  </label>
                  
                  {/* ⭐ Étape 1 : Bouton "Envoyer le code" (avant la sélection de méthode) */}
                  {!otpSent && !showMethodPicker && (
                    <button
                      type="button"
                      onClick={() => setShowMethodPicker(true)}
                      disabled={isSubmitting || (!data.promoterPhone && !data.promoterEmail)}
                      className="w-full px-4 py-2.5 bg-blue-900 text-white rounded-lg text-sm font-semibold hover:bg-blue-800 disabled:opacity-50 disabled:cursor-not-allowed transition-colors flex items-center justify-center gap-2"
                    >
                      <Send className="w-4 h-4" /> Envoyer le code
                    </button>
                  )}

                  {/* ⭐ Étape 2 : Sélecteur de méthode (après clic sur "Envoyer le code") */}
                  {!otpSent && showMethodPicker && (
                    <div className="space-y-2">
                      <div className="flex items-center justify-between">
                        <p className="text-[11px] font-medium text-gray-500">Par quelle méthode ?</p>
                        <button
                          type="button"
                          onClick={() => setShowMethodPicker(false)}
                          className="text-[11px] text-gray-400 hover:text-gray-600"
                        >
                          ← Retour
                        </button>
                      </div>
                      <div className="flex items-center gap-1.5">
                        {/* SMS */}
                        <button
                          type="button"
                          onClick={() => { setOtpMethod('sms'); handleSendOtp('sms'); }}
                          disabled={isSubmitting}
                          className="flex items-center gap-1 px-2.5 py-1.5 rounded-md text-[11px] font-medium border border-gray-200 text-gray-600 hover:border-blue-400 hover:bg-blue-50 hover:text-blue-700 transition-all"
                        >
                          <svg className="w-3.5 h-3.5" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
                            <path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z" />
                          </svg>
                          SMS
                        </button>
                        {/* WhatsApp — désactivé */}
                        <button
                          type="button"
                          disabled
                          className="flex items-center gap-1 px-2.5 py-1.5 rounded-md text-[11px] font-medium border border-gray-100 bg-gray-50 text-gray-300 opacity-50 cursor-not-allowed"
                          title="Bientôt disponible"
                        >
                          <svg className="w-3.5 h-3.5" viewBox="0 0 24 24" fill="currentColor">
                            <path d="M17.472 14.382c-.297-.149-1.758-.867-2.03-.967-.273-.099-.471-.148-.67.15-.197.297-.767.966-.94 1.164-.173.199-.347.223-.644.075-.297-.15-1.255-.463-2.39-1.475-.883-.788-1.48-1.761-1.653-2.059-.173-.297-.018-.458.13-.606.134-.133.298-.347.446-.52.149-.174.198-.298.298-.497.099-.198.05-.371-.025-.52-.075-.149-.669-1.612-.916-2.207-.242-.579-.487-.5-.669-.51-.173-.008-.371-.01-.57-.01-.198 0-.52.074-.792.372-.272.297-1.04 1.016-1.04 2.479 0 1.462 1.065 2.875 1.213 3.074.149.198 2.096 3.2 5.077 4.487.709.306 1.262.489 1.694.625.712.227 1.36.195 1.871.118.571-.085 1.758-.719 2.006-1.413.248-.694.248-1.289.173-1.413-.074-.124-.272-.198-.57-.347m-5.421 7.403h-.004a9.87 9.87 0 01-5.031-1.378l-.361-.214-3.741.982.998-3.648-.235-.374a9.86 9.86 0 01-1.51-5.26c.001-5.45 4.436-9.884 9.888-9.884 2.64 0 5.122 1.03 6.988 2.898a9.825 9.825 0 012.893 6.994c-.003 5.45-4.437 9.884-9.885 9.884m8.413-18.297A11.815 11.815 0 0012.05 0C5.495 0 .16 5.335.157 11.892c0 2.096.547 4.142 1.588 5.945L.057 24l6.305-1.654a11.882 11.882 0 005.683 1.448h.005c6.554 0 11.89-5.335 11.893-11.893a11.821 11.821 0 00-3.48-8.413Z" />
                          </svg>
                          WhatsApp
                        </button>
                        {/* Email */}
                        <button
                          type="button"
                          onClick={() => { setOtpMethod('email'); handleSendOtp('email'); }}
                          disabled={isSubmitting}
                          className="flex items-center gap-1 px-2.5 py-1.5 rounded-md text-[11px] font-medium border border-gray-200 text-gray-600 hover:border-purple-400 hover:bg-purple-50 hover:text-purple-700 transition-all"
                        >
                          {/* ⭐ Logo Gmail officiel (icône enveloppe avec M stylisé rouge) */}
                          <svg className="w-3.5 h-3.5" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">
                            <path fill="#4285F4" d="M22 6c0-1.1-.9-2-2-2H4c-1.1 0-2 .9-2 2v12c0 1.1.9 2 2 2h16c1.1 0 2-.9 2-2V6zm-2 0l-8 5-8-5h16zm0 12H4V8l8 5 8-5v10z"/>
                          </svg>
                          Email
                        </button>
                      </div>
                      {isSubmitting && (
                        <div className="flex items-center justify-center gap-1.5 text-[11px] text-blue-600">
                          <Loader className="w-3 h-3 animate-spin" /> Envoi...
                        </div>
                      )}
                    </div>
                  )}

                  {/* ⭐ OTP Input moderne — 6 cases séparées style Facebook/Termii */}
                  {otpSent && !otpVerified && (
                    <div className="space-y-3">
                      {/* Cases OTP */}
                      <div className="flex items-center justify-center gap-2">
                        {[0, 1, 2, 3, 4, 5].map((idx) => (
                          <input
                            key={idx}
                            id={`otp-digit-${idx}`}
                            type="text"
                            inputMode="numeric"
                            maxLength={1}
                            value={data.otp[idx] || ''}
                            onChange={(e) => {
                              const val = e.target.value.replace(/\D/g, '');
                              const newOtp = data.otp.split('');
                              newOtp[idx] = val;
                              handleChange('otp', newOtp.join('').slice(0, 6));
                              // Auto-focus next
                              if (val && idx < 5) {
                                const next = document.getElementById(`otp-digit-${idx + 1}`);
                                next?.focus();
                              }
                            }}
                            onKeyDown={(e) => {
                              // Backspace — go to previous
                              if (e.key === 'Backspace' && !data.otp[idx] && idx > 0) {
                                const prev = document.getElementById(`otp-digit-${idx - 1}`);
                                prev?.focus();
                              }
                            }}
                            onPaste={(e) => {
                              e.preventDefault();
                              const pasted = e.clipboardData.getData('text').replace(/\D/g, '').slice(0, 6);
                              if (pasted) {
                                handleChange('otp', pasted);
                                // Focus last filled
                                const lastIdx = Math.min(pasted.length, 5);
                                const el = document.getElementById(`otp-digit-${lastIdx}`);
                                el?.focus();
                              }
                            }}
                            className={`w-11 h-12 text-center text-lg font-bold border-2 rounded-lg focus:outline-none transition-all ${
                              errors.otp
                                ? 'border-red-400 focus:border-red-500'
                                : 'border-gray-200 focus:border-blue-500 bg-gray-50 focus:bg-white'
                            }`}
                            placeholder="•"
                          />
                        ))}
                      </div>

                      {/* Bouton vérifier */}
                      <button
                        type="button"
                        onClick={handleVerifyOtp}
                        disabled={isSubmitting || data.otp.length < 4}
                        className="w-full px-4 py-2.5 bg-green-600 text-white rounded-lg text-sm font-semibold hover:bg-green-700 disabled:opacity-50 disabled:cursor-not-allowed transition-colors flex items-center justify-center gap-2"
                      >
                        {isSubmitting ? (
                          <><Loader className="w-4 h-4 animate-spin" /> Vérification...</>
                        ) : (
                          <><Check className="w-4 h-4" /> Vérifier le code</>
                        )}
                      </button>

                      {/* Message de confirmation d'envoi — avec icônes SVG officielles */}
                      <div className="flex items-center justify-center gap-1.5 text-xs text-slate-500">
                        {otpMethod === 'sms' && (
                          <>
                            <svg className="w-3.5 h-3.5 text-blue-600" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
                              <path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z" />
                            </svg>
                            Code envoyé par SMS
                          </>
                        )}
                        {otpMethod === 'whatsapp' && (
                          <>
                            <svg className="w-3.5 h-3.5 text-green-600" viewBox="0 0 24 24" fill="currentColor">
                              <path d="M17.472 14.382c-.297-.149-1.758-.867-2.03-.967-.273-.099-.471-.148-.67.15-.197.297-.767.966-.94 1.164-.173.199-.347.223-.644.075-.297-.15-1.255-.463-2.39-1.475-.883-.788-1.48-1.761-1.653-2.059-.173-.297-.018-.458.13-.606.134-.133.298-.347.446-.52.149-.174.198-.298.298-.497.099-.198.05-.371-.025-.52-.075-.149-.669-1.612-.916-2.207-.242-.579-.487-.5-.669-.51-.173-.008-.371-.01-.57-.01-.198 0-.52.074-.792.372-.272.297-1.04 1.016-1.04 2.479 0 1.462 1.065 2.875 1.213 3.074.149.198 2.096 3.2 5.077 4.487.709.306 1.262.489 1.694.625.712.227 1.36.195 1.871.118.571-.085 1.758-.719 2.006-1.413.248-.694.248-1.289.173-1.413-.074-.124-.272-.198-.57-.347m-5.421 7.403h-.004a9.87 9.87 0 01-5.031-1.378l-.361-.214-3.741.982.998-3.648-.235-.374a9.86 9.86 0 01-1.51-5.26c.001-5.45 4.436-9.884 9.888-9.884 2.64 0 5.122 1.03 6.988 2.898a9.825 9.825 0 012.893 6.994c-.003 5.45-4.437 9.884-9.885 9.884m8.413-18.297A11.815 11.815 0 0012.05 0C5.495 0 .16 5.335.157 11.892c0 2.096.547 4.142 1.588 5.945L.057 24l6.305-1.654a11.882 11.882 0 005.683 1.448h.005c6.554 0 11.89-5.335 11.893-11.893a11.821 11.821 0 00-3.48-8.413Z" />
                            </svg>
                            Code envoyé sur WhatsApp
                          </>
                        )}
                        {otpMethod === 'email' && (
                          <>
                            {/* ⭐ Logo Gmail officiel (icône enveloppe bleue) */}
                            <svg className="w-3.5 h-3.5" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">
                              <path fill="#4285F4" d="M22 6c0-1.1-.9-2-2-2H4c-1.1 0-2 .9-2 2v12c0 1.1.9 2 2 2h16c1.1 0 2-.9 2-2V6zm-2 0l-8 5-8-5h16zm0 12H4V8l8 5 8-5v10z"/>
                            </svg>
                            Code envoyé par email — vérifiez votre boîte de réception
                          </>
                        )}
                      </div>

                      {/* Afficher le code OTP en développement */}
                      {otpCode && process.env.NODE_ENV === 'development' && (
                        <div className="p-2.5 bg-amber-50 border border-amber-200 rounded-lg text-center">
                          <p className="text-[10px] font-bold text-amber-700 uppercase">Mode dev — Code OTP</p>
                          <p className="text-base font-mono font-bold text-amber-900 mt-0.5">{otpCode}</p>
                        </div>
                      )}

                      {/* Timer + Renvoyer */}
                      <div className="flex items-center justify-center gap-2 pt-2 border-t border-gray-100">
                        {otpExpiresAt && (
                          <span className="text-[11px] text-gray-400">
                            Expire à {new Date(otpExpiresAt).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' })}
                          </span>
                        )}
                        <button
                          type="button"
                          onClick={() => {
                            // ⭐ Renvoyer = réinitialiser et réafficher le sélecteur de méthode
                            setOtpSent(false);
                            setShowMethodPicker(true);
                            setData({ ...data, otp: '' });
                            setOtpVerified(false);
                            setErrors({});
                          }}
                          disabled={isSubmitting || resendCooldown > 0}
                          className="text-xs font-medium text-blue-600 hover:text-blue-800 disabled:opacity-50 disabled:cursor-not-allowed transition-colors"
                        >
                          {resendCooldown > 0 ? `Renvoyer dans ${resendCooldown}s` : 'Renvoyer le code'}
                        </button>
                      </div>
                    </div>
                  )}

                  {/* OTP vérifié */}
                  {otpVerified && (
                    <div className="flex items-center gap-2 px-4 py-2.5 bg-green-50 border border-green-200 rounded-lg">
                      <div className="w-5 h-5 rounded-full bg-green-500 flex items-center justify-center">
                        <Check className="w-3 h-3 text-white" />
                      </div>
                      <span className="text-sm font-medium text-green-700">
                        {otpMethod === 'email' ? 'Email vérifié' : 'Numéro vérifié'}
                      </span>
                    </div>
                  )}

                  {errors.otp && (
                    <p className="mt-1.5 text-xs text-red-600">{errors.otp}</p>
                  )}
                  </div>
                )}

              {/* ⭐ MODE YEHI OR TECH : credentials plateforme (au lieu d'OTP).
                  Validés en direct via POST /api/onboarding/validate-admin
                  (compte SUPER_ADMIN / Platform Owner) puis REvalidés côté
                  backend à la soumission. */}
              {creationMode === 'yehi-or-tech' && (
                <div className="border-t pt-6">
                  <div className="bg-amber-50 border border-amber-200 rounded-lg p-4 mb-4">
                    <div className="flex items-center gap-2 mb-2">
                      <Crown className="w-5 h-5 text-amber-600" />
                      <span className="font-semibold text-amber-800 text-sm">Création par YEHI OR Tech</span>
                    </div>
                    <p className="text-xs text-amber-700">
                      Saisissez les identifiants de votre compte plateforme (Super Admin / Platform Owner)
                      pour autoriser la création. La souscription et l'option bilingue (annuelle) seront
                      réglées en espèces et marquées comme payées — le contrat d'abonnement sera signé
                      à l'étape suivante, sans paiement en ligne.
                    </p>
                  </div>
                  <div className="space-y-4">
                    <div>
                      <label className="block text-sm font-medium text-gray-700 mb-1">
                        Email plateforme <span className="text-red-600">*</span>
                      </label>
                      <input
                        type="email"
                        value={adminEmail}
                        onChange={(e) => {
                          setAdminEmail(e.target.value);
                          if (adminVerified) {
                            setAdminVerified(false);
                            setAdminDisplayName(null);
                          }
                        }}
                        placeholder="exemple@yehiortech.com"
                        disabled={adminVerified}
                        className="w-full px-3 py-2 border border-slate-300 rounded-lg focus:ring-2 focus:ring-amber-500 focus:border-transparent disabled:bg-slate-50 disabled:text-slate-500"
                      />
                    </div>
                    <div>
                      <label className="block text-sm font-medium text-gray-700 mb-1">
                        Mot de passe plateforme <span className="text-red-600">*</span>
                      </label>
                      <input
                        type="password"
                        value={adminPassword}
                        onChange={(e) => {
                          setAdminPassword(e.target.value);
                          if (adminVerified) {
                            setAdminVerified(false);
                            setAdminDisplayName(null);
                          }
                        }}
                        placeholder="••••••••"
                        disabled={adminVerified}
                        className="w-full px-3 py-2 border border-slate-300 rounded-lg focus:ring-2 focus:ring-amber-500 focus:border-transparent disabled:bg-slate-50 disabled:text-slate-500"
                      />
                    </div>

                    {/* Bouton de validation des identifiants plateforme */}
                    {!adminVerified ? (
                      <button
                        type="button"
                        onClick={handleValidateAdmin}
                        disabled={isValidatingAdmin || !adminEmail || !adminPassword}
                        className="w-full px-4 py-2.5 bg-amber-600 text-white rounded-lg text-sm font-semibold hover:bg-amber-700 disabled:opacity-50 disabled:cursor-not-allowed transition-colors flex items-center justify-center gap-2"
                      >
                        {isValidatingAdmin ? (
                          <><Loader className="w-4 h-4 animate-spin" /> Validation...</>
                        ) : (
                          <><Lock className="w-4 h-4" /> Valider mes accès plateforme</>
                        )}
                      </button>
                    ) : (
                      <div className="flex items-center gap-2 px-4 py-2.5 bg-green-50 border border-green-200 rounded-lg">
                        <div className="w-5 h-5 rounded-full bg-green-500 flex items-center justify-center">
                          <Check className="w-3 h-3 text-white" />
                        </div>
                        <span className="text-sm font-medium text-green-700">
                          Identifiants validés{adminDisplayName ? ` — ${adminDisplayName}` : ''}
                        </span>
                      </div>
                    )}

                    {errors.admin && (
                      <p className="text-xs text-red-600">{errors.admin}</p>
                    )}
                  </div>
                </div>
              )}

              {errors.info && (
                <div className="mt-6 p-4 bg-blue-50 border border-blue-200 rounded-md flex items-start">
                  <CheckCircle className="w-5 h-5 text-blue-600 mr-2 flex-shrink-0 mt-0.5" />
                  <p className="text-sm text-blue-800">{errors.info}</p>
                </div>
              )}
              {errors.submit && (
                <div className="mt-6 p-4 bg-red-50 border border-red-200 rounded-md flex items-start">
                  <AlertCircle className="w-5 h-5 text-red-600 mr-2 flex-shrink-0 mt-0.5" />
                  <p className="text-sm text-red-800">{errors.submit}</p>
                </div>
              )}


              <div className="flex justify-between mt-8">
                <button
                  onClick={handleBack}
                  className="flex items-center text-slate-600 hover:text-blue-900"
                >
                  <ArrowLeft className="w-5 h-5 mr-2" /> Retour
                </button>
                <button
                  onClick={handleNext}
                  disabled={isSubmitting}
                  className="px-6 py-3 bg-gold-600 text-blue-900 rounded-md font-semibold hover:bg-gold-500 transition-all duration-300 flex items-center disabled:opacity-50 shadow-sm hover:shadow-md"
                >
                  {isSubmitting ? (
                    <>
                      <Loader className="w-5 h-5 mr-2 animate-spin" />
                      Enregistrement...
                    </>
                  ) : (
                    <>
                      Continuer <ArrowRight className="w-5 h-5 ml-2" />
                    </>
                  )}
                </button>
              </div>
            </div>
          </div>
          )}

          {/* PHASE 3: Plan & Options */}
          {step === 3 && (
            <div className="bg-white rounded-xl shadow-xl border border-gray-100 p-8">
              {/* En-tête avec icône et titre */}
              <div className="flex items-center mb-2">
                <div className="p-3 bg-blue-900 rounded-lg mr-4">
                  <Briefcase className="w-6 h-6 text-white" />
                </div>
                <div>
                <h2 className="text-3xl font-bold text-blue-900">Plan & Options</h2>
                  <p className="text-sm text-graphite-700 mt-1">Choisissez votre plan d'abonnement</p>
              </div>
              </div>
              
              <div className="mt-8 space-y-8">
                {/* Section 0: Sélection du plan (Seed / Grow / Lead) */}
                <div className="bg-gradient-to-br from-white via-blue-50 to-mist rounded-xl p-6 border border-blue-200">
                  <div className="flex items-center mb-5">
                    <School className="w-5 h-5 text-blue-700 mr-2" />
                    <label className="text-base font-semibold text-blue-900">
                      Choisissez votre plan
                    </label>
                  </div>
                  <p className="text-xs text-graphite-600 mb-4">
                    Sélectionnez le plan correspondant à votre effectif. La section montant se met à jour automatiquement.
                  </p>

                  {/* Cartes de sélection de plan — 4 plans (contrat Academia Helm) */}
                  <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-5">
                    {(['SEED', 'GROW', 'LEAD', 'NETWORK'] as const).map((planKey) => {
                      const plan = HELM_PLANS[planKey];
                      const isSelected = data.planCode === planKey;
                      const rangeLabel = planKey === 'SEED'
                        ? '1 – 50 élèves'
                        : planKey === 'GROW'
                          ? '51 – 150 élèves'
                          : planKey === 'LEAD'
                            ? '151 – 400 élèves'
                            : '401 élèves et +';
                      // ⭐ Contrat (Article 4) : valeurs fixes du contrat, pas de la DB
                      //    Frais d'activation : 500 000 FCFA (uniforme pour tous les plans)
                      //    Frais annuels : 50k/75k/100k/150k selon le plan
                      const yearlyAmount = plan.annualPrice;
                      const setupFee = plan.setupFee ?? HELM_ACTIVATION_FEE; // ⭐ Uniforme (contrat)
                      const yearOneTotal = yearlyAmount + setupFee;

                      return (
                        <button
                          key={planKey}
                          type="button"
                          onClick={() => {
                            const representativeCount =
                              planKey === 'SEED' ? 1
                                : planKey === 'GROW' ? 51
                                  : planKey === 'LEAD' ? 151 : 401;
                            setData({
                              ...data,
                              planCode: planKey,
                              estimatedStudentCount: representativeCount,
                              billingPeriod: 'yearly',
                            });
                            if (errors.planCode || errors.estimatedStudentCount) {
                              setErrors({ ...errors, planCode: '', estimatedStudentCount: '' });
                            }
                          }}
                          className={`relative p-6 border-2 rounded-xl text-left transition-all duration-300 min-h-[200px] ${
                            isSelected
                              ? 'border-blue-700 bg-white shadow-lg scale-[1.02]'
                              : 'border-gray-300 bg-white hover:border-blue-400 hover:shadow-md'
                          }`}
                        >
                          {/* Badge "Populaire" pour GROW */}
                          {plan.badge && (
                            <div className="absolute -top-2.5 left-1/2 -translate-x-1/2 bg-gold-500 text-white text-[10px] font-bold px-3 py-0.5 rounded-full uppercase tracking-wide whitespace-nowrap">
                              {plan.badge}
                            </div>
                          )}
                          {/* Checkmark si sélectionné */}
                          {isSelected && (
                            <div className="absolute top-3 right-3 w-5 h-5 rounded-full bg-blue-700 flex items-center justify-center">
                              <Check className="w-3 h-3 text-white" />
                            </div>
                          )}

                          {/* Nom du plan + couleur */}
                          <div className="flex items-center gap-2 mb-2">
                            <div
                              className="w-2.5 h-2.5 rounded-full flex-shrink-0"
                              style={{ backgroundColor: plan.color }}
                            />
                            <span className="font-bold text-sm text-blue-900 whitespace-nowrap">{plan.name}</span>
                          </div>
                          <p className="text-xs text-graphite-600 italic mb-3">{plan.tagline}</p>

                          {/* Range d'élèves */}
                          <div className="text-xs font-semibold text-blue-800 bg-blue-50 rounded-md px-2 py-1 inline-block mb-3 whitespace-nowrap">
                            {rangeLabel}
                          </div>

                          {/* Prix annuel + frais d'activation + total Année 1 */}
                          <div className="space-y-1.5">
                            <div className="flex items-baseline gap-1">
                              <span className="text-lg font-bold text-blue-900 whitespace-nowrap">
                                {formatCurrency(yearlyAmount)}
                              </span>
                              <span className="text-[11px] text-graphite-600">/ an</span>
                            </div>
                            <div className="text-[11px] text-graphite-500 whitespace-nowrap">
                              Activation : <strong>{formatCurrency(setupFee)}</strong>
                            </div>
                            <div className="text-[11px] font-semibold text-emerald-700 whitespace-nowrap">
                              Total Année 1 : {formatCurrency(yearOneTotal)}
                            </div>
                          </div>
                        </button>
                      );
                    })}
                  </div>

                  {/* Note contrat */}
                  <div className="mt-4 text-center text-xs text-graphite-600">
                    Facturation annuelle · Frais d&apos;activation uniques de 500 000 FCFA ·
                    WhatsApp illimité inclus dans tous les plans
                  </div>

                  {errors.planCode && (
                    <p className="mt-3 text-sm text-red-600 text-center">{errors.planCode}</p>
                  )}
                </div>

                {/* Section 1: Période de facturation — Annuelle uniquement (contrat Article 4) */}
                <div className="bg-gradient-to-br from-blue-50 to-mist rounded-xl p-6 border border-blue-200">
                  <div className="flex items-center mb-5">
                    <Calendar className="w-5 h-5 text-blue-700 mr-2" />
                    <label className="text-base font-semibold text-blue-900">
                    Période de facturation
                  </label>
                  </div>
                  <p className="text-xs text-graphite-600 mb-4">
                    Conformément au contrat d&apos;abonnement (Article 4), Academia Helm
                    fonctionne en facturation <strong>annuelle</strong> uniquement. Les frais
                    d&apos;activation de 500 000 FCFA sont payables à la signature.
                  </p>
                  <div className="grid grid-cols-1 gap-4">
                    <div
                      className="relative p-6 border-2 border-blue-700 bg-white rounded-xl shadow-lg"
                    >
                      <div className="absolute -top-2 -right-2 bg-blue-700 text-white text-xs font-semibold px-2 py-1 rounded-full">
                        Sélectionné
                      </div>
                      <div className="flex items-center mb-3">
                        <div className="p-2 rounded-lg mr-3 bg-blue-100">
                          <Calendar className="w-4 h-4 text-blue-700" />
                        </div>
                        <div className="font-semibold text-lg text-blue-900">Annuel</div>
                      </div>
                      {priceCalculation.isLoading ? (
                        <div className="flex items-center gap-2">
                          <Loader className="w-4 h-4 animate-spin text-blue-600" />
                          <span className="text-sm text-graphite-600">Calcul en cours...</span>
                        </div>
                      ) : priceCalculation.error ? (
                        <div className="text-sm text-red-600">{priceCalculation.error}</div>
                      ) : priceCalculation.yearly ? (
                        <>
                          <div className="text-3xl font-bold text-blue-900 mb-1">
                            {formatCurrency(priceCalculation.yearly.basePrice)}
                          </div>
                          <div className="text-sm text-graphite-600 mb-2">/ an · frais annuels</div>
                        </>
                      ) : (
                        <div className="text-sm text-graphite-600">Chargement...</div>
                      )}
                    </div>
                  </div>
                </div>

                {/* Section 2: Option bilingue - Design distinctif avec icône */}
                {data.bilingual && (
                  <div className="bg-gradient-to-r from-gold-50 to-yellow-50 rounded-xl p-6 border-2 border-gold-400 shadow-md">
                    <div className="flex items-center justify-between">
                      <div className="flex items-center">
                        <div className="p-3 bg-gold-500 rounded-lg mr-4">
                          <Languages className="w-5 h-5 text-white" />
                        </div>
                      <div>
                          <div className="font-semibold text-lg text-blue-900 flex items-center gap-2">
                            Option bilingue
                            <Sparkles className="w-4 h-4 text-gold-600" />
                      </div>
                          <div className="text-sm text-graphite-700 mt-1">Français + Anglais</div>
                        </div>
                      </div>
                      <div className="text-right">
                        <div className="text-2xl font-bold text-blue-900">
                          {priceCalculation.yearly ? (
                            <>+{formatCurrency(priceCalculation.yearly.bilingualPrice)}</>
                          ) : (
                            <>+{formatCurrency(0)}</>
                          )}
                        </div>
                        <div className="text-xs text-graphite-600 mt-1">/ an</div>
                      </div>
                    </div>
                  </div>
                )}

                {/* Section 3: Total Année 1 (activation + annuel + bilingue) —
                    ⭐ MULTI-ÉCOLES : par école × nombre d'établissements déclarés */}
                <div className="bg-gradient-to-br from-green-50 to-emerald-50 rounded-xl p-6 border-2 border-green-300 shadow-lg">
                  <div className="flex items-center justify-between">
                    <div className="flex items-center">
                      <div className="p-3 bg-green-600 rounded-lg mr-4">
                        <CheckCircle className="w-6 h-6 text-white" />
                      </div>
                    <div>
                        <div className="font-bold text-lg text-blue-900 mb-1">
                          Total Année 1{annexSchoolsCount > 1 ? ` — ${annexSchoolsCount} établissements` : ''}
                        </div>
                        <div className="flex items-center gap-2 text-sm text-graphite-700 mt-2">
                          <School className="w-4 h-4" />
                          <span>
                        {data.bilingual && 'Bilingue'}
                            {!data.bilingual && 'Monolingue'}
                            {' • Facturation annuelle'}
                          </span>
                      </div>
                        {annexSchoolsCount > 1 && (
                          <p className="text-xs text-emerald-800 mt-1.5 max-w-sm">
                            {formatCurrency((priceCalculation.yearly?.total || 0) + HELM_ACTIVATION_FEE)} FCFA par
                            établissement × {annexSchoolsCount} — données isolées par école, contrat global.
                          </p>
                        )}
                    </div>
                    </div>
                    <div className="text-right">
                      {priceCalculation.yearly ? (
                        <>
                          <div className="text-3xl font-bold text-green-700">
                            {formatCurrency(((priceCalculation.yearly.total || 0) + HELM_ACTIVATION_FEE) * annexSchoolsCount)}
                          </div>
                          <div className="text-xs text-graphite-600 mt-1">
                            / an (activation 500 000 + frais annuels{annexSchoolsCount > 1 ? `, × ${annexSchoolsCount} écoles` : ''})
                          </div>
                        </>
                      ) : (
                        <div className="text-sm text-graphite-600">Chargement...</div>
                      )}
                    </div>
                  </div>
                </div>

                {/* ⭐ Section 4 (mode YEHI OR Tech) : Paiement en espèces.
                    Le paiement est encaissé en espèces par l'agent YEHI OR Tech :
                    intégral (cases) OU échelonné par tranches (échéancier).
                    Pas de FedaPay, pas de webhook — le reçu est le contrat
                    signé à l'étape suivante. */}
                {creationMode === 'yehi-or-tech' && (() => {
                  // Totaux de référence pour l'échéancier (mêmes valeurs que l'affichage du plan)
                  // ⭐ MULTI-ÉCOLES : PAR ÉCOLE × nombre d'établissements déclarés
                  const planAnnual = HELM_PLANS[data.planCode as keyof typeof HELM_PLANS]?.annualPrice || 50000;
                  const cashTotal = groupActivationTotal + (planAnnual + (data.bilingual ? (BILINGUAL_ADDON.annual || 100000) : 0)) * annexSchoolsCount;
                  const allocated = paymentMarked.installments.reduce((s, t) => s + (Number(t.amount) || 0), 0);
                  const remaining = cashTotal - allocated;

                  const setTrancheCount = (n: number) => {
                    setPaymentMarked((prev) => {
                      const list = [...prev.installments];
                      while (list.length < n && list.length < MAX_INSTALLMENTS) {
                        list.push({ label: `Tranche ${list.length + 1}`, amount: '', dueDate: '' });
                      }
                      while (list.length > n) list.pop();
                      return { ...prev, installments: list };
                    });
                  };

                  const splitEvenly = () => {
                    const n = paymentMarked.installments.length;
                    if (n === 0 || cashTotal <= 0) return;
                    const base = Math.floor(cashTotal / n);
                    const rest = cashTotal - base * n;
                    setPaymentMarked((prev) => ({
                      ...prev,
                      installments: prev.installments.map((t, i) => ({
                        ...t,
                        amount: base + (i < rest ? 1 : 0),
                      })),
                    }));
                  };

                  const updateInstallment = (index: number, patch: Partial<InstallmentDraft>) => {
                    setPaymentMarked((prev) => ({
                      ...prev,
                      installments: prev.installments.map((t, i) => (i === index ? { ...t, ...patch } : t)),
                    }));
                  };

                  const inputCls = 'w-full px-2 py-1.5 text-sm border border-amber-200 rounded-md focus:outline-none focus:border-amber-500 focus:ring-1 focus:ring-amber-500 bg-white';

                  return (
                <div className="bg-gradient-to-br from-amber-50 to-yellow-50 rounded-xl p-6 border-2 border-amber-300 shadow-md">
                  <div className="flex items-center mb-4">
                    <div className="p-3 bg-amber-500 rounded-lg mr-4">
                      <DollarSign className="w-5 h-5 text-white" />
                    </div>
                    <div>
                      <div className="font-bold text-lg text-blue-900">Paiement en espèces</div>
                      <div className="text-xs text-graphite-600 mt-0.5">
                        Encaissé par l'agent YEHI OR Tech — intégral ou par tranches
                      </div>
                    </div>
                  </div>

                  {/* Choix de la modalité : intégral vs tranches */}
                  <div className="grid grid-cols-1 sm:grid-cols-2 gap-2 p-1 bg-amber-100/70 rounded-lg border border-amber-200 mb-4">
                    <button
                      type="button"
                      onClick={() => setPaymentMarked((prev) => ({ ...prev, paymentPlan: 'full' }))}
                      className={`px-3 py-2 rounded-md text-sm font-semibold transition-all ${
                        paymentMarked.paymentPlan === 'full'
                          ? 'bg-amber-500 text-white shadow'
                          : 'text-graphite-700 hover:bg-amber-100'
                      }`}
                    >
                      Paiement intégral
                    </button>
                    <button
                      type="button"
                      onClick={() => setPaymentMarked((prev) => ({ ...prev, paymentPlan: 'installments' }))}
                      className={`px-3 py-2 rounded-md text-sm font-semibold transition-all ${
                        paymentMarked.paymentPlan === 'installments'
                          ? 'bg-amber-500 text-white shadow'
                          : 'text-graphite-700 hover:bg-amber-100'
                      }`}
                    >
                      Paiement par tranches
                    </button>
                  </div>

                  {paymentMarked.paymentPlan === 'full' ? (
                  <div className="space-y-3">
                    {/* Case 1 : souscription payée (espèces) */}
                    <label className="flex items-start gap-3 p-3 bg-white rounded-lg border border-amber-200 cursor-pointer hover:border-amber-400 transition-colors">
                      <input
                        type="checkbox"
                        checked={paymentMarked.subscriptionPaid}
                        onChange={(e) => setPaymentMarked((prev) => ({ ...prev, subscriptionPaid: e.target.checked }))}
                        className="mt-1 w-4 h-4 accent-amber-600"
                      />
                      <span className="text-sm text-graphite-800">
                        <strong>La souscription a été payée</strong> — frais d'activation{' '}
                        {formatCurrency(groupActivationTotal)}
                        {annexSchoolsCount > 1
                          ? ` (barème progressif — ${annexSchoolsCount} écoles : ${activationTiers.tiers.map((t) => `${formatCurrency(t.fee)}${t.discountPercent > 0 ? ` −${t.discountPercent} %` : ''}`).join(' + ')})`
                          : ''}{' '}
                        + frais annuels du
                        plan {HELM_PLANS[data.planCode as keyof typeof HELM_PLANS]?.name || ''} (
                        {formatCurrency(HELM_PLANS[data.planCode as keyof typeof HELM_PLANS]?.annualPrice || 50000)}),
                        en espèces
                      </span>
                    </label>

                    {/* Case 2 : frais bilingue payés (annuels) */}
                    {data.bilingual && (
                    <label className="flex items-start gap-3 p-3 bg-white rounded-lg border border-amber-200 cursor-pointer hover:border-amber-400 transition-colors">
                      <input
                        type="checkbox"
                        checked={paymentMarked.bilingualPaid}
                        onChange={(e) => setPaymentMarked((prev) => ({ ...prev, bilingualPaid: e.target.checked }))}
                        className="mt-1 w-4 h-4 accent-amber-600"
                      />
                      <span className="text-sm text-graphite-800">
                        <strong>Les frais de l'option bilingue ont été payés</strong> — facturation
                        annuelle ({formatCurrency(BILINGUAL_ADDON.annual || 0)} / an), en espèces
                      </span>
                    </label>
                    )}
                  </div>
                  ) : (
                  <div className="space-y-3">
                    {/* Nombre de tranches + répartition automatique */}
                    <div className="flex items-center justify-between flex-wrap gap-2">
                      <div className="flex items-center gap-1.5">
                        <span className="text-xs font-medium text-graphite-700">Nombre de tranches :</span>
                        {[2, 3, 4, 5].map((n) => (
                          <button
                            key={n}
                            type="button"
                            onClick={() => setTrancheCount(n)}
                            className={`w-7 h-7 rounded-md text-xs font-bold transition-all ${
                              paymentMarked.installments.length === n
                                ? 'bg-amber-500 text-white'
                                : 'bg-white border border-amber-200 text-graphite-700 hover:border-amber-400'
                            }`}
                          >
                            {n}
                          </button>
                        ))}
                      </div>
                      <button
                        type="button"
                        onClick={splitEvenly}
                        className="px-3 py-1.5 text-xs font-semibold text-blue-900 bg-white border border-amber-300 rounded-md hover:bg-amber-50 transition-colors"
                        title="Répartir le total équitablement entre les tranches"
                      >
                        Répartir équitablement ({formatCurrency(cashTotal)})
                      </button>
                    </div>

                    {/* Lignes de l'échéancier */}
                    {paymentMarked.installments.map((t, i) => (
                      <div key={i} className="p-3 bg-white rounded-lg border border-amber-200">
                        <div className="flex items-center justify-between mb-2">
                          <span className="text-xs font-semibold text-blue-900">
                            Tranche {i + 1}{i === 0 ? ' — acompte' : ''}
                          </span>
                          {i === 0 && (
                            <label className="flex items-center gap-1.5 text-[11px] text-graphite-700 cursor-pointer">
                              <input
                                type="checkbox"
                                checked={paymentMarked.downPaymentReceived}
                                onChange={(e) => setPaymentMarked((prev) => ({ ...prev, downPaymentReceived: e.target.checked }))}
                                className="w-3.5 h-3.5 accent-amber-600"
                              />
                              Encaissé à la signature
                            </label>
                          )}
                        </div>
                        <div className="grid grid-cols-1 sm:grid-cols-2 gap-2">
                          <input
                            type="text"
                            value={t.label}
                            onChange={(e) => updateInstallment(i, { label: e.target.value })}
                            placeholder={i === 0 ? 'Acompte à la signature' : `Tranche ${i + 1}`}
                            className={inputCls}
                          />
                          <input
                            type="number"
                            value={t.amount}
                            onChange={(e) => updateInstallment(i, { amount: e.target.value === '' ? '' : Number(e.target.value) })}
                            placeholder="Montant (FCFA)"
                            min={0}
                            className={inputCls}
                          />
                        </div>
                        {i === 0 ? (
                          <p className="mt-1.5 text-[10px] text-graphite-500">
                            Échéance : à la signature du contrat (date du jour)
                          </p>
                        ) : (
                          <div className="mt-2 flex items-center gap-2">
                            <Calendar className="w-3.5 h-3.5 text-amber-600 flex-shrink-0" />
                            <input
                              type="date"
                              value={t.dueDate}
                              onChange={(e) => updateInstallment(i, { dueDate: e.target.value })}
                              className={inputCls}
                            />
                          </div>
                        )}
                      </div>
                    ))}

                    {/* Totaux de contrôle */}
                    <div className="flex items-center justify-between gap-2 p-3 bg-white rounded-lg border border-amber-200 text-sm">
                      <span className="text-graphite-700">
                        Réparti : <strong>{formatCurrency(allocated)}</strong>
                        {data.bilingual && (
                          <span className="text-[10px] text-graphite-500 block">
                            (option bilingue {formatCurrency(BILINGUAL_ADDON.annual || 0)} incluse)
                          </span>
                        )}
                      </span>
                      <span className={`font-semibold ${remaining === 0 ? 'text-green-700' : 'text-amber-700'}`}>
                        {remaining === 0
                          ? '✓ Total couvert'
                          : remaining > 0
                            ? `Reste à répartir : ${formatCurrency(remaining)}`
                            : `Excédent : ${formatCurrency(-remaining)}`}
                      </span>
                    </div>
                  </div>
                  )}

                  <p className="mt-3 text-[11px] text-graphite-500">
                    {paymentMarked.paymentPlan === 'installments'
                      ? "Aucun paiement en ligne : l'échéancier est repris dans le contrat (Article 4) — chaque encaissement donne lieu à un reçu manuscrit."
                      : 'Aucun paiement en ligne : le contrat signé à l\'étape suivante tient lieu de reçu (souscription + option bilingue le cas échéant).'}
                  </p>

                  {errors.paymentMarked && (
                    <p className="mt-2 text-sm text-red-600">{errors.paymentMarked}</p>
                  )}
                </div>
                  );
                })()}
              </div>

              {errors.info && (
                <div className="mt-6 p-4 bg-blue-50 border border-blue-200 rounded-md flex items-start">
                  <CheckCircle className="w-5 h-5 text-blue-600 mr-2 flex-shrink-0 mt-0.5" />
                  <p className="text-sm text-blue-800">{errors.info}</p>
                </div>
              )}
              {errors.submit && (
                <div className="mt-6 p-4 bg-red-50 border border-red-200 rounded-md flex items-start">
                  <AlertCircle className="w-5 h-5 text-red-600 mr-2 flex-shrink-0 mt-0.5" />
                  <p className="text-sm text-red-800">{errors.submit}</p>
                </div>
              )}

              <div className="flex justify-between mt-8">
                <button
                  onClick={handleBack}
                  className="flex items-center text-slate-600 hover:text-blue-900"
                >
                  <ArrowLeft className="w-5 h-5 mr-2" /> Retour
                </button>
                <button
                  onClick={handleNext}
                  disabled={isSubmitting}
                  className="px-6 py-3 bg-gold-600 text-blue-900 rounded-md font-semibold hover:bg-gold-500 transition-all duration-300 flex items-center disabled:opacity-50 shadow-sm hover:shadow-md"
                >
                  {isSubmitting ? (
                    <>
                      <Loader className="w-5 h-5 mr-2 animate-spin" />
                      Enregistrement...
                    </>
                  ) : (
                    <>
                      Continuer <ArrowRight className="w-5 h-5 ml-2" />
                    </>
                  )}
                </button>
              </div>
            </div>
          )}

          {/* ⭐ PHASE 4 (YEHI OR Tech) : Contrat d'abonnement avec signature.
              Le paiement en espèces a été marqué à l'étape 3 — le contrat est
              aligné sur TOUTES les infos renseignées (école, promoteur, plan,
              montants, sous-domaine réel, paiement marqué payé). */}
          {step === 4 && creationMode === 'yehi-or-tech' && (
            <ContractStep
              draftId={data.draftId || ''}
              schoolName={data.schoolName}
              // ⭐ Batch 212 — le contrat reflète le PAYS choisi à l'étape 1
              // (république officielle dans toutes les mentions du document)
              country={data.country}
              promoterName={`${data.firstName} ${data.lastName}`}
              schoolAddress={data.city}
              schoolCity={data.city}
              schoolPhone={data.promoterPhone}
              schoolEmail={data.promoterEmail}
              studentCount={data.estimatedStudentCount}
              planCode={data.planCode}
              planName={HELM_PLANS[data.planCode as keyof typeof HELM_PLANS]?.name || data.planCode}
              bilingual={data.bilingual}
              // ⭐ MULTI-ÉCOLES : le contrat s'adapte (fiche, Article 3 par
              //    établissement, Article 4 — montants × nombre d'écoles)
              schoolsCount={annexSchoolsCount}
              annexes={annexCleanList}
              subdomain={
                data.preferredSubdomain?.trim()
                || data.schoolName?.toLowerCase().replace(/[^a-z0-9]/g, '').substring(0, 20)
                || 'ecole'
              }
              activationFee={HELM_ACTIVATION_FEE}
              annualFee={HELM_PLANS[data.planCode as keyof typeof HELM_PLANS]?.annualPrice || 50000}
              subscriptionPaid={paymentMarked.paymentPlan === 'installments' ? paymentMarked.downPaymentReceived : paymentMarked.subscriptionPaid}
              bilingualPaid={paymentMarked.paymentPlan === 'installments' ? data.bilingual : paymentMarked.bilingualPaid}
              receivedBy={adminEmail || undefined}
              // ⭐ Nom lisible de l'agent encaisseur (4.3 « Encaissé par » +
              //    reçus REC-AH) — résolu depuis le compte admin validé.
              receivedByName={adminDisplayName || undefined}
              // ⭐ Date de règlement réelle (aujourd'hui — l'encaissement
              //    espèces précède généralement la signature).
              paymentDates={[new Date().toISOString()]}
              paymentPlan={paymentMarked.paymentPlan}
              installments={
                paymentMarked.paymentPlan === 'installments'
                  ? paymentMarked.installments.map((t) => ({
                      label: t.label,
                      amount: Number(t.amount) || 0,
                      dueDate: t.dueDate || undefined,
                    }))
                  : undefined
              }
              downPaymentReceived={paymentMarked.downPaymentReceived}
              onComplete={(result) => {
                if (result.signed) {
                  // ⭐ Contrat signé + école créée (backend) → écran de succès
                  const r = result as any;
                  setCreationResult({
                    schoolName: data.schoolName,
                    subdomain: r.subdomain || data.preferredSubdomain || undefined,
                    hostname: r.hostname || undefined,
                    portalUrl: r.portalUrl || undefined,
                    contractUrl: result.contractUrl,
                    domainStatus: r.domainStatus || undefined,
                    // ⭐ Reçus + facture émis automatiquement (numéros) —
                    //    PDF joints à l'email du promoteur.
                    receiptNumbers: Array.isArray(r.receiptNumbers) ? r.receiptNumbers : [],
                    invoiceNumber: r.invoiceNumber || null,
                  });
                  setStep(5);
                  requestAnimationFrame(() => window.scrollTo({ top: 0, behavior: 'smooth' }));
                } else {
                  // ⭐ Signature différée : email envoyé au promoteur — on repart
                  //    à l'étape 1 pour pouvoir créer une autre école.
                  //    (reset d'abord, message ensuite pour ne pas l'écraser)
                  handleStartNewDraft();
                  setErrors({
                    info: '✅ Le lien de signature a été envoyé par email au promoteur. L\'école sera créée dès qu\'il aura signé le contrat.',
                  });
                }
              }}
              onBack={handleBack}
            />
          )}

          {/* PHASE 4 (self-service): Paiement */}
          {step === 4 && creationMode === 'self-service' && (
            <div className="bg-white rounded-xl shadow-xl border border-gray-100 p-8">
              {/* En-tête avec icône et titre */}
              <div className="flex items-center mb-2">
                <div className="p-3 bg-blue-900 rounded-lg mr-4">
                  <CreditCard className="w-6 h-6 text-white" />
                </div>
                <div>
                <h2 className="text-3xl font-bold text-blue-900">Paiement initial</h2>
                  <p className="text-sm text-graphite-700 mt-1">Finalisez votre inscription en effectuant le paiement</p>
              </div>
              </div>
              
              <div className="mt-8 space-y-6">
                {/* Section 1: Montant du paiement - Design premium */}
                <div className="bg-gradient-to-br from-blue-900 to-blue-800 rounded-xl p-8 border-2 border-blue-700 shadow-xl">
                  <div className="text-center">
                    <div className="flex items-center justify-center mb-4">
                      <div className="p-3 bg-white/20 rounded-lg mr-3">
                        <DollarSign className="w-8 h-8 text-white" />
                    </div>
                      <div>
                        <p className="text-sm text-blue-200 mb-1">Montant à payer</p>
                        <div className="text-5xl font-bold text-white">
                          {initialPayment ? (
                            formatCurrency(initialPayment)
                          ) : (
                            <span className="text-2xl">Chargement...</span>
                          )}
                        </div>
                      </div>
                    </div>
                    <p className="text-sm text-blue-100 mt-3">
                      Paiement unique pour activer votre compte et démarrer la période d'essai de 30 jours
                    </p>
                  </div>
                  </div>

                {/* Section 2: Détails de l'offre - Design distinctif */}
                <div className="bg-gradient-to-br from-mist to-cloud rounded-xl p-6 border border-blue-200 shadow-md">
                  <div className="flex items-center mb-5">
                    <CheckCircle className="w-5 h-5 text-blue-700 mr-2" />
                    <h3 className="text-base font-semibold text-blue-900">Ce qui est inclus</h3>
                    </div>
                  <div className="space-y-4">
                    <div className="flex items-center justify-between p-3 bg-white rounded-lg border border-gray-200">
                      <div className="flex items-center">
                        <div className="p-2 bg-blue-100 rounded-lg mr-3">
                          <Calendar className="w-4 h-4 text-blue-700" />
                    </div>
                        <span className="text-sm font-medium text-graphite-900">Période d'essai</span>
                    </div>
                      <span className="text-sm font-semibold text-blue-900">30 jours</span>
                    </div>
                    <div className="flex items-center justify-between p-3 bg-white rounded-lg border border-gray-200">
                      <div className="flex items-center">
                        <div className="p-2 bg-blue-100 rounded-lg mr-3">
                          <School className="w-4 h-4 text-blue-700" />
                        </div>
                        <span className="text-sm font-medium text-graphite-900">Accès complet</span>
                      </div>
                      <span className="text-sm font-semibold text-blue-900">Tous les modules</span>
                    </div>
                    <div className="flex items-center justify-between p-3 bg-white rounded-lg border border-gray-200">
                      <div className="flex items-center">
                        <div className="p-2 bg-blue-100 rounded-lg mr-3">
                          <CheckCircle className="w-4 h-4 text-blue-700" />
                        </div>
                        <span className="text-sm font-medium text-graphite-900">Support technique</span>
                      </div>
                      <span className="text-sm font-semibold text-blue-900">Inclus</span>
                    </div>
                  </div>
                </div>

                {/* Section 3: Checkout intégré ou bouton de paiement */}
                {errors.submit && (
                  <div className="p-4 bg-red-50 border-2 border-red-300 rounded-xl flex items-start shadow-md">
                    <AlertCircle className="w-5 h-5 text-red-600 mr-2 flex-shrink-0 mt-0.5" />
                    <p className="text-sm text-red-800 font-medium">{errors.submit}</p>
                  </div>
                )}

                {showCheckout && checkoutData ? (
                  <FedaPayCheckout
                    publicKey={checkoutData.public_key}
                    transaction={checkoutData.transaction}
                    customer={checkoutData.customer ?? { email: '', lastname: '' }}
                    onComplete={handlePaymentComplete}
                    onError={handlePaymentError}
                  />
                ) : (
                  // Afficher le bouton pour initialiser le paiement
                  <div className="space-y-3 flex flex-col items-center">
                <button
                  onClick={handlePayment}
                  disabled={isSubmitting || !initialPayment}
                      className="px-6 py-4 bg-gradient-to-r from-gold-600 to-gold-500 text-blue-900 rounded-xl font-semibold hover:from-gold-500 hover:to-gold-600 transition-all duration-300 flex items-center justify-center disabled:opacity-50 shadow-lg hover:shadow-xl transform hover:scale-[1.02]"
                >
                  {isSubmitting ? (
                    <>
                      <Loader className="w-5 h-5 mr-2 animate-spin" />
                          Préparation du paiement...
                    </>
                  ) : !initialPayment ? (
                    <>
                      <Loader className="w-5 h-5 mr-2 animate-spin" />
                      Chargement du montant...
                    </>
                  ) : (
                    <>
                          <img 
                            src="/images/logoFedaPay.webp" 
                            alt="FedaPay" 
                            className="w-16 h-16 mr-3 object-contain"
                          />
                          Payer {formatCurrency(initialPayment)}
                    </>
                  )}
                </button>

                    <div className="bg-blue-50 rounded-lg p-4 border border-blue-200">
                      <div className="flex items-start">
                        <div className="p-2 bg-blue-100 rounded-lg mr-3 flex-shrink-0">
                          <CheckCircle className="w-4 h-4 text-blue-700" />
                        </div>
                        <div>
                          <p className="text-xs font-medium text-blue-900 mb-1">Paiement sécurisé</p>
                          <p className="text-xs text-graphite-700">
                            Votre paiement est traité de manière sécurisée via FedaPay directement sur cette page.
                          </p>
                        </div>
                      </div>
                    </div>
                  </div>
                )}
              </div>

              <div className="flex justify-start mt-8">
                <button
                  onClick={handleBack}
                  className="flex items-center text-graphite-700 hover:text-blue-900 transition-colors font-medium"
                >
                  <ArrowLeft className="w-5 h-5 mr-2" /> Retour
                </button>
              </div>
            </div>
          )}

          {/* ⭐ PHASE 5 : Écran de succès — école créée (mode YEHI OR Tech).
              Le backend a créé l'école via le MÊME flux que le mode self-service
              (activation unifiée) ; les identifiants ont été envoyés par email
              au promoteur avec le contrat signé en pièce jointe. */}
          {step === 5 && (
            <div className="bg-white rounded-xl shadow-lg border border-slate-100 p-8">
              <div className="text-center mb-8">
                <div className="mx-auto w-20 h-20 bg-green-100 rounded-full flex items-center justify-center mb-4">
                  <CheckCircle className="w-10 h-10 text-green-600" />
                </div>
                <h2 className="text-3xl font-bold text-blue-900">
                  {annexSchoolsCount > 1 ? `${annexSchoolsCount} écoles créées avec succès` : 'École créée avec succès'}
                </h2>
                <p className="text-sm text-slate-500 mt-2">
                  {annexSchoolsCount > 1 ? (
                    <>
                      <strong>{creationResult?.schoolName}</strong> et {annexSchoolsCount - 1} annexe(s) sont actives
                      sur la plateforme — chaque établissement dispose de son espace isolé, avec une vue d&apos;ensemble
                      du groupe (promoteur multi-écoles).
                    </>
                  ) : (
                    <>
                      <strong>{creationResult?.schoolName}</strong> est active sur la plateforme Academia Helm.
                    </>
                  )}
                </p>
              </div>

              <div className="space-y-4">
                {/* Portail de l'école */}
                <div className="bg-gradient-to-br from-blue-50 to-indigo-50 rounded-xl p-6 border border-blue-200">
                  <div className="flex items-center mb-3">
                    <div className="p-2.5 bg-blue-900 rounded-lg mr-3">
                      <School className="w-5 h-5 text-white" />
                    </div>
                    <span className="font-semibold text-blue-900">Accès à l'école</span>
                  </div>
                  <div className="space-y-2 text-sm">
                    {creationResult?.hostname && (
                      <div className="flex items-center justify-between p-2.5 bg-white rounded-lg border border-blue-100">
                        <span className="text-graphite-600">Adresse de l'école</span>
                        <span className="font-semibold text-blue-900">{creationResult.hostname}</span>
                      </div>
                    )}
                    {creationResult?.portalUrl && (
                      <div className="flex items-center justify-between p-2.5 bg-white rounded-lg border border-blue-100">
                        <span className="text-graphite-600">Page de connexion</span>
                        <a
                          href={creationResult.portalUrl}
                          target="_blank"
                          rel="noopener noreferrer"
                          className="font-semibold text-blue-700 hover:underline"
                        >
                          {creationResult.subdomain ? `${creationResult.subdomain}.academiahelm.com/login` : 'Se connecter'}
                        </a>
                      </div>
                    )}
                  </div>
                </div>

                {/* ⭐ Sous-domaine non activé : avertissement VISIBLE (l'école
                    fonctionne via le domaine principal + identifiants, mais
                    {subdomain}.academiahelm.com n'existe pas côté Vercel). */}
                {creationResult?.domainStatus && creationResult.domainStatus !== 'created' && (
                  <div className="bg-amber-50 border border-amber-200 rounded-xl p-5">
                    <div className="flex items-start gap-3">
                      <div className="p-2 bg-amber-100 rounded-lg flex-shrink-0">
                        <AlertTriangle className="w-4 h-4 text-amber-700" />
                      </div>
                      <div className="text-sm text-amber-900 space-y-1">
                        <p>
                          <strong>Sous-domaine en attente d&apos;activation.</strong>{' '}
                          {creationResult?.subdomain ? (
                            <>
                              L&apos;école est créée et le promoteur a reçu ses identifiants par email,
                              mais <strong>{creationResult.subdomain}.academiahelm.com</strong> n&apos;a pas
                              pu être activé automatiquement
                            </>
                          ) : (
                            <>Le sous-domaine de l&apos;école n&apos;a pas pu être activé automatiquement</>
                          )}
                          {creationResult.domainStatus === 'not_configured'
                            ? ' : la gestion des domaines n\'est pas configurée sur le serveur API (VERCEL_API_TOKEN / VERCEL_PROJECT_ID).'
                            : ' (échec de la création chez Cloudflare/Vercel).'}
                          {' '}L&apos;équipe technique peut relancer la création via
                          l&apos;endpoint de maintenance <code>POST /api/tenants/domains/seed</code>.
                        </p>
                        <p className="text-xs text-amber-700">
                          En attendant, l&apos;école reste pleinement accessible depuis le domaine
                          principal avec les identifiants transmis au promoteur.
                        </p>
                      </div>
                    </div>
                  </div>
                )}

                {/* Identifiants + contrat */}
                <div className="bg-green-50 border border-green-200 rounded-xl p-5">
                  <div className="flex items-start gap-3">
                    <div className="p-2 bg-green-100 rounded-lg flex-shrink-0">
                      <Send className="w-4 h-4 text-green-700" />
                    </div>
                    <div className="text-sm text-green-900 space-y-1">
                      <p>
                        <strong>Deux emails envoyés au promoteur</strong> : le contrat signé
                        en pièce jointe, et le message de bienvenue « Vos accès sont prêts »
                        avec ses identifiants et l'URL de connexion
                        {creationResult?.subdomain ? ` (${creationResult.subdomain}.academiahelm.com)` : ''} —
                        exactement le même email de création que le processus en ligne (FedaPay).
                      </p>
                      <p className="text-xs text-green-700">
                        Le mot de passe n'est pas inclus dans les emails (choisi à l'étape 2 de
                        l'inscription) — l'email de bienvenue rappelle d'utiliser « Mot de passe
                        oublié » si besoin.
                      </p>
                    </div>
                  </div>
                  {creationResult?.contractUrl && (
                    <a
                      href={creationResult.contractUrl}
                      target="_blank"
                      rel="noopener noreferrer"
                      className="mt-3 inline-flex items-center gap-2 text-sm font-semibold text-green-700 hover:text-green-800 hover:underline"
                    >
                      <FileText className="w-4 h-4" /> Voir le contrat signé
                    </a>
                  )}
                </div>

                {/* ⭐ Reçus + facture émis automatiquement (chaque encaissement
                    espèces → reçu REC-AH numéroté, PDF joint à l'email) */}
                {(creationResult?.receiptNumbers?.length || creationResult?.invoiceNumber) && (
                  <div className="bg-emerald-50 border border-emerald-200 rounded-xl p-5">
                    <div className="flex items-start gap-3">
                      <div className="p-2 bg-emerald-100 rounded-lg flex-shrink-0">
                        <DollarSign className="w-4 h-4 text-emerald-700" />
                      </div>
                      <div className="text-sm text-emerald-900 space-y-1">
                        <p>
                          <strong>Documents financiers émis automatiquement</strong> — joints à
                          l&apos;email du promoteur avec le contrat signé :
                        </p>
                        <ul className="list-disc list-inside text-xs text-emerald-800 space-y-0.5 mt-1">
                          {(creationResult?.receiptNumbers || []).map((n) => (
                            <li key={n}>
                              <strong>{n}</strong> — reçu d&apos;encaissement (détail exact des
                              sommes réglées, montant en toutes lettres, agent encaisseur, date/heure)
                            </li>
                          ))}
                          {creationResult?.invoiceNumber && (
                            <li>
                              <strong>{creationResult.invoiceNumber}</strong> — facture de la
                              souscription Année 1 (échéancier complet le cas échéant)
                            </li>
                          )}
                        </ul>
                        <p className="text-xs text-emerald-700 mt-1">
                          Les numéros figurent dans le contrat (sections 4.3/4.4). Chaque tranche
                          ultérieure de l&apos;échéancier recevra son propre reçu numéroté.
                        </p>
                      </div>
                    </div>
                  </div>
                )}
              </div>

              {/* Actions */}
              <div className="flex flex-col sm:flex-row gap-3 mt-8">
                <button
                  onClick={handleStartNewDraft}
                  className="flex-1 px-6 py-3 bg-gold-600 text-blue-900 rounded-md font-semibold hover:bg-gold-500 transition-all duration-300 flex items-center justify-center shadow-sm"
                >
                  <RotateCcw className="w-5 h-5 mr-2" /> Créer une autre école
                </button>
                <Link
                  href="/"
                  className="flex-1 px-6 py-3 border-2 border-slate-200 text-slate-700 rounded-md font-semibold hover:border-slate-300 hover:bg-slate-50 transition-all duration-300 flex items-center justify-center"
                >
                  Retour à l'accueil
                </Link>
              </div>
            </div>
          )}
        </div>
      </section>

      {/* Modal de choix pour le draft existant */}
      {showDraftChoiceModal && existingDraftInfo && (
        <div className="fixed inset-0 bg-black bg-opacity-50 flex items-center justify-center z-50 p-4">
          <div className="bg-white rounded-lg shadow-xl max-w-md w-full p-6">
            <div className="flex items-center mb-4">
              <AlertTriangle className="w-6 h-6 text-amber-500 mr-3" />
              <h3 className="text-xl font-bold text-gray-900">Onboarding déjà en cours</h3>
            </div>
            
            <p className="text-gray-700 mb-4">
              Un onboarding est déjà en cours pour l'adresse email <strong>{data.email}</strong>.
            </p>

            {/* Avertissement expiration */}
            {existingDraftInfo.data?.createdAt && isExpiringSoon(existingDraftInfo.data.createdAt) && (
              <div className="bg-amber-50 border border-amber-200 rounded-lg p-3 mb-4">
                <div className="flex items-start">
                  <AlertTriangle className="w-5 h-5 text-amber-600 mr-2 flex-shrink-0 mt-0.5" />
                  <div>
                    <p className="text-sm font-medium text-amber-900">Expiration proche</p>
                    <p className="text-xs text-amber-800 mt-1">
                      Ce brouillon expirera dans moins de 4 heures. Complétez votre inscription rapidement.
                    </p>
                  </div>
                </div>
              </div>
            )}

            {/* Indicateur de progression */}
            {existingDraftInfo.data && (
              <div className="mb-4">
                <div className="flex items-center justify-between mb-2">
                  <span className="text-sm font-medium text-gray-700">Progression</span>
                  <span className="text-sm text-gray-600">{getProgressInfo(existingDraftInfo.data).progress}%</span>
                </div>
                <div className="w-full bg-gray-200 rounded-full h-2">
                  <div
                    className="bg-blue-600 h-2 rounded-full transition-all"
                    style={{ width: `${getProgressInfo(existingDraftInfo.data).progress}%` }}
                  />
                </div>
                <p className="text-xs text-gray-600 mt-1">{getProgressInfo(existingDraftInfo.data).label}</p>
              </div>
            )}

            {/* Résumé complet du draft */}
            {existingDraftInfo.data && (
              <div className="bg-gray-50 rounded-lg p-4 mb-4">
                <p className="text-sm font-medium text-gray-900 mb-3">Résumé du brouillon :</p>
                <div className="space-y-2 text-sm">
                  <div className="flex justify-between">
                    <span className="text-gray-600"><strong>Établissement :</strong></span>
                    <span className="text-gray-900">{existingDraftInfo.data.schoolName}</span>
                  </div>
                  <div className="flex justify-between">
                    <span className="text-gray-600"><strong>Niveaux :</strong></span>
                    <span className="text-gray-900">{schoolTypeLabel(existingDraftInfo.data.schoolType)}</span>
                  </div>
                  <div className="flex justify-between">
                    <span className="text-gray-600"><strong>Ville :</strong></span>
                    <span className="text-gray-900">{existingDraftInfo.data.city}</span>
                  </div>
                  <div className="flex justify-between">
                    <span className="text-gray-600"><strong>Email :</strong></span>
                    <span className="text-gray-900">{existingDraftInfo.data.email}</span>
                  </div>
                  {existingDraftInfo.data.promoterFirstName && (
                    <div className="flex justify-between">
                      <span className="text-gray-600"><strong>Promoteur :</strong></span>
                      <span className="text-gray-900">
                        {existingDraftInfo.data.promoterFirstName} {existingDraftInfo.data.promoterLastName || ''}
                      </span>
                    </div>
                  )}
                  {existingDraftInfo.data.selectedPlanId && (
                    <div className="flex justify-between">
                      <span className="text-gray-600"><strong>Plan sélectionné :</strong></span>
                      <span className="text-green-600 font-semibold">✓ Oui</span>
                    </div>
                  )}
                  <div className="flex justify-between">
                    <span className="text-gray-600"><strong>Statut :</strong></span>
                    <span className={existingDraftInfo.status === 'DRAFT' ? 'text-blue-600 font-semibold' : 'text-amber-600 font-semibold'}>
                      {existingDraftInfo.status === 'DRAFT' ? 'Brouillon' : 'En attente de paiement'}
                    </span>
                  </div>
                  {existingDraftInfo.data.createdAt && (
                    <div className="flex justify-between">
                      <span className="text-gray-600"><strong>Créé le :</strong></span>
                      <span className="text-gray-900">
                        {new Date(existingDraftInfo.data.createdAt).toLocaleString('fr-FR', {
                          day: '2-digit',
                          month: '2-digit',
                          year: 'numeric',
                          hour: '2-digit',
                          minute: '2-digit',
                        })}
                      </span>
                    </div>
                  )}
                </div>
              </div>
            )}

            <div className="space-y-3">
              <button
                onClick={handleContinueWithExistingDraft}
                className="w-full px-4 py-3 bg-gray-200 text-gray-900 rounded-md font-semibold hover:bg-gray-300 transition-all duration-300 flex items-center justify-center"
              >
                <RotateCcw className="w-5 h-5 mr-2" />
                Continuer avec le draft existant
              </button>
              
              <button
                onClick={handleCancelExistingDraft}
                disabled={isSubmitting}
                className="w-full px-4 py-3 bg-red-600 text-white rounded-md font-semibold hover:bg-red-700 transition-all duration-300 flex items-center justify-center disabled:opacity-50"
              >
                {isSubmitting ? (
                  <>
                    <Loader className="w-5 h-5 mr-2 animate-spin" />
                    Suppression...
                  </>
                ) : (
                  <>
                    <Trash2 className="w-5 h-5 mr-2" />
                    Annuler et créer un nouveau
                  </>
                )}
              </button>
            </div>

            <p className="text-xs text-gray-500 mt-4 text-center">
              En continuant, vous reprendrez où vous vous êtes arrêté. En annulant, le draft existant sera supprimé et vous pourrez recommencer.
            </p>
          </div>
        </div>
      )}

      {/* Modal de confirmation de suppression moderne */}
      {showDeleteConfirmModal && (
        <div className="fixed inset-0 bg-black bg-opacity-60 flex items-center justify-center z-[60] p-4 backdrop-blur-sm">
          <div className="bg-white rounded-xl shadow-2xl max-w-md w-full p-6 transform transition-all animate-in fade-in zoom-in">
            <div className="flex flex-col items-center mb-6">
              <div className="w-16 h-16 bg-red-100 rounded-full flex items-center justify-center mb-4">
                <AlertTriangle className="w-8 h-8 text-red-600" />
              </div>
              <h3 className="text-xl font-bold text-gray-900 mb-2 text-center">
                Confirmer la suppression
              </h3>
            </div>
            
            <div className="text-center mb-6">
              <p className="text-gray-700 mb-2 leading-relaxed">
                Attention : Annuler ce brouillon le supprimera <strong className="text-red-600">définitivement</strong>.
              </p>
              <p className="text-gray-600 text-sm">
                Vous devrez recommencer depuis le début.
              </p>
            </div>

            <div className="bg-amber-50 border-l-4 border-amber-400 p-4 mb-6 rounded-r-lg">
              <div className="flex items-start">
                <AlertTriangle className="w-5 h-5 text-amber-600 mr-3 flex-shrink-0 mt-0.5" />
                <div>
                  <p className="text-sm font-semibold text-amber-900 mb-1">
                    Cette action est irréversible
                  </p>
                  <p className="text-xs text-amber-800">
                    Toutes les données saisies dans ce brouillon seront perdues.
                  </p>
                </div>
              </div>
            </div>

            <div className="flex gap-3">
              <button
                onClick={() => setShowDeleteConfirmModal(false)}
                className="flex-1 px-4 py-3 bg-gray-100 text-gray-700 rounded-lg font-semibold hover:bg-gray-200 transition-all duration-200 flex items-center justify-center"
              >
                Annuler
              </button>
              <button
                onClick={handleConfirmDeleteDraft}
                disabled={isSubmitting}
                className="flex-1 px-4 py-3 bg-red-600 text-white rounded-lg font-semibold hover:bg-red-700 transition-all duration-200 flex items-center justify-center disabled:opacity-50 disabled:cursor-not-allowed shadow-md hover:shadow-lg"
              >
                {isSubmitting ? (
                  <>
                    <Loader className="w-5 h-5 mr-2 animate-spin" />
                    Suppression...
                  </>
                ) : (
                  <>
                    <Trash2 className="w-5 h-5 mr-2" />
                    Supprimer
                  </>
                )}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
