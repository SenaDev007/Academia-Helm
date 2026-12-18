/**
 * ============================================================================
 * MOBILE BFF SERVICE — BFF DÉDIÉ À L'APPLICATION MOBILE (Flutter)
 * ============================================================================
 *
 * ⭐ 2026-12-11 (demande promoteur) : « On ne doit pas dépendre de Vercel dans
 *    le chargement des données, dans la connexion au backend et à la base de
 *    données. » Le mobile utilisait les routes BFF d'agrégation hébergées sur
 *    Vercel (academiahelm.com/api/dashboard/*) pour 5 vues composées du
 *    Tableau de pilotage → si Vercel tombait, le mobile perdait ces sections.
 *
 * Ce service PORTE les mêmes agrégations DANS l'API NestJS (Railway) : le
 * mobile interroge désormais api.academiahelm.com/api/mobile-bff/dashboard/*
 * avec son Bearer habituel — ZÉRO intermédiaire Vercel. Les agrégations sont
 * calculées directement en Prisma (accès base natif) et réutilisent les
 * services métier existants pour garantir l'identité des chiffres avec le web.
 *
 * CONTRAT : les réponses sont STRUCTUREMENT IDENTIQUES aux routes Vercel
 * d'origine (apps/web-app/src/app/api/dashboard/*) pour que les modèles Dart
 * (dashboard_models.dart) restent inchangés :
 *   - overview                  → { totalStudents, activeStudents, totalAbandons, byLevel[], _sources }
 *   - hr-overview               → { totalStaff, adminStaffCount, teachersCount, teachersByLevel[], _source }
 *   - age-distribution          → { global[], byLevel[], totalStudents }
 *   - grade-analytics           → { byLevel[], currentPeriod, totalStudents }
 *   - tuition-personalizations  → { totalOverrides, totalOriginalAmount, totalCustomAmount, totalReductionAmount, reductionPercentage, byLevel[], _source }
 */

import { Injectable, Logger } from '@nestjs/common';
import { PrismaService } from '../database/prisma.service';
import { StudentsPrismaService } from '../students/students-prisma.service';
import { AccessScope } from '../common/context/access-scope.service';
import { resolveSchoolLevelFilter } from '../common/context/resolve-school-level';

/**
 * ⭐ 2026-12-18 (retour promoteur) — filtre de PÉRIMÈTRE niveau scolaire.
 *    Un directeur MAT+PRI ne doit JAMAIS voir les effectifs/personnel/âges du
 *    secondaire dans son tableau de bord (web comme mobile). Le scope JWT
 *    (AccessScope résolu par le guard) est la source de vérité ; le paramètre
 *    client schoolLevelId ne fait que RÉTRÉCIR (intersection forcée).
 */
function scopeLevelWhere(scope: AccessScope | null | undefined):
  | { schoolLevelId: { in: string[] } }
  | undefined {
  return scope?.resolved && !scope.allLevels && Array.isArray(scope.levelIds) && scope.levelIds.length > 0
    ? { schoolLevelId: { in: scope.levelIds } }
    : undefined;
}

/**
 * Intersection filtre client ∩ périmètre serveur (même règle que
 * StudentsPrismaService.getStudentStatistics). Retourne la liste EFFECTIVE
 * d'UUIDs school_levels, ou null si aucun filtre client.
 */
function intersectWithScope(
  resolvedIds: string[],
  scope: AccessScope | null | undefined,
): string[] {
  const where = scopeLevelWhere(scope);
  if (!where) return resolvedIds;
  const allowed = new Set(where.schoolLevelId.in);
  const effective = resolvedIds.filter((id) => allowed.has(id));
  return effective.length > 0 ? effective : resolvedIds; // hors périmètre → périmètre seul
}

// Ordre canonique des niveaux scolaires (identique aux routes Vercel).
const LEVEL_ORDER = ['MATERNELLE', 'PRIMAIRE', 'SECONDAIRE', 'COLLEGE', 'LYCEE'];

const LEVEL_LABELS: Record<string, string> = {
  MATERNELLE: 'Maternelle',
  PRIMAIRE: 'Primaire',
  SECONDAIRE: 'Secondaire',
  COLLEGE: 'Collège',
  LYCEE: 'Lycée',
};

function getLevelLabel(code: string): string {
  return LEVEL_LABELS[code] || code;
}

