'use client';

/**
 * Page de réabonnement — /reactivate
 *
 * ⭐ Batch 210 (2026-12-03) — refonte : l'application d'une école dont la
 * période de grâce est épuisée reste en LECTURE SEULE (aucun module n'accepte
 * d'écriture) jusqu'au réabonnement. Cette page propose le flux de
 * réabonnement « paiement en espèces » validé par code OTP :
 *
 *   1. l'école règle son renouvellement en espèces auprès d'Academia Helm ;
 *   2. elle clique « J'ai payé en espèces » → un code OTP part par email à
 *      Academia Helm (Resend) — valable 3 jours ;
 *   3. Academia Helm vérifie l'encaissement, puis communique le code à
 *      l'école (téléphone / WhatsApp / email) ;
 *   4. l'école saisit le code → abonnement renouvelé (ACTIVE), facture
 *      « espèces » émise, application rétablie immédiatement.
 *
 * (Les anciens boutons « réactiver » à référence de paiement fictive sont
 * supprimés — l'endpoint /billing/reactivate est réservé au back-office.)
 */

import { useState, useEffect } from 'react';
import { Lock, AlertTriangle, Loader2, CheckCircle2, ArrowRight } from 'lucide-react';
import Image from 'next/image';
import Link from 'next/link';
import { RenewalCashOtp } from '@/components/billing/RenewalCashOtp';

const PLAN_DISPLAY_NAMES: Record<string, string> = {
  SEED: 'Helm Essentiel',
  GROW: 'Helm Croissance',
  LEAD: 'Helm Performance',
  NETWORK: 'Helm Institution',
};

