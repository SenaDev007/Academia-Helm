"use client";

/**
 * ============================================================================
 * DIRECTOR SIGNATURE CARD — MA SIGNATURE DE DIRECTION (⭐ 2026-12-07)
 * ============================================================================
 * Retour promoteur — même mécanique que « Ma signature numérique » du portail
 * enseignant, mais pour le DIRECTEUR / la DIRECTRICE, visible dans
 * Paramètres → Identité :
 *   - Le directeur dessine sa signature UNE FOIS ici ;
 *   - Elle est enregistrée dans school_directors (signatureDataUrl) pour
 *     TOUS les niveaux de son périmètre, résolu depuis SON compte :
 *       · Directeur du PRIMAIRE → bulletins MATERNELLE + PRIMAIRE ;
 *       · Directeur du SECONDAIRE → bulletins SECONDAIRE ;
 *       · PROMOTEUR → tous les niveaux de l'école.
 *   - Elle est ensuite apposée AUTOMATIQUEMENT sur les bulletins de tous les
 *     élèves du périmètre (PDF + interface) — bulletins.controller lit déjà
 *     school_directors.signatureDataUrl en priorité, donc aucun autre
 *     changement n'est nécessaire dans la chaîne des bulletins.
 *
 * Endpoint : /api/settings/director-signature (GET/POST/DELETE, BFF → Nest).
 * ============================================================================
 */

import { useCallback, useEffect, useState } from 'react';
import { SignatureCanvas } from '@/components/ui/SignatureCanvas';
import { useAppSession } from '@/contexts/AppSessionContext';
import * as settingsService from '@/services/settings.service';
import {
  Loader2, PenTool, CheckCircle2, Trash2, Info, Save, ShieldCheck,
} from 'lucide-react';

/** Rôles qui voient la carte signature de direction. */
const DIRECTOR_SIGNATURE_ROLES = [
  'PROMOTER', 'PROMOTEUR', 'SCHOOL_OWNER', 'SUPER_DIRECTOR', 'admin',
  'DIRECTOR', 'DIRECTEUR', 'DIRECTEUR_GENERAL', 'DIRECTEUR_ETABLISSEMENT',
  'DIRECTEUR_ADJOINT', 'PROVISEUR',
  'DIRECTEUR_MATERNELLE', 'DIRECTEUR_PRIMAIRE', 'DIRECTEUR_SECONDAIRE', 'DIRECTEUR_MAT_PRI',
];

export default function DirectorSignatureCard() {
  const { user, tenant } = useAppSession() as any;
  const effectiveTenantId = tenant?.id as string | undefined;
  const userRole = String((user as any)?.role || '').toUpperCase();
  const userRoleBase = userRole.replace(/_(MAT_PRI|MATERNELLE|PRIMAIRE|SECONDAIRE|MAT|PRI|SEC|GEN|EN)$/, '');
  const visible =
    DIRECTOR_SIGNATURE_ROLES.includes(userRole) || DIRECTOR_SIGNATURE_ROLES.includes(userRoleBase);

  const [savedSignature, setSavedSignature] = useState<string | null>(null);
  const [drawing, setDrawing] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [hasDirectorProfile, setHasDirectorProfile] = useState(true);
  const [targetLevels, setTargetLevels] = useState<settingsService.DirectorSignatureLevel[]>([]);
  const [isPromoter, setIsPromoter] = useState(false);
  const [feedback, setFeedback] = useState<{ ok: boolean; msg: string } | null>(null);

  const loadSignature = useCallback(async () => {
    if (!visible) { setLoading(false); return; }
    try {
      const data: any = await settingsService.getDirectorSignature(effectiveTenantId);
      setSavedSignature(data?.signatureUrl ?? data?.signatureDataUrl ?? null);
      if (typeof data?.hasDirectorProfile === 'boolean') setHasDirectorProfile(data.hasDirectorProfile);
      setTargetLevels(Array.isArray(data?.targetLevels) ? data.targetLevels : []);
      setIsPromoter(!!data?.isPromoter);
    } catch {
      setSavedSignature(null);
    } finally {
      setLoading(false);
    }
  }, [visible, effectiveTenantId]);

  useEffect(() => { loadSignature(); }, [loadSignature]);

  const handleSave = async () => {
    if (!drawing) {
      setFeedback({ ok: false, msg: "Veuillez dessiner la signature avant d'enregistrer." });
      return;
    }
    setSaving(true);
    setFeedback(null);
    try {
      const res: any = await settingsService.saveDirectorSignature(drawing, effectiveTenantId);
      setSavedSignature(drawing);
      setDrawing(null);
      const levels: settingsService.DirectorSignatureLevel[] = res?.targetLevels ?? targetLevels;
      const levelsLabel = levels.length
        ? levels.map((l) => l.name || l.code).filter(Boolean).join(' et ')
        : 'tous les niveaux';
      setFeedback({
        ok: true,
        msg: res?.message ||
          `Signature enregistrée — elle sera apposée automatiquement sur les bulletins ${isPromoter ? 'de TOUS les élèves (tous niveaux)' : `des élèves ${levelsLabel}`}.`,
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
      await settingsService.deleteDirectorSignature(effectiveTenantId);
      setSavedSignature(null);
      setDrawing(null);
      setFeedback({ ok: true, msg: "Signature supprimée — redessinez-la pour réactiver l'apposition automatique." });
    } catch {
      setFeedback({ ok: false, msg: 'Erreur lors de la suppression.' });
    } finally {
      setSaving(false);
    }
  };

  if (!visible) return null;

  const levelsLabel = targetLevels.length
    ? targetLevels.map((l) => l.name || l.code).filter(Boolean).join(' et ')
    : 'tous les niveaux';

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
            Dessinée une fois ici, apposée automatiquement sur les bulletins de tous les élèves
            {isPromoter ? ' de TOUS les niveaux' : ` ${levelsLabel}`}.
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
          Votre signature est liée à votre poste de direction et enregistrée en votre nom.
          Le système l&apos;appose automatiquement dans la zone « Chef d&apos;établissement »
          des <span className="font-semibold text-slate-800">bulletins de tous les élèves</span> de votre
          périmètre (bulletins d&apos;évaluation, trimestriels et annuels), dans l&apos;interface
          comme sur le PDF — plus besoin de signer manuellement bulletin par bulletin.
        </p>
      </div>

      {loading ? (
        <div className="flex items-center justify-center py-8 text-slate-400">
          <Loader2 className="w-5 h-5 animate-spin mr-2" /> Chargement…
        </div>
      ) : !hasDirectorProfile ? (
        <div className="py-6 text-center text-sm text-slate-500">
          Aucun poste de direction n&apos;est détecté pour ce compte — la signature de direction
          est réservée au directeur / à la directrice de l&apos;école.
        </div>
      ) : (
        <>
          {/* Périmètre */}
          <div className="flex items-center gap-2 text-[11px] font-semibold text-emerald-700 bg-emerald-50 border border-emerald-200 rounded-lg px-3 py-2">
            <ShieldCheck className="w-3.5 h-3.5 shrink-0" />
            Périmètre d&apos;apposition automatique :{' '}
            <span className="font-bold">{isPromoter ? 'Tous les niveaux (promoteur)' : levelsLabel}</span>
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
