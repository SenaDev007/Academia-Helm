'use client';

/**
 * ============================================================================
 * STATISTIQUES — Module Examen
 * ============================================================================
 *
 * 2 sous-onglets principaux :
 *   1. Statistiques des notes
 *      - Taux de réussite : tableau (matières, effectifs présents G/F/T,
 *        admis G/F/T, % réussite G/F/T, % échec G/F/T) + graphique
 *        (barres : nombre d'admis par matière)
 *      - Intervalle des notes : tableau dénombrement par intervalle
 *        (0-3, 3-7, 7-9, 9-10, 10-12, 12-14, 14-16, 16-20)
 *      - Meilleures notes : tableau hiérarchique par classe
 *        (Matricule | Nom | Classe | Note | Appréciation)
 *
 *   2. Statistiques des moyennes
 *      - Taux de réussite (sur les moyennes)
 *      - Intervalle des moyennes
 *      - Meilleures moyennes (avec filtre top 3, top 5, par classe, par niveau)
 *
 * Compatible primaire, secondaire. Maternelle = qualitatif.
 * ============================================================================
 */

import { useState, useEffect, useCallback, useMemo, useRef } from 'react';
import {
  BarChart3, Loader2, Download, TrendingUp, Users,
  Target, Trophy, Filter,
} from 'lucide-react';
import { ModuleContainer } from '@/components/modules/blueprint';
import { Button } from '@/components/ui/button';
import { Badge } from '@/components/ui/badge';
import { useModuleContext } from '@/hooks/useModuleContext';
import { useSchoolLevel } from '@/hooks/useSchoolLevel';
import { institutionalExamsService } from '@/services/institutional-exams.service';
import apiClient from '@/lib/api/client';
import { EXAMS_SUB_MODULES } from '@/app/app/exams/sub-modules';
import { useExamSubModules, useExamScope } from '@/app/app/exams/layout';
import { filterClassesForLevel } from '@/app/app/exams/level-isolation';
import { translateClassName } from '@/lib/pedagogy/class-name-en';
import { translatePeriodName, enComponentForCode } from '@/lib/exam-anglophone-config';
import { cn } from '@/lib/utils';
import {
  Table, TableBody, TableCell, TableHead, TableHeader, TableRow,
} from '@/components/ui/table';

// ─── Pedagogical ordering ─────────────────────────────────────────────────
const PEDAGOGICAL_ORDER = ['CI', 'CP', 'CE1', 'CE2', 'CM1', 'CM2', '6E', '5E', '4E', '3E', '2NDE', '1ERE', 'TERM'];
const pedagogicalSortIndex = (name: string): number => {
  const upper = (name || '').toUpperCase().trim();
  for (let i = 0; i < PEDAGOGICAL_ORDER.length; i++) {
    if (upper.startsWith(PEDAGOGICAL_ORDER[i])) return i;
  }
  return PEDAGOGICAL_ORDER.length;
};

// ─── Grade intervals ──────────────────────────────────────────────────────
const INTERVALS = [
  { label: '0 — 3', min: 0, max: 3 },
  { label: '3 — 7', min: 3, max: 7 },
  { label: '7 — 9', min: 7, max: 9 },
  { label: '9 — 10', min: 9, max: 10 },
  { label: '10 — 12', min: 10, max: 12 },
  { label: '12 — 14', min: 12, max: 14 },
  { label: '14 — 16', min: 14, max: 16 },
  { label: '16 — 20', min: 16, max: 20 },
];

type MainTab = 'notes' | 'moyennes';
type SubTab = 'taux-reussite' | 'intervalle' | 'meilleurs';
type StatMode = 'evaluation' | 'trimestriel' | 'annuel';

