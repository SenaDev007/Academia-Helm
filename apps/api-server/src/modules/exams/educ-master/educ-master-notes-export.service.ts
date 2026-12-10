/**
 * ============================================================================
 * EDUC MASTER NOTES EXPORT SERVICE — Génération des fichiers d'importation
 * des notes pour Educ Master (MEMP)
 * ============================================================================
 *
 * ⭐ 2026-12-10 — Onglet « Importation Educmaster » du module Examen
 *    (juste après l'onglet Bulletins), web + mobile 100 % conformes : les
 *    deux clients consomment les MÊMES endpoints backend, donc les fichiers
 *    générés sont identiques.
 *
 * Contrairement à `educ-master.service.ts` (qui REMPLIT un template uploadé),
 * ce service GÉNÈRE le fichier Excel de zéro en reproduisant EXACTEMENT le
 * layout des templates officiels fournis par la direction :
 *
 * 1. FORMAT SECONDAIRE — `notes-<trimestre>-<classe>.xlsx`
 *    Une feuille par matière (ordre alphabétique, comme le template
 *    `model_importation_note_SECONDAIRE.xlsx`) + feuille « Conduite » en
 *    dernier. Chaque feuille matière :
 *      Matricule | Nom | Prénoms | Moy. interro | Devoir 1 | Devoir 2
 *      → « Matricule » = matricule EDUCMASTER de l'élève (Student.educMasterMatricule)
 *      → « Moy. interro » = moyenne des interrogations du trimestre = (INT1+INT2)/2
 *        (comme l'onglet Bulletin ; si une seule interrogation existe, elle seule)
 *      → « Devoir 1 » = note du 1er devoir surveillé (DS1)
 *      → « Devoir 2 » = note du 2e devoir surveillé (DS2)
 *    Feuille « Conduite » (exactement comme le template — uniquement la
 *    colonne « Moy. » après les colonnes d'identité) :
 *      Matricule | Nom | Prénoms | Moy.
 *      → même source que l'onglet Bulletin : conduct_ledger.conductFinal,
 *        sinon baseline (ConductSetting, défaut 17) − Σ points déduits.
 *    Les élèves sont triés par Nom puis Prénoms (ordre alphabétique).
 *    Seules les évaluations VALIDATED du trimestre sont utilisées (comme le
 *    bulletin), piste FR (langage 'FR' ou null — miroirs EN exclus).
 *
 * 2. FORMAT PRIMAIRE — `note-evaluation-<type>-<classe>.xlsx`
 *    Une seule feuille « Notes - {Classe} » (template
 *    `model-importation-note_PRIMAIRE.xlsx`) :
 *      Ligne 1 : Matricule | Nom | Prénoms (fusionnés sur 2 lignes) puis
 *                les matières fusionnées par paires de colonnes.
 *      Ligne 2 : sous chaque matière → « Note obtenue » | « Note perfectionnement »
 *      → « Note obtenue » = note CM de l'application (/18)
 *      → « Note perfectionnement » = note CP de l'application (/2)
 *    4 types d'évaluation (choisis dans la modale à la sélection d'une classe) :
 *      - formative  = Évaluation mensuelle 1 du 1er trimestre (EM1 · T1)
 *      - sommative1 = Évaluation certificative du 1er trimestre (EC · T1)
 *      - sommative2 = Évaluation certificative du 2e trimestre (EC · T2)
 *      - sommative3 = Évaluation certificative du 3e trimestre (EC · T3)
 *    Mapping matières (rappel direction) :
 *      - « Lecture » (app)            → « Compréhension de l'écrit » (template)
 *      - « Éducation artistique vivant » (EA vivant) → « EA (Oral) »
 *      - « Éducation artistique plastique » (EA dessin/couture) → « EA (Déssin/Couture) »
 *    Ordre des colonnes = ordre exact du template :
 *      Dictée, Math, Expresion écrite, Compréhension de l'écrit, EST, ES,
 *      EA (Oral), EA (Déssin/Couture), EPS (orthographe du template conservée).
 * ============================================================================
 */

import { Injectable, Logger, BadRequestException, NotFoundException } from '@nestjs/common';
import * as ExcelJS from 'exceljs';
import { PrismaService } from '../../../database/prisma.service';
import { officialEnrollmentStatusFilter } from '../../../common/constants/official-list-statuses';

// ─── Constantes de mise en forme (issues des templates officiels) ────────

