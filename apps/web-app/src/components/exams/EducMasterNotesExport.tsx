'use client';

/**
 * ============================================================================
 * EDUC MASTER NOTES EXPORT — Onglet « Importation Educmaster » (module Examen)
 * ============================================================================
 *
 * ⭐ 2026-12-10 — Nouvel onglet du module Examen, juste APRÈS l'onglet
 *    Bulletins. Génère les fichiers Excel d'importation des notes pour la
 *    plateforme nationale Educ Master (MEMP) en reproduisant EXACTEMENT les
 *    templates officiels fournis par la direction :
 *
 *    · SECONDAIRE — `notes-<trimestre>-<classe>.xlsx` :
 *      une feuille par matière (Matricule | Nom | Prénoms | Moy. interro |
 *      Devoir 1 | Devoir 2) + feuille « Conduite » (Matricule | Nom |
 *      Prénoms | Moy.). Les données viennent EXACTEMENT de l'onglet Bulletin
 *      : moyennes d'interrogations (INT1+INT2)/2, devoirs surveillés DS1/DS2,
 *      conduite (conduct_ledger), élèves triés par ordre alphabétique,
 *      matricules EduMaster.
 *
 *    · PRIMAIRE — `note-evaluation-<type>-<classe>.xlsx` :
 *      feuille unique « Notes - <classe> » avec, par matière, 2 colonnes :
 *      « Note obtenue » (= note CM de l'application) et
 *      « Note perfectionnement » (= note CP). À la sélection d'une classe, une
 *      modale demande le type d'évaluation :
 *        – Formative  = Évaluation mensuelle 1 du 1er trimestre
 *        – Sommative 1 = Évaluation certificative du 1er trimestre
 *        – Sommative 2 = Évaluation certificative du 2e trimestre
 *        – Sommative 3 = Évaluation certificative du 3e trimestre
 *      Mapping matières : Lecture → « Compréhension de l'écrit » ;
 *      EA vivant → « EA (Oral) » ; EA plastique → « EA (Déssin/Couture) ».
 *
 *    L'interface S'ADAPTE AU NIVEAU sélectionné en tête du module :
 *      – Maternelle & Primaire → informations/classes des niveaux maternel et
 *        primaire (pour la maternelle, l'import des notes n'est pas applicable :
 *        système qualitatif TS/S/PS).
 *      – Secondaire → sélecteur d'année (stricte) + sélecteur de trimestre
 *        (T1/T2/T3) puis cartes des classes physiques du secondaire.
 *
 *    Endpoints (le mobile Flutter consomme les MÊMES endpoints backend →
 *    fichiers 100 % identiques) :
 *      GET /api/exams/educmaster-notes/secondaire?academicYearId=&classId=&periodId=
 *      GET /api/exams/educmaster-notes/primaire?academicYearId=&classId=&kind=
 * ============================================================================
 */

import { useState, useEffect, useCallback, useMemo } from 'react';
import {
  Loader2, FileSpreadsheet, Download, AlertCircle, CheckCircle2,
  GraduationCap, Baby, School, Info,
} from 'lucide-react';
import { Button } from '@/components/ui/button';
import {
  Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle,
} from '@/components/ui/dialog';
import { toast } from '@/components/ui/toast';
import { useModuleContext } from '@/hooks/useModuleContext';
import { useSchoolLevel } from '@/hooks/useSchoolLevel';
import { useExamScope } from '@/app/app/exams/layout';
import { filterClassesForLevel } from '@/app/app/exams/level-isolation';
import { cn } from '@/lib/utils';

// ─── Ordre pédagogique des classes (comme l'onglet Bulletins) ────────────

const PEDAGOGICAL_ORDER = ['CI', 'CP', 'CE1', 'CE2', 'CM1', 'CM2', '6E', '5E', '4E', '3E', '2NDE', '1ERE', 'TERM'];
const pedagogicalSortIndex = (name: string): number => {
  const upper = (name || '').toUpperCase().trim();
  for (let i = 0; i < PEDAGOGICAL_ORDER.length; i++) {
    if (upper.startsWith(PEDAGOGICAL_ORDER[i])) return i;
  }
  return PEDAGOGICAL_ORDER.length;
};

