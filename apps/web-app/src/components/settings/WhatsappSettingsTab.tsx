"use client";

/**
 * ============================================================================
 * WhatsappSettingsTab — Onglet Paramètres → WhatsApp (CDC YEHI OR Tech §4, §16)
 * ============================================================================
 *
 * Contenu (conforme au CDC) :
 *   1. Bandeau de statut : Actif / Quota atteint (envois bloqués) / Expiré / Aucun plan.
 *   2. Jauge : crédits utilisés, réservés et restants + date de remise à zéro.
 *   3. Catalogue des quatre plans, bascule mensuel / annuel, boutons Activer
 *      et Changer de plan (avantages et public visé stockés en base).
 *   4. Deux modes de paiement (2026-12-07, retour promoteur) :
 *      a) EN LIGNE via FedaPay (même passerelle que le sign-up — l'argent est
 *         encaissé directement sur le compte Academia Helm ; l'activation suit
 *         la confirmation webhook / vérification de statut, JAMAIS le retour
 *         du navigateur, CDC §4.4) ;
 *      b) MANUEL en espèces + code OTP vers le compte Academia Helm.
 *      Chaque abonnement inclut 2 essais gratuits d'envoi API Cloud.
 *   5. Bouton Acheter 500 crédits (recharge 90 jours).
 *   6. Historique de consommation : date, module, modèle, statut.
 *   7. Liste des messages bloqués avec bouton Renvoyer (envoi MANUEL, jamais
 *      automatique — une information périmée ne doit pas être livrée, CDC §4.7).
 *   8. Seuils d'alerte 80 % et 100 % (bandeau + e-mail automatiques).
 *   9. Option Repli par e-mail (désactivée par défaut, CDC §4.9).
 *  10. Historique des paiements (reçus).
 *  11. Statistiques de consentement : parents inscrits / désinscrits (STOP).
 *  12. Modèles Meta : statuts d'approbation + synchronisation.
 *  13. Numéros non WhatsApp (2026-12-20, avis Meta AI) : registre des numéros
 *      hors WhatsApp (bloqués avant Meta, 131026 non facturé) avec déblocage
 *      manuel après correction du numéro par l'école.
 *
 * CONFIDENTIALITÉ (CDC §16.4) : aucun champ de coût ou de marge n'est affiché —
 * ces données internes YEHI OR Tech ne sortent jamais côté école.
 * ============================================================================
 */

import { useState, useEffect, useCallback, useRef } from "react";
import {
  Loader2, RefreshCw, CheckCircle2, AlertTriangle, XCircle, Clock,
  BatteryFull, BatteryLow, BatteryCharging, Ban, Undo2,
  // ⭐ LOT 225 — MailFallback n'existe pas dans lucide-react 0.542 (le build
  //    Vercel échouait sur ce symbole depuis le lot 224 → page Paramètres
  //    inaccessible en production) — remplacé par Mail.
  Mail, Users, FileText, Smartphone, BadgeCheck, Info, Coins, PhoneOff,
} from "lucide-react";
// ⭐ Logo WhatsApp officiel (SVG inline) — aucune icône générique lucide
import { WhatsAppIcon } from "@/components/finance/OfficialIcons";
import { toast } from "sonner";
import * as settingsService from "@/services/settings.service";
import { useAppSession } from "@/contexts/AppSessionContext";

const cn = (...c: (string | boolean | undefined)[]) => c.filter(Boolean).join(" ");

const STATUS_BADGES: Record<string, { label: string; cls: string }> = {
  QUEUED: { label: "En file", cls: "bg-slate-100 text-slate-700" },
  SENDING: { label: "Envoi en cours", cls: "bg-blue-50 text-blue-700" },
  ACCEPTED: { label: "Accepté par Meta", cls: "bg-blue-50 text-blue-700" },
  SENT: { label: "Envoyé", cls: "bg-indigo-50 text-indigo-700" },
  DELIVERED: { label: "Distribué", cls: "bg-emerald-50 text-emerald-700" },
  READ: { label: "Lu", cls: "bg-emerald-100 text-emerald-800" },
  FAILED: { label: "Échec", cls: "bg-red-50 text-red-700" },
  BLOCKED_QUOTA: { label: "Bloqué (quota)", cls: "bg-amber-50 text-amber-700" },
  BLOCKED_OPTOUT: { label: "Bloqué (désinscrit)", cls: "bg-rose-50 text-rose-700" },
  INVALID_NUMBER: { label: "Numéro invalide", cls: "bg-rose-50 text-rose-700" },
};

const fmtDate = (d?: string | null) =>
  d ? new Date(d).toLocaleDateString("fr-FR", { day: "2-digit", month: "short", year: "numeric" }) : "—";
const fmtDateTime = (d?: string | null) =>
  d ? new Date(d).toLocaleString("fr-FR", { day: "2-digit", month: "2-digit", hour: "2-digit", minute: "2-digit" }) : "—";
const fmtXof = (n: number) => `${Number(n || 0).toLocaleString("fr-FR")} FCFA`;

interface CheckoutState {
  open: boolean;
  type: "PLAN" | "TOPUP";
  plan?: settingsService.WhatsappPlanCard;
  cycle: "MONTHLY" | "ANNUAL";
  /** ⭐ 2026-12-07 — méthode choisie : null = écran de choix, en ligne (FedaPay) ou espèces. */
  method?: "online" | "cash" | null;
}