/** Police des en-têtes des templates (Calibri 12, non gras). */
const TEMPLATE_FONT = { name: 'Calibri', size: 12 } as const;
/** Largeurs de colonnes du template secondaire : A=20.8, B=40.8, D=10.8. */
const COL_WIDTH_A = 20.8;
const COL_WIDTH_B = 40.8;
const COL_WIDTH_D = 10.8;
/** Nom de la feuille conduite (casse exacte du template secondaire). */
const CONDUITE_SHEET_NAME = 'Conduite';

/** Ordre canonique des matières du template PRIMAIRE (labels exacts). */
const PRIMAIRE_TEMPLATE_SUBJECTS: Array<{ label: string; patterns: string[] }> = [
  { label: 'Dictée', patterns: ['dictee', 'dictée', 'dictation'] },
  { label: 'Math', patterns: ['math', 'mathematique', 'mathématique', 'maths'] },
  { label: 'Expresion écrite', patterns: ['expresion', 'expression ecrite', 'expression écrite', 'francais com', 'francais com.'] },
  { label: "Compréhension de l'écrit", patterns: ['lecture', 'comprehension', 'compréhension'] },
  { label: 'EST', patterns: ['est', 'eveil scientifique', 'éveil scientifique'] },
  { label: 'ES', patterns: [' es', 'education sociale', 'éducation sociale', 'eveil social', 'éveil social'] },
  { label: 'EA (Oral)', patterns: ['ea vivant', 'ea oral', 'education artistique vivant', 'éducation artistique vivant', 'art vivant'] },
  { label: 'EA (Déssin/Couture)', patterns: ['ea plastique', 'ea dessin', 'ea déssin', 'ea couture', 'education artistique plastique', 'éducation artistique plastique', 'art plastique'] },
  { label: 'EPS', patterns: ['eps', 'education physique', 'éducation physique'] },
];

/** Colonnes par défaut des codes de types d'évaluation. */
const INTERRO_CODES = ['INT1', 'INT2', 'IE1', 'IE2', 'INTERRO1', 'INTERRO2', 'I1', 'I2'];
const DEVOIR_CODES = ['DS1', 'DS2', 'DEVOIR1', 'DEVOIR2', 'D1', 'D2', 'DS'];
const EM1_CODES = ['EM1', 'MENSUELLE1', 'EVAL_MENSUELLE_1', 'MENSUELLE_1', 'M1'];
const EC_CODES = ['EC', 'CERTIFICATIVE', 'EVAL_CERTIFICATIVE', 'EVAL_CERTIFICATIVE_1'];

export type PrimaireExportKind = 'formative' | 'sommative1' | 'sommative2' | 'sommative3';

export interface NotesExportResult {
  buffer: Buffer;
  filename: string;
}

interface StudentRow {
  id: string;
  nom: string;      // lastName
  prenoms: string;  // firstName
  educMasterMatricule: string;
}

// ─── Service ─────────────────────────────────────────────────────────────

@Injectable()
export class EducMasterNotesExportService {
  private readonly logger = new Logger(EducMasterNotesExportService.name);

  constructor(private readonly prisma: PrismaService) {}

  // ════════════════════════════════════════════════════════════════════════
  // SECONDAIRE — un fichier par classe + trimestre
  // ════════════════════════════════════════════════════════════════════════

