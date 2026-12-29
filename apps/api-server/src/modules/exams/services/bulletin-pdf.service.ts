/**
 * ============================================================================
 * BULLETIN PDF SERVICE - MODULE 3
 * ============================================================================
 *
 * Génération de bulletins officiels avec:
 *   - En-tête officiel du pays de l'école tenante (République + drapeau +
 *     ministère + école) — ⭐ Batch 212 : résolu selon tenant.countryId via
 *     DocumentHeaderService (plus de libellés béninois codés en dur).
 *   - Tableau conforme au carnet de correspondance:
 *     * Maternelle: TS/S/PS par matière
 *     * Primaire: CM/18, CP/2, Total/20, Seuil de réussite
 *   - Synthèse (moyenne, rang, mention, moy. classe)
 *   - QR code de vérification
 *   - Signatures (Titulaire, Directeur, Parents)
 *
 * Utilise PuppeteerPoolService (HTML → PDF) comme le module Élèves.
 * Format A4 portrait (une seule page — retour promoteur 2026-11-24).
 * ============================================================================
 */

import { Injectable, InternalServerErrorException, Logger } from '@nestjs/common';
import { PuppeteerPoolService } from '../../../common/services/puppeteer-pool.service';
import { ConfigService } from '@nestjs/config';
// ⭐ Batch 212 — en-têtes officiels par pays (République + ministère × palier)
import {
  DocumentHeaderService,
  DocumentHeader,
  type DocumentTutelleTier,
} from '../../../common/services/document-header.service';
// ⭐ 2026-12-17 (retour promoteur) — police manuscrite EMBARQUÉE (Caveat, OFL)
//    pour les champs dynamiques des bulletins maternelle/primaire (assiduité,
//    discipline, qualités remarquables, analyse des résultats et
//    recommandations) : rendu « rempli à la main » en rouge. Base64 => aucune
//    ressource externe (le moteur rend en domcontentloaded + 150 ms).
import { MANUSCRIPT_FONT_BASE64 } from '../../../common/manuscript-font.data';
import * as QRCode from 'qrcode';
// ⭐ 2026-12-22 (retour promoteur) — signature du directeur sur FOND TRANSPARENT
//    (le fond blanc de l'image récupérée masquait le cachet circulaire).
import sharp from 'sharp';

/**
 * ⭐ Batch 212 — tenantId FICTIF (jamais en base) servant uniquement à obtenir
 *    le REPLI BÉNIN du service central quand la payload ne transporte pas de
 *    tenantId : resolveCountry() ne trouve pas ce tenant → fallback Bénin
 *    officiel du service, sans duplication des libellés dans ce générateur.
 */
const FALLBACK_TENANT_ID = '__batch212_repli_benin__';

export interface BulletinPdfData {
  // École
  schoolName: string;
  /** ⭐ Batch 212 — optionnel : pays de l'école résolu via DocumentHeaderService. */
  tenantId?: string;
  schoolLogo?: string | null;
  schoolAddress?: string;
  schoolPhone?: string;
  schoolEmail?: string;
  schoolSlogan?: string;
  isSecondary?: boolean;
  // Année + période
  academicYearName: string;
  periodName: string;
  evaluationTypeName: string;
  evaluationTypeCode?: string;
  // Classe
  className: string;
  // Élève
  studentName: string;
  studentMatricule?: string;
  studentGender?: string;
  // ⭐ Photo de l'élève (data URL ou URL HTTP) — résolue depuis student_photos
  studentPhotoUrl?: string | null;
  // Niveau scolaire
  isMaternelle: boolean;
  // ⭐ Piste linguistique (FR | EN) — déclenche le layout anglophone si 'EN'
  scopeLang?: 'FR' | 'EN' | null;
  // ⭐ 2026-09-29 — isSecondaryLevel : vrai pour TOUS les bulletins
  //    secondaires (FR trimestriel, FR évaluation, ET EN Report Book).
  //    Utilisé par buildHtmlAnglophone pour savoir si on doit afficher la
  //    section Conduct (résolue côté backend depuis conduct_ledger +
  //    sanctions du module Vie Scolaire).
  isSecondaryLevel?: boolean;
  // ⭐ SECONDAIRE — « Bulletin d'évaluation » (un seul type d'évaluation à la
  //    fois : Interrogation écrite 1, Devoir surveillé 2, …) : même standard
  //    graphique que le bulletin trimestriel CEG, mais tableau simple
  //    Discipline | Note /20 | Rang | Appréciation + moyenne de l'évaluation.
  isSecondaryEval?: boolean;
  // ⭐ Vue par matière (2026-09-27) — quand ce flag est true, le backend
  //    génère un PDF « Vue par matière » : tableau par matière avec colonnes
  //    EM1 | EM2 | Moy. EM | EC | Moyenne gén. pour une période donnée
  //    (utilisé par le sous-onglet « Bulletin trimestriel et annuel » >
  //    « Moyennes trimestrielles » > toggle « Vue par matière »).
  //    Les valeurs par matière (em1/em2/moyEm/ec/moyenne) sont dans
  //    subject.vueParMatiere (cf. plus bas).
  isVueParMatiere?: boolean;
  // ⭐ 2026-12-26 (retour promoteur) — Bulletin ANNUEL (sous-onglet « Bulletin
  //    trimestriel et annuel » > « Moyennes annuelles ») : le titre du PDF
  //    devient « Bulletin annuel — {année} » au lieu du « Bulletin trimestriel »
  //    codé en dur (anomalie : le bulletin annuel s'intitulait « trimestriel »).
  //    Posé par le payload annuel du front (buildAnnualPayload).
  isAnnual?: boolean;
  // ⭐ Champs anglophones spécifiques (page 1 + page 2 du bulletin anglophone)
  studentAge?: number | null;
  studentBirthDate?: string | null;
  admissionNumber?: string | null;
  sessionYear?: string | null;       // ex: "2024-2025"
  termEndingDate?: string | null;    // ex: "Friday, April 11, 2025"
  nextTermStartDate?: string | null; // ex: "Monday, May 5, 2025"
  numberOfSubjects?: number | null;  // pour mark obtainable
  // ⭐ Annotations anglophones éditables (auto-générées si null, mais modifiables par l'utilisateur)
  enTeacherComment?: string | null;
  enDirectorComment?: string | null;
  enAffectiveAssessment?: string | null;    // JSON: {"Punctuality":"A","Politeness":"B",...}
  enPsychomotorAssessment?: string | null;  // JSON: {"Handwriting":"A","Music":"B",...}
  // Matières + notes
  subjects: Array<{
    name: string;
    // ⭐ 2026-09-28 — id (subjectId) envoyé par le frontend pour permettre au
    //    backend de résoudre le nom de l'enseignant par matière
    //    (TeacherClassAssignment WHERE classId = body.classId AND subjectId).
    id?: string;
    // ⭐ 2026-09-28 — Nom de l'enseignant de la matière, résolu par le backend
    //    (TeacherClassAssignment → Teacher → "M. AKPLO Annie"). Affiché dans
    //    la colonne « Professeur » du bulletin secondaire.
    teacherName?: string | null;
    score: number | null;
    qualitativeCode?: string | null;
    isAbsent: boolean;
    // ⭐ 2026-12-29 — Élève INAPTE au sport (étape « Santé & Sport ») : la
    // cellule de cette matière affiche « INAPTE » en rouge dans le PDF et la
    // matière est exclue de tous les totaux/bilans.
    isInapte?: boolean;
    appreciation: string;
    // ⭐ Primaire — CM (Connaissance et Maîtrise) sur 18 + CP (Compétence et
    //    Pratique) sur 2. Valeurs envoyées par le frontend depuis le grade
    //    (stockées dans comment JSON {cm, cp}). Le backend ne les recalcule
    //    plus avec score*0.9 (qui était imprécis : CM 16,2 au lieu de 16).
    cm?: number | null;
    cp?: number | null;
    // ⭐ Visa du directeur par matière (auto-rempli depuis appreciation, éditable)
    directorVisa?: string | null;
    // ⭐ Notes anglophones par matière (3 composantes CA + Exam)
    // V10g — First CA /20 + Second CA /20 + Exam /60 → total = /100 exact
    firstCA?: number | null;   // /20
    secondCA?: number | null;  // /20
    exam?: number | null;      // /60
    total?: number | null;     // /100 (FCA + SCA + Exam, somme brute)
    // ⭐ V10h — modèle Report Book : colonnes Highest/Lowest in class, Position,
    //    Grade (A+, A, B, C, D, F) et Remark — fournies par le frontend
    //    (stats calculées sur toute la classe), avec fallback serveur.
    highestInClass?: number | null;
    lowestInClass?: number | null;
    subjectPosition?: number | null;
    grade?: string | null;
    remark?: string | null;
    // ⭐ Vue par matière (2026-09-27) — tableau par matière avec colonnes
    //    EM1 | EM2 | Moy. EM | EC | Moyenne gén. pour une période donnée.
    //    Utilisé par le sous-onglet « Bulletin trimestriel et annuel » >
    //    « Moyennes trimestrielles » > toggle « Vue par matière ».
    //    Pour la maternelle, em1/em2/moyEm/ec/moyenne contiennent une valeur
    //    numérique (TS=3, S=2, PS=1) — le backend les affiche en pills colorées.
    //    Pour le primaire, ce sont des scores /20.
    vueParMatiere?: {
      em1: number | null;
      em2: number | null;
      moyEm: number | null;
      ec: number | null;
      moyenne: number | null;
    };
    // ⭐ SECONDAIRE — modèle CEG : Moy Int / Dev1 / Dev2 / Moy / Coef / Moy Coef
    //    (undefined = aucune donnée, null = absent, number = note)
    secInt1?: number | null;
    secInt2?: number | null;
    secDs1?: number | null;
    secDs2?: number | null;
    secMoyInter?: number | null;
    secMoyenne?: number | null;
    secCoef?: number | null;
    secNoteCoef?: number | null;
    secRank?: number | null;
    secHasSlot?: boolean;
    // ⭐ SECONDAIRE — Catégorie de la matière (Lettres/Sciences/Autres) pour regroupement
    subjectCategory?: 'LETTRES' | 'SCIENCES' | 'AUTRES' | null;
  }>;
  // ⭐ SECONDAIRE — 6e/5e sans coefficient (true) vs 4e → Terminale (false)
  secJunior?: boolean;
  // ⭐ SECONDAIRE — totaux du tableau (Σ coefficients / Σ notes coefficient)
  secTotalCoef?: number | null;
  secTotalNotesCoef?: number | null;
  // ⭐ SECONDAIRE — récap du 3e trimestre (moyennes T1/T2 + moyenne annuelle + passage)
  secRecap?: {
    period1Average: number | null;
    period2Average: number | null;
    annualAverage: number | null;
    annualRank: number | null;
    decision: string | null;
  } | null;
  // Stats
  generalAverage: number | null;
  classRank: number;
  classAverage: number | null;
  highestAverage: number | null;
  lowestAverage: number | null;
  totalStudents: number;
  // ⭐ Appréciation globale (texte : "Très Satisfaisant", "Satisfaisant", "Peu Satisfaisant")
  appreciationGlobale?: string | null;
  // ⭐ Symbole mérité par l'élève (emoji + texte court)
  symboleMerite?: string | null;
  // ⭐ Visa global du directeur (auto-rempli depuis appreciation, éditable)
  directorVisa?: string | null;
  // ⭐ Annotations par élève (page 2 du carnet)
  assiduite?: string | null;
  discipline?: string | null;
  defautsMajeurs?: string | null;
  qualitesRemarquables?: string | null;
  analyseRecommandations?: string | null;
  // ⭐ Noms auto-résolus (depuis TeacherClassAssignment / Staff)
  teacherName?: string | null;   // ex: "Mme YAROU Elodie" (titulaire de la classe)
  teacherGender?: string | null; // 'M' | 'F' | null — pour "M." vs "Mme"
  directorName?: string | null;  // ⭐ Nom du directeur (résolu depuis school_directors)
  // Signatures (base64)
  teacherSignature?: string | null;
  directorSignature?: string | null;
  parentSignature?: string | null;
  // ⭐ 2026-09-16 — Cachets nominatifs automatiques du directeur (data-URL) :
  //    circulaire (mention DIRECTEUR au centre) + rectangulaire (nom + poste).
  //    Appliqués sur toutes les variantes (maternelle / primaire / secondaire / EN).
  directorSeals?: {
    nominativeCircularDataUrl?: string | null;
    nominativeRectangularDataUrl?: string | null;
  } | null;
  // ⭐ SECONDAIRE — Conduite (depuis conduct_ledger du module Vie Scolaire)
  conductScore?: number | null;     // ex: 17/20 (conduct_final du ledger)
  conductReference?: number | null; // ex: 17 (baseline configurée par l'école)
  // ⭐ SECONDAIRE — Distinction/Sanction (depuis school_academic_settings.config.distinctions)
  distinctionLabel?: string | null; // ex: "Tableau d'honneur + Félicitations"
  distinctionType?: 'DISTINCTION' | 'SANCTION' | null;
  // ⭐ SECONDAIRE — Mention + Appréciation du conseil de classe
  councilMention?: string | null;   // ex: "Tableau d'honneur" (déduit ou saisi)
  councilAppreciation?: string | null; // appréciation libre du conseil
  // ⭐ SECONDAIRE — Catégorisation des matières (Lettres / Sciences / Autres)
  //    Chaque matière peut avoir une catégorie pour regroupement + bilan par catégorie
  // subjectCategory is per-subject (see subjects[].subjectCategory below)
  // ⭐ 2026-11-24 — LIBELLÉS ENRICHIS des colonnes d'évaluation (exige
  //    promoteur : « au lieu d'afficher EM1, on affiche Évaluation mensuelle
  //    1 – mois d'octobre 2026 »). Clés selon la piste :
  //      FR maternelle/primaire : em1 | em2 | ec | ep
  //      FR secondaire (CEG)   : int1 | int2 | ds1 | ds2
  //      Piste EN (Report Book) : fca | sca | exam
  //    Chaque valeur = « Nom complet – mois d'octobre 2026 » (mois dérivé de
  //    la date programmée par le frontend). Sans valeur : repli sur les
  //    libellés courts actuels.
  evalColumnLabels?: Record<string, string | undefined>;
}

/**
 * ⭐ Formate un rang en ordinal français :
 *   1 → "1er" (masculine) or "1ère" (feminine)
 *   2, 3, 4, … → "2ème", "3ème", "4ème", etc.
 *   null/undefined → '—'
 *   feminine = true when the student is a girl (FEMALE gender)
 */
function formatRank(rank: number | null | undefined, feminine: boolean = false): string {
  if (rank === null || rank === undefined) return '—';
  if (rank === 1) return feminine ? '1ère' : '1er';
  return `${rank}ème`;
}

/**
 * ⭐ 2026-11-24 — Élision française « de » → « d' » devant voyelle (ou h muet) :
 *   « Bulletin de Évaluation mensuelle 1 » (faute) → « Bulletin d'Évaluation
 *   mensuelle 1 » (correct). Retourne le complément complet avec sa
 *   préposition : deOrD('Évaluation') → "d'Évaluation" ; deOrD('Notes') →
 *   "de Notes".
 */
function deOrD(name?: string | null): string {
  const n = (name || '').trim();
  if (!n) return '';
  return /^[aeiouyàâéèêëîïôûùœyh]/i.test(n) ? `d'${n}` : `de ${n}`;
}

/**
 * ⭐ 2026-11-24 — Scinde un libellé enrichi en { name, month } :
 *   « Évaluation mensuelle 1 – mois d'octobre 2026 » →
 *     { name: 'Évaluation mensuelle 1', month: 'mois d\'octobre 2026' }
 *   « First CA – October 2026 » → { name: 'First CA', month: 'October 2026' }
 *   Sans mois → { name: libellé complet, month: null }.
 */
function splitEnrichedLabelPdf(label?: string | null): { name: string; month: string | null } {
  if (!label) return { name: '', month: null };
  const idx = label.lastIndexOf(' – mois ');
  if (idx !== -1) {
    return { name: label.slice(0, idx), month: label.slice(idx + 3) };
  }
  const m = label.match(/^(.*) – ([A-Z][a-z]+ \d{4})$/);
  if (m) return { name: m[1], month: m[2] };
  return { name: label, month: null };
}

// ─────────────────────────────────────────────────────────────────────────────
// ⭐ 2026-11-24 — CATÉGORISATION PARTAGÉE DES MATIÈRES (exigence promoteur) :
// dans TOUS les bulletins PDF, d'abord les MATIÈRES LITTÉRAIRES, ensuite les
// MATIÈRES SCIENTIFIQUES, puis les autres. Un SEUL classifieur pour les 5
// gabarits (évaluation / trimestriel / annuel × maternelle / primaire /
// secondaire × pistes FR et EN), insensible à la casse et aux accents, couvrant
// les libellés réellement présents en base :
//   FR : Expression Écrite, Dictée, Lecture, Arithmétique, Droit, Éducation
//        Sociale, Éducation Scientifique et Technologique, PCT, SVT…
//   EN : English Language, Mathematics, Basic Science, Social Studies,
//        Verbal/Quantitative Reasoning, Handwriting, CRK, CCA, PHE…
// (Le bulletin d'évaluation FR maternelle garde son tri par domaines
//  d'apprentissage officiels — voir buildHtml.)
// ─────────────────────────────────────────────────────────────────────────────
type SubjectCategory = 'LETTRES' | 'SCIENCES' | 'AUTRES';
const SUBJECT_CATEGORY_ORDER: SubjectCategory[] = ['LETTRES', 'SCIENCES', 'AUTRES'];
const SUBJECT_CATEGORY_LABELS: Record<SubjectCategory, string> = {
  LETTRES: 'Matières littéraires',
  SCIENCES: 'Matières scientifiques',
  AUTRES: 'Autres matières',
};

// AUTRES d'abord dans l'ordre de test (spécifique avant générique) pour que
// « Éducation physique et sportive » ne soit JAMAIS classée SCIENCES à cause
// de la sous-chaîne « physique ».
const SUBJECT_AUTRES_MARKERS = [
  'eps', 'education physique', 'physical and health education', 'phe', 'sport',
  'conduite', 'informatique', 'computer science', 'computer studies',
  'education artistique', 'arts plastiques', 'cultural and creative arts', 'cca',
  'expression plastique', 'expression corporelle', 'expression emotionnelle',
  'education du mouvement', 'gestuelle', 'rythmique',
  'musique', 'music', 'dessin', 'drawing', 'peinture', 'painting',
];
const SUBJECT_LETTRES_MARKERS = [
  'communication', 'francais', 'french',
  'lecture', 'reading', 'expression ecrite', 'expression orale',
  'ecriture', 'writing', 'handwriting', 'dictee', 'dictation', 'recitation',
  'poesie', 'poetry', 'grammaire', 'grammar', 'conjugaison', 'orthographe',
  'spelling', 'vocabulaire', 'vocabulary', 'litterature', 'literature', 'latin',
  'langage', 'conte', 'comptine',
  'anglais', 'english', 'allemand', 'german', 'espagnol', 'spanish',
  'philosophie', 'histoire', 'geographie', 'history', 'geography',
  'education sociale', 'social studies', 'education civique', 'civic education',
  'droit', 'law', 'religion', 'religious', 'crk', 'verbal reasoning',
];
const SUBJECT_SCIENCES_MARKERS = [
  'mathematiques', 'mathematique', 'mathematics', 'maths', 'math',
  'arithmetique', 'arithmetic', 'calcul', 'geometrie', 'geometry',
  'algebre', 'algebra',
  'physique', 'physics', 'chimie', 'chemistry', 'pct',
  'svt', 'science de la vie', 'biologie', 'biology', 'science de la terre',
  'geology', 'education scientifique', 'eveil scientifique',
  'technologie', 'technology', 'technologique',
  'basic science', 'agricultural science', 'agriculture',
  'quantitative reasoning', 'observation', 'environnement', 'environmental',
  'sante', 'health', 'science',
];

// Ordre canonique dans chaque catégorie (reprend l'exigence promoteur du
// secondaire CEG : LETTRES Communication Écrite → Lecture → Français →
// Anglais → Philosophie → Histoire-Géo → Allemand → Espagnol ; SCIENCES
// Mathématiques → PCT → SVT → EST ; AUTRES EPS → Conduite → Informatique →
// Arts → Musique), étendu aux matières primaire/EN. Repli : ordre alphabétique.
const SUBJECT_CANON_ORDER: Record<SubjectCategory, string[]> = {
  LETTRES: [
    'communication ecrite', 'communication ecrit',
    'lecture', 'ecriture', 'expression ecrite', 'expression orale',
    'dictee', 'dictation', 'recitation', 'poesie', 'poetry',
    'grammaire', 'conjugaison', 'orthographe', 'vocabulaire',
    'francais', 'french', 'langage', 'conte', 'comptine',
    'anglais', 'english language', 'english', 'reading', 'writing', 'handwriting',
    'education sociale', 'social studies', 'education civique', 'civic education',
    'droit', 'philosophie', 'histoire-geographie', 'histoire', 'geographie',
    'history', 'geography', 'allemand', 'espagnol', 'religion', 'crk',
  ],
  SCIENCES: [
    'mathematiques', 'mathematique', 'mathematics', 'arithmetique', 'arithmetic',
    'calcul', 'geometrie', 'maths', 'math',
    'physique chimie et technologie', 'physique-chimie', 'physique chimie',
    'pct', 'physique', 'physics', 'chimie', 'chemistry',
    'science de la vie et de la terre', 'science de la vie', 'svt', 'biologie',
    'education scientifique et technologique', 'education scientifique',
    'eveil scientifique', 'technologie', 'technology', 'technologique',
    'basic science', 'agricultural science', 'observation', 'science',
  ],
  AUTRES: [
    'education physique et sportive', 'education physique',
    'physical and health education', 'eps', 'phe',
    'conduite', 'informatique', 'computer science', 'computer studies',
    'education artistique', 'arts plastiques', 'cultural and creative arts',
    'expression plastique', 'musique', 'music', 'dessin', 'drawing', 'painting',
  ],
};

function normalizeSubjectName(s: string | null | undefined): string {
  return (s || '').toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').trim();
}

/** Classe une matière par son NOM (LETTRES / SCIENCES / AUTRES). */
function classifySubjectByName(name: string | null | undefined): SubjectCategory {
  const n = normalizeSubjectName(name);
  if (!n) return 'AUTRES';
  if (SUBJECT_AUTRES_MARKERS.some(m => n.includes(m))) return 'AUTRES';
  if (SUBJECT_LETTRES_MARKERS.some(m => n.includes(m))) return 'LETTRES';
  if (SUBJECT_SCIENCES_MARKERS.some(m => n.includes(m))) return 'SCIENCES';
  // « Physique » seul (hors « éducation physique » déjà AUTRES ci-dessus)
  if (n.includes('physique')) return 'SCIENCES';
  return 'AUTRES';
}

/** Classe une matière : priorité à la catégorie explicite du payload, sinon le nom. */
function classifySubject<T extends { name?: string | null; subjectCategory?: string | null }>(s: T | undefined | null): SubjectCategory {
  const explicit = s?.subjectCategory as SubjectCategory | undefined | null;
  if (explicit === 'LETTRES' || explicit === 'SCIENCES' || explicit === 'AUTRES') return explicit;
  return classifySubjectByName(s?.name);
}

function canonSubjectIndex(name: string | null | undefined, category: SubjectCategory): number {
  const n = normalizeSubjectName(name);
  if (!n) return Number.MAX_SAFE_INTEGER;
  const rules = SUBJECT_CANON_ORDER[category] || [];
  for (let i = 0; i < rules.length; i++) {
    if (n === rules[i] || n.includes(rules[i])) return i;
  }
  return Number.MAX_SAFE_INTEGER;
}

/**
 * Trie les matières : LETTRES → SCIENCES → AUTRES, ordre canonique dans
 * chaque catégorie (repli alphabétique). Ordre stable et indépendant du
 * payload → identique pour tous les élèves et cohérent d'un bulletin à l'autre.
 */
function sortSubjectsByCategory<T extends { name?: string | null; subjectCategory?: string | null }>(subjects: T[]): T[] {
  return [...subjects].sort((a, b) => {
    const catA = classifySubject(a);
    const catB = classifySubject(b);
    const idxA = SUBJECT_CATEGORY_ORDER.indexOf(catA);
    const idxB = SUBJECT_CATEGORY_ORDER.indexOf(catB);
    if (idxA !== idxB) return idxA - idxB;
    const cA = canonSubjectIndex(a?.name, catA);
    const cB = canonSubjectIndex(b?.name, catB);
    if (cA !== cB) return cA - cB;
    return normalizeSubjectName(a?.name).localeCompare(normalizeSubjectName(b?.name), 'fr');
  });
}

/**
 * Ligne d'en-tête de groupe de matières (bandeau bleu clair) — insérée avant
 * chaque catégorie dans les tableaux de bulletins.
 */
function subjectCategoryHeaderRow(cat: SubjectCategory, colSpan: number): string {
  return `<tr>
          <td colspan="${colSpan}" style="padding:2px 4px;background:#dbe7f8;color:#0A2A5E;font-size:7.5px;font-weight:bold;letter-spacing:0.6px;text-transform:uppercase;border-top:1px solid #b6c9e8;">${SUBJECT_CATEGORY_LABELS[cat]}</td>
        </tr>`;
}

@Injectable()
export class BulletinPdfService {
  private readonly logger = new Logger(BulletinPdfService.name);

  /**
   * ⭐ 2026-12-22 — cache mémoire des signatures dé-blanchies (clé = data URI
   *    source). Borné : au-delà de 300 entrées (envoi groupé de centaines de
   *    bulletins), tout est vidé — la re-dé-blanchiment d'un lot n'est pas
   *    coûteuse (~10-30 ms/image via Sharp).
   */
  private readonly transparentSigCache = new Map<string, string>();

  constructor(
    private readonly puppeteerPool: PuppeteerPoolService,
    private readonly configService: ConfigService,
    private readonly docHeader: DocumentHeaderService, // ⭐ Batch 212 — en-têtes par pays
  ) {}

