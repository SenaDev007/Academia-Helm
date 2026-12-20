'use client';

/**
 * ============================================================================
 * DIRECTOR SIGNATURE SETTINGS — « Ma signature » du directeur (Paramètres)
 * ============================================================================
 *
 * Miroir EXACT du pattern enseignant (bouton « Ma signature » du cahier de
 * texte — CahierDeTexteTab) : le directeur dessine SA signature UNE FOIS,
 * l'enregistre, et elle s'applique automatiquement à TOUS les bulletins de
 * SES niveaux (maternelle + primaire en fusion MAT_PRI, secondaire pour les
 * directeurs secondaire) — ainsi qu'au registre d'appel et aux documents
 * officiels via la chaîne getDirectorSeals (school_directors).
 *
 * Réutilisé :
 *   - par le NOUVEAU module « Paramètres » du portail directeur
 *     (/app/director/settings) ;
 *   - par l'UI du promoteur en double casquette (promoteur aussi directeur) —
 *     la signature du promoteur-directeur est requise sur les bulletins.
 *
 * API (self-service, JWT) :
 *   GET    /api/hr/director-signature  → { staffName, levels[], signatureDataUrl, hasFiches }
 *   POST   /api/hr/director-signature  → { signatureDataUrl }
 *   DELETE /api/hr/director-signature  → { success }
 * ============================================================================
 */

import { useCallback, useEffect, useState } from 'react';
import {
  PenTool, CheckCircle2, X, Loader2, Save, Trash2, GraduationCap,
  ShieldCheck, AlertTriangle, GitMerge,
} from 'lucide-react';
import { SignatureCanvas } from '@/components/ui/SignatureCanvas';
import { toastSuccess, toastError } from '@/lib/toast/toast-helpers';

interface SignatureLevel {
  ficheId: string | null;
  schoolLevelId: string;
  schoolLevelName: string;
  schoolLevelCode: string;
  language: string;
  holderName: string | null;
  hasSignature: boolean;
  signatureDataUrl: string | null;
}

interface SignatureState {
  staffName: string | null;
  functionLabel: string | null;
  levels: SignatureLevel[];
  signatureDataUrl: string | null;
  hasFiches: boolean;
}

interface DirectorSignatureSettingsProps {
  /** Rendu compact pour intégration dans un onglet existant (UI promoteur) */
  compact?: boolean;
  /** true = l'appelant sait déjà que l'utilisateur est directeur (promoteur double casquette) */
  forceVisible?: boolean;
}

