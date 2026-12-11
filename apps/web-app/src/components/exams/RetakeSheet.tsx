/**
 * ============================================================================
 * RETAKE SHEET — Fiche de rattrapage absence/maladie (demande promoteur)
 * ============================================================================
 * Miroir de la fiche « Saisie des notes » (GradingSheet) pour le NOUVEL onglet
 * Rattrapage (web + mobile), avec les MÊMES adaptations de niveau et de piste :
 *   · Maternelle  : saisie qualitative TS / S / PS (competency codes)
 *   · Primaire    : CM (/18) + CP (/2) — CP éditable seulement si CM ≥ 10
 *   · Secondaire  : note /20 (ou /maxScore configuré)
 *   · Piste EN    : mêmes barèmes EN (First CA /20, Second CA /20, Exam /60)
 *
 * Différences vs session normale :
 *   · SEULS les élèves marqués ABSENT/SICK en session normale apparaissent
 *     (éligibilité serveur), dans leur classe ;
 *   · une cellule n'est éditable que pour les matières où l'élève était
 *     absent/malade (les autres affichent « — ») ;
 *   · VALIDATION ENSEIGNANTE DIRECTE (aucune demande de déverrouillage) :
 *     après validation la fiche se verrouille — seule l'ADMINISTRATION peut
 *     modifier (endpoint admin-update) — et la note se reporte AUTOMATIQUEMENT
 *     dans le registre des notes, les bulletins et le récapitulatif (elle est
 *     écrite dans le Grade original côté serveur).
 * ============================================================================
 */

'use client';

import { useCallback, useEffect, useMemo, useState } from 'react';
import {
  ChevronLeft, Loader2, RefreshCw, Users, AlertTriangle, CheckCircle2,
  Lock, Save, ShieldCheck, ClipboardCheck, RotateCcw,
} from 'lucide-react';
import { Button } from '@/components/ui/button';
import { institutionalExamsService } from '@/services/institutional-exams.service';
import type { GroupedEvaluation } from './GradingSheet';
import { cn } from '@/lib/utils';

// ─── Types ────────────────────────────────────────────────────────────────────

interface RetakeRow {
  studentId: string;
  studentName: string;
  matricule: string | null;
  /** Absence constatée en session NORMALE (motif d'éligibilité) */
  absenceType: 'ABSENT' | 'SICK' | string | null;
  retake: {
    score: number | null; cm: number | null; cp: number | null;
    qualitativeCode: string | null; isAbsent: boolean; absenceType: string | null;
    comment: string | null; maxScore: number | null; status: string;
    validatedAt: string | null;
  } | null;
}

interface CellValue {
  score?: number | null;
  cm?: number | null;
  cp?: number | null;
  qualitativeCode?: string | null;
  /** Marquer l'élève encore absent/malade AU RATTRAPAGE (grade original inchangé) */
  retakeAbsent?: 'ABSENT' | 'SICK' | null;
}

// ─── Constantes ───────────────────────────────────────────────────────────────

const CM_MAX = 18;
const CP_MAX = 2;
const QUALITATIVE_CODES: Array<{ code: string; label: string; labelEn: string; color: string }> = [
  { code: 'TS', label: 'TS', labelEn: 'TS', color: 'bg-emerald-600 border-emerald-600' },
  { code: 'S', label: 'S', labelEn: 'S', color: 'bg-blue-600 border-blue-600' },
  { code: 'PS', label: 'PS', labelEn: 'PS', color: 'bg-amber-500 border-amber-500' },
];

// ─── Composant principal ──────────────────────────────────────────────────────

