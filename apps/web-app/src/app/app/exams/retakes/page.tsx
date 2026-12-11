/**
 * ============================================================================
 * MODULE EXAMENS — RATTRAPAGE (absence/maladie) — Navigation par étapes
 * ============================================================================
 * ⭐ 2026-12-12 — Demande promoteur : NOUVEL onglet JUSTE APRÈS
 *    « Déverrouillage », organisé EXACTEMENT comme la Saisie des notes
 *    (grades/page.tsx — miroir volontaire) :
 *      Étape 1 : Trimestres (T1-T4) → Étape 2 : Classes du trimestre
 *      → Étape 3 : Fiche de rattrapage (RetakeSheet).
 *
 * Spécificités du rattrapage :
 *   · Sur les cartes classes/sessions, un badge violet indique le nombre
 *     d'élèves éligibles (marqués ABSENT/SICK en session normale) ;
 *   · la fiche n'affiche QUE ces élèves, adaptée au niveau (maternelle
 *     TS/S/PS, primaire CM/CP, secondaire /20) et à la piste (FR/EN) ;
 *   · VALIDATION ENSEIGNANTE DIRECTE (aucune demande de déverrouillage) ;
 *     après validation : verrouillé — administration seule — et la note se
 *     reporte AUTOMATIQUEMENT dans Registre / Bulletins / Récap.
 *
 * Sources de données (endpoints retakes dédiés + référentiels partagés) :
 *   - GET  /institutional-exams/evaluations      — évaluations du niveau+langue
 *   - GET  /institutional-exams/retakes/eligible-counts?ids=… — badges éligibles
 *   - GET  /institutional-exams/retakes/evaluations?ids=…     — fiches rattrapage
 *   - POST /institutional-exams/retakes/evaluation/:id/bulk   — saisie DRAFT
 *   - PATCH /institutional-exams/retakes/evaluation/:id/validate — validation
 *   - GET /api/all-classes, /api/students/enrollments, périodes — référentiels
 * ============================================================================
 */

'use client';

import { useEffect, useState, useCallback, useMemo } from 'react';
import {
  ChevronLeft, ChevronRight, Calendar, Users, Loader2,
  RefreshCw, Search, School, Settings, CalendarDays, RotateCcw,
} from 'lucide-react';
import { ModuleContainer } from '@/components/modules/blueprint';
import { Button } from '@/components/ui/button';
import { useModuleContext } from '@/hooks/useModuleContext';
import { useSchoolLevel } from '@/hooks/useSchoolLevel';
import { institutionalExamsService } from '@/services/institutional-exams.service';
import { getAcademicYearPeriods } from '@/services/settings.service';
import { EXAMS_SUB_MODULES } from '../sub-modules';
import { useExamSubModules, useExamScope } from '../layout';
import { filterClassesForLevel } from '../level-isolation';
import { translatePeriodName } from '@/lib/exam-anglophone-config';
import { translateClassName } from '@/lib/pedagogy/class-name-en';
import { cn } from '@/lib/utils';
import RetakeSheet from '@/components/exams/RetakeSheet';
import type { GroupedEvaluation } from '@/components/exams/GradingSheet';

// ─── Types ────────────────────────────────────────────────────────────────────

interface Evaluation {
  id: string;
  title: string | null;
  evaluationDate: string;
  startDate?: string | null;
  endDate?: string | null;
  status: 'DRAFT' | 'PLANNED' | 'OPEN_FOR_GRADING' | 'SUBMITTED' | 'VALIDATED' | 'LOCKED' | 'CANCELLED';
  class?: { id: string; name: string };
  subject?: { id: string; name: string };
  evaluationType?: { id: string; name: string; code?: string };
  period?: { id: string; name: string };
  _count?: { grades: number };
}

interface PeriodItem {
  id: string;
  name: string;
  type: string;
  isClosed: boolean;
  isActive?: boolean;
}

interface ClassItem {
  id: string;
  name: string;
  code?: string;
}

// ─── Helpers (miroir grades/page.tsx) ─────────────────────────────────────────

