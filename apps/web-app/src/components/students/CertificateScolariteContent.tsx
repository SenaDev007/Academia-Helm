"use client";

/**
 * ============================================================================
 * CERTIFICAT DE SCOLARITÉ — Refonte 2026-12-12 (demande promoteur)
 * ============================================================================
 * Hiérarchie IDENTIQUE au module Examens : cartes des NIVEAUX (maternelle /
 * primaire / secondaire) → cartes des CLASSES du niveau → liste des élèves
 * de la classe.
 *
 * Le bouton « Certificat » n'OUVRE PLUS le téléchargement direct : il ouvre
 * un PANNEAU D'ÉDITION à côté (modal large) où l'on vérifie et renseigne les
 * champs assiduité / conduite / travail / observation particulière, avec :
 *   · dates DYNAMIQUES préremplies et modifiables (GET
 *     /students/:id/certificate-data) : première inscription (min
 *     enrollmentDate) et « élève du cours X depuis le … » (inscription
 *     courante) ;
 *   · numéro EduMaster de l'élève (Student.educMasterMatricule) ;
 *   · cachet + signature du directeur/directrice DU NIVEAU (même source que
 *     les bulletins : school_directors + DocumentSealsService) ;
 *   · champs remplis en STYLE MANUSCRIT (police Caveat) : bleu gras pour
 *     assiduité/conduite/travail/dates, ROUGE pour l'observation particulière ;
 *   · FORMAT A5 OBLIGATOIRE (148 × 210 mm), même en-tête officiel école que
 *     les bulletins (République / Ministère / École + logo, via
 *     drawOfficialHeader) ;
 *   · bouton VALIDER → sauvegarde + téléchargement du PDF.
 * ============================================================================
 */
import { useState, useEffect, useCallback, useMemo } from "react";
import { Loader2, Search, FileText, Download, Award, AlertCircle, RefreshCw, ChevronLeft, ChevronRight, Users, X, CheckCircle2, GraduationCap, School, Inbox, Ban, ClipboardCheck } from "lucide-react";
import { toast } from "sonner";
import { useModuleContext } from "@/hooks/useModuleContext";
import { useAppSession } from "@/contexts/AppSessionContext";
import { loadPdfLibs } from "@/lib/exports/pdf-loader";
import { drawOfficialHeader, drawFooter, type SchoolHeader } from "@/lib/exports/finance-exports";

// ─── Types ────────────────────────────────────────────────────────────────────

interface StudentRow {
  id: string; firstName: string; lastName: string;
  matricule?: string; studentCode?: string;
  gender?: string; dateOfBirth?: string; placeOfBirth?: string;
  className?: string; classLevel?: string;
  enrollmentDate?: string; status: string;
  schoolLevelCode?: string;
  studentEnrollments?: Array<{ class?: { name?: string }; enrolledAt?: string }>;
}

interface ClassRow {
  id: string;
  name: string;
  code?: string;
  schoolLevel?: { id?: string; name?: string; code?: string } | null;
}

/** ⭐ 2026-12-14 — Demande de certificat (GET /students/certificate-requests) */
interface CertRequestRow {
  id: string;
  studentId: string;
  status: string; // PENDING | APPROVED | REJECTED | COMPLETED
  note: string | null;
  rejectionReason: string | null;
  documentId: string | null;
  createdAt: string;
  processedAt: string | null;
  studentFirstName: string;
  studentLastName: string;
  matricule: string;
  className: string | null;
  parentFirstName: string | null;
  parentLastName: string | null;
  parentEmail: string | null;
  parentPhone: string | null;
  parentAccountEmail: string | null;
}

/** Données dynamiques de la fiche — GET /students/:id/certificate-data */
interface CertificateData {
  student: {
    firstName: string; lastName: string; gender?: string;
    dateOfBirth?: string; matricule?: string;
    educMasterMatricule?: string | null;
  };
  firstEnrollmentDate?: string | null;
  classSinceDate?: string | null;
  className?: string | null;
  schoolLevelId?: string | null;
  director: {
    holderName?: string | null;
    holderRole?: string | null;
    signatureDataUrl?: string | null;
    nominativeCircularDataUrl?: string | null;
    nominativeRectangularDataUrl?: string | null;
    institutionalCircularDataUrl?: string | null;
  };
}

const MONTH_FR = ["", "Janvier", "Février", "Mars", "Avril", "Mai", "Juin", "Juillet", "Août", "Septembre", "Octobre", "Novembre", "Décembre"];
function formatDateFR(d?: string | null): string {
  if (!d) return "";
  const date = new Date(d);
  if (isNaN(date.getTime())) return "";
  return `${date.getDate()} ${MONTH_FR[date.getMonth() + 1]} ${date.getFullYear()}`;
}

/** Niveaux officiels — miroir module Examens (labels FR, codes EN mappés). */
const LEVELS: Array<{ code: string; label: string; icon: typeof School }> = [
  { code: 'MATERNELLE', label: 'Maternelle', icon: School },
  { code: 'PRIMAIRE', label: 'Primaire', icon: GraduationCap },
  { code: 'SECONDAIRE', label: 'Secondaire', icon: Award },
];

function levelOfCode(code?: string | null): string {
  const c = (code || '').toUpperCase();
  if (c.includes('MATERN') || c === 'NURSERY') return 'MATERNELLE';
  if (c.includes('PRIMAIRE') || c === 'PRIMARY') return 'PRIMAIRE';
  if (c.includes('SECONDAIRE') || c === 'SECONDARY') return 'SECONDAIRE';
  return 'PRIMAIRE';
}

/** Palette manuscrite — bleu officiel (champs remplis) / rouge (observation). */
const HANDWRITING_BLUE = "#1D4ED8";
const HANDWRITING_RED = "#DC2626";