export default function DirectorSignatureSettings({
  compact = false,
  forceVisible = false,
}: DirectorSignatureSettingsProps) {
  const [state, setState] = useState<SignatureState | null>(null);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [deleting, setDeleting] = useState(false);
  const [sigDrawing, setSigDrawing] = useState<string | null>(null);
  const [showDrawing, setShowDrawing] = useState(false);
  const [notDirector, setNotDirector] = useState(false);
  const [loadError, setLoadError] = useState<string | null>(null);

  const load = useCallback(async () => {
    setLoading(true);
    setLoadError(null);
    try {
      const res = await fetch('/api/hr/director-signature', {
        credentials: 'include',
        cache: 'no-store',
      });
      if (res.status === 401 || res.status === 403) {
        // ⭐ FIX 2026-12-09 — 401/403 = session expirée / accès refusé, PAS une
        //    absence de poste : le message ambre « aucun niveau dirigé » était
        //    trompeur pour un directeur connecté (« l'app dit que je ne suis pas
        //    directeur »). On passe par la carte erreur + Réessayer.
        setLoadError(
          res.status === 401
            ? 'Session expirée — rechargez la page ou reconnectez-vous, puis réessayez.'
            : 'Accès refusé par le serveur — vérifiez votre connexion puis réessayez.',
        );
        setState(null);
        return;
      }
      const data = await res.json().catch(() => null);
      if (!res.ok) {
        // ⭐ FIX (retour promoteur : « la zone pour faire la signature ne charge
        //    pas ») — une erreur backend ne doit JAMAIS masquer silencieusement
        //    la zone : on affiche l'erreur + un bouton Réessayer.
        setLoadError(data?.message || `Erreur ${res.status} — service indisponible`);
        setState(null);
        return;
      }
      setState({
        staffName: data?.staffName ?? null,
        functionLabel: data?.functionLabel ?? null,
        levels: Array.isArray(data?.levels) ? data.levels : [],
        signatureDataUrl: data?.signatureDataUrl ?? null,
        hasFiches: !!data?.hasFiches,
      });
      // Aucun niveau dirigé → l'utilisateur n'est pas directeur : on masque
      // (sauf si forceVisible — l'appelant a déjà vérifié la double casquette).
      if (!forceVisible && (!data?.levels || data.levels.length === 0)) {
        setNotDirector(true);
      }
    } catch (e: any) {
      setLoadError(e?.message || 'Erreur de chargement');
      setState(null);
    } finally {
      setLoading(false);
    }
  }, [forceVisible]);

  useEffect(() => {
    load();
  }, [load]);

  const handleSave = async () => {
    if (!sigDrawing) return;
    setSaving(true);
    try {
      const res = await fetch('/api/hr/director-signature', {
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
          'Votre signature est désormais appliquée automatiquement à tous les bulletins de vos niveaux.',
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
      // ⭐ fix 2026-12-12 (audit) — vérifier res.ok : avant, « Signature
      //    supprimée » s'affichait même si le serveur renvoyait 4xx/5xx
      //    (faux succès), puis load() rechargeait la signature toujours là.
      const res = await fetch('/api/hr/director-signature', {
        method: 'DELETE',
        credentials: 'include',
      });
      if (!res.ok) {
        const err = await res.json().catch(() => ({} as any));
        throw new Error(err?.error || err?.message || `Échec de la suppression (HTTP ${res.status})`);
      }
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

  // ⭐ Erreur visible + Réessayer (jamais de disparition silencieuse — retour
  //    promoteur : « la zone pour faire la signature ne charge pas »)
  if (loadError) {
    return (
      <div className="p-4 rounded-lg border border-red-200 bg-red-50 flex items-start gap-3">
        <AlertTriangle className="w-5 h-5 text-red-500 shrink-0 mt-0.5" />
        <div className="flex-1">
          <p className="text-sm font-semibold text-red-800 mb-1">
            Impossible de charger votre signature de directeur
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

  if (!state) {
    // ⭐ RÈGLE 2026-12-09 : la signature est liée à l'affectation du poste de
    // directeur dans le module RH → onglet Administration. Plutôt qu'une
    // disparition silencieuse (retour promoteur : « la zone ne s'affiche
    // toujours pas »), on explique TOUJOURS pourquoi la zone est vide.
    return (
      <div className="p-4 rounded-lg border border-amber-200 bg-amber-50 text-sm text-amber-800 flex items-start gap-2">
        <AlertTriangle className="w-4 h-4 mt-0.5 shrink-0" />
        <div>
          <p className="font-semibold mb-1">Aucun niveau scolaire dirigé n&apos;a été trouvé pour votre compte</p>
          <p className="text-xs leading-relaxed">
            La signature de direction est rattachée au poste de directeur affecté dans le
            module <strong>RH → onglet Administration</strong>. Elle apparaît ici dès qu&apos;un
            poste de directeur (maternelle, primaire ou secondaire) a été affecté à votre
            compte — la zone est alors limitée aux niveaux de cette affectation.
          </p>
        </div>
      </div>
    );
  }

  const current = state.signatureDataUrl;
  const isFused = state.levels.length > 1 || state.levels.some((l) => l.schoolLevelCode === 'MAT_PRI');

  return (
    <div className="space-y-4">
      {/* ⭐ PATTERN ENSEIGNANTS (directive promoteur 21/12) — aucun niveau
          dirigé résolu : bandeau ambre INFORMATIF AU-DESSUS de la zone, mais
          le pad reste rendu (plus JAMAIS de remplacement du pad par le
          bandeau — la zone se charge toujours, seul le libellé change). */}
      {notDirector && (
        <div className="p-4 rounded-lg border border-amber-200 bg-amber-50 text-sm text-amber-800 flex items-start gap-2">
          <AlertTriangle className="w-4 h-4 mt-0.5 shrink-0" />
          <div>
            <p className="font-semibold mb-1">Aucun niveau scolaire dirigé n&apos;a été trouvé pour votre compte</p>
            <p className="text-xs leading-relaxed">
              Vous pouvez déjà tracer votre signature ci-dessous : elle sera apposée sur les
              documents de vos niveaux dès qu&apos;un poste de directeur (maternelle, primaire ou
              secondaire) sera affecté à votre compte dans le module <strong>RH → onglet
              Administration</strong>.
            </p>
          </div>
        </div>
      )}
      {/* En-tête explicatif */}
      {!compact && (
        <div className="p-4 rounded-lg border border-indigo-200 bg-indigo-50 flex items-start gap-3">
          <ShieldCheck className="w-5 h-5 text-indigo-600 shrink-0 mt-0.5" />
          <div className="text-sm text-indigo-900">
            <p className="font-semibold mb-1">Ma signature de directeur</p>
            <p>
              Enregistrez votre signature <strong>une seule fois</strong> : elle est
              appliquée automatiquement à <strong>tous les bulletins</strong> de vos
              niveaux, au registre d&apos;appel et aux documents officiels — sans
              avoir à la redessiner à chaque validation. Vous pouvez la remplacer à
              tout moment.
            </p>
          </div>
        </div>
      )}

      {/* Niveaux couverts */}
      {(state.levels.length > 0) && (
      <div className="flex flex-wrap items-center gap-2">
        {state.levels.map((lv) => (
          <span
            key={`${lv.schoolLevelId}_${lv.language}`}
            className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-full text-xs font-semibold bg-slate-100 text-slate-700 border border-slate-200"
          >
            {isFused ? <GitMerge className="w-3.5 h-3.5 text-amber-600" /> : <GraduationCap className="w-3.5 h-3.5 text-indigo-600" />}
            {lv.schoolLevelName}
            {lv.hasSignature ? (
              <CheckCircle2 className="w-3.5 h-3.5 text-emerald-600" />
            ) : (
              <X className="w-3.5 h-3.5 text-slate-400" />
            )}
          </span>
        ))}
        <span className="text-xs text-slate-500">
          {current
            ? 'Signature active — appliquée aux bulletins de ces niveaux'
            : notDirector
              ? 'Aucune signature enregistrée — active dès qu\'un poste de direction est affecté'
              : 'Aucune signature enregistrée'}
        </span>
      </div>
      )}

      {/* Signature actuelle */}
      {current && !showDrawing && (
        <div className="p-4 bg-emerald-50 border border-emerald-200 rounded-xl">
          <div className="text-xs font-bold text-emerald-700 uppercase mb-2">
            Signature actuelle {state.staffName ? `— ${state.staffName}` : ''}
          </div>
          <div className="border-2 border-emerald-300 bg-white rounded-xl p-3 flex items-center justify-center">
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
