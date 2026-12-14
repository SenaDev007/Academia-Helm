'use client';

/**
 * ============================================================================
 * EDUC MASTER IMPORT WORKSPACE — Interopérabilité > Importation Educmaster
 * (flux TEMPLATE — fichier officiel téléchargé depuis la plateforme EduMaster)
 * ============================================================================
 *
 * ⭐ 2026-12-10 — Flux EXACT demandé par la direction :
 *
 *   1. L'école TÉLÉCHARGE le template depuis la plateforme EduMaster
 *      (emp.educmaster.bj pour maternelle/primaire ;
 *      secondaire.educmaster.bj pour le secondaire). Ce fichier contient
 *      DÉJÀ la liste des élèves de
 *      la classe (noms + prénoms + matricules EduMaster), dans l'ordre
 *      EduMaster — primaire comme secondaire.
 *   2. L'utilisateur IMPORTE ce template dans Academia Helm SANS le modifier.
 *   3. Le système vérifie la classe : il compare la liste des élèves du
 *      fichier avec celle de notre base. La comparaison est INDULGENTE
 *      (matricule → nom exact → similarité Levenshtein) : elle ne bloque
 *      JAMAIS systématiquement. Les noms différents sont LISTÉS à
 *      l'utilisateur.
 *   4. Pour chaque nom discordant, l'utilisateur tranche :
 *        • « Le nom est bien écrit côté EduMaster » → NOTRE base de données
 *          est corrigée avec l'orthographe EduMaster (oui / non) ;
 *        • « Conserver le nom EduMaster tel quel » → rien n'est modifié
 *          (le fichier EduMaster n'est JAMAIS modifié : EduMaster rejetterait
 *          l'élève si son nom changeait).
 *   5. Un élève du fichier introuvable dans notre base peut être IGNORÉ :
 *      « Ignorer ce nom » ne SUPPRIME rien — le nom reste dans le fichier,
 *      sa ligne de notes restera simplement VIDE.
 *   6. Après validation, le système remplit LES NOTES dans le fichier
 *      uploadé EXACTEMENT (mêmes feuilles, mêmes lignes, MÊME ORDRE que
 *      EduMaster) et récupère au passage les MATRICULES EduMaster du
 *      template pour les enregistrer/mettre à jour dans le champ EduMaster
 *      de chaque élève validé de notre base.
 *   7. L'utilisateur télécharge le fichier rempli, prêt pour l'import dans
 *      la plateforme EduMaster.
 *
 * ⭐ Non disponible pour la maternelle (système qualitatif TS/S/PS).
 *
 * ⭐ Format secondaire : une feuille par matière (ANGLAIS, MATHS GENE, etc.)
 *    avec colonnes Matricule | Nom | Prénoms | Moy. interro | Devoir 1 | Devoir 2
 *
 * ⭐ Format primaire : une seule feuille "Notes - {Classe}" avec colonnes
 *    fusionnées par matière (Dictée, Math, etc.), chaque matière ayant 2
 *    colonnes : Note obtenue | Note perfectionnement
 * ============================================================================
 */

import { useState, useEffect, useMemo, useRef, Fragment } from 'react';
import {
  Loader2, Upload, FileSpreadsheet, AlertCircle, CheckCircle2,
  Download, ArrowRight, ArrowLeft, RefreshCw, Link2, Sparkles,
  Users, FileText, ListChecks, ShieldCheck, PenLine, EyeOff, HelpCircle,
} from 'lucide-react';
import { ModuleContainer } from '@/components/modules/blueprint';
import { Button } from '@/components/ui/button';
import { useModuleContext } from '@/hooks/useModuleContext';
import { useSchoolLevel } from '@/hooks/useSchoolLevel';
import apiClient from '@/lib/api/client';
import { EXAMS_SUB_MODULES } from '@/app/app/exams/sub-modules';
import { useExamSubModules, useExamScope } from '@/app/app/exams/layout';
import { filterClassesForLevel } from '@/app/app/exams/level-isolation';
import { cn } from '@/lib/utils';
import {
  Table, TableBody, TableCell, TableHead, TableHeader, TableRow,
} from '@/components/ui/table';

const PEDAGOGICAL_ORDER = ['CI', 'CP', 'CE1', 'CE2', 'CM1', 'CM2', '6E', '5E', '4E', '3E', '2NDE', '1ERE', 'TERM'];
const pedagogicalSortIndex = (name: string): number => {
  const upper = (name || '').toUpperCase().trim();
  for (let i = 0; i < PEDAGOGICAL_ORDER.length; i++) {
    if (upper.startsWith(PEDAGOGICAL_ORDER[i])) return i;
  }
  return PEDAGOGICAL_ORDER.length;
};

// ─── Types ──────────────────────────────────────────────────────────────

interface SheetInfo {
  name: string;
  subject?: string;
  columns: string[];
  rowCount: number;
}

interface ExcelStudent {
  row: number;
  sheetName: string;
  matricule: string;
  nom: string;
  prenoms: string;
  /** Toutes les lignes où l'élève apparaît (1 par feuille matière en secondaire). */
  occurrences?: Array<{ sheetName: string; row: number }>;
}

interface OurStudent {
  id: string;
  matricule: string;
  firstName: string;
  lastName: string;
  fullName: string;
}

interface MatchResult {
  excel: ExcelStudent;
  our: OurStudent | null;
  confidence: number;
  reason: string;
  manualValidated: boolean;
}

interface ParseResult {
  format: 'secondaire' | 'primaire';
  sheets: SheetInfo[];
  students: ExcelStudent[];
  warnings: string[];
}