  /**
   * ⭐ 2026-12-22 (retour promoteur) — FOND TRANSPARENT pour la signature.
   *
   *   « la signature est récupérée avec un fond blanc, ce qui cache le cachet
   *   circulaire. Il faut que la signature soit en image fond transparent ».
   *
   * La signature du directeur provient de sources hétérogènes (upload, scan,
   * canvas côté client) : certaines arrivent avec un FOND BLANC opaque. En
   * chevauchement (v3), ce carré blanc masque le cachet circulaire placé en
   * arrière-plan. Ce helper convertit les pixels QUASI-BLANCS en transparents
   * (alpha décroissant entre 200 et 245 pour conserver l'anti-aliasing des
   * traits), via Sharp, puis ré-encode en PNG.
   *
   * Garde-fous :
   *   - n'agit QUE sur les data URIs bitmap (png/jpeg/webp) — les SVG (cachets
   *     générés, déjà transparents) et les URLs HTTP passent inchangés ;
   *   - un pixel DÉJÀ transparent est préservé tel quel (on ne touche que
   *     l'alpha des pixels quasi-blancs) ;
   *   - toute erreur Sharp rend l'image ORIGINALE (dégradation propre).
   */
  private async transparentizeWhiteBackground(
    dataUri?: string | null,
  ): Promise<string | null> {
    const src = (dataUri || '').trim();
    if (!src) return null;
    if (!/^data:image\/(png|jpe?g|webp);base64,/i.test(src)) return src;

    const cached = this.transparentSigCache.get(src);
    if (cached) return cached;

    try {
      const input = Buffer.from(src.slice(src.indexOf(',') + 1), 'base64');
      const { data, info } = await sharp(input)
        .ensureAlpha()
        .raw()
        .toBuffer({ resolveWithObject: true });
      const ch = info.channels; // 4 après ensureAlpha
      for (let i = 0; i < data.length; i += ch) {
        const lum = Math.max(data[i], data[i + 1], data[i + 2]);
        if (lum >= 245) {
          data[i + 3] = 0; // blanc pur → totalement transparent
        } else if (lum >= 200) {
          // Zone de transition : anti-aliasing du trait conservé (halo doux)
          data[i + 3] = Math.round((255 * (245 - lum)) / 45);
        }
      }
      const png = await sharp(data, {
        raw: { width: info.width, height: info.height, channels: 4 },
      })
        .png({ compressionLevel: 9 })
        .toBuffer();
      const out = `data:image/png;base64,${png.toString('base64')}`;
      if (this.transparentSigCache.size > 300) this.transparentSigCache.clear();
      this.transparentSigCache.set(src, out);
      return out;
    } catch (e: any) {
      this.logger.warn(`transparentizeWhiteBackground : image signature inchangée (${e?.message})`);
      return src;
    }
  }

  /**
   * ⭐ Batch 212 — résout l'EN-TÊTE du pays de l'école tenante pour un
   *    bulletin (DocumentHeaderService — tenant.countryId → countries).
   *    Palier : SECONDARY si bulletin du cycle secondaire, sinon PRIMARY.
   *    Sans tenantId dans la payload (appelants actuels), repli Bénin via le
   *    service central (FALLBACK_TENANT_ID) — comportement identique à avant.
   */
  private async resolveBulletinHeader(
    data: BulletinPdfData,
  ): Promise<DocumentHeader> {
    const isSecondaryCycle = !!(
      data.isSecondary ||
      data.isSecondaryEval ||
      data.isSecondaryLevel
    );
    const tier: DocumentTutelleTier = isSecondaryCycle ? 'SECONDARY' : 'PRIMARY';
    return this.docHeader.getDocumentHeader(data.tenantId || FALLBACK_TENANT_ID, tier);
  }

  async generateBulletin(data: BulletinPdfData): Promise<Buffer> {
    try {
      // 1. Generate QR code
      const bulletinId = `BULL-${Date.now()}-${Math.random().toString(36).substring(7)}`;
      const qrDataUrl = await QRCode.toDataURL(
        `https://academiahelm.com/verify/bulletin/${bulletinId}`,
        { width: 100, margin: 1 }
      );

      // ⭐ Batch 212 — en-tête du pays (République + drapeau + ministère),
      //    palier choisi selon le cycle (SECONDARY si isSecondaryEval/
      //    isSecondary/isSecondaryLevel, sinon PRIMARY).
      const header = await this.resolveBulletinHeader(data);

      // ⭐ 2026-12-22 (retour promoteur) — la signature est dé-blanchie AVANT
      //    la construction des gabarits : le chevauchement v3 (signature
      //    traversant le cachet circulaire) devient réellement transparent.
      //    Échec Sharp => image originale (dégradation propre, cf. helper).
      data.directorSignature = await this.transparentizeWhiteBackground(
        data.directorSignature,
      );

      // 2. Build HTML — ⭐ branch anglophone si scopeLang === 'EN'
      //    ⭐ SECONDAIRE FR « Bulletin d'évaluation » : tableau simple
      //    (Discipline | Note /20 | Rang | Appréciation)
      //    ⭐ SECONDAIRE FR : modèle CEG (Moy Int / Dev1 / Dev2 / Moy / Coef / Moy Coef)
      //    ⭐ Vue par matière (maternelle + primaire) : tableau par matière
      //    avec colonnes EM1 | EM2 | Moy. EM | EC | Moyenne gén. pour une
      //    période donnée (toggle Vue par matière dans le sous-onglet
      //    « Bulletin trimestriel et annuel » > « Moyennes trimestrielles »).
      const html = data.isVueParMatiere
        ? this.buildHtmlVueParMatiere(data, qrDataUrl, bulletinId, header)
        : (data.scopeLang === 'EN'
          ? this.buildHtmlAnglophone(data, qrDataUrl, bulletinId, header)
          : (data.isSecondaryEval
            ? this.buildHtmlSecondaireEval(data, qrDataUrl, bulletinId, header)
            : (data.isSecondary
              ? this.buildHtmlSecondaire(data, qrDataUrl, bulletinId, header)
              : this.buildHtml(data, qrDataUrl, bulletinId, header))));

      // 3. Generate PDF via Puppeteer
      //    ⭐ 2026-11-24 (retour promoteur) — RETOUR AU FORMAT A4 PORTRAIT :
      //    tous les bulletins (FR primaire + maternelle, FR secondaire,
      //    EN anglophone, vue par matière) doivent tenir sur UNE SEULE page
      //    A4. Le passage à l'A5 (2026-10-05) rejetait des blocs sur une 2e
      //    page ; gabarits refondus en flux unique (plus de saut de page
      //    explicite) + A4 portrait pour tout contenir.
      const { page } = await this.puppeteerPool.acquirePage();
      try {
        // ⭐ Use 'domcontentloaded' instead of 'networkidle0' — faster, doesn't wait
        // for all network traffic to stop (which can timeout with base64 images).
        // The PDF is generated from inline HTML/CSS, no external resources needed.
        await page.setContent(html, { waitUntil: 'domcontentloaded', timeout: 60000 });
        // ⭐ 2026-09-28 — OPTIMISATION PERF : le délai de 500 ms était trop long
        //    quand on génère 30+ bulletins à la suite. Réduit à 150 ms (suffit
        //    pour les SVG inline + signatures base64). Avec des images inline
        //    (data: URLs), domcontentloaded garantit que les ressources sont
        //    déjà chargées en mémoire avant le rendu.
        await new Promise(resolve => setTimeout(resolve, 150));
        // ⭐ 2026-11-23 (retour promoteur « les éléments du pied de page se
        //    retrouvent au milieu ») — le pied de page est désormais porté par
        //    le FOOTERTEMPLATE de Chromium, dessiné dans la MARGE BASSE
        //    réservée de CHAQUE page physique imprimée : il ne peut plus
        //    dériver au milieu du document selon la hauteur des données.
        //    Les gabarits d'impression n'héritent d'aucun CSS de la page :
        //    styles entièrement inlines (même convention que la paie — cf.
        //    renderPdfFromHtml du module RH). En-tête vide (le bulletin porte
        //    déjà son en-tête officiel République/Ministère/École en flux).
        const isEnglishTrack = data.scopeLang === 'EN';
        const footerNotice = isEnglishTrack
          ? `Generated by Academia Helm — ${new Date().toLocaleString('en-US')}`
          : 'Document généré par Academia Helm · Tél: +229 0141360803';
        const pdfBuffer = await page.pdf({
          format: 'A4',
          landscape: false,
          printBackground: true,
          displayHeaderFooter: true,
          headerTemplate: '<span></span>',
          footerTemplate: [
            '<div style="width:100%;padding:0 8mm 2px;display:flex;justify-content:space-between;align-items:flex-end;">',
            `<span style="font-size:6.5px;color:#94a3b8;">${footerNotice}</span>`,
            '<span style="font-size:6.5px;color:#94a3b8;">Page <span class="pageNumber"></span>/<span class="totalPages"></span></span>',
            '</div>',
          ].join(''),
          // Marge basse portée à 10mm pour loger le gabarit de pied de page.
          margin: { top: '8mm', bottom: '10mm', left: '8mm', right: '8mm' },
          timeout: 60000,
          preferCSSPageSize: false,
        });
        return Buffer.from(pdfBuffer);
      } finally {
        await this.puppeteerPool.releasePage(page);
      }
    } catch (error) {
      this.logger.error('Error generating bulletin PDF:', error);
      throw new InternalServerErrorException('Erreur lors de la génération du bulletin PDF');
    }
  }

  /**
   * ⭐ 2026-09-16 (v2 — exigence promoteur) — Zone de signature + CACHETS
   * officiels du directeur.
   *
   * ⭐ 2026-12-21 (v3 — demande promoteur) — LA SIGNATURE CHEVAUCHE LE CACHET
   * CIRCULAIRE (plus professionnel, comme les documents officiels réels) :
   *
   *   1. Cachet circulaire nominatif (mention DIRECTEUR au centre) ;
   *   2. Signature manuscrite SUPERPOSÉE par-dessus, centrée, traversant le
   *      cachet (z-index 2) ;
   *   3. Cachet nominatif rectangulaire (nom + poste) toujours en dessous
   *      du cachet circulaire — pour TOUS les documents.
   *
   * Le nom du directeur n'est plus affiché en texte : il figure déjà dans le
   * cachet nominatif rectangulaire (cf. renderDirectorNameLine pour le
   * fallback lorsque le cachet est absent). Toutes optionnelles : la zone se
   * dégrade proprement si un élément manque.
   * NOTE hauteur : avec chevauchement la zone consomme circular×(1+0.42)+marges
   * ≈ 1.42× (au lieu de 1.92× en v2) — la contrainte « A4 une page » est
   * donc toujours respectée, avec de la marge supplémentaire.
   */
  private renderDirectorSealsZone(
    data: BulletinPdfData,
    baseHeight: number,
    // ⭐ 2026-12-17 (retour promoteur « le bulletin doit rester sur UNE seule
    //    page rigoureusement ») — hauteur disponible de la colonne signature
    //    (zone flex). Quand elle est fournie (maternelle/primaire), les cachets
    //    sont REDIMENSIONNÉS pour tenir ENTIÈREMENT dans la zone : circulaire +
    //    rectangulaire + signature = ~1.92× la taille du circulaire — le pile ne
    //    déborde plus au-dessus du trait. Les autres gabarits (secondaire FR,
    //    EN, vue par matière, annuel) gardent leur formule historique.
    fitHeight?: number,
  ): string {
    const circular = data.directorSeals?.nominativeCircularDataUrl || null;
    const rectangular = data.directorSeals?.nominativeRectangularDataUrl || null;
    const signature = data.directorSignature || null;
    if (!circular && !rectangular && !signature) {
      return `<div style="width:100%;height:${Math.max(baseHeight, 30)}px;"></div>`;
    }
    const circularSize = (fitHeight && fitHeight > 40)
      // Contrainte de hauteur : circular×(1 + 0.42 + 0.5) ≈ 1.92× + marges ≤ fitHeight
      ? Math.max(40, Math.min(94, Math.round((fitHeight - 12) / 1.92)))
      : Math.max(62, Math.min(94, Math.round(baseHeight * 1.8)));
    const rectH = Math.round(circularSize * 0.42); // ratio du cachet rectangulaire 840×300
    const sigH = Math.round(circularSize * 0.5);

    // ── Cas 1 : signature + cachet circulaire → CHEVAUCHEMENT (v3) ──
    if (signature && circular) {
      // La signature traverse le cachet : son bas est posé à 30 % de la
      // hauteur du cachet au-dessus de son bord inférieur (elle déborde
      // légèrement au-dessus du cercle, comme un vrai paraphe tamponné).
      const sigBottom = Math.round(circularSize * 0.3);
      const zoneH = circularSize + 4;
      const overlap: string[] = [
        `<div style="position:relative;width:${circularSize}px;height:${zoneH}px;margin:0 auto;line-height:0;">`,
        `<img src="${circular}" style="position:absolute;left:0;bottom:0;height:${circularSize}px;width:${circularSize}px;object-fit:contain;opacity:0.92;z-index:1;" />`,
        `<img src="${signature}" style="position:absolute;left:50%;transform:translateX(-50%);bottom:${sigBottom}px;max-height:${sigH}px;max-width:${Math.round(circularSize * 1.6)}px;object-fit:contain;z-index:2;" />`,
        `</div>`,
      ];
      if (rectangular) {
        overlap.push(`<img src="${rectangular}" style="display:block;margin:2px auto 0;max-height:${rectH}px;max-width:${Math.round(circularSize * 1.25)}px;object-fit:contain;opacity:0.95;" />`);
      }
      return `<div style="width:100%;text-align:center;line-height:0;">${overlap.join('')}</div>`;
    }

    // ── Cas 2/3 : pile verticale historique (sans signature OU sans cachet
    //    circulaire — dégradation propre inchangée) ──
    const parts: string[] = [];
    if (signature) {
      parts.push(`<img src="${signature}" style="display:block;margin:0 auto 1px;max-height:${sigH}px;max-width:92%;object-fit:contain;z-index:2;" />`);
    }
    if (circular) {
      parts.push(`<img src="${circular}" style="display:block;margin:0 auto;height:${circularSize}px;width:${circularSize}px;object-fit:contain;opacity:0.92;" />`);
    }
    if (rectangular) {
      parts.push(`<img src="${rectangular}" style="display:block;margin:2px auto 0;max-height:${rectH}px;max-width:${Math.round(circularSize * 1.25)}px;object-fit:contain;opacity:0.95;" />`);
    }
    return `<div style="width:100%;text-align:center;line-height:0;">${parts.join('')}</div>`;
  }

  /**
   * ⭐ 2026-09-16 (v2) — Ligne « nom du directeur » : MASQUÉE par défaut car le
   * nom figure déjà dans le cachet nominatif rectangulaire. Fallback UNIQUEMENT
   * si le cachet nominatif est absent (dégradation propre) ou en attente.
   */
  private renderDirectorNameLine(
    data: BulletinPdfData,
    fontSize = '8px',
    fallback = '',
  ): string {
    if (data.directorSeals?.nominativeRectangularDataUrl) return '';
    if (data.directorName) {
      return `<div style="font-size:${fontSize};color:#1a1a1a;margin-top:1px;font-weight:600;">${data.directorName}</div>`;
    }
    return fallback
      ? `<div style="font-size:${fontSize};color:#64748b;margin-top:1px;">${fallback}</div>`
      : '';
  }

  /**
   * ⭐ 2026-12-17 (retour promoteur) — Ligne « nom du directeur » AU-DESSUS du
   * trait, miroir EXACT de la colonne enseignant (signature, nom, puis trait).
   * Le nom s'affiche TOUJOURS quand il est connu — même quand le cachet
   * rectangulaire (qui le répète) est présent : exigence explicite
   * « le nom du directeur doit rester au-dessus du trait, exactement comme
   * pour l'enseignant ». Utilisé par les gabarits maternelle et primaire.
   */
  private renderDirectorNameAboveLine(
    data: BulletinPdfData,
    fontSize = '9px',
  ): string {
    if (!data.directorName) return '';
    return `<div style="font-size:${fontSize};color:#1a1a1a;font-weight:600;line-height:1.2;">${data.directorName}</div>`;
  }

  /**
   * ⭐ 2026-12-17 (retour promoteur) — bloc <style> @font-face de la police
   *    manuscrite embarquée (Caveat) + la classe utilitaire .hand utilisée
   *    par les champs dynamiques « remplis à la main » (rouge). Injecté dans
   *    le <head> des gabarits maternelle/primaire. La chaîne est calculée une
   *    seule fois par instance (les gabarits sont construits à chaque appel).
   */
  private manuscriptHeadStyle(): string {
    return `<style>
@font-face { font-family:'AcademiaScript'; src:url(data:font/ttf;base64,${MANUSCRIPT_FONT_BASE64}) format('truetype'); font-weight:400 700; font-style:normal; }
.hand { font-family:'AcademiaScript','Segoe Script','Comic Sans MS',cursive; color:#dc2626; font-size:13px; font-weight:600; line-height:1.35; }
</style>`;
  }

