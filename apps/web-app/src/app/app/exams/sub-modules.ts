/**
 * ============================================================================
 * EXAMS MODULE - SUB-MODULES CONFIGURATION
 * ============================================================================
 *
 * Les onglets sont affichés APRÈS sélection du niveau scolaire.
 * Depuis la V10 (miroirs bilingues), la piste linguistique est DÉDUITE du
 * niveau : Nursery/Primary → EN, Maternelle/Primaire/Secondaire → FR.
 * L'onglet "Agrégation & Stats Globales" a été supprimé.
 * L'onglet "Paramétrage" a été renommé en "Paramètres" et refondu.
 * L'onglet "Conseils de classe" a été supprimé (plus utilisé, tous niveaux).
 * ============================================================================
 */

import {
  LayoutDashboard,
  FileEdit,
  CheckSquare,
  Calculator,
  FileText,
  BarChart3,
  History,
  Calendar,
  ClipboardList,
  SlidersHorizontal,
  Lock,
  RotateCcw,
  Landmark,
  ScrollText,
  TrendingUp,
  Award,
  FileSpreadsheet,
} from 'lucide-react';

export const EXAMS_SUB_MODULES = [
  {
    id: 'dashboard',
    label: 'Tableau de bord',
    href: '/app/exams',
    icon: LayoutDashboard
  },
  {
    id: 'evaluations',
    label: 'Évaluations',
    href: '/app/exams/evaluations',
    icon: Calendar
  },
  {
    id: 'grades',
    label: 'Saisie des notes',
    href: '/app/exams/grades',
    icon: FileEdit
  },
  {
    id: 'validation',
    label: 'Validation',
    href: '/app/exams/validation',
    icon: CheckSquare
  },
  {
    id: 'unlock-requests',
    label: 'Déverrouillage',
    href: '/app/exams/unlock-requests',
    icon: Lock
  },
  {
    // ⭐ 2026-12-12 — Rattrapage absence/maladie (demande promoteur) :
    //    NOUVEL onglet JUSTE APRÈS Déverrouillage, organisé EXACTEMENT comme
    //    la Saisie des notes (trimestres → classes → évaluations → fiche
    //    adaptée au niveau et à la piste linguistique). Seuls les élèves
    //    marqués ABSENT/SICK en session normale y apparaissent, dans leur
    //    classe. Validation enseignante DIRECTE (aucune demande de
    //    déverrouillage) ; après validation la fiche se verrouille — seule
    //    l'administration peut modifier — et la note se reporte AUTOMATIQUEMENT
    //    dans Registre / Bulletins / Récap (elle lit la table grades).
    //    Disponible pour tous les niveaux et les deux pistes.
    id: 'retakes',
    label: 'Rattrapage',
    href: '/app/exams/retakes',
    icon: RotateCcw
  },
  {
    id: 'registre',
    label: 'Registre des notes',
    href: '/app/exams/registre',
    icon: ClipboardList
  },
  {
    // ⭐ V10g — Récapitulatif trimestriel (piste anglophone uniquement) :
    // First CA + Second CA + Examination = /100 par matière.
    // Onglet masqué pour les niveaux francophones (useExamSubModules).
    id: 'term-recap',
    label: 'Récapitulatif trimestriel',
    href: '/app/exams/recap',
    icon: Calculator
  },
  {
    id: 'bulletins',
    label: 'Bulletins',
    href: '/app/exams/bulletins',
    icon: FileText
  },
  {
    // ⭐ 2026-12-10 — Importation Educmaster (juste après Bulletins).
    //    Génère les fichiers Excel d'importation des notes pour la plateforme
    //    nationale Educ Master (MEMP), en reproduisant exactement les
    //    templates officiels :
    //    · SECONDAIRE : notes-<trimestre>-<classe>.xlsx — une feuille par
    //      matière (Moy. interro | Devoir 1 | Devoir 2) + feuille Conduite.
    //    · PRIMAIRE : note-evaluation-<type>-<classe>.xlsx — feuille unique
    //      « Notes - <classe> » (Note obtenue = CM, Note perfectionnement = CP),
    //      4 types d'évaluation (formative = mensuelle 1 T1, sommative 1/2/3 =
    //      certificative T1/T2/T3). L'interface s'adapte au niveau sélectionné.
    id: 'educmaster-import',
    label: 'Importation Educmaster',
    href: '/app/exams/educmaster-import',
    icon: FileSpreadsheet
  },
  {
    // ⭐ 2026-09-30 — Tableau d'honneur / Distinctions (par niveau scolaire)
    //    Génère certificats individuels + tableau collectif à partir des
    //    moyennes des élèves. Connecté aux notes/moyennes du trimestre.
    id: 'distinction',
    label: 'Distinction',
    href: '/app/exams/distinction',
    icon: Award
  },
  {
    id: 'proc-verbal',
    label: 'Procès-verbal',
    href: '/app/exams/proc-verbal',
    icon: ScrollText
  },
  {
    id: 'promotion',
    label: 'Promotion & Redoublement',
    href: '/app/exams/promotion',
    icon: TrendingUp
  },
  {
    id: 'analytics',
    label: 'Statistiques',
    href: '/app/exams/analytics',
    icon: BarChart3
  },
  {
    // ⭐ Examens nationaux (CEP / BEPC / Baccalauréat / CAP) — candidats présentés
    //    par l'école aux patronats (Academia Federis). Onglet dynamique :
    //    sous-onglets CEP/BEPC/Bac/CAP selon les classes CM2/3ème/Terminale/Terminale CAP.
    //    Masqué pour Maternelle et les pistes anglophones (useExamSubModules).
    //    ⭐ 2026-09-30 — Déplacé APRÈS Statistiques (au lieu d'avant).
    id: 'national-exams',
    label: 'Examens nationaux',
    href: '/app/exams/national-exams',
    icon: Landmark
  },
  {
    id: 'audit',
    label: 'Audit',
    href: '/app/exams/audit',
    icon: History
  },
  {
    id: 'settings',
    label: 'Paramètres',
    href: '/app/exams/settings',
    icon: SlidersHorizontal
  },
];
