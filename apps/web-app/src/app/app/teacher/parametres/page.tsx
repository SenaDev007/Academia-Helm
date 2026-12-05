"use client";

/**
 * ============================================================================
 * PORTAIL ENSEIGNANT — PARAMÈTRES (⭐ LOT 217 — 2026-12-05)
 * ============================================================================
 *
 * MA SIGNATURE NUMÉRIQUE :
 *   Chaque enseignant dessine SA signature UNE FOIS dans son portail — elle
 *   est enregistrée à SON nom (teachers.signatureUrl) puis récupérée
 *   AUTOMATIQUEMENT par le système au niveau des bulletins (d'évaluation,
 *   trimestriels, annuels) : plus besoin du workflow « le directeur envoie à
 *   l'enseignant → l'enseignant signe → il renvoie » — tout est automatisé.
 *
 * Endpoints (infra existante du cahier de texte — même colonne) :
 *   GET    /api/pedagogy-space/teacher-signature?userId=… → { signatureUrl }
 *   POST   /api/pedagogy-space/teacher-signature          { userId, signatureUrl }
 *   DELETE /api/pedagogy-space/teacher-signature?userId=…
 *
 * La résolution serveur (resolveTeacherId) garantit que la signature est
 * bien liée au profil Teacher du compte connecté (anti-usurpation : le
 * profil du CALLER prime quand il existe).
 * ============================================================================
 */

import { useCallback, useEffect, useState } from 'react';
import { SignatureCanvas } from '@/components/ui/SignatureCanvas';
import { useAppSession } from '@/contexts/AppSessionContext';
import {
  Loader2, PenTool, CheckCircle2, Trash2, Info, Save,
} from 'lucide-react';

export default function TeacherParametresPage() {
  const { user } = useAppSession();
  const userId = (user as any)?.id || '';

  const [savedSignature, setSavedSignature] = useState<string | null>(null);
  const [drawing, setDrawing] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [hasTeacherProfile, setHasTeacherProfile] = useState(true);
  const [feedback, setFeedback] = useState<{ ok: boolean; msg: string } | null>(null);

  const loadSignature = useCallback(async () => {
    if (!userId) { setLoading(false); return; }
    try {
      const res = await fetch(
        `/api/pedagogy-space/teacher-signature?userId=${encodeURIComponent(userId)}`,
        { credentials: 'include' },
      );
      const data = await res.json().catch(() => null);
      setSavedSignature(data?.signatureUrl ?? null);
      if (data && typeof data.hasTeacherProfile === 'boolean') {
        setHasTeacherProfile(data.hasTeacherProfile);
      }
    } catch {
      setSavedSignature(null);
    } finally {
      setLoading(false);
    }
  }, [userId]);

  useEffect(() => { loadSignature(); }, [loadSignature]);

  const handleSave = async () => {
    if (!drawing) {
      setFeedback({ ok: false, msg: 'Veuillez dessiner votre signature avant d\'enregistrer.' });
      return;
    }
    setSaving(true);
    setFeedback(null);
    try {
      const res = await fetch('/api/pedagogy-space/teacher-signature', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        credentials: 'include',
        body: JSON.stringify({ userId, signatureUrl: drawing }),
      });
      if (!res.ok) {
        const err = await res.json().catch(() => null);
        throw new Error(err?.message || `Erreur ${res.status}`);
      }
      setSavedSignature(drawing);
      setDrawing(null);
      setFeedback({ ok: true, msg: '✅ Signature enregistrée à votre nom — elle sera automatiquement apposée sur vos bulletins.' });
    } catch (e: any) {
      setFeedback({ ok: false, msg: e?.message || 'Erreur lors de l\'enregistrement.' });
    } finally {
      setSaving(false);
    }
  };

  const handleDelete = async () => {
    setSaving(true);
    setFeedback(null);
    try {
      await fetch(
        `/api/pedagogy-space/teacher-signature?userId=${encodeURIComponent(userId)}`,
        { method: 'DELETE', credentials: 'include' },
      );
      setSavedSignature(null);
      setDrawing(null);
      setFeedback({ ok: true, msg: 'Signature supprimée — redessinez-la pour réactiver l\'apposition automatique.' });
    } catch {
      setFeedback({ ok: false, msg: 'Erreur lors de la suppression.' });
    } finally {
      setSaving(false);
    }
  };

  return (
    <div className="p-4 md:p-6 space-y-4 max-w-3xl">
      {/* ── En-tête ── */}
      <div>
        <h1 className="text-xl font-bold text-slate-900 flex items-center gap-2">
          <PenTool className="w-5 h-5 text-blue-700" />
          Paramètres
        </h1>
        <p className="text-sm text-slate-500 mt-1">
          Ma signature numérique — dessinée une fois, apposée automatiquement.
        </p>
      </div>

      {/* ── Bandeau explicatif ── */}
      <div className="flex items-start gap-3 p-3 rounded-xl border border-blue-100 bg-blue-50/60">
        <Info className="w-4 h-4 text-blue-700 mt-0.5 shrink-0" />
        <p className="text-xs text-slate-600 leading-relaxed">
          Votre signature est <span className="font-semibold text-slate-800">liée à votre profil</span> et
          enregistrée en votre nom. Le système la récupère automatiquement au niveau des
          bulletins (<span className="font-medium">d'évaluation, trimestriel, annuel</span>) —
          dans l'interface comme sur le PDF généré. Vous n'avez plus rien à signer manuellement :
          pas d'envoi du directeur, pas d'aller-retour.
        </p>
      </div>

      {/* ── Carte signature ── */}
      <div className="bg-white rounded-xl border border-slate-200 p-4 space-y-4">
        <div className="flex items-center justify-between flex-wrap gap-2">
          <h2 className="text-sm font-bold text-slate-900 flex items-center gap-2">
            Ma signature
            {savedSignature && (
              <span className="inline-flex items-center gap-1 text-[10px] font-semibold text-emerald-600 bg-emerald-50 border border-emerald-200 rounded-full px-2 py-0.5">
                <CheckCircle2 className="w-3 h-3" /> Enregistrée
              </span>
            )}
          </h2>
          {savedSignature && (
            <button
              onClick={handleDelete}
              disabled={saving}
              className="flex items-center gap-1.5 px-3 py-1.5 text-xs font-semibold rounded-lg border border-red-200 text-red-600 hover:bg-red-50 transition-all disabled:opacity-50"
            >
              <Trash2 className="w-3.5 h-3.5" /> Supprimer ma signature
            </button>
          )}
        </div>

        {loading ? (
          <div className="flex items-center justify-center py-10 text-slate-400">
            <Loader2 className="w-5 h-5 animate-spin mr-2" /> Chargement…
          </div>
        ) : !hasTeacherProfile ? (
          <div className="py-8 text-center text-sm text-slate-500">
            Aucun profil enseignant n'est lié à votre compte — impossible d'enregistrer une signature.
            Contactez l'administration de votre école.
          </div>
        ) : (
          <>
            {/* Signature enregistrée */}
            {savedSignature && (
              <div className="space-y-2">
                <p className="text-[11px] font-semibold text-slate-500 uppercase tracking-wide">Signature actuelle</p>
                <div className="border border-slate-200 rounded-lg bg-slate-50/60 p-3 flex items-center justify-center">
                  {/* eslint-disable-next-line @next/next/no-img-element */}
                  <img
                    src={savedSignature}
                    alt="Ma signature enregistrée"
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
              {drawing && (
                <span className="text-[11px] text-slate-400">✓ Dessin capturé</span>
              )}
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
    </div>
  );
}