export default function StatsWorkspace() {
  const { academicYear } = useModuleContext();
  const { availableLevels } = useSchoolLevel();
  const { language: scopeLang, levelCode: scopeLevel } = useExamScope();
  const isMaternelle = scopeLevel === 'MATERNELLE';
  const isEN = scopeLang === 'EN';

  // ⭐ Dériver schoolLevelUuid depuis scopeLevel (même pattern que bulletins)
  const activeLevel = useMemo(() => {
    if (!scopeLevel) return null;
    return (availableLevels || []).find((l: any) => (l.code || '').toUpperCase() === scopeLevel && l.id !== 'ALL');
  }, [availableLevels, scopeLevel]);
  const schoolLevelUuid = activeLevel?.schoolLevelId || activeLevel?.id;

  const [mainTab, setMainTab] = useState<MainTab>('notes');
  const [subTab, setSubTab] = useState<SubTab>('taux-reussite');
  const [statMode, setStatMode] = useState<StatMode>('evaluation');
  const [classes, setClasses] = useState<any[]>([]);
  const [periods, setPeriods] = useState<any[]>([]);
  const [evalTypes, setEvalTypes] = useState<any[]>([]);
  const [selectedClassId, setSelectedClassId] = useState<string>('');
  const [selectedPeriodId, setSelectedPeriodId] = useState<string>('');
  const [selectedEvalTypeId, setSelectedEvalTypeId] = useState<string>('');
  const [topN, setTopN] = useState<number>(3);
  const [loading, setLoading] = useState(false);
  const [generatingPdf, setGeneratingPdf] = useState(false);

  // Data
  const [subjects, setSubjects] = useState<any[]>([]);
  const [gradeData, setGradeData] = useState<Record<string, any[]>>({}); // subjectId → grades[]

  const subModules = useExamSubModules(EXAMS_SUB_MODULES);
  const examScope = useExamScope();

  // ── Load classes ──
  useEffect(() => {
    if (!academicYear?.id || !schoolLevelUuid) return;
    (async () => {
      try {
        const res = await fetch(`/api/all-classes?academicYearId=${academicYear.id}`, { credentials: 'include' });
        if (res.ok) {
          const data = await res.json();
          const all = Array.isArray(data) ? data : [];
          const filtered = filterClassesForLevel(all, schoolLevelUuid, scopeLang);
          filtered.sort((a: any, b: any) => {
            const idxA = pedagogicalSortIndex(a.name);
            const idxB = pedagogicalSortIndex(b.name);
            return idxA !== idxB ? idxA - idxB : (a.name || '').localeCompare(b.name || '', 'fr');
          });
          setClasses(filtered);
          if (filtered.length > 0) setSelectedClassId(filtered[0].id);
        }
      } catch { setClasses([]); }
    })();
  }, [academicYear?.id, schoolLevelUuid, scopeLang]);

  // ── Load periods ──
  useEffect(() => {
    if (!academicYear?.id) return;
    (async () => {
      try {
        const res = await fetch(`/api/settings/academic-years/${academicYear.id}/periods`, { credentials: 'include' });
        if (res.ok) {
          const data = await res.json();
          const list = Array.isArray(data) ? data : (data?.items || []);
          setPeriods(list);
          if (list.length > 0) setSelectedPeriodId(list[0].id);
        }
      } catch { setPeriods([]); }
    })();
  }, [academicYear?.id]);

  // ── Load evaluation types ──
  //    ⭐ FIX FUITE 2026-12-15 : la table evaluation_types mélange types FR et
  //    EN sans colonne langue — le sélecteur ne propose QUE les types de la
  //    piste active (codes EN reconnus par enComponentForCode).
  useEffect(() => {
    if (!schoolLevelUuid) return;
    (async () => {
      try {
        const types = await institutionalExamsService.getEvaluationTypes(schoolLevelUuid);
        const list = (Array.isArray(types) ? types : []).filter((t: any) => {
          const isEnType = enComponentForCode(t.code || '') !== null;
          return scopeLang === 'EN' ? isEnType : !isEnType;
        });
        setEvalTypes(list);
        // ⭐ FIX 2026-09-29 — première évaluation sélectionnée par défaut
        // (exigence promoteur : « la première évaluation soit sélectionnée
        // par défaut pour n'importe quel niveau scolaire »).
        if (list.length > 0 && !selectedEvalTypeId) setSelectedEvalTypeId(list[0].id);
      } catch { setEvalTypes([]); }
    })();
  }, [schoolLevelUuid, selectedEvalTypeId, scopeLang]);

  // ── Load stats data ──
  //    ⭐ FIX 2026-09-29 — stats annuelles ≠ stats trimestrielles :
  //    Avant : tous les modes filtraient par `period?.id === selectedPeriodId`,
  //    donc stats annuelles == stats trimestrielles (bug). Désormais :
  //      • « evaluation »  → filtre par period + eval type (1 évaluation)
  //      • « trimestriel » → filtre par period uniquement (toutes eval types)
  //      • « annuel »       → AUCUN filtre période (regroupe les 3 trimestres)
  const loadStats = useCallback(async () => {
    if (!selectedClassId || !academicYear?.id) return;
    if (statMode === 'evaluation' && !selectedEvalTypeId) return;
    if (statMode !== 'annuel' && !selectedPeriodId) return;
    setLoading(true);
    try {
      const evaluations = await institutionalExamsService.getEvaluations({
        academicYearId: academicYear.id,
        classId: selectedClassId,
        status: 'VALIDATED',
        // ⭐ FIX FUITE 2026-12-15 : piste du niveau actif (FR/EN)
        language: scopeLang || undefined,
      });
      let allEvals = Array.isArray(evaluations) ? evaluations : [];
      let filtered = allEvals;
      if (statMode === 'annuel') {
        // Toutes les évaluations de l'année (3 trimestres regroupés)
      } else {
        filtered = allEvals.filter((ev: any) => ev.period?.id === selectedPeriodId);
        if (statMode === 'evaluation') {
          filtered = filtered.filter((ev: any) => ev.evaluationType?.id === selectedEvalTypeId);
        }
      }
      // ⭐ 2026-09-30 — FIX fuite anglophone : si scopeLang est null, on exclut
      //    les évaluations explicitement anglophones (language='EN').
      //    ⭐ FIX FUITE 2026-12-15 : règle stricte — l'ancien filtre acceptait
      //    lang === 'FR' sur la piste EN (fuite des matières FR en EN).
      const langFiltered = scopeLang
        ? filtered.filter((ev: any) => {
            const subjLang = ev.subject?.language?.toUpperCase?.() || null;
            return !subjLang || subjLang === scopeLang;
          })
        : filtered.filter((ev: any) => {
            const subjLang = ev.subject?.language?.toUpperCase?.() || null;
            return !subjLang || subjLang === 'FR';
          });

      const subjList: any[] = [];
      const seenIds = new Set<string>();
      for (const ev of langFiltered) {
        if (ev.subject?.id && !seenIds.has(ev.subject.id)) {
          subjList.push({ id: ev.subject.id, name: ev.subject.name, coefficient: ev.subject.coefficient ?? 1 });
          seenIds.add(ev.subject.id);
        }
      }
      setSubjects(subjList);

      const sheetsMap = await institutionalExamsService
        .getGradingSheetsBatch(langFiltered.map((ev: any) => ev.id))
        .catch(() => ({}));

      const gradeMap: Record<string, any[]> = {};
      for (const ev of langFiltered) {
        const grades = sheetsMap[ev.id] || [];
        const subjectId = ev.subject?.id;
        if (!subjectId) continue;
        if (!gradeMap[subjectId]) gradeMap[subjectId] = [];
        gradeMap[subjectId].push(...grades);
      }
      setGradeData(gradeMap);
    } catch (err) {
      console.error('Stats load error:', err);
      setSubjects([]);
      setGradeData({});
    } finally {
      setLoading(false);
    }
  }, [selectedClassId, selectedPeriodId, selectedEvalTypeId, academicYear?.id, statMode, scopeLang]);

  useEffect(() => { loadStats(); }, [loadStats]);

  // ── Compute: Per-student per-subject averages (used for taux de réussite ──
  //    and intervalle when mode = trimestriel/annuel)
  //    ⭐ FIX 2026-09-29 — agrège les notes par élève pour ne pas compter
  //    4 notes du même élève comme 4 élèves distincts.
  //    En mode « evaluation » : 1 note par élève → pas d'agrégation nécessaire.
  //    En mode « trimestriel »/« annuel » : N notes par élève → on prend la
  //    moyenne arithmétique des notes (somme / nombre de notes non absentes).
  const subjectStudentAverages = useMemo(() => {
    const map: Record<string, Array<{ studentId: string; matricule: string; name: string; gender?: string; average: number }>> = {};
    for (const subj of subjects) {
      const grades = gradeData[subj.id] || [];
      const byStudent = new Map<string, { studentId: string; matricule: string; name: string; gender?: string; sum: number; count: number }>();
      for (const g of grades) {
        if (g.isAbsent || typeof g.score !== 'number') continue;
        if (!byStudent.has(g.studentId)) {
          byStudent.set(g.studentId, {
            studentId: g.studentId,
            matricule: g.matricule || '',
            name: g.studentName || '',
            gender: g.gender,
            sum: 0,
            count: 0,
          });
        }
        const st = byStudent.get(g.studentId)!;
        st.sum += Number(g.score);
        st.count += 1;
      }
      map[subj.id] = Array.from(byStudent.values()).map(st => ({
        studentId: st.studentId,
        matricule: st.matricule,
        name: st.name,
        gender: st.gender,
        average: st.count > 0 ? st.sum / st.count : 0,
      }));
    }
    return map;
  }, [subjects, gradeData]);

  // ── Compute: Taux de réussite (per subject, aggregated by student) ──
  //    ⭐ FIX 2026-09-29 — utilise la moyenne par élève par matière (plus
  //    1 entrée = 1 élève, pas 1 note). Cohérent en trimestriel/annuel.
  const successRateData = useMemo(() => {
    return subjects.map(subj => {
      const students = subjectStudentAverages[subj.id] || [];
      const present = students; // tous ont au moins 1 note
      const boys = present.filter((s) => s.gender === 'M');
      const girls = present.filter((s) => s.gender === 'F' || s.gender === 'FEMALE');
      const admitted = present.filter((s) => s.average >= 10);
      const admittedBoys = admitted.filter((s) => s.gender === 'M');
      const admittedGirls = admitted.filter((s) => s.gender === 'F' || s.gender === 'FEMALE');
      const total = present.length;
      const passRate = total > 0 ? (admitted.length / total) * 100 : 0;
      const failRate = total > 0 ? ((total - admitted.length) / total) * 100 : 0;
      return {
        subjectName: subj.name,
        present: { boys: boys.length, girls: girls.length, total },
        admitted: { boys: admittedBoys.length, girls: admittedGirls.length, total: admitted.length },
        passRate: {
          boys: boys.length > 0 ? (admittedBoys.length / boys.length) * 100 : 0,
          girls: girls.length > 0 ? (admittedGirls.length / girls.length) * 100 : 0,
          total: passRate,
        },
        failRate: {
          boys: boys.length > 0 ? ((boys.length - admittedBoys.length) / boys.length) * 100 : 0,
          girls: girls.length > 0 ? ((girls.length - admittedGirls.length) / girls.length) * 100 : 0,
          total: failRate,
        },
      };
    });
  }, [subjects, subjectStudentAverages]);

  // ── Compute: Intervalle des notes (per subject, aggregated by student) ──
  const intervalData = useMemo(() => {
    return subjects.map(subj => {
      const students = subjectStudentAverages[subj.id] || [];
      const present = students; // tous ont une moyenne
      const counts = INTERVALS.map(interval => {
        const count = present.filter(s => {
          const score = s.average;
          return score >= interval.min && (interval.max === 20 ? score <= interval.max : score < interval.max);
        }).length;
        return { label: interval.label, count };
      });
      return { subjectName: subj.name, effectif: present.length, intervals: counts };
    });
  }, [subjects, subjectStudentAverages]);

  // ── Compute: Meilleures notes (all subjects, top N) ──
  const bestNotesData = useMemo(() => {
    const allNotes: any[] = [];
    for (const subj of subjects) {
      const grades = gradeData[subj.id] || [];
      for (const g of grades) {
        if (!g.isAbsent && typeof g.score === 'number') {
          allNotes.push({
            matricule: g.matricule || '',
            name: g.studentName || '',
            className: classes.find(c => c.id === selectedClassId)?.name || '',
            subject: subj.name,
            score: Number(g.score),
            appreciation: g.score >= 16 ? 'Très Bien' : g.score >= 14 ? 'Bien' : g.score >= 12 ? 'Assez Bien' : g.score >= 10 ? 'Passable' : 'Insuffisant',
          });
        }
      }
    }
    return allNotes.sort((a, b) => b.score - a.score).slice(0, topN * subjects.length || 20);
  }, [subjects, gradeData, topN, classes, selectedClassId]);

  // ── Compute: Moyennes par élève (for moyennes tabs) ──
  const studentAverages = useMemo(() => {
    const studentMap = new Map<string, { id: string; matricule: string; name: string; gender?: string; scores: number[]; coefs: number[]; moyenne: number | null }>();
    for (const subj of subjects) {
      const grades = gradeData[subj.id] || [];
      const coef = subj.coefficient ?? 1;
      for (const g of grades) {
        if (g.isAbsent || typeof g.score !== 'number') continue;
        if (!studentMap.has(g.studentId)) {
          studentMap.set(g.studentId, {
            id: g.studentId,
            matricule: g.matricule || '',
            name: g.studentName || '',
            gender: g.gender,
            scores: [],
            coefs: [],
            moyenne: null,
          });
        }
        const st = studentMap.get(g.studentId)!;
        st.scores.push(Number(g.score));
        st.coefs.push(coef);
      }
    }
    const rows = Array.from(studentMap.values());
    for (const st of rows) {
      const total = st.scores.reduce((sum, s, i) => sum + s * st.coefs[i], 0);
      const totalCoef = st.coefs.reduce((sum, c) => sum + c, 0);
      st.moyenne = totalCoef > 0 ? total / totalCoef : null;
    }
    return rows.sort((a, b) => (b.moyenne ?? -1) - (a.moyenne ?? -1));
  }, [subjects, gradeData]);

  // ── Compute: Taux de réussite des moyennes ──
  const moyennesSuccessData = useMemo(() => {
    const total = studentAverages.length;
    const boys = studentAverages.filter(s => s.gender === 'M');
    const girls = studentAverages.filter(s => s.gender === 'F' || s.gender === 'FEMALE');
    const admitted = studentAverages.filter(s => s.moyenne !== null && s.moyenne >= 10);
    const admittedBoys = admitted.filter(s => s.gender === 'M');
    const admittedGirls = admitted.filter(s => s.gender === 'F' || s.gender === 'FEMALE');
    return [{
      subjectName: 'Moyenne générale',
      present: { boys: boys.length, girls: girls.length, total },
      admitted: { boys: admittedBoys.length, girls: admittedGirls.length, total: admitted.length },
      passRate: {
        boys: boys.length > 0 ? (admittedBoys.length / boys.length) * 100 : 0,
        girls: girls.length > 0 ? (admittedGirls.length / girls.length) * 100 : 0,
        total: total > 0 ? (admitted.length / total) * 100 : 0,
      },
      failRate: {
        boys: boys.length > 0 ? ((boys.length - admittedBoys.length) / boys.length) * 100 : 0,
        girls: girls.length > 0 ? ((girls.length - admittedGirls.length) / girls.length) * 100 : 0,
        total: total > 0 ? ((total - admitted.length) / total) * 100 : 0,
      },
    }];
  }, [studentAverages]);

  // ── Compute: Intervalle des moyennes ──
  const moyennesIntervalData = useMemo(() => {
    const present = studentAverages.filter(s => s.moyenne !== null);
    const counts = INTERVALS.map(interval => {
      const count = present.filter(s => {
        const moy = s.moyenne!;
        return moy >= interval.min && (interval.max === 20 ? moy <= interval.max : moy < interval.max);
      }).length;
      return { label: interval.label, count };
    });
    return [{ subjectName: 'Moyenne générale', effectif: present.length, intervals: counts }];
  }, [studentAverages]);

  const selectedClassName = classes.find(c => c.id === selectedClassId)?.name || '';
  // ⭐ En mode annuel : on ajoute le libellé « Année scolaire » pour bien
  //    distinguer les stats annuelles des stats trimestrielles
  const periodLabel = statMode === 'annuel' ? (academicYear?.label || 'Année scolaire') : (
    periods.find(p => p.id === selectedPeriodId)?.name || ''
  );
  const scopeLabel = `${selectedClassName} — ${periodLabel}`;

  // ── Generate PDF (calls backend /institutional-exams/pv-stats-promotion/statistiques) ──
  //    A4 paysage + en-tête officiel + tableau selon subTab + pied de page.
  const handleGeneratePdf = async () => {
    if (!selectedClassId || subjects.length === 0) {
      alert('Veuillez sélectionner une classe et avoir des données à exporter.');
      return;
    }
    setGeneratingPdf(true);
    try {
      const payload = {
        academicYearName: academicYear?.label || '',
        periodName: periodLabel,
        className: selectedClassName,
        statMode,
        mainTab,
        subTab,
        subjects: subjects.map((s: any) => ({
          id: s.id,
          name: s.name,
          abbreviation: s.abbreviation || null,
          code: s.code || null,
          coefficient: s.coefficient ?? 1,
        })),
        successRateRows: (mainTab === 'notes' ? successRateData : moyennesSuccessData),
        intervalRows: (mainTab === 'notes' ? intervalData : moyennesIntervalData),
        bestRows: mainTab === 'notes' ? bestNotesData.slice(0, topN) : studentAverages.slice(0, topN).map(s => ({
          matricule: s.matricule || '',
          name: s.name,
          className: selectedClassName,
          score: s.moyenne ?? 0,
          appreciation: s.moyenne !== null && s.moyenne >= 16 ? 'Très Bien'
            : s.moyenne !== null && s.moyenne >= 14 ? 'Bien'
            : s.moyenne !== null && s.moyenne >= 12 ? 'Assez Bien'
            : s.moyenne !== null && s.moyenne >= 10 ? 'Passable'
            : 'Insuffisant',
        })),
        topN,
        scopeLang: scopeLang || 'FR',
        scopeLevel: scopeLevel || null,
      };

      // ⭐ 2026-09-30 — FIX : utiliser apiClient (axios avec baseURL) au lieu de
      //    fetch (qui allait vers Next.js au lieu du backend → pas de route BFF
      //    → 404 → "Échec de chargement du document PDF").
      const response = await apiClient.post('/institutional-exams/pv-stats-promotion/statistiques', payload, {
        responseType: 'blob',
        timeout: 120000,
      });
      const blob = new Blob([response.data], { type: 'application/pdf' });
      const url = window.URL.createObjectURL(blob);
      const link = document.createElement('a');
      link.href = url;
      const safeClass = selectedClassName.replace(/\s+/g, '_').replace(/[^\w\-]/g, '');
      const prefix = statMode === 'annuel' ? 'stats_annuel' : statMode === 'trimestriel' ? 'stats_trimestriel' : 'stats_evaluation';
      link.download = `${prefix}_${subTab}_${safeClass}.pdf`;
      document.body.appendChild(link);
      link.click();
      document.body.removeChild(link);
      window.URL.revokeObjectURL(url);
    } catch (err: any) {
      alert('Erreur lors de la génération du PDF: ' + err.message);
    } finally {
      setGeneratingPdf(false);
    }
  };

  return (
    <ModuleContainer
      header={{ title: isEN ? 'Statistics' : 'Statistiques', description: isEN ? 'Grade and average statistics' : 'Statistiques des notes et des moyennes', icon: 'barChart3' }}
      subModules={{ modules: subModules, activeModuleId: 'analytics' }}
      content={{
        layout: 'full',
        children: (
      <div className="space-y-4">
        {/* Main tabs */}
        <div className="flex gap-1 border-b border-slate-200">
          {[
            { id: 'notes' as MainTab, label: isEN ? 'Grades Statistics' : 'Statistiques des notes', icon: BarChart3 },
            { id: 'moyennes' as MainTab, label: isEN ? 'Averages Statistics' : 'Statistiques des moyennes', icon: TrendingUp },
          ].map(tab => (
            <button
              key={tab.id}
              onClick={() => setMainTab(tab.id)}
              className={cn(
                'px-4 py-2 text-sm font-medium border-b-2 transition-colors flex items-center gap-2',
                mainTab === tab.id ? 'border-blue-700 text-blue-700' : 'border-transparent text-slate-500 hover:text-slate-700',
              )}
            >
              <tab.icon className="w-4 h-4" /> {tab.label}
            </button>
          ))}
        </div>

        {/* Sub tabs */}
        <div className="flex gap-1 border-b border-slate-200">
          {[
            { id: 'taux-reussite' as SubTab, label: isEN ? 'Success rate' : 'Taux de réussite', icon: Target },
            { id: 'intervalle' as SubTab, label: isEN ? 'Grades interval' : 'Intervalle', icon: BarChart3 },
            { id: 'meilleurs' as SubTab, label: isEN ? (mainTab === 'notes' ? 'Top grades' : 'Top averages') : (mainTab === 'notes' ? 'Meilleures notes' : 'Meilleures moyennes'), icon: Trophy },
          ].map(tab => (
            <button
              key={tab.id}
              onClick={() => setSubTab(tab.id)}
              className={cn(
                'px-3 py-1.5 text-xs font-medium border-b-2 transition-colors flex items-center gap-1',
                subTab === tab.id ? 'border-blue-600 text-blue-600' : 'border-transparent text-slate-400 hover:text-slate-600',
              )}
            >
              <tab.icon className="w-3 h-3" /> {tab.label}
            </button>
          ))}
        </div>

        {/* Selectors */}
        <div className="flex flex-wrap gap-3 items-end bg-white rounded-lg border border-slate-200 p-3">
          <div>
            <label className="block text-xs font-medium text-slate-600 mb-1">{isEN ? 'Class' : 'Classe'}</label>
            <select value={selectedClassId} onChange={e => setSelectedClassId(e.target.value)} className="px-3 py-2 text-sm border border-slate-300 rounded-lg min-w-[150px]">
              <option value="">—</option>
              {classes.map(c => <option key={c.id} value={c.id}>{isEN ? translateClassName(c.name) : c.name}</option>)}
            </select>
          </div>
          {/* ⭐ FIX 2026-09-29 — sélecteur période masqué en mode annuel
              (regroupe déjà les 3 trimestres, pas de sens à filtrer) */}
          {statMode !== 'annuel' && (
            <div>
              <label className="block text-xs font-medium text-slate-600 mb-1">{isEN ? 'Term' : 'Période'}</label>
              <select value={selectedPeriodId} onChange={e => setSelectedPeriodId(e.target.value)} className="px-3 py-2 text-sm border border-slate-300 rounded-lg min-w-[150px]">
                <option value="">—</option>
                {periods.map(p => <option key={p.id} value={p.id}>{isEN ? translatePeriodName(p.name, 'EN') : p.name}</option>)}
              </select>
            </div>
          )}
          <div>
            <label className="block text-xs font-medium text-slate-600 mb-1">{isEN ? 'Data' : 'Données'}</label>
            <select value={statMode} onChange={e => setStatMode(e.target.value as StatMode)} className="px-3 py-2 text-sm border border-slate-300 rounded-lg min-w-[150px]">
              <option value="evaluation">{isEN ? 'Evaluation' : 'Évaluation'}</option>
              <option value="trimestriel">{isEN ? 'Termly' : 'Trimestriel'}</option>
              <option value="annuel">{isEN ? 'Annual' : 'Annuel'}</option>
            </select>
          </div>
          {statMode === 'evaluation' && (
            <div>
              <label className="block text-xs font-medium text-slate-600 mb-1">{isEN ? 'Evaluation' : 'Évaluation'}</label>
              <select value={selectedEvalTypeId} onChange={e => setSelectedEvalTypeId(e.target.value)} className="px-3 py-2 text-sm border border-slate-300 rounded-lg min-w-[150px]">
                <option value="">—</option>
                {evalTypes.map(t => <option key={t.id} value={t.id}>{t.name}</option>)}
              </select>
            </div>
          )}
          {subTab === 'meilleurs' && (
            <div>
              <label className="block text-xs font-medium text-slate-600 mb-1">Top</label>
              <select value={topN} onChange={e => setTopN(Number(e.target.value))} className="px-3 py-2 text-sm border border-slate-300 rounded-lg min-w-[80px]">
                <option value={3}>3</option>
                <option value={5}>5</option>
                <option value={10}>10</option>
                <option value={20}>20</option>
              </select>
            </div>
          )}
        </div>

        {loading ? (
          <div className="flex items-center justify-center py-12"><Loader2 className="w-8 h-8 animate-spin text-blue-600" /></div>
        ) : (
          <>
            {/* ═══ TAUX DE RÉUSSITE ═══ */}
            {subTab === 'taux-reussite' && (
              <div className="space-y-4">
                {/* Tableau */}
                <div className="bg-white rounded-lg border border-slate-200 overflow-x-auto">
                  <div className="px-4 py-2 bg-slate-50 border-b border-slate-200">
                    <h3 className="text-sm font-bold text-slate-900">
                      {isEN ? 'Success rate' : 'Taux de réussite'} — {scopeLabel}
                    </h3>
                  </div>
                  <Table>
                    <TableHeader>
                      <TableRow className="bg-slate-100">
                        <TableHead className="text-xs" rowSpan={2}>{isEN ? 'Subject' : 'Matière'}</TableHead>
                        <TableHead className="text-xs text-center" colSpan={3}>{isEN ? 'Present' : 'Effectif présents'}</TableHead>
                        <TableHead className="text-xs text-center" colSpan={3}>{isEN ? 'Admitted' : 'Total admis'}</TableHead>
                        <TableHead className="text-xs text-center" colSpan={3}>{isEN ? '% Pass' : '% Réussite'}</TableHead>
                        <TableHead className="text-xs text-center" colSpan={3}>{isEN ? '% Fail' : '% Échec'}</TableHead>
                      </TableRow>
                      <TableRow className="bg-slate-100">
                        {[0,1,2].map(i => <TableHead key={`p${i}`} className="text-[10px] text-center">{['G','F','T'][i]}</TableHead>)}
                        {[0,1,2].map(i => <TableHead key={`a${i}`} className="text-[10px] text-center">{['G','F','T'][i]}</TableHead>)}
                        {[0,1,2].map(i => <TableHead key={`r${i}`} className="text-[10px] text-center">{['G','F','T'][i]}</TableHead>)}
                        {[0,1,2].map(i => <TableHead key={`f${i}`} className="text-[10px] text-center">{['G','F','T'][i]}</TableHead>)}
                      </TableRow>
                    </TableHeader>
                    <TableBody>
                      {(mainTab === 'notes' ? successRateData : moyennesSuccessData).map((row, idx) => (
                        <TableRow key={idx} className={idx % 2 === 1 ? 'bg-slate-50/60' : undefined}>
                          <TableCell className="text-xs font-medium">{row.subjectName}</TableCell>
                          <TableCell className="text-xs text-center">{row.present.boys}</TableCell>
                          <TableCell className="text-xs text-center">{row.present.girls}</TableCell>
                          <TableCell className="text-xs text-center font-bold">{row.present.total}</TableCell>
                          <TableCell className="text-xs text-center">{row.admitted.boys}</TableCell>
                          <TableCell className="text-xs text-center">{row.admitted.girls}</TableCell>
                          <TableCell className="text-xs text-center font-bold text-emerald-700">{row.admitted.total}</TableCell>
                          <TableCell className="text-xs text-center">{row.passRate.boys.toFixed(1)}%</TableCell>
                          <TableCell className="text-xs text-center">{row.passRate.girls.toFixed(1)}%</TableCell>
                          <TableCell className="text-xs text-center font-bold text-emerald-700">{row.passRate.total.toFixed(1)}%</TableCell>
                          <TableCell className="text-xs text-center">{row.failRate.boys.toFixed(1)}%</TableCell>
                          <TableCell className="text-xs text-center">{row.failRate.girls.toFixed(1)}%</TableCell>
                          <TableCell className="text-xs text-center font-bold text-red-600">{row.failRate.total.toFixed(1)}%</TableCell>
                        </TableRow>
                      ))}
                    </TableBody>
                  </Table>
                </div>

                {/* Graphique : barres nombre d'admis par matière */}
                <div className="bg-white rounded-lg border border-slate-200 p-4">
                  <h3 className="text-sm font-bold text-slate-900 mb-3">
                    {isEN ? 'Chart — Number of admitted by subject' : 'Graphique — Nombre d\'admis par matière'}
                  </h3>
                  <div className="flex items-end gap-2 h-48 border-b border-slate-200 pb-1">
                    {(mainTab === 'notes' ? successRateData : moyennesSuccessData).map((row, idx) => {
                      const maxAdmitted = Math.max(...(mainTab === 'notes' ? successRateData : moyennesSuccessData).map(r => r.admitted.total), 1);
                      const heightPct = (row.admitted.total / maxAdmitted) * 100;
                      return (
                        <div key={idx} className="flex-1 flex flex-col items-center gap-1">
                          <div className="text-[9px] font-bold text-slate-700">{row.admitted.total}</div>
                          <div
                            className="w-full bg-blue-500 rounded-t transition-all hover:bg-blue-600"
                            style={{ height: `${heightPct}%`, minHeight: '4px' }}
                            title={`${row.subjectName}: ${row.admitted.total} admis`}
                          />
                          <div className="text-[8px] text-slate-500 text-center truncate w-full" style={{ maxWidth: '60px' }}>
                            {row.subjectName.length > 8 ? row.subjectName.substring(0, 7) + '…' : row.subjectName}
                          </div>
                        </div>
                      );
                    })}
                  </div>
                  <div className="text-[10px] text-slate-400 mt-1 text-center">
                    {isEN ? 'Y-axis: number of admitted · X-axis: subjects' : 'Ordonnée : nombre d\'admis · Abscisse : matières'}
                  </div>
                </div>
              </div>
            )}

            {/* ═══ INTERVALLE DES NOTES / MOYENNES ═══ */}
            {subTab === 'intervalle' && (
              <div className="bg-white rounded-lg border border-slate-200 overflow-x-auto">
                <div className="px-4 py-2 bg-slate-50 border-b border-slate-200">
                  <h3 className="text-sm font-bold text-slate-900">
                    {mainTab === 'notes' ? (isEN ? 'Grades interval' : 'Intervalle des notes') : (isEN ? 'Averages interval' : 'Intervalle des moyennes')} — {scopeLabel}
                  </h3>
                </div>
                <Table>
                  <TableHeader>
                    <TableRow className="bg-slate-100">
                      <TableHead className="text-xs">{isEN ? 'Subject' : 'Matière'}</TableHead>
                      <TableHead className="text-xs text-center">{isEN ? 'Total' : 'Effectif'}</TableHead>
                      <TableHead className="text-xs text-center">{isEN ? 'Present' : 'Présents'}</TableHead>
                      {INTERVALS.map(intr => (
                        <TableHead key={intr.label} className="text-xs text-center">{intr.label}</TableHead>
                      ))}
                    </TableRow>
                  </TableHeader>
                  <TableBody>
                    {(mainTab === 'notes' ? intervalData : moyennesIntervalData).map((row, idx) => (
                      <TableRow key={idx} className={idx % 2 === 1 ? 'bg-slate-50/60' : undefined}>
                        <TableCell className="text-xs font-medium">{row.subjectName}</TableCell>
                        <TableCell className="text-xs text-center font-bold">{row.effectif}</TableCell>
                        <TableCell className="text-xs text-center">{row.effectif}</TableCell>
                        {row.intervals.map((intr, i) => (
                          <TableCell key={i} className="text-xs text-center">
                            <span className={cn('font-semibold', intr.count > 0 ? 'text-slate-900' : 'text-slate-400')}>
                              {intr.count}
                            </span>
                          </TableCell>
                        ))}
                      </TableRow>
                    ))}
                  </TableBody>
                </Table>
              </div>
            )}

            {/* ═══ MEILLEURES NOTES / MOYENNES ═══ */}
            {subTab === 'meilleurs' && (
              <div className="bg-white rounded-lg border border-slate-200 overflow-x-auto">
                <div className="px-4 py-2 bg-slate-50 border-b border-slate-200 flex items-center justify-between">
                  <h3 className="text-sm font-bold text-slate-900">
                    {mainTab === 'notes' ? (isEN ? 'Top grades' : 'Meilleures notes') : (isEN ? 'Top averages' : 'Meilleures moyennes')} — Top {topN}
                  </h3>
                  <Badge variant="outline" className="text-xs">
                    <Filter className="w-3 h-3 mr-1" />
                    {selectedClassName}
                  </Badge>
                </div>
                <Table>
                  <TableHeader>
                    <TableRow className="bg-slate-100">
                      <TableHead className="text-xs">Matricule</TableHead>
                      <TableHead className="text-xs">Nom</TableHead>
                      <TableHead className="text-xs">Classe</TableHead>
                      <TableHead className="text-xs text-center">{mainTab === 'notes' ? (isEN ? 'Grade' : 'Note') : (isEN ? 'Average' : 'Moyenne')}</TableHead>
                      <TableHead className="text-xs text-center">{isEN ? 'Appreciation' : 'Appréciation'}</TableHead>
                    </TableRow>
                  </TableHeader>
                  <TableBody>
                    {mainTab === 'notes' ? (
                      bestNotesData.slice(0, topN).map((row, idx) => (
                        <TableRow key={idx}>
                          <TableCell className="text-xs">{row.matricule || '—'}</TableCell>
                          <TableCell className="text-xs font-medium">{row.name}</TableCell>
                          <TableCell className="text-xs">{isEN ? translateClassName(row.className) : row.className}</TableCell>
                          <TableCell className="text-xs text-center font-bold text-emerald-700">{row.score.toFixed(2)}</TableCell>
                          <TableCell className="text-xs text-center">{row.appreciation}</TableCell>
                        </TableRow>
                      ))
                    ) : (
                      studentAverages.slice(0, topN).map((st, idx) => (
                        <TableRow key={st.id}>
                          <TableCell className="text-xs">{st.matricule || '—'}</TableCell>
                          <TableCell className="text-xs font-medium">{st.name}</TableCell>
                          <TableCell className="text-xs">{selectedClassName}</TableCell>
                          <TableCell className="text-xs text-center font-bold text-emerald-700">{st.moyenne?.toFixed(2) ?? '—'}</TableCell>
                          <TableCell className="text-xs text-center">
                            {isEN
                              ? (st.moyenne !== null && st.moyenne >= 90 ? 'Outstanding' : st.moyenne !== null && st.moyenne >= 80 ? 'Very Good' : st.moyenne !== null && st.moyenne >= 70 ? 'Good' : st.moyenne !== null && st.moyenne >= 60 ? 'Fair' : st.moyenne !== null && st.moyenne >= 50 ? 'Pass' : 'Weak')
                              : (st.moyenne !== null && st.moyenne >= 16 ? 'Très Bien' : st.moyenne !== null && st.moyenne >= 14 ? 'Bien' : st.moyenne !== null && st.moyenne >= 12 ? 'Assez Bien' : st.moyenne !== null && st.moyenne >= 10 ? 'Passable' : 'Insuffisant')
                            }
                          </TableCell>
                        </TableRow>
                      ))
                    )}
                    {(mainTab === 'notes' ? bestNotesData : studentAverages).length === 0 && (
                      <TableRow><TableCell colSpan={5} className="text-center text-slate-400 text-xs py-4">{isEN ? 'No data' : 'Aucune donnée'}</TableCell></TableRow>
                    )}
                  </TableBody>
                </Table>
              </div>
            )}

            {/* PDF button */}
            <div className="flex justify-end">
              <Button
                onClick={handleGeneratePdf}
                disabled={generatingPdf}
                className="bg-blue-600 hover:bg-blue-700 text-white"
              >
                {generatingPdf ? (
                  <Loader2 className="w-4 h-4 mr-2 animate-spin" />
                ) : (
                  <Download className="w-4 h-4 mr-2" />
                )}
                {generatingPdf ? (isEN ? 'Generating…' : 'Génération…') : (isEN ? 'Generate PDF' : 'Générer PDF')}
              </Button>
            </div>
          </>
        )}
      </div>
        ),
      }}
    />
  );
}
