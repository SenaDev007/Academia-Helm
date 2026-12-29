/**
 * ============================================================================
 * RETAKES SERVICE — Rattrapage absence/maladie (demande promoteur, 2026-12-12)
 * ============================================================================
 *
 * Nouvel onglet « Rattrapage » du module Examens (juste après Déverrouillage,
 * web + mobile), organisé comme la Saisie des notes : trimestres → classes →
 * évaluations → fiche adaptée au niveau (maternelle TS/S/PS, primaire CM/CP,
 * secondaire /20) et à la piste linguistique (FR/EN).
 *
 * Éligibilité : seuls les élèves marqués ABSENT/SICK (grades.isAbsent=true)
 * sur l'évaluation ORIGINALE apparaissent dans la fiche de rattrapage de leur
 * classe.
 *
 * Cycle de vie :
 *  1. Saisie enseignant  → POST /retakes/evaluation/:id/bulk (DRAFT)
 *  2. Validation directe → PATCH /retakes/evaluation/:id/validate (enseignant,
 *     SANS demande de déverrouillage) : les retakes passent VALIDATED et la
 *     note est REPORTÉE dans le Grade ORIGINAL (score renseigné, isAbsent=false,
 *     absenceType=null) → Registre / Bulletins / Récap / Conseils / Promotion
 *     se mettent à jour automatiquement (ils relisent la table grades).
 *  3. Après validation : fiche VERROUILLÉE — toute modification passe par
 *     PATCH /retakes/evaluation/:id/admin-update, réservée à l'ADMINISTRATION
 *     (permission exams.validate — direction uniquement), qui réapplique
 *     instantanément les valeurs au Grade original.
 *
 * La trace de l'absence initiale est préservée : les retakes stockent
 * originalAbsenceType et le Grade original n'est jamais écrasé par une
 * absence du rattrapage (élève encore ABSENT/SICK au rattrapage → grade
 * original inchangé).
 * ============================================================================
 */

import { BadRequestException, Injectable, NotFoundException } from '@nestjs/common';
import { PrismaService } from '../../../database/prisma.service';
import { AcademicAuditService } from './academic-audit.service';
import { isEpsSubject, isSportInapte } from '../../../common/utils/eps-subject.util';

/** Statuts d'inscription acceptés — miroir exact de GradesService.getGradingSheet. */
const ENROLLMENT_STATUSES = [
  'ACTIVE', 'ADMITTED', 'ENROLLED', 'PRE_REGISTERED',
  'RE_ENROLLED', 'VALIDATED', 'CONFIRMED', 'PENDING',
] as const;