const CLASS_ORDER = [
  'MATERNELLE 1', 'MATERNELLE 2', 'MATERNELLE 3',
  'PETITE SECTION', 'MOYENNE SECTION', 'GRANDE SECTION',
  'PS', 'MS', 'GS',
  'CI', 'CP', 'CE1', 'CE2', 'CM1', 'CM2',
  '6E', '6ÈME', '5E', '5ÈME', '4E', '4ÈME', '3E', '3ÈME',
  'SECONDE', 'PREMIERE', 'PREMIÈRE', 'TERMINALE',
];

function getClassOrderIndex(name: string): number {
  const upper = (name || '').toUpperCase().trim();
  const exact = CLASS_ORDER.indexOf(upper);
  if (exact >= 0) return exact;
  for (let i = 0; i < CLASS_ORDER.length; i++) {
    if (upper.startsWith(CLASS_ORDER[i])) return i;
  }
  return CLASS_ORDER.length;
}

function periodSortIndex(name: string): number {
  const m = (name || '').match(/(\d+)/);
  return m ? parseInt(m[1], 10) : 99;
}

/** Badge du nombre d'élèves éligibles au rattrapage sur une session. */
function RetakeEligibleBadge({ count, isEN }: { count: number; isEN: boolean }) {
  if (count <= 0) return null;
  return (
    <span className="text-[10px] font-semibold uppercase tracking-wide px-2 py-1 rounded-full bg-violet-100 text-violet-700 whitespace-nowrap inline-flex items-center gap-1">
      <RotateCcw className="w-3 h-3" />
      {count} {isEN ? (count > 1 ? 'make-ups' : 'make-up') : (count > 1 ? 'rattrapages' : 'rattrapage')}
    </span>
  );
}

// ─── Page Principale ──────────────────────────────────────────────────────────