export default function CertificateScolariteContent() {
  const { tenant, academicYear, schoolLevel } = useModuleContext();
  const { user } = useAppSession();

  // ── Hiérarchie : niveaux → classes → élèves ──
  const [selectedLevel, setSelectedLevel] = useState<string | null>(null);
  const [selectedClass, setSelectedClass] = useState<ClassRow | null>(null);

  const [students, setStudents] = useState<StudentRow[]>([]);
  const [classes, setClasses] = useState<ClassRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [search, setSearch] = useState("");
  const [editStudent, setEditStudent] = useState<StudentRow | null>(null);
  const [directorName, setDirectorName] = useState("");
  // ⭐ FIX 2026-12-19 « faux élèves dans les classes » — l'ANCIENNE implémentation
  //    chargeait /api/students SANS limit → l'API répondait par pages de 50 et
  //    seuls les 50 PREMIERS élèves (tri alphabétique) étaient chargés : chaque
  //    classe n'affichait qu'un sous-ensemble aléatoire d'élèves (souvent d'une
  //    autre classe). Désormais : les élèves sont chargés PAR CLASSE via le
  //    filtre classId (même source que les modules Élève / Finance / Examens qui
  //    affichent les élèves dans leurs vraies classes), avec pagination complète.
  const [loadingStudents, setLoadingStudents] = useState(false);

  // ⭐ 2026-12-14 — DEMANDES DE CERTIFICAT (parent → école) : sous-onglets
  //    « Générer un certificat » / « Demandes de certificat ». Le lien
  //    profond de la notification (?tab=certificates&subtab=requests) ouvre
  //    directement le sous-onglet Demandes.
  const [mainTab, setMainTab] = useState<"generate" | "requests">(() => {
    if (typeof window !== "undefined") {
      try {
        const sp = new URLSearchParams(window.location.search);
        if (sp.get("subtab") === "requests") return "requests";
      } catch { /* SSR / navigation inattendue → repli Generate */ }
    }
    return "generate";
  });
  const [activeRequestId, setActiveRequestId] = useState<string | null>(null);
  const [activeRequestStudent, setActiveRequestStudent] = useState<StudentRow | null>(null);
  const [activeRequestLevel, setActiveRequestLevel] = useState<string>("PRIMAIRE");
  const [pendingCount, setPendingCount] = useState(0);

  // ⭐ DEMANDES — approuver puis ouvrir DIRECTEMENT la fiche de génération
  //    (le système pré-remplit : quel parent, quel élève — cf. demande).
  const openRequestInEditor = useCallback((row: CertRequestRow) => {
    setActiveRequestStudent({
      id: row.studentId,
      firstName: row.studentFirstName || "",
      lastName: row.studentLastName || "",
      matricule: row.matricule || undefined,
      className: row.className || undefined,
      status: "ACTIVE",
    });
    setActiveRequestLevel(levelOfCode(row.className || ""));
    setActiveRequestId(row.id);
    setMainTab("generate");
  }, []);

  const loadStudents = useCallback(async (cls: ClassRow | null) => {
    if (!academicYear?.id || !cls) { setStudents([]); return; }
    setLoadingStudents(true);
    try {
      // ⭐ FIX 2026-12-19 — élèves de CETTE classe (filtre classId contraint à
      //    l'année académique côté API) + pagination complète (200/page, 5
      //    pages max = 1000 élèves/classe, garde-fou anti-boucle).
      const collected: StudentRow[] = [];
      const pageSize = 200;
      for (let page = 1; page <= 5; page++) {
        const params = new URLSearchParams({
          classId: cls.id,
          academicYearId: academicYear.id,
          status: 'ACTIVE',
          limit: String(pageSize),
          page: String(page),
        });
        const res = await fetch(`/api/students?${params.toString()}`, { credentials: "include" });
        if (!res.ok) throw new Error("Failed to load students");
        const data = await res.json();
        const list: StudentRow[] = Array.isArray(data) ? data : (data?.data || []);
        collected.push(...list);
        const total = Number(data?.total ?? list.length);
        if (!Array.isArray(data) && collected.length >= total) break;
        if (list.length < pageSize) break;
      }
      setStudents(collected);
    } catch { setStudents([]); } finally { setLoadingStudents(false); }
  }, [academicYear?.id]);

  /** ⭐ FIX 2026-12-19 — effectifs VRAIS par classe (total côté API, limit=1).
   *  Les cartes « X élève(s) » de l'étape 2 ne mentent plus : chaque total
   *  vient du compteur paginé de /api/students?classId=…&academicYearId=…. */
  const [classCounts, setClassCounts] = useState<Record<string, number>>({});

  const loadClassCounts = useCallback(async (classList: ClassRow[]) => {
    if (!academicYear?.id || classList.length === 0) return;
    const next: Record<string, number> = {};
    // Par lots de 8 pour ne pas saturer le BFF (les écoles ont 10-60 classes).
    for (let i = 0; i < classList.length; i += 8) {
      const batch = classList.slice(i, i + 8);
      const results = await Promise.all(batch.map(async (c) => {
        try {
          const params = new URLSearchParams({
            classId: c.id, academicYearId: academicYear.id!, status: 'ACTIVE', limit: '1',
          });
          const res = await fetch(`/api/students?${params.toString()}`, { credentials: "include" });
          if (!res.ok) return [c.id, null] as const;
          const data = await res.json();
          const total = Array.isArray(data) ? data.length : Number(data?.total ?? 0);
          return [c.id, Number.isFinite(total) ? total : null] as const;
        } catch { return [c.id, null] as const; }
      }));
      for (const [id, total] of results) {
        if (total != null) next[id] = total;
      }
    }
    setClassCounts((prev) => ({ ...prev, ...next }));
  }, [academicYear?.id]);

  const loadClasses = useCallback(async () => {
    if (!academicYear?.id) return;
    try {
      const res = await fetch(`/api/all-classes?academicYearId=${encodeURIComponent(academicYear.id)}`, { credentials: "include" });
      if (res.ok) {
        const data = await res.json();
        setClasses(Array.isArray(data) ? data : []);
      }
    } catch { /* cartes niveaux vides si échec */ } finally { setLoading(false); }
  }, [academicYear?.id]);

  useEffect(() => { loadClasses(); }, [loadClasses]);
  // ⭐ FIX 2026-12-19 — effectifs par classe dès que les classes sont connues.
  useEffect(() => { if (classes.length > 0) loadClassCounts(classes); }, [classes, loadClassCounts]);
  // ⭐ FIX 2026-12-19 — élèves de la classe sélectionnée (filtre classId).
  useEffect(() => { loadStudents(selectedClass); }, [selectedClass?.id, loadStudents]); // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    (async () => {
      try { const r = await fetch('/api/settings/identity', { credentials: "include" }); if (r.ok) { const d = await r.json(); setDirectorName(d.directorName || d.director || ''); } } catch {}
    })();
  }, []);

  // ── Étape 1 : cartes NIVEAUX (groupées depuis les classes du tenant) ──
  const levelsSummary = useMemo(() => {
    const map = new Map<string, { classes: ClassRow[] }>();
    for (const lv of LEVELS) map.set(lv.code, { classes: [] });
    for (const c of classes) {
      const code = levelOfCode(c.schoolLevel?.code || c.schoolLevel?.name);
      map.get(code)?.classes.push(c);
    }
    // Classes SANS niveau connu → rangées dans PRIMAIRE par défaut
    return LEVELS.map(lv => ({ ...lv, classes: map.get(lv.code)!.classes }));
  }, [classes]);

  const classesOfLevel = useMemo(() => {
    if (!selectedLevel) return [];
    const lv = levelsSummary.find(l => l.code === selectedLevel);
    return [...(lv?.classes ?? [])].sort((a, b) => (a.name || '').localeCompare(b.name || '', 'fr'));
  }, [levelsSummary, selectedLevel]);

  // Élèves de la classe sélectionnée — chargés PAR CLASSE via classId
  // (⭐ FIX 2026-12-19 : plus de sous-ensemble global tronqué à 50 élèves).
  const studentsOfClass = useMemo(() => students, [students]);

  const searchedStudents = useMemo(() => {
    if (!search.trim()) return studentsOfClass;
    const q = search.toLowerCase().trim();
    return studentsOfClass.filter(s =>
      `${s.lastName} ${s.firstName}`.toLowerCase().includes(q) ||
      (s.matricule || '').toLowerCase().includes(q));
  }, [studentsOfClass, search]);

  // ── ÉTAPE 3 : liste élèves + panneau d'édition ──
  if (selectedClass) {
    return (
      <div className="space-y-4">
        <div className="flex items-center justify-between bg-white rounded-xl border border-slate-200 p-4 flex-wrap gap-3">
          <div className="flex items-center gap-3 min-w-0">
            <button onClick={() => setSelectedClass(null)} className="p-2 hover:bg-slate-100 rounded-lg text-slate-500">
              <ChevronLeft className="h-5 w-5" />
            </button>
            <div className="min-w-0">
              <h2 className="text-sm font-bold text-slate-900 truncate">{selectedClass.name}</h2>
              <p className="text-xs text-slate-500">
                {LEVELS.find(l => l.code === selectedLevel)?.label} · {searchedStudents.length} élève(s) — cliquez « Certificat » pour ouvrir la fiche éditable (A5)
              </p>
            </div>
          </div>
          <div className="flex items-center gap-2">
            <div className="relative">
              <Search className="absolute left-3 top-1/2 -translate-y-1/2 h-4 w-4 text-slate-400" />
              <input type="text" placeholder="Rechercher un élève…" value={search} onChange={e => setSearch(e.target.value)} className="w-56 pl-10 pr-4 py-2 border border-slate-200 rounded-lg text-sm" />
            </div>
            <button onClick={() => loadStudents(selectedClass)} className="p-2 border border-slate-200 rounded-lg text-slate-500 hover:bg-slate-100" title="Rafraîchir"><RefreshCw className="h-4 w-4" /></button>
          </div>
        </div>

        {loadingStudents ? (
          <div className="flex items-center justify-center py-12"><Loader2 className="h-6 w-6 animate-spin text-blue-600" /><span className="ml-2 text-sm text-slate-500">Chargement des élèves…</span></div>
        ) : searchedStudents.length === 0 ? (
          <div className="bg-white rounded-xl border border-slate-200 p-8 text-center"><AlertCircle className="h-12 w-12 text-slate-300 mx-auto mb-3" /><p className="font-medium text-slate-600">Aucun élève dans cette classe</p></div>
        ) : (
          <div className="bg-white rounded-xl border border-slate-200 overflow-hidden">
            <table className="w-full text-sm">
              <thead><tr className="bg-slate-50 border-b border-slate-200">
                <th className="text-left px-4 py-3 font-semibold text-slate-700">N°</th>
                <th className="text-left px-4 py-3 font-semibold text-slate-700">Nom et Prénom</th>
                <th className="text-left px-4 py-3 font-semibold text-slate-700">Matricule</th>
                <th className="text-center px-4 py-3 font-semibold text-slate-700">Action</th>
              </tr></thead>
              <tbody>
                {searchedStudents.map((s, idx) => (
                  <tr key={s.id} className="border-b border-slate-100 hover:bg-slate-50/50">
                    <td className="px-4 py-3 text-slate-400">{idx + 1}</td>
                    <td className="px-4 py-3 font-medium text-slate-900">{s.lastName} {s.firstName}</td>
                    <td className="px-4 py-3 text-slate-600">{s.matricule || s.studentCode || '—'}</td>
                    <td className="px-4 py-3 text-center">
                      <button onClick={() => setEditStudent(s)} className="inline-flex items-center gap-1.5 px-3 py-1.5 bg-blue-600 hover:bg-blue-700 text-white rounded-lg text-xs font-bold">
                        <FileText className="w-3 h-3" /> Certificat
                      </button>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}

        {editStudent && (
          <CertificateEditModal
            student={editStudent}
            levelCode={levelOfCode(selectedClass.schoolLevel?.code || selectedLevel)}
            academicYearId={academicYear?.id || ''}
            tenantName={tenant?.name || ''}
            fallbackDirector={directorName}
            onClose={() => setEditStudent(null)}
          />
        )}
      </div>
    );
  }

  // ── ÉTAPE 2 : cartes CLASSES du niveau ──
  if (selectedLevel) {
    const lvLabel = LEVELS.find(l => l.code === selectedLevel)?.label || selectedLevel;
    return (
      <div className="space-y-4">
        <div className="flex items-center justify-between bg-white rounded-xl border border-slate-200 p-4">
          <div className="flex items-center gap-3">
            <button onClick={() => setSelectedLevel(null)} className="p-2 hover:bg-slate-100 rounded-lg text-slate-500">
              <ChevronLeft className="h-5 w-5" />
            </button>
            <div className="p-2 bg-blue-50 rounded-lg"><Award className="h-5 w-5 text-blue-600" /></div>
            <div>
              <h2 className="text-sm font-bold text-slate-900">Niveau {lvLabel}</h2>
              <p className="text-xs text-slate-500">Étape 2 — sélectionnez la classe pour afficher ses élèves</p>
            </div>
          </div>
        </div>
        {classesOfLevel.length === 0 ? (
          <div className="bg-white rounded-xl border border-slate-200 p-8 text-center"><School className="h-12 w-12 text-slate-300 mx-auto mb-3" /><p className="font-medium text-slate-600">Aucune classe configurée pour ce niveau</p></div>
        ) : (
          <div className="grid grid-cols-1 md:grid-cols-2 xl:grid-cols-3 gap-5">
            {classesOfLevel.map(c => {
              // ⭐ FIX 2026-12-19 — VRAI total d'élèves de la classe (compteur
              //    API paginé via classId), plus un sous-ensemble tronqué.
              const count = classCounts[c.id];
              return (
                <button
                  key={c.id}
                  onClick={() => { setSelectedClass(c); setSearch(''); }}
                  className="bg-white rounded-2xl border-2 border-slate-200 hover:border-blue-400 hover:shadow-md transition-all text-left p-5"
                >
                  <div className="flex items-center gap-3">
                    <div className="w-10 h-10 rounded-xl bg-blue-600 text-white flex items-center justify-center font-bold text-sm flex-shrink-0">
                      {(c.name || '?').slice(0, 2).toUpperCase()}
                    </div>
                    <div className="min-w-0">
                      <h3 className="text-base font-bold text-slate-900 truncate">{c.name}</h3>
                      <p className="text-xs text-slate-500 flex items-center gap-1">
                        <Users className="w-3 h-3" /> {count ?? '…'} élève(s)
                      </p>
                    </div>
                    <ChevronRight className="h-4 w-4 text-blue-500 ml-auto" />
                  </div>
                </button>
              );
            })}
          </div>
        )}
      </div>
    );
  }

  // ── ÉTAPE 1 : cartes NIVEAUX ──
  return (
    <div className="space-y-4">
      <div className="flex items-center justify-between bg-white rounded-xl border border-slate-200 p-4 flex-wrap gap-3">
        <div className="flex items-center gap-3">
          <div className="p-2 bg-blue-50 rounded-lg"><Award className="h-5 w-5 text-blue-600" /></div>
          <div>
            <h2 className="text-sm font-bold text-slate-900">Certificat de Scolarité</h2>
            <p className="text-xs text-slate-500">{mainTab === "generate" ? "Étape 1 — sélectionnez le niveau scolaire" : "Demandes envoyées par les parents depuis leur espace"}</p>
          </div>
        </div>
        <div className="flex items-center gap-2">
          <button
            onClick={() => setMainTab("generate")}
            className={`inline-flex items-center gap-1.5 px-3 py-2 rounded-lg text-xs font-bold transition ${mainTab === "generate" ? "bg-blue-600 text-white" : "border border-slate-200 text-slate-600 hover:bg-slate-100"}`}
          >
            <FileText className="w-3.5 h-3.5" /> Générer un certificat
          </button>
          <button
            onClick={() => setMainTab("requests")}
            className={`relative inline-flex items-center gap-1.5 px-3 py-2 rounded-lg text-xs font-bold transition ${mainTab === "requests" ? "bg-blue-600 text-white" : "border border-slate-200 text-slate-600 hover:bg-slate-100"}`}
          >
            <Inbox className="w-3.5 h-3.5" /> Demandes de certificat
            {pendingCount > 0 && (
              <span className="inline-flex items-center justify-center min-w-[18px] h-[18px] px-1 rounded-full bg-amber-400 text-[10px] font-extrabold text-slate-900">{pendingCount}</span>
            )}
          </button>
          <button onClick={() => { loadClasses(); if (classes.length > 0) loadClassCounts(classes); }} className="p-2 border border-slate-200 rounded-lg text-slate-500 hover:bg-slate-100" title="Rafraîchir"><RefreshCw className="h-4 w-4" /></button>
        </div>
      </div>

      {mainTab === "requests" ? (
        <CertificateRequestsPanel
          academicYearId={academicYear?.id || ""}
          onApprove={openRequestInEditor}
          onPendingCount={setPendingCount}
        />
      ) : (
      <>
      {loading && classes.length === 0 ? (
        <div className="flex items-center justify-center py-12"><Loader2 className="h-6 w-6 animate-spin text-blue-600" /><span className="ml-2 text-sm text-slate-500">Chargement…</span></div>
      ) : (
        <div className="grid grid-cols-1 md:grid-cols-3 gap-5">
          {levelsSummary.map(lv => (
            <button
              key={lv.code}
              onClick={() => { setSelectedLevel(lv.code); setSearch(''); }}
              className="bg-white rounded-2xl border-2 border-slate-200 hover:border-blue-400 hover:shadow-md transition-all text-left p-6"
            >
              <div className="flex items-center gap-4">
                <div className="w-12 h-12 rounded-2xl bg-gradient-to-br from-blue-600 to-indigo-700 text-white flex items-center justify-center flex-shrink-0">
                  <lv.icon className="h-6 w-6" />
                </div>
                <div className="min-w-0">
                  <h3 className="text-lg font-bold text-slate-900">Niveau {lv.label}</h3>
                  <p className="text-xs text-slate-500">{lv.classes.length} classe(s)</p>
                </div>
                <ChevronRight className="h-5 w-5 text-blue-500 ml-auto" />
              </div>
            </button>
          ))}
        </div>
      )}
      </>
      )}

      {/* ⭐ DEMANDES — fiche de génération ouverte depuis une demande parent :
          pré-remplie (parent → élève), la validation marque la demande
          COMPLETED et le parent reçoit le PDF dans son espace. */}
      {activeRequestStudent && (
        <CertificateEditModal
          student={activeRequestStudent}
          levelCode={activeRequestLevel}
          academicYearId={academicYear?.id || ""}
          tenantName={tenant?.name || ""}
          fallbackDirector={directorName}
          requestId={activeRequestId || undefined}
          onClose={() => { setActiveRequestStudent(null); setActiveRequestId(null); }}
        />
      )}
    </div>
  );
}

// ═══════════════════════════════════════════════════════════════════════════════
// ⭐ 2026-12-14 — SOUS-ONGLET « DEMANDES DE CERTIFICAT » (parent → école)
//    L'école voit QUI demande (parent + élève), approuve → la fiche de
//    génération s'ouvre pré-remplie, rejette (motif requis), ou constate
//    l'historique COMPLETED/REJECTED.
// ═══════════════════════════════════════════════════════════════════════════════

const REQUEST_STATUS_STYLES: Record<string, string> = {
  PENDING: "bg-amber-100 text-amber-800 border-amber-200",
  APPROVED: "bg-blue-100 text-blue-800 border-blue-200",
  COMPLETED: "bg-emerald-100 text-emerald-800 border-emerald-200",
  REJECTED: "bg-red-100 text-red-700 border-red-200",
};
const REQUEST_STATUS_LABELS: Record<string, string> = {
  PENDING: "En attente",
  APPROVED: "Approuvée",
  COMPLETED: "Livrée",
  REJECTED: "Refusée",
};

function CertificateRequestsPanel({
  academicYearId,
  onApprove,
  onPendingCount,
}: {
  academicYearId: string;
  onApprove: (row: CertRequestRow) => void;
  onPendingCount: (n: number) => void;
}) {
  const [rows, setRows] = useState<CertRequestRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [rejecting, setRejecting] = useState<CertRequestRow | null>(null);
  const [rejectReason, setRejectReason] = useState("");

  const load = useCallback(async () => {
    setLoading(true);
    try {
      const params = new URLSearchParams();
      if (academicYearId) params.set("academicYearId", academicYearId);
      const res = await fetch(`/api/students/certificate-requests?${params.toString()}`, { credentials: "include" });
      const data = await res.json().catch(() => null);
      const items: CertRequestRow[] = Array.isArray(data?.items) ? data.items : [];
      setRows(items);
      onPendingCount(items.filter(r => r.status === "PENDING").length);
    } catch {
      setRows([]);
    } finally {
      setLoading(false);
    }
  }, [academicYearId, onPendingCount]);

  useEffect(() => { load(); }, [load]);

  const approve = async (row: CertRequestRow) => {
    setBusyId(row.id);
    try {
      const res = await fetch(`/api/students/certificate-requests/${row.id}/process`, {
        method: "PATCH",
        credentials: "include",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ status: "APPROVED" }),
      });
      if (!res.ok) {
        const d = await res.json().catch(() => null);
        throw new Error(d?.message || `HTTP ${res.status}`);
      }
      toast.success(`Demande approuvée — fiche de ${row.studentLastName || ""} ${row.studentFirstName || ""} ouverte`);
      onApprove(row);
      load();
    } catch (e: any) {
      toast.error("Approbation impossible", { description: e.message });
    } finally {
      setBusyId(null);
    }
  };

  const reject = async () => {
    if (!rejecting) return;
    if (!rejectReason.trim()) {
      toast.error("Indiquez le motif du refus");
      return;
    }
    setBusyId(rejecting.id);
    try {
      const res = await fetch(`/api/students/certificate-requests/${rejecting.id}/process`, {
        method: "PATCH",
        credentials: "include",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ status: "REJECTED", rejectionReason: rejectReason.trim() }),
      });
      if (!res.ok) {
        const d = await res.json().catch(() => null);
        throw new Error(d?.message || `HTTP ${res.status}`);
      }
      toast.success("Demande refusée — le parent est notifié du motif");
      setRejecting(null);
      setRejectReason("");
      load();
    } catch (e: any) {
      toast.error("Refus impossible", { description: e.message });
    } finally {
      setBusyId(null);
    }
  };

  const fmtDate = (iso?: string | null) => {
    if (!iso) return "—";
    const d = new Date(iso);
    return isNaN(d.getTime()) ? "—" : d.toLocaleDateString("fr-FR", { day: "2-digit", month: "short", year: "numeric" }) + " " + d.toLocaleTimeString("fr-FR", { hour: "2-digit", minute: "2-digit" });
  };

  return (
    <div className="space-y-3">
      <div className="flex items-center justify-between bg-white rounded-xl border border-slate-200 px-4 py-3">
        <p className="text-xs text-slate-500">
          Les parents demandent depuis leur module <b>Documents</b> (web + mobile) — chaque demande arrive avec une notification et une sonnerie.
        </p>
        <button onClick={load} className="p-2 border border-slate-200 rounded-lg text-slate-500 hover:bg-slate-100" title="Rafraîchir"><RefreshCw className="h-4 w-4" /></button>
      </div>

      {loading ? (
        <div className="flex items-center justify-center py-12"><Loader2 className="h-6 w-6 animate-spin text-blue-600" /><span className="ml-2 text-sm text-slate-500">Chargement des demandes…</span></div>
      ) : rows.length === 0 ? (
        <div className="bg-white rounded-xl border border-slate-200 p-10 text-center">
          <Inbox className="h-12 w-12 text-slate-300 mx-auto mb-3" />
          <p className="font-medium text-slate-600">Aucune demande de certificat</p>
          <p className="text-xs text-slate-400 mt-1">Les demandes des parents apparaîtront ici avec notification.</p>
        </div>
      ) : (
        <div className="bg-white rounded-xl border border-slate-200 overflow-hidden">
          <table className="w-full text-sm">
            <thead>
              <tr className="bg-slate-50 border-b border-slate-200">
                <th className="text-left px-4 py-3 font-semibold text-slate-700">Reçue le</th>
                <th className="text-left px-4 py-3 font-semibold text-slate-700">Élève</th>
                <th className="text-left px-4 py-3 font-semibold text-slate-700">Parent</th>
                <th className="text-left px-4 py-3 font-semibold text-slate-700">Message</th>
                <th className="text-left px-4 py-3 font-semibold text-slate-700">Statut</th>
                <th className="text-right px-4 py-3 font-semibold text-slate-700">Action</th>
              </tr>
            </thead>
            <tbody>
              {rows.map(r => {
                const parentName = [r.parentFirstName, r.parentLastName].filter(Boolean).join(" ") || r.parentAccountEmail || "—";
                return (
                  <tr key={r.id} className="border-b border-slate-100 hover:bg-slate-50/50 align-top">
                    <td className="px-4 py-3 text-slate-500 whitespace-nowrap">{fmtDate(r.createdAt)}</td>
                    <td className="px-4 py-3">
                      <p className="font-medium text-slate-900">{r.studentLastName} {r.studentFirstName}</p>
                      <p className="text-xs text-slate-500">{r.className || "—"} · {r.matricule || "—"}</p>
                    </td>
                    <td className="px-4 py-3">
                      <p className="font-medium text-slate-800">{parentName}</p>
                      <p className="text-xs text-slate-500">{r.parentPhone || r.parentEmail || r.parentAccountEmail || "—"}</p>
                    </td>
                    <td className="px-4 py-3 max-w-[220px]">
                      <p className="text-xs text-slate-600">{r.note || "—"}</p>
                      {r.status === "REJECTED" && r.rejectionReason && (
                        <p className="text-xs text-red-600 mt-1">Motif : {r.rejectionReason}</p>
                      )}
                      {r.status === "COMPLETED" && r.documentId && (
                        <p className="text-xs text-emerald-600 mt-1">Certificat livré ✓</p>
                      )}
                    </td>
                    <td className="px-4 py-3">
                      <span className={`inline-flex px-2.5 py-1 rounded-full border text-[11px] font-bold ${REQUEST_STATUS_STYLES[r.status] || "bg-slate-100 text-slate-600 border-slate-200"}`}>
                        {REQUEST_STATUS_LABELS[r.status] || r.status}
                      </span>
                    </td>
                    <td className="px-4 py-3 text-right whitespace-nowrap">
                      {r.status === "PENDING" && (
                        <div className="inline-flex items-center gap-1.5">
                          <button
                            onClick={() => approve(r)}
                            disabled={busyId === r.id}
                            className="inline-flex items-center gap-1.5 px-3 py-1.5 bg-blue-600 hover:bg-blue-700 disabled:opacity-50 text-white rounded-lg text-xs font-bold"
                          >
                            {busyId === r.id ? <Loader2 className="w-3 h-3 animate-spin" /> : <ClipboardCheck className="w-3 h-3" />}
                            Approuver
                          </button>
                          <button
                            onClick={() => { setRejecting(r); setRejectReason(""); }}
                            disabled={busyId === r.id}
                            className="inline-flex items-center gap-1.5 px-3 py-1.5 border border-red-200 text-red-600 hover:bg-red-50 disabled:opacity-50 rounded-lg text-xs font-bold"
                          >
                            <Ban className="w-3 h-3" /> Rejeter
                          </button>
                        </div>
                      )}
                      {r.status === "APPROVED" && (
                        <button onClick={() => onApprove(r)} className="inline-flex items-center gap-1.5 px-3 py-1.5 bg-blue-600 hover:bg-blue-700 text-white rounded-lg text-xs font-bold">
                          <FileText className="w-3 h-3" /> Générer le certificat
                        </button>
                      )}
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      )}

      {/* Mini-modal de refus (motif obligatoire) */}
      {rejecting && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/40 p-4">
          <div className="bg-white rounded-2xl border border-slate-200 shadow-xl w-full max-w-md p-5">
            <div className="flex items-center justify-between mb-3">
              <h3 className="text-sm font-bold text-slate-900">Rejeter la demande</h3>
              <button onClick={() => setRejecting(null)} className="p-1.5 hover:bg-slate-100 rounded-lg text-slate-500"><X className="h-4 w-4" /></button>
            </div>
            <p className="text-xs text-slate-500 mb-3">
              Demande de <b>{rejecting.studentLastName} {rejecting.studentFirstName}</b> — le parent recevra le motif.
            </p>
            <textarea
              value={rejectReason}
              onChange={e => setRejectReason(e.target.value)}
              placeholder="Motif du refus (visible par le parent)…"
              rows={3}
              className="w-full border border-slate-200 rounded-lg p-3 text-sm focus:outline-none focus:ring-2 focus:ring-blue-500"
            />
            <div className="flex justify-end gap-2 mt-4">
              <button onClick={() => setRejecting(null)} className="px-4 py-2 rounded-lg border border-slate-200 text-slate-600 text-sm font-bold">Annuler</button>
              <button
                onClick={reject}
                disabled={busyId === rejecting.id}
                className="px-4 py-2 rounded-lg bg-red-600 hover:bg-red-700 disabled:opacity-50 text-white text-sm font-bold"
              >
                {busyId === rejecting.id ? "Enregistrement…" : "Rejeter la demande"}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

// ═══════════════════════════════════════════════════════════════════════════════
// PANNEAU D'ÉDITION DU CERTIFICAT (modal large, ouverture à côté de la liste)
// ═══════════════════════════════════════════════════════════════════════════════

function CertificateEditModal({
  student,
  levelCode,
  academicYearId,
  tenantName,
  fallbackDirector,
  onClose,
  requestId,
}: {
  student: StudentRow;
  levelCode: string;
  academicYearId: string;
  tenantName: string;
  fallbackDirector: string;
  onClose: () => void;
  /** ⭐ DEMANDES — si la fiche répond à une demande parent, sa validation
      marque la demande COMPLETED (le parent reçoit le PDF + notif). */
  requestId?: string;
}) {
  const { tenant } = useModuleContext();
  const [loadingData, setLoadingData] = useState(true);
  const [saving, setSaving] = useState(false);
  const [certData, setCertData] = useState<CertificateData | null>(null);
  const [schoolInfo, setSchoolInfo] = useState<any>({});

  // Champs éditables (préremplis dynamiquement)
  const [assiduite, setAssiduite] = useState("");
  const [conduite, setConduite] = useState("");
  const [travail, setTravail] = useState("");
  const [observation, setObservation] = useState("");
  const [firstEnrollmentDate, setFirstEnrollmentDate] = useState<string>("");
  const [classSinceDate, setClassSinceDate] = useState<string>("");
  const [classNameField, setClassNameField] = useState<string>("");
  const [eduMaster, setEduMaster] = useState<string>("");

  useEffect(() => {
    (async () => {
      setLoadingData(true);
      try {
        // Données dynamiques de la fiche (dates, EduMaster, directeur + cachets)
        try {
          const r = await fetch(`/api/students/${student.id}/certificate-data${academicYearId ? `?academicYearId=${encodeURIComponent(academicYearId)}` : ''}`, { credentials: 'include' });
          if (r.ok) {
            const d: CertificateData = await r.json();
            setCertData(d);
            if (d.firstEnrollmentDate) setFirstEnrollmentDate(new Date(d.firstEnrollmentDate).toISOString().split('T')[0]);
            if (d.classSinceDate) setClassSinceDate(new Date(d.classSinceDate).toISOString().split('T')[0]);
            setClassNameField(d.className || student.className || '');
            setEduMaster(d.student.educMasterMatricule || '');
          }
        } catch { /* champs laissés à remplir à la main */ }
        // Identité école (en-tête officiel — même source que les bulletins)
        try {
          const r = await fetch('/api/settings/identity', { credentials: 'include' });
          if (r.ok) setSchoolInfo(await r.json());
        } catch {}
      } finally { setLoadingData(false); }
    })();
  }, [student.id, academicYearId]);

  const fetchLogoBase64 = async (url: string): Promise<string | null> => {
    try {
      const r = await fetch(url, { credentials: "include" });
      if (!r.ok) return null;
      const b = await r.blob();
      return await new Promise(res => { const rd = new FileReader(); rd.onloadend = () => res(rd.result as string); rd.onerror = () => res(null); rd.readAsDataURL(b); });
    } catch { return null; }
  };

  /** Charge le TTF manuscrit (Caveat) pour jsPDF — retourne le nom de police. */
  const loadHandwritingFont = async (doc: any): Promise<string> => {
    try {
      const res = await fetch('/fonts/caveat.ttf');
      if (!res.ok) throw new Error('font missing');
      const buf = await res.arrayBuffer();
      const b64 = arrayBufferToBase64(buf);
      doc.addFileToVFS('Caveat.ttf', b64);
      doc.addFont('Caveat.ttf', 'Caveat', 'normal');
      return 'Caveat';
    } catch {
      return 'times'; // repli honnête : serif classique si la police manque
    }
  };

  const arrayBufferToBase64 = (buf: ArrayBuffer): string => {
    const bytes = new Uint8Array(buf);
    let bin = '';
    const chunk = 0x8000;
    for (let i = 0; i < bytes.length; i += chunk) {
      bin += String.fromCharCode.apply(null, Array.from(bytes.subarray(i, i + chunk)) as any);
    }
    return btoa(bin);
  };

  /** Texte manuscrit « en gras » : double tracé décalé (police à 1 graisse). */
  const handText = (doc: any, text: string, x: number, y: number, color: string, align?: 'left' | 'center' | 'right') => {
    doc.setTextColor(color);
    doc.text(text, x, y, { align: align ?? 'left' });
    doc.text(text, x + 0.18, y, { align: align ?? 'left' }); // simul-bold
    doc.setTextColor(30, 30, 30);
  };

  const handleValidate = async () => {
    if (saving) return;
    setSaving(true);
    try {
      const { jsPDF } = await loadPdfLibs();

      // En-tête officiel (identique aux bulletins — République/Ministère/École)
      const logoUrl = schoolInfo.logoUrl || schoolInfo.logo || (tenant?.id ? `/api/tenants/${tenant.id}/logo` : null);
      const logoBase64 = logoUrl ? await fetchLogoBase64(logoUrl) : null;
      const header: SchoolHeader = {
        schoolName: schoolInfo.schoolName || schoolInfo.name || tenantName || 'Établissement',
        schoolLogoUrl: logoBase64,
        schoolAddress: schoolInfo.address || schoolInfo.schoolAddress || null,
        schoolPhone: schoolInfo.phone || schoolInfo.schoolPhone || null,
        schoolEmail: schoolInfo.email || schoolInfo.schoolEmail || null,
        schoolLevel: levelCode,
      };

      // ⭐ FORMAT A5 OBLIGATOIRE (148 × 210 mm)
      const doc = new jsPDF({ orientation: 'portrait', unit: 'mm', format: 'a5' });
      const pageWidth = doc.internal.pageSize.getWidth();   // 148
      const pageHeight = doc.internal.pageSize.getHeight(); // 210
      const margin = 11;

      drawOfficialHeader(doc, header, pageWidth, logoBase64 || undefined);

      const handFont = await loadHandwritingFont(doc);

      let y = 46;
      // Titre encadré
      doc.setLineWidth(0.5);
      doc.rect(pageWidth / 2 - 38, y, 76, 9);
      doc.setFont('times', 'bold'); doc.setFontSize(12); doc.setTextColor(20, 20, 20);
      doc.text('CERTIFICAT DE SCOLARITE', pageWidth / 2, y + 6.3, { align: 'center' });
      y += 17;

      doc.setFont('times', 'normal'); doc.setFontSize(9.5); doc.setTextColor(30, 30, 30);

      const studentName = `${certData?.student.lastName || student.lastName || ''} ${certData?.student.firstName || student.firstName || ''}`.trim();
      const birthPlace = student.placeOfBirth || '........................................';
      const birthDate = student.dateOfBirth ? formatDateFR(student.dateOfBirth) : '........................................';
      const matricule = student.matricule || student.studentCode || '............';
      const firstEnrollment = firstEnrollmentDate ? formatDateFR(firstEnrollmentDate) : '..........................';
      const today = formatDateFR(new Date().toISOString());

      const label = (t: string) => doc.text(t, margin, y);
      const writeLine = (t: string, dy = 5.4) => { doc.text(t, margin, y); y += dy; };

      writeLine(`Le Directeur de l'École ${header.schoolName || ''}`);
      writeLine('');
      // Nom de l'élève : manuscrit bleu gras
      label('Atteste que l\u2019élève : ');
      doc.setFont(handFont, 'normal'); doc.setFontSize(11.5);
      handText(doc, studentName, margin + doc.getTextWidth('Atteste que l\u2019élève : ') + 1, y, HANDWRITING_BLUE);
      doc.setFont('times', 'normal'); doc.setFontSize(9.5);
      y += 5.8;
      writeLine(`Né(e) à : ${birthPlace}`);
      writeLine(`Le : ${birthDate}`);
      writeLine('');
      // Matricule + numéro EduMaster (bleu gras manuscrit)
      label('Inscrit sous le N° Matricule : ');
      doc.setFont(handFont, 'normal'); doc.setFontSize(11);
      handText(doc, matricule, margin + doc.getTextWidth('Inscrit sous le N° Matricule : ') + 1, y, HANDWRITING_BLUE);
      if (eduMaster.trim()) {
        const afterMat = margin + doc.getTextWidth('Inscrit sous le N° Matricule : ') + 1 + doc.getTextWidth(matricule) + 4;
        doc.setFont('times', 'normal'); doc.setFontSize(9.5);
        doc.text('et le N° EduMaster :', afterMat, y);
        doc.setFont(handFont, 'normal'); doc.setFontSize(11);
        handText(doc, eduMaster.trim(), afterMat + doc.getTextWidth('et le N° EduMaster :') + 1.5, y, HANDWRITING_BLUE);
      }
      doc.setFont('times', 'normal'); doc.setFontSize(9.5);
      y += 5.8;
      // « a fréquenté l'école du … au … » — date d'inscription DYNAMIQUE (modifiable)
      writeLine(`a fréquenté l\u2019École`);
      label('du : ');
      doc.setFont(handFont, 'normal'); doc.setFontSize(11);
      handText(doc, firstEnrollment, margin + doc.getTextWidth('du : ') + 1, y, HANDWRITING_BLUE);
      doc.setFont('times', 'normal'); doc.setFontSize(9.5);
      doc.text(`au : ${today}`, margin + doc.getTextWidth('du : ') + 1 + doc.getTextWidth(firstEnrollment) + 5, y);
      y += 6.2;
      // « Élève du cours X depuis le … » — date DYNAMIQUE (modifiable)
      label('Élève du cours : ');
      const courseX = margin + doc.getTextWidth('Élève du cours : ') + 1;
      doc.setFont(handFont, 'normal'); doc.setFontSize(11);
      handText(doc, classNameField || '............', courseX, y, HANDWRITING_BLUE);
      doc.setFont('times', 'normal'); doc.setFontSize(9.5);
      const sinceLabel = 'depuis le : ';
      doc.text(sinceLabel, courseX + doc.getTextWidth(classNameField || '............') + 3, y);
      doc.setFont(handFont, 'normal'); doc.setFontSize(11);
      handText(doc, classSinceDate ? formatDateFR(classSinceDate) : '..........................',
        courseX + doc.getTextWidth(classNameField || '............') + 3 + doc.getTextWidth(sinceLabel) + 1, y, HANDWRITING_BLUE);
      doc.setFont('times', 'normal'); doc.setFontSize(9.5);
      y += 7;
      writeLine('et mérite les notes suivantes :');
      y += 2.5;

      // ── Assiduité / Conduite / Travail : pointillés + valeur manuscrite bleue ──
      const notes = [['Assiduité', assiduite], ['Conduite', conduite], ['Travail', travail]];
      notes.forEach(([g, val]) => {
        doc.setFont('times', 'normal'); doc.setFontSize(9.5);
        const labelT = `${g} : `;
        doc.text(labelT, margin + 6, y);
        const labelW = doc.getTextWidth(labelT);
        const dotsStart = margin + 6 + labelW;
        const valueW = val.trim() ? doc.getTextWidth(val.trim()) * 1.15 + 3 : 0; // Caveat ≈ 15 % plus étroit que times
        const dotsEnd = pageWidth - margin - 6;
        doc.setLineDashPattern([0.5, 0.5], 0);
        doc.setDrawColor(100, 100, 100); doc.setLineWidth(0.2);
        doc.line(dotsStart + valueW, y - 1, dotsEnd, y - 1);
        doc.setLineDashPattern([], 0);
        if (val.trim()) {
          doc.setFont(handFont, 'normal'); doc.setFontSize(11);
          handText(doc, val.trim(), dotsStart + 1.5, y, HANDWRITING_BLUE);
        }
        y += 6.4;
      });
      y += 4;

      // ── Observations particulières (valeur manuscrite ROUGE) ──
      doc.setFont('times', 'bold'); doc.setFontSize(9.5);
      doc.setLineWidth(0.5);
      doc.rect(pageWidth / 2 - 42, y, 84, 7.5);
      doc.text('OBSERVATIONS PARTICULIERES', pageWidth / 2, y + 5.2, { align: 'center' });
      y += 12.5;
      doc.setFont('times', 'normal'); doc.setFontSize(9);
      const obsLines = observation.trim()
        ? doc.splitTextToSize(observation.trim(), pageWidth - 2 * margin - 4)
        : [''];
      for (let i = 0; i < Math.max(2, obsLines.length); i++) {
        const line = obsLines[i] || '';
        doc.setLineDashPattern([0.5, 0.5], 0);
        doc.setDrawColor(100, 100, 100); doc.setLineWidth(0.2);
        doc.line(margin, y - 1, pageWidth - margin, y - 1);
        doc.setLineDashPattern([], 0);
        if (line) {
          doc.setFont(handFont, 'normal'); doc.setFontSize(10.5);
          handText(doc, line, margin + 1.5, y, HANDWRITING_RED);
          doc.setFont('times', 'normal'); doc.setFontSize(9);
        }
        y += 6;
      }
      y += 6;

      // ── Ville / date + DIRECTEUR + cachets + signature DU NIVEAU ──
      doc.setFont('times', 'normal'); doc.setFontSize(9.5);
      doc.text(`${schoolInfo.city || ''}, le ${formatDateFR(new Date().toISOString())}`, margin, y);
      const sigX = pageWidth - margin - 46;
      doc.setFont('times', 'bold');
      doc.text(`Le Directeur`, sigX + 8, y);

      const director = certData?.director;
      const directorNameValue = director?.holderName || fallbackDirector || '';
      // Signature manuscrite du directeur du niveau (image data-URL)
      if (director?.signatureDataUrl) {
        try { doc.addImage(director.signatureDataUrl, sigX, y + 3, 40, 13); } catch {}
      }
      // Cachet circulaire nominatif + cachet rectangulaire (comme bulletins)
      let sealX = sigX;
      if (director?.nominativeCircularDataUrl) {
        try { doc.addImage(director.nominativeCircularDataUrl, sealX, y + 4, 18, 18); sealX += 20; } catch {}
      }
      if (director?.nominativeRectangularDataUrl) {
        try { doc.addImage(director.nominativeRectangularDataUrl, sealX, y + 4, 22, 12); } catch {}
      }
      if (directorNameValue) {
        doc.setFont(handFont, 'normal'); doc.setFontSize(11);
        handText(doc, directorNameValue, pageWidth - margin, y + 21, HANDWRITING_BLUE, 'right');
      }

      drawFooter(doc, pageWidth, pageHeight, 1);

      doc.save(`certificat_scolarite_${student.lastName || ''}_${student.firstName || ''}.pdf`);

      // ⭐ 2026-12-14 (demande promoteur) — TRANSMISSION AU PARENT : le PDF
      //    est aussi ARCHIVÉ côté serveur (R2 + student_documents, type
      //    SCHOOL_CERTIFICATE) et les responsables légaux sont notifiés —
      //    le parent visualise et télécharge le certificat dans son module
      //    Documents (web + mobile). Échec non bloquant : le téléchargement
      //    local reste le résultat principal.
      let archived = false;
      try {
        const dataUri = doc.output('datauristring');
        const r2 = await fetch(`/api/students/${student.id}/certificates`, {
          method: 'POST',
          credentials: 'include',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            pdfDataUrl: dataUri,
            academicYearId: academicYearId || undefined,
          }),
        });
        archived = r2.ok;
        if (!r2.ok) {
          console.warn('Archive certificat:', r2.status);
        } else {
          // ⭐ DEMANDES (2026-12-14) — ce certificat répond à une demande
          //    parent : marquer COMPLETED avec le documentId. Le parent a
          //    déjà reçu CERTIFICATE_GENERATED via le POST ci-dessus.
          try {
            const d = await r2.json();
            if (requestId && d?.document?.id) {
              await fetch(`/api/students/certificate-requests/${requestId}/process`, {
                method: 'PATCH',
                credentials: 'include',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ status: 'COMPLETED', documentId: d.document.id }),
              });
            }
          } catch { /* marquage non bloquant */ }
        }
      } catch (archiveErr) {
        console.warn('Archive certificat impossible:', archiveErr);
      }

      toast.success('✅ Certificat validé — PDF A5 sauvegardé et téléchargé', {
        description: archived
          ? 'Archivé côté serveur — le parent le reçoit dans son module Documents (notification envoyée).'
          : 'Champs manuscrits bleu (assiduité/conduite/travail), rouge (observation) + cachet du directeur.',
      });
    } catch (e: any) {
      console.error('Certificate error:', e);
      toast.error("Erreur", { description: e.message });
    } finally { setSaving(false); }
  };

  // ── Aperçu A5 (148:210) avec police manuscrite locale ──
  const previewLabel = (labelText: string, value: string, red = false) => (
    <div className="flex items-baseline gap-1 flex-wrap">
      <span>{labelText}</span>
      {value ? (
        <span className="cert-hand" style={{ color: red ? HANDWRITING_RED : HANDWRITING_BLUE, fontSize: 'clamp(13px, 1.6vw, 17px)' }}>{value}</span>
      ) : (
        <span className="flex-1 border-b border-dotted border-slate-400 min-w-[80px]" />
      )}
    </div>
  );

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4">
      <style>{`
        @font-face { font-family: 'CaveatLocal'; src: url('/fonts/caveat.woff2') format('woff2'); }
        .cert-hand { font-family: 'CaveatLocal', cursive; font-weight: 700; }
      `}</style>
      <div className="bg-white rounded-2xl w-full max-w-6xl max-h-[92vh] overflow-hidden flex flex-col shadow-2xl">
        {/* En-tête modal */}
        <div className="flex items-center justify-between px-6 py-4 border-b border-slate-200 bg-gradient-to-r from-blue-50 to-indigo-50">
          <div>
            <h3 className="text-base font-bold text-slate-900">
              Certificat de scolarité — {student.lastName} {student.firstName}
            </h3>
            <p className="text-xs text-slate-500">
              Vérifiez et complétez les champs, puis cliquez « Valider » : PDF A5 sauvegardé + téléchargé.
            </p>
          </div>
          <button onClick={onClose} className="p-2 hover:bg-slate-100 rounded-lg text-slate-500"><X className="h-5 w-5" /></button>
        </div>

        <div className="flex-1 overflow-auto grid grid-cols-1 lg:grid-cols-[5fr_4fr] gap-0">
          {/* Colonne gauche : formulaire */}
          <div className="p-6 space-y-4 overflow-auto">
            {loadingData && (
              <div className="flex items-center gap-2 text-sm text-slate-500 py-2">
                <Loader2 className="h-4 w-4 animate-spin" /> Chargement des données dynamiques (dates, EduMaster, directeur)…
              </div>
            )}
            {/* Identité (lecture seule) */}
            <div className="grid grid-cols-2 gap-3 text-sm">
              <div className="bg-slate-50 rounded-lg px-3 py-2">
                <p className="text-[10px] uppercase font-bold text-slate-400">Matricule</p>
                <p className="font-semibold text-slate-800">{student.matricule || student.studentCode || '—'}</p>
              </div>
              <div className="bg-slate-50 rounded-lg px-3 py-2">
                <p className="text-[10px] uppercase font-bold text-slate-400">N° EduMaster</p>
                <input value={eduMaster} onChange={e => setEduMaster(e.target.value)} className="w-full bg-transparent font-semibold text-slate-800 focus:outline-none" placeholder="—" />
              </div>
            </div>
            {/* Dates dynamiques modifiables */}
            <div className="grid grid-cols-2 gap-3">
              <div>
                <label className="block text-[10px] font-bold uppercase tracking-wide text-slate-400 mb-1">
                  Inscrit (1<sup>ère</sup> entrée) — dynamique
                </label>
                <input type="date" value={firstEnrollmentDate} onChange={e => setFirstEnrollmentDate(e.target.value)}
                  className="w-full border border-slate-200 rounded-lg px-3 py-2 text-sm" />
              </div>
              <div>
                <label className="block text-[10px] font-bold uppercase tracking-wide text-slate-400 mb-1">
                  Élève du cours — depuis le (dynamique)
                </label>
                <input type="date" value={classSinceDate} onChange={e => setClassSinceDate(e.target.value)}
                  className="w-full border border-slate-200 rounded-lg px-3 py-2 text-sm" />
              </div>
            </div>
            <div>
              <label className="block text-[10px] font-bold uppercase tracking-wide text-slate-400 mb-1">Élève du cours (classe)</label>
              <input value={classNameField} onChange={e => setClassNameField(e.target.value)}
                className="w-full border border-slate-200 rounded-lg px-3 py-2 text-sm" />
            </div>
            {/* Notes — manuscrit bleu */}
            <div className="grid grid-cols-1 sm:grid-cols-3 gap-3">
              {[
                { label: 'Assiduité', value: assiduite, set: setAssiduite },
                { label: 'Conduite', value: conduite, set: setConduite },
                { label: 'Travail', value: travail, set: setTravail },
              ].map(f => (
                <div key={f.label}>
                  <label className="block text-[10px] font-bold uppercase tracking-wide text-slate-400 mb-1">
                    {f.label} <span className="text-blue-600 normal-case font-semibold">— écrit en bleu</span>
                  </label>
                  <input value={f.value} onChange={e => f.set(e.target.value)} placeholder="ex. Bonne"
                    className="w-full border border-slate-200 rounded-lg px-3 py-2 text-sm cert-hand" style={{ fontFamily: 'CaveatLocal, cursive', fontSize: 17, color: HANDWRITING_BLUE }} />
                </div>
              ))}
            </div>
            {/* Observation — manuscrit rouge */}
            <div>
              <label className="block text-[10px] font-bold uppercase tracking-wide text-slate-400 mb-1">
                Observation particulière <span className="text-red-600 normal-case font-semibold">— écrit en rouge</span>
              </label>
              <textarea rows={3} value={observation} onChange={e => setObservation(e.target.value)} placeholder="Ex. Élève sérieux et appliqué…"
                className="w-full border border-slate-200 rounded-lg px-3 py-2 text-sm cert-hand" style={{ fontFamily: 'CaveatLocal, cursive', fontSize: 17, color: HANDWRITING_RED }} />
            </div>
            {/* Cachets détectés */}
            {certData?.director && (
              <div className="flex items-center gap-2 text-xs text-slate-500 bg-emerald-50 border border-emerald-100 rounded-lg px-3 py-2">
                <CheckCircle2 className="h-4 w-4 text-emerald-600" />
                {certData.director.holderName
                  ? <>Directeur du niveau : <b>{certData.director.holderName}</b> — signature + cachet appliqués au PDF.</>
                  : <>Aucun directeur configuré pour ce niveau — le nom « {fallbackDirector || 'Le Directeur'} » sera imprimé (configurez Paramètres → Directeurs).</>}
              </div>
            )}
            <div className="flex items-center justify-end gap-2 pt-2">
              <button onClick={onClose} className="px-4 py-2 border border-slate-200 rounded-lg text-sm font-semibold text-slate-600 hover:bg-slate-50">Annuler</button>
              <button onClick={handleValidate} disabled={saving || loadingData}
                className="inline-flex items-center gap-2 px-5 py-2 bg-emerald-600 hover:bg-emerald-700 disabled:opacity-50 text-white rounded-lg text-sm font-bold">
                {saving ? <Loader2 className="h-4 w-4 animate-spin" /> : <Download className="h-4 w-4" />}
                Valider — Sauvegarder (PDF A5)
              </button>
            </div>
          </div>

          {/* Colonne droite : APERÇU A5 (148 × 210) */}
          <div className="bg-slate-100 p-6 overflow-auto border-l border-slate-200">
            <p className="text-[10px] font-bold uppercase tracking-wide text-slate-400 mb-2">Aperçu (format A5 — 148 × 210 mm)</p>
            <div className="bg-white shadow-lg mx-auto relative" style={{ width: 'min(100%, 320px)', aspectRatio: '148 / 210' }}>
              <div className="absolute inset-0 overflow-hidden" style={{ fontSize: 'clamp(7px, 1.1vw, 10px)', padding: '8%' }}>
                <div className="text-center border border-slate-300 rounded-sm px-1 py-0.5 mb-1">
                  <p className="font-serif font-bold" style={{ fontSize: 'clamp(8px, 1.3vw, 12px)' }}>CERTIFICAT DE SCOLARITE</p>
                </div>
                <p className="font-serif mb-0.5">Le Directeur de l&apos;École {schoolInfo.schoolName || schoolInfo.name || tenantName || '…'}</p>
                <p className="font-serif mb-0.5">Atteste que l&apos;élève : <span className="cert-hand" style={{ color: HANDWRITING_BLUE }}>{student.lastName} {student.firstName}</span></p>
                <p className="font-serif mb-0.5">Né(e) à : {student.placeOfBirth || '………………………'}</p>
                <p className="font-serif mb-0.5">Le : {student.dateOfBirth ? formatDateFR(student.dateOfBirth) : '………………………'}</p>
                <p className="font-serif mb-0.5">Inscrit sous le N° Matricule : <span className="cert-hand" style={{ color: HANDWRITING_BLUE }}>{student.matricule || student.studentCode || '…'}</span>
                  {eduMaster && <> et le N° EduMaster : <span className="cert-hand" style={{ color: HANDWRITING_BLUE }}>{eduMaster}</span></>}
                </p>
                <p className="font-serif mb-0.5">a fréquenté l&apos;École du : <span className="cert-hand" style={{ color: HANDWRITING_BLUE }}>{firstEnrollmentDate ? formatDateFR(firstEnrollmentDate) : '…'}</span> au : {formatDateFR(new Date().toISOString())}</p>
                <p className="font-serif mb-1">Élève du cours : <span className="cert-hand" style={{ color: HANDWRITING_BLUE }}>{classNameField || '…'}</span> depuis le : <span className="cert-hand" style={{ color: HANDWRITING_BLUE }}>{classSinceDate ? formatDateFR(classSinceDate) : '…'}</span></p>
                <p className="font-serif mb-0.5">et mérite les notes suivantes :</p>
                {previewLabel('Assiduité :', assiduite)}
                {previewLabel('Conduite :', conduite)}
                {previewLabel('Travail :', travail)}
                <div className="text-center border border-slate-300 rounded-sm px-1 py-0.5 mt-1 mb-0.5">
                  <p className="font-serif font-bold">OBSERVATIONS PARTICULIERES</p>
                </div>
                {observation.trim()
                  ? <p className="cert-hand" style={{ color: HANDWRITING_RED }}>{observation}</p>
                  : <div className="border-b border-dotted border-slate-400 mb-2" />}
                <div className="flex justify-between items-end mt-2">
                  <p className="font-serif">{schoolInfo.city || ''}, le {formatDateFR(new Date().toISOString())}</p>
                  <div className="text-right">
                    <p className="font-serif font-bold">Le Directeur</p>
                    {certData?.director?.holderName && <p className="cert-hand" style={{ color: HANDWRITING_BLUE }}>{certData.director.holderName}</p>}
                  </div>
                </div>
              </div>
            </div>
          </div>
        </div>
      </div>
    </div>
  );
}