  private buildHtml(
    data: BulletinPdfData,
    qrCode: string,
    bulletinId: string,
    // ⭐ Batch 212 — en-tête du pays de l'école (République + drapeau + ministère)
    header: DocumentHeader,
  ): string {
    // ⭐ Batch 212 — ministère de tutelle du PAYS de l'école, palier selon le
    //    cycle (isSecondary/isSecondaryEval/isSecondaryLevel → SECONDARY),
    //    résolu par le DocumentHeaderService — plus de libellés béninois en dur.
    const ministry = header.ministry;

    // ⭐ Batch 212 — drapeau du pays de l'école (data-URL SVG du service central)
    const beninFlag = header.flagDataUrl;

    // ⭐ Symbole mérité (emoji) — distinct de l'appréciation globale (texte)
    // Mapping : Très Satisfaisant → 🌟, Satisfaisant → 👍, Peu Satisfaisant → ⚠️
    // Pour Primaire/Secondaire : moyenne >= 16 → 🏆, >= 14 → 🌟, >= 12 → 👍, >= 10 → ✅, < 10 → ⚠️
    const symboleMerite = data.symboleMerite || this.computeSymboleMerite(data);

    // ⭐ 2026-09-30 — Tri canonique des matières maternelle par domaine (1→5)
    //    L'ordre ne dépend pas de l'API → identique pour tous les élèves.
    //    Domaines : 1=Éducation pour la santé, 2=Éducation du mouvement,
    //    3=Observation/Pré-lecture/Pré-écriture/Pré-mathématique,
    //    4=Expression plastique/émotionnelle, 5=Langage/Conte/Comptine/Poésie/Chant
    const MAT_DOMAIN_RULES: Array<{ domain: number; markers: string[] }> = [
      { domain: 1, markers: ['education pour la sante', 'reflexions de sante', 'reflexes de sante'] },
      { domain: 2, markers: ['education du mouvement', 'gestuelle', 'rythmique', 'expression corporelle'] },
      { domain: 3, markers: ['observation', 'education sensorielle', 'pre-lecture', 'pre-ecriture', 'pre-mathematique', 'eveil scientifique'] },
      { domain: 4, markers: ['expression plastique', 'expression emotionnelle', 'dessin', 'peinture'] },
      { domain: 5, markers: ['langage', 'conte', 'comptine', 'poesie', 'chant', 'expression orale'] },
    ];
    const MAT_DOMAIN_ORDER: Record<number, string[]> = {
      1: ['education pour la sante', 'reflexions de sante', 'reflexes de sante'],
      2: ['education du mouvement', 'gestuelle', 'rythmique', 'expression corporelle'],
      3: ['observation', 'education sensorielle', 'pre-lecture', 'pre-ecriture', 'pre-mathematique', 'eveil scientifique'],
      4: ['expression plastique', 'expression emotionnelle'],
      5: ['langage', 'conte', 'comptine', 'poesie', 'chant', 'expression orale'],
    };
    const matNorm = (s: string) => (s || '').toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').trim();
    const matDomainIdx = (name: string): number => {
      const n = matNorm(name);
      if (!n) return 5;
      for (const rule of MAT_DOMAIN_RULES) {
        for (const m of rule.markers) {
          if (n.includes(matNorm(m))) return rule.domain;
        }
      }
      return 5;
    };
    const matCanonIdx = (name: string, domain: number): number => {
      const n = matNorm(name);
      const order = MAT_DOMAIN_ORDER[domain] || [];
      for (let i = 0; i < order.length; i++) {
        if (n.includes(matNorm(order[i]))) return i;
      }
      return Number.MAX_SAFE_INTEGER;
    };
    const sortedSubjects = data.isMaternelle
      ? [...data.subjects].sort((a, b) => {
          const domA = matDomainIdx(a.name);
          const domB = matDomainIdx(b.name);
          if (domA !== domB) return domA - domB;
          const idxA = matCanonIdx(a.name, domA);
          const idxB = matCanonIdx(b.name, domB);
          if (idxA !== idxB) return idxA - idxB;
          return matNorm(a.name).localeCompare(matNorm(b.name), 'fr');
        })
      : // ⭐ 2026-11-24 — Primaire : catégorisation partagée LETTRES →
        //    SCIENCES → AUTRES (exigence promoteur : d'abord les matières
        //    littéraires, ensuite les matières scientifiques) avec ordre
        //    canonique — couvre Expression Écrite, Dictée, Arithmétique,
        //    Droit… que l'ancien tri laissait en fin de tableau.
        !data.isSecondary && !data.isSecondaryEval
          ? sortSubjectsByCategory(data.subjects)
          : data.subjects;

    // Build subject rows
    const buildSubjectRow = (s: any): string => {
      if (data.isMaternelle) {
        const code = s.qualitativeCode;
        // ⭐ Use "X" instead of ✓ to avoid font rendering issues in PDF
        const tsCheck = code === 'TS' ? '<strong style="color:#059669">X</strong>' : '';
        const sCheck = code === 'S' ? '<strong style="color:#0f172a">X</strong>' : '';
        const psCheck = code === 'PS' ? '<strong style="color:#d97706">X</strong>' : '';
        const absent = s.isAbsent ? '<span style="color:red;font-size:8px">ABS</span>' : '';
        // ⭐ 2026-12-29 — Élève INAPTE au sport : cellule « INAPTE » en rouge
        const inapte = s.isInapte ? '<span style="color:#dc2626;font-size:8px;font-weight:bold">INAPTE</span>' : '';
        const directorVisaCell = s.isInapte
          ? '<span style="color:#dc2626;font-weight:bold">INAPTE</span>'
          : (s.directorVisa || s.appreciation || '—');
        return `<tr>
          <td style="padding:5px 3px;font-size:10px;">${s.name}</td>
          <td style="padding:5px 3px;text-align:center;font-size:11px;">${inapte || tsCheck || absent}</td>
          <td style="padding:5px 3px;text-align:center;font-size:11px;">${sCheck}</td>
          <td style="padding:5px 3px;text-align:center;font-size:11px;">${psCheck}</td>
          <td style="padding:5px 3px;text-align:center;font-size:9px;color:#64748b;">${s.appreciation}</td>
          <td style="padding:5px 3px;text-align:center;font-size:9px;color:#0A2A5E;font-weight:600;">${directorVisaCell}</td>
          <td style="padding:5px 3px;text-align:center;font-size:9px;color:#94a3b8;">—</td>
        </tr>`;
      } else {
        // ⭐ Primaire — Carnet de correspondance exact column order:
        // Champs | Note min | CM/18 | Maîtrise min (Oui/Non) | CP/02 | Total/20 | Seuil réussite (Oui/Non) | Appréciation
        // NO Visa Directeur column in the table (it's in the signatures section below)
        // ⭐ FIX 2026-09-16 — `!= null` couvre AUSSI undefined (champ absent du
        //    payload) : `s.score !== null` était VRAI pour undefined →
        //    s.score.toFixed() → TypeError → 500 « Erreur lors de la génération »
        const scoreNum = !s.isAbsent && !s.isInapte && s.score != null ? Number(s.score) : null;
        // ⭐ Utiliser les vraies valeurs CM/CP envoyées par le frontend (depuis
        //    le grade.comment JSON {cm, cp}). Ne plus recalculer avec score*0.9
        //    qui produisait des décimales imprécises (CM 16,2 au lieu de 16).
        const cm = s.cm != null ? Math.round(Number(s.cm)) : (scoreNum !== null ? Math.round(scoreNum * 0.9) : null);
        const cp = s.cp != null ? Math.round(Number(s.cp)) : (cm !== null ? Math.round(scoreNum - cm) : null);
        const scoreVal = s.isInapte
          ? '<span style="color:#dc2626;font-size:8px;font-weight:bold">INAPTE</span>'
          : s.isAbsent
          ? '<span style="color:red;font-size:8px;font-weight:bold">ABS</span>'
          : s.score != null
            ? `<span style="color:${s.score >= 10 ? '#059669' : '#dc2626'};font-weight:bold">${Number(s.score).toFixed(2)}</span>`
            : '—';
        const reached = !s.isAbsent && !s.isInapte && s.score != null && s.score >= 10;
        // ⭐ Use "Oui"/"Non" text instead of ✓ to avoid font rendering issues in PDF
        const yes = '<strong style="color:#059669">Oui</strong>';
        const no = '<strong style="color:#dc2626">Non</strong>';
        return `<tr>
          <td style="padding:5px 3px;font-size:10px;">${s.name}</td>
          <td style="padding:5px 3px;text-align:center;font-size:8px;color:#94a3b8;">10</td>
          <td style="padding:5px 3px;text-align:center;font-size:9px;color:#475569;font-weight:600;">${cm !== null ? cm : '—'}</td>
          <td style="padding:5px 3px;text-align:center;font-size:8px;">${reached ? yes : ''}</td>
          <td style="padding:5px 3px;text-align:center;font-size:8px;">${!reached && s.score != null ? no : ''}</td>
          <td style="padding:5px 3px;text-align:center;font-size:9px;color:#475569;font-weight:600;">${cp !== null ? cp : '—'}</td>
          <td style="padding:5px 3px;text-align:center;font-size:10px;font-weight:bold;">${scoreVal}</td>
          <td style="padding:5px 3px;text-align:center;font-size:8px;">${reached ? yes : ''}</td>
          <td style="padding:5px 3px;text-align:center;font-size:8px;">${!reached && s.score != null ? no : ''}</td>
          <td style="padding:5px 3px;text-align:center;font-size:9px;color:#64748b;">${s.appreciation}</td>
        </tr>`;
      }
    };

    // ⭐ 2026-11-24 — CATÉGORIES VISIBLES (primaire) : chaque groupe de
    //    matières est introduit par un bandeau — d'abord « Matières
    //    littéraires », ensuite « Matières scientifiques », puis « Autres
    //    matières » (exigence promoteur : fin du mélange). La maternelle
    //    garde son tri par domaines d'apprentissage officiels (sans bandeau).
    const subjectRows = data.isMaternelle
      ? sortedSubjects.map(buildSubjectRow).join('')
      : SUBJECT_CATEGORY_ORDER.map(cat => {
          const group = sortedSubjects.filter(s => classifySubject(s) === cat);
          if (group.length === 0) return '';
          // Tableau primaire : 10 colonnes (Champs | Note min | CM | Maîtrise×2 | CP | Total | Seuil×2 | Appréciation)
          return subjectCategoryHeaderRow(cat, 10) + group.map(buildSubjectRow).join('');
        }).join('');

    // Table header — Maternelle matches carnet exactly:
    // Domaine | RÉSULTATS (TS/S/PS) | Appréciation de l'enseignant(e) | Visa du Directeur (trice) | Impression et visa des parents
    // Primaire matches carnet exactly:
    // Champs | Note min | CM/18 | Maîtrise min (Oui/Non) | CP/02 | Total/20 | Seuil réussite (Oui/Non) | Appréciation
    // NO Visa Directeur column for Primaire (it's in the signatures section)
    // ⭐ T37 — EN-TÊTE MIS EN VALEUR (même correctif que T34 secondaire) :
    //    fond navy + texte blanc via le CSS table.notes th (plus AUCUN fond
    //    blanc inline) + séparateurs internes blancs translucides entre le
    //    libellé de groupe et ses sous-colonnes — l'en-tête ne se confond
    //    plus avec les lignes de matières.
    const tableHeader = data.isMaternelle ? `
      <tr>
        <th rowspan="2" style="padding:4px;font-size:8px;text-transform:uppercase;">Domaine</th>
        <th colspan="3" style="padding:4px;font-size:8px;text-transform:uppercase;border-bottom:1px solid rgba(255,255,255,0.35);">Résultats</th>
        <th rowspan="2" style="padding:4px;font-size:7px;text-transform:uppercase;">Appréciation de l'enseignant(e)</th>
        <th rowspan="2" style="padding:4px;font-size:7px;text-transform:uppercase;">Visa du Directeur (trice)</th>
        <th rowspan="2" style="padding:4px;font-size:7px;text-transform:uppercase;">Impression et visa des parents</th>
      </tr>
      <tr>
        <th style="padding:3px;font-size:9px;">TS</th>
        <th style="padding:3px;font-size:9px;">S</th>
        <th style="padding:3px;font-size:9px;">PS</th>
      </tr>` : `
      <tr>
        <th rowspan="2" style="padding:4px;font-size:8px;text-transform:uppercase;text-align:left;">Champs de formation</th>
        <th rowspan="2" style="padding:4px;font-size:7px;text-transform:uppercase;">Note min.</th>
        <th rowspan="2" style="padding:4px;font-size:8px;text-transform:uppercase;">CM<br/><span style="font-size:6px;font-weight:normal;">/18</span></th>
        <th colspan="2" style="padding:4px;font-size:7px;text-transform:uppercase;border-bottom:1px solid rgba(255,255,255,0.35);">Maîtrise minimale</th>
        <th rowspan="2" style="padding:4px;font-size:8px;text-transform:uppercase;">CP<br/><span style="font-size:6px;font-weight:normal;">/02</span></th>
        <th rowspan="2" style="padding:4px;font-size:8px;text-transform:uppercase;">Total<br/><span style="font-size:6px;font-weight:normal;">/20</span></th>
        <th colspan="2" style="padding:4px;font-size:7px;text-transform:uppercase;border-bottom:1px solid rgba(255,255,255,0.35);">Seuil de réussite</th>
        <th rowspan="2" style="padding:4px;font-size:7px;text-transform:uppercase;">Appréciation</th>
      </tr>
      <tr>
        <th style="padding:3px;font-size:7px;">Oui</th>
        <th style="padding:3px;font-size:7px;">Non</th>
        <th style="padding:3px;font-size:7px;">Oui</th>
        <th style="padding:3px;font-size:7px;">Non</th>
      </tr>`;

    // Total General row (Primaire only) — column order matches carnet (NO Visa Directeur column):
    // Champs(colspan=2) | CM | Maîtrise(empty colspan=2) | CP | Total | Seuil(empty colspan=2) | Appréciation
    const totalRow = !data.isMaternelle ? (() => {
      const validScores = data.subjects.filter(s => !s.isAbsent && s.score != null);
      // ⭐ Utiliser les vraies valeurs CM/CP envoyées par le frontend
      const totalCm = validScores.reduce((sum, s) => sum + (s.cm != null ? Math.round(Number(s.cm)) : Math.round(Number(s.score) * 0.9)), 0);
      const totalCp = validScores.reduce((sum, s) => sum + (s.cp != null ? Math.round(Number(s.cp)) : Math.round(Number(s.score) - Math.round(Number(s.score) * 0.9))), 0);
      const totalScore = validScores.reduce((sum, v) => sum + Number(v.score), 0);
      return `
      <tr style="background:#0A2A5E;color:#fff;font-weight:bold;">
        <td colspan="2" style="padding:4px;font-size:9px;text-transform:uppercase;">TOTAL GENERAL</td>
        <td style="padding:4px;text-align:center;font-size:10px;color:#fff;">${totalCm}</td>
        <td colspan="2" style=""></td>
        <td style="padding:4px;text-align:center;font-size:10px;color:#fff;">${totalCp}</td>
        <td style="padding:4px;text-align:center;font-size:11px;color:#fff;">${totalScore.toFixed(2)}</td>
        <td colspan="2" style=""></td>
        <td style="padding:4px;text-align:center;font-size:9px;color:#e2e8f0;">${data.appreciationGlobale || '—'}</td>
      </tr>`;
    })() : '';

    // ⭐ 2026-12-17 (retour promoteur, parité mobile ↔ web) — NORMALISATION du
    //    libellé de l'année + GARDES anti-« null »/vides sur le titre :
    //    le label DB des années contient déjà le préfixe « Année scolaire
    //    2026-2027 » — concaténé au gabarit (« Année scolaire : … » dans la
    //    ligne info, « … — Période {année} » dans le titre) il produisait
    //    « Année scolaire : Année scolaire 2026-2027 » (mot dupliqué) et des
    //    champs vides quand le payload mobile ne le résolvait pas. Le libellé
    //    est désormais dépouillé de son préfixe (→ « 2026-2027 ») et le titre
    //    ne garde que les segments connus — même rendu web ↔ mobile, aucune
    //    duplication de mots, jamais de « null » imprimé.
    const yearLabelRaw = String((data as any).academicYearName ?? '').trim();
    const yearLabel = yearLabelRaw.replace(/^ann[ée]e\s+scolaire\s*:?\s*/i, '').trim();
    const periodLabel = String((data as any).periodName ?? '').trim();
    const bulletinTitleSuffix = [
      periodLabel,
      yearLabel ? `Année scolaire ${yearLabel}` : '',
    ].filter(Boolean).join(' · ');

    // ⭐ 2026-11-24 — PAGE UNIQUE A4 : le bulletin d'évaluation (maternelle
    //    comme primaire) tient désormais sur UNE page A4 portrait — notes +
    //    synthèse + appréciations + signatures à la suite (fin de la structure
    //    2 pages A5 : plus de saut explicite, plus d'en-tête raccourci).
    const page1Content = `
      <div class="page">

      <!-- EN-TÊTE OFFICIEL -->
      <div class="header">
        <table class="header-table">
          <tr>
            <td class="header-left"><img src="${beninFlag}" alt="Drapeau" style="width:60px;height:40px;" /></td>
            <td class="header-center">
              <div class="republique">${header.republicLabel}</div>
              <div class="divider"><div class="divider-line"></div></div>
              <div class="ministere">${ministry}</div>
              <div class="divider"><div class="divider-line"></div></div>
              <div class="school-name">${data.schoolName || ''}</div>
              <div class="school-info">${data.schoolSlogan ? `« ${data.schoolSlogan} » · ` : ''}${data.schoolAddress || ''} · Tél: ${data.schoolPhone || ''} · ${data.schoolEmail || ''}</div>
            </td>
            <td class="header-right">${data.schoolLogo ? `<img src="${data.schoolLogo}" style="max-width:70px;max-height:70px;object-fit:contain;" />` : ''}</td>
          </tr>
        </table>
      </div>

      <!-- TITRE BULLETIN (⭐ T37 — barre encadrée navy, même standard que le secondaire)
           ⭐ 2026-11-24 — evaluationTypeName est désormais le libellé ENRICHI
           (nom complet + mois de la date programmée : « Évaluation mensuelle
           1 – mois d'octobre 2026 ») — plus de code brut entre parenthèses. -->
      <div class="bulletin-title">Bulletin ${data.evaluationTypeName ? deOrD(data.evaluationTypeName) : 'de l\u2019évaluation'}${bulletinTitleSuffix ? ` — ${bulletinTitleSuffix}` : ''}</div>

      <!-- INFOS ÉLÈVE (⭐ T37 — modèle secondaire : wrapper .info-wrap + grille
           collapse 2 lignes — Photo | Année | Nom | Classe / Effectif | Matricule | Rang) -->
      <div class="info-wrap">
      <table class="info-table">
        <tr>
          <td rowspan="2" style="width:55px;text-align:center;vertical-align:middle;border-bottom:none;">
            ${data.studentPhotoUrl
              ? `<img src="${data.studentPhotoUrl}" style="width:45px;height:50px;object-fit:cover;border:1px solid #000;border-radius:2px;" alt="Photo" />`
              : `<div style="width:45px;height:50px;border:1px solid #000;border-radius:2px;display:flex;align-items:center;justify-content:center;font-size:7px;color:#94a3b8;background:#f1f5f9;">Photo</div>`}
          </td>
          <td>Année scolaire : <strong>${yearLabel || '—'}</strong></td>
          <td>Nom et prénoms : <strong style="text-transform:uppercase;">${data.studentName || '—'}</strong></td>
          <td>Classe : <strong>${data.className || '—'}</strong></td>
        </tr>
        <tr>
          <td>Effectif : <strong>${data.totalStudents ?? '—'}</strong></td>
          <td>Matricule : <strong>${data.studentMatricule || '—'}</strong></td>
          <td>Rang : <strong>${formatRank(data.classRank, data.studentGender === 'FEMALE' || data.studentGender === 'F')}</strong></td>
        </tr>
      </table>
      </div>

      <!-- TABLEAU DES NOTES — ⭐ T37 : UN SEUL CONTENEUR (le wrapper porte le
           cadre 2px noir arrondi, la table n'a plus sa propre bordure — avant :
           wrapper navy + bordure noire de la table = double cadre) et grille
           interne en collapse → filets continus. L'en-tête est navy (T34). -->
      <div style="border:2px solid #000;border-radius:8px;overflow:hidden;">
        <table class="notes">
          <thead>${tableHeader}</thead>
          <tbody>${subjectRows}${totalRow}</tbody>
        </table>
      </div>

      <!-- SYNTHÈSE (⭐ T37 — bloc insécable) -->
      ${data.isMaternelle ? `
      <div class="blk-avoid" style="margin-top:8px;text-align:center;border-radius:3px;padding:6px;">
        <span style="font-size:10px;font-weight:bold;color:#0A2A5E;text-transform:uppercase;">Symbole mérité par l'élève</span>
        <div style="font-size:20px;margin-top:3px;">${symboleMerite}</div>
      </div>` : `
      <div class="blk-avoid" style="margin-top:8px;font-size:10px;">
        <table style="width:100%;border-collapse:collapse;"><tr>
          <td style="background:#f1f5f9;padding:2px 5px;font-size:10px;">Moyenne obtenue :</td>
          <td style="background:#f1f5f9;padding:2px 5px;text-align:right;font-size:10px;font-weight:bold;color:#0A2A5E;">${this.fmt2(data.generalAverage)}/20</td>
        </tr><tr>
          <td style="background:#f1f5f9;padding:2px 5px;font-size:10px;">Plus forte moyenne :</td>
          <td style="background:#f1f5f9;padding:2px 5px;text-align:right;font-size:10px;font-weight:bold;">${this.fmt2(data.highestAverage)}/20</td>
        </tr><tr>
          <td style="background:#f1f5f9;padding:2px 5px;font-size:10px;">Plus faible moyenne :</td>
          <td style="background:#f1f5f9;padding:2px 5px;text-align:right;font-size:10px;font-weight:bold;">${this.fmt2(data.lowestAverage)}/20</td>
        </tr><tr>
          <td style="padding:2px 5px;font-size:10px;font-weight:bold;">Seuil réussite (10/20) atteint :</td>
          <td style="padding:2px 5px;text-align:right;font-size:10px;font-weight:bold;color:${(data.generalAverage || 0) >= 10 ? '#059669' : '#dc2626'};">${(data.generalAverage || 0) >= 10 ? 'OUI' : 'NON'}</td>
        </tr></table>
      </div>
      <div class="blk-avoid" style="margin-top:8px;text-align:center;border-radius:3px;padding:6px;">
        <span style="font-size:10px;font-weight:bold;color:#0A2A5E;text-transform:uppercase;">Symbole mérité par l'élève</span>
        <div style="font-size:20px;margin-top:3px;">${symboleMerite}</div>
      </div>`}

      <!-- ⭐ 2026-11-24 — mention de conservation déplacée en fin de page
           unique (après les signatures + QR), plus de pied dupliqué. -->

      </div><!-- /.page 1 -->`;

    // ⭐ 2026-11-24 — PAGE UNIQUE : suite DIRECTE de la page 1 (plus de saut,
    //    plus d'en-tête raccourci — une seule page A4 portrait). Blocs
    //    insécables conservés (blk-avoid).
    const page2Content = data.isMaternelle ? `
      <div class="page">

      <!-- ANALYSE PÉDAGOGIQUE SOMMAIRE — ⭐ 2026-12-17 (retour promoteur) :
           section ENCADRÉE dans un rectangle stylé (comme les autres blocs du
           bulletin) + texte dynamique en manuscrit rouge (.hand) -->
      <div class="blk-avoid" style="border:2px solid #0A2A5E;border-radius:8px;padding:6px 10px;margin-bottom:8px;width:100%;background:#f8fafc;">
        <div style="font-size:10px;font-weight:bold;color:#0A2A5E;text-transform:uppercase;text-align:center;margin-bottom:4px;line-height:1.4;">
          Analyse pédagogique sommaire des résultats et recommandations de l'enseignant(e) aux parents
        </div>
        ${data.analyseRecommandations
          ? `<div class="hand" style="text-align:justify;">${data.analyseRecommandations}</div>`
          : [1,2,3,4,5,6].map(() => '<div style="border-bottom:1px dotted #94a3b8;margin:4px 0;height:10px;"></div>').join('')
        }
      </div>

      <!-- 3 SIGNATURES — ⭐ 2026-12-17 (retour promoteur) : les TROIS zones
           (enseignant / directeur / parents) partagent la MÊME hauteur fixe
           (contenu calé en bas, flex-end) => les trois traits de signature
           sont EXACTEMENT sur la même ligne. Le nom du directeur est rendu
           AU-DESSUS du trait (renderDirectorNameAboveLine), miroir de
           l'enseignant — fin du décalage et du nom sous le visa. -->
      <div class="blk-avoid" style="border-radius:2px;padding:6px;margin-bottom:8px;width:100%;">
        <table style="width:100%;border-collapse:collapse;">
          <tr>
            <td style="width:33%;text-align:center;vertical-align:bottom;padding:6px 3px;">
              <div style="height:130px;display:flex;flex-direction:column;justify-content:flex-end;align-items:center;">
                ${data.teacherSignature ? `<img src="${data.teacherSignature}" style="max-height:42px;max-width:100px;object-fit:contain;margin-bottom:2px;" />` : ''}
                ${data.teacherName ? `<div style="font-size:9px;color:#1a1a1a;font-weight:600;line-height:1.2;">${data.teacherName}</div>` : ''}
              </div>
              <div style="border-top:1px solid #000;padding-top:3px;font-size:10px;font-weight:bold;color:#0A2A5E;line-height:1.1;">Titulaire de la classe</div>
              <div style="height:12px;font-size:8px;color:#64748b;line-height:1.3;">${!data.teacherName ? 'Signature' : ''}</div>
            </td>
            <td style="width:34%;text-align:center;vertical-align:bottom;padding:6px 3px;">
              <div style="height:130px;display:flex;flex-direction:column;justify-content:flex-end;align-items:center;">
                ${this.renderDirectorSealsZone(data, 42, 130)}
                ${data.directorVisa ? `<div style="font-size:9px;color:#dc2626;font-style:italic;margin-top:2px;">${data.directorVisa}</div>` : ''}
                ${this.renderDirectorNameAboveLine(data, '9px')}
              </div>
              <div style="border-top:1px solid #000;padding-top:3px;font-size:10px;font-weight:bold;color:#0A2A5E;line-height:1.1;">Le (la) Directeur(trice)</div>
              <div style="height:12px;font-size:8px;color:#64748b;line-height:1.3;">${!data.directorName ? 'Visa' : ''}</div>
            </td>
            <td style="width:33%;text-align:center;vertical-align:bottom;padding:6px 3px;">
              <div style="height:130px;display:flex;flex-direction:column;justify-content:flex-end;align-items:center;">
                ${data.parentSignature ? `<img src="${data.parentSignature}" style="max-height:42px;max-width:100px;object-fit:contain;margin-bottom:2px;" />` : ''}
              </div>
              <div style="border-top:1px solid #000;padding-top:3px;font-size:10px;font-weight:bold;color:#0A2A5E;line-height:1.1;">Les Parents</div>
              <div style="height:12px;font-size:8px;color:#64748b;line-height:1.3;">Nom, Prénoms et Signature</div>
            </td>
          </tr>
        </table>
      </div>

      <!-- QR code + mention de conservation (fin de page unique) -->
      <div class="blk-avoid" style="text-align:center;margin-top:5px;">
        <img src="${qrCode}" style="width:40px;height:40px;" alt="QR" />
        <div style="font-size:8px;color:#94a3b8;">Code de vérification</div>
      </div>
      <div class="blk-avoid" style="text-align:center;margin-top:5px;font-size:8px;font-style:italic;color:#0A2A5E;">Ce bulletin est établi qu'une seule fois, veuillez le conserver précieusement.</div>

      </div><!-- /.page 2 -->` : `
      <div class="page">

      <!-- ⭐ 2026-12-17 (retour promoteur) — ENCADRÉ UNIQUE : de « Nombre de
           matières évaluées » jusqu'à « Analyse des résultats et
           recommandations », TOUTE la section tient dans un rectangle stylé
           (comme les autres encadrés du bulletin) ; les champs dynamiquement
           remplis (assiduité, discipline, qualités remarquables, analyse) sont
           en MANUSCRIT ROUGE (.hand — police Caveat embarquée). -->
      <div class="blk-avoid" style="border:2px solid #0A2A5E;border-radius:8px;padding:6px 10px;margin-bottom:8px;width:100%;background:#f8fafc;">
        <table style="width:100%;border-collapse:collapse;"><tr>
          <td style="font-size:9px;padding:3px 0;">Nombre de matières évaluées :</td>
          <td style="font-size:9px;text-align:right;font-weight:bold;padding:3px 4px 3px 0;">${data.subjects.filter(s => !s.isAbsent && s.score != null).length}</td>
          <td style="font-size:9px;padding:3px 0 3px 8px;">Compétences max. + min. atteintes :</td>
          <td style="font-size:9px;text-align:right;font-weight:bold;padding:3px 4px 3px 0;">${data.subjects.filter(s => !s.isAbsent && s.score != null && s.score >= 10).length}</td>
          <td style="font-size:9px;font-weight:bold;padding:3px 0 3px 8px;">Seuil de réussite globale :</td>
          <td style="font-size:9px;text-align:right;font-weight:bold;padding:3px 0;color:${(data.generalAverage || 0) >= 10 ? '#059669' : '#dc2626'};">${(data.generalAverage || 0) >= 10 ? 'OUI' : 'NON'}</td>
        </tr></table>

        <div style="border-top:1px dashed #94a3b8;margin:5px 0 6px;"></div>

        <div style="font-size:10px;font-weight:bold;color:#0A2A5E;text-transform:uppercase;margin-bottom:4px;">II - Attitudes</div>
        <div style="font-size:10px;margin-bottom:3px;">
          <strong>Assiduité :</strong> ${data.assiduite ? `<span class="hand">${data.assiduite}</span>` : '<span style="border-bottom:1px dotted #94a3b8;display:inline-block;width:60%;height:12px;"></span>'}
        </div>
        <div style="font-size:10px;margin-bottom:3px;">
          <strong>Discipline :</strong> ${data.discipline ? `<span class="hand">${data.discipline}</span>` : '<span style="border-bottom:1px dotted #94a3b8;display:inline-block;width:60%;height:12px;"></span>'}
        </div>
        <div style="font-size:10px;margin-bottom:3px;"><strong>Défauts majeurs identifiés :</strong></div>
        ${data.defautsMajeurs ? `<div style="font-size:9px;color:#475569;margin-bottom:3px;">${data.defautsMajeurs}</div>` : '<div style="border-bottom:1px dotted #94a3b8;margin:3px 0;height:10px;"></div>'}
        <div style="font-size:10px;margin-top:3px;margin-bottom:3px;"><strong>Qualités remarquables :</strong></div>
        ${data.qualitesRemarquables ? `<div class="hand" style="margin-bottom:3px;">${data.qualitesRemarquables}</div>` : '<div style="border-bottom:1px dotted #94a3b8;margin:3px 0;height:10px;"></div>'}

        <div style="border-top:1px dashed #94a3b8;margin:6px 0;"></div>

        <div style="font-size:10px;font-weight:bold;color:#0A2A5E;text-transform:uppercase;margin-bottom:4px;">Analyse des résultats et recommandations</div>
        ${data.analyseRecommandations ? `<div class="hand">${data.analyseRecommandations}</div>` : [1,2].map(() => '<div style="border-bottom:1px dotted #94a3b8;margin:4px 0;height:10px;"></div>').join('')}
      </div>

      <!-- 3 SIGNATURES — ⭐ 2026-12-17 (retour promoteur) : même hauteur fixe
           pour les trois zones (contenu calé en bas) => traits EXACTEMENT sur
           la même ligne ; nom du directeur AU-DESSUS du trait (miroir
           enseignant), fin du décalage et du nom sous le visa. -->
      <div class="blk-avoid" style="border-radius:2px;padding:6px;margin-bottom:8px;width:100%;">
        <table style="width:100%;border-collapse:collapse;">
          <tr>
            <td style="width:33%;text-align:center;vertical-align:bottom;padding:6px 3px;">
              <div style="height:102px;display:flex;flex-direction:column;justify-content:flex-end;align-items:center;">
                ${data.teacherSignature ? `<img src="${data.teacherSignature}" style="max-height:35px;max-width:90px;object-fit:contain;margin-bottom:2px;" />` : ''}
                ${data.teacherName ? `<div style="font-size:9px;color:#1a1a1a;font-weight:600;line-height:1.2;">${data.teacherName}</div>` : ''}
              </div>
              <div style="border-top:1px solid #000;padding-top:2px;font-size:10px;font-weight:bold;color:#0A2A5E;line-height:1.1;">Enseignant(e)</div>
              <div style="height:12px;font-size:8px;color:#64748b;line-height:1.3;">${!data.teacherName ? 'Signature du titulaire' : ''}</div>
            </td>
            <td style="width:34%;text-align:center;vertical-align:bottom;padding:6px 3px;">
              <div style="height:102px;display:flex;flex-direction:column;justify-content:flex-end;align-items:center;">
                ${data.parentSignature ? `<img src="${data.parentSignature}" style="max-height:35px;max-width:90px;object-fit:contain;margin-bottom:2px;" />` : ''}
              </div>
              <div style="border-top:1px solid #000;padding-top:2px;font-size:10px;font-weight:bold;color:#0A2A5E;line-height:1.1;">Parent</div>
              <div style="height:12px;font-size:8px;color:#64748b;line-height:1.3;">Signature et nom</div>
            </td>
            <td style="width:33%;text-align:center;vertical-align:bottom;padding:6px 3px;">
              <div style="height:102px;display:flex;flex-direction:column;justify-content:flex-end;align-items:center;">
                ${this.renderDirectorSealsZone(data, 35, 102)}
                ${data.directorVisa ? `<div style="font-size:8px;color:#dc2626;font-style:italic;margin-top:2px;">${data.directorVisa}</div>` : ''}
                ${this.renderDirectorNameAboveLine(data, '9px')}
              </div>
              <div style="border-top:1px solid #000;padding-top:2px;font-size:10px;font-weight:bold;color:#0A2A5E;line-height:1.1;">VISA du Directeur</div>
              <div style="height:12px;font-size:8px;color:#64748b;line-height:1.3;">${!data.directorName ? 'Visa' : ''}</div>
            </td>
          </tr>
        </table>
      </div>

      <!-- QR code + mention de conservation (fin de page unique) -->
      <div class="blk-avoid" style="text-align:center;margin-top:4px;">
        <img src="${qrCode}" style="width:32px;height:32px;" alt="QR" />
        <div style="font-size:8px;color:#94a3b8;">Code de vérification</div>
      </div>
      <div class="blk-avoid" style="text-align:center;margin-top:4px;font-size:8px;font-style:italic;color:#0A2A5E;">Ce bulletin est établi qu'une seule fois, veuillez le conserver précieusement.</div>

      </div><!-- /.page 2 -->`;

    return `<!DOCTYPE html>
<html lang="fr">
<head>
<meta charset="UTF-8">
<title>Bulletin - ${data.studentName}</title>
${this.manuscriptHeadStyle()}
<style>
* { margin:0; padding:0; box-sizing:border-box; }
body { font-family:'Times New Roman',Georgia,serif; color:#1a1a1a; font-size:10px; position:relative; }
/* ⭐ Filigrane : logo CENTRÉ et HORIZONTAL (aucune rotation) */
.watermark { position:fixed; top:50%; left:50%; transform:translate(-50%,-50%); opacity:0.08; z-index:0; pointer-events:none; }
.content { position:relative; z-index:1; }
/* ⭐ 2026-11-23 — FIN DU FLEX/VH (retour promoteur « le pied de page se
   retrouve au milieu ») : .page était flex:1 → les pages logiques se
   partageaient min-height:100vh → chaque pied de page atterrissait à
   mi-hauteur de la page imprimée. Chaque page logique est désormais un bloc
   normal ; le saut de page est EXPLICITE (break-after sur toute page non
   dernière) ; le pied de page est dessiné par Chromium dans la marge basse
   de CHAQUE page physique (footerTemplate du page.pdf). */
.page { display:block; }
/* ⭐ 2026-11-24 — PAGE UNIQUE A4 : plus AUCUN saut de page explicite — le
   bulletin entier (notes + synthèse + appréciations + signatures) est un
   flux continu sur UNE page A4 portrait (retour promoteur).
   ⭐ 2026-12-17 (retour promoteur « la zone signature et le code de
   vérification vont sur la deuxième page ») — espacement APRÈS LE TRAIT DE
   L'EN-TÊTE revu : 28px → 16px (légèrement resserré pour garantir la page
   unique ; l'espacement titre ↔ zone info élève est CONSERVÉ, 12px de part
   et d'autre, comme demandé). */
.header { margin-bottom:16px; padding-bottom:6px; border-bottom:2px solid #0A2A5E; }
.header-table { width:100%; border-collapse:collapse; }
.header-table td { vertical-align:middle; padding:2px 4px; }
.header-left { text-align:center; width:12%; }
.header-center { text-align:center; width:68%; }
.header-right { text-align:center; width:20%; }
.republique { font-size:11px; font-weight:bold; text-transform:uppercase; letter-spacing:0.5px; }
.divider { margin:2px auto; width:50%; }
.divider-line { height:1px; background:#0A2A5E; }
.ministere { font-size:8px; font-weight:bold; text-transform:uppercase; letter-spacing:0.3px; line-height:1.3; }
.school-name { font-size:11px; font-weight:bold; text-transform:uppercase; margin-top:3px; color:#0A2A5E; }
.school-info { font-size:7px; color:#555; margin-top:2px; font-style:italic; }
/* ⭐ T37 — TITRE : même standard graphique que le secondaire (barre encadrée
   navy sur fond gris clair) — plus de bandeau navy plein qui alourdissait la
   mise en page et différait du modèle corrigé. */
.bulletin-title { text-align:center; border:2px solid #0A2A5E; border-radius:8px; padding:4px 8px; margin-bottom:12px; font-size:11px; font-weight:bold; text-transform:uppercase; color:#0A2A5E; background:#f1f5f9; }
/* ⭐ T37 — FILETS CONTINUS + UN SEUL CONTENEUR (même correctif que T30/T32
   secondaire) : le cadre externe (2px + coins arrondis) est porté par le
   WRAPPER <div> autour du tableau ; la table elle-même n'a PLUS sa propre
   bordure (avant : wrapper navy 2px + bordure noire 2px sur la table =
   double cadre, « le tableau dans un autre conteneur »). La grille passe
   en border-collapse:collapse → lignes verticales réellement continues
   (border-collapse:separate peignait chaque cellule séparément → joints
   visibles = aspect haché). */
table.notes { width:100%; border-collapse:collapse; }
table.notes thead { display:table-header-group; }
table.notes th { background:#0A2A5E; color:#fff; border-right:1px solid rgba(255,255,255,0.35); border-bottom:1px solid #000; padding:3px 3px; font-size:8px; text-transform:uppercase; }
table.notes td { border-right:1px solid #000; border-bottom:1px solid #000; padding:2.5px 2px; }
table.notes th:last-child, table.notes td:last-child { border-right:none; }
table.notes tbody tr:last-child td { border-bottom:none; }
/* ⭐ T37 — ANTI-LIGNES-MANQUANTES (même correctif que T34 secondaire) : une
   ligne ne doit jamais être coupée en deux par un saut de page (Chromium
   perd des bordures collapse au point de fragmentation selon la hauteur
   des données → « certaines générations seulement ») ; la grande table
   fragmente ENTRE ses lignes, jamais au milieu. */
table.notes tr { break-inside:avoid; page-break-inside:avoid; }
/* ⭐ T37 — INFOS ÉLÈVE : cadre sur le wrapper .info-wrap, grille interne en
   collapse, 2 lignes comme le secondaire (Photo | Année | Nom | Classe /
   Effectif | Matricule | Rang). */
.info-wrap { border:1px solid #000; border-radius:6px; overflow:hidden; margin-bottom:12px; break-inside:avoid; page-break-inside:avoid; }
.info-table { width:100%; border-collapse:collapse; }
.info-table td { border-right:1px solid #000; border-bottom:1px solid #000; padding:3px 5px; font-size:9px; background:#f1f5f9; }
.info-table td:last-child { border-right:none; }
.info-table tr:last-child td { border-bottom:none; }
/* ⭐ 2026-11-23 — pied de page porté par le footerTemplate Chromium (marge
   basse de chaque page physique) — règle .footer retirée : en flux, elle
   dérivait au milieu du document selon la hauteur des données. */
/* ⭐ T37 — les blocs de la page 2 (analyse, signatures, QR) ne doivent jamais
   être fragmentés entre deux pages : Chromium perd des bordures de façon
   intermittente quand un bloc chevauche un saut de page. */
.blk-avoid { break-inside:avoid; page-break-inside:avoid; }
.student-photo { width:50px; height:55px; object-fit:cover; border:1px solid #000; border-radius:2px; }
.student-photo-placeholder { width:50px; height:55px; border:1px solid #000; border-radius:2px; display:flex; align-items:center; justify-content:center; font-size:7px; color:#94a3b8; background:#f1f5f9; }
</style>
</head>
<body>

${data.schoolLogo ? `<img src="${data.schoolLogo}" class="watermark" style="width:400px;height:400px;object-fit:contain;" alt="" />` : ''}

<div class="content">

${page1Content}

${page2Content}

</div>

<script>
/* ⭐ 2026-12-17 (retour promoteur « le bulletin doit rester sur UNE seule
   page RIGOUREUSEMENT ») — FILET DE SÉCURITÉ : à la fin du chargement, si le
   contenu dépasse la hauteur utile d'une page A4 (marges top 8mm + bottom
   10mm déduites), tout le corps est réduit par CSS zoom (min 0.70) pour
   tenir sur UNE page — la pagination Chromium ne voit alors qu'une page et
   signatures + code de vérification ne peuvent jamais partir sur une 2e
   page, quel que soit le volume de données (nombre de matières, textes
   d'analyse longs…). Sans dépassement, le zoom reste 1 : aucun changement
   visuel pour le cas normal (les gabarits tiennent déjà après la
   compression des espacements). */
(function(){
  function fitOnePage(){
    try {
      var AVAIL = 1046;
      var b = document.body;
      var h = Math.max(document.documentElement.scrollHeight || 0, b.scrollHeight || 0);
      if (h > AVAIL) {
        var z = Math.max(0.70, AVAIL / h);
        b.style.zoom = z;
      }
    } catch (e) { /* silencieux */ }
  }
  if (document.readyState === 'complete') { fitOnePage(); }
  else { window.addEventListener('load', fitOnePage, { once: true }); }
  setTimeout(fitOnePage, 60);
  setTimeout(fitOnePage, 130);
})();
</script>

</body>
</html>`;
  }

