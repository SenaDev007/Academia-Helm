'use client';

/**
 * ============================================================================
 * HELM CONNECT — ONGLET FACTURATION (Batch 205)
 * ============================================================================
 *
 * Refactorisation de l'onglet Facturation du module Helm Connect :
 *   - réellement aligné sur le plan de tarification OFFICIEL de la
 *     plateforme (https://www.academiahelm.com/tarification) :
 *       Helm Essentiel · Helm Croissance · Helm Performance · Helm Institution
 *       (facturation annuelle, frais d'activation uniques 500 000 FCFA,
 *        option bilingue FR/EN 100 000 FCFA/an, WhatsApp illimité gratuit,
 *        SMS/Email/Voice au prix coûtant) ;
 *   - DYNAMIQUE : le contenu s'adapte au type de souscription réelle de
 *     l'école tenante (statut ACTIVE / GRACE_PERIOD / SUSPENDED / BLOCKED /
 *     NONE, plan, montant, dates du cycle, option bilingue) ;
 *   - les données viennent de deux sources vivantes :
 *       1. /api/billing/subscription-status/:tenantId (abonnement réel)
 *       2. /api/public/pricing/plans (catalogue pricing_plans de la DB)
 *     avec repli sur le barème officiel si l'API catalogue est injoignable ;
 *   - palette dynamique de l'école : tous les accents consomment les
 *     variables --hc-* posées sur la racine du module Helm Connect.
 *
 * Deux variantes :
 *   - variant="full"    → panneau principal (desktop)
 *   - variant="compact" → résumé dans la liste latérale (mobile/desktop)
 * ============================================================================
 */

import { useEffect, useState, useCallback } from 'react';
import Link from 'next/link';
import {
  CreditCard, CheckCircle2, AlertTriangle, Lock, Clock, Loader2,
  ArrowRight, Zap, Languages, RefreshCw, Building2,
  ShieldCheck, CalendarDays, XCircle, Info,
} from 'lucide-react';
// ⭐ Logo WhatsApp officiel (SVG inline) — carte tarification communications
import { WhatsAppIcon } from '@/components/finance/OfficialIcons';

// ─── Types ───────────────────────────────────────────────────────────────────

interface SubscriptionStatus {
  status: string; // ACTIVE | GRACE_PERIOD | SUSPENDED | BLOCKED | TRIALING | NONE
  currentPeriodEnd?: string;
  plan?: string; // code interne du plan (SEED | GROW | LEAD | NETWORK)
  billingCycle?: string; // MONTHLY | ANNUAL
  expiredAt?: string;
  gracePeriodEnd?: string;
  suspendedAt?: string;
  blockedAt?: string;
  reactivationFee?: number;
  annualAmount?: number;
  monthlyAmount?: number | null;
  setupFee?: number;
  bilingualEnabled?: boolean;
  /** ⭐ Batch 211 — état EFFECTIF du bilingue (settings_bilingual). */
  bilingualActive?: boolean;
  bilingualExpiresAt?: string | null;
  bilingualYearlyFee?: number | null;
}

interface DynamicPlan {
  id: string;
  code: string;
  name: string;
  tagline: string | null;
  description: string | null;
  studentMin: number;
  studentMax: number | null;
  initialFee: number;
  monthlyAmount: number | null;
  yearlyAmount: number | null;
  bilingualMonthly: number | null;
  bilingualYearly: number | null;
  features: string[];
  isPopular: boolean;
}

// ─── Barème officiel (repli aligné https://www.academiahelm.com/tarification) ──