interface MatchResponse {
  matches: MatchResult[];
  ourStudents: OurStudent[];
  unmatchedExcel: ExcelStudent[];
  unmatchedOur: OurStudent[];
}

/** Décision de l'utilisateur pour chaque ligne du template. */
type RowAction = 'match' | 'ignore';
type NameChoice = 'educmaster_correct' | 'keep_as_is';

interface RowDecision {
  action: RowAction;
  ourId?: string;
  /** Résolu uniquement quand les noms diffèrent (question oui / non). */
  nameChoice?: NameChoice;
}

interface FillSummary {
  filledStudents: number;
  ignoredStudents: number;
  nameCorrectionsApplied: number;
  educmasterMatriculesUpdated: number;
  correctionsDetail: Array<{ studentId: string; ancienNom: string; nouveauNom: string }>;
}

// ─── Helpers ────────────────────────────────────────────────────────────

function confidenceBadge(confidence: number): { cls: string; label: string } {
  if (confidence >= 0.95) return { cls: 'bg-emerald-100 text-emerald-700 border-emerald-300', label: 'Match exact' };
  if (confidence >= 0.85) return { cls: 'bg-blue-100 text-blue-700 border-blue-300', label: 'Match fort' };
  if (confidence >= 0.7) return { cls: 'bg-amber-100 text-amber-700 border-amber-300', label: 'Match probable' };
  if (confidence >= 0.6) return { cls: 'bg-orange-100 text-orange-700 border-orange-300', label: 'Match faible' };
  return { cls: 'bg-red-100 text-red-700 border-red-300', label: 'Aucun match' };
}

function reasonLabel(reason: string): string {
  const map: Record<string, string> = {
    'matricule': 'Matricule identique',
    'exact_name': 'Nom identique',
    'fuzzy_name_strong': 'Nom similaire (fort)',
    'fuzzy_name_weak': 'Nom similaire (faible)',
    'no_match': 'Aucun match',
  };
  return map[reason] || reason;
}

/** Clé stable d'une ligne (unique car le parse dédoublonne les élèves). */
function decisionKey(m: MatchResult): string {
  return `${m.excel.sheetName}|${m.excel.row}`;
}