  async generateSecondaireNotes(
    tenantId: string,
    academicYearId: string,
    classId: string,
    periodId: string,
  ): Promise<NotesExportResult> {
    const schoolClass = await this.prisma.class.findUnique({
      where: { id: classId },
      select: { id: true, name: true },
    });
    if (!schoolClass) {
      throw new NotFoundException(`Classe ${classId} introuvable`);
    }

    const students = await this.loadClassStudents(tenantId, academicYearId, classId);
    if (students.length === 0) {
      throw new BadRequestException(
        `Aucun élève actif trouvé dans la classe « ${schoolClass.name} » pour cette année scolaire.`,
      );
    }

    // ── Évaluations VALIDATED de la classe pour ce trimestre (piste FR) ──
    const enrollments = await this.prisma.studentEnrollment.findMany({
      where: {
        tenantId,
        academicYearId,
        OR: [{ classId }, { academicClassId: classId }],
        ...officialEnrollmentStatusFilter(),
      },
      select: { classId: true },
    }).catch(() => []);
    const classIdsForEvaluations = Array.from(new Set([classId, ...enrollments.map(e => e.classId).filter((id): id is string => id !== null)]));

    const evaluations = await this.prisma.evaluation.findMany({
      where: {
        tenantId,
        academicYearId,
        periodId,
        status: 'VALIDATED',
        classId: { in: classIdsForEvaluations },
      },
      select: {
        id: true,
        subjectId: true,
        language: true,
        subject: { select: { id: true, name: true, code: true } },
        evaluationType: { select: { code: true, name: true } },
      },
    }).catch(() => []);

    // Piste FR : langage 'FR' ou null. Fallback miroir : si aucune évaluation
    // FR mais que des évaluations EN existent, on les garde (règle miroir du
    // module Examens web — level-isolation).
    let frEvaluations = evaluations.filter(ev => !ev.language || ev.language === 'FR');
    if (frEvaluations.length === 0 && evaluations.length > 0) {
      frEvaluations = evaluations;
      this.logger.warn('[EducMasterExport] Aucune évaluation FR — fallback miroir sur toutes les évaluations.');
    }

    // ── Notes (1 requête pour toutes les évaluations) ──
    const evalIds = frEvaluations.map(ev => ev.id);
    const grades = evalIds.length > 0
      ? await this.prisma.grade.findMany({
          where: { evaluationId: { in: evalIds }, studentId: { in: students.map(s => s.id) } },
          select: { studentId: true, evaluationId: true, score: true, isAbsent: true },
        }).catch(() => [])
      : [];

    // (studentId|evaluationId) → score — même règle que le bulletin : les
    // absents n'ont pas de note.
    const gradeByEvalStudent = new Map<string, number | null>();
    for (const g of grades) {
      if (g.isAbsent) continue;
      gradeByEvalStudent.set(`${g.studentId}|${g.evaluationId}`, g.score !== null ? Number(g.score) : null);
    }

    // ── Groupe par matière : (studentId|subjectId|typeCode) → score ──
    const subjectIds = Array.from(new Set(frEvaluations.map(ev => ev.subjectId)));
    const subjectById = new Map<string, { id: string; name: string; code: string | null }>();
    for (const ev of frEvaluations) {
      if (ev.subject && !subjectById.has(ev.subjectId)) subjectById.set(ev.subjectId, ev.subject);
    }

    const subjectGradeMap = new Map<string, number | null>();
    for (const ev of frEvaluations) {
      const code = (ev.evaluationType?.code || '').toUpperCase();
      if (!code) continue;
      for (const s of students) {
        const score = gradeByEvalStudent.get(`${s.id}|${ev.id}`);
        if (score === undefined) continue;
        subjectGradeMap.set(`${s.id}|${ev.subjectId}|${code}`, score);
      }
    }

    // ── Feuilles : une par matière (ordre alphabétique) + Conduite ──
    const workbook = new ExcelJS.Workbook();
    workbook.creator = 'Academia Helm';
    workbook.created = new Date();

    const sortedSubjects = subjectIds
      .map(id => subjectById.get(id))
      .filter((s): s is { id: string; name: string; code: string | null } => !!s)
      .sort((a, b) => a.name.localeCompare(b.name, 'fr'));

    const usedSheetNames = new Set<string>();
    for (const subject of sortedSubjects) {
      const sheetName = this.uniqueSheetName(this.sanitizeSheetName(subject.name), usedSheetNames);
      const ws = workbook.addWorksheet(sheetName);
      this.writeSecondaireSheet(ws, students, subject.id, subjectGradeMap, INTERRO_CODES, DEVOIR_CODES);
    }

    // ── Feuille Conduite (toujours, exactement comme le template) ──
    const conduiteWs = workbook.addWorksheet(this.uniqueSheetName(CONDUITE_SHEET_NAME, usedSheetNames));
    const conduiteScores = await this.loadConduiteScores(tenantId, academicYearId, classId, periodId, students);
    this.writeConduiteSheet(conduiteWs, students, conduiteScores);

    const buffer = Buffer.from(await workbook.xlsx.writeBuffer());
    const trimesterPart = await this.trimesterSlug(periodId, academicYearId, tenantId);
    const filename = `notes-${trimesterPart}-${this.classSlug(schoolClass.name)}.xlsx`;
    this.logger.log(`[EducMasterExport] Secondaire OK — ${filename} (${students.length} élèves, ${sortedSubjects.length} matières)`);
    return { buffer, filename };
  }

  // ════════════════════════════════════════════════════════════════════════
  // PRIMAIRE — un fichier par classe + type d'évaluation
  // ════════════════════════════════════════════════════════════════════════