export default function RetakesPage() {
  const scopedSubModules = useExamSubModules(EXAMS_SUB_MODULES);
  const { academicYear } = useModuleContext();
  const { availableLevels } = useSchoolLevel();
  const { language: scopeLang, levelCode: scopeLevel } = useExamScope();
  const isEN = scopeLang === 'EN';

  // Résolution du niveau scolaire (miroir grades/page.tsx)
  const activeLevel = useMemo(() => {
    if (!scopeLevel) return null;
    return (availableLevels || []).find(
      (l: any) => (l.code || '').toUpperCase() === scopeLevel && l.id !== 'ALL'
    );
  }, [availableLevels, scopeLevel]);
  const schoolLevelUuid = activeLevel?.schoolLevelId || activeLevel?.id;
  const isMaternelle = scopeLevel === 'MATERNELLE';
  const isPrimaire = scopeLevel === 'PRIMAIRE';
  const isSecondaire = scopeLevel === 'SECONDAIRE';

  // ── Navigation par étapes (miroir exact de la Saisie des notes) ────────────
  const [selectedPeriod, setSelectedPeriod] = useState<PeriodItem | null>(null);
  const [selectedGroup, setSelectedGroup] = useState<GroupedEvaluation | null>(null);

  const [evaluations, setEvaluations] = useState<Evaluation[]>([]);
  const [periods, setPeriods] = useState<PeriodItem[]>([]);
  const [classes, setClasses] = useState<ClassItem[]>([]);
  const [studentCounts, setStudentCounts] = useState<Record<string, number>>({});
  // ⭐ Rattrapage : nb d'élèves éligibles (ABSENT/SICK) par évaluation
  const [retakeCounts, setRetakeCounts] = useState<Record<string, number>>({});
  const [loading, setLoading] = useState(true);
  const [searchQuery, setSearchQuery] = useState('');

  // ── Chargement des évaluations ─────────────────────────────────────────────
  const loadEvaluations = useCallback(async () => {
    if (!schoolLevelUuid || !academicYear?.id) {
      setLoading(false);
      return;
    }
    setLoading(true);
    try {
      const params: any = {
        schoolLevelId: schoolLevelUuid,
        academicYearId: academicYear.id,
      };
      if (scopeLang) params.language = scopeLang;
      const res = await institutionalExamsService.getEvaluations(params);
      const list = Array.isArray(res) ? res : [];
      setEvaluations(list);
      // ⭐ Badges rattrapage : comptes d'élèves éligibles pour TOUTES les
      //    évaluations du niveau (≤ 200 ids par appel, garde contrôleur).
      try {
        const ids = list.map((e: any) => e.id).filter(Boolean).slice(0, 200);
        setRetakeCounts(ids.length ? await institutionalExamsService.getRetakeEligibleCounts(ids) : {});
      } catch {
        setRetakeCounts({}); // badges optionnels — ne jamais bloquer la page
      }
    } catch (err) {
      console.error('Error loading evaluations', err);
      setEvaluations([]);
    } finally {
      setLoading(false);
    }
  }, [schoolLevelUuid, academicYear?.id, scopeLang]);

  // ── Chargement des périodes + classes + effectifs (miroir grades) ──────────
  const loadReferenceData = useCallback(async () => {
    if (!schoolLevelUuid || !academicYear?.id) return;
    try {
      const [periodsData, allClassesData, enrollmentsData] = await Promise.all([
        getAcademicYearPeriods(academicYear.id).catch(() => []),
        fetch(`/api/all-classes?academicYearId=${encodeURIComponent(academicYear.id)}`, { credentials: 'include' }).then((r) => (r.ok ? r.json() : [])).catch(() => []),
        fetch(`/api/students/enrollments?academicYearId=${encodeURIComponent(academicYear.id)}`, { credentials: 'include' })
          .then((r) => (r.ok ? r.json() : []))
          .catch(() => []),
      ]);

      const periodList: PeriodItem[] = (Array.isArray(periodsData) ? periodsData : [])
        .map((p: any) => ({
          id: p.id,
          name: p.name || 'Sans période',
          type: p.type || 'TRIMESTER',
          isClosed: !!p.isClosed,
          isActive: !!p.isActive,
        }))
        .sort((a: PeriodItem, b: PeriodItem) =>
          periodSortIndex(a.name) - periodSortIndex(b.name) || a.name.localeCompare(b.name, 'fr')
        );
      setPeriods(periodList);

      const allClasses = Array.isArray(allClassesData) ? allClassesData : [];
      const levelClasses = filterClassesForLevel(allClasses, schoolLevelUuid, scopeLang);
      const sortedClasses = [...levelClasses]
        .map((c: any) => ({
          id: c.id,
          name: isEN ? translateClassName(c.name || c.code || '—') : (c.name || c.code || '—'),
          code: c.code,
        }))
        .sort((a, b) => {
          const idxA = getClassOrderIndex(a.name);
          const idxB = getClassOrderIndex(b.name);
          if (idxA !== idxB) return idxA - idxB;
          return a.name.localeCompare(b.name, 'fr');
        });
      setClasses(sortedClasses);

      const enrollments = Array.isArray(enrollmentsData) ? enrollmentsData : [];
      const counts: Record<string, number> = {};
      const seen = new Map<string, Set<string>>();
      for (const se of enrollments as any[]) {
        if (!se?.classId) continue;
        if (se.status === 'WITHDRAWN' || se.status === 'TRANSFERRED') continue;
        if (se.student?.isActive === false) continue;
        if (!seen.has(se.classId)) seen.set(se.classId, new Set());
        seen.get(se.classId)!.add(se.studentId);
      }
      seen.forEach((students, classId) => { counts[classId] = students.size; });
      setStudentCounts(counts);
    } catch (err) {
      console.error('Error loading reference data', err);
    }
  }, [schoolLevelUuid, academicYear?.id, scopeLang, isEN]);

  useEffect(() => { loadEvaluations(); }, [loadEvaluations]);
  useEffect(() => { loadReferenceData(); }, [loadReferenceData]);

  // Réinitialiser la navigation si le scope change
  useEffect(() => {
    setSelectedPeriod(null);
    setSelectedGroup(null);
  }, [schoolLevelUuid, scopeLang, academicYear?.id]);

  // ── Grouper les évaluations (miroir exact de grades/page.tsx) ──────────────
  const grouped = useMemo<GroupedEvaluation[]>(() => {
    const map = new Map<string, GroupedEvaluation>();
    for (const ev of evaluations) {
      if (ev.status === 'CANCELLED') continue;
      const classId = ev.class?.id || '_no_class';
      const evaluationTypeId = ev.evaluationType?.id || '_no_type';
      const periodId = ev.period?.id || '_no_period';
      const sd = ev.startDate || ev.evaluationDate || '';
      const ed = ev.endDate || ev.startDate || ev.evaluationDate || '';
      const key = `${classId}|${evaluationTypeId}|${periodId}|${sd}|${ed}`;

      if (!map.has(key)) {
        map.set(key, {
          key,
          classId,
          className: isEN ? translateClassName(ev.class?.name || 'Sans classe') : (ev.class?.name || 'Sans classe'),
          evaluationTypeId,
          evaluationTypeName: ev.evaluationType?.name || 'Évaluation',
          evaluationTypeCode: ev.evaluationType?.code,
          periodId,
          periodName: ev.period?.name || '',
          startDate: ev.startDate || null,
          endDate: ev.endDate || null,
          subjects: [],
          evaluationIds: [],
          statuses: [],
          firstEvaluation: ev,
          subjectByEvalId: {},
        });
      }
      const g = map.get(key)!;
      if (ev.subject && !g.subjects.find((s) => s.id === ev.subject!.id)) {
        g.subjects.push({ id: ev.subject.id, name: ev.subject.name });
      }
      if (ev.subject) g.subjectByEvalId![ev.id] = ev.subject.id;
      g.evaluationIds.push(ev.id);
      g.statuses.push(ev.status);
      g.gradesCount = (g.gradesCount ?? 0) + (ev._count?.grades ?? 0);
    }
    return Array.from(map.values()).sort((a, b) => {
      const classCmp = getClassOrderIndex(a.className) - getClassOrderIndex(b.className);
      if (classCmp !== 0) return classCmp;
      const da = a.startDate ? new Date(a.startDate).getTime() : 0;
      const db = b.startDate ? new Date(b.startDate).getTime() : 0;
      return da - db;
    });
  }, [evaluations, isEN]);

  // ⭐ Rattrapage : nb d'élèves éligibles PAR SESSION (somme des évaluations)
  const retakesByGroup = useMemo(() => {
    const map = new Map<string, number>();
    for (const g of grouped) {
      // ⭐ Une session = 1 évaluation par matière : un élève absent à TOUTES les
      //    matières compte 1 fois → sommer les (élève × matière) serait trompeur.
      //    Approximation honnête : max des comptes par évaluation de la session
      //    (les absences couvrent généralement toutes les matières) — le nombre
      //    EXACT par élève s'affiche dans la fiche (étape 3).
      let max = 0;
      for (const evId of g.evaluationIds) max = Math.max(max, retakeCounts[evId] ?? 0);
      map.set(g.key, max);
    }
    return map;
  }, [grouped, retakeCounts]);

  // Sessions par période (étape 1)
  const groupsByPeriod = useMemo(() => {
    const map = new Map<string, GroupedEvaluation[]>();
    for (const g of grouped) {
      const pid = g.periodId || '_no_period';
      if (!map.has(pid)) map.set(pid, []);
      map.get(pid)!.push(g);
    }
    return map;
  }, [grouped]);

  // ⭐ Liste complète des trimestres (périodes officielles + orphelines) — miroir grades
  const displayPeriods = useMemo<PeriodItem[]>(() => {
    const seen = new Set(periods.map((p) => p.id));
    const extras: PeriodItem[] = [];
    groupsByPeriod.forEach((sessions, pid) => {
      if (seen.has(pid)) return;
      seen.add(pid);
      extras.push({
        id: pid,
        name: pid === '_no_period' ? 'Sans période' : (sessions[0]?.periodName || 'Période'),
        type: 'TRIMESTER',
        isClosed: false,
        isActive: false,
      });
    });
    const all = [...periods, ...extras];
    return all
      .filter((p) => p.id !== '_no_period' || groupsByPeriod.has('_no_period'))
      .sort((a, b) =>
        periodSortIndex(a.name) - periodSortIndex(b.name) || a.name.localeCompare(b.name, 'fr')
      );
  }, [periods, groupsByPeriod]);

  // Sessions par classe pour le trimestre sélectionné (étape 2)
  const groupsByClass = useMemo(() => {
    if (!selectedPeriod) return new Map<string, GroupedEvaluation[]>();
    const map = new Map<string, GroupedEvaluation[]>();
    for (const g of grouped) {
      if ((g.periodId || '_no_period') !== selectedPeriod.id) continue;
      if (!map.has(g.classId)) map.set(g.classId, []);
      map.get(g.classId)!.push(g);
    }
    return map;
  }, [grouped, selectedPeriod]);

  // Filtrer les classes par recherche
  const filteredClasses = useMemo(() => {
    if (!searchQuery.trim()) return classes;
    const q = searchQuery.toLowerCase().trim();
    return classes.filter((c) => c.name.toLowerCase().includes(q));
  }, [classes, searchQuery]);

  // ── ÉTAPE 3 : Fiche de rattrapage ──────────────────────────────────────────
  // ⭐ 2026-12-11 — scopedSubModules transmis à la fiche : les onglets du
  //    module Examens restent VISIBLES dans la fiche de rattrapage (comme
  //    dans la fiche de saisie des notes) — plus besoin de « Retour aux
  //    classes » pour les retrouver (demande promoteur).
  if (selectedGroup) {
    return (
      <RetakeSheet
        group={selectedGroup}
        isMaternelle={isMaternelle}
        isPrimaire={isPrimaire}
        isSecondaire={isSecondaire}
        scopedSubModules={scopedSubModules}
        onBack={() => setSelectedGroup(null)}
        language={scopeLang as 'FR' | 'EN' | undefined}
      />
    );
  }

  const evaluationsLink = `/app/exams/evaluations${scopeLevel ? `?level=${scopeLevel}` : ''}${scopeLang ? `&lang=${scopeLang}` : ''}`;

  // ── ÉTAPE 2 : Classes du trimestre sélectionné ─────────────────────────────
  if (selectedPeriod) {
    const periodLabel = isEN
      ? translatePeriodName(selectedPeriod.name, 'EN')
      : selectedPeriod.name;
    return (
      <ModuleContainer
        header={{
          title: isEN ? 'Make-up Exams' : 'Rattrapage',
          description: isEN
            ? `Step 2 — Select a class in ${periodLabel}. Only pupils marked ABSENT/SICK in the normal session appear.`
            : `Étape 2 — Sélectionnez une classe dans le ${periodLabel}. Seuls les élèves marqués ABSENT/MALADE en session normale apparaissent.`,
          icon: 'clipboardList',
        }}
        subModules={{ modules: scopedSubModules, activeModuleId: 'retakes' }}
        content={{
          layout: 'full',
          children: (
            <div className="space-y-4">
              {/* Fil d'Ariane */}
              <div className="flex flex-wrap items-center justify-between gap-3 bg-white p-4 rounded-xl shadow-sm border border-gray-100">
                <div className="flex items-center gap-3 min-w-0">
                  <Button variant="ghost" size="sm" onClick={() => setSelectedPeriod(null)}>
                    <ChevronLeft className="w-4 h-4 mr-1" />
                    {isEN ? 'Back to terms' : 'Retour aux trimestres'}
                  </Button>
                  <span className="text-gray-300">/</span>
                  <div className="flex items-center gap-2 min-w-0">
                    <div className="w-9 h-9 rounded-xl bg-violet-600 text-white flex items-center justify-center font-bold text-sm flex-shrink-0">
                      {selectedPeriod.name.match(/(\d)/)?.[1] || '?'}
                    </div>
                    <div className="min-w-0">
                      <h2 className="text-base font-bold text-navy-900 truncate">{periodLabel}</h2>
                      <p className="text-xs text-gray-500">
                        {isEN ? 'Step 2 of 2 — select a class' : 'Étape 2 sur 2 — sélectionnez une classe'}
                      </p>
                    </div>
                  </div>
                </div>
                <div className="flex items-center gap-2">
                  <div className="flex items-center space-x-2 bg-gray-50 border border-gray-200 rounded-lg px-3 py-2 min-w-[200px]">
                    <Search className="w-4 h-4 text-gray-400" />
                    <input
                      type="text"
                      value={searchQuery}
                      onChange={(e) => setSearchQuery(e.target.value)}
                      placeholder={isEN ? 'Search a class…' : 'Rechercher une classe…'}
                      className="bg-transparent border-none focus:outline-none text-sm w-full"
                    />
                  </div>
                  <Button variant="ghost" size="sm" onClick={loadEvaluations} disabled={loading}>
                    <RefreshCw className={cn('w-4 h-4 mr-1', loading && 'animate-spin')} />
                    {isEN ? 'Refresh' : 'Actualiser'}
                  </Button>
                </div>
              </div>

              {/* Grille des classes */}
              {loading ? (
                <div className="flex items-center justify-center py-16">
                  <Loader2 className="w-6 h-6 animate-spin text-blue-500" />
                  <span className="ml-3 text-sm text-gray-500">
                    {isEN ? 'Loading classes…' : 'Chargement des classes…'}
                  </span>
                </div>
              ) : filteredClasses.length === 0 ? (
                <div className="bg-white rounded-xl border border-gray-200 shadow-sm p-10 text-center">
                  <School className="w-12 h-12 text-gray-300 mx-auto mb-3" />
                  <p className="text-gray-600 font-medium mb-1">
                    {isEN ? 'No class found for this level' : 'Aucune classe trouvée pour ce niveau'}
                  </p>
                </div>
              ) : (
                <div className="grid grid-cols-1 md:grid-cols-2 xl:grid-cols-3 gap-5">
                  {filteredClasses.map((cls) => {
                    const sessions = groupsByClass.get(cls.id) || [];
                    const studentCount = studentCounts[cls.id] || 0;
                    const hasSessions = sessions.length > 0;
                    const classRetakes = sessions.reduce((n, s) => n + (retakesByGroup.get(s.key) ?? 0), 0);
                    return (
                      <div
                        key={cls.id}
                        className={cn(
                          'bg-white rounded-2xl border-2 shadow-sm hover:shadow-md transition-shadow flex flex-col overflow-visible',
                          hasSessions ? 'border-gray-200' : 'border-gray-100 opacity-70',
                        )}
                      >
                        {/* En-tête : classe + effectif */}
                        <div className="px-5 py-4 bg-gradient-to-br from-violet-50 to-indigo-50/50 border-b border-violet-100">
                          <div className="flex items-start justify-between">
                            <div className="flex items-center space-x-3 min-w-0">
                              <div className="w-10 h-10 rounded-xl bg-violet-600 text-white flex items-center justify-center font-bold text-sm flex-shrink-0">
                                {(cls.name || '?').slice(0, 2).toUpperCase()}
                              </div>
                              <div className="min-w-0">
                                <h3 className="text-base font-bold text-navy-900 truncate">{cls.name}</h3>
                                <p className="text-xs text-gray-500 flex items-center gap-1 flex-wrap">
                                  <Users className="w-3 h-3" />
                                  {studentCount} {isEN ? (studentCount > 1 ? 'pupils' : 'pupil') : (studentCount > 1 ? 'élèves' : 'élève')}
                                  {hasSessions && (
                                    <>
                                      {' · '}
                                      {sessions.length} session{sessions.length > 1 ? 's' : ''}
                                    </>
                                  )}
                                </p>
                              </div>
                            </div>
                            <RetakeEligibleBadge count={classRetakes} isEN={isEN} />
                          </div>
                        </div>

                        {/* Corps : sessions du trimestre */}
                        <div className="p-5 flex-1 space-y-2.5">
                          <p className="text-[11px] font-semibold uppercase tracking-wide text-gray-400">
                            {isEN ? 'Assessment sessions' : 'Sessions d\u2019évaluation'}
                          </p>
                          {hasSessions ? (
                            sessions.map((session) => (
                              <button
                                key={session.key}
                                onClick={() => setSelectedGroup(session)}
                                className="w-full flex items-center justify-between gap-2 p-3 rounded-xl border border-gray-200 hover:border-violet-400 hover:bg-violet-50/50 transition-colors text-left group"
                              >
                                <div className="min-w-0">
                                  <p className="text-sm font-semibold text-navy-900 truncate">
                                    {session.evaluationTypeCode ? `[${session.evaluationTypeCode}] ` : ''}
                                    {session.evaluationTypeName}
                                  </p>
                                  <p className="text-xs text-gray-500">
                                    {session.subjects.length} {isEN ? (session.subjects.length > 1 ? 'subjects' : 'subject') : (session.subjects.length > 1 ? 'matières' : 'matière')}
                                  </p>
                                </div>
                                <div className="flex items-center gap-2 flex-shrink-0">
                                  <RetakeEligibleBadge count={retakesByGroup.get(session.key) ?? 0} isEN={isEN} />
                                  <span className="text-xs font-semibold text-violet-600 opacity-0 group-hover:opacity-100 transition-opacity whitespace-nowrap">
                                    {isEN ? 'Open' : 'Ouvrir'} <ChevronRight className="w-3 h-3 inline" />
                                  </span>
                                </div>
                              </button>
                            ))
                          ) : (
                            <div className="flex flex-col items-center justify-center py-6 px-3 text-center">
                              <CalendarDays className="w-8 h-8 text-gray-300 mb-2" />
                              <p className="text-xs text-gray-500 font-medium mb-1">
                                {isEN ? 'No assessment scheduled this term' : 'Aucune évaluation programmée ce trimestre'}
                              </p>
                              <a
                                href={evaluationsLink}
                                className="inline-flex items-center gap-1 text-xs font-semibold text-blue-600 hover:text-blue-800"
                              >
                                {isEN ? 'Schedule in the Assessments tab' : 'Programmer (onglet Évaluations)'}
                              </a>
                            </div>
                          )}
                        </div>
                      </div>
                    );
                  })}
                </div>
              )}
            </div>
          ),
        }}
      />
    );
  }

  // ── ÉTAPE 1 : Liste des trimestres ─────────────────────────────────────────
  return (
    <ModuleContainer
      header={{
        title: isEN ? 'Make-up Exams (absence / sickness)' : 'Rattrapage (absence / maladie)',
        description: isEN
          ? 'Step 1 — Select a term. Pupils marked ABSENT/SICK in the normal session take their make-up here.'
          : 'Étape 1 — Sélectionnez un trimestre. Les élèves marqués ABSENT/MALADE en session normale passent ici leur rattrapage.',
        icon: 'clipboardList',
      }}
      subModules={{ modules: scopedSubModules, activeModuleId: 'retakes' }}
      content={{
        layout: 'full',
        children: (
          <div className="space-y-4">
            {/* Barre de recherche */}
            <div className="flex justify-between items-center bg-white p-4 rounded-xl shadow-sm border border-gray-100 flex-wrap gap-3">
              <div className="flex items-center space-x-2 bg-gray-50 border border-gray-200 rounded-lg px-3 py-2 flex-1 min-w-[240px] max-w-md">
                <Search className="w-4 h-4 text-gray-400" />
                <input
                  type="text"
                  value={searchQuery}
                  onChange={(e) => setSearchQuery(e.target.value)}
                  placeholder={isEN ? 'Search a term or class…' : 'Rechercher un trimestre ou une classe…'}
                  className="bg-transparent border-none focus:outline-none text-sm w-full"
                />
              </div>
              <Button variant="ghost" size="sm" onClick={loadEvaluations} disabled={loading}>
                <RefreshCw className={cn('w-4 h-4 mr-1', loading && 'animate-spin')} />
                {isEN ? 'Refresh' : 'Actualiser'}
              </Button>
            </div>

            {/* Indicateur de mode (miroir grades — adaptation niveau/piste) */}
            <div className="flex items-center gap-3 px-4 py-3 rounded-xl bg-violet-50 border border-violet-100">
              <Settings className="w-4 h-4 text-violet-600 flex-shrink-0" />
              <p className="text-xs text-violet-700">
                <span className="font-bold">{isEN ? 'Make-up grading mode' : 'Mode de saisie du rattrapage'}</span>{' '}
                {isMaternelle
                  ? (isEN ? 'Qualitative — TS / S / PS (same as normal grading)' : 'Qualitatif — TS / S / PS (identique à la saisie normale)')
                  : isEN
                    ? 'Quantitative — First CA (/20), Second CA (/20), Examination (/60)'
                    : isPrimaire
                      ? 'Quantitatif — CM /18 + CP /2 (identique à la saisie normale)'
                      : 'Quantitatif — note /20 (1er cycle : 6e → 3e · 2nd cycle : Seconde → Terminale)'}
                {' · '}
                {isEN
                  ? 'Validation locks the sheet — administration only afterwards.'
                  : 'La validation verrouille la fiche — administration seule ensuite.'}
              </p>
            </div>

            {/* Cartes des trimestres */}
            {loading ? (
              <div className="flex items-center justify-center py-16">
                <Loader2 className="w-6 h-6 animate-spin text-blue-500" />
                <span className="ml-3 text-sm text-gray-500">
                  {isEN ? 'Loading terms…' : 'Chargement des trimestres…'}
                </span>
              </div>
            ) : (
              <div className="grid grid-cols-1 md:grid-cols-2 xl:grid-cols-3 gap-5">
                {displayPeriods.map((period) => {
                  const periodSessions = groupsByPeriod.get(period.id) || [];
                  const classesWithSessions = new Set(periodSessions.map((g) => g.classId));
                  const totalRetakes = periodSessions.reduce(
                    (n, s) => n + (retakesByGroup.get(s.key) ?? 0), 0,
                  );
                  const periodLabel = isEN ? translatePeriodName(period.name, 'EN') : period.name;
                  const matchSearch = !searchQuery.trim()
                    || periodSessions.some((g) =>
                      g.className.toLowerCase().includes(searchQuery.toLowerCase().trim())
                      || g.evaluationTypeName.toLowerCase().includes(searchQuery.toLowerCase().trim()));
                  if (!matchSearch) return null;
                  return (
                    <button
                      key={period.id}
                      onClick={() => setSelectedPeriod(period)}
                      className={cn(
                        'bg-white rounded-2xl border-2 shadow-sm hover:shadow-md hover:border-violet-400 transition-all text-left flex flex-col',
                        period.isClosed ? 'border-gray-200 opacity-75' : 'border-gray-200',
                      )}
                    >
                      {/* En-tête trimestre */}
                      <div className="px-5 py-4 bg-gradient-to-br from-violet-50 to-indigo-50 border-b border-violet-100 flex items-start justify-between">
                        <div className="flex items-center gap-3 min-w-0">
                          <div className="w-10 h-10 rounded-xl bg-violet-600 text-white flex items-center justify-center font-bold text-sm flex-shrink-0">
                            {period.name.match(/(\d)/)?.[1] || '?'}
                          </div>
                          <div className="min-w-0">
                            <h3 className="text-base font-bold text-navy-900 truncate">{periodLabel}</h3>
                            <p className="text-xs text-gray-500">
                              {classesWithSessions.size} {isEN ? (classesWithSessions.size > 1 ? 'classes' : 'class') : (classesWithSessions.size > 1 ? 'classes avec' : 'classe avec')} {isEN ? 'assessments' : 'évaluations'}
                            </p>
                          </div>
                        </div>
                        {totalRetakes > 0 && <RetakeEligibleBadge count={totalRetakes} isEN={isEN} />}
                      </div>

                      {/* Corps */}
                      <div className="p-5 flex-1 flex flex-col justify-between gap-3">
                        <p className="text-xs text-gray-500 leading-relaxed">
                          {isEN
                            ? 'Enter this term to run the make-up sessions for pupils marked ABSENT/SICK.'
                            : 'Entrez dans ce trimestre pour organiser les rattrapages des élèves marqués ABSENT/MALADE.'}
                        </p>
                        <div className="flex items-center justify-end text-xs font-semibold text-violet-600">
                          {isEN ? 'Open term' : 'Entrer dans le trimestre'} <ChevronRight className="w-4 h-4 ml-1" />
                        </div>
                      </div>
                    </button>
                  );
                })}

                {periods.length === 0 && !loading && (
                  <div className="bg-white rounded-xl border border-gray-200 shadow-sm p-10 text-center col-span-full">
                    <Calendar className="w-12 h-12 text-gray-300 mx-auto mb-3" />
                    <p className="text-gray-600 font-medium mb-1">
                      {isEN ? 'No term configured' : 'Aucun trimestre configuré'}
                    </p>
                  </div>
                )}
              </div>
            )}
          </div>
        ),
      }}
    />
  );
}
