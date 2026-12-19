"use client";

/**
 * ============================================================================
 * DIRECTOR SIGNATURE CARD — MA SIGNATURE DE DIRECTION (Paramètres → Identité)
 * ============================================================================
 * ⭐ RÈGLE 2026-12-09 (retour promoteur — source de vérité RH) : la carte ne
 * s'affiche QUE si le compte a été ASSIGNÉ au poste de directeur dans le
 * module RH → onglet Administration (affectations actives), et le périmètre
 * est STRICTEMENT limité au(x) niveau(x) de cette affectation (maternelle,
 * primaire, secondaire) — jamais « tous les niveaux » par défaut.
 * Exemple : autre directeur en maternelle + primaire, promoteur directeur
 * uniquement au secondaire → la signature ne s'appose QUE sur le secondaire.
 *
 * La visibilité et le périmètre viennent de l'API (hasDirectorProfile +
 * targetLevels) — plus aucune décision de rôle côté client.
 *
 * Endpoint : /api/settings/director-signature (GET/POST/DELETE, BFF → Nest).
 * ============================================================================
 */

import { useCallback, useEffect, useState } from 'react';
import { SignatureCanvas } from '@/components/ui/SignatureCanvas';
import {
  Loader2, PenTool, CheckCircle2, Trash2, Info, Save, ShieldCheck, AlertCircle,
} from 'lucide-react';

/** Niveau dirigé (code + libellé) renvoyé par /hr/director-signature. */
interface DirectorLevel { code: string; name: string }