  /**
   * ⭐ SECONDAIRE — Bulletin modèle CEG (piste FR) :
   *
   *   Discipline | Interrogation écrite [Interrogation écrite 1,
   *   Interrogation écrite 2] | Moyenne d'interrogation |
   *   Devoir surveillé [Devoir 1, Devoir 2] | Moyenne |
   *   [Coefficient | Note coefficient] | Rang | Appréciation | Signature
   *
   *   6e / 5e  : SANS colonnes Coefficient / Note coefficient
   *   4e → Term : AVEC — TOTAL DES COEFFICIENTS / TOTAL DES MOYENNES
   *   + Moyenne trimestrielle, stats de classe, récap T3 (T1 + T2 + moyenne
   *     annuelle pour le passage) et décision. A4 portrait.
   */
  private buildHtmlSecondaire(
    data: BulletinPdfData,
    qrCode: string,
    bulletinId: string,
    // ⭐ Batch 212 — en-tête du pays de l'école (République + drapeau + ministère)
    header: DocumentHeader,
  ): string {
    // ⭐ Batch 212 — ministère de tutelle du PAYS de l'école (palier
    //    secondaire, résolu par le DocumentHeaderService dans generateBulletin)
    const ministry = header.ministry;

    // ⭐ Batch 212 — drapeau du pays de l'école (data-URL du service central)
    const beninFlag = header.flagDataUrl;

    const isJunior = data.secJunior === true;
    const feminine = data.studentGender === 'FEMALE' || data.studentGender === 'F';

    const fmtSec = (n: number | null | undefined): string =>
      (typeof n === 'number' && !isNaN(n)) ? n.toFixed(2) : '—';

    // ── Lignes du tableau (une par discipline) — catégorisées ──────────────
    // ⭐ Catégorisation des matières : LETTRES / SCIENCES / AUTRES
    //    Pour chaque catégorie, on insère une ligne "Bilan Lettres" / "Bilan
    //    Sciences" / "Bilan Autres" avec la moyenne de l'élève dans cette catégorie.
    const CATEGORY_LABELS: Record<string, string> = {
      LETTRES: 'Bilan Lettres',
      SCIENCES: 'Bilan Sciences',
      AUTRES: 'Bilan Autres',
    };
    // ⭐ 2026-09-28 — FIX EPS : « Éducation physique et sportive » était
    //    catégorisée en SCIENCES (à cause de la sous-chaîne « physique » qui
    //    matchait « Physique »). On adopte une détection par mots-clés
    //    SPECIFIC-FIRST : on regarde d'abord les marqueurs discriminants
    //    (EPS / Éducation Physique / Conduite / Informatique → AUTRES) avant
    //    de retomber sur les matchs génériques (Physique → SCIENCES).
    // ⭐ 2026-11-24 — CATÉGORISATION UNIFIÉE : le classifieur partagé du module
    //    (SUBJECT_*_MARKERS + SUBJECT_CANON_ORDER) remplace les listes locales
    //    — même logique spécifique-d'abord (EPS / Éducation Physique / Conduite
    //    / Informatique → AUTRES avant « Physique » → SCIENCES), couvrant en
    //    plus les libellés primaire/EN (Expression Écrite, Arithmétique,
    //    English Language, Basic Science…).

    // Grouper les matières par catégorie et construire les lignes + bilans
    const subjectsByCategory = new Map<string, any[]>();
    for (const s of data.subjects) {
      const cat = classifySubject(s);
      if (!subjectsByCategory.has(cat)) subjectsByCategory.set(cat, []);
      subjectsByCategory.get(cat)!.push(s);
    }

    // Ordre des catégories
    const CATEGORY_ORDER = SUBJECT_CATEGORY_ORDER;

    // Tri canonique des matières dans chaque catégorie (exigence promoteur :
    // LETTRES Communication Écrite → Lecture → Français → Anglais →
    // Philosophie → Histoire-Géo → Allemand → Espagnol ; SCIENCES
    // Mathématiques → PCT → SVT → EST ; AUTRES EPS → Conduite →
    // Informatique → Arts → Musique ; repli alphabétique). L'ordre ne dépend
    // pas de l'ordre d'entrée → identique pour tous les élèves, d'un
    // trimestre à l'autre, et cohérent UI ↔ PDF.
    for (const cat of CATEGORY_ORDER) {
      const group = subjectsByCategory.get(cat);
      if (!group || group.length === 0) continue;
      group.sort((a, b) => {
        const idxA = canonSubjectIndex(a.name, cat);
        const idxB = canonSubjectIndex(b.name, cat);
        if (idxA !== idxB) return idxA - idxB;
        return normalizeSubjectName(a.name).localeCompare(normalizeSubjectName(b.name), 'fr');
      });
    }

    const buildSubjectRow = (s: any): string => {
      const cell = (v: number | null | undefined) =>
        typeof v === 'number'
          ? `<span style="color:${v >= 10 ? '#0f172a' : '#dc2626'};font-weight:bold;">${v.toFixed(2)}</span>`
          : (v === null && s.secHasSlot
            ? '<span style="color:#dc2626;font-size:8px;font-weight:bold;">ABS</span>'
            : '<span style="color:#94a3b8;">—</span>');
      const moyCell = (v: number | null | undefined) =>
        s.isInapte
          ? '<span style="color:#dc2626;font-size:8px;font-weight:bold;">INAPTE</span>'
          : typeof v === 'number'
          ? `<span style="color:${v >= 10 ? '#059669' : '#dc2626'};font-weight:bold;">${v.toFixed(2)}</span>`
          : '<span style="color:#94a3b8;">—</span>';
      const rang = s.secRank ? formatRank(s.secRank, feminine) : '—';
      // ⭐ 2026-09-28 — Colonne « Professeur » : affiche le nom de
      //    l'enseignant de la matière résolu côté backend. On garde une
      //    cellule vide si l'info est absente (pas de tiret pour rester
      //    discret dans la colonne signature).
      const teacherCell = s.teacherName
        ? `<span style="font-size:8px;color:#0A2A5E;font-weight:600;font-style:italic;">${s.teacherName}</span>`
        : '<span style="font-size:8px;color:#94a3b8;">—</span>';
      return `<tr>
          <td style="padding:3px 2px;font-size:10px;font-weight:600;">${s.name}</td>
          <td style="padding:3px 2px;text-align:center;font-size:10px;">${cell(s.secInt1)}</td>
          <td style="padding:3px 2px;text-align:center;font-size:10px;">${cell(s.secInt2)}</td>
          <td style="padding:3px 2px;text-align:center;font-size:10px;">${cell(s.secMoyInter)}</td>
          <td style="padding:3px 2px;text-align:center;font-size:10px;">${cell(s.secDs1)}</td>
          <td style="padding:3px 2px;text-align:center;font-size:10px;">${cell(s.secDs2)}</td>
          <td style="padding:3px 2px;text-align:center;font-size:11px;">${moyCell(s.secMoyenne)}</td>
          ${!isJunior ? `
          <td style="padding:3px 2px;text-align:center;font-size:10px;font-weight:bold;">${typeof s.secCoef === 'number' ? s.secCoef : 1}</td>
          <td style="padding:3px 2px;text-align:center;font-size:11px;">${moyCell(s.secNoteCoef)}</td>` : ''}
          <td style="padding:3px 2px;text-align:center;font-size:10px;font-weight:bold;">${rang}</td>
          <td style="padding:3px 2px;text-align:center;font-size:9px;color:#475569;">${s.appreciation || '—'}</td>
          <td style="padding:3px 2px;text-align:center;font-size:8px;">${teacherCell}</td>
        </tr>`;
    };

    const buildBilanRow = (cat: string, subjects: any[]): string => {
      // Calculer la moyenne du bilan de la catégorie
      const validMoyennes = subjects
        .map(s => s.secMoyenne)
        .filter((v: number | null | undefined): v is number => typeof v === 'number' && !isNaN(v));
      const bilanMoyenne = validMoyennes.length > 0
        ? validMoyennes.reduce((sum, v) => sum + v, 0) / validMoyennes.length
        : null;
      const bilanCell = bilanMoyenne !== null
        ? `<span style="color:${bilanMoyenne >= 10 ? '#059669' : '#dc2626'};font-weight:bold;font-size:11px;">${bilanMoyenne.toFixed(2)}</span>`
        : '—';
      const label = CATEGORY_LABELS[cat] || 'Bilan';
      // ⭐ T32 — ALIGNEMENT EXACT SUR LA GRILLE : Discipline + zone fusionnée
      //    (IE1→DS2 = 5 colonnes) + moyenne du bilan SOUS la colonne « Moy »,
      //    puis cellules vides DISTINCTES (Coef/NoteCoef senior, Rang,
      //    Appréciation, Professeur) → la ligne totalise exactement 10 colonnes
      //    (junior) / 12 (senior) et TOUS les filets verticaux restent continus.
      //    L'ancienne version (colspan 7/9 + 2 cellules) comptait 11/13
      //    positions → colonne fantôme à droite (bande sans bordures ni fond
      //    dans les lignes d'en-tête et de matières → bord droit « haché »).
      const colSpan = 5; // IE1 | IE2 | Moy d'inter | DS1 | DS2
      return `<tr style="background:#f1f5f9;font-weight:bold;">
        <td style="padding:3px 2px;font-size:10px;text-transform:uppercase;color:#0A2A5E;">${label}</td>
        <td colspan="${colSpan}"></td>
        <td style="padding:3px 2px;text-align:center;font-size:11px;">${bilanCell}</td>
        ${!isJunior ? '<td></td>\n        <td></td>' : ''}
        <td></td>
        <td></td>
        <td></td>
      </tr>`;
    };

    // Construire les lignes catégorisées
    let subjectRows = '';
    for (const cat of CATEGORY_ORDER) {
      const subjects = subjectsByCategory.get(cat);
      if (!subjects || subjects.length === 0) continue;
      // Lignes des matières
      for (const s of subjects) {
        subjectRows += buildSubjectRow(s);
      }
      // Ligne de bilan de la catégorie
      subjectRows += buildBilanRow(cat, subjects);
    }

    // ── Totaux (4e → Terminale uniquement) ──────────────────────────────────
    //    ⭐ 2026-12-24 — CONDUITE coefficient 1 : les totaux sont désormais
    //    TOUJOURS recalculés depuis les lignes RÉELLEMENT rendues
    //    (data.subjects APRÈS l'injection/fusion de la « Conduite » par le
    //    contrôleur). Avant, les valeurs du front (secTotalCoef /
    //    secTotalNotesCoef — calculées sur bulletinData AVANT l'injection
    //    __conduct__ quand le fetch conduite n'avait pas abouti : race au
    //    clic « Générer PDF ») écrasaient le recalcul → le PDF affichait la
    //    ligne Conduite (note + coef 1) mais « TOTAL DES COEFFICIENTS » sans
    //    ce coef 1 (ex. 21 au lieu de 22) et « TOTAL DES MOYENNES (Σ moy ×
    //    coef) » sans sa note — moyenne trimestrielle incohérente avec ses
    //    propres lignes. Repli : valeurs du front si aucune ligne exploitable
    //    (sécurité) ; piste junior : pas de colonnes coef → valeurs du front.
    let totalCoef: number | null = null;
    let totalNotesCoef: number | null = null;
    {
      let cSum = 0, nSum = 0, rowCount = 0;
      for (const s of data.subjects) {
        if (typeof s.secMoyenne !== 'number') continue;
        rowCount++;
        const coef = typeof s.secCoef === 'number' ? s.secCoef : 1;
        cSum += coef;
        nSum += typeof s.secNoteCoef === 'number' ? s.secNoteCoef : s.secMoyenne * coef;
      }
      if (!isJunior && rowCount > 0) {
        totalCoef = cSum;
        totalNotesCoef = nSum;
      } else {
        totalCoef = typeof data.secTotalCoef === 'number' ? data.secTotalCoef : null;
        totalNotesCoef = typeof data.secTotalNotesCoef === 'number' ? data.secTotalNotesCoef : null;
      }
    }

    // ── En-tête du tableau — ⭐ 2026-09-28 ABRÉVIATIONS (exigence promoteur) :
    //    colonnes parentes EN HAUT, sous-colonnes ABRÉGÉES en bas.
    //    Discipline | Inter. écrites [IE1, IE2] | Moy d'inter |
    //    Devoirs surveillés [DS1, DS2] | Moy |
    //    [Coef | Note coef] | Rang | Appréciation | Professeur | Signature
    //    Raccourcir les libellés permet d'ajouter la colonne « Professeur »
    //    sans déborder en largeur sur l'A4 portrait.
    //    ⭐ 2026-11-24 — LIBELLÉS ENRICHIS (exige promoteur : « au lieu
    //    d'afficher EM1/IE1, on affiche le nom complet + le mois de la date
    //    programmée ») : chaque sous-colonne porte « Interro. 1 » + le mois
    //    (« mois d'octobre 2026 ») sur une 2e ligne en petit — le tout reste
    //    compact verticalement, la largeur A4 est préservée.
    const secLabels = data.evalColumnLabels || {};
    const secSub = (label: string | undefined, fallbackShort: string): string => {
      const parts = splitEnrichedLabelPdf(label);
      const name = parts.name || fallbackShort;
      return parts.month
        ? `${name}<br/><span style="font-weight:600;font-size:6.5px;text-transform:none;line-height:1.1;">${parts.month}</span>`
        : name;
    };
    const tableHeader = `
      <tr>
        <th rowspan="2" style="padding:4px 3px;font-size:9px;text-transform:uppercase;text-align:left;">Discipline</th>
        <th colspan="2" style="padding:4px 3px;font-size:9px;text-transform:uppercase;border-bottom:1px solid rgba(255,255,255,0.35);">Inter. écrites</th>
        <th rowspan="2" style="padding:4px 3px;font-size:8px;text-transform:uppercase;">Moy d'inter</th>
        <th colspan="2" style="padding:4px 3px;font-size:9px;text-transform:uppercase;border-bottom:1px solid rgba(255,255,255,0.35);">Devoirs surveillés</th>
        <th rowspan="2" style="padding:4px 3px;font-size:9px;text-transform:uppercase;">Moy</th>
        ${!isJunior ? `
        <th rowspan="2" style="padding:4px 3px;font-size:8px;text-transform:uppercase;">Coef</th>
        <th rowspan="2" style="padding:4px 3px;font-size:8px;text-transform:uppercase;">Note coef</th>` : ''}
        <th rowspan="2" style="padding:4px 3px;font-size:9px;text-transform:uppercase;">Rang</th>
        <th rowspan="2" style="padding:4px 3px;font-size:8px;text-transform:uppercase;">Appréciation</th>
        <th rowspan="2" style="padding:4px 3px;font-size:8px;text-transform:uppercase;">Professeur</th>
      </tr>
      <tr>
        <th style="padding:3px;font-size:8px;line-height:1.15;">${secSub(secLabels.int1, 'IE1')}</th>
        <th style="padding:3px;font-size:8px;line-height:1.15;">${secSub(secLabels.int2, 'IE2')}</th>
        <th style="padding:3px;font-size:8px;line-height:1.15;">${secSub(secLabels.ds1, 'DS1')}</th>
        <th style="padding:3px;font-size:8px;line-height:1.15;border-right:1px solid rgba(255,255,255,0.35);">${secSub(secLabels.ds2, 'DS2')}</th>
      </tr>`;

    // ── Lignes de totaux + moyenne trimestrielle (colspans : 6e/5e = 10
    //    colonnes, 4e → Terminale = 12) ────────────────────────────────
    //    ⭐ 2026-09-30 — Suppression colonne « Signature » → -1 colspan.
    //    ⭐ T32 — colspans recalés sur la grille RÉELLE (10/12) : l'ancien
    //    11/13 débordait d'une colonne → même colonne fantôme que les bilans.
    //    ⭐ 2026-12-24 — CONDUITE coefficient 1 : sur la piste senior, la
    //    moyenne trimestrielle AFFICHÉE est désormais le rapport des DEUX
    //    totaux affichés (Σ moy × coef / Σ coef — la conduite coef 1 y entre,
    //    elle est injectée dans subjects[] plus haut) ; avant, le gabarit
    //    reprenait data.generalAverage qui, sur le chemin d'hydratation
    //    serveur (payload mobile minimal), arrivait en moyenne SIMPLE sans
    //    la conduite → le PDF montrait une moyenne incohérente avec ses
    //    propres totaux. Le front (charge normale) calcule déjà exactement
    //    ce rapport : valeur identique, source unique.
    const juniorSimpleMean: number | null = (() => {
      if (!isJunior) return null;
      const mvals = (data.subjects || [])
        .map((s: any) => s.secMoyenne)
        .filter((v: any): v is number => typeof v === 'number' && !isNaN(v));
      return mvals.length > 0
        ? mvals.reduce((a: number, b: number) => a + b, 0) / mvals.length
        : null;
    })();
    const quarterlyAverage =
      !isJunior &&
      typeof totalCoef === 'number' && totalCoef > 0 &&
      typeof totalNotesCoef === 'number' && totalNotesCoef > 0
        ? totalNotesCoef / totalCoef
        : isJunior && juniorSimpleMean !== null
          ? juniorSimpleMean
          : data.generalAverage;
    const totalRows = `
      ${!isJunior ? `
      <tr style="background:#f1f5f9;font-weight:bold;">
        <td colspan="7" style="padding:3px;font-size:8px;text-transform:uppercase;text-align:right;">Total des coefficients</td>
        <td style="padding:3px;text-align:center;font-size:10px;color:#0f172a;">${totalCoef ?? '—'}</td>
        <td colspan="4" style=""></td>
      </tr>
      <tr style="background:#f1f5f9;font-weight:bold;">
        <td colspan="7" style="padding:3px;font-size:8px;text-transform:uppercase;text-align:right;">Total des moyennes (Σ moy × coef)</td>
        <td style="padding:3px;text-align:center;font-size:10px;color:#059669;">${totalNotesCoef !== null ? totalNotesCoef.toFixed(2) : '—'}</td>
        <td colspan="4" style=""></td>
      </tr>` : ''}
      <tr style="background:#0A2A5E;color:#fff;font-weight:bold;">
        <td colspan="6" style="padding:3px;font-size:8px;text-transform:uppercase;text-align:right;">Moyenne trimestrielle</td>
        <td colspan="${isJunior ? 1 : 2}" style="padding:3px;text-align:center;font-size:11px;color:#fff;">${fmtSec(quarterlyAverage)}</td>
        <td colspan="${isJunior ? 3 : 4}" style="padding:3px;text-align:center;font-size:9px;color:#fff;">Rang : ${formatRank(data.classRank, feminine)} / ${data.totalStudents}</td>
      </tr>`;

    // ── Récap du 3e trimestre (moyennes T1 + T2 + moyenne annuelle + passage) ──
    //    ⭐ T34 — DÉPLACÉ après le bloc « Résultats de classe » (ordre exigé
    //    par le promoteur : notes → assiduité → résultats de classe →
    //    récapitulatif de l'année → conseil). Marges : margin-top:0 (le bloc
    //    Résultats ci-dessus fournit déjà 8px) + margin-bottom:8px avant le
    //    bloc conseil. ⭐ T34 anti-lignes-manquantes : break-inside:avoid —
    //    le bloc ne doit JAMAIS être coupé entre deux pages d'impression
    //    (fragmentation Chromium = bordures perdues de façon intermittente).
    const recapBlock = data.secRecap ? `
      <div class="blk-avoid" style="margin-top:0;margin-bottom:16px;border:2px solid #000;border-radius:8px;overflow:hidden;">
        <div style="background:#0A2A5E;color:white;font-size:9px;font-weight:bold;text-transform:uppercase;text-align:center;padding:3px;">Récapitulatif de l'année (3e trimestre)</div>
        <table style="width:100%;border-collapse:collapse;font-size:10px;">
          <tr>
            <td style="border-right:1px solid #000;border-bottom:1px solid #000;padding:3px 5px;background:#f1f5f9;font-weight:bold;">Moyenne 1er trimestre :</td>
            <td style="border-right:1px solid #000;border-bottom:1px solid #000;padding:3px 5px;text-align:center;font-weight:bold;">${fmtSec(data.secRecap.period1Average)}</td>
            <td style="border-right:1px solid #000;border-bottom:1px solid #000;padding:3px 5px;background:#f1f5f9;font-weight:bold;">Moyenne 2e trimestre :</td>
            <td style="border-bottom:1px solid #000;padding:3px 5px;text-align:center;font-weight:bold;">${fmtSec(data.secRecap.period2Average)}</td>
          </tr>
          <tr>
            <td style="border-right:1px solid #000;border-bottom:1px solid #000;padding:3px 5px;background:#f1f5f9;font-weight:bold;">Moyenne annuelle :</td>
            <td style="border-right:1px solid #000;border-bottom:1px solid #000;padding:3px 5px;text-align:center;font-weight:bold;color:#0A2A5E;font-size:11px;">${fmtSec(data.secRecap.annualAverage)}</td>
            <td style="border-right:1px solid #000;border-bottom:1px solid #000;padding:3px 5px;background:#f1f5f9;font-weight:bold;">Rang annuel :</td>
            <td style="border-bottom:1px solid #000;padding:3px 5px;text-align:center;font-weight:bold;">${data.secRecap.annualRank ? formatRank(data.secRecap.annualRank, feminine) : '—'}</td>
          </tr>
          <tr>
            <td style="border-right:1px solid #000;padding:3px 5px;background:#f1f5f9;font-weight:bold;">Décision du conseil :</td>
            <td colspan="3" style="padding:3px 5px;text-align:center;font-weight:bold;color:${(data.secRecap.annualAverage ?? 0) >= 10 ? '#059669' : '#dc2626'};">${data.secRecap.decision || '—'}</td>
          </tr>
        </table>
      </div>` : '';

    return `<!DOCTYPE html>
<html lang="fr">
<head>
<meta charset="UTF-8">
<title>Bulletin - ${data.studentName}</title>
<style>
* { margin:0; padding:0; box-sizing:border-box; }
body { font-family:'Times New Roman',Georgia,serif; color:#1a1a1a; font-size:10px; position:relative; }
/* ⭐ Filigrane : logo CENTRÉ et HORIZONTAL (aucune rotation) */
.watermark { position:fixed; top:50%; left:50%; transform:translate(-50%,-50%); opacity:0.08; z-index:0; pointer-events:none; }
.content { position:relative; z-index:1; }
.page { display:block; }
/* ⭐ 2026-11-24 — PAGE UNIQUE A4 : plus AUCUN saut de page explicite — le
   bulletin entier (notes + synthèse + appréciations + signatures) est un
   flux continu sur UNE page A4 portrait (retour promoteur). */
/* ⭐ 2026-09-28 — Aération : 14px entre l'en-tête et le bloc bulletin-title
   pour respirer (exigence promoteur : « il faut qu'il y ait de l'aération
   entre l'en-tête et le bloc bulletin de notes »). */
.header { margin-bottom:28px; padding-bottom:6px; border-bottom:2px solid #0A2A5E; }
.header-table { width:100%; border-collapse:collapse; }
.header-table td { vertical-align:middle; padding:2px 4px; }
.header-left { text-align:center; width:12%; }
.header-center { text-align:center; width:68%; }
.header-right { text-align:center; width:20%; }
.republique { font-size:11px; font-weight:bold; text-transform:uppercase; letter-spacing:0.5px; }
.divider { margin:2px auto; width:50%; }
.divider-line { height:1px; background:#0A2A5E; }
.ministere { font-size:8px; font-weight:bold; text-transform:uppercase; letter-spacing:0.3px; line-height:1.3; }
.school-name { font-size:11px; font-weight:bold; text-transform:uppercase; margin-top:3px; color:#0A2A5E; }
.school-info { font-size:7px; color:#555; margin-top:2px; font-style:italic; }
.bulletin-title { text-align:center; border:2px solid #0A2A5E; border-radius:8px; padding:4px 8px; margin-bottom:12px; font-size:11px; font-weight:bold; text-transform:uppercase; color:#0A2A5E; background:#f1f5f9; }
/* ⭐ T32 — TRAITS CONTINUS : le cadre externe (bordure 2px + coins arrondis)
   passe sur un WRAPPER <div> autour du tableau — le rendu d'impression
   Chromium peint mal border-radius/overflow:hidden posés DIRECTEMENT sur
   <table> (coin supérieur droit non fermé, bord droit fragmenté). La grille
   interne passe en border-collapse:collapse : les bordures adjacentes sont
   fusionnées en une grille unifiée → lignes verticales réellement continues
   (border-collapse:separate peignait chaque cellule séparément → joints
   visibles à chaque jonction de ligne = aspect pointillé). */
table.notes { width:100%; border-collapse:collapse; }
/* ⭐ T34 — EN-TÊTE MIS EN VALEUR : fond navy + texte blanc (comme la ligne
   « Moyenne trimestrielle ») pour que l'en-tête ne se confonde plus avec
   les lignes de matières. Séparateurs internes blancs translucides (visibles
   sur le navy) ; filet inférieur NOIR = séparation nette avec la 1re matière. */
table.notes thead { display:table-header-group; }
table.notes th { background:#0A2A5E; color:#fff; border-right:1px solid rgba(255,255,255,0.35); border-bottom:1px solid #000; padding:4px 3px; font-size:8px; text-transform:uppercase; }
table.notes td { border-right:1px solid #000; border-bottom:1px solid #000; padding:3px 2px; }
table.notes th:last-child, table.notes td:last-child { border-right:none; }
table.notes tbody tr:last-child td { border-bottom:none; }
/* ⭐ T34 — ANTI-LIGNES-MANQUANTES : une ligne de matière ne doit jamais être
   coupée en deux par un saut de page (bordures collapse perdues au point de
   fragmentation selon la hauteur des données → « certaines générations
   seulement ») ; la grande table fragmente ENTRE ses lignes, jamais au milieu. */
table.notes tr { break-inside:avoid; page-break-inside:avoid; }
/* ⭐ T32 — idem infos élève : cadre sur le wrapper .info-wrap, grille interne
   en collapse (le trait coupé au coin supérieur droit disparaît). */
.info-wrap { border:1px solid #000; border-radius:6px; overflow:hidden; margin-bottom:12px; break-inside:avoid; page-break-inside:avoid; }
.info-table { width:100%; border-collapse:collapse; }
.info-table td { border-right:1px solid #000; border-bottom:1px solid #000; padding:3px 5px; font-size:9px; background:#f1f5f9; }
.info-table td:last-child { border-right:none; }
.info-table tr:last-child td { border-bottom:none; }
/* ⭐ 2026-11-23 — pied de page porté par le footerTemplate Chromium (marge
   basse de chaque page physique) — règle .footer retirée. */
/* ⭐ T34 — les blocs de bas de page (assiduité, résultats, récap, conseil,
   QR) ne doivent jamais être fragmentés entre deux pages : Chromium perd
   des bordures de façon intermittente quand un bloc chevauche un saut de
   page (perte dépendante de la hauteur réelle des données). */
.blk-avoid { break-inside:avoid; page-break-inside:avoid; }
</style>
</head>
<body>

${data.schoolLogo ? `<img src="${data.schoolLogo}" class="watermark" style="width:400px;height:400px;object-fit:contain;" alt="" />` : ''}

<div class="content">

  <!-- ═════════════ PAGE 1 ═════════════ -->
  <div class="page">

  <!-- EN-TÊTE OFFICIEL -->
  <div class="header">
    <table class="header-table">
      <tr>
        <td class="header-left"><img src="${beninFlag}" alt="Drapeau" style="width:60px;height:40px;" /></td>
        <td class="header-center">
          <div class="republique">${header.republicLabel}</div>
          <div class="divider"><div class="divider-line"></div></div>
          <div class="ministere">${ministry}</div>
          <div class="divider"><div class="divider-line"></div></div>
          <div class="school-name">${data.schoolName}</div>
          <div class="school-info">${data.schoolSlogan ? `« ${data.schoolSlogan} » · ` : ''}${data.schoolAddress || ''} · Tél: ${data.schoolPhone || ''} · ${data.schoolEmail || ''}</div>
        </td>
        <td class="header-right">${data.schoolLogo ? `<img src="${data.schoolLogo}" style="max-width:70px;max-height:70px;object-fit:contain;" />` : ''}</td>
      </tr>
    </table>
  </div>

  <!-- TITRE BULLETIN -->
  <div class="bulletin-title">Bulletin de notes du ${data.periodName} — ${data.academicYearName}</div>

  <!-- INFOS ÉLÈVE (avec photo, modèle : Photo | Année | Nom | Classe / Effectif | Matricule | Rang) -->
  <!-- ⭐ T32 — cadre arrondi porté par le wrapper .info-wrap (plus de
      border-radius directement sur <table> : trait coupé au coin). -->
  <div class="info-wrap">
  <table class="info-table">
    <tr>
      <td rowspan="2" style="width:55px;text-align:center;vertical-align:middle;border-bottom:none;">
        ${data.studentPhotoUrl
          ? `<img src="${data.studentPhotoUrl}" style="width:45px;height:50px;object-fit:cover;border:1px solid #000;border-radius:2px;" alt="Photo" />`
          : `<div style="width:45px;height:50px;border:1px solid #000;border-radius:2px;display:flex;align-items:center;justify-content:center;font-size:7px;color:#94a3b8;background:#f1f5f9;">Photo</div>`}
      </td>
      <td>Année scolaire : <strong>${data.academicYearName}</strong></td>
      <td>Nom et prénoms : <strong style="text-transform:uppercase;">${data.studentName}</strong></td>
      <td>Classe : <strong>${data.className}</strong></td>
    </tr>
    <tr>
      <td>Effectif : <strong>${data.totalStudents}</strong></td>
      <td>Matricule : <strong>${data.studentMatricule || '—'}</strong></td>
      <td>Rang : <strong>${formatRank(data.classRank, feminine)}</strong></td>
    </tr>
  </table>
  </div>

  <!-- TABLEAU DES NOTES — ⭐ T30 : plus de wrapper navy en doublon.
      ⭐ T32 : le cadre arrondi 2px est porté par ce wrapper div (Chromium
      peint mal border-radius directement sur <table>) et la grille interne
      est en border-collapse:collapse → filets continus.
      ⭐ T34 — l'en-tête est navy/blanc (mis en valeur, comme la ligne
      moyenne) ; la grande table peut fragmenter ENTRE ses lignes vers la
      page 2 (lignes insécables + thead répété). -->
  <div style="border:2px solid #000;border-radius:8px;overflow:hidden;">
    <table class="notes">
      <thead>${tableHeader}</thead>
      <tbody>${subjectRows}${totalRows}</tbody>
    </table>
  </div>

  <!-- ═══ BLOC : Assiduité (total d'heures depuis module Vie Scolaire) ═══ -->
  <!-- ⭐ T34 — ordre exigé (T3) : notes → ASSIDUITÉ → résultats de classe →
      récap année → conseil. ⭐ T34 blk-avoid : jamais coupé entre 2 pages. -->
  <div class="blk-avoid" style="border:2px solid #000;border-radius:8px;overflow:hidden;margin-top:20px;margin-bottom:16px;">
    <div style="background:#fff;color:#0A2A5E;font-size:9px;font-weight:bold;text-transform:uppercase;text-align:center;padding:3px;border-bottom:1px solid #000;">Assiduité</div>
    <table style="width:100%;border-collapse:collapse;font-size:10px;">
      <tr>
        <td style="border-right:1px solid #000;padding:4px 6px;background:#f1f5f9;font-weight:bold;text-align:right;">Total d'heures d'absence/punition :</td>
        <td style="border-right:1px solid #000;padding:4px 6px;text-align:center;font-weight:bold;color:${(data.assiduityHours ?? 0) > 0 ? '#dc2626' : '#059669'};font-size:12px;">
          ${typeof data.assiduityHours === 'number' ? `${data.assiduityHours.toFixed(2)} h` : '0.00 h'}
        </td>
        <td style="border-right:1px solid #000;padding:4px 6px;background:#f1f5f9;font-weight:bold;text-align:right;">Nombre de sanctions :</td>
        <td style="padding:4px 6px;text-align:center;font-weight:bold;color:${(data.sanctionCount ?? 0) > 0 ? '#dc2626' : '#059669'};font-size:12px;">
          ${typeof data.sanctionCount === 'number' ? data.sanctionCount : 0}
        </td>
      </tr>
    </table>
  </div>

  <!-- ═══ BLOC : Résultats de classe ═══ -->
  <div class="blk-avoid" style="border:2px solid #000;border-radius:8px;overflow:hidden;margin-bottom:16px;">
    <div style="background:#fff;color:#0A2A5E;font-size:9px;font-weight:bold;text-transform:uppercase;text-align:center;padding:3px;border-bottom:1px solid #000;">Résultats de classe</div>
    <table style="width:100%;border-collapse:collapse;font-size:10px;">
      <tr>
        <td style="border-right:1px solid #000;border-bottom:1px solid #000;padding:3px 5px;background:#f1f5f9;font-weight:bold;">Moyenne trimestrielle :</td>
        <td style="border-right:1px solid #000;border-bottom:1px solid #000;padding:3px 5px;text-align:center;font-weight:bold;color:#0A2A5E;font-size:12px;">${fmtSec(data.generalAverage)}</td>
        <td style="border-right:1px solid #000;border-bottom:1px solid #000;padding:3px 5px;background:#f1f5f9;font-weight:bold;">Rang :</td>
        <td style="border-bottom:1px solid #000;padding:3px 5px;text-align:center;font-weight:bold;">${formatRank(data.classRank, feminine)} / ${data.totalStudents}</td>
      </tr>
      <tr>
        <td style="border-right:1px solid #000;border-bottom:1px solid #000;padding:3px 5px;background:#f1f5f9;font-weight:bold;">Moyenne de la classe :</td>
        <td style="border-right:1px solid #000;border-bottom:1px solid #000;padding:3px 5px;text-align:center;font-weight:bold;">${fmtSec(data.classAverage)}</td>
        <td style="border-right:1px solid #000;border-bottom:1px solid #000;padding:3px 5px;background:#f1f5f9;font-weight:bold;">Moyenne la plus forte :</td>
        <td style="border-bottom:1px solid #000;padding:3px 5px;text-align:center;font-weight:bold;color:#059669;">${fmtSec(data.highestAverage)}</td>
      </tr>
      <tr>
        <td style="border-right:1px solid #000;padding:3px 5px;background:#f1f5f9;font-weight:bold;">Moyenne la plus faible :</td>
        <td style="border-right:1px solid #000;padding:3px 5px;text-align:center;font-weight:bold;color:#dc2626;">${fmtSec(data.lowestAverage)}</td>
        <td style="border-right:1px solid #000;padding:3px 5px;background:#f1f5f9;font-weight:bold;">Effectif :</td>
        <td style="padding:3px 5px;text-align:center;font-weight:bold;">${data.totalStudents}</td>
      </tr>
    </table>
  </div>

  <!-- ⭐ T34 — RÉCAP DE L'ANNÉE DÉPLACÉ ICI (3e trimestre uniquement) : le
      bloc récapitulatif vient désormais APRÈS « Résultats de classe » et
      AVANT le bloc conseil — ordre exigé par le promoteur : notes → assiduité
      → résultats de classe → récapitulatif de l'année → mention du conseil. -->
  ${recapBlock}

  <!-- ⭐ T34 — GROUPE INSCABLE final : bloc conseil + QR/mention forment le
      DERNIER groupe — s'ils ne tiennent pas en bas de page 1, ils passent
      ENSEMBLE sur la page 2 (jamais une ligne QR orpheline seule). -->
  <div class="blk-avoid">

  <!-- ═══ BLOC UNIFIÉ : Mention du conseil de classe + Appréciation + Signatures (3 colonnes) ═══ -->
  <div class="blk-avoid" style="border:2px solid #000;border-radius:8px;overflow:hidden;margin-bottom:16px;">
    <table style="width:100%;border-collapse:collapse;">
      <tr>
        <!-- COLONNE 1 : Mention du conseil de classe (Distinctions + Sanctions en cases à cocher carrées) -->
        <td style="width:34%;vertical-align:top;border-right:1px solid #000;padding:4px;">
          <div style="font-size:9px;font-weight:bold;color:#0A2A5E;text-transform:uppercase;margin-bottom:4px;text-align:center;">Mention du conseil de classe</div>
          ${(() => {
            const dists = data.allDistinctions || [];
            const distinctions = dists.filter(d => d.type === 'DISTINCTION');
            const sanctions = dists.filter(d => d.type === 'SANCTION');
            const sq = (d: any) => {
              const checked = data.distinctionLabel === d.label;
              return `<span style="display:inline-block;width:9px;height:9px;margin-right:3px;vertical-align:middle;border:1px solid #0A2A5E;${checked ? 'background:#0A2A5E;' : 'background:#fff;'}"></span>`;
            };
            let html = '';
            if (distinctions.length > 0) {
              html += '<div style="font-size:8px;font-weight:bold;color:#0A2A5E;text-transform:uppercase;margin-bottom:2px;">Distinctions</div>';
              for (const d of distinctions) {
                html += `<div style="font-size:8px;margin-bottom:2px;">${sq(d)}${d.label}</div>`;
              }
            }
            if (sanctions.length > 0) {
              html += '<div style="font-size:8px;font-weight:bold;color:#0A2A5E;text-transform:uppercase;margin-top:4px;margin-bottom:2px;">Sanctions</div>';
              for (const d of sanctions) {
                html += `<div style="font-size:8px;margin-bottom:2px;">${sq(d)}${d.label}</div>`;
              }
            }
            if (!html) html = '<div style="font-size:8px;color:#94a3b8;">\u2014</div>';
            return html;
          })()}
        </td>
        <!-- COLONNE 2 : Appréciation du conseil de classe + Nom/Signature professeur principal -->
        <td style="width:33%;vertical-align:top;border-right:1px solid #000;padding:4px;">
          <div style="font-size:9px;font-weight:bold;color:#0A2A5E;text-transform:uppercase;margin-bottom:4px;text-align:center;">Appréciation du conseil de classe</div>
          <div style="font-size:8px;color:#1a1a1a;line-height:1.4;min-height:60px;">
            ${data.councilAppreciation || data.analyseRecommandations || '\u2014'}
          </div>
          <div style="margin-top:8px;text-align:center;">
            <div style="height:35px;">${data.teacherSignature ? `<img src="${data.teacherSignature}" style="max-height:35px;max-width:80px;object-fit:contain;" />` : ''}</div>
            <div style="border-top:1px solid #000;margin-top:3px;padding-top:2px;font-size:8px;font-weight:bold;color:#0A2A5E;">Professeur principal</div>
            ${data.teacherName
              ? `<div style="font-size:7px;color:#1a1a1a;margin-top:1px;font-weight:600;">${data.teacherName}</div>`
              : '<div style="font-size:6px;color:#64748b;margin-top:1px;">Nom / Signature</div>'}
          </div>
        </td>
        <!-- COLONNE 3 : Signature et cachet du chef d'établissement -->
        <td style="width:33%;vertical-align:top;padding:4px;">
          <div style="font-size:9px;font-weight:bold;color:#0A2A5E;text-transform:uppercase;margin-bottom:4px;text-align:center;">Signature et cachet du chef d'établissement</div>
          <div style="text-align:center;margin-top:10px;">
            ${this.renderDirectorSealsZone(data, 40)}
            ${data.directorVisa ? `<div style="font-size:7px;color:#dc2626;font-style:italic;margin-top:2px;">${data.directorVisa}</div>` : ''}
            <div style="border-top:1px solid #000;margin-top:5px;padding-top:2px;font-size:8px;font-weight:bold;color:#0A2A5E;">Le Chef d'Établissement</div>
            ${this.renderDirectorNameLine(data, '7px', 'Nom / Signature / Cachet')}
          </div>
        </td>
      </tr>
    </table>
  </div>

  <!-- QR + MENTION OFFICIELLE -->
  <div class="blk-avoid" style="display:flex;justify-content:space-between;align-items:flex-end;margin-top:16px;">
    <div style="font-size:8px;font-style:italic;font-weight:bold;color:#0A2A5E;">Ce bulletin n'est établi qu'une seule fois,<br/>veuillez le conserver précieusement.</div>
    <div style="text-align:center;">
      <img src="${qrCode}" style="width:40px;height:40px;" alt="QR" />
      <div style="font-size:6px;color:#94a3b8;">Code de vérification</div>
    </div>
  </div>

  </div><!-- /groupe insécable conseil + QR (T34) -->

  <!-- ⭐ 2026-11-23 — pied de page porté par le footerTemplate Chromium
      (marge basse de chaque page physique). -->

  </div><!-- /.page (unique) -->

</div>

</body>
</html>`;
  }

