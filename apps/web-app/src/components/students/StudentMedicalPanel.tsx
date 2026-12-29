'use client';

/**
 * ============================================================================
 * STUDENT MEDICAL PANEL — Santé & Sport (⭐ 2026-12-29, demande promoteur)
 * ============================================================================
 * Panneau réel de l'onglet « Médical » de la fiche élève (remplace le
 * placeholder « En cours d'implémentation ») :
 *   - fetch GET /students/:id/medical au chargement (getStudentMedical) ;
 *   - badge d'aptitude sportive EPS : APTE (émeraude) / INAPTE (rouge) /
 *     « Non renseigné » (gris) + motif et date d'aptitude ;
 *   - groupe sanguin, allergies / maladies chroniques / traitements en
 *     chips, contact d'urgence, observations ;
 *   - bouton « Modifier » (condition de droits identique aux autres actions
 *     d'édition du module — ouverte) → formulaire inline → PUT
 *     /students/:id/medical (updateStudentMedical) → toast succès/erreur →
 *     refetch.
 *
 * Réutilisé par StudentIdentityContent (onglet Médical) et par
 * StudentDossierContent (section « Santé & Sport » du dossier numérique).
 * ============================================================================
 */

import { useState, useEffect, useCallback } from 'react';
import { HeartPulse, Loader2, Pencil, X, Save, Phone, ShieldAlert } from 'lucide-react';
import { studentsService } from '@/services/students.service';
import { toastSuccess, toastError } from '@/lib/toast/toast-helpers';
import { cn } from '@/lib/utils';
// ⭐ lib/eps.ts n'expose que normalizeUpper / isEpsSubject / isSportInapte :
//    les deux helpers d'affichage ci-dessous sont dérivés localement.
import { isSportInapte, normalizeUpper } from '@/lib/eps';

/** true si l'aptitude sportive vaut exactement « APTE » (null/autre = non renseigné). */
const isSportApte = (a?: string | null): boolean => normalizeUpper(a) === 'APTE';

/** Libellé d'affichage du badge d'aptitude : APTE / INAPTE / « Non renseigné ». */
const sportAptitudeLabel = (a?: string | null): string =>
  isSportInapte(a) ? 'INAPTE' : isSportApte(a) ? 'APTE' : 'Non renseigné';

const BLOOD_TYPES = ['O+', 'O-', 'A+', 'A-', 'B+', 'B-', 'AB+', 'AB-'];

/** Un texte multi-lignes → array filtré (une valeur par ligne). */
const splitLines = (v: string): string[] =>
  String(v || '').split(/\r?\n/).map((l) => l.trim()).filter(Boolean);

interface MedicalFormState {
  sportAptitude: 'APTE' | 'INAPTE';
  sportAptitudeComment: string;
  bloodType: string;
  allergies: string;          // textarea « une valeur par ligne »
  chronicConditions: string;
  medications: string;
  emergencyContactName: string;
  emergencyContactPhone: string;
  notes: string;
}

const EMPTY_FORM: MedicalFormState = {
  sportAptitude: 'APTE',
  sportAptitudeComment: '',
  bloodType: '',
  allergies: '',
  chronicConditions: '',
  medications: '',
  emergencyContactName: '',
  emergencyContactPhone: '',
  notes: '',
};

/** Chips d'une liste de valeurs (vide → tiret discret). */
function ChipList({ values, tone = 'slate' }: { values: string[]; tone?: 'slate' | 'red' | 'amber' }) {
  if (!values.length) return <span className="text-xs text-slate-400">—</span>;
  return (
    <div className="flex flex-wrap gap-1.5">
      {values.map((v, i) => (
        <span
          key={`${v}-${i}`}
          className={cn(
            'inline-flex px-2 py-0.5 rounded-full text-[10px] font-semibold border',
            tone === 'red' && 'bg-red-50 text-red-700 border-red-200',
            tone === 'amber' && 'bg-amber-50 text-amber-700 border-amber-200',
            tone === 'slate' && 'bg-slate-100 text-slate-700 border-slate-200',
          )}
        >
          {v}
        </span>
      ))}
    </div>
  );
}