const OFFICIAL_FALLBACK_PLANS: DynamicPlan[] = [
  {
    id: 'seed', code: 'SEED', name: 'Helm Essentiel',
    tagline: "L'essentiel pour bien démarrer", description: null,
    studentMin: 1, studentMax: 50, initialFee: 500000, monthlyAmount: null,
    yearlyAmount: 50000, bilingualMonthly: null, bilingualYearly: 100000,
    features: ['Tous les modules inclus sans restriction', 'Support par email', 'Sauvegarde automatique (restauration 24 h)'],
    isPopular: true,
  },
  {
    id: 'grow', code: 'GROW', name: 'Helm Croissance',
    tagline: 'Pilotez votre croissance', description: null,
    studentMin: 51, studentMax: 150, initialFee: 500000, monthlyAmount: null,
    yearlyAmount: 75000, bilingualMonthly: null, bilingualYearly: 100000,
    features: ['Tous les modules inclus sans restriction', 'Support prioritaire email + WhatsApp', 'Sauvegarde automatique (restauration 24 h)', 'Tableaux de bord ORION'],
    isPopular: false,
  },
  {
    id: 'lead', code: 'LEAD', name: 'Helm Performance',
    tagline: 'Dominez votre marché', description: null,
    studentMin: 151, studentMax: 400, initialFee: 500000, monthlyAmount: null,
    yearlyAmount: 100000, bilingualMonthly: null, bilingualYearly: 100000,
    features: ['Tous les modules inclus sans restriction', 'Support dédié 7j/7', 'Sauvegarde automatique (restauration 1 h)', 'ORION : tableaux de bord + alertes intelligentes'],
    isPopular: false,
  },
  {
    id: 'network', code: 'NETWORK', name: 'Helm Institution',
    tagline: 'La catégorie multi-école', description: null,
    studentMin: 401, studentMax: null, initialFee: 500000, monthlyAmount: null,
    yearlyAmount: 150000, bilingualMonthly: null, bilingualYearly: 100000,
    features: ['Tous les modules inclus sans restriction', 'Account manager dédié', 'Sauvegarde temps réel + réplication', 'ORION : tableaux de bord + alertes intelligentes', 'Gestion multi-écoles', 'Formation sur site'],
    isPopular: false,
  },
];

// ─── Helpers ─────────────────────────────────────────────────────────────────

function formatFcfa(amount?: number | null): string {
  if (amount === undefined || amount === null) return '—';
  return `${new Intl.NumberFormat('fr-FR').format(amount)} FCFA`;
}

function formatDateFr(date?: string | null): string {
  if (!date) return '—';
  try {
    return new Date(date).toLocaleDateString('fr-FR', { day: '2-digit', month: 'long', year: 'numeric' });
  } catch {
    return '—';
  }
}

function daysUntil(date?: string | null): number | null {
  if (!date) return null;
  const t = new Date(date).getTime();
  if (Number.isNaN(t)) return null;
  return Math.ceil((t - Date.now()) / (1000 * 60 * 60 * 24));
}

const STATUS_META: Record<string, { label: string; chip: string; icon: any }> = {
  ACTIVE: { label: 'Abonnement actif', chip: 'bg-emerald-50 text-emerald-700 border border-emerald-200', icon: CheckCircle2 },
  TRIALING: { label: 'Essai gratuit', chip: 'bg-sky-50 text-sky-700 border border-sky-200', icon: Zap },
  GRACE_PERIOD: { label: 'Période de grâce', chip: 'bg-amber-50 text-amber-700 border border-amber-200', icon: Clock },
  SUSPENDED: { label: 'Suspendu — lecture seule', chip: 'bg-red-50 text-red-700 border border-red-200', icon: AlertTriangle },
  BLOCKED: { label: 'Bloqué', chip: 'bg-slate-100 text-slate-600 border border-slate-300', icon: Lock },
  NONE: { label: 'Aucun abonnement', chip: 'bg-slate-100 text-slate-600 border border-slate-300', icon: XCircle },
};

function statusMeta(status?: string) {
  return STATUS_META[status || 'NONE'] || STATUS_META.NONE;
}

// ─── Composant principal ─────────────────────────────────────────────────────