  /**
   * ⭐ SECONDAIRE — « Bulletin d'évaluation » (piste FR) :
   *
   *   Même standard graphique que le bulletin trimestriel CEG (en-tête
   *   officiel, infos élève, tableau à coins arrondis bordure navy) MAIS
   *   pour UN SEUL type d'évaluation à la fois (Interrogation écrite 1,
   *   Devoir surveillé 2, …). Tableau simple :
   *
   *     Discipline | Note /20 | Rang | Appréciation
   *
   *   … pour toutes les matières, puis en bas :
   *     Moyenne de l'évaluation + Rang.
   *   Page 2 : Appréciation du conseil des professeurs + Appréciation du
   *   directeur + signature du DIRECTEUR UNIQUEMENT + mention officielle.
   */
  private buildHtmlSecondaireEval(
    data: BulletinPdfData,
    qrCode: string,
    bulletinId: string,
    // ⭐ Batch 212 — en-tête du pays de l'école (République + drapeau + ministère)
    header: DocumentHeader,
  ): string {
    // ⭐ Batch 212 — ministère de tutelle du PAYS de l'école (palier
    //    secondaire, résolu par le DocumentHeaderService dans generateBulletin)
    const ministry = header.ministry;

    // ⭐ Batch 212 — drapeau du pays de l'école (data-URL du service central)
    const beninFlag = header.flagDataUrl;

    const feminine = data.studentGender === 'FEMALE' || data.studentGender === 'F';

    const fmtSec = (n: number | null | undefined): string =>
      (typeof n === 'number' && !isNaN(n)) ? n.toFixed(2) : '—';

    // ⭐ 2026-11-24 — CATÉGORISATION UNIFIÉE : classifieur partagé du module
    //    (LETTRES → SCIENCES → AUTRES, ordre canonique dans chaque catégorie)
    //    + bandeaux de groupes visibles dans le tableau — d'abord les matières
    //    littéraires, ensuite les matières scientifiques, puis les autres
    //    (exigence promoteur). L'ordre ne dépend pas du payload → identique
    //    pour tous les élèves et cohérent UI ↔ PDF.
    const sortedSubjectsEval = sortSubjectsByCategory(data.subjects);

    // ── Lignes du tableau (une par discipline) ──────────────────────────────
    // ⭐ 2026-09-28 — Colonne « Professeur » ajoutée pour identifier l'enseignant
    //    de chaque matière (résolu côté backend depuis TeacherClassAssignment).
    // ⭐ 2026-11-24 — Groupes catégorisés avec bandeaux (5 colonnes :
    //    Matière | Note | Rang | Appréciation | Professeur).
    const buildEvalSubjectRow = (s: any): string => {
      const noteCell = s.isInapte
        ? '<span style="color:#dc2626;font-size:8px;font-weight:bold;">INAPTE</span>'
        : s.isAbsent
        ? '<span style="color:#dc2626;font-size:8px;font-weight:bold;">ABS</span>'
        : (typeof s.score === 'number'
          ? `<span style="color:${s.score >= 10 ? '#0f172a' : '#dc2626'};font-weight:bold;">${s.score.toFixed(2)}</span>`
          : '<span style="color:#94a3b8;">—</span>');
      const rang = s.subjectPosition ? formatRank(s.subjectPosition, feminine) : '—';
      const teacherCell = s.teacherName
        ? `<span style="font-size:8px;color:#0A2A5E;font-weight:600;font-style:italic;">${s.teacherName}</span>`
        : '<span style="font-size:8px;color:#94a3b8;">—</span>';
      return `<tr>
          <td style="padding:4px 3px;font-size:10px;font-weight:600;">${s.name}</td>
          <td style="padding:4px 3px;text-align:center;font-size:11px;">${noteCell}</td>
          <td style="padding:4px 3px;text-align:center;font-size:10px;font-weight:bold;">${rang}</td>
          <td style="padding:4px 3px;text-align:center;font-size:9px;color:#475569;">${s.appreciation || '—'}</td>
          <td style="padding:4px 3px;text-align:center;font-size:8px;">${teacherCell}</td>
        </tr>`;
    };
    const subjectRows = SUBJECT_CATEGORY_ORDER.map(cat => {
      const group = sortedSubjectsEval.filter(s => classifySubject(s) === cat);
      if (group.length === 0) return '';
      return subjectCategoryHeaderRow(cat, 5) + group.map(buildEvalSubjectRow).join('');
    }).join('');

    return `<!DOCTYPE html>
<html lang="fr">
<head>
<meta charset="UTF-8">
<title>Bulletin d'évaluation - ${data.studentName}</title>
<style>
* { margin:0; padding:0; box-sizing:border-box; }
body { font-family:'Times New Roman',Georgia,serif; color:#1a1a1a; font-size:10px; position:relative; }
/* ⭐ Filigrane : logo CENTRÉ et HORIZONTAL (aucune rotation) */
.watermark { position:fixed; top:50%; left:50%; transform:translate(-50%,-50%); opacity:0.08; z-index:0; pointer-events:none; }
.content { position:relative; z-index:1; }
.page { display:block; }
/* ⭐ 2026-11-24 — PAGE UNIQUE A4 : plus AUCUN saut de page explicite — le
   bulletin entier (notes + synthèse + appréciations + signatures) est un
   flux continu sur UNE page A4 portrait (retour promoteur). */
/* ⭐ 2026-09-28 — Aération : 14px entre l'en-tête et le bloc bulletin-title. */
.header { margin-bottom:28px; padding-bottom:6px; border-bottom:2px solid #0A2A5E; }
.header-table { width:100%; border-collapse:collapse; }
.header-table td { vertical-align:middle; padding:2px 4px; }
.header-left { text-align:center; width:12%; }
.header-center { text-align:center; width:68%; }
.header-right { text-align:center; width:20%; }
.republique { font-size:11px; font-weight:bold; text-transform:uppercase; letter-spacing:0.5px; }
.divider { margin:2px auto; width:50%; }
.divider-line { height:1px; background:#0A2A5E; }
.ministere { font-size:8px; font-weight:bold; text-transform:uppercase; letter-spacing:0.3px; line-height:1.3; }
.school-name { font-size:11px; font-weight:bold; text-transform:uppercase; margin-top:3px; color:#0A2A5E; }
.school-info { font-size:7px; color:#555; margin-top:2px; font-style:italic; }
.bulletin-title { text-align:center; border:2px solid #0A2A5E; border-radius:8px; padding:4px 8px; margin-bottom:12px; font-size:11px; font-weight:bold; text-transform:uppercase; color:#0A2A5E; background:#f1f5f9; }
/* ⭐ T32 — TRAITS CONTINUS (même correctif que le trimestriel) : cadre
   externe sur un WRAPPER <div>, grille interne en border-collapse:collapse. */
table.notes { width:100%; border-collapse:collapse; }
/* ⭐ T34 — EN-TÊTE MIS EN VALEUR : fond navy + texte blanc (comme la ligne
   « Moyenne de l'évaluation ») pour ne pas confondre l'en-tête avec les
   matières. Séparateurs internes blancs translucides, filet inférieur noir. */
table.notes thead { display:table-header-group; }
table.notes th { background:#0A2A5E; color:#fff; border-right:1px solid rgba(255,255,255,0.35); border-bottom:1px solid #000; padding:5px 3px; font-size:8px; text-transform:uppercase; }
table.notes td { border-right:1px solid #000; border-bottom:1px solid #000; padding:4px 3px; }
table.notes th:last-child, table.notes td:last-child { border-right:none; }
table.notes tbody tr:last-child td { border-bottom:none; }
/* ⭐ T34 — ANTI-LIGNES-MANQUANTES : une ligne ne doit jamais être coupée en
   deux par un saut de page (bordures collapse perdues au point de
   fragmentation) ; la table fragmente ENTRE ses lignes, jamais au milieu. */
table.notes tr { break-inside:avoid; page-break-inside:avoid; }
/* ⭐ T32 — idem infos élève : cadre sur le wrapper .info-wrap. */
.info-wrap { border:1px solid #000; border-radius:6px; overflow:hidden; margin-bottom:12px; break-inside:avoid; page-break-inside:avoid; }
.info-table { width:100%; border-collapse:collapse; }
.info-table td { border-right:1px solid #000; border-bottom:1px solid #000; padding:3px 5px; font-size:9px; background:#f1f5f9; }
.info-table td:last-child { border-right:none; }
.info-table tr:last-child td { border-bottom:none; }
/* ⭐ T34 — les blocs de bas de page ne doivent jamais être fragmentés entre
   deux pages (Chromium perd des bordures de façon intermittente quand un
   bloc chevauche un saut de page). */
.blk-avoid { break-inside:avoid; page-break-inside:avoid; }
/* ⭐ 2026-11-23 — pied de page porté par le footerTemplate Chromium (marge
   basse de chaque page physique) — règle .footer retirée. */
</style>
</head>
<body>

${data.schoolLogo ? `<img src="${data.schoolLogo}" class="watermark" style="width:400px;height:400px;object-fit:contain;" alt="" />` : ''}

<div class="content">

  <!-- ═════════════ PAGE 1 ═════════════ -->
  <div class="page">

  <!-- EN-TÊTE OFFICIEL -->
  <div class="header">
    <table class="header-table">
      <tr>
        <td class="header-left"><img src="${beninFlag}" alt="Drapeau" style="width:60px;height:40px;" /></td>
        <td class="header-center">
          <div class="republique">${header.republicLabel}</div>
          <div class="divider"><div class="divider-line"></div></div>
          <div class="ministere">${ministry}</div>
          <div class="divider"><div class="divider-line"></div></div>
          <div class="school-name">${data.schoolName}</div>
          <div class="school-info">${data.schoolSlogan ? `« ${data.schoolSlogan} » · ` : ''}${data.schoolAddress || ''} · Tél: ${data.schoolPhone || ''} · ${data.schoolEmail || ''}</div>
        </td>
        <td class="header-right">${data.schoolLogo ? `<img src="${data.schoolLogo}" style="max-width:70px;max-height:70px;object-fit:contain;" />` : ''}</td>
      </tr>
    </table>
  </div>

  <!-- TITRE BULLETIN D'ÉVALUATION
      ⭐ 2026-11-24 — evaluationTypeName est désormais le libellé ENRICHI
      (nom complet + mois de la date programmée) — plus de code brut. -->
  <div class="bulletin-title">Bulletin ${data.evaluationTypeName ? deOrD(data.evaluationTypeName) : 'd\u2019évaluation'} — ${data.periodName}</div>

  <!-- INFOS ÉLÈVE (Année | Trimestre | Évaluation / Nom | Effectif·Matricule | Rang) -->
  <!-- ⭐ T32 — cadre arrondi porté par le wrapper .info-wrap. -->
  <div class="info-wrap">
  <table class="info-table">
    <tr>
      <td>Année scolaire : <strong>${data.academicYearName}</strong></td>
      <td>Trimestre : <strong>${data.periodName}</strong></td>
      <td>Classe : <strong>${data.className || '—'}</strong></td>
    </tr>
    <tr>
      <td>Nom et prénoms : <strong style="text-transform:uppercase;">${data.studentName}</strong></td>
      <td>Effectif : <strong>${data.totalStudents}</strong> · Matricule : <strong>${data.studentMatricule || '—'}</strong></td>
      <td>Rang : <strong>${formatRank(data.classRank, feminine)}</strong></td>
    </tr>
  </table>
  </div>

  <!-- TABLEAU DES NOTES : Discipline | Note /20 | Rang | Appréciation | Professeur
      ⭐ T32 — cadre arrondi 2px sur le wrapper div + grille interne collapse. -->
  <div style="border:2px solid #000;border-radius:8px;overflow:hidden;">
    <table class="notes">
      <thead>
        <tr>
          <th style="padding:5px 4px;font-size:9px;text-transform:uppercase;text-align:left;">Discipline</th>
          <th style="padding:5px 4px;font-size:9px;text-transform:uppercase;">Note /20</th>
          <th style="padding:5px 4px;font-size:9px;text-transform:uppercase;">Rang</th>
          <th style="padding:5px 4px;font-size:9px;text-transform:uppercase;">Appréciation</th>
          <th style="padding:5px 4px;font-size:8px;text-transform:uppercase;">Professeur</th>
        </tr>
      </thead>
      <tbody>${subjectRows}
        <tr style="background:#0A2A5E;color:#fff;font-weight:bold;">
          <td colspan="2" style="padding:4px;font-size:9px;text-transform:uppercase;text-align:right;">Moyenne de l'évaluation</td>
          <td style="padding:4px;text-align:center;font-size:11px;color:#fff;">${fmtSec(data.generalAverage)}</td>
          <td colspan="2" style="padding:4px;text-align:center;font-size:9px;color:#fff;">Rang : ${formatRank(data.classRank, feminine)} / ${data.totalStudents}</td>
        </tr>
      </tbody>
    </table>
  </div>

  <!-- ═══ BLOC : Assiduité (total d'heures depuis module Vie Scolaire) ═══ -->
  <div class="blk-avoid" style="border:2px solid #000;border-radius:8px;overflow:hidden;margin-top:20px;margin-bottom:16px;">
    <div style="background:#fff;color:#0A2A5E;font-size:9px;font-weight:bold;text-transform:uppercase;text-align:center;padding:3px;border-bottom:1px solid #000;">Assiduité</div>
    <table style="width:100%;border-collapse:collapse;font-size:10px;">
      <tr>
        <td style="border-right:1px solid #000;padding:4px 6px;background:#f1f5f9;font-weight:bold;text-align:right;">Total d'heures d'absence/punition :</td>
        <td style="border-right:1px solid #000;padding:4px 6px;text-align:center;font-weight:bold;color:${(data.assiduityHours ?? 0) > 0 ? '#dc2626' : '#059669'};font-size:12px;">
          ${typeof data.assiduityHours === 'number' ? `${data.assiduityHours.toFixed(2)} h` : '0.00 h'}
        </td>
        <td style="border-right:1px solid #000;padding:4px 6px;background:#f1f5f9;font-weight:bold;text-align:right;">Nombre de sanctions :</td>
        <td style="padding:4px 6px;text-align:center;font-weight:bold;color:${(data.sanctionCount ?? 0) > 0 ? '#dc2626' : '#059669'};font-size:12px;">
          ${typeof data.sanctionCount === 'number' ? data.sanctionCount : 0}
        </td>
      </tr>
    </table>
  </div>

  <!-- ═══ BLOC : Résultats de classe ═══ -->
  <div class="blk-avoid" style="border:2px solid #000;border-radius:8px;overflow:hidden;margin-bottom:16px;">
    <div style="background:#fff;color:#0A2A5E;font-size:9px;font-weight:bold;text-transform:uppercase;text-align:center;padding:3px;border-bottom:1px solid #000;">Résultats de classe</div>
    <table style="width:100%;border-collapse:collapse;font-size:10px;">
      <tr>
        <td style="border-right:1px solid #000;border-bottom:1px solid #000;padding:3px 5px;background:#f1f5f9;font-weight:bold;">Moyenne de l'évaluation :</td>
        <td style="border-right:1px solid #000;border-bottom:1px solid #000;padding:3px 5px;text-align:center;font-weight:bold;color:#0A2A5E;font-size:12px;">${fmtSec(data.generalAverage)}</td>
        <td style="border-right:1px solid #000;border-bottom:1px solid #000;padding:3px 5px;background:#f1f5f9;font-weight:bold;">Rang :</td>
        <td style="border-bottom:1px solid #000;padding:3px 5px;text-align:center;font-weight:bold;">${formatRank(data.classRank, feminine)} / ${data.totalStudents}</td>
      </tr>
      <tr>
        <td style="border-right:1px solid #000;border-bottom:1px solid #000;padding:3px 5px;background:#f1f5f9;font-weight:bold;">Moyenne de la classe :</td>
        <td style="border-right:1px solid #000;border-bottom:1px solid #000;padding:3px 5px;text-align:center;font-weight:bold;">${fmtSec(data.classAverage)}</td>
        <td style="border-right:1px solid #000;border-bottom:1px solid #000;padding:3px 5px;background:#f1f5f9;font-weight:bold;">Moyenne la plus forte :</td>
        <td style="border-bottom:1px solid #000;padding:3px 5px;text-align:center;font-weight:bold;color:#059669;">${fmtSec(data.highestAverage)}</td>
      </tr>
      <tr>
        <td style="border-right:1px solid #000;padding:3px 5px;background:#f1f5f9;font-weight:bold;">Moyenne la plus faible :</td>
        <td style="border-right:1px solid #000;padding:3px 5px;text-align:center;font-weight:bold;color:#dc2626;">${fmtSec(data.lowestAverage)}</td>
        <td style="border-right:1px solid #000;padding:3px 5px;background:#f1f5f9;font-weight:bold;">Effectif :</td>
        <td style="padding:3px 5px;text-align:center;font-weight:bold;">${data.totalStudents}</td>
      </tr>
    </table>
  </div>

  <!-- ⭐ T34 — GROUPE INSCABLE final : bloc conseil + QR/mention forment le
      DERNIER groupe — s'ils ne tiennent pas en bas de page 1, ils passent
      ENSEMBLE sur la page 2 (jamais une ligne QR orpheline seule). -->
  <div class="blk-avoid">

  <!-- ═══ BLOC UNIFIÉ : Mention du conseil de classe + Appréciation + Signatures (3 colonnes) ═══ -->
  <!-- ⭐ T34 — groupe insécable conseil + QR (cf. div englobant). -->
  <div class="blk-avoid" style="border:2px solid #000;border-radius:8px;overflow:hidden;margin-bottom:16px;">
    <table style="width:100%;border-collapse:collapse;">
      <tr>
        <td style="width:34%;vertical-align:top;border-right:1px solid #000;padding:4px;">
          <div style="font-size:9px;font-weight:bold;color:#0A2A5E;text-transform:uppercase;margin-bottom:4px;text-align:center;">Mention du conseil de classe</div>
          ${(() => {
            const dists = data.allDistinctions || [];
            const distinctions = dists.filter(d => d.type === 'DISTINCTION');
            const sanctions = dists.filter(d => d.type === 'SANCTION');
            const sq = (d: any) => {
              const checked = data.distinctionLabel === d.label;
              return `<span style="display:inline-block;width:9px;height:9px;margin-right:3px;vertical-align:middle;border:1px solid #0A2A5E;${checked ? 'background:#0A2A5E;' : 'background:#fff;'}"></span>`;
            };
            let html = '';
            if (distinctions.length > 0) {
              html += '<div style="font-size:8px;font-weight:bold;color:#0A2A5E;text-transform:uppercase;margin-bottom:2px;">Distinctions</div>';
              for (const d of distinctions) {
                html += `<div style="font-size:8px;margin-bottom:2px;">${sq(d)}${d.label}</div>`;
              }
            }
            if (sanctions.length > 0) {
              html += '<div style="font-size:8px;font-weight:bold;color:#0A2A5E;text-transform:uppercase;margin-top:4px;margin-bottom:2px;">Sanctions</div>';
              for (const d of sanctions) {
                html += `<div style="font-size:8px;margin-bottom:2px;">${sq(d)}${d.label}</div>`;
              }
            }
            if (!html) html = '<div style="font-size:8px;color:#94a3b8;">\u2014</div>';
            return html;
          })()}
        </td>
        <td style="width:33%;vertical-align:top;border-right:1px solid #000;padding:4px;">
          <div style="font-size:9px;font-weight:bold;color:#0A2A5E;text-transform:uppercase;margin-bottom:4px;text-align:center;">Appréciation du conseil de classe</div>
          <div style="font-size:8px;color:#1a1a1a;line-height:1.4;min-height:60px;">
            ${data.councilAppreciation || data.analyseRecommandations || '\u2014'}
          </div>
          <div style="margin-top:8px;text-align:center;">
            <div style="height:35px;">${data.teacherSignature ? `<img src="${data.teacherSignature}" style="max-height:35px;max-width:80px;object-fit:contain;" />` : ''}</div>
            <div style="border-top:1px solid #000;margin-top:3px;padding-top:2px;font-size:8px;font-weight:bold;color:#0A2A5E;">Professeur principal</div>
            ${data.teacherName
              ? `<div style="font-size:7px;color:#1a1a1a;margin-top:1px;font-weight:600;">${data.teacherName}</div>`
              : '<div style="font-size:6px;color:#64748b;margin-top:1px;">Nom / Signature</div>'}
          </div>
        </td>
        <td style="width:33%;vertical-align:top;padding:4px;">
          <div style="font-size:9px;font-weight:bold;color:#0A2A5E;text-transform:uppercase;margin-bottom:4px;text-align:center;">Signature et cachet du chef d'établissement</div>
          <div style="text-align:center;margin-top:10px;">
            ${this.renderDirectorSealsZone(data, 40)}
            ${data.directorVisa ? `<div style="font-size:7px;color:#dc2626;font-style:italic;margin-top:2px;">${data.directorVisa}</div>` : ''}
            <div style="border-top:1px solid #000;margin-top:5px;padding-top:2px;font-size:8px;font-weight:bold;color:#0A2A5E;">Le Chef d'Établissement</div>
            ${this.renderDirectorNameLine(data, '7px', 'Nom / Signature / Cachet')}
          </div>
        </td>
      </tr>
    </table>
  </div>

  <!-- QR + MENTION OFFICIELLE -->
  <div class="blk-avoid" style="display:flex;justify-content:space-between;align-items:flex-end;margin-top:16px;">
    <div style="font-size:8px;font-style:italic;font-weight:bold;color:#0A2A5E;">Ce bulletin n'est établi qu'une seule fois,<br/>veuillez le conserver précieusement.</div>
    <div style="text-align:center;">
      <img src="${qrCode}" style="width:40px;height:40px;" alt="QR" />
      <div style="font-size:6px;color:#94a3b8;">Code de vérification</div>
    </div>
  </div>

  </div><!-- /groupe insécable conseil + QR (T34) -->

  <!-- ⭐ 2026-11-23 — pied de page porté par le footerTemplate Chromium
      (marge basse de chaque page physique). -->

  </div><!-- /.page (unique) -->

</div>

</body>
</html>`;
  }