  async generatePrimaireNotes(
    tenantId: string,
    academicYearId: string,
    classId: string,
    kind: PrimaireExportKind,
  ): Promise<NotesExportResult> {
    const schoolClass = await this.prisma.class.findUnique({
      where: { id: classId },
      select: { id: true, name: true },
    });
    if (!schoolClass) {
      throw new NotFoundException(`Classe ${classId} introuvable`);
    }

    const students = await this.loadClassStudents(tenantId, academicYearId, classId);
    if (students.length === 0) {
      throw new BadRequestException(
        `Aucun élève actif trouvé dans la classe « ${schoolClass.name} » pour cette année scolaire.`,
      );
    }

    // ── Résolution (période, type d'évaluation) selon le kind demandé ──
    //    formative = mensuelle 1 du T1 ; sommative 1/2/3 = certificative du T1/T2/T3.
    const periods = await this.prisma.academicPeriod.findMany({
      where: { tenantId, academicYearId },
      orderBy: { periodOrder: 'asc' },
      select: { id: true, name: true, periodOrder: true },
    }).catch(() => []);
    const trimesterIndex = kind === 'formative' || kind === 'sommative1' ? 0 : kind === 'sommative2' ? 1 : 2;
    const period = this.resolveTrimester(periods, trimesterIndex);
    if (!period) {
      throw new BadRequestException(
        `Aucun trimestre ${trimesterIndex + 1} trouvé pour cette année scolaire — vérifiez les périodes paramétrées.`,
      );
    }

    // Codes attendus : EM1 pour la formative, EC pour les sommatives.
    // Tolérance : si le code système est absent, on retombe sur le nom du type.
    const wantedCodes = kind === 'formative' ? EM1_CODES : EC_CODES;
    const wantedNameFragments = kind === 'formative' ? ['mensuelle'] : ['certificative'];

    // ── Évaluations VALIDATED du trimestre concerné (piste FR) ──
    const enrollments = await this.prisma.studentEnrollment.findMany({
      where: {
        tenantId,
        academicYearId,
        OR: [{ classId }, { academicClassId: classId }],
        ...officialEnrollmentStatusFilter(),
      },
      select: { classId: true },
    }).catch(() => []);
    const classIdsForEvaluations = Array.from(new Set([classId, ...enrollments.map(e => e.classId).filter((id): id is string => id !== null)]));

    const evaluations = await this.prisma.evaluation.findMany({
      where: {
        tenantId,
        academicYearId,
        periodId: period.id,
        status: 'VALIDATED',
        classId: { in: classIdsForEvaluations },
      },
      select: {
        id: true,
        subjectId: true,
        language: true,
        createdAt: true,
        subject: { select: { id: true, name: true, code: true } },
        evaluationType: { select: { code: true, name: true } },
      },
    }).catch(() => []);

    let frEvaluations = evaluations.filter(ev => !ev.language || ev.language === 'FR');
    if (frEvaluations.length === 0 && evaluations.length > 0) {
      frEvaluations = evaluations;
      this.logger.warn('[EducMasterExport] Aucune évaluation FR — fallback miroir sur toutes les évaluations.');
    }

    // Une évaluation par matière : celles dont le type correspond au kind.
    const evalBySubject = new Map<string, { evalId: string; createdAt: number; subject: { id: string; name: string; code: string | null } }>();
    for (const ev of frEvaluations) {
      const code = (ev.evaluationType?.code || '').toUpperCase();
      const name = (ev.evaluationType?.name || '').toLowerCase();
      const isMatch =
        wantedCodes.includes(code) ||
        wantedNameFragments.some(f => name.includes(f));
      if (!isMatch || !ev.subject) continue;
      const existing = evalBySubject.get(ev.subjectId);
      const evTime = new Date(ev.createdAt).getTime();
      // En cas de doublon, garder la plus récente.
      if (!existing || evTime > existing.createdAt) {
        evalBySubject.set(ev.subjectId, { evalId: ev.id, createdAt: evTime, subject: ev.subject });
      }
    }

    if (evalBySubject.size === 0) {
      throw new BadRequestException(
        `Aucune évaluation ${kind === 'formative' ? "« Évaluation mensuelle 1 » (formative)" : '« Évaluation certificative »'} VALIDATED trouvée pour la classe « ${schoolClass.name} » au ${period.name}. ` +
        `Générez et validez d'abord les notes de cette évaluation dans l'onglet Saisie des notes / Validation.`,
      );
    }

    // ── Notes avec CM (/18) et CP (/2) stockés dans Grade.comment (JSON) ──
    const evalIds = Array.from(evalBySubject.values()).map(v => v.evalId);
    const grades = await this.prisma.grade.findMany({
      where: { evaluationId: { in: evalIds }, studentId: { in: students.map(s => s.id) } },
      select: { studentId: true, evaluationId: true, score: true, isAbsent: true, comment: true },
    }).catch(() => []);

    // (studentId|evaluationId) → { cm, cp } — parsing identique à grades.service
    const cmCpByEvalStudent = new Map<string, { cm: number | null; cp: number | null }>();
    const gradeScoreByEvalStudent = new Map<string, number | null>();
    for (const g of grades) {
      if (g.isAbsent) continue;
      let cm: number | null = null;
      let cp: number | null = null;
      const comment = g.comment ?? '';
      if (comment && comment.startsWith('{') && comment.includes('"cm"')) {
        try {
          const parsed = JSON.parse(comment);
          cm = parsed.cm ?? null;
          cp = parsed.cp ?? null;
        } catch { /* JSON invalide → garder les nulls */ }
      }
      cmCpByEvalStudent.set(`${g.studentId}|${g.evaluationId}`, { cm, cp });
      gradeScoreByEvalStudent.set(`${g.studentId}|${g.evaluationId}`, g.score !== null ? Number(g.score) : null);
    }

    // ── Colonnes matières : ordre canonique du template, inconnues à la fin ──
    const subjects = Array.from(evalBySubject.values()).map(v => v.subject);
    const orderedSubjects = this.orderPrimaireSubjects(subjects);

    // ── Construction de la feuille unique « Notes - {Classe} » ──
    const workbook = new ExcelJS.Workbook();
    workbook.creator = 'Academia Helm';
    workbook.created = new Date();
    const ws = workbook.addWorksheet(this.uniqueSheetName(
      `Notes - ${schoolClass.name}`.substring(0, 31),
      new Set<string>(),
    ));
    this.writePrimaireSheet(ws, students, orderedSubjects, evalBySubject, cmCpByEvalStudent, gradeScoreByEvalStudent);

    const buffer = Buffer.from(await workbook.xlsx.writeBuffer());
    const kindSlug = kind === 'formative' ? 'formative' : `sommative-${kind.replace('sommative', '')}`;
    const filename = `note-evaluation-${kindSlug}-${this.classSlug(schoolClass.name)}.xlsx`;
    this.logger.log(`[EducMasterExport] Primaire OK — ${filename} (${students.length} élèves, ${orderedSubjects.length} matières, ${period.name})`);
    return { buffer, filename };
  }