function sortByLevel<T extends { levelCode: string }>(levels: T[]): T[] {
  return [...levels].sort((a, b) => {
    const aIdx = LEVEL_ORDER.indexOf(a.levelCode);
    const bIdx = LEVEL_ORDER.indexOf(b.levelCode);
    if (aIdx === -1 && bIdx === -1) return 0;
    if (aIdx === -1) return 1;
    if (bIdx === -1) return -1;
    return aIdx - bIdx;
  });
}

// Tranches d'âge — IDENTIQUES à la route Vercel /api/dashboard/age-distribution.
const AGE_RANGES = [
  { min: 0, max: 2, label: '0-2 ans' },
  { min: 3, max: 5, label: '3-5 ans' },
  { min: 6, max: 8, label: '6-8 ans' },
  { min: 9, max: 11, label: '9-11 ans' },
  { min: 12, max: 14, label: '12-14 ans' },
  { min: 15, max: 17, label: '15-17 ans' },
  { min: 18, max: 999, label: '18+ ans' },
];

function computeAge(birthDate: Date | null | undefined): number | null {
  if (!birthDate) return null;
  try {
    const birth = new Date(birthDate);
    const now = new Date();
    let age = now.getFullYear() - birth.getFullYear();
    const monthDiff = now.getMonth() - birth.getMonth();
    if (monthDiff < 0 || (monthDiff === 0 && now.getDate() < birth.getDate())) {
      age--;
    }
    return age >= 0 ? age : null;
  } catch {
    return null;
  }
}

function getAgeRangeIndex(age: number): number {
  for (let i = 0; i < AGE_RANGES.length; i++) {
    if (age >= AGE_RANGES[i].min && age <= AGE_RANGES[i].max) return i;
  }
  return AGE_RANGES.length - 1;
}

// Échelles de notes — IDENTIQUES à la route Vercel /api/dashboard/grade-analytics.
function getScaleForLevel(levelCode: string): 'qualitative' | '/20' | '/100' {
  if (levelCode === 'MATERNELLE') return 'qualitative';
  return '/20';
}

function qualitativeToValue(code: string | null | undefined): number {
  if (!code) return 0;
  const upper = String(code).toUpperCase();
  if (upper === 'TS') return 4;
  if (upper === 'S') return 3;
  if (upper === 'PS') return 2;
  if (upper === 'NS') return 1;
  return 0;
}

// Moyenne qualitative : valeur numérique moyenne → code équivalent
// (identique aux seuils de la route Vercel : TS≥3.5, S≥2.5, PS≥1.5, NS≥0.5).
function valueToQualitative(value: number): string {
  if (value >= 3.5) return 'TS';
  if (value >= 2.5) return 'S';
  if (value >= 1.5) return 'PS';
  if (value >= 0.5) return 'NS';
  return '—';
}

@Injectable()
export class MobileBffService {
  private readonly logger = new Logger(MobileBffService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly studentsPrisma: StudentsPrismaService,
  ) {}