export default function RetakeSheet({
  group,
  isMaternelle,
  isPrimaire,
  isSecondaire,
  onBack,
  language,
}: {
  group: GroupedEvaluation;
  isMaternelle: boolean;
  isPrimaire: boolean;
  isSecondaire: boolean;
  onBack: () => void;
  language?: 'FR' | 'EN';
}) {
  const isEN = language === 'EN';

  // ── Textes bilingues (miroir des libellés GradingSheet) ────────────────────
  const T = useMemo(() => ({
    title: isEN ? 'Make-up Session' : 'Rattrapage',
    back: isEN ? 'Back to classes' : 'Retour aux classes',
    refresh: isEN ? 'Refresh' : 'Actualiser',
    loading: isEN ? 'Loading make-up sheet…' : 'Chargement de la fiche de rattrapage…',
    loadError: isEN ? 'Unable to load the make-up sheet.' : 'Impossible de charger la fiche de rattrapage.',
    retry: isEN ? 'Retry' : 'Réessayer',
    pupil: isEN ? 'Pupil' : 'Élève',
    admNo: isEN ? 'Adm. No.' : 'Matricule',
    eligibility: isEN ? 'Missed (normal session)' : 'Absent(e) (session normale)',
    absent: isEN ? 'ABSENT' : 'ABSENT',
    sick: isEN ? 'SICK' : 'MALADE',
    notEligible: isEN ? '—' : '—',
    stillAbsent: isEN ? 'Missed the make-up too' : 'Encore absent(e) au rattrapage',
    save: isEN ? 'Save' : 'Enregistrer',
    saving: isEN ? 'Saving…' : 'Enregistrement…',
    saved: isEN ? 'Saved' : 'Enregistré',
    validate: isEN ? 'Validate make-up' : 'Valider le rattrapage',
    validating: isEN ? 'Validating…' : 'Validation…',
    validateConfirm: isEN
      ? 'Validate this make-up session? The marks will be written to the original grades — the register and report cards update automatically. The sheet will be LOCKED (administration only).'
      : 'Valider cette séance de rattrapage ? Les notes seront reportées dans les notes originales — le registre et les bulletins se mettent à jour automatiquement. La fiche sera VERROUILLÉE (administration seule).',
    validatedBanner: isEN
      ? 'Make-up validated & locked — marks automatically applied to the register and report cards. Only the administration can edit (admin mode).'
      : 'Rattrapage validé et verrouillé — notes automatiquement reportées dans le registre et les bulletins. Seule l\u2019administration peut modifier (mode admin).',
    adminBadge: isEN ? 'ADMIN EDIT' : 'MODIF. ADMIN',
    adminEnable: isEN ? 'Admin edit' : 'Modifier (admin)',
    adminDisable: isEN ? 'Close admin edit' : 'Quitter le mode admin',
    noRetakes: isEN
      ? 'No make-up marks recorded for this session yet.'
      : 'Aucune note de rattrapage enregistrée pour cette session.',
    eligibleCount: isEN ? 'pupil(s) concerned' : 'élève(s) concerné(s)',
    filledCount: isEN ? 'mark(s) entered' : 'note(s) saisie(s)',
    cmCol: isEN ? 'CW' : 'CM',
    cpCol: isEN ? 'PP' : 'CP',
    scaleNote: isEN ? '/mark' : '/note',
    validateHint: isEN
      ? 'No unlock request is needed: validating closes the make-up session and locks it.'
      : 'Aucune demande de déverrouillage n\u2019est nécessaire : la validation clôt la séance de rattrapage et verrouille la fiche.',
    saveFirst: isEN ? 'Save before validating' : 'Enregistrez avant de valider',
    markAbsent: isEN ? 'Absent' : 'Absent',
    markSick: isEN ? 'Sick' : 'Malade',
  }), [isEN]);

  // ── État ───────────────────────────────────────────────────────────────────
  const [sheets, setSheets] = useState<Record<string, { maxScore: number; rows: RetakeRow[] }>>({});
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState(false);
  const [saving, setSaving] = useState(false);
  const [validating, setValidating] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  // Couche d'édition locale : `${studentId}:${evalId}` → valeurs saisies
  const [edits, setEdits] = useState<Record<string, CellValue>>({});
  const [adminEdit, setAdminEdit] = useState(false);

  const evalIds = group.evaluationIds;

  // ── Chargement ─────────────────────────────────────────────────────────────
  const load = useCallback(async () => {
    if (!evalIds.length) { setSheets({}); setLoading(false); return; }
    setLoading(true); setLoadError(false);
    try {
      const data = await institutionalExamsService.getRetakeSheetsBatch(evalIds);
      const next: Record<string, { maxScore: number; rows: RetakeRow[] }> = {};
      for (const id of evalIds) {
        const s = data?.[id];
        next[id] = {
          maxScore: Number(s?.maxScore) || 20,
          rows: Array.isArray(s?.rows) ? s.rows : [],
        };
      }
      setSheets(next);
      setEdits({}); // resynchroniser la couche d'édition
    } catch (e: any) {
      console.error('[RetakeSheet] load error', e);
      setLoadError(true);
    } finally {
      setLoading(false);
    }
  }, [evalIds.join(',')]); // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => { load(); }, [load]);

  // ── Dérivés ────────────────────────────────────────────────────────────────

  /** Colonnes matières du groupe (une colonne par évaluation du groupe). */
  const subjectColumns = useMemo(() => {
    return evalIds.map((evalId) => {
      const subjectId = group.subjectByEvalId?.[evalId];
      const subject = group.subjects.find((s) => s.id === subjectId);
      return { evalId, subjectId, subjectName: subject?.name || group.evaluationTypeName || '—' };
    });
  }, [evalIds, group]);

  /** Élèves éligibles de la session (union des fiches par évaluation). */
  const students = useMemo(() => {
    const map = new Map<string, { studentId: string; studentName: string; matricule: string | null }>();
    for (const id of evalIds) {
      for (const row of sheets[id]?.rows ?? []) {
        if (!map.has(row.studentId)) {
          map.set(row.studentId, { studentId: row.studentId, studentName: row.studentName, matricule: row.matricule });
        }
      }
    }
    return Array.from(map.values()).sort((a, b) => a.studentName.localeCompare(b.studentName, 'fr'));
  }, [sheets, evalIds]);

  /** Éligibilité par (élève, évaluation) + valeur courante du rattrapage. */
  const eligibility = useMemo(() => {
    const map = new Map<string, RetakeRow>();
    for (const id of evalIds) {
      for (const row of sheets[id]?.rows ?? []) {
        map.set(`${row.studentId}:${id}`, row);
      }
    }
    return map;
  }, [sheets, evalIds]);

  /** Statut de validation par évaluation : NONE | DRAFT | VALIDATED. */
  const evalRetakeStatus = useMemo(() => {
    const out: Record<string, 'NONE' | 'DRAFT' | 'VALIDATED'> = {};
    for (const id of evalIds) {
      const rows = sheets[id]?.rows ?? [];
      const withRetake = rows.filter((r) => r.retake);
      if (!withRetake.length) { out[id] = 'NONE'; continue; }
      out[id] = withRetake.every((r) => r.retake!.status === 'VALIDATED') ? 'VALIDATED' : 'DRAFT';
    }
    return out;
  }, [sheets, evalIds]);

  const hasRetakes = evalIds.some((id) => evalRetakeStatus[id] !== 'NONE');
  const isLocked = hasRetakes && evalIds.every((id) => evalRetakeStatus[id] !== 'DRAFT');
  const canEdit = !isLocked || adminEdit;
  const dirty = Object.keys(edits).length > 0;

  const filledCells = useMemo(() => {
    let n = 0;
    for (const [key, val] of Object.entries(edits)) {
      const row = eligibility.get(key);
      if (!row) continue;
      if (val.retakeAbsent || val.score != null || val.qualitativeCode != null || (isPrimaire && (val.cm != null || val.cp != null))) n++;
    }
    if (!dirty) {
      // sans édition locale : compter les retakes serveur renseignés
      n = 0;
      for (const row of eligibility.values()) {
        if (row.retake && (row.retake.isAbsent || row.retake.score != null || row.retake.qualitativeCode != null)) n++;
      }
    }
    return n;
  }, [edits, eligibility, dirty, isPrimaire]);

  const totalEligibleCells = useMemo(() => eligibility.size, [eligibility]);

  // ── Édition d'une cellule ──────────────────────────────────────────────────
  const setCell = (studentId: string, evalId: string, patch: CellValue) => {
    const key = `${studentId}:${evalId}`;
    setEdits((prev) => ({ ...prev, [key]: { ...(prev[key] ?? {}), ...patch } }));
  };

  /** Valeur effective affichée (retake serveur recouvert par l'édition locale). */
  const cellValue = (studentId: string, evalId: string): CellValue => {
    const row = eligibility.get(`${studentId}:${evalId}`);
    const edit = edits[`${studentId}:${evalId}`];
    const base: CellValue = row?.retake
      ? {
          score: row.retake.score,
          cm: row.retake.cm,
          cp: row.retake.cp,
          qualitativeCode: row.retake.qualitativeCode,
          retakeAbsent: row.retake.isAbsent ? (row.retake.absenceType === 'SICK' ? 'SICK' : 'ABSENT') : null,
        }
      : {};
    return { ...base, ...(edit ?? {}) };
  };

  // ── Sauvegarde / validation ────────────────────────────────────────────────

  /** Construit le payload par évaluation à partir de la couche d'édition. */
  const buildPayloads = () => {
    const byEval: Record<string, any[]> = {};
    for (const [key, val] of Object.entries(edits)) {
      const [studentId, evalId] = key.split(':');
      const row = eligibility.get(key);
      if (!row) continue;
      const hasValue = val.retakeAbsent || val.score != null || val.qualitativeCode != null
        || (isPrimaire && (val.cm != null || val.cp != null));
      if (!hasValue) continue;
      const cm = val.cm ?? row.retake?.cm ?? null;
      const cp = val.cp ?? row.retake?.cp ?? null;
      const composite = isPrimaire && (cm != null || cp != null);
      const payload: any = {
        studentId,
        isAbsent: !!val.retakeAbsent,
        absenceType: val.retakeAbsent ?? null,
      };
      if (val.retakeAbsent) {
        // absent/malade au rattrapage → aucune note
        payload.score = null;
        payload.cm = null;
        payload.cp = null;
        payload.qualitativeCode = null;
      } else if (isMaternelle) {
        payload.qualitativeCode = val.qualitativeCode ?? row.retake?.qualitativeCode ?? null;
        payload.score = null;
      } else if (composite) {
        payload.cm = cm;
        payload.cp = cp;
        payload.score = (cm ?? 0) + (cp ?? 0);
      } else {
        payload.score = val.score ?? row.retake?.score ?? null;
      }
      payload.comment = '';
      (byEval[evalId] ??= []).push(payload);
    }
    return byEval;
  };

  const handleSave = async () => {
    setError(null); setMessage(null);
    const payloads = buildPayloads();
    if (!Object.keys(payloads).length) {
      setError(isEN ? 'Nothing to save yet.' : 'Rien à enregistrer pour le moment.');
      return;
    }
    setSaving(true);
    try {
      // ⭐ après validation : l'administration passe par admin-update (qui
      //    réapplique immédiatement au Grade original) ; avant : saisie DRAFT.
      if (isLocked && adminEdit) {
        await Promise.all(
          Object.entries(payloads).map(([evalId, list]) =>
            institutionalExamsService.adminUpdateRetakes(evalId, list)),
        );
      } else {
        await Promise.all(
          Object.entries(payloads).map(([evalId, list]) =>
            institutionalExamsService.saveRetakes(evalId, list)),
        );
      }
      setMessage(isEN ? 'Make-up marks saved.' : 'Notes de rattrapage enregistrées.');
      await load();
    } catch (e: any) {
      const msg = e?.response?.data?.message || e?.message || String(e);
      setError(msg);
    } finally {
      setSaving(false);
    }
  };

  const handleValidate = async () => {
    if (!window.confirm(T.validateConfirm)) return;
    setError(null); setMessage(null);
    setValidating(true);
    try {
      // 1) enregistrer les saisies en cours (silencieux)
      const payloads = buildPayloads();
      if (Object.keys(payloads).length && !isLocked) {
        await Promise.all(
          Object.entries(payloads).map(([evalId, list]) =>
            institutionalExamsService.saveRetakes(evalId, list)),
        );
      }
      // 2) valider chaque évaluation du groupe qui a des notes de rattrapage
      const targets = evalIds.filter((id) => evalRetakeStatus[id] === 'DRAFT');
      if (!targets.length) {
        setError(isEN ? 'No make-up marks to validate.' : 'Aucune note de rattrapage à valider.');
        return;
      }
      await Promise.all(targets.map((id) => institutionalExamsService.validateRetakes(id)));
      setMessage(isEN
        ? 'Make-up validated — the register and report cards have been updated automatically.'
        : 'Rattrapage validé — le registre des notes et les bulletins ont été mis à jour automatiquement.');
      await load();
    } catch (e: any) {
      const msg = e?.response?.data?.message || e?.message || String(e);
      setError(msg);
    } finally {
      setValidating(false);
    }
  };

  // ── Rendu ──────────────────────────────────────────────────────────────────

  if (loading) {
    return (
      <div className="space-y-4">
        <Button variant="ghost" size="sm" onClick={onBack}><ChevronLeft className="w-4 h-4 mr-1" />{T.back}</Button>
        <div className="flex items-center justify-center py-16">
          <Loader2 className="w-6 h-6 animate-spin text-blue-500" />
          <span className="ml-3 text-sm text-gray-500">{T.loading}</span>
        </div>
      </div>
    );
  }

  const maxScoreDefault = sheets[evalIds[0]]?.maxScore ?? 20;

  return (
    <div className="space-y-4">
      {/* Barre d'en-tête */}
      <div className="flex flex-wrap items-center justify-between gap-3 bg-white p-4 rounded-xl shadow-sm border border-gray-100">
        <div className="flex items-center gap-3 min-w-0">
          <Button variant="ghost" size="sm" onClick={onBack}>
            <ChevronLeft className="w-4 h-4 mr-1" />{T.back}
          </Button>
          <span className="text-gray-300">/</span>
          <div className="w-9 h-9 rounded-xl bg-violet-600 text-white flex items-center justify-center font-bold text-sm flex-shrink-0">
            <RotateCcw className="w-4 h-4" />
          </div>
          <div className="min-w-0">
            <h2 className="text-base font-bold text-navy-900 truncate">
              {T.title} — {group.evaluationTypeCode ? `[${group.evaluationTypeCode}] ` : ''}{group.evaluationTypeName}
            </h2>
            <p className="text-xs text-gray-500 truncate">
              {group.className} · {group.periodName} · {students.length} {T.eligibleCount}
            </p>
          </div>
        </div>
        <div className="flex items-center gap-2 flex-wrap">
          <Button variant="ghost" size="sm" onClick={load} disabled={loading}>
            <RefreshCw className="w-4 h-4 mr-1" />{T.refresh}
          </Button>
          {isLocked && (
            <Button
              variant={adminEdit ? 'default' : 'outline'}
              size="sm"
              onClick={() => setAdminEdit((v) => !v)}
              className={adminEdit ? 'bg-violet-600 hover:bg-violet-700' : ''}
            >
              <ShieldCheck className="w-4 h-4 mr-1" />
              {adminEdit ? T.adminDisable : T.adminEnable}
            </Button>
          )}
          <Button variant="outline" size="sm" onClick={handleSave} disabled={saving || (!canEdit && !adminEdit)}>
            {saving ? <Loader2 className="w-4 h-4 mr-1 animate-spin" /> : <Save className="w-4 h-4 mr-1" />}
            {saving ? T.saving : T.save}
          </Button>
          {!isLocked && (
            <Button size="sm" onClick={handleValidate} disabled={validating || !hasRetakes}
              className="bg-violet-600 hover:bg-violet-700">
              {validating ? <Loader2 className="w-4 h-4 mr-1 animate-spin" /> : <ClipboardCheck className="w-4 h-4 mr-1" />}
              {validating ? T.validating : T.validate}
            </Button>
          )}
        </div>
      </div>

      {/* Statistiques + statut */}
      <div className="grid grid-cols-2 md:grid-cols-4 gap-3">
        <div className="bg-white rounded-xl border border-gray-200 p-3">
          <p className="text-[10px] font-semibold uppercase tracking-wide text-gray-400">{T.eligibility}</p>
          <p className="text-lg font-bold text-navy-900 flex items-center gap-1">
            <Users className="w-4 h-4 text-violet-600" />{students.length}
          </p>
        </div>
        <div className="bg-white rounded-xl border border-gray-200 p-3">
          <p className="text-[10px] font-semibold uppercase tracking-wide text-gray-400">{T.filledCount}</p>
          <p className="text-lg font-bold text-navy-900">{filledCells}<span className="text-xs text-gray-400"> / {totalEligibleCells}</span></p>
        </div>
        <div className="bg-white rounded-xl border border-gray-200 p-3">
          <p className="text-[10px] font-semibold uppercase tracking-wide text-gray-400">{isEN ? 'Session status' : 'Statut séance'}</p>
          <p className="text-sm font-bold flex items-center gap-1 mt-1">
            {isLocked
              ? <><Lock className="w-4 h-4 text-red-500" /><span className="text-red-600">{isEN ? 'Validated & locked' : 'Validée & verrouillée'}</span></>
              : <><CheckCircle2 className="w-4 h-4 text-amber-500" /><span className="text-amber-600">{hasRetakes ? (isEN ? 'In progress' : 'En cours') : (isEN ? 'Not started' : 'Non commencée')}</span></>}
          </p>
        </div>
        <div className="bg-white rounded-xl border border-gray-200 p-3">
          <p className="text-[10px] font-semibold uppercase tracking-wide text-gray-400">{isEN ? 'Scale' : 'Barème'}</p>
          <p className="text-sm font-bold text-navy-900 mt-1">
            {isMaternelle ? 'TS / S / PS' : isPrimaire ? `CM /${CM_MAX} + CP /${CP_MAX}` : `/ ${maxScoreDefault}`}
          </p>
        </div>
      </div>

      {/* Messages */}
      {message && (
        <div className="flex items-center gap-2 px-4 py-3 rounded-xl bg-emerald-50 border border-emerald-200 text-emerald-800 text-sm">
          <CheckCircle2 className="w-4 h-4 flex-shrink-0" />{message}
        </div>
      )}
      {error && (
        <div className="flex items-start gap-2 px-4 py-3 rounded-xl bg-red-50 border border-red-200 text-red-800 text-sm">
          <AlertTriangle className="w-4 h-4 flex-shrink-0 mt-0.5" />
          <span className="min-w-0 break-words">{error}</span>
        </div>
      )}
      {isLocked && (
        <div className="flex items-start gap-2 px-4 py-3 rounded-xl bg-amber-50 border border-amber-200 text-amber-900 text-sm">
          <Lock className="w-4 h-4 flex-shrink-0 mt-0.5" />
          <span>{T.validatedBanner}</span>
          {adminEdit && <span className={cn('ml-2 text-[10px] font-bold px-2 py-0.5 rounded-full bg-violet-600 text-white uppercase tracking-wide', '')}>{T.adminBadge}</span>}
        </div>
      )}
      {!isLocked && (
        <div className="flex items-start gap-2 px-4 py-3 rounded-xl bg-blue-50 border border-blue-100 text-blue-800 text-xs">
          <ClipboardCheck className="w-4 h-4 flex-shrink-0 mt-0.5" />
          <span>{T.validateHint}</span>
        </div>
      )}

      {/* Tableau des rattrapages */}
      {loadError ? (
        <div className="bg-white rounded-xl border border-red-200 p-8 text-center">
          <AlertTriangle className="w-10 h-10 text-red-300 mx-auto mb-2" />
          <p className="text-gray-700 text-sm mb-3">{T.loadError}</p>
          <Button size="sm" variant="outline" onClick={load}>{T.retry}</Button>
        </div>
      ) : students.length === 0 ? (
        <div className="bg-white rounded-xl border border-gray-200 shadow-sm p-10 text-center">
          <Users className="w-12 h-12 text-gray-300 mx-auto mb-3" />
          <p className="text-gray-600 font-medium mb-1">
            {isEN ? 'No pupil concerned' : 'Aucun élève concerné'}
          </p>
          <p className="text-sm text-gray-400">
            {isEN
              ? 'No pupil was marked ABSENT or SICK in the normal session for this assessment.'
              : 'Aucun élève n\u2019a été marqué ABSENT ou MALADE en session normale pour cette évaluation.'}
          </p>
        </div>
      ) : (
        <div className="bg-white rounded-xl border border-gray-200 shadow-sm overflow-hidden">
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead>
                <tr className="bg-gray-50 border-b border-gray-200">
                  <th className="px-4 py-3 text-left text-[11px] font-semibold uppercase tracking-wide text-gray-500 min-w-[220px]">
                    {T.pupil}
                  </th>
                  <th className="px-3 py-3 text-left text-[11px] font-semibold uppercase tracking-wide text-gray-500">
                    {T.admNo}
                  </th>
                  {subjectColumns.map((col) => (
                    <th key={col.evalId} className="px-3 py-3 text-center text-[11px] font-semibold uppercase tracking-wide text-gray-500 min-w-[180px]">
                      {col.subjectName}
                      <span className="block text-[10px] normal-case font-normal text-gray-400">
                        {isMaternelle ? 'TS / S / PS' : isPrimaire ? `${T.cmCol} /${CM_MAX} · ${T.cpCol} /${CP_MAX}` : `/ ${sheets[col.evalId]?.maxScore ?? maxScoreDefault}`}
                      </span>
                    </th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {students.map((stu) => (
                  <tr key={stu.studentId} className="border-b border-gray-100 last:border-0 hover:bg-gray-50/50">
                    <td className="px-4 py-3">
                      <p className="font-semibold text-navy-900">{stu.studentName}</p>
                    </td>
                    <td className="px-3 py-3 text-xs text-gray-500">{stu.matricule || '—'}</td>
                    {subjectColumns.map((col) => {
                      const row = eligibility.get(`${stu.studentId}:${col.evalId}`);
                      if (!row) {
                        return (
                          <td key={col.evalId} className="px-3 py-3 text-center text-gray-300">—</td>
                        );
                      }
                      const val = cellValue(stu.studentId, col.evalId);
                      const editable = canEdit;
                      const disabled = !editable || !!val.retakeAbsent;
                      return (
                        <td key={col.evalId} className="px-3 py-3">
                          <div className="flex flex-col items-center gap-1.5">
                            {/* Absence d'origine (motif d'éligibilité) */}
                            <span className={cn(
                              'text-[9px] font-bold uppercase tracking-wide px-1.5 py-0.5 rounded-full',
                              row.absenceType === 'SICK' ? 'bg-violet-100 text-violet-700' : 'bg-red-100 text-red-600',
                            )}>
                              {row.absenceType === 'SICK' ? T.sick : T.absent}
                            </span>
                            {/* Encore absent/malade au rattrapage */}
                            {val.retakeAbsent ? (
                              <span className={cn(
                                'text-[10px] font-bold uppercase px-2 py-1 rounded-full',
                                val.retakeAbsent === 'SICK' ? 'bg-violet-600 text-white' : 'bg-red-600 text-white',
                              )}>
                                {val.retakeAbsent === 'SICK' ? T.markSick : T.markAbsent}
                              </span>
                            ) : isMaternelle ? (
                              /* ── Maternelle : TS / S / PS ── */
                              <div className="flex items-center gap-1">
                                {QUALITATIVE_CODES.map((q) => {
                                  const active = (val.qualitativeCode ?? null) === q.code;
                                  return (
                                    <button
                                      key={q.code}
                                      type="button"
                                      disabled={disabled}
                                      onClick={() => setCell(stu.studentId, col.evalId, { qualitativeCode: q.code, retakeAbsent: null })}
                                      className={cn(
                                        'w-9 h-8 rounded-lg border text-xs font-bold transition-colors',
                                        active ? `${q.color} text-white` : 'border-gray-300 text-gray-600 hover:border-violet-400 hover:bg-violet-50',
                                        disabled && 'opacity-40 cursor-not-allowed',
                                      )}
                                    >
                                      {isEN ? q.labelEn : q.label}
                                    </button>
                                  );
                                })}
                              </div>
                            ) : isPrimaire ? (
                              /* ── Primaire : CM /18 + CP /2 ── */
                              <div className="flex items-center gap-1.5">
                                <input
                                  type="number" inputMode="decimal" min={0} max={CM_MAX} step={0.25}
                                  disabled={disabled}
                                  value={val.cm ?? ''}
                                  onChange={(e) => {
                                    const raw = e.target.value === '' ? null : Math.min(CM_MAX, Math.max(0, Number(e.target.value)));
                                    setCell(stu.studentId, col.evalId, { cm: raw, retakeAbsent: null });
                                  }}
                                  placeholder={`${T.cmCol}`}
                                  className="w-16 h-8 text-center border border-gray-300 rounded-lg focus:outline-none focus:ring-2 focus:ring-violet-400 disabled:bg-gray-100 disabled:opacity-50"
                                />
                                <input
                                  type="number" inputMode="decimal" min={0} max={CP_MAX} step={0.25}
                                  disabled={disabled || !((val.cm ?? 0) >= 10)}
                                  value={val.cp ?? ''}
                                  onChange={(e) => {
                                    const raw = e.target.value === '' ? null : Math.min(CP_MAX, Math.max(0, Number(e.target.value)));
                                    setCell(stu.studentId, col.evalId, { cp: raw, retakeAbsent: null });
                                  }}
                                  placeholder={`${T.cpCol}`}
                                  title={(val.cm ?? 0) >= 10 ? undefined : (isEN ? 'PP editable only if CW ≥ 10' : 'CP éditable seulement si CM ≥ 10')}
                                  className="w-12 h-8 text-center border border-gray-300 rounded-lg focus:outline-none focus:ring-2 focus:ring-violet-400 disabled:bg-gray-100 disabled:opacity-50"
                                />
                              </div>
                            ) : (
                              /* ── Secondaire / Piste EN : note /maxScore ── */
                              <div className="flex items-center gap-1">
                                <input
                                  type="number" inputMode="decimal" min={0}
                                  max={sheets[col.evalId]?.maxScore ?? maxScoreDefault}
                                  step={0.25}
                                  disabled={disabled}
                                  value={val.score ?? ''}
                                  onChange={(e) => {
                                    const max = sheets[col.evalId]?.maxScore ?? maxScoreDefault;
                                    const raw = e.target.value === '' ? null : Math.min(max, Math.max(0, Number(e.target.value)));
                                    setCell(stu.studentId, col.evalId, { score: raw, retakeAbsent: null });
                                  }}
                                  className="w-16 h-8 text-center border border-gray-300 rounded-lg focus:outline-none focus:ring-2 focus:ring-violet-400 disabled:bg-gray-100 disabled:opacity-50"
                                />
                                <span className="text-xs text-gray-400">/{sheets[col.evalId]?.maxScore ?? maxScoreDefault}</span>
                              </div>
                            )}
                            {/* Mini boutons A / M — élève encore absent/malade au rattrapage */}
                            <div className="flex items-center gap-1">
                              <button
                                type="button"
                                disabled={!editable}
                                onClick={() => setCell(stu.studentId, col.evalId, { retakeAbsent: val.retakeAbsent === 'ABSENT' ? null : 'ABSENT' })}
                                className={cn(
                                  'w-7 h-6 rounded-md text-[10px] font-bold border transition-colors',
                                  val.retakeAbsent === 'ABSENT' ? 'bg-red-600 border-red-600 text-white' : 'border-red-200 text-red-600 hover:bg-red-50',
                                  !editable && 'opacity-40 cursor-not-allowed',
                                )}
                                title={T.markAbsent}
                              >A</button>
                              <button
                                type="button"
                                disabled={!editable}
                                onClick={() => setCell(stu.studentId, col.evalId, { retakeAbsent: val.retakeAbsent === 'SICK' ? null : 'SICK' })}
                                className={cn(
                                  'w-7 h-6 rounded-md text-[10px] font-bold border transition-colors',
                                  val.retakeAbsent === 'SICK' ? 'bg-violet-600 border-violet-600 text-white' : 'border-violet-200 text-violet-600 hover:bg-violet-50',
                                  !editable && 'opacity-40 cursor-not-allowed',
                                )}
                                title={T.markSick}
                              >M</button>
                            </div>
                          </div>
                        </td>
                      );
                    })}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          {dirty && !isLocked && (
            <div className="px-4 py-2.5 bg-blue-50 border-t border-blue-100 text-xs text-blue-800 flex items-center justify-between">
              <span>{isEN ? 'Unsaved changes — click Save, then Validate.' : 'Modifications non enregistrées — cliquez sur Enregistrer, puis Valider.'}</span>
              <Button size="sm" variant="outline" onClick={handleSave} disabled={saving}>
                {saving ? <Loader2 className="w-3 h-3 mr-1 animate-spin" /> : <Save className="w-3 h-3 mr-1" />}
                {T.save}
              </Button>
            </div>
          )}
        </div>
      )}
    </div>
  );
}