  // ════════════════════════════════════════════════════════════════════════
  // HELPERS
  // ════════════════════════════════════════════════════════════════════════

  /** Élèves actifs de la classe, triés Nom puis Prénoms (ordre alphabétique). */
  private async loadClassStudents(
    tenantId: string,
    academicYearId: string,
    classId: string,
  ): Promise<StudentRow[]> {
    const enrollments = await this.prisma.studentEnrollment.findMany({
      where: {
        tenantId,
        academicYearId,
        OR: [{ classId }, { academicClassId: classId }],
        ...officialEnrollmentStatusFilter(),
      },
      select: {
        studentId: true,
        student: {
          select: {
            id: true,
            firstName: true,
            lastName: true,
            educMasterMatricule: true,
          },
        },
      },
    }).catch(() => []);

    const seen = new Set<string>();
    const students: StudentRow[] = [];
    for (const e of enrollments) {
      if (!e.student || seen.has(e.student.id)) continue;
      seen.add(e.student.id);
      students.push({
        id: e.student.id,
        nom: (e.student.lastName || '').trim(),
        prenoms: (e.student.firstName || '').trim(),
        educMasterMatricule: (e.student.educMasterMatricule || '').trim(),
      });
    }
    students.sort((a, b) => {
      const nomCmp = a.nom.localeCompare(b.nom, 'fr', { sensitivity: 'base' });
      if (nomCmp !== 0) return nomCmp;
      return a.prenoms.localeCompare(b.prenoms, 'fr', { sensitivity: 'base' });
    });
    return students;
  }

  /**
   * Conduite par élève — MÊME logique que l'onglet Bulletin (web) :
   *   GET /discipline/conduct/students-batch → conduct_ledger.conductFinal si
   *   ledger, sinon max(0, baseline − Σ points déduits des sanctions actives
   *   du trimestre). Baseline = ConductSetting.conductReference (défaut 17).
   */
  private async loadConduiteScores(
    tenantId: string,
    academicYearId: string,
    classId: string,
    periodId: string,
    students: StudentRow[],
  ): Promise<Map<string, number | null>> {
    const out = new Map<string, number | null>();

    const conductSettings = await this.prisma.conductSetting.findFirst({
      where: { tenantId, academicYearId },
      orderBy: { createdAt: 'desc' },
    }).catch(() => null);
    const baseline = conductSettings ? Number(conductSettings.conductReference) : 17;

    const studentIds = students.map(s => s.id);
    if (studentIds.length === 0) return out;

    // conduct_ledger.quarterId stocke en réalité l'AcademicPeriod.id (voir
    // DisciplineController.getStudentsConductBatch — même convention).
    const ledgerRows = await this.prisma.conductLedger.findMany({
      where: { tenantId, quarterId: periodId, studentId: { in: studentIds } },
      select: { studentId: true, conductFinal: true, totalPointsDeducted: true },
    }).catch(() => []);
    const ledgerByStudent = new Map(ledgerRows.map(l => [l.studentId, l]));

    const sanctions = await this.prisma.sanction.findMany({
      where: { tenantId, academicYearId, status: 'ACTIVE', studentId: { in: studentIds } },
      select: { studentId: true, pointsDeducted: true, quarterId: true },
    }).catch(() => []);
    const pointsByStudent = new Map<string, number>();
    for (const s of sanctions) {
      if (periodId && s.quarterId && s.quarterId !== periodId) continue;
      pointsByStudent.set(s.studentId, (pointsByStudent.get(s.studentId) || 0) + (Number(s.pointsDeducted) || 0));
    }

    for (const s of students) {
      const ledger = ledgerByStudent.get(s.id);
      if (ledger) {
        out.set(s.id, Number(ledger.conductFinal) || null);
      } else {
        const totalPoints = pointsByStudent.get(s.id) || 0;
        out.set(s.id, Math.max(0, baseline - totalPoints));
      }
    }
    return out;
  }