  /**
   * ⭐ FIX 2026-09-16 — Formatage défensif des moyennes : accepte number,
   * string numérique, null OU undefined (l'ancien `x !== null ? x.toFixed(2)`
   * explosait sur undefined / string → 500 sur tout le bulletin primaire).
   */
  private fmt2(n: any): string {
    const v = typeof n === 'number' ? n : Number(n);
    return Number.isFinite(v) ? v.toFixed(2) : '—';
  }

  /**
   * ⭐ Calcule le symbole mérité (emoji) en fonction de l'appréciation ou de la moyenne.
   * Maternelle : TS → 😄, S → 😊, PS → 😞
   * Primaire/Secondaire : >=16 → 🏆, >=14 → 😄, >=12 → 😊, >=10 → 😐, <10 → 😞
   */
  private computeSymboleMerite(data: BulletinPdfData): string {
    if (data.isMaternelle) {
      const app = (data.appreciationGlobale || '').toLowerCase();
      if (app.includes('très')) return '😄 Très Satisfaisant';
      if (app.includes('peu')) return '😞 Peu Satisfaisant';
      if (app.includes('satisfaisant')) return '😊 Satisfaisant';
      return '—';
    }
    if (data.generalAverage === null) return '—';
    const avg = data.generalAverage;
    if (avg >= 16) return '🏆 Excellent';
    if (avg >= 14) return '😄 Très Bien';
    if (avg >= 12) return '😊 Assez Bien';
    if (avg >= 10) return '😐 Passable';
    return '😞 Insuffisant';
  }

