'use client';

/**
 * RenewalCashOtp — Réabonnement « paiement en espèces » validé par code OTP
 * ============================================================================
 *
 * ⭐ Batch 210 (demande promoteur, 2026-12-03) :
 *    « Après avoir épuisé la période de grâce, l'application doit rester en
 *    lecture seule jusqu'à ce que la personne puisse souscrire à nouveau.
 *    La souscription peut être manuelle ou la personne a payé en espèces :
 *    quand elle clique qu'elle a payé en espèces, un code OTP sera envoyé à
 *    Academia Helm même et c'est Academia Helm qui va lui renvoyer ce code
 *    pour qu'elle puisse le saisir. Le code peut rester valable jusqu'à
 *    3 jours. Exactement comme l'activation bilingue (module paramètres). »
 *
 * Flux :
 *   1. L'école règle son renouvellement en espèces auprès d'Academia Helm ;
 *   2. Elle clique « J'ai payé en espèces » → POST /api/billing/renewal-otp/
 *      request/:tenantId → un code à 6 chiffres part par email à Academia
 *      Helm (Resend), valable 3 JOURS ;
 *   3. Academia Helm vérifie l'encaissement, puis communique le code à
 *      l'école (téléphone / WhatsApp / email) ;
 *   4. L'école saisit le code → POST /api/billing/renew-cash/:tenantId →
 *      abonnement renouvelé (ACTIVE), facture « espèces » émise, application
 *      rétablie immédiatement.
 *
 * Utilisé par : /app/settings/billing (page Facturation) et /reactivate.
 */

import { useCallback, useEffect, useState } from 'react';
import {
  Banknote,
  KeyRound,
  ShieldCheck,
  Loader2,
  CheckCircle2,
  AlertTriangle,
  RefreshCw,
  ArrowRight,
} from 'lucide-react';

export interface RenewalCashOtpProps {
  tenantId: string;
  /** Libellé du plan courant (ex. « Helm Institution ») — informatif. */
  planLabel?: string;
  /** Montant dû formaté (ex. « 150 000 FCFA / an ») — informatif. */
  amountLabel?: string;
  /** Appelé après validation réussie (rafraîchir le statut / rediriger). */
  onRenewed: () => void;
}

interface OtpStatusResponse {
  pending: boolean;
  expiresAt: string | null;
  attempts: number;
  requestedAt: string | null;
  maxAttempts: number;
  validityDays: number;
}

type Stage = 'idle' | 'requested' | 'done';

function formatDateFr(iso?: string | null): string {
  if (!iso) return '—';
  return new Date(iso).toLocaleDateString('fr-FR', {
    day: '2-digit',
    month: 'long',
    year: 'numeric',
  });
}