export default function ReactivatePage() {
  const [tenantId, setTenantId] = useState<string | null>(null);
  const [subStatus, setSubStatus] = useState<any>(null);
  const [renewed, setRenewed] = useState(false);

  useEffect(() => {
    // Récupérer tenantId depuis le cookie
    const match = document.cookie.match(/x-tenant-id=([^;]+)/);
    if (match) {
      const tid = decodeURIComponent(match[1]);
      setTenantId(tid);
      fetch(`/api/billing/subscription-status/${tid}`, { cache: 'no-store' })
        .then((r) => r.json())
        .then(setSubStatus)
        .catch(() => {});
    }
  }, []);

  if (renewed) {
    return (
      <div className="min-h-screen bg-gradient-to-br from-emerald-50 via-white to-blue-50 flex items-center justify-center p-4">
        <div className="max-w-md w-full bg-white rounded-3xl shadow-2xl border border-emerald-200 p-8 text-center">
          <div className="w-20 h-20 mx-auto bg-emerald-100 rounded-full flex items-center justify-center mb-4">
            <CheckCircle2 className="w-12 h-12 text-emerald-600" strokeWidth={2.5} />
          </div>
          <h1 className="text-2xl font-black text-slate-900 mb-2">Abonnement renouvelé !</h1>
          <p className="text-sm text-slate-600 mb-6">
            Votre application est rétablie — l&apos;accès complet à tous les modules est immédiat.
            Votre facture « espèces » vous a été envoyée par email.
          </p>
          <Loader2 className="w-6 h-6 text-blue-600 animate-spin mx-auto" />
        </div>
      </div>
    );
  }

  const planLabel = subStatus?.plan
    ? PLAN_DISPLAY_NAMES[String(subStatus.plan).toUpperCase()] || subStatus.plan
    : undefined;
  const isAnnual = subStatus?.billingCycle !== 'MONTHLY';
  const amount = isAnnual ? subStatus?.annualAmount : subStatus?.monthlyAmount;
  const amountLabel = amount
    ? `${Number(amount).toLocaleString('fr-FR')} FCFA ${isAnnual ? '/ an' : '/ mois'}`
    : undefined;
  // ⭐ Batch 211 — vérité bilingue : une école dont l'option bilingue est
  // VALIDE (ex. CSPEB jusqu'en 2036) doit le VOIR ici — jamais « non activée ».
  const bilingualActive = !!subStatus?.bilingualActive;
  const bilingualExpiresAt = (subStatus as any)?.bilingualExpiresAt as string | null | undefined;
  const bilingualLine = bilingualActive
    ? `Option bilingue active${bilingualExpiresAt ? ` jusqu'au ${new Date(bilingualExpiresAt).toLocaleDateString('fr-FR')}` : ''} — aucun supplément à régler pour cette option.`
    : undefined;
  const statusLabel: Record<string, string> = {
    GRACE_PERIOD: 'Période de grâce',
    SUSPENDED: 'Abonnement suspendu',
    BLOCKED: 'Compte bloqué',
  };
  const current = statusLabel[subStatus?.status as string] || 'Abonnement';

  return (
    <div className="min-h-screen bg-gradient-to-br from-[#0a1d3f] via-[#0b2f73] to-[#071d49] flex items-center justify-center p-4">
      <div className="max-w-md w-full">
        {/* Logo */}
        <div className="text-center mb-6">
          <Image
            src="/images/logo-Academia Hub.webp"
            alt="Academia Helm"
            width={56}
            height={56}
            className="w-14 h-14 object-contain mx-auto"
          />
        </div>

        <div className="bg-white rounded-3xl shadow-2xl p-8">
          {/* Icône */}
          <div className="w-16 h-16 mx-auto bg-red-100 rounded-2xl flex items-center justify-center mb-4">
            <Lock className="w-8 h-8 text-red-600" strokeWidth={2.5} />
          </div>

          <h1 className="text-xl font-black text-slate-900 text-center mb-2">{current} — lecture seule</h1>
          <p className="text-sm text-slate-500 text-center mb-6">
            La période de grâce de votre abonnement est arrivée à son terme : votre application est
            accessible en <strong>lecture seule</strong> dans tous les modules. Vos données sont
            intégralement préservées. Renouvelez ci-dessous pour rétablir l&apos;accès complet.
          </p>

          {/* Montant du renouvellement */}
          {(planLabel || amountLabel) && (
            <div className="bg-amber-50 border border-amber-200 rounded-2xl p-4 mb-4 text-center">
              <p className="text-xs text-amber-600 font-bold uppercase tracking-wider mb-1">
                Renouvellement
              </p>
              {planLabel && <p className="text-sm font-bold text-amber-900">{planLabel}</p>}
              {amountLabel && (
                <p className="text-2xl font-black text-amber-900 mt-1">{amountLabel}</p>
              )}
              <p className="text-xs text-amber-600 mt-1">Paiement en espèces — validé par code OTP</p>
              <p className="text-[11px] text-amber-700/80 mt-1">
                Vous pouvez aussi régler plusieurs mois ou années d&apos;avance — le montant est calculé ci-dessous.
              </p>
            </div>
          )}

          {/* ⭐ Batch 211 — état réel du bilingue (aligné sur settings_bilingual) */}
          {bilingualLine && (
            <div className="bg-emerald-50 border border-emerald-200 rounded-2xl p-3 mb-6 flex items-center gap-2">
              <CheckCircle2 className="w-4 h-4 text-emerald-600 flex-shrink-0" />
              <p className="text-xs text-emerald-800 font-semibold text-left">{bilingualLine}</p>
            </div>
          )}

          {/* Info */}
          <div className="bg-slate-50 rounded-xl p-3 mb-6 flex items-start gap-2">
            <AlertTriangle className="w-4 h-4 text-amber-500 flex-shrink-0 mt-0.5" />
            <p className="text-xs text-slate-600">
              Le code OTP que vous recevrez de la part d&apos;Academia Helm reste valable 3 jours.
              Il ne peut être utilisé qu&apos;une fois (5 tentatives de saisie maximum).
            </p>
          </div>

          {/* Flux espèces + OTP */}
          <RenewalCashOtp
            tenantId={tenantId || ''}
            planLabel={planLabel}
            amountLabel={amountLabel}
            onRenewed={() => {
              setRenewed(true);
              setTimeout(() => {
                window.location.href = '/app';
              }, 3500);
            }}
          />

          {/* Footer */}
          <div className="mt-6 text-center">
            <Link href="/login" className="text-xs text-slate-400 hover:text-slate-600">
              ← Retour à la connexion
            </Link>
          </div>
        </div>

        <p className="text-center text-xs text-white/50 mt-6">
          Academia Helm — Vos données sont en sécurité
        </p>
      </div>
    </div>
  );
}