@Injectable()
export class RetakesService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AcademicAuditService,
  ) {}

  // ──────────────────────────────────────────────────────────────────────────
  // GET /retakes/eligible-counts?ids=id1,id2 — compte d'élèves éligibles
  // (ABSENT/SICK en session normale) par évaluation. Alimente les badges des
  // cartes classes/évaluations des étapes 1-2 de l'onglet Rattrapage.
  // ──────────────────────────────────────────────────────────────────────────
  async eligibleCounts(evaluationIds: string[], tenantId: string): Promise<Record<string, number>> {
    if (!evaluationIds.length) return {};
    const grades = await this.prisma.grade.findMany({
      where: { tenantId, evaluationId: { in: evaluationIds }, isAbsent: true },
      select: { evaluationId: true, studentId: true },
    });
    const counts: Record<string, number> = {};
    for (const id of evaluationIds) counts[id] = 0;
    // ⭐ 2026-12-29 — Les élèves INAPTES au sport ne sont pas éligibles au
    // rattrapage d'une évaluation EPS (ils ne peuvent pas être notés en EPS).
    const [evalRows, studentRows] = await Promise.all([
      this.prisma.evaluation.findMany({
        where: { id: { in: evaluationIds }, tenantId },
        select: { id: true, subject: { select: { code: true, name: true, abbreviation: true } } },
      }),
      this.prisma.student.findMany({
        where: { id: { in: Array.from(new Set(grades.map((g) => g.studentId))) } },
        select: { id: true, sportAptitude: true },
      }),
    ]);
    const epsEvalIds = new Set(evalRows.filter((e) => isEpsSubject(e.subject)).map((e) => e.id));
    const inapteIds = new Set(studentRows.filter((s) => isSportInapte(s.sportAptitude)).map((s) => s.id));
    for (const g of grades) {
      if (epsEvalIds.has(g.evaluationId) && inapteIds.has(g.studentId)) continue;
      if (g.evaluationId) counts[g.evaluationId] = (counts[g.evaluationId] ?? 0) + 1;
    }
    return counts;
  }

  // ──────────────────────────────────────────────────────────────────────────
  // GET /retakes/evaluations?ids=id1,id2 — fiche(s) de rattrapage par
  // évaluation : SEULS les élèves marqués ABSENT/SICK en session normale.
  // ──────────────────────────────────────────────────────────────────────────
  async getRetakeSheetsBatch(evaluationIds: string[], tenantId: string) {
    if (!evaluationIds.length) return {};

    const evaluations = await this.prisma.evaluation.findMany({
      where: { id: { in: evaluationIds }, tenantId },
      include: {
        class: { select: { id: true, name: true, schoolLevelId: true } },
        subject: { select: { code: true, name: true, abbreviation: true } },
      },
    });
    if (!evaluations.length) return {};

    // ── Effectifs : 2 sources fusionnées (miroir getGradingSheet), requêtes
    //    groupées par année académique pour éviter le fan-out N+1.
    const rosterByClass = await this.loadRosters(evaluations, tenantId);

    // ── Notes ORIGINALES (session normale) + retakes existants : 2 requêtes.
    const [originalGrades, retakes] = await Promise.all([
      this.prisma.grade.findMany({
        where: { tenantId, evaluationId: { in: evaluationIds } },
        select: {
          evaluationId: true, studentId: true, score: true, qualitativeCode: true,
          isAbsent: true, absenceType: true, status: true, maxScore: true,
        },
      }),
      this.prisma.evaluationRetake.findMany({
        where: { tenantId, evaluationId: { in: evaluationIds } },
      }),
    ]);

    const gradeByKey = new Map<string, any>();
    for (const g of originalGrades) gradeByKey.set(`${g.evaluationId}:${g.studentId}`, g);
    const retakeByKey = new Map<string, any>();
    for (const r of retakes) retakeByKey.set(`${r.evaluationId}:${r.studentId}`, r);

    const result: Record<string, any> = {};
    for (const ev of evaluations) {
      const roster = rosterByClass.get(ev.classId) ?? [];
      const rows: any[] = [];
      for (const student of roster) {
        const original = gradeByKey.get(`${ev.id}:${student.id}`);
        if (!original?.isAbsent) continue; // ⭐ éligibilité : ABSENT/SICK en session normale
        // ⭐ 2026-12-29 — Un élève INAPTE au sport n'est jamais éligible au
        // rattrapage d'une évaluation EPS (aucune note ne peut exister).
        if (isEpsSubject((ev as any).subject) && isSportInapte((student as any).sportAptitude)) continue;
        const retake = retakeByKey.get(`${ev.id}:${student.id}`) ?? null;
        rows.push({
          studentId: student.id,
          studentName: student.fullName,
          matricule: student.matricule,
          // ⭐ 2026-12-29 — Aptitude sportive (affichage défensif « INAPTE »)
          sportAptitude: (student as any).sportAptitude ?? null,
          // Absence constatée en session NORMALE (motif d'éligibilité)
          isAbsent: true,
          absenceType: original.absenceType ?? 'ABSENT',
          retake: retake
            ? {
                score: retake.score,
                cm: retake.cm,
                cp: retake.cp,
                qualitativeCode: retake.qualitativeCode,
                isAbsent: retake.isAbsent,
                absenceType: retake.absenceType,
                comment: retake.comment,
                maxScore: retake.maxScore,
                status: retake.status,
                validatedAt: retake.validatedAt,
              }
            : null,
        });
      }
      rows.sort((a, b) => String(a.studentName).localeCompare(String(b.studentName)));
      result[ev.id] = {
        evaluationId: ev.id,
        title: ev.title,
        status: ev.status,
        maxScore: ev.maxScore,
        coefficient: ev.coefficient,
        classId: ev.classId,
        className: ev.class?.name ?? null,
        schoolLevelId: ev.class?.schoolLevelId ?? null,
        subjectId: ev.subjectId,
        rows,
      };
    }
    return result;
  }

  /** Effectifs par classe (ClassStudent ∪ StudentEnrollment, dédupliqués). */
  private async loadRosters(
    evaluations: Array<{ classId: string | null; academicYearId: string }>,
    tenantId: string,
  ): Promise<Map<string, Array<{ id: string; fullName: string; matricule: string | null; sportAptitude: string | null }>>> {
    const rosterByClass = new Map<string, Map<string, { id: string; fullName: string; matricule: string | null; sportAptitude: string | null }>>();
    const classIds = Array.from(new Set(evaluations.map((e) => e.classId).filter(Boolean))) as string[];
    if (!classIds.length) return new Map();
    for (const cid of classIds) rosterByClass.set(cid, new Map());

    const addToClass = (classId: string | null | undefined, s: any) => {
      if (!classId || !s || !rosterByClass.has(classId)) return;
      const map = rosterByClass.get(classId)!;
      if (map.has(s.id)) return; // déduplication intra-classe (2 sources)
      map.set(s.id, {
        id: s.id,
        fullName: `${s.lastName ?? ''} ${s.firstName ?? ''}`.trim(),
        matricule: s.matricule ?? null,
        sportAptitude: (s as any).sportAptitude ?? null,
      });
    };

    // Source 1 : ClassStudent (relation directe classe → élève)
    try {
      const cs = await this.prisma.classStudent.findMany({
        where: { classId: { in: classIds }, student: { isActive: true } },
        include: { student: true },
      });
      for (const row of cs) addToClass(row.classId, row.student);
    } catch (e: any) {
      console.warn('[Retakes] ClassStudent fetch failed:', e?.message);
    }

    // Source 2 : StudentEnrollment (groupé par année académique)
    const byYear = new Map<string, Set<string>>();
    for (const ev of evaluations) {
      if (!ev.classId) continue;
      const set = byYear.get(ev.academicYearId) ?? new Set<string>();
      set.add(ev.classId);
      byYear.set(ev.academicYearId, set);
    }
    for (const [yearId, cids] of byYear.entries()) {
      try {
        const enrollments = await this.prisma.studentEnrollment.findMany({
          where: {
            classId: { in: Array.from(cids) },
            tenantId,
            academicYearId: yearId,
            status: { in: ENROLLMENT_STATUSES as unknown as string[] },
            student: { isActive: true },
          },
          include: { student: true },
        });
        for (const row of enrollments) addToClass(row.classId, row.student);
      } catch (e: any) {
        console.warn('[Retakes] StudentEnrollment fetch failed:', e?.message);
      }
    }

    const result = new Map<string, Array<{ id: string; fullName: string; matricule: string | null; sportAptitude: string | null }>>();
    for (const [cid, map] of rosterByClass.entries()) result.set(cid, Array.from(map.values()));
    return result;
  }

  // ──────────────────────────────────────────────────────────────────────────
  // POST /retakes/evaluation/:id/bulk — saisie enseignant (DRAFT).
  // Refusé si le rattrapage de cette évaluation est déjà VALIDATED (fiche
  // verrouillée → administration seule).
  // ──────────────────────────────────────────────────────────────────────────
  async bulkSave(tenantId: string, evaluationId: string, retakes: any[]) {
    const evaluation = await this.prisma.evaluation.findFirst({
      where: { id: evaluationId, tenantId },
      include: {
        class: { select: { id: true, schoolLevelId: true } },
        subject: { select: { code: true, name: true, abbreviation: true } },
      },
    });
    if (!evaluation) throw new NotFoundException('Evaluation not found');

    await this.assertNotValidated(tenantId, evaluationId);

    const students = await this.prisma.student.findMany({
      where: { id: { in: retakes.map((r) => r.studentId).filter(Boolean) } },
      select: { id: true, sportAptitude: true },
    });
    const validStudentIds = new Set(students.map((s) => s.id));

    // Absence originale (autorité) : le motif d'éligibilité est ce que la
    // session normale a constaté, pas ce que le client envoie.
    const originals = await this.prisma.grade.findMany({
      where: { tenantId, evaluationId, isAbsent: true },
      select: { studentId: true, absenceType: true },
    });
    const originalAbsence = new Map<string, string>();
    for (const g of originals) {
      originalAbsence.set(g.studentId, g.absenceType ?? 'ABSENT');
    }

    const buildUpsert = (r: any) => {
      const absenceType = r.absenceType === 'SICK' || r.absenceType === 'ABSENT'
        ? r.absenceType
        : (r.isAbsent ? 'ABSENT' : null);
      const originalType = originalAbsence.get(r.studentId) ?? r.originalAbsenceType ?? null;
      return this.prisma.evaluationRetake.upsert({
        where: {
          tenantId_evaluationId_studentId_retake: { tenantId, evaluationId, studentId: r.studentId },
        },
        update: {
          score: r.score ?? null,
          maxScore: r.maxScore ?? evaluation.maxScore ?? 20,
          cm: r.cm ?? null,
          cp: r.cp ?? null,
          qualitativeCode: r.qualitativeCode ?? null,
          isAbsent: r.isAbsent || false,
          absenceType,
          originalAbsenceType: originalType,
          comment: r.comment ?? null,
          status: 'DRAFT',
          updatedAt: new Date(),
        },
        create: {
          tenantId,
          academicYearId: evaluation.academicYearId,
          evaluationId,
          studentId: r.studentId,
          classId: evaluation.classId,
          subjectId: evaluation.subjectId,
          score: r.score ?? null,
          maxScore: r.maxScore ?? evaluation.maxScore ?? 20,
          cm: r.cm ?? null,
          cp: r.cp ?? null,
          qualitativeCode: r.qualitativeCode ?? null,
          isAbsent: r.isAbsent || false,
          absenceType,
          originalAbsenceType: originalType,
          comment: r.comment ?? null,
          status: 'DRAFT',
        },
      });
    };

    // ⭐ 2026-12-29 — Rattrapage EPS d'un élève inapte : jamais enregistré
    // (le serveur et l'UI excluent déjà ; garde ultime ici).
    const epsEvaluation = isEpsSubject((evaluation as any).subject);
    const inapteIds = new Set(students.filter((s: any) => isSportInapte(s.sportAptitude)).map((s: any) => s.id));
    const eligible = retakes.filter((r) =>
      validStudentIds.has(r.studentId) && !(epsEvaluation && inapteIds.has(r.studentId)),
    );
    const saved = await this.prisma.$transaction(eligible.map((r) => buildUpsert(r)));

    this.traceAudit(tenantId, evaluation.academicYearId, 'RETAKE_SAVED', evaluationId,
      null, { count: eligible.length }, null);
    return saved;
  }

  // ──────────────────────────────────────────────────────────────────────────
  // PATCH /retakes/evaluation/:id/validate — VALIDATION ENSEIGNANTE DIRECTE
  // (aucune demande de déverrouillage) : retakes → VALIDATED + REPORT de la
  // note dans le Grade ORIGINAL (registre/bulletins auto).
  // ──────────────────────────────────────────────────────────────────────────
  async validate(tenantId: string, evaluationId: string, userId?: string) {
    const evaluation = await this.prisma.evaluation.findFirst({
      where: { id: evaluationId, tenantId },
      include: { class: { select: { id: true, schoolLevelId: true } } },
    });
    if (!evaluation) throw new NotFoundException('Evaluation not found');

    const retakes = await this.prisma.evaluationRetake.findMany({
      where: { tenantId, evaluationId, status: 'DRAFT' },
    });
    if (!retakes.length) {
      const anyValidated = await this.prisma.evaluationRetake.findFirst({
        where: { tenantId, evaluationId, status: 'VALIDATED' },
      });
      throw new BadRequestException(
        anyValidated
          ? 'Le rattrapage de cette évaluation est déjà validé. Seule l\'administration peut le modifier.'
          : 'Aucune note de rattrapage à valider pour cette évaluation.',
      );
    }

    // Notes ORIGINALES à reporter (une ligne grade par élève absent).
    const originals = await this.prisma.grade.findMany({
      where: { tenantId, evaluationId },
      select: { studentId: true, comment: true },
    });
    const originalComment = new Map<string, string | null>();
    for (const g of originals) originalComment.set(g.studentId, g.comment ?? null);

    const ops: any[] = retakes.map((r) =>
      this.prisma.evaluationRetake.update({
        where: { id: r.id },
        data: { status: 'VALIDATED', validatedById: userId ?? null, validatedAt: new Date(), updatedAt: new Date() },
      }),
    );
    // ⭐ REPORT au Grade original : SEULS les retakes où l'élève a effectivement
    //    passé l'épreuve (score/qualitative présents, isAbsent=false).
    for (const r of retakes) {
      if (r.isAbsent) continue; // encore absent/malade au rattrapage → grade original inchangé
      const hasValue = r.score != null || r.qualitativeCode != null;
      if (!hasValue) continue;
      ops.push(this.buildGradeReportOp(evaluation, r, originalComment.get(r.studentId) ?? null));
    }

    await this.prisma.$transaction(ops);

    this.traceAudit(tenantId, evaluation.academicYearId, 'RETAKE_VALIDATED', evaluationId,
      null, { count: retakes.length, validatedById: userId ?? null }, userId ?? undefined);
    return { validated: retakes.length, applied: ops.length - retakes.length };
  }

  // ──────────────────────────────────────────────────────────────────────────
  // PATCH /retakes/evaluation/:id/admin-update — MODIFICATION ADMINISTRATION
  // SEULE (permission exams.validate) après validation : met à jour les
  // retakes (qui restent VALIDATED) et RÉAPPLIQUE immédiatement au Grade
  // original pour que registre/bulletins reflètent la correction.
  // ──────────────────────────────────────────────────────────────────────────
  async adminUpdate(tenantId: string, evaluationId: string, retakes: any[], userId?: string) {
    const evaluation = await this.prisma.evaluation.findFirst({
      where: { id: evaluationId, tenantId },
      include: { class: { select: { id: true, schoolLevelId: true } } },
    });
    if (!evaluation) throw new NotFoundException('Evaluation not found');

    const originals = await this.prisma.grade.findMany({
      where: { tenantId, evaluationId },
      select: { studentId: true, comment: true, isAbsent: true, absenceType: true },
    });
    const originalByStudent = new Map(originals.map((g) => [g.studentId, g]));

    const students = await this.prisma.student.findMany({
      where: { id: { in: retakes.map((r) => r.studentId).filter(Boolean) } },
      select: { id: true },
    });
    const validStudentIds = new Set(students.map((s) => s.id));

    const ops: any[] = retakes
      .filter((r) => validStudentIds.has(r.studentId))
      .map((r) => {
        const absenceType = r.absenceType === 'SICK' || r.absenceType === 'ABSENT'
          ? r.absenceType
          : (r.isAbsent ? 'ABSENT' : null);
        const original = originalByStudent.get(r.studentId);
        const originalType = original?.absenceType ?? 'ABSENT';
        return this.prisma.evaluationRetake.upsert({
          where: {
            tenantId_evaluationId_studentId_retake: { tenantId, evaluationId, studentId: r.studentId },
          },
          update: {
            score: r.score ?? null,
            maxScore: r.maxScore ?? evaluation.maxScore ?? 20,
            cm: r.cm ?? null,
            cp: r.cp ?? null,
            qualitativeCode: r.qualitativeCode ?? null,
            isAbsent: r.isAbsent || false,
            absenceType,
            status: 'VALIDATED',
            validatedById: userId ?? null,
            validatedAt: new Date(),
            updatedAt: new Date(),
          },
          create: {
            tenantId,
            academicYearId: evaluation.academicYearId,
            evaluationId,
            studentId: r.studentId,
            classId: evaluation.classId,
            subjectId: evaluation.subjectId,
            score: r.score ?? null,
            maxScore: r.maxScore ?? evaluation.maxScore ?? 20,
            cm: r.cm ?? null,
            cp: r.cp ?? null,
            qualitativeCode: r.qualitativeCode ?? null,
            isAbsent: r.isAbsent || false,
            absenceType,
            originalAbsenceType: originalType,
            comment: r.comment ?? null,
            status: 'VALIDATED',
            validatedById: userId ?? null,
            validatedAt: new Date(),
          },
        });
      });

    // Réapplication immédiate au Grade original pour chaque retake renseigné.
    for (const r of retakes) {
      if (!validStudentIds.has(r.studentId) || r.isAbsent) continue;
      if (r.score == null && r.qualitativeCode == null) continue;
      const original = originalByStudent.get(r.studentId);
      ops.push(this.buildGradeReportOp(
        evaluation,
        { ...r, originalAbsenceType: original?.absenceType ?? null },
        original?.comment ?? null,
      ));
    }

    if (!ops.length) throw new BadRequestException('Aucune modification valide à appliquer.');
    await this.prisma.$transaction(ops);

    this.traceAudit(tenantId, evaluation.academicYearId, 'RETAKE_ADMIN_UPDATE', evaluationId,
      null, { count: retakes.length, updatedById: userId ?? null }, userId ?? undefined);
    return { updated: retakes.length };
  }

  // ──────────────────────────────────────────────────────────────────────────
  // Helpers privés
  // ──────────────────────────────────────────────────────────────────────────

  /** Refuse toute écriture enseignant si au moins un retake de l'évaluation est VALIDATED. */
  private async assertNotValidated(tenantId: string, evaluationId: string) {
    const locked = await this.prisma.evaluationRetake.findFirst({
      where: { tenantId, evaluationId, status: 'VALIDATED' },
      select: { id: true },
    });
    if (locked) {
      throw new BadRequestException(
        'Le rattrapage de cette évaluation est validé et verrouillé. Seule l\'administration peut le modifier.',
      );
    }
  }

  /**
   * ⭐ Report de la note de rattrapage dans le Grade ORIGINAL — c'est CE qui
   *    garantit la mise à jour automatique du registre des notes, des
   *    bulletins, du récapitulatif, des conseils et de la promotion (tous
   *    relisent la table grades via getGradingSheet/getGradingSheetsBatch).
   *    Format comment cm/cp : IDENTIQUE à GradesService.bulkSave (JSON
   *    {cm, cp, comment}) pour que le parsing existant fonctionne sans
   *    modification côté lecture (registre, primaire CM/CP).
   */
  private buildGradeReportOp(evaluation: any, retake: any, originalComment: string | null) {
    // score effectif : cm+cp si le client n'a pas envoyé le total (primaire)
    const composite = retake.cm != null || retake.cp != null;
    const score = retake.score ?? (composite ? (retake.cm ?? 0) + (retake.cp ?? 0) : null);

    // Préserver le texte d'appréciation éventuel du Grade original.
    let textComment = originalComment ?? '';
    if (textComment.startsWith('{') && textComment.includes('"cm"')) {
      try {
        textComment = JSON.parse(textComment).comment ?? '';
      } catch {
        /* JSON invalide → garder tel quel */
      }
    }
    let commentToStore = textComment;
    if (composite) {
      commentToStore = JSON.stringify({ cm: retake.cm ?? null, cp: retake.cp ?? null, comment: textComment });
    }

    const gradeStatus = evaluation.status === 'VALIDATED' ? 'VALIDATED' : 'DRAFT';

    return this.prisma.grade.upsert({
      where: {
        tenantId_evaluationId_studentId: {
          tenantId: evaluation.tenantId,
          evaluationId: evaluation.id,
          studentId: retake.studentId,
        },
      },
      update: {
        score,
        qualitativeCode: retake.qualitativeCode ?? null,
        isAbsent: false,
        absenceType: null,
        comment: commentToStore,
        updatedAt: new Date(),
        // ⭐ le statut du Grade est CONSERVÉ (VALIDATED si l'évaluation
        //    originale est validée, DRAFT sinon) — pas de réouverture du
        //    flux normal, le rattrapage complète la session existante.
      },
      create: {
        tenantId: evaluation.tenantId,
        academicYearId: evaluation.academicYearId,
        evaluationId: evaluation.id,
        studentId: retake.studentId,
        classId: evaluation.classId,
        subjectId: evaluation.subjectId,
        // ⭐ Grade.periodId référence Quarter, PAS AcademicPeriod (miroir bulkSave).
        periodId: null,
        schoolLevelId: evaluation.class?.schoolLevelId || null,
        score,
        maxScore: retake.maxScore ?? evaluation.maxScore ?? 20,
        qualitativeCode: retake.qualitativeCode ?? null,
        isAbsent: false,
        absenceType: null,
        comment: commentToStore,
        status: gradeStatus,
      },
    });
  }

  /** Audit fire-and-forget — ne doit JAMAIS bloquer l'opération métier. */
  private traceAudit(
    tenantId: string,
    academicYearId: string | null | undefined,
    action: string,
    evaluationId: string,
    oldValue: any,
    newValue: any,
    performedById?: string | null,
  ) {
    this.audit
      .logAction(tenantId, {
        academicYearId: academicYearId ?? undefined,
        entityType: 'EVALUATION_RETAKE',
        entityId: evaluationId,
        action,
        oldValue: oldValue ?? undefined,
        newValue: newValue ?? undefined,
        performedById: performedById ?? undefined,
      })
      .catch((e: any) => {
        console.warn(`[Retakes] échec log ${action} eval=${evaluationId}: ${e?.message}`);
      });
  }
}