/** Comparaison indulgente : accents, casse et espaces ignorés. */
function normName(s: string): string {
  return (s || '')
    .toLowerCase()
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/['-]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

/** Les noms EduMaster et notre base sont-ils écrits différemment ? */
function namesDiffer(m: MatchResult): boolean {
  if (!m.our) return false;
  return normName(m.excel.nom) !== normName(m.our.lastName)
    || normName(m.excel.prenoms) !== normName(m.our.firstName);
}

// ─── Component ──────────────────────────────────────────────────────────

type Step = 'upload' | 'mapping' | 'download';

export default function EducMasterImportWorkspace() {
  const { academicYear } = useModuleContext();
  const { availableLevels } = useSchoolLevel();
  const { language: scopeLang, levelCode: scopeLevel } = useExamScope();
  const isMaternelle = scopeLevel === 'MATERNELLE';

  // ⭐ 2026-12-14 — Domaine EduMaster selon le niveau (demande direction) :
  //    maternelle/primaire → emp.educmaster.bj ; secondaire →
  //    secondaire.educmaster.bj. Affiché dans les instructions de l'étape 1
  //    et dans la zone de téléversement.
  const educMasterHost = scopeLevel === 'SECONDAIRE'
    ? 'secondaire.educmaster.bj'
    : 'emp.educmaster.bj';
  const educMasterUrl = `https://${educMasterHost}`;

  const activeLevel = useMemo(() => {
    if (!scopeLevel) return null;
    return (availableLevels || []).find((l: any) => (l.code || '').toUpperCase() === scopeLevel && l.id !== 'ALL');
  }, [availableLevels, scopeLevel]);
  const schoolLevelUuid = activeLevel?.schoolLevelId || activeLevel?.id;

  const [classes, setClasses] = useState<any[]>([]);
  const [periods, setPeriods] = useState<any[]>([]);
  const [selectedClassId, setSelectedClassId] = useState<string>('');
  const [selectedPeriodId, setSelectedPeriodId] = useState<string>('');

  const [step, setStep] = useState<Step>('upload');
  const [parsing, setParsing] = useState(false);
  const [matching, setMatching] = useState(false);
  const [filling, setFilling] = useState(false);
  const [error, setError] = useState<string | null>(null);

  // Uploaded file
  const fileInputRef = useRef<HTMLInputElement>(null);
  const [uploadedFile, setUploadedFile] = useState<File | null>(null);
  const [uploadedFileName, setUploadedFileName] = useState<string>('');

  // Parse result
  const [parseResult, setParseResult] = useState<ParseResult | null>(null);

  // Match result
  const [matchResult, setMatchResult] = useState<MatchResponse | null>(null);

  // Décisions par ligne : { `${sheetName}|${row}` → RowDecision }
  const [decisions, setDecisions] = useState<Record<string, RowDecision>>({});

  // Résumé renvoyé par le backend (via l'en-tête X-Educ-Master-Summary)
  const [fillSummary, setFillSummary] = useState<FillSummary | null>(null);

  const subModules = useExamSubModules(EXAMS_SUB_MODULES);

  // Load classes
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
          if (filtered.length > 0 && !selectedClassId) setSelectedClassId(filtered[0].id);
        }
      } catch { setClasses([]); }
    })();
  }, [academicYear?.id, schoolLevelUuid, scopeLang]);

  // Load periods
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

  // ─── Step 1: handle file upload + parse ───────────────────────────────

  const handleFileSelect = (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    if (!file) return;
    setUploadedFile(file);
    setUploadedFileName(file.name);
    setError(null);
  };

  const parseUploadedFile = async () => {
    if (!uploadedFile) {
      setError('Veuillez sélectionner un fichier Excel.');
      return;
    }
    if (!selectedClassId || !academicYear?.id) {
      setError('Veuillez sélectionner une classe.');
      return;
    }
    setParsing(true);
    setError(null);
    try {
      // Read file as base64
      const base64 = await fileToBase64(uploadedFile);
      const response = await apiClient.post('/exams/educ-master/parse', {
        fileBase64: base64,
        fileName: uploadedFile.name,
        classId: selectedClassId,
        academicYearId: academicYear.id,
      });
      const result: ParseResult = response.data;
      setParseResult(result);

      // Auto-trigger match
      await matchStudents(result.students);
      setStep('mapping');
    } catch (err: any) {
      setError(err.response?.data?.error || err.message || 'Erreur lors du parsing');
    } finally {
      setParsing(false);
    }
  };

  const matchStudents = async (excelStudents: ExcelStudent[]) => {
    if (!selectedClassId || !academicYear?.id) return;
    setMatching(true);
    try {
      const response = await apiClient.post('/exams/educ-master/match', {
        classId: selectedClassId,
        academicYearId: academicYear.id,
        excelStudents,
      });
      setMatchResult(response.data);
      // ⭐ Décisions initiales INDULGENTES — rien ne bloque :
      //   • élève reconnu → correspondance pré-validée (par défaut le nom
      //     EduMaster est conservé tel quel) ;
      //   • élève introuvable → « Ignorer ce nom » (la ligne restera vide,
      //     le nom reste dans le fichier).
      const initial: Record<string, RowDecision> = {};
      for (const m of response.data.matches as MatchResult[]) {
        initial[decisionKey(m)] = m.our
          ? { action: 'match', ourId: m.our.id, nameChoice: 'keep_as_is' }
          : { action: 'ignore' };
      }
      setDecisions(initial);
    } catch (err: any) {
      setError(err.response?.data?.error || err.message || 'Erreur lors du matching');
    } finally {
      setMatching(false);
    }
  };

  // ─── Step 2: decision handlers ────────────────────────────────────────

  const setDecision = (key: string, patch: Partial<RowDecision>) => {
    setDecisions(prev => ({
      ...prev,
      [key]: { ...(prev[key] || { action: 'ignore' as RowAction }), ...patch },
    }));
  };

  const setOverride = (key: string, ourId: string) => {
    if (!ourId) {
      // Option « Ignorer ce nom » du menu déroulant
      setDecision(key, { action: 'ignore', ourId: undefined, nameChoice: undefined });
      return;
    }
    setDecision(key, { action: 'match', ourId, nameChoice: 'keep_as_is' });
  };

  // ─── Step 3: fill Excel and download ────────────────────────────────────

  const fillExcel = async () => {
    if (!uploadedFile || !selectedClassId || !academicYear?.id || !selectedPeriodId) {
      setError('Veuillez sélectionner une classe et une période.');
      return;
    }
    if (!matchResult) return;

    // Construction des décisions → payload
    const studentMapping: Record<string, string> = {};
    const rowMapping: Array<{ sheetName: string; row: number; matricule: string; studentId: string }> = [];
    const nameCorrections: Array<{ studentId: string; nom: string; prenoms: string }> = [];

    for (const m of matchResult.matches as MatchResult[]) {
      const d = decisions[decisionKey(m)];
      if (!d || d.action !== 'match' || !d.ourId) continue; // ignoré → ligne laissée vide
      studentMapping[m.excel.matricule || `${m.excel.nom}|${m.excel.prenoms}`] = d.ourId;
      // TOUTES les lignes du fichier où l'élève apparaît (1 par feuille
      // matière en secondaire) → ordre EduMaster rigoureusement respecté.
      const occs = m.excel.occurrences?.length
        ? m.excel.occurrences
        : [{ sheetName: m.excel.sheetName, row: m.excel.row }];
      for (const occ of occs) {
        rowMapping.push({
          sheetName: occ.sheetName,
          row: occ.row,
          matricule: m.excel.matricule,
          studentId: d.ourId,
        });
      }
      // Nom validé « bien écrit côté EduMaster » → corriger NOTRE base.
      if (d.nameChoice === 'educmaster_correct' && namesDiffer(m)) {
        nameCorrections.push({
          studentId: d.ourId,
          nom: m.excel.nom,
          prenoms: m.excel.prenoms,
        });
      }
    }

    if (rowMapping.length === 0) {
      setError('Aucun élève validé. Validez au moins une correspondance ou ignorez les lignes inconnues.');
      return;
    }

    setFilling(true);
    setError(null);
    try {
      const base64 = await fileToBase64(uploadedFile);
      const response = await apiClient.post('/exams/educ-master/fill', {
        fileBase64: base64,
        fileName: uploadedFile.name,
        classId: selectedClassId,
        academicYearId: academicYear.id,
        periodId: selectedPeriodId,
        level: scopeLevel || 'PRIMAIRE',
        studentMapping,
        rowMapping,
        nameCorrections,
      }, { responseType: 'blob', timeout: 120000 });

      // Résumé du remplissage (validés / ignorés / corrections / matricules)
      try {
        const raw = (response.headers as any)?.['x-educ-master-summary'];
        if (raw) setFillSummary(JSON.parse(decodeURIComponent(raw)));
      } catch { /* résumé optionnel — le récap local reste affiché */ }

      const blob = new Blob([response.data], { type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' });
      const url = window.URL.createObjectURL(blob);
      const link = document.createElement('a');
      link.href = url;
      const safeName = uploadedFile.name.replace(/\.xlsx$/i, '').replace(/[^\w\-]/g, '_');
      link.download = `${safeName}_rempli.xlsx`;
      document.body.appendChild(link);
      link.click();
      document.body.removeChild(link);
      window.URL.revokeObjectURL(url);
      setStep('download');
    } catch (err: any) {
      // Try to read error message from blob
      let errorMsg = err.message || 'Erreur lors du remplissage';
      if (err.response?.data instanceof Blob) {
        try {
          const text = await err.response.data.text();
          const json = JSON.parse(text);
          errorMsg = json.error || errorMsg;
        } catch { /* ignore */ }
      }
      setError(errorMsg);
    } finally {
      setFilling(false);
    }
  };

  const reset = () => {
    setStep('upload');
    setUploadedFile(null);
    setUploadedFileName('');
    setParseResult(null);
    setMatchResult(null);
    setDecisions({});
    setFillSummary(null);
    setError(null);
    if (fileInputRef.current) fileInputRef.current.value = '';
  };

  // ─── Récapitulatif des décisions ────────────────────────────────────────

  const stats = useMemo(() => {
    if (!matchResult) return { validated: 0, ignored: 0, corrections: 0, differCount: 0, total: 0 };
    let validated = 0, ignored = 0, corrections = 0, differCount = 0;
    for (const m of matchResult.matches as MatchResult[]) {
      const d = decisions[decisionKey(m)];
      const isMatched = d?.action === 'match' && !!d.ourId;
      if (isMatched) {
        validated++;
        if (namesDiffer(m)) {
          differCount++;
          if (d.nameChoice === 'educmaster_correct') corrections++;
        }
      } else {
        ignored++;
      }
    }
    return { validated, ignored, corrections, differCount, total: (matchResult.matches as MatchResult[]).length };
  }, [matchResult, decisions]);

  // ─── Render ────────────────────────────────────────────────────────────

  if (isMaternelle) {
    return (
      <div className="bg-white rounded-xl border border-slate-200 shadow-sm p-10 text-center">
        <AlertCircle className="w-12 h-12 text-slate-400 mx-auto mb-4" />
        <h3 className="text-lg font-bold text-slate-700 mb-2">
          Importation Educmaster non disponible pour la maternelle
        </h3>
        <p className="text-sm text-slate-500 max-w-md mx-auto">
          L'importation des notes vers la plateforme Educ Master n'est pas disponible
          pour le niveau maternelle car le système d'évaluation est qualitatif
          (TS / S / PS) et non chiffré.
        </p>
      </div>
    );
  }

  const selectedClassName = classes.find(c => c.id === selectedClassId)?.name || '';

  return (
    <div className="space-y-4">
      {/* ─── En-tête + classe + période ─── */}
      <div className="bg-white rounded-lg border border-slate-200 p-4">
        <div className="flex flex-wrap gap-3 items-end">
          <div>
            <label className="block text-xs font-medium text-slate-600 mb-1">Classe</label>
            <select
              value={selectedClassId}
              onChange={e => setSelectedClassId(e.target.value)}
              className="px-3 py-2 text-sm border border-slate-300 rounded-lg min-w-[200px]"
            >
              <option value="">— Sélectionner une classe —</option>
              {classes.map(c => <option key={c.id} value={c.id}>{c.name}</option>)}
            </select>
          </div>
          <div>
            <label className="block text-xs font-medium text-slate-600 mb-1">Période (trimestre)</label>
            <select
              value={selectedPeriodId}
              onChange={e => setSelectedPeriodId(e.target.value)}
              className="px-3 py-2 text-sm border border-slate-300 rounded-lg min-w-[200px]"
            >
              <option value="">— Sélectionner —</option>
              {periods.map(p => <option key={p.id} value={p.id}>{p.name}</option>)}
            </select>
          </div>
          <div className="flex-1" />
          {/* Step indicator */}
          <div className="flex items-center gap-2 text-xs">
            <span className={cn('px-2 py-1 rounded-full font-bold',
              step === 'upload' ? 'bg-blue-100 text-blue-700' : 'bg-slate-100 text-slate-500')}>
              1. Template
            </span>
            <ArrowRight className="w-3 h-3 text-slate-400" />
            <span className={cn('px-2 py-1 rounded-full font-bold',
              step === 'mapping' ? 'bg-blue-100 text-blue-700' : 'bg-slate-100 text-slate-500')}>
              2. Validation des élèves
            </span>
            <ArrowRight className="w-3 h-3 text-slate-400" />
            <span className={cn('px-2 py-1 rounded-full font-bold',
              step === 'download' ? 'bg-blue-100 text-blue-700' : 'bg-slate-100 text-slate-500')}>
              3. Téléchargement
            </span>
          </div>
        </div>
      </div>

      {/* ─── Error display ─── */}
      {error && (
        <div className="bg-red-50 border border-red-200 rounded-lg p-3 flex items-start gap-2">
          <AlertCircle className="w-5 h-5 text-red-600 flex-shrink-0 mt-0.5" />
          <div className="text-sm text-red-700">
            <p className="font-semibold mb-1">Erreur</p>
            <p>{error}</p>
          </div>
        </div>
      )}

      {/* ─── Step 1: Upload ─── */}
      {step === 'upload' && (
        <div className="bg-white rounded-lg border border-slate-200 p-6">
          <h3 className="text-base font-bold text-slate-800 mb-2 flex items-center gap-2">
            <Upload className="w-5 h-5 text-blue-600" />
            Téléverser le template EduMaster
          </h3>
          <ol className="text-sm text-slate-600 mb-4 space-y-1.5 list-decimal list-inside">
            <li>
              Téléchargez le template Excel de la classe depuis{' '}
              <a href={educMasterUrl} target="_blank" rel="noopener noreferrer"
                 className="text-blue-600 hover:underline">
                {educMasterHost}
              </a>{' '}
              — il contient <strong>déjà la liste des élèves et leurs matricules EduMaster</strong>.
            </li>
            <li>Importez-le ici <strong>sans le modifier</strong> : le fichier uploadé est utilisé exactement, dans le même ordre que EduMaster (primaire comme secondaire).</li>
            <li>Le système compare les élèves avec notre base et <strong>signale les noms différents sans bloquer</strong> : vous validez chaque discordance.</li>
            <li>Les notes sont remplies dans votre fichier et les <strong>matricules EduMaster sont enregistrés</strong> dans les fiches élèves de notre plateforme.</li>
          </ol>

          {!selectedClassId || !selectedPeriodId ? (
            <div className="bg-amber-50 border border-amber-200 rounded-lg p-3 text-sm text-amber-700 flex items-center gap-2">
              <AlertCircle className="w-4 h-4" />
              Veuillez sélectionner une classe et une période avant de téléverser le fichier.
            </div>
          ) : (
            <>
              <div
                onClick={() => fileInputRef.current?.click()}
                className="border-2 border-dashed border-slate-300 rounded-lg p-8 text-center cursor-pointer hover:border-blue-400 hover:bg-blue-50/50 transition-colors"
              >
                <input
                  ref={fileInputRef}
                  type="file"
                  accept=".xlsx,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
                  onChange={handleFileSelect}
                  className="hidden"
                />
                {uploadedFile ? (
                  <div className="space-y-2">
                    <FileSpreadsheet className="w-12 h-12 text-emerald-600 mx-auto" />
                    <p className="font-semibold text-slate-800">{uploadedFile.name}</p>
                    <p className="text-xs text-slate-500">
                      {(uploadedFile.size / 1024).toFixed(1)} Ko · cliquez pour changer
                    </p>
                  </div>
                ) : (
                  <div className="space-y-2">
                    <Upload className="w-12 h-12 text-slate-400 mx-auto" />
                    <p className="font-semibold text-slate-700">
                      Cliquez pour sélectionner un fichier Excel (.xlsx)
                    </p>
                    <p className="text-xs text-slate-500">
                      Template EduMaster téléchargé depuis {educMasterHost}
                    </p>
                  </div>
                )}
              </div>

              {uploadedFile && (
                <div className="mt-4 flex justify-end">
                  <Button
                    onClick={parseUploadedFile}
                    disabled={parsing || matching}
                    className="bg-blue-600 hover:bg-blue-700 text-white"
                  >
                    {parsing || matching ? (
                      <><Loader2 className="w-4 h-4 mr-2 animate-spin" /> Analyse en cours...</>
                    ) : (
                      <><ArrowRight className="w-4 h-4 mr-2" /> Analyser et comparer les élèves</>
                    )}
                  </Button>
                </div>
              )}

              {/* Info box */}
              <div className="mt-4 bg-slate-50 border border-slate-200 rounded-lg p-3 text-xs text-slate-600">
                <p className="font-semibold mb-1 flex items-center gap-1">
                  <FileText className="w-3.5 h-3.5" /> Formats supportés
                </p>
                <ul className="list-disc list-inside space-y-1">
                  <li><strong>Secondaire</strong> : une feuille par matière (ANGLAIS, MATHS GENE, FRANCAIS, etc.) avec colonnes Matricule | Nom | Prénoms | Moy. interro | Devoir 1 | Devoir 2</li>
                  <li><strong>Primaire</strong> : une feuille « Notes - {selectedClassName || 'Classe'} » avec colonnes par matière (Dictée, Math, etc.) chacune avec Note obtenue + Note perfectionnement</li>
                </ul>
              </div>
            </>
          )}
        </div>
      )}

      {/* ─── Step 2: Mapping / validation ─── */}
      {step === 'mapping' && parseResult && matchResult && (
        <div className="space-y-4">
          {/* Parse summary */}
          <div className="bg-white rounded-lg border border-slate-200 p-4">
            <h3 className="text-base font-bold text-slate-800 mb-2 flex items-center gap-2">
              <FileSpreadsheet className="w-5 h-5 text-blue-600" />
              Fichier analysé : {uploadedFileName}
            </h3>
            <div className="grid grid-cols-3 gap-3 mt-3">
              <div className="bg-slate-50 border border-slate-200 rounded-lg p-3 text-center">
                <p className="text-2xl font-bold text-slate-700">{parseResult.format === 'secondaire' ? 'Secondaire' : 'Primaire'}</p>
                <p className="text-xs text-slate-600">Format détecté</p>
              </div>
              <div className="bg-slate-50 border border-slate-200 rounded-lg p-3 text-center">
                <p className="text-2xl font-bold text-slate-700">{parseResult.sheets.length}</p>
                <p className="text-xs text-slate-600">Feuilles ({parseResult.format === 'secondaire' ? 'matières' : 'classe'})</p>
              </div>
              <div className="bg-slate-50 border border-slate-200 rounded-lg p-3 text-center">
                <p className="text-2xl font-bold text-slate-700">{parseResult.students.length}</p>
                <p className="text-xs text-slate-600">Élèves dans le fichier (ordre EduMaster)</p>
              </div>
            </div>
            {parseResult.warnings.length > 0 && (
              <div className="mt-3 bg-amber-50 border border-amber-200 rounded p-2 text-xs text-amber-700">
                {parseResult.warnings.map((w, i) => <p key={i}>⚠️ {w}</p>)}
              </div>
            )}
          </div>

          {/* Decision summary */}
          <div className="bg-white rounded-lg border border-slate-200 p-4">
            <h3 className="text-base font-bold text-slate-800 mb-3 flex items-center gap-2">
              <Users className="w-5 h-5 text-blue-600" />
              Validation des élèves — {stats.validated} validé(s) / {stats.total}
            </h3>
            <div className="grid grid-cols-4 gap-3 mb-4">
              <div className="bg-emerald-50 border border-emerald-200 rounded-lg p-3 text-center">
                <CheckCircle2 className="w-5 h-5 text-emerald-600 mx-auto mb-1" />
                <p className="text-2xl font-bold text-emerald-700">{stats.validated}</p>
                <p className="text-xs text-emerald-600">Correspondances validées</p>
              </div>
              <div className="bg-amber-50 border border-amber-200 rounded-lg p-3 text-center">
                <PenLine className="w-5 h-5 text-amber-600 mx-auto mb-1" />
                <p className="text-2xl font-bold text-amber-700">{stats.corrections}</p>
                <p className="text-xs text-amber-600">Noms à corriger dans notre base</p>
              </div>
              <div className="bg-slate-50 border border-slate-200 rounded-lg p-3 text-center">
                <EyeOff className="w-5 h-5 text-slate-500 mx-auto mb-1" />
                <p className="text-2xl font-bold text-slate-700">{stats.ignored}</p>
                <p className="text-xs text-slate-600">Ignorés (ligne de notes vide)</p>
              </div>
              <div className="bg-blue-50 border border-blue-200 rounded-lg p-3 text-center">
                <Link2 className="w-5 h-5 text-blue-600 mx-auto mb-1" />
                <p className="text-2xl font-bold text-blue-700">{matchResult.unmatchedOur.length}</p>
                <p className="text-xs text-blue-600">Dans notre système, pas dans le fichier</p>
              </div>
            </div>

            {/* Rappel des règles */}
            <div className="bg-blue-50/60 border border-blue-200 rounded-lg p-3 text-xs text-blue-900 space-y-1">
              <p className="flex items-start gap-1.5">
                <ShieldCheck className="w-3.5 h-3.5 mt-0.5 flex-shrink-0 text-blue-600" />
                <span>Le fichier EduMaster n'est <strong>jamais modifié</strong> : les noms EduMaster restent exactement tels quels (EduMaster rejetterait tout nom modifié). Seule NOTRE base peut être corrigée.</span>
              </p>
              <p className="flex items-start gap-1.5">
                <EyeOff className="w-3.5 h-3.5 mt-0.5 flex-shrink-0 text-slate-500" />
                <span><strong>« Ignorer ce nom » ne supprime rien</strong> : le nom reste dans le fichier, sa ligne de notes restera simplement vide.</span>
              </p>
              <p className="flex items-start gap-1.5">
                <Sparkles className="w-3.5 h-3.5 mt-0.5 flex-shrink-0 text-blue-600" />
                <span>Après validation, les <strong>matricules EduMaster du template sont enregistrés</strong> dans le champ EduMaster des fiches élèves correspondantes.</span>
              </p>
            </div>

            {stats.differCount > 0 && (
              <div className="mt-3 bg-amber-50 border border-amber-300 rounded-lg p-3 text-xs text-amber-800 flex items-start gap-2">
                <HelpCircle className="w-4 h-4 mt-0.5 flex-shrink-0 text-amber-600" />
                <span>
                  <strong>{stats.differCount} élève(s) avec un nom différent</strong> entre EduMaster et notre base.
                  Pour chacun, répondez à la question sous la ligne : « Le nom est-il bien écrit côté EduMaster ? »
                  — <strong>Oui</strong> corrige notre base, <strong>Non</strong> conserve l'orthographe EduMaster telle quelle.
                </span>
              </div>
            )}

            {/* Decision table */}
            <div className="bg-white rounded-lg border border-slate-200 overflow-hidden mt-4">
              <div className="px-4 py-2 bg-slate-50 border-b border-slate-200">
                <h4 className="text-sm font-bold text-slate-800 flex items-center gap-2">
                  <ListChecks className="w-4 h-4" /> Élèves du fichier EduMaster (ordre du fichier)
                </h4>
              </div>
              <Table>
                <TableHeader>
                  <TableRow className="bg-slate-100">
                    <TableHead className="text-xs w-[26%]">Fichier EduMaster</TableHead>
                    <TableHead className="text-xs text-center w-[14%]">Correspondance</TableHead>
                    <TableHead className="text-xs w-[30%]">Élève de notre système</TableHead>
                    <TableHead className="text-xs text-center w-[14%]">Décision</TableHead>
                    <TableHead className="text-xs text-center w-[16%]">Action</TableHead>
                  </TableRow>
                </TableHeader>
                <TableBody>
                  {(matchResult.matches as MatchResult[]).map((m, idx) => {
                    const key = decisionKey(m);
                    const d = decisions[key] || { action: 'ignore' as RowAction };
                    const isMatched = d.action === 'match' && !!d.ourId;
                    const conf = confidenceBadge(m.confidence);
                    const diff = namesDiffer(m);
                    const selectedStudent = matchResult.ourStudents.find(s => s.id === d.ourId);
                    return (
                      <Fragment key={key}>
                        <TableRow className={cn(
                          idx % 2 === 1 && 'bg-slate-50/60',
                          isMatched && diff && 'bg-amber-50/40',
                          isMatched && !diff && 'bg-emerald-50/40',
                          !isMatched && 'bg-slate-50/30',
                        )}>
                          {/* 1. Fichier EduMaster */}
                          <TableCell className="text-xs">
                            <div className="font-mono text-[10px] text-slate-500">{m.excel.matricule || '—'}</div>
                            <div className="font-semibold">{m.excel.nom}</div>
                            <div className="text-slate-600">{m.excel.prenoms}</div>
                          </TableCell>
                          {/* 2. Correspondance */}
                          <TableCell className="text-xs text-center">
                            {m.our ? (
                              <>
                                <span className={cn('inline-flex items-center px-2 py-0.5 rounded-full text-[10px] font-bold border', conf.cls)}>
                                  {conf.label}
                                </span>
                                <div className="text-[10px] text-slate-500 mt-1">{reasonLabel(m.reason)}</div>
                              </>
                            ) : (
                              <span className="inline-flex items-center px-2 py-0.5 rounded-full text-[10px] font-bold border bg-red-100 text-red-700 border-red-300">
                                Introuvable
                              </span>
                            )}
                          </TableCell>
                          {/* 3. Élève de notre système */}
                          <TableCell className="text-xs">
                            <select
                              value={d.ourId || ''}
                              onChange={e => setOverride(key, e.target.value)}
                              className={cn(
                                'px-2 py-1 text-xs border rounded w-full',
                                isMatched ? 'border-emerald-300 bg-emerald-50' : 'border-slate-300',
                              )}
                            >
                              <option value="">— Ignorer ce nom (notes vides) —</option>
                              {matchResult.ourStudents.map(s => (
                                <option key={s.id} value={s.id}>
                                  {s.fullName} {s.matricule ? `(${s.matricule})` : ''}
                                </option>
                              ))}
                            </select>
                            {isMatched && m.our && (
                              <div className="text-[10px] text-slate-500 mt-1">
                                Notre fiche : <strong>{m.our.fullName}</strong>
                              </div>
                            )}
                          </TableCell>
                          {/* 4. Décision */}
                          <TableCell className="text-xs text-center">
                            {isMatched ? (
                              <span className="inline-flex items-center gap-1 px-2 py-1 rounded-full text-[10px] font-bold bg-emerald-100 text-emerald-700 border border-emerald-300">
                                <CheckCircle2 className="w-3 h-3" /> Validé
                              </span>
                            ) : (
                              <span className="inline-flex items-center gap-1 px-2 py-1 rounded-full text-[10px] font-bold bg-slate-100 text-slate-600 border border-slate-300">
                                <EyeOff className="w-3 h-3" /> Ignoré
                              </span>
                            )}
                            {isMatched && diff && d.nameChoice === 'educmaster_correct' && (
                              <div className="text-[10px] text-amber-700 font-semibold mt-1">Base corrigée</div>
                            )}
                            {isMatched && diff && d.nameChoice === 'keep_as_is' && (
                              <div className="text-[10px] text-slate-500 mt-1">Nom EduMaster conservé</div>
                            )}
                          </TableCell>
                          {/* 5. Action */}
                          <TableCell className="text-xs text-center">
                            {isMatched ? (
                              <button
                                onClick={() => setDecision(key, { action: 'ignore' })}
                                className="inline-flex items-center gap-1 px-2 py-1 rounded text-[10px] font-semibold text-slate-600 hover:bg-red-50 border border-slate-300"
                                title="Ignorer ce nom : la ligne reste dans le fichier, les notes resteront vides"
                              >
                                <EyeOff className="w-3 h-3" /> Ignorer ce nom
                              </button>
                            ) : selectedStudent ? (
                              <button
                                onClick={() => setDecision(key, { action: 'match', ourId: selectedStudent.id, nameChoice: 'keep_as_is' })}
                                className="inline-flex items-center gap-1 px-2 py-1 rounded text-[10px] font-semibold text-emerald-700 hover:bg-emerald-50 border border-emerald-300"
                              >
                                <CheckCircle2 className="w-3 h-3" /> Valider
                              </button>
                            ) : (
                              <span className="text-slate-300 text-[10px]">—</span>
                            )}
                          </TableCell>
                        </TableRow>

                        {/* Question « noms différents » (sous-ligne) */}
                        {isMatched && diff && (
                          <TableRow className="bg-amber-50/50">
                            <TableCell colSpan={5} className="text-xs">
                              <div className="flex flex-col gap-2">
                                <div className="flex flex-wrap items-center gap-x-2 gap-y-1">
                                  <HelpCircle className="w-4 h-4 text-amber-600 flex-shrink-0" />
                                  <span className="font-semibold text-amber-900">
                                    Noms différents — le nom est-il bien écrit côté EduMaster ?
                                  </span>
                                  <span className="text-slate-600">
                                    EduMaster : « <strong>{m.excel.nom} {m.excel.prenoms}</strong> »
                                    {' · '}Notre base : « <strong>{m.our?.lastName} {m.our?.firstName}</strong> »
                                  </span>
                                </div>
                                <div className="flex flex-wrap gap-2 pl-6">
                                  <button
                                    onClick={() => setDecision(key, { nameChoice: 'educmaster_correct' })}
                                    className={cn(
                                      'inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-[11px] font-semibold border transition-colors',
                                      d.nameChoice === 'educmaster_correct'
                                        ? 'bg-amber-600 text-white border-amber-600'
                                        : 'bg-white text-amber-800 border-amber-300 hover:bg-amber-100',
                                    )}
                                  >
                                    <PenLine className="w-3.5 h-3.5" />
                                    Oui, bien écrit côté EduMaster → corriger notre base
                                  </button>
                                  <button
                                    onClick={() => setDecision(key, { nameChoice: 'keep_as_is' })}
                                    className={cn(
                                      'inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-[11px] font-semibold border transition-colors',
                                      d.nameChoice === 'keep_as_is'
                                        ? 'bg-slate-700 text-white border-slate-700'
                                        : 'bg-white text-slate-700 border-slate-300 hover:bg-slate-100',
                                    )}
                                  >
                                    <ShieldCheck className="w-3.5 h-3.5" />
                                    Non, mal écrit mais EduMaster l'exige → conserver tel quel
                                  </button>
                                </div>
                                <p className="text-[10px] text-slate-500 pl-6">
                                  {d.nameChoice === 'educmaster_correct'
                                    ? `Notre base sera mise à jour : « ${m.excel.prenoms} ${m.excel.nom} ». Le fichier EduMaster reste inchangé.`
                                    : 'Le nom EduMaster reste tel quel dans le fichier ; notre base n\'est pas modifiée.'}
                                </p>
                              </div>
                            </TableCell>
                          </TableRow>
                        )}
                      </Fragment>
                    );
                  })}
                </TableBody>
              </Table>
            </div>
          </div>

          {/* Actions */}
          <div className="flex justify-between">
            <Button onClick={reset} variant="outline" className="border-slate-300">
              <ArrowLeft className="w-4 h-4 mr-2" /> Recommencer
            </Button>
            <Button
              onClick={fillExcel}
              disabled={filling || stats.validated === 0}
              className="bg-emerald-600 hover:bg-emerald-700 text-white"
            >
              {filling ? (
                <><Loader2 className="w-4 h-4 mr-2 animate-spin" /> Remplissage en cours...</>
              ) : (
                <><Download className="w-4 h-4 mr-2" /> Valider et remplir le fichier ({stats.validated} élèves)</>
              )}
            </Button>
          </div>
        </div>
      )}

      {/* ─── Step 3: Download (success) ─── */}
      {step === 'download' && (
        <div className="bg-white rounded-lg border border-slate-200 p-8 text-center">
          <CheckCircle2 className="w-16 h-16 text-emerald-500 mx-auto mb-4" />
          <h3 className="text-lg font-bold text-slate-800 mb-2">
            Fichier rempli avec succès !
          </h3>
          <p className="text-sm text-slate-600 mb-4 max-w-lg mx-auto">
            Le fichier EduMaster a été rempli avec les notes de la période{' '}
            <strong>{periods.find(p => p.id === selectedPeriodId)?.name || ''}</strong>, en conservant
            exactement l'ordre et les noms du fichier téléversé. Le téléchargement devrait démarrer
            automatiquement.
          </p>

          <div className="grid grid-cols-2 sm:grid-cols-4 gap-3 max-w-2xl mx-auto mb-4">
            <div className="bg-emerald-50 border border-emerald-200 rounded-lg p-3 text-center">
              <p className="text-2xl font-bold text-emerald-700">
                {fillSummary ? fillSummary.filledStudents : stats.validated}
              </p>
              <p className="text-xs text-emerald-600">Élèves remplis</p>
            </div>
            <div className="bg-slate-50 border border-slate-200 rounded-lg p-3 text-center">
              <p className="text-2xl font-bold text-slate-700">
                {fillSummary ? fillSummary.ignoredStudents : stats.ignored}
              </p>
              <p className="text-xs text-slate-600">Lignes laissées vides</p>
            </div>
            <div className="bg-amber-50 border border-amber-200 rounded-lg p-3 text-center">
              <p className="text-2xl font-bold text-amber-700">
                {fillSummary ? fillSummary.nameCorrectionsApplied : stats.corrections}
              </p>
              <p className="text-xs text-amber-600">Noms corrigés dans notre base</p>
            </div>
            <div className="bg-blue-50 border border-blue-200 rounded-lg p-3 text-center">
              <p className="text-2xl font-bold text-blue-700">
                {fillSummary ? fillSummary.educmasterMatriculesUpdated : stats.validated}
              </p>
              <p className="text-xs text-blue-600">Matricules EduMaster enregistrés</p>
            </div>
          </div>

          {(fillSummary?.correctionsDetail?.length || 0) > 0 && (
            <div className="max-w-2xl mx-auto bg-amber-50 border border-amber-200 rounded-lg p-3 text-xs text-amber-800 text-left mb-4">
              <p className="font-semibold mb-1">Noms corrigés dans notre base (orthographe EduMaster) :</p>
              <ul className="list-disc list-inside space-y-0.5">
                {fillSummary!.correctionsDetail.map((c, i) => (
                  <li key={i}>« {c.ancienNom} » → « {c.nouveauNom} »</li>
                ))}
              </ul>
            </div>
          )}

          <div className="flex justify-center gap-3">
            <Button onClick={reset} variant="outline" className="border-slate-300">
              <RefreshCw className="w-4 h-4 mr-2" /> Refaire un import
            </Button>
          </div>
        </div>
      )}
    </div>
  );
}

// ─── Helper: convert File to base64 ──────────────────────────────────────

function fileToBase64(file: File): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => {
      const result = reader.result as string;
      // Remove data URI prefix
      const base64 = result.split(',')[1] || result;
      resolve(base64);
    };
    reader.onerror = reject;
    reader.readAsDataURL(file);
  });
}