// ─── Types ───────────────────────────────────────────────────────────────

interface ClassRow {
  id: string;
  name: string;
  studentCount?: number;
}

interface PeriodRow {
  id: string;
  name?: string;
  type?: string;
}

type PrimaireKind = 'formative' | 'sommative1' | 'sommative2' | 'sommative3';

/** Les 4 évaluations du primaire — équivalences exactes dans l'application. */
const PRIMAIRE_KINDS: Array<{ kind: PrimaireKind; label: string; equivalence: string }> = [
  { kind: 'formative', label: 'Évaluation formative', equivalence: 'Évaluation mensuelle 1 du 1er trimestre' },
  { kind: 'sommative1', label: 'Évaluation sommative 1', equivalence: 'Évaluation certificative du 1er trimestre' },
  { kind: 'sommative2', label: 'Évaluation sommative 2', equivalence: 'Évaluation certificative du 2e trimestre' },
  { kind: 'sommative3', label: 'Évaluation sommative 3', equivalence: 'Évaluation certificative du 3e trimestre' },
];

// ─── Téléchargement binaire via les routes BFF ───────────────────────────

async function downloadNotesFile(
  path: string,
  fallbackName: string,
): Promise<{ ok: boolean; message?: string }> {
  const response = await fetch(path, { credentials: 'include' });
  if (!response.ok) {
    const err = await response.json().catch(() => ({}));
    return { ok: false, message: err.message || err.error || `Erreur ${response.status}` };
  }
  const blob = await response.blob();
  const disposition = response.headers.get('Content-Disposition') || '';
  let filename = fallbackName;
  const utf8Match = disposition.match(/filename\*=UTF-8''([^;]+)/);
  const plainMatch = disposition.match(/filename="([^"]+)"/);
  if (utf8Match) filename = decodeURIComponent(utf8Match[1]);
  else if (plainMatch) filename = decodeURIComponent(plainMatch[1]);
  const url = window.URL.createObjectURL(blob);
  const link = document.createElement('a');
  link.href = url;
  link.download = filename;
  document.body.appendChild(link);
  link.click();
  document.body.removeChild(link);
  window.URL.revokeObjectURL(url);
  return { ok: true };
}

// ─── Composant ───────────────────────────────────────────────────────────