export default function StudentMedicalPanel({ studentId }: { studentId: string }) {
  const [loading, setLoading] = useState(true);
  const [data, setData] = useState<any>(null);
  const [editing, setEditing] = useState(false);
  const [saving, setSaving] = useState(false);
  const [form, setForm] = useState<MedicalFormState>(EMPTY_FORM);

  const load = useCallback(async () => {
    if (!studentId) return;
    setLoading(true);
    try {
      const res = await studentsService.getStudentMedical(studentId);
      setData(res || null);
    } catch (e: any) {
      console.error('getStudentMedical:', e?.message);
      setData(null);
    } finally {
      setLoading(false);
    }
  }, [studentId]);

  useEffect(() => { load(); }, [load]);

  const startEdit = () => {
    const m = data?.medical || {};
    setForm({
      sportAptitude: isSportInapte(data?.sportAptitude) ? 'INAPTE' : 'APTE',
      sportAptitudeComment: data?.sportAptitudeComment || '',
      bloodType: m.bloodType || '',
      allergies: Array.isArray(m.allergies) ? m.allergies.join('\n') : '',
      chronicConditions: Array.isArray(m.chronicConditions) ? m.chronicConditions.join('\n') : '',
      medications: Array.isArray(m.medications) ? m.medications.join('\n') : '',
      emergencyContactName: m.emergencyContact || '',
      emergencyContactPhone: m.emergencyPhone || '',
      notes: m.notes || '',
    });
    setEditing(true);
  };

  const handleSave = async () => {
    setSaving(true);
    try {
      const res = await studentsService.updateStudentMedical(studentId, {
        sportAptitude: form.sportAptitude,
        sportAptitudeComment: form.sportAptitude === 'INAPTE' ? (form.sportAptitudeComment || null) : null,
        medical: {
          bloodType: form.bloodType || null,
          allergies: splitLines(form.allergies),
          chronicConditions: splitLines(form.chronicConditions),
          medications: splitLines(form.medications),
          emergencyContactName: form.emergencyContactName || null,
          emergencyContactPhone: form.emergencyContactPhone || null,
          notes: form.notes || null,
        },
      });
      setData(res || data);
      setEditing(false);
      toastSuccess('Données Santé & Sport enregistrées', {
        description: isSportInapte(form.sportAptitude)
          ? 'Élève déclaré INAPTE : il ne sera pas noté en EPS et son EPS sera exclue de sa moyenne générale.'
          : undefined,
      });
    } catch (e: any) {
      const msg = e?.response?.data?.message || e?.message || 'Erreur inconnue';
      toastError('Échec de l\'enregistrement Santé & Sport', { description: Array.isArray(msg) ? msg.join(' · ') : msg });
    } finally {
      setSaving(false);
    }
  };

  const aptitude = data?.sportAptitude ?? null;
  const medical = data?.medical ?? null;

  if (loading) {
    return (
      <div className="flex items-center justify-center py-10">
        <Loader2 className="w-6 h-6 text-blue-500 animate-spin" />
        <p className="ml-3 text-sm text-slate-500">Chargement du dossier médical…</p>
      </div>
    );
  }

  // ── Vue édition (formulaire inline) ──
  if (editing) {
    return (
      <div className="space-y-4">
        <div className="flex items-center justify-between">
          <h3 className="text-sm font-bold text-slate-700 uppercase tracking-wide">Modifier Santé & Sport</h3>
          <button onClick={() => setEditing(false)} className="p-1.5 text-slate-400 hover:bg-slate-100 rounded-lg" title="Annuler">
            <X className="w-4 h-4" />
          </button>
        </div>

        {/* Aptitude sportive */}
        <div className="bg-slate-50 border border-slate-200 rounded-xl p-4 space-y-3">
          <div className="text-xs font-bold text-slate-700 uppercase">Aptitude sportive (EPS)</div>
          <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
            <button
              type="button"
              onClick={() => setForm({ ...form, sportAptitude: 'APTE' })}
              className={cn(
                'text-left p-3 rounded-lg border transition-all',
                form.sportAptitude === 'APTE' ? 'border-emerald-500 bg-emerald-50 ring-2 ring-emerald-200' : 'border-slate-200 bg-white hover:border-slate-300',
              )}
            >
              <div className="flex items-center gap-2 mb-1">
                <div className={cn('w-4 h-4 rounded-full border-2', form.sportAptitude === 'APTE' ? 'border-emerald-600 bg-emerald-600' : 'border-slate-300')} />
                <span className="text-sm font-semibold text-slate-900">APTE</span>
              </div>
              <p className="text-xs text-slate-500 ml-6">L'élève peut participer aux activités sportives et être noté en EPS.</p>
            </button>
            <button
              type="button"
              onClick={() => setForm({ ...form, sportAptitude: 'INAPTE' })}
              className={cn(
                'text-left p-3 rounded-lg border transition-all',
                form.sportAptitude === 'INAPTE' ? 'border-red-500 bg-red-50 ring-2 ring-red-200' : 'border-slate-200 bg-white hover:border-slate-300',
              )}
            >
              <div className="flex items-center gap-2 mb-1">
                <div className={cn('w-4 h-4 rounded-full border-2', form.sportAptitude === 'INAPTE' ? 'border-red-600 bg-red-600' : 'border-slate-300')} />
                <span className="text-sm font-semibold text-slate-900">INAPTE</span>
              </div>
              <p className="text-xs text-slate-500 ml-6">L'élève ne sera pas noté en EPS (dispense médicale).</p>
            </button>
          </div>
          {form.sportAptitude === 'INAPTE' && (
            <div className="space-y-1.5">
              <label className="text-xs font-bold text-slate-500 uppercase">Motif / précisions (certificat médical, durée…)</label>
              <textarea
                value={form.sportAptitudeComment}
                onChange={(e) => setForm({ ...form, sportAptitudeComment: e.target.value })}
                rows={2}
                className="w-full px-3 py-2 bg-white border border-slate-200 rounded-lg text-sm focus:ring-2 focus:ring-blue-500 outline-none"
                placeholder="Ex : inapte partielle au certificat médical du 12/09/2026, durée 3 mois"
              />
            </div>
          )}
        </div>

        {/* Données médicales */}
        <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
          <div className="space-y-1.5">
            <label className="text-xs font-bold text-slate-500 uppercase">Groupe sanguin</label>
            <select
              value={form.bloodType}
              onChange={(e) => setForm({ ...form, bloodType: e.target.value })}
              className="w-full px-3 py-2 bg-white border border-slate-200 rounded-lg text-sm focus:ring-2 focus:ring-blue-500 outline-none"
            >
              <option value="">— Non renseigné —</option>
              {BLOOD_TYPES.map((bt) => <option key={bt} value={bt}>{bt}</option>)}
            </select>
          </div>
          <div className="space-y-1.5">
            <label className="text-xs font-bold text-slate-500 uppercase">Contact d'urgence (nom)</label>
            <input
              value={form.emergencyContactName}
              onChange={(e) => setForm({ ...form, emergencyContactName: e.target.value })}
              className="w-full px-3 py-2 bg-white border border-slate-200 rounded-lg text-sm focus:ring-2 focus:ring-blue-500 outline-none"
              placeholder="Ex: M. KOFFI Emmanuel (père)"
            />
          </div>
        </div>
        <div className="space-y-1.5">
          <label className="text-xs font-bold text-slate-500 uppercase">Téléphone du contact d'urgence</label>
          <input
            value={form.emergencyContactPhone}
            onChange={(e) => setForm({ ...form, emergencyContactPhone: e.target.value })}
            className="w-full px-3 py-2 bg-white border border-slate-200 rounded-lg text-sm focus:ring-2 focus:ring-blue-500 outline-none"
            placeholder="Ex: +229 97 00 00 00"
          />
        </div>
        <div className="grid grid-cols-1 sm:grid-cols-3 gap-4">
          <div className="space-y-1.5">
            <label className="text-xs font-bold text-slate-500 uppercase">Allergies (une par ligne)</label>
            <textarea
              value={form.allergies}
              onChange={(e) => setForm({ ...form, allergies: e.target.value })}
              rows={3}
              className="w-full px-3 py-2 bg-white border border-slate-200 rounded-lg text-sm focus:ring-2 focus:ring-blue-500 outline-none"
              placeholder={'Ex :\nArachide\nPénicilline'}
            />
          </div>
          <div className="space-y-1.5">
            <label className="text-xs font-bold text-slate-500 uppercase">Maladies chroniques (une par ligne)</label>
            <textarea
              value={form.chronicConditions}
              onChange={(e) => setForm({ ...form, chronicConditions: e.target.value })}
              rows={3}
              className="w-full px-3 py-2 bg-white border border-slate-200 rounded-lg text-sm focus:ring-2 focus:ring-blue-500 outline-none"
              placeholder={'Ex :\nAsthme\nDrépanocytose'}
            />
          </div>
          <div className="space-y-1.5">
            <label className="text-xs font-bold text-slate-500 uppercase">Traitements en cours (une par ligne)</label>
            <textarea
              value={form.medications}
              onChange={(e) => setForm({ ...form, medications: e.target.value })}
              rows={3}
              className="w-full px-3 py-2 bg-white border border-slate-200 rounded-lg text-sm focus:ring-2 focus:ring-blue-500 outline-none"
              placeholder={'Ex :\nVentoline'}
            />
          </div>
        </div>
        <div className="space-y-1.5">
          <label className="text-xs font-bold text-slate-500 uppercase">Observations</label>
          <textarea
            value={form.notes}
            onChange={(e) => setForm({ ...form, notes: e.target.value })}
            rows={2}
            className="w-full px-3 py-2 bg-white border border-slate-200 rounded-lg text-sm focus:ring-2 focus:ring-blue-500 outline-none"
            placeholder="Observations complémentaires pour l'infirmerie..."
          />
        </div>

        <div className="flex justify-end gap-2">
          <button
            onClick={() => setEditing(false)}
            className="px-4 py-2 text-sm font-semibold text-slate-600 hover:bg-slate-100 rounded-lg border border-slate-200 transition"
          >
            Annuler
          </button>
          <button
            onClick={handleSave}
            disabled={saving}
            className="inline-flex items-center gap-2 px-4 py-2 bg-blue-600 hover:bg-blue-700 disabled:opacity-50 text-white rounded-lg text-sm font-semibold transition"
          >
            {saving ? <Loader2 className="w-4 h-4 animate-spin" /> : <Save className="w-4 h-4" />}
            Enregistrer
          </button>
        </div>
      </div>
    );
  }

  // ── Vue lecture ──
  return (
    <div className="space-y-4">
      {/* Badge d'aptitude sportive EPS */}
      <div className="flex flex-wrap items-center justify-between gap-3 p-3 rounded-xl border border-slate-200 bg-slate-50">
        <div className="flex items-center gap-3 min-w-0">
          <div className="p-2 bg-white rounded-lg border border-slate-200">
            <HeartPulse className={cn('w-4 h-4', isSportInapte(aptitude) ? 'text-red-600' : isSportApte(aptitude) ? 'text-emerald-600' : 'text-slate-400')} />
          </div>
          <div className="min-w-0">
            <p className="text-[10px] font-bold text-slate-400 uppercase">Aptitude sportive (EPS)</p>
            <div className="flex flex-wrap items-center gap-2 mt-0.5">
              <span
                className={cn(
                  'inline-flex px-2.5 py-0.5 rounded-full text-xs font-bold border',
                  isSportInapte(aptitude) && 'bg-red-50 text-red-700 border-red-300',
                  isSportApte(aptitude) && 'bg-emerald-50 text-emerald-700 border-emerald-200',
                  !isSportInapte(aptitude) && !isSportApte(aptitude) && 'bg-slate-100 text-slate-500 border-slate-200',
                )}
              >
                {sportAptitudeLabel(aptitude)}
              </span>
              {data?.sportAptitudeDate && (
                <span className="text-[10px] text-slate-400">
                  Déclarée le {new Date(data.sportAptitudeDate).toLocaleDateString('fr-FR')}
                </span>
              )}
            </div>
          </div>
        </div>
        {/* Condition de droits : identique aux autres actions d'édition du
            module Élèves (ouvertes — cf. AdmissionsContent canEdit) */}
        <button
          onClick={startEdit}
          className="inline-flex items-center gap-1.5 px-3 py-1.5 text-xs font-bold text-blue-700 bg-blue-50 hover:bg-blue-100 rounded-lg border border-blue-200 transition"
        >
          <Pencil className="w-3.5 h-3.5" /> Modifier
        </button>
      </div>

      {isSportInapte(aptitude) && data?.sportAptitudeComment && (
        <div className="bg-red-50 border border-red-200 rounded-lg p-3 flex items-start gap-2">
          <ShieldAlert className="w-4 h-4 text-red-600 mt-0.5 flex-shrink-0" />
          <div>
            <p className="text-xs font-bold text-red-800 uppercase">Motif d'inaptitude</p>
            <p className="text-xs text-red-700 mt-0.5 whitespace-pre-line">{data.sportAptitudeComment}</p>
          </div>
        </div>
      )}

      {/* Données médicales */}
      <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
        <div className="p-3 bg-white rounded-xl border border-slate-200">
          <p className="text-[10px] font-bold text-slate-400 uppercase mb-1.5">Groupe sanguin</p>
          <p className="text-sm font-semibold text-slate-800">{medical?.bloodType || '—'}</p>
        </div>
        <div className="p-3 bg-white rounded-xl border border-slate-200">
          <p className="text-[10px] font-bold text-slate-400 uppercase mb-1.5 flex items-center gap-1"><Phone className="w-3 h-3" /> Contact d'urgence</p>
          <p className="text-sm font-semibold text-slate-800">{medical?.emergencyContact || '—'}</p>
          {medical?.emergencyPhone && <p className="text-xs text-slate-500 mt-0.5">{medical.emergencyPhone}</p>}
        </div>
        <div className="p-3 bg-white rounded-xl border border-slate-200">
          <p className="text-[10px] font-bold text-slate-400 uppercase mb-1.5">Allergies</p>
          <ChipList values={Array.isArray(medical?.allergies) ? medical.allergies : []} tone="red" />
        </div>
        <div className="p-3 bg-white rounded-xl border border-slate-200">
          <p className="text-[10px] font-bold text-slate-400 uppercase mb-1.5">Maladies chroniques</p>
          <ChipList values={Array.isArray(medical?.chronicConditions) ? medical.chronicConditions : []} tone="amber" />
        </div>
        <div className="p-3 bg-white rounded-xl border border-slate-200 sm:col-span-2">
          <p className="text-[10px] font-bold text-slate-400 uppercase mb-1.5">Traitements en cours</p>
          <ChipList values={Array.isArray(medical?.medications) ? medical.medications : []} />
        </div>
        <div className="p-3 bg-white rounded-xl border border-slate-200 sm:col-span-2">
          <p className="text-[10px] font-bold text-slate-400 uppercase mb-1.5">Observations</p>
          <p className="text-xs text-slate-700 whitespace-pre-line">{medical?.notes || '—'}</p>
        </div>
      </div>

      <p className="text-[10px] text-slate-400 italic">
        Ces informations serviront au suivi médical (infirmerie) et conditionnent la
        participation aux activités sportives (EPS). Un élève déclaré inapte ne sera pas
        noté en EPS.
      </p>
    </div>
  );
}