  /**
   * Feuille primaire « Notes - {Classe} » — layout EXACT du template officiel :
   *   Ligne 1-2 : Matricule | Nom | Prénoms fusionnés sur 2 lignes, puis les
   *   matières fusionnées par paires de colonnes ; ligne 2 : sous chaque
   *   matière « Note obtenue » | « Note perfectionnement ».
   */
  private writePrimaireSheet(
    ws: ExcelJS.Worksheet,
    students: StudentRow[],
    orderedSubjects: Array<{ subject: { id: string; name: string; code: string | null }; templateLabel: string }>,
    evalBySubject: Map<string, { evalId: string; createdAt: number; subject: { id: string; name: string; code: string | null } }>,
    cmCpByEvalStudent: Map<string, { cm: number | null; cp: number | null }>,
    gradeScoreByEvalStudent: Map<string, number | null>,
  ): void {
    // Ligne 1-2 : identités fusionnées (A1:A2, B1:B2, C1:C2) puis matières par paires.
    ws.mergeCells('A1:A2'); ws.getCell('A1').value = 'Matricule';
    ws.mergeCells('B1:B2'); ws.getCell('B1').value = 'Nom';
    ws.mergeCells('C1:C2'); ws.getCell('C1').value = 'Prénoms';
    let col = 4;
    const subjectStartCols = new Map<string, number>(); // subjectId → colonne « Note obtenue »
    for (const s of orderedSubjects) {
      const start = col;
      ws.mergeCells(1, start, 1, start + 1);
      ws.getCell(1, start).value = s.templateLabel;
      ws.getCell(2, start).value = 'Note obtenue';
      ws.getCell(2, start + 1).value = 'Note perfectionnement';
      subjectStartCols.set(s.subject.id, start);
      col += 2;
    }
    for (let c = 1; c < col; c++) {
      ws.getCell(1, c).font = { ...TEMPLATE_FONT };
      ws.getCell(2, c).font = { ...TEMPLATE_FONT };
    }

    // Données : élèves triés alphabétiquement, CM → Note obtenue, CP → Note perfectionnement.
    for (let i = 0; i < students.length; i++) {
      const student = students[i];
      const row = 3 + i;
      ws.getCell(row, 1).value = student.educMasterMatricule || null;
      ws.getCell(row, 2).value = student.nom || null;
      ws.getCell(row, 3).value = student.prenoms || null;
      ws.getCell(row, 1).font = { ...TEMPLATE_FONT };
      ws.getCell(row, 2).font = { ...TEMPLATE_FONT };
      ws.getCell(row, 3).font = { ...TEMPLATE_FONT };
      for (const s of orderedSubjects) {
        const startCol = subjectStartCols.get(s.subject.id)!;
        const evalEntry = evalBySubject.get(s.subject.id);
        if (!evalEntry) continue;
        const pair = cmCpByEvalStudent.get(`${student.id}|${evalEntry.evalId}`);
        if (!pair) continue;
        // ⭐ Rappel direction : « Note obtenue » = note CM de l'application,
        //    « Note perfectionnement » = note CP. Fallback : si CM absent mais
        //    score présent, on écrit le score dans Note obtenue.
        if (pair.cm !== null && pair.cm !== undefined) {
          ws.getCell(row, startCol).value = Math.round(pair.cm * 100) / 100;
        } else {
          // Fallback score brut (cm non saisi) — évite une colonne vide.
          const scoreRaw = gradeScoreByEvalStudent.get(`${student.id}|${evalEntry.evalId}`);
          if (scoreRaw !== undefined && scoreRaw !== null) {
            ws.getCell(row, startCol).value = Math.round(scoreRaw * 100) / 100;
          }
        }
        if (pair.cp !== null && pair.cp !== undefined) {
          ws.getCell(row, startCol + 1).value = Math.round(pair.cp * 100) / 100;
        }
        ws.getCell(row, startCol).font = { ...TEMPLATE_FONT };
        ws.getCell(row, startCol + 1).font = { ...TEMPLATE_FONT };
      }
    }
  }