export default function EducMasterNotesExport() {
  const { academicYear } = useModuleContext();
  const { language: scopeLang, levelCode: scopeLevel } = useExamScope();
  const { availableLevels } = useSchoolLevel();

  const [loading, setLoading] = useState(true);
  const [classes, setClasses] = useState<ClassRow[]>([]);
  const [periods, setPeriods] = useState<PeriodRow[]>([]);
  const [selectedPeriodId, setSelectedPeriodId] = useState<string>('');
  const [busyClassId, setBusyClassId] = useState<string | null>(null);
  const [modalClass, setModalClass] = useState<ClassRow | null>(null);
  const [modalBusyKind, setModalBusyKind] = useState<PrimaireKind | null>(null);
  const [generatingAll, setGeneratingAll] = useState(false);
  const [lastExport, setLastExport] = useState<string | null>(null);

  // Vue par niveau : maternelle (info) / primaire / secondaire.
  const upperLevel = (scopeLevel || '').toUpperCase();
  const isMaternelleView = upperLevel === 'MATERNELLE' || upperLevel === 'NURSERY';
  const isPrimaireView = upperLevel === 'PRIMAIRE' || upperLevel === 'PRIMARY';
  const isSecondaireView = upperLevel === 'SECONDAIRE';

  const activeLevel = useMemo(() => {
    if (!scopeLevel) return null;
    return (availableLevels || []).find((l: any) => (l.code || '').toUpperCase() === scopeLevel && l.id !== 'ALL');
  }, [availableLevels, scopeLevel]);
  const schoolLevelUuid = activeLevel?.schoolLevelId || activeLevel?.id;

  // ── Chargement des classes du niveau (même chaîne que Bulletins) ──
  const loadClasses = useCallback(async () => {
    if (!schoolLevelUuid) return;
    setLoading(true);
    try {
      const res = await fetch(`/api/all-classes${academicYear?.id ? `?academicYearId=${encodeURIComponent(academicYear.id)}` : ''}`, { credentials: 'include' });
      const data = await res.json();
      const allClasses = Array.isArray(data) ? data : (data?.items || []);
      const langClasses = filterClassesForLevel(allClasses, schoolLevelUuid, scopeLang);
      langClasses.sort((a: any, b: any) => {
        const idxA = pedagogicalSortIndex(a.name);
        const idxB = pedagogicalSortIndex(b.name);
        if (idxA !== idxB) return idxA - idxB;
        return (a.name || '').localeCompare(b.name || '', 'fr');
      });
      setClasses(langClasses);
    } catch {
      setClasses([]);
    } finally {
      setLoading(false);
    }
  }, [schoolLevelUuid, scopeLang, academicYear?.id]);

  // ── Chargement des trimestres de l'année scolaire ──
  useEffect(() => {
    if (!academicYear?.id) return;
    let cancelled = false;
    fetch(`/api/settings/academic-years/${academicYear.id}/periods`, { credentials: 'include' })
      .then((r) => (r.ok ? r.json() : []))
      .then((list: any) => {
        if (cancelled) return;
        const arr: any[] = Array.isArray(list) ? list : (list?.data || list?.items || []);
        const trimesters = arr.filter((p: any) => !p.type || p.type === 'TRIMESTER');
        setPeriods(trimesters);
        if (trimesters.length > 0) {
          setSelectedPeriodId((prev) => prev || trimesters[0].id);
        }
      })
      .catch(() => {});
    return () => { cancelled = true; };
  }, [academicYear?.id]);

  useEffect(() => { loadClasses(); }, [loadClasses]);

  // ── Export SECONDAIRE : une classe + un trimestre ──
  const handleExportSecondaire = async (cls: ClassRow) => {
    if (!academicYear?.id) {
      toast({ title: 'Erreur', description: 'Veuillez sélectionner une année scolaire', variant: 'error' });
      return;
    }
    if (!selectedPeriodId) {
      toast({ title: 'Erreur', description: 'Veuillez sélectionner un trimestre', variant: 'error' });
      return;
    }
    setBusyClassId(cls.id);
    try {
      const params = new URLSearchParams({
        academicYearId: academicYear.id,
        classId: cls.id,
        periodId: selectedPeriodId,
      });
      const fallback = `notes-trimestre-${(cls.name || 'classe').replace(/[^a-zA-Z0-9]+/g, '-')}.xlsx`;
      const result = await downloadNotesFile(`/api/exams/educmaster-notes/secondaire?${params}`, fallback);
      if (!result.ok) throw new Error(result.message);
      setLastExport(`${cls.name} — ${new Date().toLocaleString('fr-FR')}`);
      toast({ title: '✅ Fichier généré', description: `Notes ${cls.name} téléchargées (importation Educ Master).`, variant: 'success' });
    } catch (e: any) {
      toast({ title: 'Erreur', description: e.message || 'Erreur réseau lors de la génération', variant: 'error' });
    } finally {
      setBusyClassId(null);
    }
  };

  // ── Export PRIMAIRE : une classe + un type d'évaluation ──
  const handleExportPrimaire = async (cls: ClassRow, kind: PrimaireKind) => {
    if (!academicYear?.id) {
      toast({ title: 'Erreur', description: 'Veuillez sélectionner une année scolaire', variant: 'error' });
      return;
    }
    setModalBusyKind(kind);
    try {
      const params = new URLSearchParams({
        academicYearId: academicYear.id,
        classId: cls.id,
        kind,
      });
      const fallback = `note-evaluation-${kind}-${(cls.name || 'classe').replace(/[^a-zA-Z0-9]+/g, '-')}.xlsx`;
      const result = await downloadNotesFile(`/api/exams/educmaster-notes/primaire?${params}`, fallback);
      if (!result.ok) throw new Error(result.message);
      setLastExport(`${cls.name} · ${PRIMAIRE_KINDS.find(k => k.kind === kind)?.label} — ${new Date().toLocaleString('fr-FR')}`);
      toast({ title: '✅ Fichier généré', description: `Notes ${cls.name} (${PRIMAIRE_KINDS.find(k => k.kind === kind)?.label}) téléchargées.`, variant: 'success' });
    } catch (e: any) {
      toast({ title: 'Erreur', description: e.message || 'Erreur réseau lors de la génération', variant: 'error' });
    } finally {
      setModalBusyKind(null);
    }
  };

  // ── « Générer les 4 fichiers » du primaire ──
  const handleGenerateAllPrimaire = async (cls: ClassRow) => {
    setGeneratingAll(true);
    try {
      for (const k of PRIMAIRE_KINDS) {
        await handleExportPrimaireInner(cls, k.kind);
      }
    } finally {
      setGeneratingAll(false);
    }
  };

  // Version silencieuse (sans toast par fichier) pour la génération groupée.
  const handleExportPrimaireInner = async (cls: ClassRow, kind: PrimaireKind) => {
    if (!academicYear?.id) return;
    const params = new URLSearchParams({
      academicYearId: academicYear.id,
      classId: cls.id,
      kind,
    });
    const fallback = `note-evaluation-${kind}-${(cls.name || 'classe').replace(/[^a-zA-Z0-9]+/g, '-')}.xlsx`;
    const result = await downloadNotesFile(`/api/exams/educmaster-notes/primaire?${params}`, fallback);
    if (!result.ok) {
      toast({ title: 'Erreur', description: `${PRIMAIRE_KINDS.find(k => k.kind === kind)?.label} : ${result.message}`, variant: 'error' });
      return;
    }
    setLastExport(`${cls.name} · ${PRIMAIRE_KINDS.find(k => k.kind === kind)?.label} — ${new Date().toLocaleString('fr-FR')}`);
  };

  // ────────────────────────────────────────────────────────────────────────
  // Rendu
  // ────────────────────────────────────────────────────────────────────────

  const viewBadge = isMaternelleView
    ? { icon: Baby, text: 'Niveau Maternel' }
    : isPrimaireView
      ? { icon: GraduationCap, text: 'Niveau Primaire' }
      : { icon: School, text: 'Niveau Secondaire' };

  return (
    <div className="space-y-4">
      {/* Header — cohérent avec les autres onglets du module */}
      <div className="bg-white rounded-xl border border-slate-200 shadow-sm overflow-hidden">
        <div className="flex flex-wrap items-center justify-between gap-2 p-4 bg-gradient-to-r from-emerald-50 to-teal-50">
          <div className="flex items-center gap-3">
            <div className="w-10 h-10 rounded-lg bg-emerald-100 flex items-center justify-center shrink-0">
              <FileSpreadsheet className="w-5 h-5 text-emerald-600" />
            </div>
            <div>
              <h2 className="text-base font-bold text-slate-900">Importation Educmaster — Notes des élèves</h2>
              <p className="text-xs text-slate-500">
                Génération des fichiers Excel d&apos;importation des notes pour la plateforme nationale Educ Master (MEMP)
              </p>
            </div>
          </div>
          <div className="flex items-center gap-2">
            <span className="inline-flex items-center gap-1.5 px-2.5 py-1 rounded-full bg-white border border-slate-200 text-[11px] font-bold text-slate-600">
              <viewBadge.icon className="w-3.5 h-3.5 text-indigo-600" />
              {viewBadge.text}
            </span>
            <div className="w-2 h-2 bg-emerald-500 rounded-full animate-pulse" />
            <span className="text-[10px] font-bold text-slate-500 uppercase">Service actif</span>
          </div>
        </div>
        {lastExport && (
          <div className="px-4 py-2 border-t border-slate-100 bg-emerald-50/50 flex items-center gap-2">
            <CheckCircle2 className="w-4 h-4 text-emerald-600" />
            <span className="text-xs text-emerald-700 font-medium">Dernier fichier généré : {lastExport}</span>
          </div>
        )}
      </div>

      {/* ── VUE MATERNELLE : import non applicable (système qualitatif) ── */}
      {isMaternelleView && (
        <div className="space-y-4">
          <div className="bg-amber-50 border border-amber-200 rounded-xl p-4 flex items-start gap-3">
            <Info className="w-5 h-5 text-amber-600 shrink-0 mt-0.5" />
            <div>
              <h4 className="text-sm font-bold text-amber-900 mb-1">Importation des notes non applicable au niveau maternel</h4>
              <p className="text-xs text-amber-800 leading-relaxed">
                Educ Master n&apos;importe pas de notes chiffrées pour la maternelle : les évaluations y sont
                qualitatives (TS / S / PS). Les fichiers d&apos;importation des notes concernent les niveaux
                primaire et secondaire. Les données du niveau maternel ci-dessous sont affichées pour information.
              </p>
            </div>
          </div>
          <ClassInfoGrid classes={classes} loading={loading} accent="amber" />
        </div>
      )}

      {/* ── VUE PRIMAIRE : cartes classes + modale des 4 évaluations ── */}
      {isPrimaireView && (
        <div className="space-y-3">
          <div className="bg-blue-50 border border-blue-200 rounded-lg p-3 text-xs text-blue-800 flex items-start gap-2">
            <AlertCircle className="w-4 h-4 flex-shrink-0 mt-0.5" />
            <div>
              <p className="font-bold mb-0.5">Comment ça marche (primaire)</p>
              <p>
                Cliquez sur une classe : une modale vous demande le type d&apos;évaluation — formative
                (= évaluation mensuelle 1 du 1<sup>er</sup> trimestre) ou sommative 1 / 2 / 3
                (= évaluations certificatives des trimestres 1 / 2 / 3) — puis génère le fichier
                « Notes - classe » avec les notes CM (Note obtenue) et CP (Note perfectionnement) par matière.
                Les 4 fichiers d&apos;une classe peuvent être générés en une fois.
              </p>
            </div>
          </div>
          <ClassCardGrid
            classes={classes}
            loading={loading}
            busyClassId={busyClassId}
            onSelect={(cls) => setModalClass(cls)}
            hint="Sélectionnez une classe pour choisir l'évaluation"
          />
        </div>
      )}

      {/* ── VUE SECONDAIRE : trimestre + cartes classes ── */}
      {isSecondaireView && (
        <div className="space-y-3">
          {/* Sélecteur d'année (affichage strict) + sélecteur de trimestre */}
          <div className="bg-white rounded-xl border border-slate-200 shadow-sm p-4">
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
              <div>
                <label className="block text-xs font-semibold text-slate-700 mb-1">Année scolaire</label>
                <input
                  type="text"
                  readOnly
                  value={academicYear?.name || academicYear?.label || '—'}
                  className="w-full px-3 py-2 text-sm border border-slate-300 rounded-lg bg-slate-50 text-slate-600"
                />
                <p className="text-[10px] text-slate-400 mt-1">Année stricte — sélectionnée dans l&apos;en-tête du module.</p>
              </div>
              <div>
                <label className="block text-xs font-semibold text-slate-700 mb-1">Trimestre</label>
                <select
                  value={selectedPeriodId}
                  onChange={(e) => setSelectedPeriodId(e.target.value)}
                  className="w-full px-3 py-2 text-sm border border-slate-300 rounded-lg focus:outline-none focus:ring-2 focus:ring-blue-500 bg-white"
                >
                  {periods.length === 0 && <option value="">Aucun trimestre</option>}
                  {periods.map((p) => (
                    <option key={p.id} value={p.id}>{p.name || p.id}</option>
                  ))}
                </select>
                <p className="text-[10px] text-slate-400 mt-1">Filtre les notes par trimestre (T1, T2, T3).</p>
              </div>
            </div>
          </div>

          <div className="bg-blue-50 border border-blue-200 rounded-lg p-3 text-xs text-blue-800 flex items-start gap-2">
            <AlertCircle className="w-4 h-4 flex-shrink-0 mt-0.5" />
            <div>
              <p className="font-bold mb-0.5">Comment ça marche (secondaire)</p>
              <p>
                Choisissez le trimestre puis cliquez sur une classe : le système récupère les élèves de la classe
                (ordre alphabétique) avec leur moyenne d&apos;interrogations, les devoirs surveillés 1 et 2
                <strong> par matière</strong> (une feuille Excel par matière) ainsi que la conduite, exactement
                comme dans l&apos;onglet Bulletin. Le fichier « notes-premier-trimestre-classe.xlsx » est généré
                au format officiel Educ Master.
              </p>
            </div>
          </div>

          <ClassCardGrid
            classes={classes}
            loading={loading}
            busyClassId={busyClassId}
            onSelect={handleExportSecondaire}
            hint={selectedPeriodId ? undefined : 'Sélectionnez d\'abord un trimestre'}
          />
        </div>
      )}

      {/* Rappel matricules EduMaster */}
      <div className="bg-slate-50 border border-slate-200 rounded-xl p-4 flex items-start gap-3">
        <AlertCircle className="w-5 h-5 text-slate-500 shrink-0 mt-0.5" />
        <div>
          <h4 className="text-sm font-bold text-slate-800 mb-1">Matricules EduMaster</h4>
          <p className="text-xs text-slate-600 leading-relaxed">
            La colonne « Matricule » des fichiers contient le numéro EduMaster de chaque élève
            (saisi lors de l&apos;inscription, étape Identité → « Numéro EduMaster »). Les élèves sans
            numéro EduMaster figurent dans le fichier avec une matricule vide — pensez à compléter
            leurs matricules dans le module Élèves avant l&apos;import côté Educ Master.
          </p>
        </div>
      </div>

      {/* ── Modale PRIMAIRE : choix de l'évaluation ── */}
      <Dialog open={!!modalClass} onOpenChange={(open) => { if (!open) { setModalClass(null); setModalBusyKind(null); } }}>
        <DialogContent className="sm:max-w-lg">
          <DialogHeader>
            <DialogTitle className="flex items-center gap-2 text-slate-900">
              <FileSpreadsheet className="w-5 h-5 text-emerald-600" />
              Importation Educmaster — {modalClass?.name}
            </DialogTitle>
            <DialogDescription>
              Sélectionnez l&apos;évaluation dont les notes (CM / CP) doivent être exportées.
            </DialogDescription>
          </DialogHeader>
          <div className="space-y-2 py-1">
            {PRIMAIRE_KINDS.map((k) => (
              <button
                key={k.kind}
                onClick={() => modalClass && handleExportPrimaire(modalClass, k.kind)}
                disabled={modalBusyKind !== null || generatingAll}
                className="w-full flex items-center justify-between gap-3 px-4 py-3 rounded-xl border border-slate-200 bg-white hover:border-emerald-400 hover:bg-emerald-50/50 disabled:opacity-60 transition text-left"
              >
                <div>
                  <p className="text-sm font-bold text-slate-800">{k.label}</p>
                  <p className="text-[11px] text-slate-500">{k.equivalence}</p>
                </div>
                {modalBusyKind === k.kind
                  ? <Loader2 className="w-4 h-4 animate-spin text-emerald-600" />
                  : <Download className="w-4 h-4 text-emerald-600" />}
              </button>
            ))}
          </div>
          <Button
            onClick={() => modalClass && handleGenerateAllPrimaire(modalClass)}
            disabled={modalBusyKind !== null || generatingAll}
            className="w-full bg-emerald-600 hover:bg-emerald-700 text-white"
          >
            {generatingAll ? (
              <><Loader2 className="w-4 h-4 mr-2 animate-spin" /> Génération des 4 fichiers…</>
            ) : (
              <><Download className="w-4 h-4 mr-2" /> Générer les 4 fichiers (les 3 trimestres + formative)</>
            )}
          </Button>
          <p className="text-[10px] text-slate-400 text-center pb-1">
            Format exact du template officiel — feuille « Notes - {modalClass?.name || 'classe'} »,
            matières avec Note obtenue (CM) et Note perfectionnement (CP).
          </p>
        </DialogContent>
      </Dialog>
    </div>
  );
}

