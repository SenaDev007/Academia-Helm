'use client';

/**
 * ============================================================================
 * STAFF SIGNATURE SETTINGS — « Ma signature » (Paramètres, tous métiers)
 * ============================================================================
 *
 * ⭐ 2026-12-08 — Extension de la signature : le module « Ma signature » est
 * disponible pour TOUS les métiers du personnel — secrétaire, comptable,
 * secrétaire-comptable (signature injectée automatiquement sur les reçus de
 * paiement Finance et les reçus d'achat Academia Shop), censeur, surveillant,
 * économome, intendant, enseignant, directeur… et tout autre rôle relié à un
 * dossier staff.
 *
 * Miroir du pattern enseignant/directeur : l'utilisateur dessine SA signature
 * UNE FOIS, l'enregistre, et elle est appliquée automatiquement par les
 * générateurs de documents — sans avoir à la redessiner à chaque fois.
 *
 * API (self-service, JWT) :
 *   GET    /api/hr/my-signature → { staffName, position, roleType, signatureDataUrl, updatedAt }
 *   POST   /api/hr/my-signature → { signatureDataUrl }
 *   DELETE /api/hr/my-signature → { success }
 * ============================================================================
 */

import { useCallback, useEffect, useState } from 'react';
import {
  PenTool, CheckCircle2, X, Loader2, Save, Trash2, ShieldCheck,
  AlertTriangle, Briefcase,
} from 'lucide-react';
import { SignatureCanvas } from '@/components/ui/SignatureCanvas';
import { toastSuccess, toastError } from '@/lib/toast/toast-helpers';

interface StaffSignatureState {
  staffName: string | null;
  position: string | null;
  roleType: string | null;
  signatureDataUrl: string | null;
  updatedAt: string | null;
}