export default function HelmConnectBilling({
  tenantId,
  variant = 'full',
}: {
  tenantId?: string | null;
  variant?: 'full' | 'compact';
}) {
  const [sub, setSub] = useState<SubscriptionStatus | null>(null);
  const [plans, setPlans] = useState<DynamicPlan[]>([]);
  const [loading, setLoading] = useState(true);
  const [reloadKey, setReloadKey] = useState(0);

  const load = useCallback(async () => {
    if (!tenantId) {
      setLoading(false);
      return;
    }
    setLoading(true);
    try {
      const [subRes, plansRes] = await Promise.allSettled([
        fetch(`/api/billing/subscription-status/${tenantId}`, { cache: 'no-store' }),
        fetch('/api/public/pricing/plans', { cache: 'no-store' }),
      ]);
      if (subRes.status === 'fulfilled' && subRes.value.ok) {
        const data = await subRes.value.json();
        setSub(data && data.status ? data : { status: 'NONE' });
      } else {
        setSub({ status: 'NONE' });
      }
      if (plansRes.status === 'fulfilled' && plansRes.value.ok) {
        const data = await plansRes.value.json();
        const arr = Array.isArray(data) ? data : [];
        // Ne garder que les 4 plans d'abonnement (le code BILINGUAL est filtré côté backend)
        const cleaned = arr.filter((p: DynamicPlan) => p.code !== 'BILINGUAL');
        setPlans(cleaned.length > 0 ? cleaned : OFFICIAL_FALLBACK_PLANS);
      } else {
        setPlans(OFFICIAL_FALLBACK_PLANS);
      }
    } catch {
      setSub((s) => s || { status: 'NONE' });
      setPlans((p) => (p.length ? p : OFFICIAL_FALLBACK_PLANS));
    } finally {
      setLoading(false);
    }
  }, [tenantId]);

  useEffect(() => {
    load();
  }, [load, reloadKey]);

  const refresh = () => setReloadKey((k) => k + 1);

  // ── États dérivés ──
  const currentPlan =
    plans.find((p) => p.code === sub?.plan) ||
    plans.find((p) => p.code === 'SEED') ||
    plans[0] ||
    null;
  const meta = statusMeta(sub?.status);
  const StatusIcon = meta.icon;
  const isAnnual = (sub?.billingCycle || 'ANNUAL') === 'ANNUAL';
  const displayedPrice = isAnnual ? (sub?.annualAmount ?? currentPlan?.yearlyAmount ?? null) : (sub?.monthlyAmount ?? currentPlan?.monthlyAmount ?? null);
  const daysLeft = daysUntil(sub?.currentPeriodEnd || sub?.expiredAt);
  const graceDaysLeft = daysUntil(sub?.gracePeriodEnd);
  const periodProgress = (() => {
    const end = sub?.currentPeriodEnd ? new Date(sub.currentPeriodEnd).getTime() : null;
    if (!end) return null;
    const start = end - 365 * 24 * 3600 * 1000; // cycle annuel de référence
    const pct = ((Date.now() - start) / (end - start)) * 100;
    return Math.max(0, Math.min(100, Math.round(pct)));
  })();
  const renewLabel =
    sub?.status === 'SUSPENDED' || sub?.status === 'BLOCKED'
      ? 'Réactivation'
      : sub?.status === 'NONE'
        ? 'Activer un abonnement'
        : 'Renouveler';

  // ── Chargement ──
  if (loading) {
    return (
      <div className="flex items-center justify-center gap-2 py-8 text-slate-400" role="status">
        <Loader2 className="w-4 h-4 animate-spin" />
        <span className="text-xs">Chargement de l&apos;abonnement…</span>
      </div>
    );
  }

  // ── Variante COMPACT (liste latérale) ──
  if (variant === 'compact') {
    return (
      <div className="space-y-2">
        <div className="flex items-center justify-between gap-2">
          <div className="flex items-center gap-2 min-w-0">
            <div
              className="w-8 h-8 rounded-lg flex items-center justify-center flex-shrink-0"
              style={{ background: 'var(--hc-primary)', color: 'var(--hc-on-primary)' }}
            >
              <CreditCard className="w-4 h-4" />
            </div>
            <div className="min-w-0">
              <p className="text-xs font-bold text-slate-800 truncate">{currentPlan?.name || '—'}</p>
              <p className="text-[10px] text-slate-500">
                {formatFcfa(displayedPrice)}{isAnnual ? '/an' : '/mois'}
              </p>
            </div>
          </div>
          <span className={cnChip(meta.chip)}>{meta.label}</span>
        </div>
        {daysLeft !== null && sub?.status === 'ACTIVE' && (
          <p className="text-[10px] text-slate-500 flex items-center gap-1">
            <CalendarDays className="w-3 h-3" />
            Renouvellement dans {daysLeft} jour{daysLeft > 1 ? 's' : ''} — {formatDateFr(sub?.currentPeriodEnd)}
          </p>
        )}
        {sub?.status === 'GRACE_PERIOD' && graceDaysLeft !== null && (
          <p className="text-[10px] text-amber-700 flex items-center gap-1 font-semibold">
            <Clock className="w-3 h-3 animate-pulse" />
            Plus que {graceDaysLeft} jour{graceDaysLeft > 1 ? 's' : ''} de grâce pour renouveler
          </p>
        )}
        <Link
          href="/app/settings/billing"
          className="inline-flex items-center gap-1 text-[11px] font-bold hover:underline"
          style={{ color: 'var(--hc-primary-deep)' }}
        >
          {renewLabel} <ArrowRight className="w-3 h-3" />
        </Link>
      </div>
    );
  }

  // ── Variante FULL (panneau principal) ──
  return (
    <div className="w-full max-w-4xl mx-auto p-6 space-y-5">
      {/* ─── En-tête ─── */}
      <div className="flex items-center justify-between gap-3 flex-wrap">
        <div className="flex items-center gap-3">
          <div
            className="w-11 h-11 rounded-xl flex items-center justify-center shadow-sm"
            style={{ background: 'var(--hc-primary)', color: 'var(--hc-on-primary)' }}
          >
            <CreditCard className="w-5 h-5" />
          </div>
          <div>
            <h2 className="text-lg font-bold text-slate-900">Facturation &amp; Abonnement</h2>
            <p className="text-xs text-slate-500">
              Votre souscription Academia Helm — tarification officielle, dynamique selon votre école
            </p>
          </div>
        </div>
        <div className="flex items-center gap-2">
          <span className={cnChip(meta.chip)}>
            <StatusIcon className="w-3.5 h-3.5" />
            {meta.label}
          </span>
          <button
            onClick={refresh}
            className="p-2 rounded-lg border border-slate-200 bg-white text-slate-500 hover:text-slate-700 hover:bg-slate-50 transition-colors"
            title="Rafraîchir les données d'abonnement"
          >
            <RefreshCw className="w-3.5 h-3.5" />
          </button>
        </div>
      </div>

      {/* ─── Bandeaux selon le statut (dynamique — type de souscription) ─── */}
      {sub?.status === 'GRACE_PERIOD' && (
        <StatusBanner tone="amber" icon={<Clock className="w-4 h-4 animate-pulse" />}>
          Votre abonnement a expiré. Il vous reste{' '}
          <strong>{graceDaysLeft ?? 0} jour{(graceDaysLeft ?? 0) > 1 ? 's' : ''}</strong> de grâce pour renouveler,
          sinon le compte passera en <strong>lecture seule</strong>.
        </StatusBanner>
      )}
      {sub?.status === 'SUSPENDED' && (
        <StatusBanner tone="red" icon={<AlertTriangle className="w-4 h-4" />}>
          Abonnement <strong>suspendu</strong> — mode lecture seule. Réactivation après règlement
          {sub?.reactivationFee ? <> (frais de réactivation : <strong>{formatFcfa(sub.reactivationFee)}</strong>)</> : null} auprès de YEHI OR Tech.
        </StatusBanner>
      )}
      {sub?.status === 'BLOCKED' && (
        <StatusBanner tone="slate" icon={<Lock className="w-4 h-4" />}>
          Compte <strong>bloqué</strong> définitivement. Contactez le support Academia Helm pour régulariser votre situation.
        </StatusBanner>
      )}
      {sub?.status === 'NONE' && (
        <StatusBanner tone="sky" icon={<Info className="w-4 h-4" />}>
          Aucun abonnement actif n&apos;est rattaché à votre école. Choisissez un plan ci-dessous pour activer la plateforme.
        </StatusBanner>
      )}

      {/* ─── Carte du plan ACTUEL ─── */}
      <div
        className="rounded-2xl border p-5 shadow-sm"
        style={{
          borderColor: 'var(--hc-primary-a30)',
          background: 'var(--hc-primary-a08)',
        }}
      >
        <div className="flex items-start justify-between gap-3 flex-wrap">
          <div>
            <p className="text-[10px] font-bold uppercase tracking-wider text-slate-500">Votre plan actuel</p>
            <div className="flex items-center gap-2 mt-1">
              <h3 className="text-xl font-black" style={{ color: 'var(--hc-primary-deep)' }}>
                {currentPlan?.name || '—'}
              </h3>
              {currentPlan?.isPopular && (
                <span className="px-2 py-0.5 rounded-full text-[10px] font-bold uppercase" style={{ background: 'var(--hc-accent-soft)', color: 'var(--hc-accent-fg)' }}>
                  Populaire
                </span>
              )}
            </div>
            {currentPlan?.tagline && <p className="text-xs text-slate-600 mt-0.5">{currentPlan.tagline}</p>}
          </div>
          <div className="text-right">
            <p className="text-2xl font-black" style={{ color: 'var(--hc-primary-deep)' }}>
              {formatFcfa(displayedPrice)}
            </p>
            <p className="text-[11px] text-slate-500">{isAnnual ? 'par an' : 'par mois'} · facturation {isAnnual ? 'annuelle' : 'mensuelle'}</p>
          </div>
        </div>

        {/* Dates + progression du cycle */}
        <div className="grid grid-cols-1 sm:grid-cols-3 gap-3 mt-4">
          <InfoCell label="Échéance / renouvellement" value={formatDateFr(sub?.currentPeriodEnd)} sub={daysLeft !== null && sub?.status === 'ACTIVE' ? `dans ${daysLeft} jour${daysLeft > 1 ? 's' : ''}` : undefined} />
          <InfoCell label="Frais d'activation" value={formatFcfa(sub?.setupFee ?? currentPlan?.initialFee)} sub="payés une seule fois à la signature" />
          <InfoCell label="Effectif couvert" value={currentPlan ? `${currentPlan.studentMin}–${currentPlan.studentMax === null ? '∞' : currentPlan.studentMax} élèves` : '—'} sub="tranche du plan" />
        </div>
        {periodProgress !== null && sub?.status === 'ACTIVE' && (
          <div className="mt-4">
            <div className="h-2 rounded-full bg-slate-200 overflow-hidden">
              <div
                className="h-full rounded-full transition-all"
                style={{ width: `${periodProgress}%`, background: 'var(--hc-primary)' }}
              />
            </div>
            <p className="text-[10px] text-slate-500 mt-1">{periodProgress}% du cycle annuel écoulé</p>
          </div>
        )}

        {/* Fonctionnalités du plan */}
        {(currentPlan?.features ?? []).length > 0 && (
          <ul className="mt-4 grid grid-cols-1 md:grid-cols-2 gap-x-4 gap-y-1.5">
            {(currentPlan?.features ?? []).map((f, i) => (
              <li key={i} className="flex items-start gap-2 text-xs text-slate-700">
                <CheckCircle2 className="w-3.5 h-3.5 mt-0.5 flex-shrink-0 text-emerald-600" />
                {f}
              </li>
            ))}
          </ul>
        )}

        <div className="mt-5 flex items-center gap-2 flex-wrap">
          <Link
            href="/app/settings/billing"
            className="inline-flex items-center gap-1.5 px-4 py-2 rounded-lg text-xs font-bold shadow-sm transition-transform hover:scale-[1.02]"
            style={{ background: 'var(--hc-primary)', color: 'var(--hc-on-primary)' }}
          >
            <RefreshCw className="w-3.5 h-3.5" />
            {renewLabel}
          </Link>
          <Link
            href="/app/settings/billing"
            className="inline-flex items-center gap-1.5 px-4 py-2 rounded-lg text-xs font-bold border bg-white hover:bg-slate-50 transition-colors"
            style={{ borderColor: 'var(--hc-primary-a30)', color: 'var(--hc-primary-deep)' }}
          >
            Historique de facturation <ArrowRight className="w-3.5 h-3.5" />
          </Link>
        </div>
      </div>

      {/* ─── Options & communications (notes contractuelles) ─── */}
      <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
        <div className="rounded-xl border border-slate-200 bg-white p-4">
          <div className="flex items-center gap-2 mb-2">
            <Languages className="w-4 h-4" style={{ color: 'var(--hc-primary-deep)' }} />
            <h4 className="text-sm font-bold text-slate-800">Option bilingue FR/EN</h4>
            {/* ⭐ Batch 211 — état EFFECTIF (settings_bilingual) + validité :
                une école dont le bilingue est VALIDE (ex. CSPEB jusqu'en 2036)
                voit « Activée — jusqu'au… », jamais « Non activée » à tort. */}
            {sub?.bilingualActive || sub?.bilingualEnabled ? (
              <span className="ml-auto px-2 py-0.5 rounded-full text-[10px] font-bold bg-emerald-50 text-emerald-700 border border-emerald-200">
                Activée{sub?.bilingualExpiresAt ? ` — jusqu'au ${formatDateFr(sub.bilingualExpiresAt)}` : ''}
              </span>
            ) : (
              <span className="ml-auto px-2 py-0.5 rounded-full text-[10px] font-bold bg-slate-100 text-slate-600 border border-slate-200">Non activée</span>
            )}
          </div>
          <p className="text-xs text-slate-600">
            Interface et documents générés simultanément en français et en anglais (matières, examens et bulletins séparés par langue).
          </p>
          {sub?.bilingualActive ? (
            <p className="text-xs font-bold mt-2 text-emerald-700">
              Option déjà réglée{sub?.bilingualExpiresAt ? ` — valable jusqu'au ${formatDateFr(sub.bilingualExpiresAt)}` : ''} : aucun supplément bilingue n'est facturé tant que cette validité couvre votre abonnement.
            </p>
          ) : (
            <p className="text-xs font-bold mt-2" style={{ color: 'var(--hc-primary-deep)' }}>
              {formatFcfa(sub?.bilingualYearlyFee ?? currentPlan?.bilingualYearly ?? 100000)}/an — en supplément du plan
            </p>
          )}
          {!sub?.bilingualActive && !sub?.bilingualEnabled && (
            <Link href="/app/settings/billing" className="inline-flex items-center gap-1 text-[11px] font-bold mt-2 hover:underline" style={{ color: 'var(--hc-primary-deep)' }}>
              Activer l&apos;option <ArrowRight className="w-3 h-3" />
            </Link>
          )}
        </div>

        <div className="rounded-xl border border-slate-200 bg-white p-4">
          <div className="flex items-center gap-2 mb-2">
            <WhatsAppIcon className="w-4 h-4" />
            <h4 className="text-sm font-bold text-slate-800">Communications</h4>
          </div>
          <ul className="space-y-1.5 text-xs text-slate-600">
            <li className="flex items-start gap-2"><ShieldCheck className="w-3.5 h-3.5 mt-0.5 text-emerald-600 flex-shrink-0" /> WhatsApp : <strong>gratuit et illimité</strong>, inclus dans tous les plans.</li>
            <li className="flex items-start gap-2"><Info className="w-3.5 h-3.5 mt-0.5 text-slate-400 flex-shrink-0" /> SMS · Email · Voice : facturés <strong>au prix coûtant</strong> selon la consommation.</li>
          </ul>
        </div>
      </div>

      {/* ─── Grille des plans (tarification officielle) ─── */}
      <div>
        <div className="flex items-center gap-2 mb-3">
          <Building2 className="w-4 h-4 text-slate-500" />
          <h3 className="text-sm font-bold text-slate-800">Tarification officielle Academia Helm</h3>
          <span className="text-[10px] text-slate-400">— frais d&apos;activation uniques {formatFcfa(plans[0]?.initialFee ?? 500000)}</span>
        </div>
        <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-3">
          {plans.map((p) => {
            const isCurrent = p.code === sub?.plan;
            return (
              <div
                key={p.id}
                className={`relative rounded-xl border p-4 flex flex-col ${isCurrent ? 'shadow-md' : 'bg-white border-slate-200'}`}
                style={isCurrent ? { borderColor: 'var(--hc-primary)', background: 'var(--hc-primary-a08)' } : undefined}
              >
                {isCurrent && (
                  <span className="absolute -top-2 left-3 px-2 py-0.5 rounded-full text-[9px] font-black uppercase tracking-wide" style={{ background: 'var(--hc-primary)', color: 'var(--hc-on-primary)' }}>
                    Votre plan
                  </span>
                )}
                <h4 className="text-sm font-bold text-slate-900">{p.name}</h4>
                {p.tagline && <p className="text-[10px] text-slate-500 mt-0.5">{p.tagline}</p>}
                <p className="text-lg font-black mt-2" style={{ color: 'var(--hc-primary-deep)' }}>
                  {formatFcfa(p.yearlyAmount)}
                  <span className="text-[10px] font-semibold text-slate-500">/an</span>
                </p>
                <p className="text-[10px] text-slate-500">
                  {p.studentMin}–{p.studentMax === null ? '∞' : p.studentMax} élèves · activation {formatFcfa(p.initialFee)}
                </p>
                {p.features?.length > 0 && (
                  <ul className="mt-2 space-y-1 flex-1">
                    {p.features.slice(0, 4).map((f, i) => (
                      <li key={i} className="flex items-start gap-1.5 text-[10px] text-slate-600">
                        <CheckCircle2 className="w-3 h-3 mt-0.5 flex-shrink-0 text-emerald-500" />
                        {f}
                      </li>
                    ))}
                    {p.features.length > 4 && (
                      <li className="text-[10px] text-slate-400 italic">+ {p.features.length - 4} autres avantages</li>
                    )}
                  </ul>
                )}
                {!isCurrent && (
                  <Link
                    href="/app/settings/billing"
                    className="mt-3 inline-flex items-center justify-center gap-1 px-3 py-1.5 rounded-lg text-[11px] font-bold border bg-white hover:bg-slate-50 transition-colors"
                    style={{ borderColor: 'var(--hc-primary-a30)', color: 'var(--hc-primary-deep)' }}
                  >
                    Changer de plan <ArrowRight className="w-3 h-3" />
                  </Link>
                )}
              </div>
            );
          })}
        </div>
        <p className="text-[10px] text-slate-400 mt-3 flex items-center gap-1">
          <Info className="w-3 h-3" />
          Tous les plans incluent les 21 modules métier + 6 modules complémentaires, sans restriction. Facturation annuelle — paiement par virement, Mobile Money (FedaPay) ou espèces contre reçu.
        </p>
      </div>
    </div>
  );
}