// ─── Grille des cartes classes ───────────────────────────────────────────

function ClassCardGrid({
  classes, loading, busyClassId, onSelect, hint,
}: {
  classes: ClassRow[];
  loading: boolean;
  busyClassId: string | null;
  onSelect: (cls: ClassRow) => void;
  hint?: string;
}) {
  if (loading) {
    return (
      <div className="grid grid-cols-2 md:grid-cols-3 lg:grid-cols-4 gap-3">
        {Array.from({ length: 8 }).map((_, i) => (
          <div key={i} className="h-24 rounded-xl bg-slate-100 animate-pulse" />
        ))}
      </div>
    );
  }
  if (classes.length === 0) {
    return (
      <div className="bg-white rounded-xl border border-slate-200 shadow-sm p-8 text-center">
        <School className="w-10 h-10 text-slate-300 mx-auto mb-2" />
        <p className="text-sm text-slate-500 font-medium">Aucune classe disponible pour ce niveau.</p>
      </div>
    );
  }
  return (
    <div className="grid grid-cols-2 md:grid-cols-3 lg:grid-cols-4 gap-3">
      {classes.map((cls) => (
        <button
          key={cls.id}
          onClick={() => onSelect(cls)}
          disabled={busyClassId !== null}
          className={cn(
            'bg-white rounded-xl border border-slate-200 shadow-sm p-4 text-left hover:shadow-md hover:border-emerald-400 transition group',
            busyClassId !== null && 'opacity-60 cursor-not-allowed',
          )}
        >
          <div className="flex items-center justify-between mb-2">
            <div className="w-9 h-9 rounded-lg flex items-center justify-center shrink-0" style={{ backgroundColor: '#E8F5E9' }}>
              <svg viewBox="0 0 24 24" className="w-5 h-5" fill="#217346">
                <path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8l-6-6zm-1 7V3.5L18.5 9H13z" />
              </svg>
            </div>
            {busyClassId === cls.id
              ? <Loader2 className="w-4 h-4 animate-spin text-emerald-600" />
              : <Download className="w-4 h-4 text-slate-300 group-hover:text-emerald-600 transition" />}
          </div>
          <h4 className="text-sm font-bold text-slate-800 truncate" title={cls.name}>{cls.name}</h4>
          <p className="text-[11px] text-slate-500">
            {typeof cls.studentCount === 'number' ? `${cls.studentCount} élève${cls.studentCount > 1 ? 's' : ''}` : 'Classe physique'}
          </p>
          {hint && <p className="text-[10px] text-slate-400 mt-1 line-clamp-2">{hint}</p>}
        </button>
      ))}
    </div>
  );
}