export default function StaffSignatureSettings({
  /** Libellé du métier affiché dans l'en-tête (ex. « de comptable ») */
  roleLabel,
  /** Phrase expliquant où la signature est appliquée */
  applicationHint,
}: {
  roleLabel?: string;
  applicationHint?: string;
}) {
  const [state, setState] = useState<StaffSignatureState | null>(null);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [deleting, setDeleting] = useState(false);
  const [sigDrawing, setSigDrawing] = useState<string | null>(null);
  const [showDrawing, setShowDrawing] = useState(false);
  const [loadError, setLoadError] = useState<string | null>(null);

  const load = useCallback(async () => {
    setLoading(true);
    setLoadError(null);
    try {
      const res = await fetch('/api/hr/my-signature', {
        credentials: 'include',
        cache: 'no-store',
      });
      if (res.status === 401 || res.status === 403) {
        setLoadError('Session expirée ou accès refusé — reconnectez-vous.');
        setState(null);
        return;
      }
      const data = await res.json().catch(() => null);
      if (!res.ok) {
        setLoadError(data?.message || `Erreur ${res.status} — service indisponible`);
        setState(null);
        return;
      }
      setState({
        staffName: data?.staffName ?? null,
        position: data?.position ?? null,
        roleType: data?.roleType ?? null,
        signatureDataUrl: data?.signatureDataUrl ?? null,
        updatedAt: data?.updatedAt ?? null,
      });
    } catch (e: any) {
      setLoadError(e?.message || 'Erreur de chargement');
      setState(null);
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    load();
  }, [load]);

  const handleSave = async () => {
    if (!sigDrawing) return;
    setSaving(true);
    try {
      const res = await fetch('/api/hr/my-signature', {
        method: 'POST',
        credentials: 'include',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ signatureDataUrl: sigDrawing }),
      });
      const data = await res.json().catch(() => ({}));
      if (!res.ok) {
        toastError('Erreur', { description: data?.message || 'Enregistrement impossible' });
        return;
      }
      toastSuccess('Signature enregistrée', {
        description:
          applicationHint ||
          'Votre signature est désormais appliquée automatiquement sur vos documents.',
      });
      setSigDrawing(null);
      setShowDrawing(false);
      await load();
    } catch (e: any) {
      toastError('Erreur', { description: e?.message || 'Enregistrement impossible' });
    } finally {
      setSaving(false);
    }
  };

  const handleDelete = async () => {
    setDeleting(true);
    try {
      await fetch('/api/hr/my-signature', {
        method: 'DELETE',
        credentials: 'include',
      });
      toastSuccess('Signature supprimée');
      setSigDrawing(null);
      setShowDrawing(false);
      await load();
    } catch (e: any) {
      toastError('Erreur', { description: e?.message || 'Suppression impossible' });
    } finally {
      setDeleting(false);
    }
  };

  // ─── États d'affichage ─────────────────────────────────────────────────────
  if (loading) {
    return (
      <div className="flex items-center justify-center py-8">
        <Loader2 className="w-6 h-6 animate-spin text-slate-400" />
      </div>
    );
  }

  // Erreur visible (jamais de masquage silencieux — retour promoteur :
  // « la zone pour faire la signature ne charge pas »)
  if (loadError) {
    return (
      <div className="p-4 rounded-lg border border-red-200 bg-red-50 flex items-start gap-3">
        <AlertTriangle className="w-5 h-5 text-red-500 shrink-0 mt-0.5" />
        <div className="flex-1">
          <p className="text-sm font-semibold text-red-800 mb-1">
            Impossible de charger votre signature
          </p>
          <p className="text-xs text-red-700 mb-2">{loadError}</p>
          <button
            type="button"
            onClick={load}
            className="text-xs font-semibold text-red-700 hover:text-red-900 underline"
          >
            Réessayer
          </button>
        </div>
      </div>
    );
  }

  // Aucun dossier staff relié au compte
  if (!state || (!state.staffName && !state.signatureDataUrl)) {
    return (
      <div className="p-4 rounded-lg border border-amber-200 bg-amber-50 text-sm text-amber-800 flex items-start gap-2">
        <AlertTriangle className="w-4 h-4 mt-0.5 shrink-0" />
        <div>
          Aucun dossier personnel (staff) n&apos;est relié à votre compte — la
          signature ne peut pas être enregistrée. Contactez le promoteur pour
          créer votre fiche dans le module Personnel RH.
        </div>
      </div>
    );
  }

  const current = state.signatureDataUrl;

  return (
    <div className="space-y-4">
      {/* En-tête explicatif */}
      <div className="p-4 rounded-lg border border-indigo-200 bg-indigo-50 flex items-start gap-3">
        <ShieldCheck className="w-5 h-5 text-indigo-600 shrink-0 mt-0.5" />
        <div className="text-sm text-indigo-900">
          <p className="font-semibold mb-1">
            Ma signature {roleLabel ? roleLabel : ''}
            {state.position ? (
              <span className="ml-2 inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[10px] font-bold bg-indigo-100 text-indigo-700 uppercase">
                <Briefcase className="w-3 h-3" />
                {state.position}
              </span>
            ) : null}
          </p>
          <p>
            Enregistrez votre signature <strong>une seule fois</strong> : elle est
            appliquée automatiquement sur vos documents officiels
            {applicationHint ? ` — ${applicationHint}` : ''} — sans avoir à la
            redessiner à chaque fois. Vous pouvez la remplacer à tout moment.
          </p>
        </div>
      </div>

      {/* Signature actuelle */}
      {current && !showDrawing && (
        <div className="p-4 bg-emerald-50 border border-emerald-200 rounded-xl">
          <div className="text-xs font-bold text-emerald-700 uppercase mb-2 flex items-center gap-1.5">
            <CheckCircle2 className="w-3.5 h-3.5" />
            Signature actuelle {state.staffName ? `— ${state.staffName}` : ''}
          </div>
          <div className="border-2 border-emerald-300 bg-white rounded-xl p-3 flex items-center justify-center">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src={current} alt="Signature actuelle" className="max-h-28 object-contain" />
          </div>
          <button
            type="button"
            onClick={() => { setShowDrawing(true); setSigDrawing(null); }}
            className="mt-3 text-xs text-indigo-600 hover:underline font-semibold"
          >
            Remplacer par une nouvelle signature
          </button>
        </div>
      )}

      {/* Dessin */}
      {(!current || showDrawing) && (
        <div>
          <label className="text-xs font-bold text-slate-700 uppercase mb-2 block">
            Dessinez votre signature ci-dessous
          </label>
          <div className="border border-slate-300 rounded-lg p-2 bg-slate-50/50">
            <SignatureCanvas
              width={480}
              height={160}
              placeholder="Signez ici avec votre souris ou votre doigt"
              onSignatureChange={(data) => setSigDrawing(data)}
            />
          </div>
        </div>
      )}

      {/* Actions */}
      <div className="flex items-center justify-between gap-2 flex-wrap">
        <div>
          {current && !showDrawing && (
            <button
              type="button"
              onClick={handleDelete}
              disabled={deleting || saving}
              className="inline-flex items-center gap-1.5 text-xs text-rose-600 hover:underline font-semibold disabled:opacity-50"
            >
              {deleting ? <Loader2 className="w-3 h-3 animate-spin" /> : <Trash2 className="w-3 h-3" />}
              Supprimer ma signature
            </button>
          )}
        </div>
        {(!current || showDrawing) && (
          <div className="flex items-center gap-2">
            {showDrawing && current && (
              <button
                type="button"
                onClick={() => { setShowDrawing(false); setSigDrawing(null); }}
                className="px-4 py-2 text-sm font-semibold text-slate-700 hover:bg-slate-100 rounded-lg"
              >
                Annuler
              </button>
            )}
            <button
              type="button"
              onClick={handleSave}
              disabled={!sigDrawing || saving}
              className="inline-flex items-center gap-2 px-4 py-2 bg-indigo-600 text-white rounded-lg text-sm font-semibold hover:bg-indigo-700 disabled:opacity-50"
            >
              {saving ? <Loader2 className="w-4 h-4 animate-spin" /> : sigDrawing ? <Save className="w-4 h-4" /> : <PenTool className="w-4 h-4" />}
              Enregistrer ma signature
            </button>
          </div>
        )}
      </div>
    </div>
  );
}