export default function WhatsappSettingsTab() {
  const { tenant } = useAppSession() as any;
  const effectiveTenantId = tenant?.id as string | undefined;
  const [loading, setLoading] = useState(true);
  const [overview, setOverview] = useState<settingsService.WhatsappOverview | null>(null);
  const [plans, setPlans] = useState<settingsService.WhatsappPlanCard[]>([]);
  const [cycle, setCycle] = useState<"MONTHLY" | "ANNUAL">("MONTHLY");
  const [history, setHistory] = useState<Array<Record<string, any>>>([]);
  const [blocked, setBlocked] = useState<settingsService.WhatsappBlockedItem[]>([]);
  const [payments, setPayments] = useState<Array<Record<string, any>>>([]);
  const [templates, setTemplates] = useState<Array<Record<string, any>>>([]);
  const [checkout, setCheckout] = useState<CheckoutState | null>(null);
  // ⭐ LOT 225 — paiement MANUEL en espèces + code OTP vers le compte Academia Helm
  const [otpStep, setOtpStep] = useState<"declare" | "code">("declare");
  const [otpCode, setOtpCode] = useState("");
  const [otpReference, setOtpReference] = useState<string | null>(null);
  const [otpMessage, setOtpMessage] = useState<string | null>(null);
  const [paying, setPaying] = useState(false);
  // ⭐ LOT 225 — préférences d'envoi (Cloud prioritaire sur le lien + reçu auto)
  const [cloudPreferred, setCloudPreferred] = useState(true);
  const [autoSendReceipts, setAutoSendReceipts] = useState(false);
  const [pollingRef, setPollingRef] = useState<string | null>(null);
  const [resending, setResending] = useState<string | null>(null);
  const [syncing, setSyncing] = useState(false);
  // ⭐ 2026-12-20 — sous-onglet « Numéros non WhatsApp » (avis Meta AI)
  const [invalidNumbers, setInvalidNumbers] = useState<settingsService.WhatsappInvalidNumberItem[]>([]);
  const [invalidStats, setInvalidStats] = useState<{ total: number; last30d: number }>({ total: 0, last30d: 0 });
  const [unlocking, setUnlocking] = useState<string | null>(null);
  const pollTimer = useRef<ReturnType<typeof setInterval> | null>(null);

  const loadAll = useCallback(async () => {
    setLoading(true);
    try {
      const [ov, pl, hist, blk, pays] = await Promise.all([
        settingsService.getWhatsappOverview(effectiveTenantId),
        settingsService.getWhatsappPlans(effectiveTenantId),
        settingsService.getWhatsappHistory(1, 15, effectiveTenantId),
        settingsService.getWhatsappBlocked(effectiveTenantId),
        settingsService.getWhatsappPayments(effectiveTenantId),
      ]);
      setOverview(ov as any);
      setPlans((pl as any)?.plans ?? []);
      setCycle(((pl as any)?.billingCycle === "ANNUAL" ? "ANNUAL" : "MONTHLY") as "MONTHLY" | "ANNUAL");
      setHistory((hist as any)?.items ?? []);
      setBlocked((blk as any)?.items ?? []);
      setPayments(pays as any ?? []);
      // ⭐ LOT 225 — préférences d'envoi de l'école
      try {
        const prefs: any = await settingsService.getWhatsappPreferences(effectiveTenantId);
        setCloudPreferred(prefs?.cloudPreferred !== false);
        setAutoSendReceipts(!!prefs?.autoSendReceipts);
      } catch { /* préférences optionnelles */ }
      // ⭐ 2026-12-20 — registre des numéros hors WhatsApp (chargement optionnel :
      //    ne doit jamais faire échouer le chargement du reste de l'onglet)
      try {
        const inv: any = await settingsService.getWhatsappInvalidNumbers(effectiveTenantId);
        setInvalidNumbers(inv?.items ?? []);
        setInvalidStats({ total: inv?.total ?? 0, last30d: inv?.last30d ?? 0 });
      } catch { /* registre optionnel */ }
    } catch (e: any) {
      toast.error(e?.message || "Erreur de chargement du module WhatsApp");
    } finally {
      setLoading(false);
    }
  }, [effectiveTenantId]);

  useEffect(() => {
    loadAll();
    // ⭐ 2026-12-07 — reprise du sondage au retour de la page FedaPay : le
    // callback renvoie vers ?tab=whatsapp&wa_payment=<reference> (ou
    // wa_payment=cancelled:<reference> si le paiement a été abandonné).
    try {
      const params = new URLSearchParams(window.location.search);
      const waPayment = params.get("wa_payment");
      if (waPayment) {
        if (waPayment.startsWith("cancelled:")) {
          toast.info("Paiement annulé", { description: "Aucun montant n'a été débité. Vous pouvez relancer le paiement à tout moment." });
        } else {
          toast.info("Paiement en cours de confirmation", { description: "Le statut est vérifié automatiquement — vous pouvez quitter cette page." });
          startPolling(waPayment);
        }
        // Nettoyage de l'URL (évite de relancer le sondage à chaque rechargement)
        params.delete("wa_payment");
        const qs = params.toString();
        window.history.replaceState({}, "", `${window.location.pathname}${qs ? `?${qs}` : ""}`);
      }
    } catch { /* navigation SSR ou URL indisponible */ }
    // Sondage du statut d'un paiement en cours (repli du webhook FeexPay).
    return () => {
      if (pollTimer.current) clearInterval(pollTimer.current);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [loadAll]);

  const startPolling = (reference: string) => {
    setPollingRef(reference);
    if (pollTimer.current) clearInterval(pollTimer.current);
    pollTimer.current = setInterval(async () => {
      try {
        const st: any = await settingsService.getWhatsappPaymentStatus(reference, effectiveTenantId);
        if (st?.status && st.status !== "PENDING") {
          if (pollTimer.current) clearInterval(pollTimer.current);
          setPollingRef(null);
          if (st.status === "SUCCESSFUL") {
            toast.success("Paiement confirmé", { description: "Votre plan WhatsApp est actif." });
          } else {
            toast.error("Paiement non abouti", { description: "Réessayez ou contactez l'école." });
          }
          loadAll();
        }
      } catch {
        /* le webhook reste la source de vérité */
      }
    }, 6000);
  };

  // ⭐ 2026-12-07 — paiement EN LIGNE (FedaPay, même passerelle que le sign-up) :
  // crée la session puis redirection pleine page vers le checkout sécurisé.
  // L'argent est encaissé directement sur le compte Academia Helm (YEHI OR Tech)
  // et l'abonnement s'active à la confirmation webhook / vérification.
  const handlePayOnline = async () => {
    if (!checkout) return;
    setPaying(true);
    try {
      const res: any = await settingsService.createWhatsappOnlinePayment(
        {
          type: checkout.type,
          planId: checkout.plan?.id,
          billingCycle: checkout.cycle,
        },
        effectiveTenantId,
      );
      const paymentPageUrl = res?.paymentUrl ?? res?.payment_url;
      if (!paymentPageUrl) {
        throw new Error(res?.message || "URL de paiement non reçue de FedaPay");
      }
      toast.success("Session de paiement créée", { description: "Redirection vers la page de paiement sécurisée…" });
      // Même pattern que le sign-up : redirection pleine page (évite l'iframe tronquée).
      window.location.href = paymentPageUrl;
    } catch (e: any) {
      toast.error(e?.message || "Échec de l'initialisation du paiement en ligne");
      setPaying(false);
    }
  };

  // ⭐ LOT 225 — étape 1 : déclarer le paiement en espèces → code OTP envoyé
  // au compte Academia Helm (email YEHI OR Tech, pattern onglet Bilingue).
  const handleDeclareCash = async () => {
    if (!checkout) return;
    setPaying(true);
    try {
      const res: any = await settingsService.requestWhatsappManualOtp(
        {
          type: checkout.type,
          planId: checkout.plan?.id,
          billingCycle: checkout.cycle,
        },
        effectiveTenantId,
      );
      setOtpReference(res?.reference ?? null);
      setOtpMessage(res?.message || "Un code de validation a été envoyé au compte Academia Helm (YEHI OR Tech).");
      setOtpStep("code");
      toast.success("Demande enregistrée", { description: "Contactez YEHI OR Tech pour obtenir le code de validation." });
      loadAll();
    } catch (e: any) {
      toast.error(e?.message || "Échec de la demande de code");
    } finally {
      setPaying(false);
    }
  };

  // ⭐ LOT 225 — étape 2 : saisir le code OTP reçu de l'admin → activation /
  // renouvellement immédiat de l'abonnement WhatsApp Cloud.
  const handleVerifyOtp = async () => {
    if (!otpReference) return;
    if (!otpCode || !/^\d{6}$/.test(otpCode.trim())) {
      toast.error("Saisissez le code à 6 chiffres communiqué par YEHI OR Tech");
      return;
    }
    setPaying(true);
    try {
      const res: any = await settingsService.verifyWhatsappManualOtp(
        { reference: otpReference, code: otpCode.trim() },
        effectiveTenantId,
      );
      toast.success("Abonnement activé", { description: res?.message || "Votre plan WhatsApp Cloud est actif." });
      setCheckout(null);
      setOtpStep("declare");
      setOtpCode("");
      setOtpReference(null);
      setOtpMessage(null);
      loadAll();
    } catch (e: any) {
      toast.error(e?.message || "Code invalide");
    } finally {
      setPaying(false);
    }
  };

  // ⭐ LOT 225 — bascule des préférences d'envoi (Cloud prioritaire / reçu auto)
  const togglePreference = async (key: "cloudPreferred" | "autoSendReceipts", enabled: boolean) => {
    const prev = key === "cloudPreferred" ? cloudPreferred : autoSendReceipts;
    // Optimiste puis repli en cas d'erreur
    if (key === "cloudPreferred") setCloudPreferred(enabled);
    else setAutoSendReceipts(enabled);
    try {
      const r: any = await settingsService.setWhatsappPreferences({ [key]: enabled }, effectiveTenantId);
      if (typeof r?.cloudPreferred === "boolean") setCloudPreferred(r.cloudPreferred);
      if (typeof r?.autoSendReceipts === "boolean") setAutoSendReceipts(r.autoSendReceipts);
      toast.success(
        key === "cloudPreferred"
          ? (enabled ? "Envoi par API WhatsApp Cloud prioritaire" : "Priorité à l'envoi par lien WhatsApp")
          : (enabled ? "Envoi automatique du reçu activé" : "Envoi automatique du reçu désactivé"),
      );
    } catch (e: any) {
      if (key === "cloudPreferred") setCloudPreferred(prev);
      else setAutoSendReceipts(prev);
      toast.error(e?.message || "Erreur d'enregistrement");
    }
  };

  const handleResend = async (id: string) => {
    setResending(id);
    try {
      const r: any = await settingsService.resendWhatsappBlocked(id, effectiveTenantId);
      if (r?.success) {
        toast.success("Message renvoyé", { description: "Il repart par l'API WhatsApp dès que la file l'admet." });
      } else {
        toast.error("Renvoi impossible", { description: r?.error || "Vérifiez le quota et le plan." });
      }
      loadAll();
    } catch (e: any) {
      toast.error(e?.message || "Erreur de renvoi");
    } finally {
      setResending(null);
    }
  };

  // ⭐ 2026-12-20 — déblocage MANUEL d'un numéro consigné (parent a installé
  // WhatsApp ou numéro corrigé dans la fiche) : le prochain envoi repasse par
  // le filtre contacts normal — JAMAIS de retry automatique.
  const handleUnlockNumber = async (id: string) => {
    setUnlocking(id);
    try {
      await settingsService.unlockWhatsappInvalidNumber(id, effectiveTenantId);
      setInvalidNumbers((list) => list.filter((n) => n.id !== id));
      setInvalidStats((s) => ({ ...s, total: Math.max(0, s.total - 1) }));
      toast.success("Numéro débloqué", { description: "Le prochain envoi repassera par la vérification WhatsApp normale." });
    } catch (e: any) {
      toast.error(e?.message || "Erreur de déblocage");
    } finally {
      setUnlocking(null);
    }
  };

  const handleSyncTemplates = async () => {
    setSyncing(true);
    try {
      const r: any = await settingsService.syncWhatsappTemplates();
      setTemplates(r?.templates ?? []);
      toast.success(
        r?.syncedFromMeta ? "Statuts synchronisés avec Meta" : "Statuts des modèles rechargés",
        { description: r?.syncedFromMeta ? undefined : "La synchronisation Meta nécessite le mode live." },
      );
    } catch (e: any) {
      toast.error(e?.message || "Erreur de synchronisation");
    } finally {
      setSyncing(false);
    }
  };

  const toggleEmailFallback = async (enabled: boolean) => {
    try {
      await settingsService.setWhatsappEmailFallback(enabled, effectiveTenantId);
      setOverview((ov) => (ov ? { ...ov, subscription: { ...ov.subscription, emailFallback: enabled } } : ov));
      toast.success(enabled ? "Repli par e-mail activé" : "Repli par e-mail désactivé");
    } catch (e: any) {
      toast.error(e?.message || "Erreur");
    }
  };

  if (loading) {
    return (
      <div className="flex items-center justify-center py-16 text-slate-500">
        <Loader2 className="w-5 h-5 animate-spin mr-2" /> Chargement du module WhatsApp…
      </div>
    );
  }

  const gauge = overview?.gauge;
  const banner = overview?.banner ?? "aucun_plan";
  const isSimulation = overview?.mode === "simulation";
  // ⭐ 2026-12-07 — essais gratuits API Cloud (2 offerts à chaque abonnement)
  const trialSendsRemaining = overview?.trialSendsRemaining ?? overview?.subscription?.trialSendsRemaining ?? 0;
  const trialSendsPerSubscription = overview?.trialSendsPerSubscription ?? 2;

  const bannerCfg: Record<string, { cls: string; icon: any; label: string; desc: string }> = {
    actif: {
      cls: "bg-emerald-50 border-emerald-200 text-emerald-900",
      icon: CheckCircle2,
      label: "WhatsApp actif",
      desc: `Plan ${overview?.subscription?.planName ?? ""} — les notifications partent par l'API officielle de WhatsApp.`,
    },
    quota_atteint: {
      cls: "bg-amber-50 border-amber-300 text-amber-900",
      icon: BatteryLow,
      label: "Quota atteint — envois bloqués",
      desc: "Achetez une recharge de 500 crédits ou passez au plan supérieur pour débloquer les envois.",
    },
    expire: {
      cls: "bg-rose-50 border-rose-300 text-rose-900",
      icon: AlertTriangle,
      label: "Plan expiré",
      desc: "Réactivez votre plan pour que les envois WhatsApp reprennent.",
    },
    aucun_plan: {
      cls: "bg-slate-50 border-slate-300 text-slate-700",
      icon: Info,
      label: "Aucun plan WhatsApp actif",
      desc: "Activez un plan ci-dessous pour envoyer reçus, rappels, absences et bulletins par WhatsApp.",
    },
  };
  const BannerIcon = bannerCfg[banner].icon;

  return (
    <div className="space-y-6">
      {/* ─── 1. Bandeau de statut (CDC §4.1) ─── */}
      <div className={cn("border rounded-xl p-4 flex items-start gap-3", bannerCfg[banner].cls)}>
        <BannerIcon className="w-5 h-5 mt-0.5 shrink-0" />
        <div className="flex-1">
          <p className="font-semibold text-sm">{bannerCfg[banner].label}</p>
          <p className="text-xs mt-0.5 opacity-80">{bannerCfg[banner].desc}</p>
          {trialSendsRemaining > 0 && (
            <p className="text-xs mt-1 font-semibold flex items-center gap-1">
              <BadgeCheck className="w-3.5 h-3.5" />
              {trialSendsRemaining} essai{trialSendsRemaining > 1 ? "s" : ""} gratuit{trialSendsRemaining > 1 ? "s" : ""}
              {" "}d'envoi par API Cloud restant{trialSendsRemaining > 1 ? "s" : ""} (sur {trialSendsPerSubscription} offerts à chaque abonnement)
            </p>
          )}
          {pollingRef && (
            <p className="text-xs mt-1 flex items-center gap-1 font-medium">
              <Loader2 className="w-3 h-3 animate-spin" /> Paiement {pollingRef} en cours de confirmation…
            </p>
          )}
        </div>
        <button
          onClick={loadAll}
          className="p-1.5 rounded-md hover:bg-white/60 transition"
          title="Rafraîchir"
        >
          <RefreshCw className="w-4 h-4" />
        </button>
      </div>

      {/* ─── 2. Jauge de consommation (CDC §4.2) ─── */}
      {gauge && overview?.subscription?.hasSubscription && (
        <div className="bg-white border border-slate-200 rounded-xl p-4">
          <div className="flex items-center justify-between mb-2">
            <div className="flex items-center gap-2">
              <BatteryFull className="w-4 h-4 text-emerald-600" />
              <h3 className="text-sm font-semibold text-slate-800">Consommation du cycle</h3>
            </div>
            <span className="text-xs text-slate-500">
              Remise à zéro le <b>{fmtDate(gauge.resetDate)}</b>
            </span>
          </div>
          <div className="h-3 w-full rounded-full bg-slate-100 overflow-hidden flex">
            <div
              className={cn(
                "h-full",
                gauge.usedPct >= 100 ? "bg-red-500" : gauge.usedPct >= 80 ? "bg-amber-500" : "bg-emerald-500",
              )}
              style={{ width: `${Math.min(100, gauge.usedPct)}%` }}
            />
            <div
              className="h-full bg-blue-300"
              style={{ width: `${Math.min(100 - Math.min(100, gauge.usedPct), (gauge.creditsReserved / Math.max(1, gauge.creditsQuota + gauge.topupCredits)) * 100)}%` }}
            />
          </div>
          <div className="grid grid-cols-2 sm:grid-cols-4 gap-3 mt-3 text-xs">
            <div><p className="text-slate-500">Quota du plan</p><p className="font-bold text-slate-800">{gauge.creditsQuota}</p></div>
            <div><p className="text-slate-500">Consommés</p><p className="font-bold text-slate-800">{gauge.creditsUsed}</p></div>
            <div><p className="text-slate-500">Réservés (en cours)</p><p className="font-bold text-blue-700">{gauge.creditsReserved}</p></div>
            <div><p className="text-slate-500">Restants</p><p className="font-bold text-emerald-700">{gauge.remaining}{gauge.topupCredits > 0 ? ` (+${gauge.topupCredits} recharge)` : ""}</p></div>
          </div>
          {overview.alertLevel >= 80 && (
            <p className="mt-2 text-xs font-medium text-amber-700 flex items-center gap-1">
              <AlertTriangle className="w-3.5 h-3.5" />
              {overview.alertLevel >= 100
                ? "100 % du quota consommé — les envois sont bloqués. Un e-mail d'alerte a été envoyé à l'administrateur."
                : "80 % du quota consommé — pensez à recharger. Un e-mail d'alerte a été envoyé à l'administrateur."}
            </p>
          )}
        </div>
      )}

      {/* ─── 2-bis. Mode d'envoi (LOT 225 — exigence promoteur) ─── */}
      <div className="bg-white border border-slate-200 rounded-xl p-4">
        <h3 className="text-sm font-semibold text-slate-800 flex items-center gap-2 mb-1">
          <WhatsAppIcon className="w-4 h-4" /> Mode d&apos;envoi WhatsApp
        </h3>
        <p className="text-xs text-slate-500 mb-3">
          Paramétrez comment l&apos;école envoie ses messages WhatsApp. L&apos;envoi par
          API Cloud (officiel Meta, automatique) PRIME sur l&apos;envoi par lien
          WhatsApp tant que le quota de l&apos;école n&apos;est pas épuisé ; si le quota ne
          suffit plus, le système refuse l&apos;envoi Cloud et vous propose de passer
          par l&apos;envoi par lien WhatsApp.
        </p>
        <div className="space-y-3">
          <div className="flex items-start justify-between gap-4">
            <div>
              <p className="text-sm font-medium text-slate-800">Envoi par API WhatsApp Cloud (prioritaire)</p>
              <p className="text-xs text-slate-500 mt-0.5">
                Les boutons d&apos;envoi (reçus, bulletins, notifications) utilisent l&apos;API
                officielle de WhatsApp avec vos crédits. Désactivé → priorité à l&apos;envoi
                par lien WhatsApp (ouverture manuelle, sans consommation de crédits).
              </p>
            </div>
            <button
              className={cn(
                "relative w-11 h-6 rounded-full transition shrink-0",
                cloudPreferred ? "bg-emerald-500" : "bg-slate-300",
              )}
              onClick={() => togglePreference("cloudPreferred", !cloudPreferred)}
              title={cloudPreferred ? "API Cloud prioritaire" : "Lien WhatsApp prioritaire"}
            >
              <span className={cn(
                "absolute top-0.5 h-5 w-5 rounded-full bg-white shadow transition-all",
                cloudPreferred ? "left-[22px]" : "left-0.5",
              )} />
            </button>
          </div>
          <div className="flex items-start justify-between gap-4 border-t border-slate-100 pt-3">
            <div>
              <p className="text-sm font-medium text-slate-800">Envoi automatique du reçu à chaque encaissement</p>
              <p className="text-xs text-slate-500 mt-0.5">
                Dès qu&apos;un encaissement est enregistré, le message de paiement avec le
                reçu part AUTOMATIQUEMENT aux parents par l&apos;API WhatsApp — si et
                seulement si le quota de l&apos;école reste suffisant. Si le quota ne reste
                pas, l&apos;envoi automatique est refusé et l&apos;école peut passer par
                l&apos;envoi par lien WhatsApp (bouton de chaque reçu).
              </p>
            </div>
            <button
              className={cn(
                "relative w-11 h-6 rounded-full transition shrink-0",
                autoSendReceipts ? "bg-emerald-500" : "bg-slate-300",
              )}
              onClick={() => togglePreference("autoSendReceipts", !autoSendReceipts)}
              title={autoSendReceipts ? "Reçu envoyé automatiquement" : "Reçu non automatique"}
            >
              <span className={cn(
                "absolute top-0.5 h-5 w-5 rounded-full bg-white shadow transition-all",
                autoSendReceipts ? "left-[22px]" : "left-0.5",
              )} />
            </button>
          </div>
        </div>
      </div>

      {/* ─── 3. Catalogue des plans (CDC §4.3, §16) ─── */}
      <div className="bg-white border border-slate-200 rounded-xl p-4">
        <div className="flex items-center justify-between mb-3">
          <h3 className="text-sm font-semibold text-slate-800 flex items-center gap-2">
            <Coins className="w-4 h-4 text-emerald-600" /> Plans d&apos;abonnement WhatsApp
          </h3>
          <div className="flex items-center gap-1 bg-slate-100 rounded-full p-0.5 text-xs">
            <button
              className={cn("px-3 py-1 rounded-full font-medium transition", cycle === "MONTHLY" ? "bg-white shadow text-slate-900" : "text-slate-500")}
              onClick={() => setCycle("MONTHLY")}
            >
              Mensuel
            </button>
            <button
              className={cn("px-3 py-1 rounded-full font-medium transition", cycle === "ANNUAL" ? "bg-white shadow text-slate-900" : "text-slate-500")}
              onClick={() => setCycle("ANNUAL")}
            >
              Annuel <span className="text-emerald-600 font-semibold">(2 mois offerts)</span>
            </button>
          </div>
        </div>
        <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-3">
          {plans.map((p) => {
            const price = cycle === "ANNUAL" ? p.priceAnnualXof : p.priceMonthlyXof;
            const credits = cycle === "ANNUAL" ? p.monthlyCredits * 12 : p.monthlyCredits;
            return (
              <div
                key={p.id}
                className={cn(
                  "rounded-xl border p-4 flex flex-col gap-2 relative",
                  p.isCurrent ? "border-emerald-400 bg-emerald-50/40" : "border-slate-200 bg-white",
                )}
              >
                {p.isCurrent && (
                  <span className="absolute -top-2 left-3 bg-emerald-500 text-white text-[10px] font-bold px-2 py-0.5 rounded-full">
                    Plan actuel
                  </span>
                )}
                <div>
                  <p className="font-bold text-slate-900 text-sm">{p.name}</p>
                  <p className="text-[11px] text-slate-500">{p.targetAudience}</p>
                </div>
                <p className="text-lg font-extrabold text-slate-900">
                  {fmtXof(price)}
                  <span className="text-[11px] font-medium text-slate-500"> / {cycle === "ANNUAL" ? "an" : "mois"}</span>
                </p>
                <p className="text-xs text-slate-600 font-medium">
                  {credits.toLocaleString("fr-FR")} crédits{cycle === "ANNUAL" ? " pour l'année" : " / mois"}
                </p>
                <p className="text-[11px] text-emerald-700 font-semibold flex items-center gap-1">
                  <BadgeCheck className="w-3 h-3" /> 2 essais gratuits API Cloud inclus
                </p>
                <ul className="text-[11px] text-slate-600 space-y-1 flex-1">
                  {(p.benefits ?? []).slice(0, 4).map((b, i) => (
                    <li key={i} className="flex gap-1"><CheckCircle2 className="w-3 h-3 text-emerald-500 mt-0.5 shrink-0" />{b}</li>
                  ))}
                </ul>
                <button
                  className={cn(
                    "mt-1 w-full text-xs font-semibold rounded-lg py-2 transition flex items-center justify-center gap-1.5",
                    p.isCurrent
                      ? "bg-slate-100 text-slate-700 hover:bg-slate-200"
                      : "bg-emerald-600 text-white hover:bg-emerald-700",
                  )}
                  onClick={() => setCheckout({ open: true, type: "PLAN", plan: p, cycle })}
                >
                  <Smartphone className="w-3.5 h-3.5" />
                  {p.isCurrent ? "Renouveler" : "Activer"}
                </button>
              </div>
            );
          })}
        </div>
        {/* Recharge (CDC §3, §4.5) */}
        <div className="mt-3 flex items-center justify-between bg-indigo-50 border border-indigo-200 rounded-lg px-4 py-3">
          <div className="text-xs text-indigo-900">
            <p className="font-semibold">Recharge — 500 crédits à 4 000 FCFA</p>
            <p className="opacity-75">Valable 90 jours, consommée après le quota du plan. Débloque les envois immédiatement.</p>
          </div>
          <button
            className="bg-indigo-600 text-white text-xs font-semibold rounded-lg px-4 py-2 hover:bg-indigo-700 transition flex items-center gap-1.5 shrink-0"
            onClick={() => setCheckout({ open: true, type: "TOPUP", cycle })}
          >
            <BatteryCharging className="w-4 h-4" /> Acheter 500 crédits
          </button>
        </div>
      </div>

      {/* ─── 4. Abonnement : paiement EN LIGNE (FedaPay) ou espèces + code ─── */}
      {checkout && (
        <div className="fixed inset-0 z-50 bg-black/40 flex items-center justify-center p-4" onClick={() => !paying && setCheckout(null)}>
          <div className="bg-white rounded-2xl max-w-md w-full p-5 space-y-4 max-h-[92vh] overflow-y-auto" onClick={(e) => e.stopPropagation()}>
            <h3 className="text-base font-bold text-slate-900 flex items-center gap-2">
              <Smartphone className="w-5 h-5 text-emerald-600" />
              {checkout.type === "TOPUP"
                ? "Recharge 500 crédits — 4 000 FCFA"
                : `Plan ${checkout.plan?.name} — ${fmtXof(checkout.cycle === "ANNUAL" ? checkout.plan?.priceAnnualXof ?? 0 : checkout.plan?.priceMonthlyXof ?? 0)}`}
            </h3>

            {!checkout.method ? (
              /* ── Écran de choix du mode de paiement (2026-12-07) ── */
              <>
                <p className="text-xs text-slate-600">
                  Choisissez votre mode de paiement pour activer ou renouveler votre abonnement WhatsApp Cloud.
                  Chaque abonnement inclut <b>2 essais gratuits</b> d&apos;envoi par API WhatsApp Cloud.
                </p>
                <button
                  className="w-full text-left border-2 border-emerald-500 bg-emerald-50/60 rounded-xl p-4 hover:bg-emerald-50 transition disabled:opacity-60"
                  onClick={handlePayOnline}
                  disabled={paying}
                >
                  <span className="flex items-center gap-2 font-bold text-sm text-slate-900">
                    {paying ? <Loader2 className="w-4 h-4 animate-spin" /> : <BadgeCheck className="w-4 h-4 text-emerald-600" />}
                    Paiement en ligne — FedaPay
                  </span>
                  <span className="block text-xs text-slate-600 mt-1">
                    Mobile Money (MTN, Moov, Orange, Wave…) ou carte bancaire. L&apos;argent est encaissé
                    directement sur le compte Academia Helm et votre abonnement s&apos;active automatiquement
                    dès la confirmation du paiement.
                  </span>
                  <span className="inline-block mt-2 text-[11px] font-semibold bg-emerald-600 text-white rounded-full px-2.5 py-1">
                    Recommandé — activation immédiate
                  </span>
                </button>
                <button
                  className="w-full text-left border border-slate-300 bg-white rounded-xl p-4 hover:bg-slate-50 transition disabled:opacity-60"
                  onClick={() => setCheckout({ ...checkout, method: "cash" })}
                  disabled={paying}
                >
                  <span className="flex items-center gap-2 font-bold text-sm text-slate-900">
                    <Smartphone className="w-4 h-4 text-slate-500" />
                    Espèces + code de validation
                  </span>
                  <span className="block text-xs text-slate-600 mt-1">
                    Vous avez payé en espèces auprès de YEHI OR Tech ? Un code de validation est envoyé sur le
                    compte Academia Helm ; saisissez-le ici pour activer votre abonnement.
                  </span>
                </button>
                <div className="flex justify-end">
                  <button className="px-4 py-2 text-sm text-slate-600 hover:bg-slate-100 rounded-lg" onClick={() => setCheckout(null)} disabled={paying}>
                    Annuler
                  </button>
                </div>
              </>
            ) : otpStep === "declare" ? (
              /* ── ESPÈCES étape 1 : déclaration du paiement ── */
              <>
                <p className="text-xs text-slate-600">
                  Avez-vous payé <b>en espèces</b> auprès de YEHI OR Tech ? Le système envoie un
                  <b> code de validation</b> sur le <b>compte Academia Helm</b> (comme pour
                  les autres onglets des Paramètres). Contactez YEHI OR Tech après votre
                  paiement pour obtenir le code, puis saisissez-le pour activer ou
                  renouveler votre abonnement WhatsApp Cloud.
                </p>
                <div className="bg-slate-50 border border-slate-200 rounded-lg p-3 text-xs text-slate-600">
                  <p className="font-semibold text-slate-700 mb-1">Procédure</p>
                  <p>1. Payez en espèces et conservez votre reçu.</p>
                  <p>2. Cliquez ci-dessous : un code OTP est envoyé au compte Academia Helm.</p>
                  <p>3. Récupérez le code auprès de YEHI OR Tech (valable 30 minutes).</p>
                  <p>4. Saisissez le code → votre abonnement est activé ou renouvelé aussitôt.</p>
                </div>
                <div className="flex gap-2 justify-end">
                  <button className="px-4 py-2 text-sm text-slate-600 hover:bg-slate-100 rounded-lg" onClick={() => setCheckout({ ...checkout, method: null })} disabled={paying}>
                    Autres modes
                  </button>
                  <button className="px-4 py-2 text-sm text-slate-600 hover:bg-slate-100 rounded-lg" onClick={() => setCheckout(null)} disabled={paying}>
                    Annuler
                  </button>
                  <button
                    className="bg-emerald-600 text-white text-sm font-semibold rounded-lg px-4 py-2 hover:bg-emerald-700 flex items-center gap-1.5 disabled:opacity-60"
                    onClick={handleDeclareCash}
                    disabled={paying}
                  >
                    {paying ? <Loader2 className="w-4 h-4 animate-spin" /> : <Smartphone className="w-4 h-4" />}
                    J&apos;ai payé en espèces — obtenir le code
                  </button>
                </div>
              </>
            ) : (
              /* ── ESPÈCES étape 2 : saisie du code de validation ── */
              <>
                <div className="bg-blue-50 border border-blue-200 rounded-lg p-3 text-xs text-blue-900 flex items-start gap-2">
                  <Info className="w-4 h-4 mt-0.5 shrink-0" />
                  <span>{otpMessage}</span>
                </div>
                <div>
                  <label className="text-xs font-medium text-slate-700">Code de validation (6 chiffres)</label>
                  <input
                    value={otpCode}
                    onChange={(e) => setOtpCode(e.target.value.replace(/\D/g, "").slice(0, 6))}
                    placeholder="••••••"
                    inputMode="numeric"
                    className="mt-1 w-full border border-slate-300 rounded-lg px-3 py-2 text-center text-lg tracking-[8px] font-bold focus:outline-none focus:ring-2 focus:ring-emerald-500"
                  />
                </div>
                <div className="flex gap-2 justify-end">
                  <button
                    className="px-4 py-2 text-sm text-slate-600 hover:bg-slate-100 rounded-lg"
                    onClick={() => { setOtpStep("declare"); setOtpCode(""); setOtpReference(null); }}
                    disabled={paying}
                  >
                    Retour
                  </button>
                  <button
                    className="bg-emerald-600 text-white text-sm font-semibold rounded-lg px-4 py-2 hover:bg-emerald-700 flex items-center gap-1.5 disabled:opacity-60"
                    onClick={handleVerifyOtp}
                    disabled={paying || otpCode.length !== 6}
                  >
                    {paying ? <Loader2 className="w-4 h-4 animate-spin" /> : <BadgeCheck className="w-4 h-4" />}
                    Valider et activer
                  </button>
                </div>
              </>
            )}
          </div>
        </div>
      )}

      {/* ─── 5. Option repli e-mail + consentement + modèles (CDC §4.9, §4.11, §10) ─── */}
      <div className="grid grid-cols-1 lg:grid-cols-3 gap-3">
        <div className="bg-white border border-slate-200 rounded-xl p-4">
          <h4 className="text-sm font-semibold text-slate-800 flex items-center gap-2"><Mail className="w-4 h-4 text-blue-600" /> Repli par e-mail</h4>
          <p className="text-xs text-slate-500 mt-1 mb-2">Si WhatsApp est bloqué (quota), le message part par e-mail au lieu d&apos;être perdu.</p>
          <button
            className={cn(
              "text-xs font-semibold rounded-full px-3 py-1.5 transition",
              overview?.subscription?.emailFallback ? "bg-blue-600 text-white" : "bg-slate-100 text-slate-600",
            )}
            onClick={() => toggleEmailFallback(!overview?.subscription?.emailFallback)}
          >
            {overview?.subscription?.emailFallback ? "Activé" : "Désactivé (défaut)"}
          </button>
        </div>
        <div className="bg-white border border-slate-200 rounded-xl p-4">
          <h4 className="text-sm font-semibold text-slate-800 flex items-center gap-2"><Users className="w-4 h-4 text-violet-600" /> Consentement</h4>
          <div className="mt-2 flex gap-4 text-xs">
            <div><p className="text-slate-500">Parents inscrits</p><p className="font-bold text-slate-800 text-base">{overview?.consentStats?.optedIn ?? 0}</p></div>
            <div><p className="text-slate-500">Désinscrits (STOP)</p><p className="font-bold text-rose-600 text-base">{overview?.consentStats?.optedOut ?? 0}</p></div>
            <div><p className="text-slate-500">Messages Cloud</p><p className="font-bold text-slate-800 text-base">{overview?.messagesTotal ?? 0}</p></div>
          </div>
        </div>
        <div className="bg-white border border-slate-200 rounded-xl p-4">
          <div className="flex items-center justify-between">
            <h4 className="text-sm font-semibold text-slate-800 flex items-center gap-2"><BadgeCheck className="w-4 h-4 text-slate-600" /> Modèles Meta</h4>
            <button
              className="text-[11px] font-semibold text-slate-600 hover:bg-slate-100 rounded-lg px-2 py-1 flex items-center gap-1"
              onClick={handleSyncTemplates}
              disabled={syncing}
            >
              {syncing ? <Loader2 className="w-3 h-3 animate-spin" /> : <RefreshCw className="w-3 h-3" />} Synchroniser
            </button>
          </div>
          <p className="text-[11px] text-slate-500 mt-1">
            {templates.length > 0 ? templates.map((t) => `${t.templateKey} (${t.metaStatus})`).join(" · ") : "Cliquez sur Synchroniser pour charger les statuts d'approbation."}
          </p>
          {isSimulation && (
            <p className="text-[10px] text-amber-700 mt-1 flex items-center gap-1">
              <Info className="w-3 h-3" /> Mode simulation : les envois sont acceptés sans appel réel à Meta (mise en service progressive).
            </p>
          )}
        </div>
      </div>

      {/* ─── 6. Messages bloqués + Renvoyer (CDC §4.7) ─── */}
      <div className="bg-white border border-slate-200 rounded-xl p-4">
        <h3 className="text-sm font-semibold text-slate-800 flex items-center gap-2 mb-3">
          <Ban className="w-4 h-4 text-amber-600" /> Messages bloqués ou échoués
        </h3>
        {blocked.length === 0 ? (
          <p className="text-xs text-slate-500">Aucun message bloqué — tous les envois sont partis.</p>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-xs">
              <thead>
                <tr className="text-left text-slate-500 border-b border-slate-200">
                  <th className="py-2 pr-3 font-medium">Date</th>
                  <th className="py-2 pr-3 font-medium">Destinataire</th>
                  <th className="py-2 pr-3 font-medium">Module</th>
                  <th className="py-2 pr-3 font-medium">Modèle</th>
                  <th className="py-2 pr-3 font-medium">Motif</th>
                  <th className="py-2 font-medium"></th>
                </tr>
              </thead>
              <tbody>
                {blocked.map((b) => (
                  <tr key={b.id} className="border-b border-slate-100">
                    <td className="py-2 pr-3 whitespace-nowrap">{fmtDateTime(b.createdAt)}</td>
                    <td className="py-2 pr-3">{b.recipientName || b.recipient}</td>
                    <td className="py-2 pr-3">{b.module}</td>
                    <td className="py-2 pr-3">{b.templateKey}</td>
                    <td className="py-2 pr-3 text-amber-700">{b.blockedReason || b.errorMessage || b.status}</td>
                    <td className="py-2">
                      <button
                        className="text-[11px] font-semibold text-emerald-700 hover:bg-emerald-50 rounded-lg px-2 py-1 flex items-center gap-1 disabled:opacity-50"
                        onClick={() => handleResend(b.id)}
                        disabled={resending === b.id}
                        title="Renvoi manuel — jamais automatique (information périmée)"
                      >
                        {resending === b.id ? <Loader2 className="w-3 h-3 animate-spin" /> : <Undo2 className="w-3 h-3" />}
                        Renvoyer
                      </button>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>

      {/* ─── 6-bis. Numéros non WhatsApp (2026-12-20, avis Meta AI) ─── */}
      <div className="bg-white border border-slate-200 rounded-xl p-4">
        <div className="flex items-center justify-between mb-1">
          <h3 className="text-sm font-semibold text-slate-800 flex items-center gap-2">
            <PhoneOff className="w-4 h-4 text-rose-600" /> Numéros non WhatsApp
          </h3>
          <span className="text-[11px] text-slate-500">
            {invalidStats.total > 0
              ? `${invalidStats.total} numéro${invalidStats.total > 1 ? "s" : ""} · ${invalidStats.last30d} actif${invalidStats.last30d > 1 ? "s" : ""} sur 30 jours`
              : "Registre vide"}
          </span>
        </div>
        <p className="text-xs text-slate-500 mb-3">
          Numéros détectés <b>hors WhatsApp</b> : chaque envoi vers eux est bloqué
          <b> avant Meta</b> et <b>aucun crédit n&apos;est dépensé</b> (erreur Meta 131026 sinon facturée).
          Aucune nouvelle tentative automatique n&apos;est faite — corrigez le numéro dans la fiche
          du parent/élève ou demandez-lui d&apos;installer WhatsApp, puis débloquez-le ici.
        </p>
        {invalidNumbers.length === 0 ? (
          <p className="text-xs text-slate-500">
            Aucun numéro hors WhatsApp détecté — tous les numéros visés par l&apos;école sont joignables.
          </p>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-xs">
              <thead>
                <tr className="text-left text-slate-500 border-b border-slate-200">
                  <th className="py-2 pr-3 font-medium">Numéro</th>
                  <th className="py-2 pr-3 font-medium">Destinataire</th>
                  <th className="py-2 pr-3 font-medium">Classe</th>
                  <th className="py-2 pr-3 font-medium">Modèle visé</th>
                  <th className="py-2 pr-3 font-medium">Tentatives bloquées</th>
                  <th className="py-2 pr-3 font-medium">Détecté le</th>
                  <th className="py-2 font-medium"></th>
                </tr>
              </thead>
              <tbody>
                {invalidNumbers.map((n) => (
                  <tr key={n.id} className="border-b border-slate-100">
                    <td className="py-2 pr-3 font-mono font-semibold text-slate-800 whitespace-nowrap">
                      +{n.phone}
                    </td>
                    <td className="py-2 pr-3">{n.studentName || "—"}</td>
                    <td className="py-2 pr-3">{n.className || "—"}</td>
                    <td className="py-2 pr-3">{n.templateKey || n.metaName || "—"}</td>
                    <td className="py-2 pr-3">
                      <span className="inline-flex items-center gap-1 text-rose-700 font-semibold">
                        <XCircle className="w-3 h-3" /> {n.attempts}
                      </span>
                    </td>
                    <td className="py-2 pr-3 whitespace-nowrap" title={`Dernière tentative : ${fmtDateTime(n.lastAttemptAt)}`}>
                      {fmtDateTime(n.detectedAt)}
                    </td>
                    <td className="py-2">
                      <button
                        className="text-[11px] font-semibold text-emerald-700 hover:bg-emerald-50 rounded-lg px-2 py-1 flex items-center gap-1 disabled:opacity-50"
                        onClick={() => handleUnlockNumber(n.id)}
                        disabled={unlocking === n.id}
                        title="Retirer du registre — le prochain envoi repassera par la vérification WhatsApp"
                      >
                        {unlocking === n.id ? <Loader2 className="w-3 h-3 animate-spin" /> : <Undo2 className="w-3 h-3" />}
                        Débloquer
                      </button>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>

      {/* ─── 7. Historique de consommation (CDC §4.6) ─── */}
      <div className="bg-white border border-slate-200 rounded-xl p-4">
        <h3 className="text-sm font-semibold text-slate-800 flex items-center gap-2 mb-3">
          <Clock className="w-4 h-4 text-slate-500" /> Historique des envois
        </h3>
        {history.length === 0 ? (
          <p className="text-xs text-slate-500">Aucun envoi WhatsApp Cloud pour le moment.</p>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-xs">
              <thead>
                <tr className="text-left text-slate-500 border-b border-slate-200">
                  <th className="py-2 pr-3 font-medium">Date</th>
                  <th className="py-2 pr-3 font-medium">Destinataire</th>
                  <th className="py-2 pr-3 font-medium">Module</th>
                  <th className="py-2 pr-3 font-medium">Modèle</th>
                  <th className="py-2 pr-3 font-medium">Crédits</th>
                  <th className="py-2 font-medium">Statut</th>
                </tr>
              </thead>
              <tbody>
                {history.map((h) => {
                  const badge = STATUS_BADGES[h.status] ?? { label: h.status, cls: "bg-slate-100 text-slate-700" };
                  return (
                    <tr key={h.id} className="border-b border-slate-100">
                      <td className="py-2 pr-3 whitespace-nowrap">{fmtDateTime(h.createdAt)}</td>
                      <td className="py-2 pr-3">{h.recipientName || h.recipient}</td>
                      <td className="py-2 pr-3">{h.module}</td>
                      <td className="py-2 pr-3">{h.templateKey}</td>
                      <td className="py-2 pr-3">{h.creditsBilled ?? h.creditsReserved ?? "—"}</td>
                      <td className="py-2">
                        <span className={cn("text-[10px] font-semibold px-2 py-0.5 rounded-full", badge.cls)}>{badge.label}</span>
                        {h.errorMessage ? <span className="text-rose-600 ml-1" title={h.errorMessage}>?</span> : null}
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </div>

      {/* ─── 8. Paiements / reçus (CDC §4.10) ─── */}
      <div className="bg-white border border-slate-200 rounded-xl p-4">
        <h3 className="text-sm font-semibold text-slate-800 flex items-center gap-2 mb-3">
          <FileText className="w-4 h-4 text-slate-500" /> Paiements et reçus
        </h3>
        {payments.length === 0 ? (
          <p className="text-xs text-slate-500">Aucun paiement pour le moment.</p>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-xs">
              <thead>
                <tr className="text-left text-slate-500 border-b border-slate-200">
                  <th className="py-2 pr-3 font-medium">Date</th>
                  <th className="py-2 pr-3 font-medium">Objet</th>
                  <th className="py-2 pr-3 font-medium">Montant</th>
                  <th className="py-2 pr-3 font-medium">Référence</th>
                  <th className="py-2 font-medium">Statut</th>
                </tr>
              </thead>
              <tbody>
                {payments.map((p) => (
                  <tr key={p.id} className="border-b border-slate-100">
                    <td className="py-2 pr-3 whitespace-nowrap">{fmtDateTime(p.createdAt)}</td>
                    <td className="py-2 pr-3">{p.type === "TOPUP" ? "Recharge 500 crédits" : `Plan ${p.planName || ""}${p.billingCycle === "ANNUAL" ? " (annuel)" : ""}`}</td>
                    <td className="py-2 pr-3 font-semibold">{fmtXof(p.amount)}</td>
                    <td className="py-2 pr-3 font-mono text-[10px]">{p.reference}</td>
                    <td className="py-2">
                      <span className={cn(
                        "text-[10px] font-semibold px-2 py-0.5 rounded-full",
                        p.status === "SUCCESSFUL" ? "bg-emerald-50 text-emerald-700" : p.status === "FAILED" ? "bg-red-50 text-red-700" : "bg-amber-50 text-amber-700",
                      )}>
                        {p.status === "SUCCESSFUL" ? "Confirmé" : p.status === "FAILED" ? "Échoué" : "En attente"}
                      </span>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>
    </div>
  );
}