  /** Feuille secondaire : Matricule | Nom | Prénoms | Moy. interro | Devoir 1 | Devoir 2. */
  private writeSecondaireSheet(
    ws: ExcelJS.Worksheet,
    students: StudentRow[],
    subjectId: string,
    subjectGradeMap: Map<string, number | null>,
    interroCodes: string[],
    devoirCodes: string[],
  ): void {
    const headers = ['Matricule', 'Nom', 'Prénoms', 'Moy. interro', 'Devoir 1', 'Devoir 2'];
    headers.forEach((h, idx) => {
      const cell = ws.getCell(1, idx + 1);
      cell.value = h;
      cell.font = { ...TEMPLATE_FONT };
    });
    ws.getColumn(1).width = COL_WIDTH_A;
    ws.getColumn(2).width = COL_WIDTH_B;
    ws.getColumn(3).width = 14;
    ws.getColumn(4).width = COL_WIDTH_D;
    ws.getColumn(5).width = COL_WIDTH_D;
    ws.getColumn(6).width = COL_WIDTH_D;

    const pick = (studentId: string, codes: string[]): number | null => {
      for (const code of codes) {
        const v = subjectGradeMap.get(`${studentId}|${subjectId}|${code}`);
        if (v !== undefined && v !== null) return v;
      }
      return null;
    };

    for (let i = 0; i < students.length; i++) {
      const s = students[i];
      const row = 2 + i;
      ws.getCell(row, 1).value = s.educMasterMatricule || null;
      ws.getCell(row, 2).value = s.nom || null;
      ws.getCell(row, 3).value = s.prenoms || null;

      // Moy. interro = (INT1 + INT2) / 2 — si une seule interrogation existe,
      // elle seule (même calcul que l'onglet Bulletin secondaire).
      const intCodes = interroCodes.filter(c => c.endsWith('1'));
      const int2Codes = interroCodes.filter(c => c.endsWith('2'));
      const int1 = pick(s.id, intCodes);
      const int2 = pick(s.id, int2Codes);
      let moyInterro: number | null = null;
      if (int1 !== null && int2 !== null) moyInterro = (int1 + int2) / 2;
      else if (int1 !== null) moyInterro = int1;
      else if (int2 !== null) moyInterro = int2;

      if (moyInterro !== null) ws.getCell(row, 4).value = Math.round(moyInterro * 100) / 100;
      const ds1 = pick(s.id, devoirCodes.filter(c => c.endsWith('1') || c === 'DS'));
      const ds2 = pick(s.id, devoirCodes.filter(c => c.endsWith('2')));
      if (ds1 !== null) ws.getCell(row, 5).value = ds1;
      if (ds2 !== null) ws.getCell(row, 6).value = ds2;

      for (let c = 1; c <= 6; c++) ws.getCell(row, c).font = { ...TEMPLATE_FONT };
    }
  }

  /** Feuille conduite secondaire : Matricule | Nom | Prénoms | Moy. (template exact). */
  private writeConduiteSheet(
    ws: ExcelJS.Worksheet,
    students: StudentRow[],
    conduiteScores: Map<string, number | null>,
  ): void {
    const headers = ['Matricule', 'Nom', 'Prénoms', 'Moy.'];
    headers.forEach((h, idx) => {
      const cell = ws.getCell(1, idx + 1);
      cell.value = h;
      cell.font = { ...TEMPLATE_FONT };
    });
    ws.getColumn(1).width = COL_WIDTH_A;
    ws.getColumn(2).width = COL_WIDTH_B;
    ws.getColumn(3).width = 14;
    ws.getColumn(4).width = COL_WIDTH_D;

    for (let i = 0; i < students.length; i++) {
      const s = students[i];
      const row = 2 + i;
      ws.getCell(row, 1).value = s.educMasterMatricule || null;
      ws.getCell(row, 2).value = s.nom || null;
      ws.getCell(row, 3).value = s.prenoms || null;
      const score = conduiteScores.get(s.id);
      if (score !== null && score !== undefined) {
        ws.getCell(row, 4).value = Math.round(score * 100) / 100;
      }
      for (let c = 1; c <= 4; c++) ws.getCell(row, c).font = { ...TEMPLATE_FONT };
    }
  }