  // ─────────────────────────────────────────────────────────────────────────
  // 1. OVERVIEW — effectifs + abandons + scolarités des abandons, par niveau
  //    (portage de /api/dashboard/overview — agrégation identique)
  // ─────────────────────────────────────────────────────────────────────────
  async overview(
    tenantId: string,
    academicYearId: string,
    schoolLevelId: string | undefined,
    scope: AccessScope | null,
  ) {
    interface LevelOverview {
      level: string;
      levelCode: string;
      total: number;
      boys: number;
      girls: number;
      abandons: number;
      abandonBoys: number;
      abandonGirls: number;
      active: number;
      abandonsWithPaidTuition: number;
      abandonPaidAmount: number;
      abandonsWithUnpaidTuition: number;
      abandonUnpaidAmount: number;
    }
    const levelMap = new Map<string, LevelOverview>();
    const getLevel = (code: string): LevelOverview => {
      const c = (code || 'OTHER').toUpperCase();
      if (!levelMap.has(c)) {
        levelMap.set(c, {
          level: getLevelLabel(c),
          levelCode: c,
          total: 0, boys: 0, girls: 0,
          abandons: 0, abandonBoys: 0, abandonGirls: 0,
          active: 0,
          abandonsWithPaidTuition: 0, abandonPaidAmount: 0,
          abandonsWithUnpaidTuition: 0, abandonUnpaidAmount: 0,
        });
      }
      return levelMap.get(c)!;
    };

    // ⭐ 1a. Effectifs par sexe/niveau — requête directe StudentEnrollment
    //    (même source que StudentsPrismaService.getStudentStatistics :
    //    stats comptées sur l'inscription de l'année, pas sur Student.status).
    let studentsStatsStatus: 'ok' | 'fallback' | 'error' = 'fallback';
    try {
      const enrollmentWhere: any = { tenantId, academicYearId };
      // ⭐ 2026-12-18 — périmètre serveur (le mobile n'envoie PAS de
      //    schoolLevelId : sans ce filtre, un directeur MAT+PRI voyait les
      //    effectifs du secondaire dans son tableau de bord).
      const scopeLvl = scopeLevelWhere(scope);
      if (scopeLvl) {
        enrollmentWhere.schoolLevelId = scopeLvl.schoolLevelId;
      }
      if (schoolLevelId && schoolLevelId !== 'ALL') {
        const resolvedIds = await resolveSchoolLevelFilter(this.prisma, tenantId, schoolLevelId);
        if (resolvedIds?.length) {
          const effective = intersectWithScope(resolvedIds, scope);
          enrollmentWhere.schoolLevelId = effective.length === 1 ? effective[0] : { in: effective };
        }
      }
      const enrollments = await this.prisma.studentEnrollment.findMany({
        where: enrollmentWhere,
        select: {
          student: { select: { gender: true } },
          schoolLevel: { select: { code: true, name: true } },
        },
      });
      for (const e of enrollments) {
        const code = (e.schoolLevel?.code || e.schoolLevel?.name || '').toUpperCase();
        if (!code) continue;
        const entry = getLevel(code);
        const gender = (e.student?.gender || '').toUpperCase();
        if (gender === 'M' || gender === 'MALE' || gender === 'MASCULIN') entry.boys++;
        else if (gender === 'F' || gender === 'FEMALE' || gender === 'FEMININ' || gender === 'FÉMININ') entry.girls++;
        entry.total++;
      }
      studentsStatsStatus = 'ok';
    } catch (e: any) {
      this.logger.warn(`[overview] effectifs failed: ${e?.message}`);
      studentsStatsStatus = 'error';
    }

    // ⭐ 1b. Abandons — MÊME service que l'endpoint NestJS /students/abandons
    //    (celui qu'appelait la route Vercel) : chiffres identiques au web.
    let abandonsStatus: 'ok' | 'fallback' | 'error' = 'fallback';
    let abandonsData: any[] = [];
    try {
      const list = await this.studentsPrisma.getAbandonedStudents(
        tenantId,
        academicYearId,
        schoolLevelId,
        scope,
      );
      if (Array.isArray(list)) {
        abandonsData = list;
        abandonsStatus = 'ok';
      }
    } catch (e: any) {
      this.logger.warn(`[overview] abandons failed: ${e?.message}`);
      abandonsStatus = 'error';
    }

    // 1c. Agrégation des abandons par niveau (portage fidèle de la route Vercel)
    for (const abandon of abandonsData) {
      const sl = abandon.schoolLevel || {};
      const code = (
        abandon.schoolLevelCode ||
        abandon.levelCode ||
        abandon.level ||
        sl.code ||
        sl.name ||
        sl.label ||
        ''
      ).toString().toUpperCase();
      if (!code) continue;
      const entry = getLevel(code);
      entry.abandons += 1;
      const g = (abandon.gender || '').toLowerCase();
      if (g.startsWith('m') || g.startsWith('g')) entry.abandonBoys += 1;
      else if (g.startsWith('f')) entry.abandonGirls += 1;

      const paid = Number(abandon.totalPaid || 0);
      const due = Number(abandon.totalDue || 0);
      const unpaid = Number(abandon.unpaidAmount || Math.max(0, due - paid));
      if (paid > 0) {
        entry.abandonsWithPaidTuition += 1;
        entry.abandonPaidAmount += paid;
      }
      if (unpaid > 0) {
        entry.abandonsWithUnpaidTuition += 1;
        entry.abandonUnpaidAmount += unpaid;
      }
    }

    // 1d. Actifs + totaux globaux
    for (const entry of levelMap.values()) {
      entry.active = Math.max(0, entry.total - entry.abandons);
    }
    let totalStudents = 0;
    let totalAbandons = 0;
    for (const entry of levelMap.values()) {
      totalStudents += entry.total;
      totalAbandons += entry.abandons;
    }

    return {
      totalStudents,
      activeStudents: Math.max(0, totalStudents - totalAbandons),
      totalAbandons,
      byLevel: sortByLevel(Array.from(levelMap.values())),
      _sources: {
        studentsStats: studentsStatsStatus,
        abandons: abandonsStatus,
        balances: 'skipped',
      },
    };
  }