export function RenewalCashOtp({ tenantId, planLabel, amountLabel, onRenewed }: RenewalCashOtpProps) {
  const [stage, setStage] = useState<Stage>('idle');
  const [expiresAt, setExpiresAt] = useState<string | null>(null);
  const [validityDays, setValidityDays] = useState(3);
  const [otp, setOtp] = useState('');
  const [busy, setBusy] = useState(false);
  const [requesting, setRequesting] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [info, setInfo] = useState<string | null>(null);

  // Au montage : restaurer une demande OTP en cours (page rechargée / autre onglet)
  useEffect(() => {
    if (!tenantId) return;
    let cancelled = false;
    fetch(`/api/billing/renewal-otp/status/${tenantId}`, { cache: 'no-store' })
      .then((r) => r.json())
      .then((data: OtpStatusResponse) => {
        if (cancelled) return;
        if (data?.pending && data.expiresAt) {
          setStage('requested');
          setExpiresAt(data.expiresAt);
        }
        if (data?.validityDays) setValidityDays(data.validityDays);
      })
      .catch(() => {});
    return () => {
      cancelled = true;
    };
  }, [tenantId]);

  const handleRequest = useCallback(async () => {
    if (!tenantId || requesting) return;
    setRequesting(true);
    setError(null);
    setInfo(null);
    try {
      const res = await fetch(`/api/billing/renewal-otp/request/${tenantId}`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({}),
      });
      const data = await res.json();
      if (!res.ok || !data.sent) {
        throw new Error(data?.message || "Impossible d'envoyer le code OTP. Réessayez dans un instant.");
      }
      setStage('requested');
      setExpiresAt(data.expiresAt);
      setOtp('');
      setInfo(data.message || `Code envoyé à Academia Helm — valable ${validityDays} jours.`);
    } catch (err: any) {
      setError(err.message);
    } finally {
      setRequesting(false);
    }
  }, [tenantId, requesting, validityDays]);

  const handleConfirm = useCallback(async () => {
    if (!tenantId || busy) return;
    if (!/^\d{6}$/.test(otp.trim())) {
      setError('Le code OTP doit contenir 6 chiffres.');
      return;
    }
    setBusy(true);
    setError(null);
    try {
      const res = await fetch(`/api/billing/renew-cash/${tenantId}`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ otpCode: otp.trim() }),
      });
      const data = await res.json();
      if (!res.ok || !data.success) {
        // Trop de tentatives / code expiré → revenir à la demande d'un nouveau code
        if (/nouveau code/i.test(data?.message || '')) {
          setStage('idle');
          setOtp('');
        }
        throw new Error(data?.message || 'Validation impossible. Réessayez.');
      }
      setStage('done');
      setInfo(data.message || 'Paiement en espèces validé.');
      onRenewed();
    } catch (err: any) {
      setError(err.message);
    } finally {
      setBusy(false);
    }
  }, [tenantId, busy, otp, onRenewed]);

  if (stage === 'done') {
    return (
      <div className="bg-emerald-50 border border-emerald-200 rounded-2xl p-5">
        <div className="flex items-start gap-3">
          <CheckCircle2 className="w-6 h-6 text-emerald-600 flex-shrink-0 mt-0.5" />
          <div>
            <p className="text-sm font-bold text-emerald-800">Renouvellement validé</p>
            <p className="text-xs text-emerald-700 mt-1">
              {info} Votre facture « espèces » vous a été envoyée par email. L&apos;application
              est rétablie — l&apos;accès complet à tous les modules est immédiat.
            </p>
          </div>
        </div>
      </div>
    );
  }

  return (
    <div className="space-y-4">
      {/* Explication du flux (3 étapes) */}
      <div className="bg-white border border-slate-200 rounded-2xl p-5">
        <div className="flex items-start gap-3">
          <Banknote className="w-6 h-6 text-emerald-600 flex-shrink-0 mt-0.5" />
          <div>
            <p className="text-sm font-bold text-slate-800">Renouvellement par paiement en espèces</p>
            <p className="text-xs text-slate-500 mt-1">
              Réglez votre renouvellement en espèces auprès d&apos;Academia Helm
              {planLabel ? (
                <>
                  {' '}— <strong>{planLabel}</strong>
                  {amountLabel ? <> · <strong>{amountLabel}</strong></> : null}
                </>
              ) : null}
              , puis validez ci-dessous avec le code OTP qu&apos;Academia Helm vous communiquera.
            </p>
          </div>
        </div>
        <ol className="mt-4 space-y-2 text-xs text-slate-600">
          <li className="flex gap-2">
            <span className="w-5 h-5 rounded-full bg-slate-100 text-slate-700 font-bold flex items-center justify-center flex-shrink-0">1</span>
            <span>Payez votre renouvellement en espèces à Academia Helm (même montant que votre facture annuelle).</span>
          </li>
          <li className="flex gap-2">
            <span className="w-5 h-5 rounded-full bg-slate-100 text-slate-700 font-bold flex items-center justify-center flex-shrink-0">2</span>
            <span>
              Cliquez sur <strong>« J&apos;ai payé en espèces »</strong> : un code OTP part instantanément
              par email à Academia Helm, qui vous le transmettra après vérification de l&apos;encaissement.
            </span>
          </li>
          <li className="flex gap-2">
            <span className="w-5 h-5 rounded-full bg-slate-100 text-slate-700 font-bold flex items-center justify-center flex-shrink-0">3</span>
            <span>
              Saisissez le code ici — il reste valable <strong>{validityDays} jours</strong>. Votre
              abonnement est renouvelé immédiatement et votre application rétablie.
            </span>
          </li>
        </ol>
      </div>

      {error && (
        <div className="flex items-start gap-2 bg-rose-50 border border-rose-200 rounded-xl p-3 text-sm text-rose-700">
          <AlertTriangle className="w-4 h-4 flex-shrink-0 mt-0.5" />
          <span>{error}</span>
        </div>
      )}

      {stage === 'idle' ? (
        <button
          onClick={handleRequest}
          disabled={requesting || !tenantId}
          className="w-full sm:w-auto bg-emerald-600 text-white px-6 py-3 rounded-xl font-bold text-sm hover:bg-emerald-700 transition-colors disabled:opacity-50 flex items-center justify-center gap-2"
        >
          {requesting ? (
            <Loader2 className="w-4 h-4 animate-spin" />
          ) : (
            <Banknote className="w-4 h-4" />
          )}
          J&apos;ai payé en espèces — envoyer le code OTP
        </button>
      ) : (
        <div className="bg-white border border-blue-200 rounded-2xl p-5 space-y-4">
          <div className="flex items-start gap-3">
            <ShieldCheck className="w-6 h-6 text-blue-600 flex-shrink-0 mt-0.5" />
            <div className="text-xs text-slate-600">
              <p className="text-sm font-bold text-slate-800">Code envoyé à Academia Helm</p>
              {info && <p className="mt-1">{info}</p>}
              {expiresAt && (
                <p className="mt-1">
                  Saisissez ici le code qu&apos;Academia Helm vous communiquera après vérification du
                  paiement — valable jusqu&apos;au <strong>{formatDateFr(expiresAt)}</strong> inclus.
                </p>
              )}
            </div>
          </div>

          <div className="flex flex-col sm:flex-row sm:items-end gap-3">
            <div className="flex-1">
              <label htmlFor="renewal-otp" className="block text-sm font-medium text-slate-700 mb-2">
                Code OTP (6 chiffres) <KeyRound className="w-3.5 h-3.5 inline text-slate-400" />
              </label>
              <input
                id="renewal-otp"
                inputMode="numeric"
                autoComplete="one-time-code"
                maxLength={6}
                value={otp}
                onChange={(e) => setOtp(e.target.value.replace(/\D/g, '').slice(0, 6))}
                placeholder="••••••"
                className="w-full sm:w-56 px-4 py-3 border-2 border-slate-200 rounded-xl text-center text-2xl font-black tracking-[0.5em] focus:ring-2 focus:ring-blue-500 focus:border-blue-500"
              />
            </div>
            <button
              onClick={handleConfirm}
              disabled={busy || !/^\d{6}$/.test(otp)}
              className="bg-blue-600 text-white px-6 py-3 rounded-xl font-bold text-sm hover:bg-blue-700 transition-colors disabled:opacity-50 flex items-center justify-center gap-2"
            >
              {busy ? <Loader2 className="w-4 h-4 animate-spin" /> : <ShieldCheck className="w-4 h-4" />}
              Valider mon renouvellement <ArrowRight className="w-4 h-4" />
            </button>
          </div>

          <div className="flex flex-wrap gap-x-6 gap-y-2 text-xs text-slate-500">
            <button
              onClick={handleRequest}
              disabled={requesting}
              className="flex items-center gap-1.5 text-blue-600 hover:text-blue-800 disabled:opacity-50"
            >
              {requesting ? (
                <Loader2 className="w-3.5 h-3.5 animate-spin" />
              ) : (
                <RefreshCw className="w-3.5 h-3.5" />
              )}
              Renvoyer un nouveau code
            </button>
            <span>
              Code erroné ? Après 5 tentatives, demandez un nouveau code — il annule le précédent.
            </span>
          </div>
        </div>
      )}
    </div>
  );
}