// ─── Petits blocs internes ───────────────────────────────────────────────────

function cnChip(chip: string): string {
  return `inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-[10px] font-bold ${chip}`;
}

function StatusBanner({ tone, icon, children }: { tone: 'amber' | 'red' | 'slate' | 'sky'; icon: React.ReactNode; children: React.ReactNode }) {
  const tones: Record<string, string> = {
    amber: 'bg-amber-50 border-amber-200 text-amber-800',
    red: 'bg-red-50 border-red-200 text-red-800',
    slate: 'bg-slate-100 border-slate-300 text-slate-700',
    sky: 'bg-sky-50 border-sky-200 text-sky-800',
  };
  return (
    <div className={`rounded-xl border px-4 py-3 text-xs flex items-start gap-2 ${tones[tone]}`}>
      <span className="mt-0.5 flex-shrink-0">{icon}</span>
      <span>{children}</span>
    </div>
  );
}

function InfoCell({ label, value, sub }: { label: string; value: string; sub?: string }) {
  return (
    <div className="rounded-lg bg-white/70 border border-slate-200 px-3 py-2">
      <p className="text-[10px] font-semibold text-slate-500 uppercase tracking-wide">{label}</p>
      <p className="text-sm font-bold text-slate-800">{value}</p>
      {sub && <p className="text-[10px] text-slate-500">{sub}</p>}
    </div>
  );
}