export default function DirectorSignatureCard() {
  const [savedSignature, setSavedSignature] = useState<string | null>(null);
  const [drawing, setDrawing] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  // ⭐ FIX 2026-12-19 (retour promoteur — « la section de signature du
  //    promoteur-directeur est introuvable ») : l'ANCIENNE carte se rendait
  //    `return null` tant que hasDirectorProfile était false — y compris quand
  //    la requête échouait (réseau/500) OU quand le poste de direction n'était
  //    pas résolu → section INVISIBLE sans aucune explication. Désormais :
  //    · état de chargement (squelette) ;
  //    · état ERREUR avec bouton Réessayer ;
  //    · état « aucun niveau dirigé résolu » avec diagnostic et consigne ;
  //    · l'éditeur de signature dès que des niveaux dirigés existent.
  const [loadFailed, setLoadFailed] = useState(false);
  const [saving, setSaving] = useState(false);
  const [hasDirectorProfile, setHasDirectorProfile] = useState(false);
  const [isPromoter, setIsPromoter] = useState(false);
  const [scopeSource, setScopeSource] = useState<string | null>(null);
  const [targetLevels, setTargetLevels] = useState<DirectorLevel[]>([]);
  const [feedback, setFeedback] = useState<{ ok: boolean; msg: string } | null>(null);

  const loadSignature = useCallback(async () => {
    setLoading(true);
    setLoadFailed(false);
    try {
      // ⭐ UNIFICATION 2026-12-09 (gap G1) : la carte Identité consomme le
      // MÊME résolveur que l'onglet directeur (/app/director/settings) et le
      // mobile Flutter — GET/POST/DELETE /hr/director-signature. Avant, un
      // directeur reconnu par /hr (ex. via staff.schoolLevelId) n'avait PAS la
      // carte ici alors qu'elle s'affichait ailleurs.
      const res = await fetch('/api/hr/director-signature', {
        credentials: 'include',
        cache: 'no-store',
      });
      const data = await res.json().catch(() => null);
      if (!res.ok || !data || typeof data !== 'object') {
        // Réponse API absente/invalide → état ERREUR (plus de carte invisible).
        setLoadFailed(true);
        setSavedSignature(null);
        setHasDirectorProfile(false);
        setTargetLevels([]);
        return;
      }
      const levels: any[] = Array.isArray(data?.levels) ? data.levels : [];
      const sig: string | null = data?.signatureDataUrl ?? null;
      // Visibilité : au moins un niveau dirigé (affectation RH → Administration
      // ou fiche directeur) ou une signature déjà enregistrée.
      setHasDirectorProfile(levels.length > 0 || data?.hasFiches === true || !!sig);
      setIsPromoter(data?.isPromoter === true);
      setScopeSource(typeof data?.scopeSource === 'string' ? data.scopeSource : null);
      setTargetLevels(
        levels.map((l: any) =>
          typeof l === 'string'
            ? { code: l, name: l }
            : { code: String(l?.code ?? ''), name: String(l?.name ?? l?.code ?? '') },
        ).filter((l) => l.code || l.name),
      );
      setSavedSignature(sig);
    } catch {
      setLoadFailed(true);
      setSavedSignature(null);
      setHasDirectorProfile(false);
      setTargetLevels([]);
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => { loadSignature(); }, [loadSignature]);

  const handleSave = async () => {
    if (!drawing) {
      setFeedback({ ok: false, msg: "Veuillez dessiner la signature avant d'enregistrer." });
      return;
    }
    setSaving(true);
    setFeedback(null);
    try {
      // Le backend résout lui-même les niveaux dirigés du compte connecté.
      const res = await fetch('/api/hr/director-signature', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        credentials: 'include',
        body: JSON.stringify({ signatureDataUrl: drawing }),
      });
      if (!res.ok) {
        const err = await res.json().catch(() => null);
        throw new Error(err?.message || "Erreur lors de l'enregistrement.");
      }
      setSavedSignature(drawing);
      setDrawing(null);
      await loadSignature();
      setFeedback({
        ok: true,
        msg: `Signature enregistrée — elle sera apposée automatiquement sur les bulletins des élèves ${levelsLabel}.`,
      });
    } catch (e: any) {
      setFeedback({ ok: false, msg: e?.message || "Erreur lors de l'enregistrement." });
    } finally {
      setSaving(false);
    }
  };

  const handleDelete = async () => {
    setSaving(true);
    setFeedback(null);
    try {
      // ⭐ fix 2026-12-12 (audit) — vérifier res.ok (faux succès si 4xx/5xx).
      const res = await fetch('/api/hr/director-signature', {
        method: 'DELETE',
        credentials: 'include',
      });
      if (!res.ok) {
        setFeedback({ ok: false, msg: `Échec de la suppression (HTTP ${res.status}).` });
        return;
      }
      setSavedSignature(null);
      setDrawing(null);
      setFeedback({ ok: true, msg: "Signature supprimée — redessinez-la pour réactiver l'apposition automatique." });
    } catch {
      setFeedback({ ok: false, msg: 'Erreur lors de la suppression.' });
    } finally {
      setSaving(false);
    }
  };

  // ⭐ FIX 2026-12-19 — la carte n'est JAMAIS masquée silencieusement :
  //    chargement → squelette ; échec API → état erreur + Réessayer ;
  //    aucun niveau dirigé → diagnostic explicite (fin du « return null »).

  const levelsLabel = targetLevels.length
    ? targetLevels.map((l) => l.name || l.code).filter(Boolean).join(' et ')
    : 'vos niveaux dirigés';

  return (
    <div className="bg-white rounded-xl border border-slate-200 p-4 space-y-4">
      <div className="flex items-start gap-3">
        <div className="mt-0.5 h-9 w-9 shrink-0 rounded-lg bg-blue-50 flex items-center justify-center">
          <PenTool className="w-5 h-5 text-blue-700" />
        </div>
        <div className="flex-1">
          <h3 className="text-sm font-bold text-slate-900 flex items-center flex-wrap gap-2">
            Ma signature de direction
            {savedSignature && (
              <span className="inline-flex items-center gap-1 text-[10px] font-semibold text-emerald-600 bg-emerald-50 border border-emerald-200 rounded-full px-2 py-0.5">
                <CheckCircle2 className="w-3 h-3" /> Enregistrée
              </span>
            )}
          </h3>
          <p className="text-xs text-slate-500 mt-0.5">
            Dessinée une fois ici, apposée automatiquement sur les bulletins des élèves
            {' '}{levelsLabel} — selon l&apos;affectation de votre poste de direction.
          </p>
        </div>
        {savedSignature && (
          <button
            onClick={handleDelete}
            disabled={saving}
            className="flex items-center gap-1.5 px-3 py-1.5 text-xs font-semibold rounded-lg border border-red-200 text-red-600 hover:bg-red-50 transition-all disabled:opacity-50"
          >
            <Trash2 className="w-3.5 h-3.5" /> Supprimer
          </button>
        )}
      </div>

      {/* Bandeau explicatif */}
      <div className="flex items-start gap-3 p-3 rounded-xl border border-blue-100 bg-blue-50/60">
        <Info className="w-4 h-4 text-blue-700 mt-0.5 shrink-0" />
        <p className="text-xs text-slate-600 leading-relaxed">
          Votre signature est liée à votre poste de directeur affecté dans le module{' '}
          <span className="font-semibold text-slate-800">RH → onglet Administration</span>, et
          enregistrée en votre nom. Le système l&apos;appose automatiquement dans la zone
          « Chef d&apos;établissement » des bulletins des élèves de{' '}
          <span className="font-semibold text-slate-800">vos niveaux dirigés</span>{' '}
          (bulletins d&apos;évaluation, trimestriels et annuels), dans l&apos;interface comme sur
          le PDF — sans déborder sur les niveaux dirigés par d&apos;autres directeurs.
        </p>
      </div>

      {loading ? null : loadFailed ? (
        <div className="flex items-start gap-3 p-3 rounded-lg border border-amber-200 bg-amber-50">
          <AlertCircle className="w-4 h-4 text-amber-600 mt-0.5 shrink-0" />
          <div className="flex-1">
            <p className="text-xs font-semibold text-amber-800">
              Périmètre de signature indisponible (réseau)
            </p>
            <p className="text-[11px] text-amber-700 mt-0.5">
              La résolution de votre poste de direction n&apos;a pas abouti. Réessayez — la zone
              de signature apparaît dès que la connexion est rétablie.
            </p>
            <button
              onClick={loadSignature}
              className="mt-2 inline-flex items-center gap-1.5 px-3 py-1.5 text-[11px] font-bold rounded-lg border border-amber-300 text-amber-800 hover:bg-amber-100 transition"
            >
              <Loader2 className="w-3 h-3" /> Réessayer
            </button>
          </div>
        </div>
      ) : !hasDirectorProfile ? (
        <div className="py-6 text-center text-sm text-slate-500">
          {isPromoter ? (
            <>
              <p className="font-semibold text-slate-700">Aucun niveau dirigé résolu pour votre compte promoteur.</p>
              <p className="text-xs mt-1">
                Vérifiez l&apos;affectation du poste de directeur dans le module RH → onglet
                Administration (ou Paramètres → Directeurs) — la zone de signature apparaît dès
                qu&apos;un niveau vous est désigné et n&apos;écrase jamais la signature d&apos;un autre
                directeur déjà en place.
              </p>
            </>
          ) : (
            <>
              Aucun poste de direction n&apos;est détecté pour ce compte — la signature de direction
              apparaît dès qu&apos;un poste de directeur a été affecté dans le module RH →
              onglet Administration.
            </>
          )}
        </div>
      ) : (
        <>
          {/* Périmètre STRICT — niveaux de l&apos;affectation RH */}
          <div className="flex items-center gap-2 text-[11px] font-semibold text-emerald-700 bg-emerald-50 border border-emerald-200 rounded-lg px-3 py-2">
            <ShieldCheck className="w-3.5 h-3.5 shrink-0" />
            Périmètre d&apos;apposition automatique :{' '}
            <span className="font-bold">{levelsLabel}</span>
            {scopeSource === 'RH_ADMINISTRATION' && (
              <span className="ml-auto text-[10px] font-semibold text-emerald-600">
                Affectation RH → Administration
              </span>
            )}
          </div>

          {/* Signature enregistrée */}
          {savedSignature && (
            <div className="space-y-2">
              <p className="text-[11px] font-semibold text-slate-500 uppercase tracking-wide">Signature actuelle</p>
              <div className="border border-slate-200 rounded-lg bg-slate-50/60 p-3 flex items-center justify-center">
                {/* eslint-disable-next-line @next/next/no-img-element */}
                <img
                  src={savedSignature}
                  alt="Signature de direction enregistrée"
                  className="max-h-28 max-w-[320px] object-contain"
                />
              </div>
              <p className="text-[11px] text-slate-400">
                Pour la remplacer, dessinez une nouvelle signature ci-dessous puis enregistrez.
              </p>
            </div>
          )}

          {/* Zone de dessin */}
          <div className="space-y-2">
            <p className="text-[11px] font-semibold text-slate-500 uppercase tracking-wide">
              {savedSignature ? 'Nouvelle signature' : 'Dessinez votre signature'}
            </p>
            <div className="border border-slate-300 rounded-lg overflow-hidden bg-white">
              <SignatureCanvas
                width={600}
                height={160}
                onSignatureChange={(data) => setDrawing(data || null)}
                placeholder="Signez ici avec votre souris ou votre doigt"
              />
            </div>
          </div>

          {/* Actions */}
          <div className="flex items-center gap-2">
            <button
              onClick={handleSave}
              disabled={saving || !drawing}
              className="flex items-center gap-2 px-4 py-2 text-sm font-semibold rounded-lg text-white shadow-sm bg-blue-600 hover:bg-blue-700 transition-all disabled:opacity-50"
            >
              {saving ? <Loader2 className="w-4 h-4 animate-spin" /> : <Save className="w-4 h-4" />}
              Enregistrer ma signature
            </button>
            {drawing && <span className="text-[11px] text-slate-400">✓ Dessin capturé</span>}
          </div>
        </>
      )}

      {/* Feedback */}
      {feedback && (
        <p className={`text-xs font-medium ${feedback.ok ? 'text-emerald-600' : 'text-red-600'}`}>
          {feedback.msg}
        </p>
      )}
    </div>
  );
}