  // ─────────────────────────────────────────────────────────────────────────
  // 2. HR OVERVIEW — personnel par rôle et par niveau scolaire
  //    (portage de /api/dashboard/hr-overview — requête staff directe, sans
  //    les contrats/documents/photos inutiles à l'agrégation)
  // ─────────────────────────────────────────────────────────────────────────
  async hrOverview(tenantId: string, scope?: AccessScope | null) {
    try {
      // ⭐ 2026-12-18 — périmètre serveur : le directeur MAT+PRI ne voit le
      //    personnel que de SA tranche (fini le « Personnel du secondaire »
      //    affiché dans son tableau de bord). Le promoteur reste transverse.
      const staffWhere: any = {
        tenantId,
        status: { not: 'ONBOARDING_DRAFT' },
        ...(scopeLevelWhere(scope) ?? {}),
      };
      const staff = await this.prisma.staff.findMany({
        // Même filtre par défaut que findAllStaff : les brouillons
        // d'embauche (ONBOARDING_DRAFT) ne sont pas des collaborateurs.
        where: staffWhere,
        select: {
          roleType: true,
          schoolLevel: { select: { code: true } },
        },
      });

      const levelMap = new Map<string, number>();
      let teachersCount = 0;
      let adminStaffCount = 0;
      for (const s of staff) {
        const roleType = String(s.roleType || '').toUpperCase();
        const isTeacher =
          roleType.includes('TEACHER') ||
          roleType.includes('ENSEIGN') ||
          roleType.includes('PROF');
        if (isTeacher) {
          teachersCount += 1;
          const levelCode = (s.schoolLevel?.code || '').toUpperCase();
          levelMap.set(levelCode || 'AUTRE', (levelMap.get(levelCode || 'AUTRE') || 0) + 1);
        } else {
          adminStaffCount += 1;
        }
      }

      return {
        totalStaff: staff.length,
        adminStaffCount,
        teachersCount,
        teachersByLevel: sortByLevel(
          Array.from(levelMap.entries()).map(([levelCode, count]) => ({
            levelCode,
            levelLabel: getLevelLabel(levelCode),
            count,
          })),
        ),
        _source: 'ok',
      };
    } catch (e: any) {
      this.logger.warn(`[hr-overview] failed: ${e?.message}`);
      return {
        totalStaff: 0,
        adminStaffCount: 0,
        teachersCount: 0,
        teachersByLevel: [],
        _source: 'error',
      };
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // 3. AGE DISTRIBUTION — tranches d'âge globales et par niveau
  //    (portage de /api/dashboard/age-distribution — requête élèves directe)
  // ─────────────────────────────────────────────────────────────────────────
  async ageDistribution(
    tenantId: string,
    academicYearId: string | undefined,
    scope?: AccessScope | null,
    schoolLevelId?: string,
  ) {
    try {
      const where: any = { tenantId };
      if (academicYearId) {
        where.studentEnrollments = { some: { academicYearId } };
      }
      // ⭐ 2026-12-18 — périmètre serveur + intersection filtre client
      //    (Student.schoolLevelId est resynchronisé avec la classe — fix 1.0.26).
      const scopeLvl = scopeLevelWhere(scope);
      if (scopeLvl) {
        where.schoolLevelId = scopeLvl.schoolLevelId;
      }
      if (schoolLevelId && schoolLevelId !== 'ALL') {
        const resolvedIds = await resolveSchoolLevelFilter(this.prisma, tenantId, schoolLevelId);
        if (resolvedIds?.length) {
          const effective = intersectWithScope(resolvedIds, scope);
          where.schoolLevelId = effective.length === 1 ? effective[0] : { in: effective };
        }
      }
      const students = await this.prisma.student.findMany({
        where,
        select: {
          dateOfBirth: true,
          schoolLevel: { select: { code: true, name: true } },
        },
      });

      const globalDistribution = AGE_RANGES.map((r) => ({ ageRange: r.label, count: 0 }));
      const levelMap = new Map<string, { levelCode: string; levelLabel: string; distribution: Array<{ ageRange: string; count: number }> }>();

      for (const student of students) {
        const age = computeAge(student.dateOfBirth);
        if (age === null) continue;
        const rangeIdx = getAgeRangeIndex(age);
        globalDistribution[rangeIdx].count += 1;

        const levelCode = (student.schoolLevel?.code || '').toUpperCase();
        if (!levelCode) continue;
        if (!levelMap.has(levelCode)) {
          levelMap.set(levelCode, {
            levelCode,
            levelLabel: getLevelLabel(levelCode),
            distribution: AGE_RANGES.map((r) => ({ ageRange: r.label, count: 0 })),
          });
        }
        levelMap.get(levelCode)!.distribution[rangeIdx].count += 1;
      }

      return {
        global: globalDistribution,
        byLevel: LEVEL_ORDER.filter((code) => levelMap.has(code)).map((code) => levelMap.get(code)!),
        totalStudents: students.length,
      };
    } catch (e: any) {
      this.logger.warn(`[age-distribution] failed: ${e?.message}`);
      return { global: [], byLevel: [], totalStudents: 0 };
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // 4. GRADE ANALYTICS — plus forte/plus faible moyenne + top 3 par niveau
  //    (portage de /api/dashboard/grade-analytics. ⭐ 2026-12-17 (retour
  //    promoteur) — « les données analytics ne sont pas fonctionnelles alors
  //    qu'il y a des notes » : 3 causes corrigées :
  //    (a) la période filtrait grade.periodId alors que les notes des
  //        ÉVALUATIONS sont créées avec periodId NULL (Grade.periodId référence
  //        Quarter, pas AcademicPeriod) → période désormais résolue via
  //        l'ÉVALUATION liée (evaluation.periodId → AcademicPeriod) ;
  //    (b) le niveau scolaire dérivé aussi depuis la CLASSE quand
  //        grade.schoolLevelId est NULL (notes héritées) ;
  //    (c) SCOPE PAR RÔLE : promoteur → tous les niveaux ; directeur
  //        maternelle/primaire → maternelle+primaire ; directeur secondaire →
  //        secondaire ; secrétaire / secrétaire comptable → mêmes règles que
  //        le directeur de leur niveau (via AccessScope résolu par le guard).
  //    Les moyennes générales sont calculées EN DIRECT depuis la table grades
  //    pour la période courante → la carte affiche de vraies données.)
  // ─────────────────────────────────────────────────────────────────────────
  async gradeAnalytics(
    tenantId: string,
    academicYearId: string | undefined,
    scope?: AccessScope | null,
  ) {
    try {
      // 4a-0. Périmètre par rôle : scope résolu + restreint → uniquement les
      //       niveaux de l'utilisateur (promoteur / transverse → tout).
      //       levelCodes = codes SchoolLevel longs ('MATERNELLE', 'PRIMAIRE',
      //       'SECONDAIRE') déjà résolus par AccessScopeService.
      const scopeLevelCodes: string[] | null =
        scope && scope.resolved && !scope.allLevels && Array.isArray(scope.levelCodes)
          ? scope.levelCodes.filter(Boolean)
          : null;

      // 4a. Période cible — ⭐ les grades des évaluations ont periodId NULL :
      //     on résout la période via l'évaluation liée (AcademicPeriod).
      //     Stratégie : l'AcademicPeriod de l'année contenant les notes les
      //     plus récentes (saisies, quel que soit le statut de l'évaluation) ;
      //     à défaut pas de filtre période (« Année complète »).
      let periodName = 'Année complète';
      let targetPeriodId: string | undefined;

      // Évaluations notées de l'année (tenant + année) → leur AcademicPeriod.
      const periodsWithNotes = await this.prisma.evaluation.findMany({
        where: {
          tenantId,
          ...(academicYearId ? { academicYearId } : {}),
          grades: {
            some: {
              isAbsent: false,
              OR: [{ score: { not: null } }, { qualitativeCode: { not: null } }],
            },
          },
        },
        select: {
          periodId: true,
          period: { select: { id: true, name: true, isActive: true, periodOrder: true, startDate: true } },
        },
        orderBy: [{ period: { periodOrder: 'desc' } }, { evaluationDate: 'desc' }],
      });

      if (periodsWithNotes.length > 0) {
        // Dernière période (par periodOrder décroissant) qui a réellement des
        // notes non absentes.
        const candidates = new Map<
          string,
          { name: string; isActive: boolean; order: number }
        >();
        for (const ev of periodsWithNotes) {
          if (!ev.periodId || !ev.period) continue;
          if (!candidates.has(ev.periodId)) {
            candidates.set(ev.periodId, {
              name: ev.period.name,
              isActive: ev.period.isActive,
              order: ev.period.periodOrder,
            });
          }
        }
        if (candidates.size > 0) {
          // L'orderBy a déjà mis les périodes récentes en premier : prendre la
          // première apparue dans periodsWithNotes.
          for (const ev of periodsWithNotes) {
            if (ev.periodId && candidates.has(ev.periodId)) {
              targetPeriodId = ev.periodId;
              periodName = candidates.get(ev.periodId)!.name;
              break;
            }
          }
        }
      }

      // 4b. Moyenne générale par élève = Σ(score×coef)/Σ(coef) sur les notes
      //     de la période cible (absents exclus — même règle que la saisie :
      //     isAbsent=true → exclu des moyennes). Maternelle : les codes
      //     qualitatifs (NS/PS/S/TS) sont convertis en valeur numérique puis
      //     re-converti en code moyen (TS≥3.5, S≥2.5, PS≥1.5, NS≥0.5).
      //     ⭐ Niveau scolaire : grade.schoolLevel OU dérivé de la classe.
      const gradeWhere: Record<string, unknown> = {
        tenantId,
        isAbsent: false,
        OR: [{ score: { not: null } }, { qualitativeCode: { not: null } }],
      };
      if (academicYearId) gradeWhere.academicYearId = academicYearId;

      const grades = await this.prisma.grade.findMany({
        where: gradeWhere,
        select: {
          studentId: true,
          score: true,
          maxScore: true,
          coefficient: true,
          qualitativeCode: true,
          student: { select: { firstName: true, lastName: true } },
          class: { select: { name: true, schoolLevel: { select: { code: true } } } },
          schoolLevel: { select: { code: true, name: true } },
          evaluation: { select: { periodId: true } },
        },
      });

      // Filtrer sur la période cible via l'évaluation liée (periodId des
      // grades des évaluations est NULL — voir (a) ci-dessus).
      const gradesInPeriod = targetPeriodId
        ? grades.filter((g) => g.evaluation?.periodId === targetPeriodId)
        : grades;

      // Périmètre par rôle — filtre en mémoire (le niveau effectif est soit
      // grade.schoolLevel, soit celui de la classe).
      const allowedLevelCodes = new Set<string>(scopeLevelCodes ?? []);
      if (scopeLevelCodes !== null && allowedLevelCodes.size === 0) {
        // Scope restreint sans aucun niveau → aucune donnée exposée.
        return { byLevel: [], currentPeriod: '—', totalStudents: 0 };
      }

      interface StudentAvg {
        studentId: string;
        studentName: string;
        levelCode: string;
        className: string;
        average: number;
        qualitativeCode: string | null;
        period: string;
      }
      const perStudent = new Map<
        string,
        { sum: number; coef: number; qualiSum: number; qualiCount: number; meta: Omit<StudentAvg, 'average' | 'qualitativeCode'> }
      >();
      for (const g of gradesInPeriod) {
        const levelCode = (
          g.schoolLevel?.code || g.class?.schoolLevel?.code || ''
        ).toUpperCase();
        if (!levelCode) continue;
        if (allowedLevelCodes.size > 0 && !allowedLevelCodes.has(levelCode)) continue;

        const prev = perStudent.get(g.studentId);
        const coef = Number(g.coefficient || 1);
        const sum = (prev?.sum ?? 0) + Number(g.score ?? 0) * coef;
        const qualiVal = qualitativeToValue(g.qualitativeCode);
        perStudent.set(g.studentId, {
          sum,
          coef: (prev?.coef ?? 0) + coef,
          qualiSum: (prev?.qualiSum ?? 0) + qualiVal,
          qualiCount: (prev?.qualiCount ?? 0) + (qualiVal > 0 ? 1 : 0),
          meta: {
            studentId: g.studentId,
            studentName: `${g.student?.lastName ?? ''} ${g.student?.firstName ?? ''}`.trim(),
            levelCode,
            className: g.class?.name || '—',
            period: periodName,
          },
        });
      }

      const periodAverages: StudentAvg[] = Array.from(perStudent.values()).map((v) => {
        const qualiMean = v.qualiCount > 0 ? v.qualiSum / v.qualiCount : 0;
        return {
          ...v.meta,
          average: v.coef > 0 ? v.sum / v.coef : 0,
          qualitativeCode: v.qualiCount > 0 ? valueToQualitative(qualiMean) : null,
        };
      });

      // 4b-bis. REpli : aucune note d'évaluation (grades) → feuilles de notes
      //         classiques (examScores, module Devoirs/Examens) sur l'année.
      if (periodAverages.length === 0) {
        const examScores = await this.prisma.examScore.findMany({
          where: {
            tenantId,
            ...(academicYearId ? { academicYearId } : {}),
            isAbsent: false,
            isValidated: true,
            score: { not: null },
          },
          select: {
            studentId: true,
            score: true,
            coefficient: true,
            student: { select: { firstName: true, lastName: true } },
            class: { select: { name: true, schoolLevel: { select: { code: true } } } },
            schoolLevel: { select: { code: true } },
          },
        });
        for (const s of examScores) {
          const levelCode = (s.schoolLevel?.code || s.class?.schoolLevel?.code || '').toUpperCase();
          if (!levelCode) continue;
          if (allowedLevelCodes.size > 0 && !allowedLevelCodes.has(levelCode)) continue;
          const prev = perStudent.get(s.studentId);
          const coef = Number(s.coefficient || 1);
          perStudent.set(s.studentId, {
            sum: (prev?.sum ?? 0) + Number(s.score ?? 0) * coef,
            coef: (prev?.coef ?? 0) + coef,
            qualiSum: prev?.qualiSum ?? 0,
            qualiCount: prev?.qualiCount ?? 0,
            meta: {
              studentId: s.studentId,
              studentName: `${s.student?.lastName ?? ''} ${s.student?.firstName ?? ''}`.trim(),
              levelCode,
              className: s.class?.name || '—',
              period: 'Année complète',
            },
          });
        }
        for (const [id, v] of perStudent) {
          if (periodAverages.find((p) => p.studentId === id)) continue;
          periodAverages.push({
            ...v.meta,
            average: v.coef > 0 ? v.sum / v.coef : 0,
            qualitativeCode: v.qualiCount > 0 ? valueToQualitative(v.qualiSum / v.qualiCount) : null,
          });
        }
      }

      // 4c. Agrégation par niveau (portage fidèle de la route Vercel)
      const levelMap = new Map<string, StudentAvg[]>();
      for (const avg of periodAverages) {
        const levelCode = (avg.levelCode || '').toUpperCase();
        if (!levelCode) continue;
        if (!levelMap.has(levelCode)) levelMap.set(levelCode, []);
        levelMap.get(levelCode)!.push(avg);
      }

      const byLevel = LEVEL_ORDER.filter((code) => levelMap.has(code)).map((levelCode) => {
        const students = levelMap.get(levelCode)!;
        const scale = getScaleForLevel(levelCode);
        const sorted = students.slice().sort((a, b) => {
          const valA = scale === 'qualitative' ? qualitativeToValue(a.qualitativeCode) : a.average || 0;
          const valB = scale === 'qualitative' ? qualitativeToValue(b.qualitativeCode) : b.average || 0;
          return valB - valA;
        });
        const highest = sorted[0];
        const lowest = sorted[sorted.length - 1];

        const formatValue = (student?: StudentAvg) => {
          if (!student) return null;
          return {
            studentName: student.studentName || '—',
            value:
              scale === 'qualitative'
                ? (student.qualitativeCode || '—')
                : `${(student.average || 0).toFixed(2)} / 20`,
            className: student.className || '—',
          };
        };

        const topStudents = sorted.slice(0, 3).map((s, i) => ({
          rank: i + 1,
          studentName: s.studentName || '—',
          average:
            scale === 'qualitative'
              ? (s.qualitativeCode || '—')
              : (s.average || 0).toFixed(2),
          className: s.className || '—',
          scale,
        }));

        return {
          levelCode,
          levelLabel: getLevelLabel(levelCode),
          scale,
          highestAverage: formatValue(highest),
          lowestAverage: formatValue(lowest),
          topStudents,
          studentCount: students.length,
        };
      });

      return {
        byLevel,
        currentPeriod: periodName,
        totalStudents: periodAverages.length,
      };
    } catch (e: any) {
      this.logger.warn(`[grade-analytics] failed: ${e?.message}`);
      return { byLevel: [], currentPeriod: '—', totalStudents: 0 };
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // 5. TUITION PERSONALIZATIONS — personnalisations de frais par niveau
  //    (portage de /api/dashboard/tuition-personalizations — requête
  //    feeOverride directe avec les mêmes chemins de niveau que la route)
  // ─────────────────────────────────────────────────────────────────────────
  async tuitionPersonalizations(
    tenantId: string,
    academicYearId: string,
    scope?: AccessScope | null,
    schoolLevelId?: string,
  ) {
    try {
      // ⭐ 2026-12-18 — périmètre serveur : les personnalisations de frais du
      //    secondaire ne doivent pas apparaître dans le tableau de bord d'un
      //    directeur MAT+PRI (chemins de niveau = mêmes règles que
      //    FeeStructureService.getAllOverrides : structure → niveau OU
      //    inscription de l'année → classe → niveau).
      const overrideWhere: any = { feeStructure: { tenantId, academicYearId } };
      const scopeLvl = scopeLevelWhere(scope);
      if (scopeLvl) {
        let effective: string[] | null = scopeLvl.schoolLevelId.in;
        if (schoolLevelId && schoolLevelId !== 'ALL') {
          const resolvedIds = await resolveSchoolLevelFilter(this.prisma, tenantId, schoolLevelId);
          if (resolvedIds?.length) {
            const inter = intersectWithScope(resolvedIds, scope);
            effective = inter;
          }
        }
        if (effective?.length) {
          overrideWhere.OR = [
            { feeStructure: { class: { schoolLevelId: { in: effective } } } },
            {
              student: {
                studentEnrollments: {
                  some: { academicYearId, class: { schoolLevelId: { in: effective } } },
                },
              },
            },
          ];
        }
      } else if (schoolLevelId && schoolLevelId !== 'ALL') {
        const resolvedIds = await resolveSchoolLevelFilter(this.prisma, tenantId, schoolLevelId);
        if (resolvedIds?.length) {
          overrideWhere.OR = [
            { feeStructure: { class: { schoolLevelId: { in: resolvedIds } } } },
            {
              student: {
                studentEnrollments: {
                  some: { academicYearId, class: { schoolLevelId: { in: resolvedIds } } },
                },
              },
            },
          ];
        }
      }
      const overrides = await this.prisma.feeOverride.findMany({
        where: overrideWhere,
        select: {
          customAmount: true,
          feeStructure: {
            select: { totalAmount: true, level: { select: { code: true } } },
          },
          student: {
            select: {
              studentEnrollments: {
                // Même règle que FeeStructureService.getAllOverrides :
                // inscription de l'année → classe → niveau scolaire.
                where: { academicYearId },
                take: 1,
                select: { class: { select: { schoolLevel: { select: { code: true } } } } },
              },
            },
          },
        },
      });

      interface LevelAggregation {
        levelCode: string;
        levelLabel: string;
        studentCount: number;
        originalAmount: number;
        customAmount: number;
        reductionAmount: number;
      }
      const levelMap = new Map<string, LevelAggregation>();
      for (const o of overrides) {
        const enrollmentClass = o.student?.studentEnrollments?.[0]?.class;
        const code = (
          o.feeStructure?.level?.code ||
          enrollmentClass?.schoolLevel?.code ||
          'AUTRE'
        ).toString().toUpperCase();
        const original = Number(o.feeStructure?.totalAmount ?? 0);
        const custom = Number(o.customAmount ?? 0);
        if (!levelMap.has(code)) {
          levelMap.set(code, {
            levelCode: code,
            levelLabel: getLevelLabel(code),
            studentCount: 0,
            originalAmount: 0,
            customAmount: 0,
            reductionAmount: 0,
          });
        }
        const entry = levelMap.get(code)!;
        entry.studentCount += 1;
        entry.originalAmount += original;
        entry.customAmount += custom;
        entry.reductionAmount += Math.max(0, original - custom);
      }

      const byLevel = sortByLevel(Array.from(levelMap.values()));
      const totalOriginalAmount = byLevel.reduce((s, l) => s + l.originalAmount, 0);
      const totalCustomAmount = byLevel.reduce((s, l) => s + l.customAmount, 0);
      const totalReductionAmount = byLevel.reduce((s, l) => s + l.reductionAmount, 0);

      return {
        totalOverrides: overrides.length,
        totalOriginalAmount,
        totalCustomAmount,
        totalReductionAmount,
        reductionPercentage:
          totalOriginalAmount > 0
            ? Math.round((totalReductionAmount / totalOriginalAmount) * 100)
            : 0,
        byLevel: byLevel.map((l) => ({
          ...l,
          reductionPercentage:
            l.originalAmount > 0
              ? Math.round((l.reductionAmount / l.originalAmount) * 100)
              : 0,
        })),
        _source: overrides.length > 0 ? 'ok' : 'empty',
      };
    } catch (e: any) {
      this.logger.warn(`[tuition-personalizations] failed: ${e?.message}`);
      return {
        totalOverrides: 0,
        totalOriginalAmount: 0,
        totalCustomAmount: 0,
        totalReductionAmount: 0,
        reductionPercentage: 0,
        byLevel: [],
        _source: 'error',
      };
    }
  }
}
