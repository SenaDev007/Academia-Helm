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
 * ⭐ 2026-12-11 — TABLEAU STRICTEMENT IDENTIQUE à la Saisie des notes
 *    (demande promoteur : « les mêmes tableaux, la même structure, le même
 *    design, jusqu'aux badges malades ») :
 *   · mêmes bordures slate + en-têtes (bg-slate-100 / bg-slate-50, th
 *     uppercase), wrapper border-2 border-slate-800 ;
 *   · colonne PRÉSENCE identique : boutons [P][A][M][D] — P = présent au
 *     rattrapage, A = encore absent, M = encore malade, D = modale
 *     « Détailler la présence par matière » (PresenceModal de la GradingSheet,
 *     réutilisée telle quelle) ;
 *   · « MALADE »/« ABSENT » écrit sur TOUTE la ligne (cellules verrouillées,
 *     teinte violette/rouge — exactement comme la saisie) ;
 *   · cellules identiques : TS/S/PS · CM/CP/Total · note /max (mêmes classes,
 *     mêmes seuils de couleur rose/émeraude) ;
 *   · teintes de ligne identiques (violet si malade partout, rouge si absent,
 *     ambre si rien de saisi) ;
 *   · crayon « Corriger la fiche élève » à côté du nom (StudentNameCell +
 *     StudentNameEditModal de la GradingSheet, réutilisés tels quels) ;
 *   · légende identique au bas du tableau.
 *
 * Différences vs session normale (métier, inchangé) :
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

import { Fragment, useCallback, useEffect, useMemo, useState } from 'react';
import {
  ChevronLeft, Loader2, RefreshCw, Users, AlertTriangle, CheckCircle2,
  Lock, Save, ShieldCheck, ClipboardCheck, RotateCcw,
} from 'lucide-react';
import { Button } from '@/components/ui/button';
import { ModuleContainer } from '@/components/modules/blueprint';
import { institutionalExamsService } from '@/services/institutional-exams.service';
import {
  PresenceModal, StudentNameCell, StudentNameEditModal, getSubjectOrderIndex,
} from './GradingSheet';
import type { GroupedEvaluation, GradeRow } from './GradingSheet';
// ⭐ 2026-12-29 — SANTÉ & SPORT : détection EPS + aptitude sportive (défensif —
//    les élèves inaptes en EPS sont déjà exclus côté serveur).
import { isEpsSubject, isSportInapte } from '@/lib/eps';
import { cn } from '@/lib/utils';

// ─── Types ────────────────────────────────────────────────────────────────────

interface RetakeRow {
  studentId: string;
  studentName: string;
  matricule: string | null;
  /** ⭐ 2026-12-29 — SANTÉ & SPORT : aptitude sportive ('APTE'|'INAPTE'|null). */
  sportAptitude?: string | null;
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

// ─── Composant principal ──────────────────────────────────────────────────────

export default function RetakeSheet({
  group,
  isMaternelle,
  isPrimaire,
  isSecondaire,
  // ⭐ 2026-12-11 — onglets du module Examens VISIBLES dans la fiche de
  //    rattrapage (miroir de la GradingSheet, qui reçoit la même prop) :
  //    plus besoin de « Retour aux classes » pour retrouver les onglets.
  scopedSubModules,
  onBack,
  language,
}: {
  group: GroupedEvaluation;
  isMaternelle: boolean;
  isPrimaire: boolean;
  isSecondaire: boolean;
  /** Onglets du module Examens (liste filtrée par niveau) — affichés en tête
   *  de fiche via ModuleContainer, exactement comme la GradingSheet. */
  scopedSubModules?: any;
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
    sessionSick: isEN ? 'SICK (session)' : 'MALADE (session)',
    sessionAbsent: isEN ? 'ABSENT (session)' : 'ABSENT (session)',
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
    // ⭐ 2026-12-11 — libellés de la colonne Présence (miroir GradingSheet)
    present: isEN ? 'Present (all subjects)' : 'Présent (toutes matières)',
    allAbsent: isEN ? 'Absent (all subjects)' : 'Absent (toutes matières)',
    allSick: isEN ? 'Sick (all subjects)' : 'Malade (toutes matières)',
    detailPresence: isEN ? 'Detail attendance by subject' : 'Détailler la présence par matière',
    mixed: isEN ? 'Mixed attendance' : 'Présence mixte',
    managedByPresence: isEN
      ? 'Sick — managed via the Presence column'
      : 'Malade — géré via la colonne Présence',
    managedByPresenceAbsent: isEN
      ? 'Absent — managed via the Presence column'
      : 'Absent — géré via la colonne Présence',
    cpTooltip: isEN ? 'PP available only if CW ≥ 10' : 'CP disponible uniquement si CM ≥ 10',
    legendTitle: isEN
      ? 'Legend — Make-up session'
      : isMaternelle
        ? 'Légende — Rattrapage (Évaluation qualitative)'
        : isSecondaire
          ? 'Légende — Rattrapage (Évaluation quantitative — Secondaire)'
          : 'Légende — Rattrapage (Évaluation quantitative — Primaire)',
    unsaved: isEN ? 'Unsaved changes — click Save, then Validate.' : 'Modifications non enregistrées — cliquez sur Enregistrer, puis Valider.',
  }), [isEN, isMaternelle, isPrimaire, isSecondaire]);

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
  // ⭐ 2026-12-11 — modales partagées avec la Saisie des notes (miroir exact) :
  //    D présence par matière + crayon « Corriger la fiche élève ».
  const [presenceStudentId, setPresenceStudentId] = useState<string | null>(null);
  const [nameEditStudentId, setNameEditStudentId] = useState<string | null>(null);
  // Nom corrigé via le modal (affichage immédiat — le serveur est à jour).
  const [nameOverrides, setNameOverrides] = useState<Record<string, string>>({});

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

  /** Colonnes matières du groupe (une colonne par évaluation du groupe) —
   *  ⭐ TRI IDENTIQUE à la Saisie des notes (getSubjectOrderIndex) : au
   *  primaire la Dictée vient d'abord, puis Production d'écrits, Lecture,
   *  Mathématiques… (même gabarit pédagogique demandé par le promoteur). */
  const subjectColumns = useMemo(() => {
    return evalIds.map((evalId) => {
      const subjectId = group.subjectByEvalId?.[evalId];
      const subject = group.subjects.find((s) => s.id === subjectId);
      const subjectName = subject?.name || group.evaluationTypeName || '—';
      return {
        evalId,
        subjectId,
        subjectName,
        // ⭐ 2026-12-29 — SANTÉ & SPORT : la colonne est-elle une EPS ?
        isEps: isEpsSubject({ name: subjectName }),
      };
    }).sort((a, b) =>
      getSubjectOrderIndex(a.subjectName, isMaternelle, isPrimaire) -
      getSubjectOrderIndex(b.subjectName, isMaternelle, isPrimaire),
    );
  }, [evalIds, group, isMaternelle, isPrimaire]);

  /** ⭐ 2026-12-29 — SANTÉ & SPORT : clés « studentId:evalId » des cellules EPS
   *  d'élèves INAPTES — badge rouge, saisie verrouillée (défensif). */
  const epsInapteKeys = useMemo(() => {
    const set = new Set<string>();
    for (const col of subjectColumns) {
      if (!col.isEps) continue;
      for (const id of evalIds) {
        if (id !== col.evalId) continue;
        for (const row of sheets[id]?.rows ?? []) {
          if (isSportInapte(row.sportAptitude)) set.add(`${row.studentId}:${col.evalId}`);
        }
      }
    }
    return set;
  }, [subjectColumns, evalIds, sheets]);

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
    return Array.from(map.values())
      // ⭐ nom corrigé via le modal « Corriger la fiche » (miroir GradingSheet :
      //    mise à jour immédiate + re-tri alphabétique).
      .map((s) => ({ ...s, studentName: nameOverrides[s.studentId] ?? s.studentName }))
      .sort((a, b) => a.studentName.localeCompare(b.studentName, 'fr'));
  }, [sheets, evalIds, nameOverrides]);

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

  /** Colonnes où l'élève est éligible (= matières qu'il doit rattraper). */
  const eligibleCols = useCallback((studentId: string) =>
    subjectColumns.filter((col) => eligibility.has(`${studentId}:${col.evalId}`)),
  [subjectColumns, eligibility]);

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
    // ⭐ 2026-12-29 — SANTÉ & SPORT (défensif) : cellule EPS d'un élève
    //    INAPTE → aucune saisie possible.
    if (epsInapteKeys.has(`${studentId}:${evalId}`)) return;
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

  /** ⭐ Colonne Présence — P/A/M appliqués à TOUTES les matières éligibles de
   *     l'élève (miroir exact des boutons P/A/M de la GradingSheet, qui
   *     s'appliquent à toutes les matières). kind=null → présent (la saisie
   *     se réaffiche) ; ABSENT/SICK → « MALADE »/« ABSENT » sur toute la ligne,
   *     saisie vidée (comme la GradingSheet). */
  const setRetakeAll = (studentId: string, kind: 'ABSENT' | 'SICK' | null) => {
    for (const col of eligibleCols(studentId)) {
      setCell(studentId, col.evalId, kind
        ? { retakeAbsent: kind, score: null, cm: null, cp: null, qualitativeCode: null }
        : { retakeAbsent: null });
    }
  };

  /** ⭐ Ligne pseudo-GradeRow pour les modales partagées (Présence / fiche
   *     élève) — dérivée EN DIRECT de l'état (la modale reflète chaque clic,
   *     comme dans la GradingSheet). */
  const buildPseudoGradeRow = (studentId: string): GradeRow | null => {
    const stu = students.find((s) => s.studentId === studentId);
    if (!stu) return null;
    const scores: GradeRow['scores'] = {};
    for (const col of eligibleCols(studentId)) {
      const val = cellValue(studentId, col.evalId);
      scores[col.evalId] = {
        score: val.score ?? null,
        cm: val.cm ?? null,
        cp: val.cp ?? null,
        qualitativeCode: val.qualitativeCode ?? null,
        isAbsent: !!val.retakeAbsent,
        absenceType: val.retakeAbsent ?? null,
        comment: '',
      };
    }
    return {
      studentId,
      studentName: stu.studentName,
      matricule: stu.matricule ?? undefined,
      scores,
      status: 'DRAFT',
    };
  };

  // ── Sauvegarde / validation ────────────────────────────────────────────────

  /** Construit le payload par évaluation à partir de la couche d'édition. */
  const buildPayloads = () => {
    const byEval: Record<string, any[]> = {};
    for (const [key, val] of Object.entries(edits)) {
      const [studentId, evalId] = key.split(':');
      const row = eligibility.get(key);
      if (!row) continue;
      // ⭐ 2026-12-29 — SANTÉ & SPORT (défensif) : les élèves INAPTES en EPS
      //    sont exclus du payload (le serveur les exclut déjà).
      if (epsInapteKeys.has(key)) continue;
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

  // ⭐ Onglets du module Examens au-dessus de la fiche (miroir exact de la
  //    GradingSheet et de ses étapes 1/2) : visibles pendant le chargement ET
  //    dans la fiche — plus besoin de « Retour aux classes » pour les retrouver.
  const tabBar = scopedSubModules && scopedSubModules.length > 0
    ? { modules: scopedSubModules, activeModuleId: 'retakes' }
    : undefined;

  if (loading) {
    return (
      <ModuleContainer
        subModules={tabBar}
        content={{
          layout: 'full',
          children: (
            <div className="flex items-center justify-center py-16">
              <Loader2 className="w-6 h-6 animate-spin text-blue-500" />
              <span className="ml-3 text-sm text-gray-500">{T.loading}</span>
            </div>
          ),
        }}
      />
    );
  }

  const maxScoreDefault = sheets[evalIds[0]]?.maxScore ?? 20;

  return (
    <ModuleContainer
      subModules={tabBar}
      content={{
        layout: 'full',
        children: (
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
              title={isEN
                ? (hasRetakes ? 'Report retake marks into the register and lock the sheet' : 'Nothing to validate — enter at least one retake mark first')
                : (hasRetakes ? 'Reporter les notes de rattrapage dans le registre et verrouiller la fiche' : 'Rien à valider — saisissez d\u2019abord au moins une note de rattrapage')}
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

      {/* ⭐ Tableau des rattrapages — MIROIR EXACT de la Saisie des notes */}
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
        <div className="bg-white border-2 border-slate-800 rounded-xl overflow-x-auto">
          <table className="w-full border-collapse text-xs">
            <thead>
              {/* En-têtes — exactement ceux de la GradingSheet : N° | Nom et
                  prénom | Présence | matières (TS/S/PS · CM/CP/Total · note /max) */}
              <tr className="bg-slate-100">
                <th rowSpan={2} className="border border-slate-300 px-2 py-2 font-bold text-slate-700 uppercase w-12">N°</th>
                <th rowSpan={2} className="border border-slate-300 px-2 py-2 font-bold text-slate-700 uppercase" style={{ minWidth: '180px' }}>Nom et prénom</th>
                <th rowSpan={2} className="border border-slate-300 px-2 py-2 font-bold text-slate-700 uppercase w-20">Présence</th>
                {isPrimaire ? (
                  subjectColumns.map((col) => (
                    <th key={col.evalId} colSpan={3} className="border border-slate-300 px-2 py-2 font-bold text-slate-700 uppercase text-center min-w-[180px]">
                      {col.subjectName}
                    </th>
                  ))
                ) : isMaternelle ? (
                  subjectColumns.map((col) => (
                    <th key={col.evalId} rowSpan={2} className="border border-slate-300 px-2 py-2 font-bold text-slate-700 uppercase text-center min-w-[100px]">
                      {col.subjectName}
                      <div className="text-[9px] text-slate-400 font-normal">TS / S / PS</div>
                    </th>
                  ))
                ) : (
                  <th colSpan={subjectColumns.length} className="border border-slate-300 px-2 py-2 font-bold text-slate-700 uppercase text-center bg-blue-50">
                    {isEN ? 'Marks obtained' : 'Notes obtenues'}
                  </th>
                )}
              </tr>
              {isPrimaire && (
                <tr className="bg-slate-50">
                  {subjectColumns.map((col) => (
                    <Fragment key={col.evalId}>
                      <th className="border border-slate-300 px-2 py-1 font-bold text-slate-600 text-[10px]">{T.cmCol} /{CM_MAX}</th>
                      <th className="border border-slate-300 px-2 py-1 font-bold text-slate-600 text-[10px]">{T.cpCol} /{CP_MAX}</th>
                      <th className="border border-slate-300 px-2 py-1 font-bold text-slate-600 text-[10px]">Total</th>
                    </Fragment>
                  ))}
                </tr>
              )}
              {!isPrimaire && !isMaternelle && (
                <tr className="bg-slate-50">
                  {subjectColumns.map((col) => (
                    <th key={col.evalId} className="border border-slate-300 px-2 py-1 font-bold text-slate-600 text-[11px] text-center min-w-[90px]">
                      {col.subjectName}
                      <div className="text-[9px] text-slate-400 font-normal">/{sheets[col.evalId]?.maxScore ?? maxScoreDefault}</div>
                    </th>
                  ))}
                </tr>
              )}
            </thead>
            <tbody>
              {students.map((stu, idx) => {
                const cols = eligibleCols(stu.studentId);
                const values = cols.map((col) => ({
                  col,
                  row: eligibility.get(`${stu.studentId}:${col.evalId}`),
                  val: cellValue(stu.studentId, col.evalId),
                }));
                // ⭐ Statut de présence AU rattrapage — même logique que la
                //    GradingSheet (P/A/M + D, teintes de ligne).
                const allPresent = values.every(({ val }) => !val.retakeAbsent);
                const allAbsent = values.length > 0 && values.every(({ val }) => !!val.retakeAbsent);
                const allSick = values.length > 0 && values.every(({ val }) => val.retakeAbsent === 'SICK');
                const isMixed = !allPresent && !allAbsent && !allSick;
                const hasAnyValue = values.some(({ val }) =>
                  !!val.retakeAbsent || val.score != null || val.qualitativeCode != null
                  || (isPrimaire && (val.cm != null || val.cp != null)));
                // Motif d'éligibilité (session normale) — badge sous le nom.
                const originRow = values.find(({ row }) => !!row)?.row;
                const originSick = originRow?.absenceType === 'SICK';
                return (
                  <tr
                    key={stu.studentId}
                    className={cn(
                      'hover:bg-slate-50 transition-colors',
                      idx % 2 === 1 && 'bg-slate-50/50',
                      !hasAnyValue && 'bg-amber-50/30',
                      allSick ? 'bg-violet-50/40' : anyAbsentOf(values) && 'bg-red-50/30',
                    )}
                  >
                    <td className="border border-slate-300 px-2 py-1 text-center font-semibold text-slate-600">{idx + 1}</td>
                    <td className="border border-slate-300 px-2 py-1 font-medium text-slate-900 whitespace-nowrap">
                      <StudentNameCell row={buildPseudoGradeRow(stu.studentId)!} isEN={isEN} onEdit={(r) => setNameEditStudentId(r.studentId)} />
                      {/* Motif d'éligibilité + matricule (info rattrapage,
                          discrète sous le nom — le tableau reste identique) */}
                      <div className="mt-0.5 flex items-center gap-1.5">
                        {originRow && (
                          <span className={cn(
                            'text-[9px] font-bold uppercase tracking-wide px-1.5 py-0.5 rounded-full',
                            originSick ? 'bg-violet-100 text-violet-700' : 'bg-red-100 text-red-600',
                          )}>
                            {originSick ? T.sessionSick : T.sessionAbsent}
                          </span>
                        )}
                        {stu.matricule && <span className="text-[9px] text-slate-400">{stu.matricule}</span>}
                      </div>
                    </td>
                    {/* Colonne Présence — identique à la Saisie des notes :
                        P (présent) · A (encore absent) · M (encore malade) ·
                        D = détail par matière (libellé visible, FIX 2026-12-14) */}
                    <td className="border border-slate-300 px-1 py-1 text-center">
                      <div className="flex gap-0.5 justify-center items-center">
                        <button
                          type="button"
                          disabled={!canEdit}
                          onClick={() => setRetakeAll(stu.studentId, null)}
                          title={T.present}
                          className={cn(
                            'px-2 py-1 rounded text-xs font-bold transition',
                            allPresent ? 'bg-emerald-600 text-white' : 'bg-gray-100 text-gray-600 hover:bg-emerald-100',
                            !canEdit && 'opacity-40 cursor-not-allowed',
                          )}
                        >P</button>
                        <button
                          type="button"
                          disabled={!canEdit}
                          onClick={() => setRetakeAll(stu.studentId, 'ABSENT')}
                          title={T.allAbsent}
                          className={cn(
                            'px-2 py-1 rounded text-xs font-bold transition',
                            allAbsent ? 'bg-red-600 text-white' : 'bg-gray-100 text-gray-600 hover:bg-red-100',
                            !canEdit && 'opacity-40 cursor-not-allowed',
                          )}
                        >A</button>
                        <button
                          type="button"
                          disabled={!canEdit}
                          onClick={() => setRetakeAll(stu.studentId, 'SICK')}
                          title={T.allSick}
                          className={cn(
                            'px-2 py-1 rounded text-xs font-bold transition',
                            allSick ? 'bg-violet-600 text-white' : 'bg-gray-100 text-gray-600 hover:bg-violet-100',
                            !canEdit && 'opacity-40 cursor-not-allowed',
                          )}
                        >M</button>
                        <button
                          type="button"
                          disabled={!canEdit}
                          onClick={() => setPresenceStudentId(stu.studentId)}
                          title={`${T.detailPresence} (D)`}
                          className={cn(
                            'px-2 py-1 rounded text-xs font-bold transition',
                            isMixed ? 'bg-amber-500 text-white' : 'bg-slate-200 text-slate-800 hover:bg-amber-100',
                            !canEdit && 'opacity-40 cursor-not-allowed',
                          )}
                        >D</button>
                        {isMixed && (
                          <span className="text-[9px] font-bold text-amber-600 ml-0.5" title={T.mixed}>⚠</span>
                        )}
                      </div>
                    </td>
                    {/* Matières — cellules identiques à la Saisie des notes */}
                    {subjectColumns.map((col) => {
                      const row = eligibility.get(`${stu.studentId}:${col.evalId}`);
                      if (!row) {
                        // Non éligible — même rendu « — » que la GradingSheet ;
                        // au primaire, 3 cellules (CM/CP/Total) pour l'alignement.
                        if (isPrimaire) {
                          return (
                            <Fragment key={col.evalId}>
                              <td className="border border-slate-300 px-2 py-1 text-center text-slate-300">—</td>
                              <td className="border border-slate-300 px-2 py-1 text-center text-slate-300">—</td>
                              <td className="border border-slate-300 px-2 py-1 text-center text-slate-300">—</td>
                            </Fragment>
                          );
                        }
                        return (
                          <td key={col.evalId} className="border border-slate-300 px-2 py-1 text-center text-slate-300">—</td>
                        );
                      }
                      const val = cellValue(stu.studentId, col.evalId);
                      const editable = canEdit;
                      const isSickCell = val.retakeAbsent === 'SICK';
                      const absenceText = isSickCell ? (isEN ? 'SICK' : 'MALADE') : 'ABSENT';
                      const absenceTitle = isSickCell ? T.managedByPresence : T.managedByPresenceAbsent;
                      // ⭐ 2026-12-29 — SANTÉ & SPORT (défensif) : élève INAPTE sur
                      //    une évaluation EPS → badge « INAPTE » rouge, saisie
                      //    verrouillée (tous formats de tableau).
                      if (col.isEps && isSportInapte(row.sportAptitude)) {
                        const inapteBadge = (
                          <span
                            className="inline-flex px-1.5 py-0.5 rounded text-[10px] font-bold uppercase tracking-wide bg-red-50 text-red-600 border border-red-200"
                            title="Élève déclaré INAPTE en EPS — non noté, EPS exclue de sa moyenne générale"
                          >
                            INAPTE
                          </span>
                        );
                        if (isPrimaire) {
                          return (
                            <Fragment key={col.evalId}>
                              <td className="border border-slate-300 p-0 text-center py-1.5 bg-red-50/40">{inapteBadge}</td>
                              <td className="border border-slate-300 px-2 py-1 text-center text-slate-300 bg-red-50/40">—</td>
                              <td className="border border-slate-300 px-2 py-1 text-center text-slate-300 bg-red-50/40">—</td>
                            </Fragment>
                          );
                        }
                        return (
                          <td key={col.evalId} className="border border-slate-300 px-2 py-1 text-center bg-red-50/40">
                            {inapteBadge}
                          </td>
                        );
                      }
                      // ⭐ « MALADE »/« ABSENT » écrit sur TOUTE la ligne de
                      //    l'élève (miroir exact de la GradingSheet) — cellules
                      //    verrouillées, teinte violette (malade) / rouge (absent).
                      if (val.retakeAbsent) {
                        if (isPrimaire) {
                          return (
                            <Fragment key={col.evalId}>
                              <td className={cn('border border-slate-300 p-0 text-center py-1.5', isSickCell ? 'bg-violet-50' : 'bg-red-50')}>
                                <span
                                  className={cn(
                                    'text-[10px] font-black uppercase tracking-wide',
                                    isSickCell ? 'text-violet-700' : 'text-red-600',
                                  )}
                                  title={absenceTitle}
                                >
                                  {absenceText}
                                </span>
                              </td>
                              <td className={cn('border border-slate-300 px-2 py-1 text-center text-slate-300', isSickCell ? 'bg-violet-50/50' : 'bg-red-50/50')}>—</td>
                              <td className={cn('border border-slate-300 px-2 py-1 text-center text-slate-300', isSickCell ? 'bg-violet-50/50' : 'bg-red-50/50')}>—</td>
                            </Fragment>
                          );
                        }
                        if (isMaternelle) {
                          return (
                            <td key={col.evalId} className={cn('border border-slate-300 px-1 py-1 text-center', isSickCell ? 'bg-violet-50' : 'bg-red-50')}>
                              <span
                                className={cn(
                                  'text-[10px] font-black uppercase tracking-wide',
                                  isSickCell ? 'text-violet-700' : 'text-red-600',
                                )}
                                title={absenceTitle}
                              >
                                {absenceText}
                              </span>
                            </td>
                          );
                        }
                        // Secondaire / piste EN — bannière pleine cellule
                        // (identique au tableau secondaire de la GradingSheet).
                        return (
                          <td key={col.evalId} className="border border-slate-300 p-0">
                            <span
                              className={cn(
                                'block w-full px-1 py-1.5 text-center text-[10px] font-black uppercase tracking-wide',
                                isSickCell ? 'bg-violet-50 text-violet-700' : 'bg-red-50 text-red-600',
                              )}
                              title={absenceTitle}
                            >
                              {absenceText}
                            </span>
                          </td>
                        );
                      }
                      if (isMaternelle) {
                        /* ── Maternelle : TS / S / PS — mêmes boutons que la
                              saisie des notes ── */
                        return (
                          <td key={col.evalId} className="border border-slate-300 px-1 py-1 text-center">
                            <div className="flex gap-1 justify-center">
                              {['TS', 'S', 'PS'].map((opt) => (
                                <button
                                  key={opt}
                                  type="button"
                                  onClick={() => editable && setCell(stu.studentId, col.evalId, { qualitativeCode: opt, retakeAbsent: null })}
                                  disabled={!editable}
                                  title={opt === 'TS' ? (isEN ? 'Very Satisfactory' : 'Très Satisfaisant') : opt === 'S' ? (isEN ? 'Satisfactory' : 'Satisfaisant') : (isEN ? 'Poorly Satisfactory' : 'Peu Satisfaisant')}
                                  className={cn(
                                    'px-2 py-1 rounded text-xs font-bold transition',
                                    (val.qualitativeCode ?? null) === opt
                                      ? opt === 'TS' ? 'bg-emerald-600 text-white' : opt === 'S' ? 'bg-blue-600 text-white' : 'bg-amber-600 text-white'
                                      : 'bg-gray-100 text-gray-600 hover:bg-gray-200',
                                    !editable && 'opacity-30 cursor-not-allowed',
                                  )}
                                >{opt}</button>
                              ))}
                            </div>
                          </td>
                        );
                      }
                      if (isPrimaire) {
                        /* ── Primaire : CM /18 + CP /2 + Total — mêmes cellules
                              que la saisie des notes (CP éditable si CM ≥ 10) ── */
                        const cmValue = val.cm ?? null;
                        const cpValue = val.cp ?? null;
                        const totalValue = (cmValue !== null ? cmValue : 0) + (cpValue !== null ? cpValue : 0);
                        const cpEnabled = cmValue !== null && cmValue >= 10;
                        return (
                          <Fragment key={col.evalId}>
                            <td className="border border-slate-300 p-0">
                              <input
                                type="number"
                                step="0.5"
                                min="0"
                                max={CM_MAX}
                                value={cmValue ?? ''}
                                onChange={(e) => {
                                  const raw = e.target.value === '' ? null : Math.min(CM_MAX, Math.max(0, Number(e.target.value)));
                                  setCell(stu.studentId, col.evalId, { cm: raw, retakeAbsent: null });
                                }}
                                disabled={!editable}
                                placeholder="—"
                                title={T.cmCol}
                                className={cn(
                                  'w-full px-1 py-1 text-center text-xs font-bold border-0 bg-transparent',
                                  'focus:outline-none focus:ring-1 focus:ring-blue-400',
                                  !editable && 'cursor-not-allowed bg-slate-50 text-slate-400',
                                  editable && cmValue !== null && typeof cmValue === 'number' &&
                                    (Number(cmValue) < 10 ? 'text-rose-600' : Number(cmValue) >= 14 ? 'text-emerald-600' : 'text-slate-900'),
                                )}
                              />
                            </td>
                            <td className="border border-slate-300 p-0">
                              <input
                                type="number"
                                step="0.25"
                                min="0"
                                max={CP_MAX}
                                value={cpValue ?? ''}
                                onChange={(e) => {
                                  const raw = e.target.value === '' ? null : Math.min(CP_MAX, Math.max(0, Number(e.target.value)));
                                  setCell(stu.studentId, col.evalId, { cp: raw, retakeAbsent: null });
                                }}
                                disabled={!editable || !cpEnabled}
                                placeholder="—"
                                title={cpEnabled ? undefined : T.cpTooltip}
                                className={cn(
                                  'w-full px-1 py-1 text-center text-xs font-bold border-0 bg-transparent',
                                  'focus:outline-none focus:ring-1 focus:ring-blue-400',
                                  (!editable || !cpEnabled) && 'opacity-30 cursor-not-allowed bg-slate-50',
                                )}
                              />
                            </td>
                            <td className="border border-slate-300 px-2 py-1 text-center font-bold bg-slate-50">
                              {cmValue !== null || cpValue !== null ? Number(totalValue).toFixed(2) : '—'}
                            </td>
                          </Fragment>
                        );
                      }
                      /* ── Secondaire / Piste EN : note /maxScore — même cellule
                            que la saisie des notes (rose < moitié, émeraude ≥ 70 %) ── */
                      const max = sheets[col.evalId]?.maxScore ?? maxScoreDefault;
                      return (
                        <td key={col.evalId} className="border border-slate-300 p-0">
                          <input
                            type="number"
                            step="0.25"
                            min="0"
                            max={String(max)}
                            value={val.score ?? ''}
                            onChange={(e) => {
                              const raw = e.target.value === '' ? null : Math.min(max, Math.max(0, Number(e.target.value)));
                              setCell(stu.studentId, col.evalId, { score: raw, retakeAbsent: null });
                            }}
                            disabled={!editable}
                            placeholder="—"
                            className={cn(
                              'w-full px-1 py-1 text-center text-xs font-bold border-0 bg-transparent',
                              'focus:outline-none focus:ring-1 focus:ring-blue-400',
                              !editable && 'cursor-not-allowed bg-slate-50 text-slate-400',
                              editable && val.score != null && typeof val.score === 'number' &&
                                (Number(val.score) < max * 0.5 ? 'text-rose-600' : Number(val.score) >= max * 0.7 ? 'text-emerald-600' : 'text-slate-900'),
                            )}
                          />
                        </td>
                      );
                    })}
                  </tr>
                );
              })}
            </tbody>
          </table>
          {dirty && !isLocked && (
            <div className="px-4 py-2.5 bg-blue-50 border-t border-blue-200 text-xs text-blue-800 flex items-center justify-between">
              <span>{T.unsaved}</span>
              <Button size="sm" variant="outline" onClick={handleSave} disabled={saving}>
                {saving ? <Loader2 className="w-3 h-3 mr-1 animate-spin" /> : <Save className="w-3 h-3 mr-1" />}
                {T.save}
              </Button>
            </div>
          )}
        </div>
      )}

      {/* Légende — même gabarit que la Saisie des notes */}
      {students.length > 0 && !loadError && (
        <div className="bg-gray-50 rounded-xl p-3 text-xs text-gray-600">
          <p className="font-semibold mb-1">{T.legendTitle}</p>
          {isMaternelle ? (
            <ul className="space-y-0.5 ml-4">
              <li><strong className="text-emerald-700">TS</strong> = {isEN ? 'Very Satisfactory' : 'Très Satisfaisant'}</li>
              <li><strong className="text-blue-700">S</strong> = {isEN ? 'Satisfactory' : 'Satisfaisant'}</li>
              <li><strong className="text-amber-700">PS</strong> = {isEN ? 'Poorly Satisfactory' : 'Peu Satisfaisant'}</li>
              <li><strong className="text-emerald-600">P</strong> = {isEN ? 'Present' : 'Présent'} · <strong className="text-red-600">A</strong> = {isEN ? 'Absent' : 'Absent'} · <strong className="text-violet-600">M</strong> = {isEN ? 'Sick' : 'Malade'} — « MALADE »/« ABSENT » écrit sur toute la ligne de l'élève (au rattrapage).</li>
            </ul>
          ) : isPrimaire ? (
            <ul className="space-y-0.5 ml-4">
              <li><strong>{T.cmCol}</strong> = {isEN ? 'Continuous Assessment mark, out of' : 'Critère Maximal, noté sur'} /{CM_MAX}</li>
              <li><strong>{T.cpCol}</strong> = {isEN ? 'Perfection mark, out of' : 'Critère de Perfectionnement, noté sur'} /{CP_MAX}</li>
              <li className="text-amber-700">⭐ {isEN ? 'PP available only if CW ≥ 10' : 'CP disponible uniquement si CM ≥ 10/18'}</li>
              <li><strong>Total</strong> = {T.cmCol} + {T.cpCol}</li>
              <li><strong className="text-emerald-600">P</strong> = {isEN ? 'Present' : 'Présent'} · <strong className="text-red-600">A</strong> = {isEN ? 'Absent' : 'Absent'} · <strong className="text-violet-600">M</strong> = {isEN ? 'Sick' : 'Malade'} — « MALADE »/« ABSENT » écrit sur toute la ligne de l'élève (au rattrapage).</li>
            </ul>
          ) : (
            <ul className="space-y-0.5 ml-4">
              <li>{isEN ? 'Enter the make-up mark out of the scale (one column per subject).' : 'Saisissez la note de rattrapage sur le barème (une colonne par matière programmée).'}</li>
              <li><strong className="text-emerald-600">P</strong> = {isEN ? 'Present' : 'Présent'} · <strong className="text-red-600">A</strong> = {isEN ? 'Absent' : 'Absent'} · <strong className="text-violet-600">M</strong> = {isEN ? 'Sick' : 'Malade'} — colonne <strong>Présence</strong> (détail par matière via D) · « MALADE »/« ABSENT » écrit sur toute la ligne de l'élève (au rattrapage).</li>
              <li className="text-emerald-700">{isEN ? 'Marks ≥ 70% of the scale: pass (green).' : 'Notes ≥ 70 % du barème : admis (en vert).'}</li>
              <li className="text-rose-700">{isEN ? 'Marks < 50% of the scale: fail (red).' : 'Notes < 50 % du barème : échec (en rouge).'}</li>
            </ul>
          )}
        </div>
      )}

      {/* ⭐ Modal Présence par matière — LE MÊME composant que la Saisie des
          notes (PresenceModal de la GradingSheet), appliqué au statut de CET
          élève AU rattrapage */}
      {presenceStudentId && (() => {
        const pseudo = buildPseudoGradeRow(presenceStudentId);
        if (!pseudo) return null;
        return (
          <PresenceModal
            student={pseudo}
            subjects={eligibleCols(presenceStudentId).map((col) => ({ id: col.evalId, name: col.subjectName }))}
            language={language}
            readOnly={!canEdit}
            onClose={() => setPresenceStudentId(null)}
            onUpdate={(studentId, evalId, isAbsent, absenceType) => {
              // ⭐ la modale pose ABSENT/SICK par matière (miroir GradingSheet)
              setCell(studentId, evalId, isAbsent
                ? { retakeAbsent: absenceType === 'SICK' ? 'SICK' : 'ABSENT', score: null, cm: null, cp: null, qualitativeCode: null }
                : { retakeAbsent: null });
            }}
            onAllPresent={(studentId) => setRetakeAll(studentId, null)}
            onAllAbsent={(studentId) => setRetakeAll(studentId, 'ABSENT')}
            onAllSick={(studentId) => setRetakeAll(studentId, 'SICK')}
          />
        );
      })()}
      {/* ⭐ Modal « Corriger la fiche élève » — LE MÊME composant que la Saisie
          des notes (nom, sexe, téléphone parent — persisté en base) */}
      {nameEditStudentId && (() => {
        const pseudo = buildPseudoGradeRow(nameEditStudentId);
        if (!pseudo) return null;
        return (
          <StudentNameEditModal
            student={pseudo}
            language={language}
            onClose={() => setNameEditStudentId(null)}
            onSaved={(studentId, newFullName, newSportAptitude) => {
              // ⭐ Prise en compte DIRECTE dans le tableau : ligne mise à jour
              //    immédiatement + re-tri alphabétique (comme dans la GradingSheet).
              //    ⭐ 2026-12-29 — SANTÉ & SPORT : l'aptitude modifiée par
              //    l'enseignant est aussi appliquée aux lignes → cellule EPS
              //    « INAPTE » rouge / verrous / éligibilité rattrapage
              //    recalculés à l'instant (miroir GradingSheet).
              setNameOverrides((prev) => ({ ...prev, [studentId]: newFullName }));
              if (newSportAptitude) {
                setSheets((prev) => {
                  const next: typeof prev = {};
                  for (const [key, sheet] of Object.entries(prev)) {
                    next[key] = {
                      ...sheet,
                      rows: sheet.rows.map((r) =>
                        r.studentId === studentId ? { ...r, sportAptitude: newSportAptitude } : r,
                      ),
                    };
                  }
                  return next;
                });
              }
              setNameEditStudentId(null);
            }}
          />
        );
      })()}
          </div>
        ),
      }}
    />
  );
}

/** Petit util : y a-t-il au moins une matière encore absent/malade (teinte
 *  rouge de ligne — miroir GradingSheet « some isAbsent ») ? */
function anyAbsentOf(values: Array<{ val: CellValue }>): boolean {
  return values.some(({ val }) => !!val.retakeAbsent);
}