/** Grille informative (maternelle) — cartes non cliquables. */
function ClassInfoGrid({
  classes, loading, accent,
}: {
  classes: ClassRow[];
  loading: boolean;
  accent: 'amber';
}) {
  if (loading) {
    return (
      <div className="grid grid-cols-2 md:grid-cols-3 lg:grid-cols-4 gap-3">
        {Array.from({ length: 4 }).map((_, i) => (
          <div key={i} className="h-20 rounded-xl bg-slate-100 animate-pulse" />
        ))}
      </div>
    );
  }
  if (classes.length === 0) {
    return (
      <div className="bg-white rounded-xl border border-slate-200 shadow-sm p-6 text-center">
        <Baby className="w-9 h-9 text-slate-300 mx-auto mb-2" />
        <p className="text-sm text-slate-500 font-medium">Aucune classe de maternelle disponible.</p>
      </div>
    );
  }
  return (
    <div className="grid grid-cols-2 md:grid-cols-3 lg:grid-cols-4 gap-3">
      {classes.map((cls) => (
        <div key={cls.id} className="bg-white rounded-xl border border-amber-200 shadow-sm p-4">
          <div className="flex items-center gap-2 mb-1">
            <Baby className={cn('w-4 h-4', accent === 'amber' ? 'text-amber-600' : 'text-slate-400')} />
            <h4 className="text-sm font-bold text-slate-800 truncate" title={cls.name}>{cls.name}</h4>
          </div>
          <p className="text-[11px] text-slate-500">
            {typeof cls.studentCount === 'number' ? `${cls.studentCount} élève${cls.studentCount > 1 ? 's' : ''}` : 'Classe physique'}
          </p>
        </div>
      ))}
    </div>
  );
}