  // ╔══════════════════════════════════════════════════════════════════════════╗
  // ║  BULLETIN ANGLOPHONE — Layout A5 portrait (2 pages)                       ║
  // ║                                                                          ║
  // ║  Page 1:                                                                 ║
  // ║    - Header officiel (Republic of Benin + flag + ministry + school)      ║
  // ║    - Term ending + pupil info (name, age, class, position, adm. num,     ║
  // ║      session, pupil's average)                                           ║
  // ║    - Grades table: Subject | First CA (/20) | Second CA (/20) |          ║
  // ║      Exam (/60) | Total (/100)                                           ║
  // ║                                                                          ║
  // ║  Page 2:                                                                 ║
  // ║    - Mark obtainable (100 × nb subjects) / Mark obtained                ║
  // ║    - No in class (rank)                                                  ║
  // ║    - Class teacher's comments (based on average + next term date)       ║
  // ║    - Affective assessment (A/B/C checkboxes per skill)                  ║
  // ║    - Psychomotor skills (A/B/C checkboxes per skill)                    ║
  // ║    - Director's comments + signature                                    ║
  // ╚══════════════════════════════════════════════════════════════════════════╝
  /**
   * ============================================================================
   * ⭐ V10h — BULLETIN ANGLOPHONE — MODÈLE « REPORT BOOK » (2 pages A4)
   * ============================================================================
   *
   * Page 1 (exactement comme le Report Book fourni) :
   *   TERM ENDING / NAME OF PUPIL / AGE + CLASS / POSITION + ADMISSION N° /
   *   SESSION / PUPIL'S AVERAGE, puis le tableau :
   *   SUBJECTS | 1st CA /20 | 2nd CA /20 | Exam /60 | Total /100 |
   *   Highest in class | Lowest in class | Position | Grade | Remark
   *
   * Page 2 :
   *   Mark obtainable / Mark obtained / No in class · Teacher's Appreciation +
   *   Class Teacher's Comments (grille /100) · Next term begins ·
   *   Affective Assessment: Psychomotor Skills (2 colonnes A–E) ·
   *   Headmaster(mistress)'s Comment (grille) · 3 signatures.
   */
  private buildHtmlAnglophone(
    data: BulletinPdfData,
    qrCode: string,
    _bulletinId: string,
    // ⭐ Batch 212 — en-tête du pays de l'école (République + drapeau + ministère)
    header: DocumentHeader,
  ): string {
    // ⭐ Batch 212 — ministère de tutelle du PAYS de l'école, palier selon le
    //    cycle (isSecondary/isSecondaryEval/isSecondaryLevel → SECONDARY).
    //    Les noms officiels des ministères des 7 pays couverts sont en
    //    français et font foi, y compris sur les bulletins anglophones.
    const ministry = header.ministry;

    // ⭐ Batch 212 — drapeau du pays de l'école (data-URL du service central)
    const beninFlag = header.flagDataUrl;

    // ⭐ 2026-11-24 — Mois enrichis des 3 composantes (exige promoteur : le
    //    mois est dérivé de la date programmée) — affichés sous les libellés
    //    1st CA / 2nd CA / Exam du tableau des notes.
    const enLabels = data.evalColumnLabels || {};
    const enMonth = (label?: string): string => {
      const parts = splitEnrichedLabelPdf(label);
      return parts.month
        ? `<br/><span style="font-size:6px;font-weight:600;">${parts.month}</span>`
        : '';
    };
    const fcaMonthHtml = enMonth(enLabels.fca);
    const scaMonthHtml = enMonth(enLabels.sca);
    const examMonthHtml = enMonth(enLabels.exam);

    // ─── Derived values ──────────────────────────────────────────────────────
    // ⭐ 2026-11-24 — CATÉGORISATION UNIFIÉE : classifieur partagé du module —
    //    LETTRES → SCIENCES → AUTRES avec ordre canonique. Les marqueurs FR
    //    locaux ne couvraient AUCUN libellé anglais (English Language, Basic
    //    Science, Social Studies…) : tout tombait en AUTRES. Le classifieur
    //    partagé couvre les deux pistes. Pas de bandeau ici : le Report Book
    //    EN suit la présentation nigériane (liste simple) et le budget page
    //    unique est serré (voir test-bulletin-a4-une-page.ts).
    const sortedSubjectsEn = sortSubjectsByCategory(data.subjects);
    const subjects = sortedSubjectsEn;
    const nbSubjects = subjects.length;
    const subjectTotals100 = subjects.map(s => {
      const fca = Number(s.firstCA ?? 0);
      const sca = Number(s.secondCA ?? 0);
      const ex = Number(s.exam ?? 0);
      // ⭐ V10g — 20 + 20 + 60 = 100 : le total brut EST sur /100
      return fca + sca + ex;
    });
    const markObtained = subjectTotals100.reduce((a, b) => a + b, 0);
    // ⭐ 2026-12-29 — Élève INAPTE au sport : son EPS est exclue du bilan EN
    // (Mark Obtainable / moyenne = matières comptées uniquement). Les absents
    // conservent le comportement historique (total 0 compté).
    const inapteCount = subjects.filter((s: any) => s.isInapte).length;
    const markObtainable = 100 * (nbSubjects - inapteCount);
    const pupilAverage = (nbSubjects - inapteCount) > 0 ? markObtained / (nbSubjects - inapteCount) : 0;

    // Pupil info
    const admissionNo = data.admissionNumber || data.studentMatricule || '—';
    const session = data.sessionYear || data.academicYearName || '—';
    const termEnding = data.termEndingDate || '—';
    const nextTermStart = data.nextTermStartDate || '—';
    const ageStr = data.studentAge !== null && data.studentAge !== undefined
      ? String(data.studentAge) : '—';
    const positionStr = data.classRank ? this.enOrdinal(data.classRank) : '—';
    const noInClass = data.totalStudents || '—';

    // ⭐ 2026-10-05 — TRADUCTION DU PERIOD NAME pour la piste anglophone :
    //    Le frontend envoie `periodName` directement depuis la table
    //    academic_periods (en français — « Premier trimestre », « Deuxième
    //    trimestre », « Troisième trimestre »). Pour le bulletin EN, on
    //    traduit en anglais (First Term / Second Term / Third Term). On
    //    accepte aussi les variantes « Trimestre 1 » / « Trimestre 2 » /
    //    « Trimestre 3 » et le français abrégé « T1 » / « T2 » / « T3 ».
    const translateTermName = (raw: string): string => {
      if (!raw) return '—';
      const n = String(raw).toLowerCase().trim();
      const t1 = /(^|\s)1(er|ière|st)?(\s|$)/.test(n) || n.includes('premier') || n.includes('trimestre 1') || n.includes('t1') || n.includes('first');
      const t2 = /(^|\s)2(ème|e|nd)?(\s|$)/.test(n) || n.includes('deuxieme') || n.includes('deuxième') || n.includes('trimestre 2') || n.includes('t2') || n.includes('second');
      const t3 = /(^|\s)3(ème|e|rd)?(\s|$)/.test(n) || n.includes('troisieme') || n.includes('troisième') || n.includes('trimestre 3') || n.includes('t3') || n.includes('third');
      if (t1) return 'First Term';
      if (t2) return 'Second Term';
      if (t3) return 'Third Term';
      return raw;
    };
    const periodNameEn = (data.scopeLang === 'EN')
      ? translateTermName(data.periodName || '')
      : (data.periodName || '—');

    // ─── Grille /100 (tier courant de l'élève) ───────────────────────────────
    const tier = this.enTierFor(pupilAverage);

    // ─── Class teacher's comment (2 parties : appreciation + comments) ───────
    //     enTeacherComment = "appreciation\ncomments" (sauvegardé par le front)
    let teacherAppreciation = tier.teacherAppreciation;
    let teacherComments = tier.teacherComments.join('\n');
    if (data.enTeacherComment && data.enTeacherComment.trim().length > 0) {
      const lines = String(data.enTeacherComment).split('\n');
      teacherAppreciation = lines[0] || tier.teacherAppreciation;
      teacherComments = lines.slice(1).join('\n').trim() || tier.teacherComments.join('\n');
    }

    // ─── Headmaster's comment (grille /100) ──────────────────────────────────
    const directorComment = data.enDirectorComment && data.enDirectorComment.trim().length > 0
      ? data.enDirectorComment
      : tier.principalComment;

    // ─── Affective + Psychomotor maps (JSON utilisateur ou auto) ─────────────
    let affectiveMap: Record<string, string> = {};
    try {
      if (data.enAffectiveAssessment) affectiveMap = JSON.parse(data.enAffectiveAssessment);
    } catch { affectiveMap = {}; }
    if (Object.keys(affectiveMap).length === 0) affectiveMap = this.autoFillAffective(pupilAverage);
    let psychomotorMap: Record<string, string> = {};
    try {
      if (data.enPsychomotorAssessment) psychomotorMap = JSON.parse(data.enPsychomotorAssessment);
    } catch { psychomotorMap = {}; }
    if (Object.keys(psychomotorMap).length === 0) psychomotorMap = this.autoFillPsychomotor(pupilAverage);

    // ─── Subject rows — 10 colonnes (Report Book) ────────────────────────────
    const subjectRows = subjects.map((s, i) => {
      const total100 = subjectTotals100[i];
      const hasScore = s.firstCA !== null && s.firstCA !== undefined
        || s.secondCA !== null && s.secondCA !== undefined
        || s.exam !== null && s.exam !== undefined;
      // ⭐ 2026-12-29 — Élève INAPTE au sport : cellule « INAPTE » rouge
      const inapteBadge = '<span style="color:#dc2626;font-size:7px;font-weight:bold;">INAPTE</span>';
      const fcaStr = s.firstCA === null || s.firstCA === undefined || s.isAbsent
        ? '<span style="color:#94a3b8;">—</span>' : String(s.firstCA);
      const scaStr = s.secondCA === null || s.secondCA === undefined || s.isAbsent
        ? '<span style="color:#94a3b8;">—</span>' : String(s.secondCA);
      const examStr = s.exam === null || s.exam === undefined || s.isAbsent
        ? '<span style="color:#94a3b8;">—</span>' : String(s.exam);
      const totalStr = s.isInapte
        ? inapteBadge
        : s.isAbsent
        ? '<span style="color:red;font-size:7px;font-weight:bold;">ABS</span>'
        : hasScore ? `<strong style="color:#0A2A5E;">${total100.toFixed(1)}</strong>`
          : '<span style="color:#94a3b8;">—</span>';
      const highestStr = s.highestInClass !== null && s.highestInClass !== undefined
        ? s.highestInClass.toFixed(1) : '—';
      const lowestStr = s.lowestInClass !== null && s.lowestInClass !== undefined
        ? s.lowestInClass.toFixed(1) : '—';
      const posStr = s.subjectPosition ? this.enOrdinal(s.subjectPosition) : '—';
      const gradeStr = s.isInapte ? '—' : (s.grade || this.enGradeFor(total100));
      const remarkStr = s.isInapte
        ? '<span style="color:#dc2626;font-weight:bold;">INAPTE</span>'
        : (s.remark || (this.enTierFor(total100)?.label ?? '—'));
      return `<tr>
        <td style="padding:4px 5px;font-size:9px;text-align:left;">${s.name}</td>
        <td style="padding:4px;text-align:center;font-size:9px;">${fcaStr}</td>
        <td style="padding:4px;text-align:center;font-size:9px;">${scaStr}</td>
        <td style="padding:4px;text-align:center;font-size:9px;">${examStr}</td>
        <td style="padding:4px;text-align:center;font-size:10px;font-weight:600;background:#f8fafc;">${totalStr}</td>
        <td style="padding:4px;text-align:center;font-size:9px;color:#475569;">${highestStr}</td>
        <td style="padding:4px;text-align:center;font-size:9px;color:#475569;">${lowestStr}</td>
        <td style="padding:4px;text-align:center;font-size:9px;font-weight:600;">${posStr}</td>
        <td style="padding:4px;text-align:center;font-size:9px;font-weight:bold;color:#0A2A5E;">${gradeStr}</td>
        <td style="padding:4px;text-align:center;font-size:8px;color:#475569;">${remarkStr}</td>
      </tr>`;
    }).join('');

    // ─── Affective / Psychomotor — 2 colonnes A–E (Report Book) ──────────────
    const affectiveCategories = [
      'Co-operativeness', 'Punctuality', 'Curiosity', 'Politeness', 'Honesty',
      'Att. School', 'Writ. Express.', 'Oral Express.', 'Health Info',
    ];
    const psychomotorCategories = [
      'Handwriting', 'Games', 'Musical Skills', 'Handling of tool', 'Drawing &amp; Painting',
    ];
    // ⭐ 2026-10-05 — CHECKBOXES : les cases non cochées sont laissées
    //    COMPLÈTEMENT VIDES (&nbsp;) au lieu d'afficher le glyphe ☐ (U+2610)
    //    qui se rend comme un rectangle vertical selon les polices de
    //    Puppeteer. Seules les cases effectivement cochées (☑ U+2611) sont
    //    visibles — conforme au modèle Report Book officiel.
    const levelCell = (val: string, lvl: string): string =>
      val === lvl ? '<strong style="color:#0A2A5E;font-size:11px;line-height:1;">&#9745;</strong>' : '&nbsp;';
    const skillRow = (categories: string[], map: Record<string, string>): string =>
      categories.map(cat => {
        const val = map[cat] || '';
        return `<tr>
          <td style="padding:1px 5px;font-size:8px;text-align:left;border-right:1px solid #000;border-bottom:1px solid #000;">${cat}</td>
          <td style="padding:1px;text-align:center;font-size:8px;border-right:1px solid #000;border-bottom:1px solid #000;">${levelCell(val, 'A')}</td>
          <td style="padding:1px;text-align:center;font-size:8px;border-right:1px solid #000;border-bottom:1px solid #000;">${levelCell(val, 'B')}</td>
          <td style="padding:1px;text-align:center;font-size:8px;border-right:1px solid #000;border-bottom:1px solid #000;">${levelCell(val, 'C')}</td>
          <td style="padding:1px;text-align:center;font-size:8px;border-right:1px solid #000;border-bottom:1px solid #000;">${levelCell(val, 'D')}</td>
          <td style="padding:1px;text-align:center;font-size:8px;border-bottom:1px solid #000;">${levelCell(val, 'E')}</td>
        </tr>`;
      }).join('');
    const affectiveRows = skillRow(affectiveCategories, affectiveMap);
    const psychomotorRows = skillRow(psychomotorCategories, psychomotorMap);
    const gridHeader = `<tr style="background:#0A2A5E;color:#fff;">
      <th style="padding:3px 5px;font-size:8px;text-align:left;text-transform:uppercase;border-right:1px solid rgba(255,255,255,0.35);border-bottom:1px solid #000;">Category</th>
      <th style="padding:3px;font-size:8px;width:7%;border-right:1px solid rgba(255,255,255,0.35);border-bottom:1px solid #000;">A</th>
      <th style="padding:3px;font-size:8px;width:7%;border-right:1px solid rgba(255,255,255,0.35);border-bottom:1px solid #000;">B</th>
      <th style="padding:3px;font-size:8px;width:7%;border-right:1px solid rgba(255,255,255,0.35);border-bottom:1px solid #000;">C</th>
      <th style="padding:3px;font-size:8px;width:7%;border-right:1px solid rgba(255,255,255,0.35);border-bottom:1px solid #000;">D</th>
      <th style="padding:3px;font-size:8px;width:7%;border-bottom:1px solid #000;">E</th>
    </tr>`;

    // ─── Teacher's comments — lignes multiples (une par ligne de la grille) ──
    const teacherCommentLines = teacherComments
      .split('\n').filter(l => l.trim().length > 0)
      .map(l => `<div style="font-size:9px;color:#1a1a1a;line-height:1.6;">&#8226; ${l.trim()}</div>`).join('');

    // ─── PAGE 1 ──────────────────────────────────────────────────────────────
    // ⭐ 2026-10-05 — UNIFICATION DU DESIGN AVEC LA PISTE FRANCOPHONE :
    //    .page (flex column, footer pushed via margin-top:auto), .info-wrap
    //    (border:1px solid #000, border-radius:6px, overflow:hidden) pour
    //    le cadre élève, .bulletin-title encadré navy sur fond gris clair
    //    (plus de bandeau navy plein), wrapper 2px noir + border-radius:8px
    //    autour du tableau de notes, .blk-avoid pour les blocs insécables.
    const page1Content = `
      <div class="page">

      <!-- OFFICIAL HEADER -->
      <div class="header">
        <table class="header-table">
          <tr>
            <td class="header-left"><img src="${beninFlag}" alt="Flag" style="width:60px;height:40px;" /></td>
            <td class="header-center">
              <div class="republique">${header.republicLabel}</div>
              <div class="divider"><div class="divider-line"></div></div>
              <div class="ministere">${ministry}</div>
              <div class="divider"><div class="divider-line"></div></div>
              <div class="school-name">${data.schoolName}</div>
              <div class="school-info">${data.schoolSlogan ? `&laquo; ${data.schoolSlogan} &raquo; · ` : ''}${data.schoolAddress || ''} · Tel: ${data.schoolPhone || ''} · ${data.schoolEmail || ''}</div>
            </td>
            <td class="header-right">${data.schoolLogo ? `<img src="${data.schoolLogo}" style="max-width:70px;max-height:70px;object-fit:contain;" />` : ''}</td>
          </tr>
        </table>
      </div>

      <!-- REPORT CARD TITLE (⭐ encadré navy sur fond gris clair, même standard que la piste FR) -->
      <!-- REPORT CARD TITLE (⭐ periodNameEn = traduction « Premier trimestre » → « First Term ») -->
      <div class="bulletin-title">Report Card &mdash; ${periodNameEn} &mdash; ${data.academicYearName}</div>

      <!-- PUPIL INFO FORM (Report Book) — ⭐ wrapper .info-wrap (cadre 1px noir + border-radius:6px + overflow:hidden) -->
      <div class="info-wrap">
      <table class="info-table">
        <tr>
          <td colspan="4"><span class="form-label">Term ending:</span> <strong>${termEnding}</strong></td>
        </tr>
        <tr>
          <td colspan="4"><span class="form-label">Name of pupil:</span> <strong style="text-transform:uppercase;">${data.studentName}</strong></td>
        </tr>
        <tr>
          <td style="width:25%;"><span class="form-label">Age:</span> <strong>${ageStr}</strong></td>
          <td style="width:25%;"><span class="form-label">Class:</span> <strong>${data.className || '—'}</strong></td>
          <td style="width:25%;"><span class="form-label">Position:</span> <strong>${positionStr}</strong></td>
          <td style="width:25%;"><span class="form-label">Admission N&deg;:</span> <strong>${admissionNo}</strong></td>
        </tr>
        <tr>
          <td colspan="2"><span class="form-label">Session:</span> <strong>${session}</strong></td>
          <td colspan="2"><span class="form-label">Pupil&rsquo;s average:</span> <strong style="color:#0A2A5E;font-size:11px;">${pupilAverage.toFixed(2)} / 100</strong></td>
        </tr>
      </table>
      </div>

      <!-- GRADES TABLE — 10 COLUMNS (Report Book) — ⭐ wrapper 2px noir + border-radius:8px + overflow:hidden -->
      <div style="border:2px solid #000;border-radius:8px;overflow:hidden;">
        <table class="notes">
          <thead>
            <tr>
              <th style="text-align:left;">Subjects</th>
              <th>1st<br/>CA<br/><span style="font-size:6px;font-weight:normal;">/20</span>${fcaMonthHtml}</th>
              <th>2nd<br/>CA<br/><span style="font-size:6px;font-weight:normal;">/20</span>${scaMonthHtml}</th>
              <th>Exam<br/><span style="font-size:6px;font-weight:normal;">/60</span>${examMonthHtml}</th>
              <th style="background:#0D3B85;">Total<br/><span style="font-size:6px;font-weight:normal;">/100</span></th>
              <th style="font-size:7px;line-height:1.2;">Highest in class</th>
              <th style="font-size:7px;line-height:1.2;">Lowest in class</th>
              <th>Position</th>
              <th>Grade</th>
              <th>Remark</th>
            </tr>
          </thead>
          <tbody>
            ${subjectRows}
            <tr style="background:#e2e8f0;font-weight:bold;">
              <td colspan="9" style="text-align:right;text-transform:uppercase;font-size:8px;padding:4px;">Pupil&rsquo;s Average</td>
              <td style="text-align:center;font-size:10px;color:#0A2A5E;padding:4px;">${pupilAverage.toFixed(2)}</td>
            </tr>
          </tbody>
        </table>
      </div>

      <!-- ⭐ 2026-11-23 — pied de page porté par le footerTemplate Chromium
           (marge basse de chaque page physique). -->

      </div><!-- /.page 1 -->`;

    // ─── ⭐ 2026-11-24 — PAGE UNIQUE A4 : suite DIRECTE de la page 1 (plus de
    //      saut de page, plus de short header — tout le Report Book sur UNE
    //      page A4 portrait ; blocs insécables .blk-avoid conservés). ────────
    const page2Content = `
      <div class="page">

      <!-- MARK OBTAINABLE / OBTAINED / NO IN CLASS — ⭐ wrapper 2px noir + border-radius:8px -->
      <div class="blk-avoid" style="border:2px solid #000;border-radius:8px;overflow:hidden;margin-bottom:12px;">
        <table style="width:100%;border-collapse:collapse;">
          <tr style="background:#0A2A5E;color:white;">
            <th style="padding:5px;font-size:9px;text-transform:uppercase;border-right:1px solid rgba(255,255,255,0.35);border-bottom:1px solid #000;">Mark Obtainable</th>
            <th style="padding:5px;font-size:9px;text-transform:uppercase;border-right:1px solid rgba(255,255,255,0.35);border-bottom:1px solid #000;">Mark Obtained</th>
            <th style="padding:5px;font-size:9px;text-transform:uppercase;">No in Class</th>
          </tr>
          <tr>
            <td style="padding:5px;text-align:center;font-size:11px;font-weight:bold;color:#0A2A5E;border-right:1px solid #000;">${markObtainable.toFixed(0)}</td>
            <td style="padding:5px;text-align:center;font-size:11px;font-weight:bold;color:#0A2A5E;border-right:1px solid #000;">${markObtained.toFixed(2)}</td>
            <td style="padding:5px;text-align:center;font-size:11px;font-weight:bold;color:#0A2A5E;">${noInClass}</td>
          </tr>
        </table>
      </div>

      ${data.isSecondaryLevel ? `
      <!-- ⭐ 2026-09-29 — CONDUCT SECTION (résolu depuis le module Vie Scolaire) -->
      <!--    La conduite est calculée côté backend : conduct_ledger (compteur de
           conduite) → fallback (baseline - Σ sanctions). Source de vérité =
           backend, pas de calcul frontend. Affichée même si null (placeholder
           « — / reference »). Uniquement pour le bulletin EN SECONDARY (pas
           pour EN primary qui n'a pas de conduite). -->
      <div class="blk-avoid" style="border:2px solid #000;border-radius:8px;overflow:hidden;margin-bottom:12px;">
        <table style="width:100%;border-collapse:collapse;">
          <tr style="background:#0A2A5E;color:white;">
            <th style="padding:5px;font-size:9px;text-transform:uppercase;border-right:1px solid rgba(255,255,255,0.35);border-bottom:1px solid #000;">Conduct</th>
            <th style="padding:5px;font-size:9px;text-transform:uppercase;border-right:1px solid rgba(255,255,255,0.35);border-bottom:1px solid #000;">Reference</th>
            <th style="padding:5px;font-size:9px;text-transform:uppercase;">Appreciation</th>
          </tr>
          <tr>
            <td style="padding:5px;text-align:center;font-size:11px;font-weight:bold;border-right:1px solid #000;${data.conductScore !== null && data.conductScore !== undefined && data.conductScore >= (data.conductReference ?? 17) * 0.6 ? 'color:#065f46;background:#dcfce7;' : 'color:#dc2626;background:#fee2e2;'}">
              ${data.conductScore !== null && data.conductScore !== undefined ? Number(data.conductScore).toFixed(2) : '—'}
            </td>
            <td style="padding:5px;text-align:center;font-size:11px;font-weight:bold;color:#0A2A5E;border-right:1px solid #000;">
              ${data.conductReference ?? 17}
            </td>
            <td style="padding:5px;text-align:center;font-size:9px;color:#1a1a1a;font-style:italic;">
              ${(data.conductScore !== null && data.conductScore !== undefined)
                ? (data.conductScore >= (data.conductReference ?? 17) * 0.6 ? 'Satisfactory' : 'Needs improvement')
                : '—'}
            </td>
          </tr>
        </table>
      </div>
      ` : ''}

      <!-- CLASS TEACHER'S COMMENT (Teacher's Appreciation + Comments — grille /100) — ⭐ border-radius:8px -->
      <div class="blk-avoid" style="border:2px solid #000;border-radius:8px;padding:6px;margin-bottom:12px;">
        <div style="font-size:9px;font-weight:bold;color:#0A2A5E;text-transform:uppercase;margin-bottom:4px;">Class Teacher&rsquo;s Comment</div>
        <div style="font-size:9px;color:#1a1a1a;line-height:1.5;margin-bottom:4px;"><em>${teacherAppreciation}</em></div>
        ${teacherCommentLines || '<div style="font-size:9px;color:#64748b;">&mdash;</div>'}
      </div>

      <!-- NEXT TERM BEGINS — ⭐ border-radius:8px -->
      <div class="blk-avoid" style="border:2px solid #000;border-radius:8px;padding:5px 6px;margin-bottom:12px;font-size:9px;">
        <span style="font-weight:bold;color:#0A2A5E;text-transform:uppercase;">Next term begins:</span>
        <strong>${nextTermStart}</strong>
      </div>

      <!-- AFFECTIVE ASSESSMENT: PSYCHOMOTOR SKILLS (2 colonnes A–E — Report Book) — ⭐ border-radius:8px -->
      <div class="blk-avoid" style="border:2px solid #000;border-radius:8px;padding:6px;margin-bottom:12px;">
        <div style="font-size:9px;font-weight:bold;color:#0A2A5E;text-transform:uppercase;margin-bottom:4px;text-align:center;">Affective Assessment: Psychomotor Skills</div>
        <table style="width:100%;border-collapse:collapse;">
          <tr>
            <td style="width:50%;vertical-align:top;padding:0 2px 0 0;">
              <table style="width:100%;border-collapse:collapse;">
                <thead>${gridHeader}</thead>
                <tbody>${affectiveRows}</tbody>
              </table>
            </td>
            <td style="width:50%;vertical-align:top;padding:0 0 0 2px;">
              <table style="width:100%;border-collapse:collapse;">
                <thead>${gridHeader}</thead>
                <tbody>${psychomotorRows}</tbody>
              </table>
            </td>
          </tr>
        </table>
      </div>

      <!-- HEADMASTER(MISTRESS)'S COMMENT (grille /100) — ⭐ border-radius:8px -->
      <div class="blk-avoid" style="border:2px solid #000;border-radius:8px;padding:6px;margin-bottom:12px;">
        <div style="font-size:9px;font-weight:bold;color:#0A2A5E;text-transform:uppercase;margin-bottom:4px;">Headmaster(mistress)&rsquo;s Comment</div>
        <div style="font-size:9px;color:#1a1a1a;line-height:1.5;text-align:justify;min-height:22px;">${directorComment}</div>
      </div>

      <!-- SIGNATURES: Class Teacher + Headmaster + Parent (3 signatures) — ⭐ border-radius:8px
           ⭐ 2026-11-24 — PAGE UNIQUE A4 : hauteurs 35 → 30px + marges compactées -->
      <div class="blk-avoid" style="border:2px solid #000;border-radius:8px;padding:4px;margin-bottom:8px;">
        <table style="width:100%;border-collapse:collapse;">
          <tr>
            <td style="width:33%;text-align:center;vertical-align:bottom;padding:4px 3px;">
              <div style="height:30px;">${data.teacherSignature ? `<img src="${data.teacherSignature}" style="max-height:30px;max-width:80px;object-fit:contain;" />` : ''}</div>
              <div style="border-top:1px solid #000;margin-top:3px;padding-top:2px;font-size:9px;font-weight:bold;color:#0A2A5E;">Class Teacher</div>
              ${data.teacherName ? `<div style="font-size:8px;color:#1a1a1a;margin-top:1px;font-weight:600;">${data.teacherName}</div>` : '<div style="font-size:7px;color:#64748b;margin-top:1px;">Signature</div>'}
            </td>
            <td style="width:34%;text-align:center;vertical-align:bottom;padding:4px 3px;">
              ${this.renderDirectorSealsZone(data, 30)}
              <div style="border-top:1px solid #000;margin-top:3px;padding-top:2px;font-size:9px;font-weight:bold;color:#0A2A5E;">Headmaster(mistress)</div>
              ${this.renderDirectorNameLine(data, '8px', 'Signature')}
            </td>
            <td style="width:33%;text-align:center;vertical-align:bottom;padding:4px 3px;">
              <div style="height:30px;">${data.parentSignature ? `<img src="${data.parentSignature}" style="max-height:30px;max-width:80px;object-fit:contain;" />` : ''}</div>
              <div style="border-top:1px solid #000;margin-top:3px;padding-top:2px;font-size:9px;font-weight:bold;color:#0A2A5E;">Parent / Guardian</div>
              <div style="font-size:7px;color:#64748b;">Name &amp; Signature</div>
            </td>
          </tr>
        </table>
      </div>

      <!-- QR CODE -->
      <div class="blk-avoid" style="text-align:center;margin-top:8px;">
        <img src="${qrCode}" style="width:36px;height:36px;" alt="QR" />
        <div style="font-size:7px;color:#94a3b8;">Verification code</div>
      </div>

      </div><!-- /.page 2 -->`;

    return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<title>Report Card - ${data.studentName}</title>
<style>
* { margin:0; padding:0; box-sizing:border-box; }
body { font-family:'Times New Roman',Georgia,serif; color:#1a1a1a; font-size:10px; position:relative; }
/* ⭐ Filigrane : logo CENTRÉ et HORIZONTAL (aucune rotation) */
.watermark { position:fixed; top:50%; left:50%; transform:translate(-50%,-50%); opacity:0.08; z-index:0; pointer-events:none; }
.content { position:relative; z-index:1; }
/* ⭐ 2026-11-23 — FIN DU FLEX/VH (même correctif que la piste FR) : pages
   logiques = blocs normaux, saut de page explicite, pied de page porté par
   le footerTemplate Chromium dans la marge basse de chaque page physique. */
.page { display:block; }
/* ⭐ 2026-11-24 — PAGE UNIQUE A4 : plus AUCUN saut de page explicite — le
   bulletin entier (notes + synthèse + appréciations + signatures) est un
   flux continu sur UNE page A4 portrait (retour promoteur). */
/* ⭐ 2026-12-16 (retour promoteur) — ESPACEMENTS DOUBLÉS entre chaque section :
   en-tête → titre 14 → 28px (EN : 8 → 16px, VPM : 12 → 24px), titre → infos
   élève 6 → 12px, infos élève → tableau 6 → 12px, tous les blocs suivants ×2 —
   rendu plus aéré, IDENTIQUE web ↔ mobile (moteur PDF partagé). */
.header { margin-bottom:16px; padding-bottom:5px; border-bottom:2px solid #0A2A5E; }
.header-table { width:100%; border-collapse:collapse; }
.header-table td { vertical-align:middle; padding:2px 4px; }
.header-left { text-align:center; width:12%; }
.header-center { text-align:center; width:68%; }
.header-right { text-align:center; width:20%; }
.republique { font-size:11px; font-weight:bold; text-transform:uppercase; letter-spacing:0.5px; }
.divider { margin:2px auto; width:50%; }
.divider-line { height:1px; background:#0A2A5E; }
.ministere { font-size:8px; font-weight:bold; text-transform:uppercase; letter-spacing:0.3px; line-height:1.3; }
.school-name { font-size:11px; font-weight:bold; text-transform:uppercase; margin-top:3px; color:#0A2A5E; }
.school-info { font-size:7px; color:#555; margin-top:2px; font-style:italic; }
/* ⭐ 2026-10-05 — TITRE : encadré navy sur fond gris clair (même standard
   que la piste FR) — plus de bandeau navy plein qui alourdissait la mise
   en page et différait du modèle corrigé. */
.bulletin-title { text-align:center; border:2px solid #0A2A5E; border-radius:8px; padding:4px 8px; margin-bottom:12px; font-size:11px; font-weight:bold; text-transform:uppercase; color:#0A2A5E; background:#f1f5f9; }
/* ⭐ 2026-10-05 — INFOS ÉLÈVE : cadre sur le wrapper .info-wrap (1px noir +
   border-radius:6px + overflow:hidden), grille interne en collapse. */
.info-wrap { border:1px solid #000; border-radius:6px; overflow:hidden; margin-bottom:12px; break-inside:avoid; page-break-inside:avoid; }
.info-table { width:100%; border-collapse:collapse; }
.info-table td { border-right:1px solid #000; border-bottom:1px solid #000; padding:4px 6px; font-size:9px; background:#f1f5f9; }
.info-table td:last-child { border-right:none; }
.info-table tr:last-child td { border-bottom:none; }
.info-table .form-label { font-size:8px; color:#475569; text-transform:uppercase; letter-spacing:0.3px; font-weight:bold; }
/* ⭐ 2026-10-05 — TABLEAU DES NOTES : même standard que la piste FR —
   wrapper 2px noir + border-radius:8px + overflow:hidden porte le cadre
   externe, la table n'a plus sa propre bordure (avant : wrapper navy +
   bordure noire = double cadre). Grille en border-collapse:collapse →
   filets continus. En-tête navy + texte blanc. */
table.notes { width:100%; border-collapse:collapse; }
table.notes thead { display:table-header-group; }
table.notes th { background:#0A2A5E; color:#fff; border-right:1px solid rgba(255,255,255,0.35); border-bottom:1px solid #000; padding:4px 2px; font-size:8px; text-transform:uppercase; }
table.notes td { border-right:1px solid #000; border-bottom:1px solid #000; padding:3px 2px; font-size:9px; }
table.notes th:last-child, table.notes td:last-child { border-right:none; }
table.notes tbody tr:last-child td { border-bottom:none; }
table.notes tbody tr:nth-child(even) { background:#f8fafc; }
table.notes tr { break-inside:avoid; page-break-inside:avoid; }
/* ⭐ 2026-11-23 — pied de page porté par le footerTemplate Chromium (marge
   basse de chaque page physique) — règle .footer retirée. */
/* ⭐ 2026-10-05 — blocs insécables (même correctif que la piste FR). */
.blk-avoid { break-inside:avoid; page-break-inside:avoid; }
</style>
</head>
<body>

${data.schoolLogo ? `<img src="${data.schoolLogo}" class="watermark" style="width:400px;height:400px;object-fit:contain;" alt="" />` : ''}

<div class="content">

${page1Content}

${page2Content}

</div>

</body>
</html>`;
  }

  /**
   * ⭐ V10h — Grille des appréciations /100 (modèle Report Book).
   * 7 paliers → grades A+, A, B, C, D, F (F couvre WEAK + VERY WEAK).
   */
  private readonly EN_APPRECIATION_TIERS = [
    {
      min: 90, label: 'Outstanding', grade: 'A+',
      teacherAppreciation: 'Outstanding performance. Excellent mastery of concepts.',
      teacherComments: [
        'Demonstrates exceptional understanding and skills',
        'Highly consistent and disciplined work',
        'Shows leadership and strong participation',
        'Keep up the excellent work',
      ],
      principalComment: 'Excellent academic performance. Commendable effort and discipline. Keep striving for excellence.',
    },
    {
      min: 80, label: 'Very Good', grade: 'A',
      teacherAppreciation: 'Very good performance. Strong academic achievement.',
      teacherComments: [
        'Very good comprehension of lessons',
        'Regular and serious work habits',
        'Participates actively in class',
        'Aiming for excellence is encouraged',
      ],
      principalComment: 'Very good results. Consistent effort is encouraged to reach the highest standards.',
    },
    {
      min: 70, label: 'Good', grade: 'B',
      teacherAppreciation: 'Good performance. Satisfactory results.',
      teacherComments: [
        'Understands most concepts taught',
        'Shows good effort and engagement',
        'Minor weaknesses need attention',
        'Can perform better with more focus',
      ],
      principalComment: 'Good performance. Greater concentration and consistency will lead to better outcomes.',
    },
    {
      min: 60, label: 'Fair', grade: 'C',
      teacherAppreciation: 'Fair performance. Needs improvement.',
      teacherComments: [
        'Basic understanding achieved',
        'Effort is inconsistent',
        'Needs to revise key concepts',
        'Greater commitment is required',
      ],
      principalComment: 'Fair results. Student is advised to work harder and remain focused.',
    },
    {
      min: 50, label: 'Pass', grade: 'D',
      teacherAppreciation: 'Passable performance. Results are just acceptable.',
      teacherComments: [
        'Learning objectives partially met',
        'Weak academic foundations',
        'Must improve study habits',
        'Parental support is recommended',
      ],
      principalComment: 'Results are just satisfactory. Stronger effort and parental follow-up are necessary.',
    },
    {
      min: 40, label: 'Weak', grade: 'F',
      teacherAppreciation: 'Weak performance. Below expected standard.',
      teacherComments: [
        'Significant learning difficulties',
        'Insufficient effort and practice',
        'Requires close academic monitoring',
        'Immediate corrective actions needed',
      ],
      principalComment: 'Performance below expectation. Immediate improvement is required with parental involvement.',
    },
    {
      min: 0, label: 'Very Weak', grade: 'F',
      teacherAppreciation: 'Very weak performance. Unsatisfactory.',
      teacherComments: [
        'Very poor understanding of lessons',
        'Lack of effort and motivation',
        'Serious academic gaps',
        'Intensive support is urgently required',
      ],
      principalComment: 'Very poor academic performance. Urgent remedial measures and close supervision are required.',
    },
  ];

  /** Palier de la grille pour un score /100. */
  private enTierFor(score: number) {
    return this.EN_APPRECIATION_TIERS.find(t => score >= t.min)
      ?? this.EN_APPRECIATION_TIERS[this.EN_APPRECIATION_TIERS.length - 1];
  }

  /** Grade (A+, A, B, C, D, F) pour un score /100 — colonne Grade. */
  private enGradeFor(score: number): string {
    return this.enTierFor(score).grade;
  }

  /** Ordinal anglais : 1 → 1st, 2 → 2nd, 3 → 3rd, 4 → 4th… */
  private enOrdinal(rank: number): string {
    const rem10 = rank % 10, rem100 = rank % 100;
    if (rem10 === 1 && rem100 !== 11) return `${rank}st`;
    if (rem10 === 2 && rem100 !== 12) return `${rank}nd`;
    if (rem10 === 3 && rem100 !== 13) return `${rank}rd`;
    return `${rank}th`;
  }

  /**
   * ⭐ V10h — Auto-remplissage Affective Assessment (colonne gauche du Report
   * Book), niveaux A–E depuis la moyenne /100. Compétences comportementales
   * (Co-operativeness, Politeness, Honesty, Punctuality, Health Info) relevées
   * d'un niveau pour refléter le caractère non-académique.
   */
  private autoFillAffective(pupilAverage: number): Record<string, string> {
    const skills = [
      'Co-operativeness', 'Punctuality', 'Curiosity', 'Politeness', 'Honesty',
      'Att. School', 'Writ. Express.', 'Oral Express.', 'Health Info',
    ];
    const soft = new Set(['Co-operativeness', 'Politeness', 'Honesty', 'Punctuality', 'Health Info']);
    const levels = ['A', 'B', 'C', 'D', 'E'];
    const baseIdx = pupilAverage >= 90 ? 0
      : pupilAverage >= 80 ? 1
        : pupilAverage >= 70 ? 2
          : pupilAverage >= 50 ? 3 : 4;
    const map: Record<string, string> = {};
    for (let i = 0; i < skills.length; i++) {
      let idx = baseIdx;
      if (soft.has(skills[i])) idx = Math.max(0, idx - 1);          // un niveau au-dessus
      else if (i % 3 === 0) idx = Math.min(levels.length - 1, idx + 1); // un niveau en dessous
      map[skills[i]] = levels[idx];
    }
    return map;
  }

  /**
   * ⭐ V10h — Auto-remplissage Psychomotor Skills (colonne droite du Report
   * Book), niveaux A–E depuis la moyenne /100.
   */
  private autoFillPsychomotor(pupilAverage: number): Record<string, string> {
    const skills = [
      'Handwriting', 'Games', 'Musical Skills', 'Handling of tool', 'Drawing & Painting',
    ];
    const levels = ['A', 'B', 'C', 'D', 'E'];
    const baseIdx = pupilAverage >= 90 ? 0
      : pupilAverage >= 80 ? 1
        : pupilAverage >= 70 ? 2
          : pupilAverage >= 50 ? 3 : 4;
    const map: Record<string, string> = {};
    for (let i = 0; i < skills.length; i++) {
      const idx = i % 3 === 0 ? Math.min(levels.length - 1, baseIdx + 1) : baseIdx;
      map[skills[i]] = levels[idx];
    }
    return map;
  }

  /**
   * ⭐ Vue par matière (2026-09-27) — PDF professionnel avec tableau par matière
   *    pour une période donnée. Utilisé par le sous-onglet « Bulletin trimestriel
   *    et annuel » > « Moyennes trimestrielles » > toggle « Vue par matière ».
   *
   * Colonnes par matière : EM1 | EM2 | Moy. EM | EC | Moyenne gén. | Appréciation
   *
   * Pour la maternelle, em1/em2/moyEm/ec/moyenne contiennent une valeur numérique
   * (TS=3, S=2, PS=1) → le backend les affiche en code qualitatif (TS/S/PS) avec
   * couleur de fond.
   *
   * Pour le primaire, ce sont des scores /20 → affichage numérique avec couleur
   * (vert si ≥ 10, rouge sinon).
   *
   * Même en-tête officiel que les autres bulletins (République du pays de
   * l'école + drapeau du pays + ministère + école + logo + slogan + contact).
   */
  private buildHtmlVueParMatiere(
    data: BulletinPdfData,
    qrCode: string,
    _bulletinId: string,
    // ⭐ Batch 212 — en-tête du pays de l'école (République + drapeau + ministère)
    header: DocumentHeader,
  ): string {
    // ⭐ 2026-11-24 — Libellés ENRICHIS des colonnes (nom complet + mois de la
    //    date programmée) — fin des codes bruts EM1/EM2/EC dans le PDF de la
    //    vue par matière (trimestrielle comme annuelle).
    const vpmLabels = data.evalColumnLabels || {};
    const vpmTh = (label: string | undefined, fallbackShort: string): string => {
      const parts = splitEnrichedLabelPdf(label);
      const name = parts.name || fallbackShort;
      return parts.month
        ? `${name}<br/><span style="font-weight:600;font-size:7px;line-height:1.1;">${parts.month}</span>`
        : name;
    };
    const isMaternelle = data.isMaternelle;
    // ⭐ Batch 212 — ministère de tutelle du PAYS de l'école, palier selon le
    //    cycle (isSecondary/isSecondaryEval/isSecondaryLevel → SECONDARY),
    //    résolu par le DocumentHeaderService dans generateBulletin.
    const ministry = header.ministry;

    // ⭐ Batch 212 — drapeau du pays de l'école (data-URL du service central)
    const beninFlag = header.flagDataUrl;

    // Helpers
    const fmtVal = (val: number | null | undefined): string => {
      if (val === null || val === undefined) return '—';
      if (isMaternelle) return val >= 2.5 ? 'TS' : val >= 1.5 ? 'S' : 'PS';
      return val.toFixed(2);
    };
    const valColor = (val: number | null | undefined): string => {
      if (val === null || val === undefined) return '#94a3b8';
      if (isMaternelle) return val >= 2.5 ? '#059669' : val >= 1.5 ? '#0f172a' : '#d97706';
      return val >= 10 ? '#059669' : '#dc2626';
    };
    

    // Lignes du tableau — SANS la cellule vide à droite
    // ⭐ 2026-11-24 — CATÉGORISATION (exigence promoteur) : matières littéraires
    //    d'abord, ensuite scientifiques, puis autres — chaque groupe introduit
    //    par un bandeau (7 colonnes : Matière | EM1 | EM2 | MoyEM | EC |
    //    Moyenne | Appréciation).
    const sortedSubjectsVpm = sortSubjectsByCategory(data.subjects);
    const buildVpmSubjectRow = (subject: any): string => {
      const vpm = subject.vueParMatiere;
      // ⭐ 2026-12-29 — Élève INAPTE au sport : ligne EPS « INAPTE » en rouge
      if (subject.isInapte) {
        return `<tr>
        <td style="padding:6px 4px;font-size:10px;font-weight:600;">${subject.name}</td>
        <td colspan="4" style="padding:6px 4px;text-align:center;color:#94a3b8;font-size:9px;">—</td>
        <td style="padding:6px 4px;text-align:center;font-size:11px;font-weight:bold;color:#dc2626;">INAPTE</td>
        <td style="padding:6px 4px;text-align:center;font-size:9px;color:#dc2626;font-weight:bold;">INAPTE</td>
      </tr>`;
      }
      if (!vpm) {
        return `<tr>
          <td style="padding:6px 4px;font-size:10px;">${subject.name}</td>
          <td colspan="5" style="padding:6px 4px;text-align:center;color:#94a3b8;font-size:9px;">Aucune donnée</td>
          <td style="padding:6px 4px;text-align:center;color:#94a3b8;font-size:9px;">—</td>
        </tr>`;
      }
      return `<tr>
        <td style="padding:6px 4px;font-size:10px;font-weight:600;">${subject.name}</td>
        <td style="padding:6px 4px;text-align:center;font-size:10px;font-weight:bold;color:${valColor(vpm.em1)}">${fmtVal(vpm.em1)}</td>
        <td style="padding:6px 4px;text-align:center;font-size:10px;font-weight:bold;color:${valColor(vpm.em2)}">${fmtVal(vpm.em2)}</td>
        <td style="padding:6px 4px;text-align:center;font-size:10px;font-weight:bold;color:${valColor(vpm.moyEm)}">${fmtVal(vpm.moyEm)}</td>
        <td style="padding:6px 4px;text-align:center;font-size:10px;font-weight:bold;color:${valColor(vpm.ec)}">${fmtVal(vpm.ec)}</td>
        <td style="padding:6px 4px;text-align:center;font-size:11px;font-weight:bold;color:${valColor(vpm.moyenne)}">${fmtVal(vpm.moyenne)}</td>
        <td style="padding:6px 4px;text-align:center;font-size:9px;color:#475569;">${subject.appreciation || '—'}</td>
      </tr>`;
    };
    const subjectRows = SUBJECT_CATEGORY_ORDER.map(cat => {
      const group = sortedSubjectsVpm.filter(s => classifySubject(s) === cat);
      if (group.length === 0) return '';
      return subjectCategoryHeaderRow(cat, 7) + group.map(buildVpmSubjectRow).join('');
    }).join('');

    const rankStr = formatRank(data.classRank, data.studentGender === 'FEMALE' || data.studentGender === 'F');
    const mentionStr = isMaternelle
      ? (data.appreciationGlobale || '—')
      : (data.generalAverage !== null
        ? (data.generalAverage >= 16 ? 'Très Bien' : data.generalAverage >= 14 ? 'Bien' : data.generalAverage >= 12 ? 'Assez Bien' : data.generalAverage >= 10 ? 'Passable' : 'Insuffisant')
        : '—');

    return `<!DOCTYPE html><html lang="fr"><head><meta charset="UTF-8">
<title>Bulletin - ${data.studentName}</title>
<style>
* { margin:0; padding:0; box-sizing:border-box; }
body { font-family:'Times New Roman',Georgia,serif; color:#1a1a1a; font-size:10px; position:relative; }
.watermark { position:fixed; top:50%; left:50%; transform:translate(-50%,-50%); opacity:0.08; z-index:0; pointer-events:none; }
.content { position:relative; z-index:1; }
.page { display:block; }
/* ⭐ 2026-11-24 — PAGE UNIQUE A4 : plus AUCUN saut de page explicite — le
   bulletin entier (notes + synthèse + appréciations + signatures) est un
   flux continu sur UNE page A4 portrait (retour promoteur). */
.header { margin-bottom:24px; padding-bottom:6px; border-bottom:2px solid #0A2A5E; }
.header-table { width:100%; border-collapse:collapse; }
.header-table td { vertical-align:middle; padding:3px 5px; }
.header-left { text-align:center; width:12%; }
.header-center { text-align:center; width:68%; }
.header-right { text-align:center; width:20%; }
.republique { font-size:11px; font-weight:bold; text-transform:uppercase; letter-spacing:0.5px; }
.divider { margin:2px auto; width:50%; }
.divider-line { height:1px; background:#0A2A5E; }
.ministere { font-size:8px; font-weight:bold; text-transform:uppercase; letter-spacing:0.3px; line-height:1.3; }
.school-name { font-size:11px; font-weight:bold; text-transform:uppercase; margin-top:3px; color:#0A2A5E; }
.school-info { font-size:7px; color:#555; margin-top:2px; font-style:italic; }
/* ⭐ T37 — TITRE : barre encadrée navy (même standard que buildHtml/secondaire). */
.bulletin-title { text-align:center; border:2px solid #0A2A5E; border-radius:8px; padding:4px 8px; margin-bottom:12px; font-size:10px; font-weight:bold; text-transform:uppercase; color:#0A2A5E; background:#f1f5f9; }
/* ⭐ T37 — INFOS ÉLÈVE : cadre sur le wrapper .info-wrap (plus de
   border-radius directement sur <table> : coin coupé), grille en collapse. */
.info-wrap { border:1px solid #000; border-radius:6px; overflow:hidden; margin-bottom:16px; break-inside:avoid; page-break-inside:avoid; }
.info-table { width:100%; border-collapse:collapse; }
.info-table td { border-right:1px solid #000; border-bottom:1px solid #000; padding:4px 6px; font-size:9px; background:#f1f5f9; }
.info-table td:last-child { border-right:none; }
.info-table tr:last-child td { border-bottom:none; }
/* ⭐ T37 — FILETS CONTINUS + UN SEUL CONTENEUR : le cadre 2px arrondi est
   porté par le WRAPPER div (avant : border-radius/overflow posés directement
   sur <table> → coin supérieur droit non fermé, bord droit fragmenté) ;
   grille interne en border-collapse:collapse → lignes continues ; en-tête
   navy + texte blanc (T34) ; lignes insécables (anti-lignes-manquantes). */
table.notes { width:100%; border-collapse:collapse; }
table.notes thead { display:table-header-group; }
table.notes th { background:#0A2A5E; color:#fff; border-right:1px solid rgba(255,255,255,0.35); border-bottom:1px solid #000; padding:6px 4px; font-size:8px; text-transform:uppercase; }
table.notes td { border-right:1px solid #000; border-bottom:1px solid #000; padding:6px 4px; }
table.notes th:last-child, table.notes td:last-child { border-right:none; }
table.notes tbody tr:last-child td { border-bottom:none; }
table.notes tr { break-inside:avoid; page-break-inside:avoid; }
/* ⭐ 2026-11-23 — pied de page porté par le footerTemplate Chromium (marge
   basse de chaque page physique) — règle .footer retirée. */
.student-photo { width:45px; height:50px; object-fit:cover; border:1px solid #000; border-radius:2px; }
.student-photo-placeholder { width:45px; height:50px; border:1px solid #000; border-radius:2px; display:flex; align-items:center; justify-content:center; font-size:7px; color:#94a3b8; background:#f1f5f9; }
/* ⭐ T37 — blocs de bas de page insécables (synthèse, signatures, QR). */
.blk-avoid { break-inside:avoid; page-break-inside:avoid; }
.synthesis { display:flex; justify-content:space-around; margin-top:16px; gap:6px; }
.synthesis div { text-align:center; padding:5px 8px; border:1px solid #e2e8f0; border-radius:3px; flex:1; background:#f1f5f9; }
.synthesis .label { font-size:8px; color:#64748b; text-transform:uppercase; font-weight:bold; }
.synthesis .value { font-size:12px; font-weight:bold; margin-top:2px; }
.signatures { display:flex; justify-content:space-between; margin-top:40px; gap:12px; }
.sig-box { flex:1; text-align:center; border-top:1px solid #94a3b8; padding-top:4px; }
.sig-box .sig-label { font-size:9px; font-weight:bold; color:#0A2A5E; }
.sig-box .sig-line { margin-top:30px; font-size:7px; color:#94a3b8; }
.official-notice { font-size:8px; font-style:italic; font-weight:bold; color:#0A2A5E; text-align:left; margin-top:20px; }
</style></head>
<body>
${data.schoolLogo ? `<img src="${data.schoolLogo}" class="watermark" style="width:400px;height:400px;object-fit:contain;" alt="" />` : ''}
<div class="content">

  <!-- EN-TÊTE OFFICIEL (même pattern que buildHtml) -->
  <div class="header">
    <table class="header-table">
      <tr>
        <td class="header-left"><img src="${beninFlag}" alt="Drapeau" style="width:60px;height:40px;" /></td>
        <td class="header-center">
          <div class="republique">${header.republicLabel}</div>
          <div class="divider"><div class="divider-line"></div></div>
          <div class="ministere">${ministry}</div>
          <div class="divider"><div class="divider-line"></div></div>
          <div class="school-name">${data.schoolName}</div>
          <div class="school-info">${data.schoolSlogan ? `« ${data.schoolSlogan} » · ` : ''}${data.schoolAddress || ''} · Tél: ${data.schoolPhone || ''} · ${data.schoolEmail || ''}</div>
        </td>
        <td class="header-right">${data.schoolLogo ? `<img src="${data.schoolLogo}" style="max-width:70px;max-height:70px;object-fit:contain;" />` : ''}</td>
      </tr>
    </table>
  </div>

  <!-- TITRE BULLETIN — ⭐ 2026-12-26 (retour promoteur) : le bulletin ANNUEL
       (Moyennes annuelles) s'intitule « Bulletin annuel — {année} » au lieu du
       « Bulletin trimestriel » codé en dur — même convention de titre que le
       bulletin trimestriel (« Bulletin trimestriel — {période} {année} »). -->
  <div class="bulletin-title">${data.isAnnual
    ? `Bulletin annuel — ${data.academicYearName}`
    : `Bulletin trimestriel — ${data.periodName} ${data.academicYearName}`}</div>

  <!-- INFOS ÉLÈVE (avec photo — ⭐ T37 : wrapper .info-wrap + grille collapse,
       même standard que buildHtml/secondaire) -->
  <div class="info-wrap">
  <table class="info-table">
    <tr>
      <td style="width:55px;text-align:center;vertical-align:middle;">
        ${data.studentPhotoUrl
          ? `<img src="${data.studentPhotoUrl}" class="student-photo" alt="Photo" />`
          : `<div class="student-photo-placeholder">Photo</div>`}
      </td>
      <td>Élève: <strong style="color:#0A2A5E;">${data.studentName}</strong></td>
      <td style="text-align:center;">Matricule: <strong style="color:#0A2A5E;">${data.studentMatricule || '—'}</strong></td>
      <td style="text-align:center;">Classe: <strong style="color:#0A2A5E;">${data.className || '—'}</strong></td>
      <td style="text-align:right;">Rang: <strong style="color:#0A2A5E;">${rankStr}</strong></td>
    </tr>
  </table>
  </div>

  <!-- TABLEAU DES NOTES — ⭐ T37 : UN SEUL CONTENEUR (cadre 2px noir arrondi
       porté par ce wrapper (avant : un div vide inutile + bordure posée
       directement sur la table) ; grille collapse → filets continus ;
       en-tête navy (T34). -->
  <div style="border:2px solid #000;border-radius:8px;overflow:hidden;">
    <table class="notes">
      <thead><tr>
        <th style="text-align:left">Matière</th>
        <th>${vpmTh(vpmLabels.em1, 'EM1')}</th>
        <th>${vpmTh(vpmLabels.em2, 'EM2')}</th>
        <th>Moy. EM</th>
        <th>${vpmTh(vpmLabels.ec, 'EC')}</th>
        <th>Moyenne gén.</th>
        <th>Appréciation</th>
      </tr></thead>
      <tbody>${subjectRows}</tbody>
      <tfoot>
        <tr style="background:#0A2A5E;color:white;font-weight:bold;">
          <td colspan="5" style="padding:5px;text-align:right;text-transform:uppercase;font-size:9px;">
            ${isMaternelle ? 'Appréciation générale' : 'Moyenne générale'}
          </td>
          <td style="padding:5px;text-align:center;font-size:12px;color:#fff;">
            ${isMaternelle ? (data.appreciationGlobale || '—') : (data.generalAverage !== null ? data.generalAverage.toFixed(2) + '/20' : '—')}
          </td>
          <td style="padding:5px;text-align:center;font-size:9px;color:#fff;">${mentionStr}</td>
        </tr>
      </tfoot>
    </table>
  </div>

  <!-- SYNTHÈSE (⭐ T37 — bloc insécable) -->
  <div class="blk-avoid synthesis">
    <div><div class="label">Moyenne</div><div class="value" style="color:#0A2A5E">${isMaternelle ? (data.appreciationGlobale || '—') : (data.generalAverage !== null ? data.generalAverage.toFixed(2) : '—')}${isMaternelle ? '' : '/20'}</div></div>
    <div><div class="label">Rang</div><div class="value" style="color:#334155">${rankStr}</div></div>
    <div><div class="label">${isMaternelle ? 'Appréciation' : 'Mention'}</div><div class="value" style="color:#059669;font-size:11px">${mentionStr}</div></div>
    ${!isMaternelle && data.classAverage != null ? `<div><div class="label">Moy. classe</div><div class="value" style="color:#CFA63A">${data.classAverage.toFixed(2)}</div></div>` : ''}
  </div>

  <!-- SIGNATURES (⭐ T37 — bloc insécable) -->
  <div class="blk-avoid signatures">
    <div class="sig-box"><div class="sig-label">Titulaire de la classe</div><div class="sig-line">Signature</div></div>
    <div class="sig-box"><div class="sig-label">Le Directeur(trice)</div>${this.renderDirectorSealsZone(data, 30)}<div class="sig-line">${this.renderDirectorNameLine(data, '7px', 'Visa')}</div></div>
    <div class="sig-box"><div class="sig-label">Les Parents</div><div class="sig-line">Nom, Prénoms et Signature</div></div>
  </div>

  <!-- MENTION OFFICIELLE + QR (⭐ T37 — bloc insécable) -->
  <div class="blk-avoid" style="display:flex;justify-content:space-between;align-items:flex-end;margin-top:16px;">
    <div class="official-notice">Ce bulletin est établi qu'une seule fois,<br/>veuillez le conserver précieusement.</div>
    <div style="text-align:center;">
      <img src="${qrCode}" style="width:35px;height:35px;" alt="QR" />
      <div style="font-size:6px;color:#94a3b8;">Code de vérification</div>
    </div>
  </div>

  <!-- ⭐ 2026-11-23 — pied de page porté par le footerTemplate Chromium
      (marge basse de chaque page physique). -->
</div>
</body>
</html>`;
  }
}