  /** Résout le trimestre d'index i (0/1/2) : periodOrder puis chiffre dans le nom. */
  private resolveTrimester(
    periods: Array<{ id: string; name: string; periodOrder: number }>,
    index: number,
  ): { id: string; name: string; periodOrder: number } | null {
    if (periods.length === 0) return null;
    const wanted = index + 1;
    // 1. periodOrder exact
    const byOrder = periods.find(p => p.periodOrder === wanted);
    if (byOrder) return byOrder;
    // 2. chiffre dans le nom (même heuristique que le bulletin web : name.match(/(\d+)/))
    const byName = periods.find(p => {
      const m = (p.name || '').match(/(\d+)/);
      return m && Number(m[1]) === wanted;
    });
    if (byName) return byName;
    // 3. fallback positionnel
    return periods[index] || null;
  }

  /**
   * Ordonne les matières primaire selon l'ordre canonique du template
   * (Dictée, Math, Expresion écrite, Compréhension de l'écrit, EST, ES,
   * EA (Oral), EA (Déssin/Couture), EPS) ; les matières non reconnues sont
   * ajoutées à la fin avec leur nom.
   */
  private orderPrimaireSubjects(
    subjects: Array<{ id: string; name: string; code: string | null }>,
  ): Array<{ subject: { id: string; name: string; code: string | null }; templateLabel: string }> {
    const used = new Set<string>();
    const out: Array<{ subject: { id: string; name: string; code: string | null }; templateLabel: string }> = [];

    const norm = (v: string) => (v || '')
      .normalize('NFD').replace(/[\u0300-\u036f]/g, '')
      .toLowerCase().trim();

    for (const tpl of PRIMAIRE_TEMPLATE_SUBJECTS) {
      const match = subjects.find(s => {
        if (used.has(s.id)) return false;
        const nName = norm(s.name);
        const nCode = norm(s.code || '');
        return tpl.patterns.some(p => {
          const np = norm(p);
          return nName.includes(np) || nName === np || nCode === np;
        });
      });
      if (match) {
        used.add(match.id);
        out.push({ subject: match, templateLabel: tpl.label });
      }
    }
    // Matières non reconnues (ordre alphabétique) à la fin.
    for (const s of subjects.filter(x => !used.has(x.id)).sort((a, b) => a.name.localeCompare(b.name, 'fr'))) {
      out.push({ subject: s, templateLabel: s.name });
    }
    return out;
  }

  /** Slug trimestriel pour le nom de fichier : notes-premier-trimestre-…. */
  private async trimesterSlug(periodId: string, academicYearId: string, tenantId: string): Promise<string> {
    // Chargé à la volée (1 requête) — le nom de fichier doit refléter la période.
    return this.prisma.academicPeriod.findFirst({
      where: { id: periodId, tenantId, academicYearId },
      select: { name: true, periodOrder: true },
    }).then((p) => {
      if (p) {
        const m = (p.name || '').match(/(\d+)/);
        const n = m ? Number(m[1]) : p.periodOrder;
        if (n === 1) return 'premier-trimestre';
        if (n === 2) return 'deuxieme-trimestre';
        if (n === 3) return 'troisieme-trimestre';
      }
      return `trimestre-${periodId.substring(0, 6)}`;
    }).catch(() => `trimestre-${periodId.substring(0, 6)}`);
  }

  /** Slug de classe pour le nom de fichier (sans accents, alphanum + tirets). */
  private classSlug(name: string): string {
    return (name || 'classe')
      .normalize('NFD').replace(/[\u0300-\u036f]/g, '')
      .replace(/[^a-zA-Z0-9]+/g, '-')
      .replace(/^-+|-+$/g, '')
      .substring(0, 40) || 'classe';
  }

  /** Nom de feuille Excel valide (31 chars max, sans []:*?/\, unique). */
  private sanitizeSheetName(name: string): string {
    const clean = (name || 'Matiere')
      .replace(/[[\]:*?/\\]/g, ' ')
      .replace(/\s+/g, ' ')
      .trim()
      .toUpperCase()
      .substring(0, 31);
    return clean || 'MATIERE';
  }

  /** Garantit l'unicité des noms de feuilles dans le classeur. */
  private uniqueSheetName(base: string, used: Set<string>): string {
    let name = base;
    let i = 2;
    while (used.has(name.toUpperCase())) {
      const suffix = ` (${i++})`;
      name = base.substring(0, 31 - suffix.length) + suffix;
    }
    used.add(name.toUpperCase());
    return name;
  }
}
