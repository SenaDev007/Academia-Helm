/**
 * ============================================================================
 * DROPOUT INDICATOR CONTROLLER
 * ============================================================================
 *
 * Endpoints dédiés au suivi du décrochage scolaire :
 *   GET  /risk-score/dropout/students    — Liste des élèves en décrochage
 *   GET  /risk-score/dropout/stats       — Statistiques agrégées
 *   GET  /risk-score/dropout/trends      — Tendance inter-trimestres
 *
 * Un élève est flagué "décrochage" si :
 *   - Score total en dégradation > seuil (défaut 10pts) vs trimestre précédent
 *   - OU taux d'absence > seuil (défaut 15%)
 *   - OU chute de conduite > seuil (défaut 5pts)
 *
 * Les seuils sont configurables par école (risk_score_settings).
 * ============================================================================
 */

import {
  Controller, Get, Query, Logger, BadRequestException, ForbiddenException,
} from '@nestjs/common';
import { TenantId } from '../common/decorators/tenant-id.decorator';
import { PrismaService } from '../database/prisma.service';
import { CurrentUser } from '../common/decorators/current-user.decorator';
import { RiskScoreCalculatorService } from './risk-score-calculator.service';
import {
  scopeLevelIds, isDirectionAccess,
  computeEffectiveLevelIds, enrollmentLevelExistsSql, hasLevelFilter,
} from './risk-score-access.util';


/** ⭐ Périmètre niveau FAIL-CLOSED (voir risk-score-access.util). */
const scopeLevelIdsOf = (scope: any) => scopeLevelIds(scope);

/** ⭐ Garde : Espace Directeur réservé à la direction + promoteur. */
function assertDirectionAccess(user: any): void {
  if (!isDirectionAccess(user)) {
    throw new ForbiddenException(
      "Espace Directeur réservé à la direction de l'école (promoteur, directeur)",
    );
  }
}

@Controller('risk-score/dropout')
export class DropoutIndicatorController {
  private readonly logger = new Logger(DropoutIndicatorController.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly calculator: RiskScoreCalculatorService,
  ) {}

  /**
   * GET /risk-score/dropout/students
   * Liste les élèves en décrochage (dropoutRiskFlag = true) avec détails.
   */
  @Get('students')
  async listDropoutStudents(
    @CurrentUser() user: any,
    @TenantId() tenantId: string,
    @Query('academicYearId') academicYearId: string,
    @Query('quarterId') quarterIdParam?: string,
    @Query('classId') classId?: string,
    @Query('minScoreDelta') minScoreDelta?: string,
    @Query('schoolLevelId') schoolLevelId?: string,
  ) {
    assertDirectionAccess(user);
    if (!academicYearId) {
      throw new BadRequestException('academicYearId est requis');
    }
    // ⭐ 2026-12-18 — quarterId OPTIONNEL : résolu automatiquement (période
    //    active / courante) — décrochage dynamique sans sélection manuelle.
    const quarterId = await this.calculator.resolveQuarterId(tenantId, academicYearId, quarterIdParam);
    if (!quarterId) {
      throw new BadRequestException('Aucune période académique définie pour cette année scolaire');
    }

    const params: any[] = [tenantId, academicYearId, quarterId];
    let extraWhere = '';

    // ⭐ 2026-12-18 (I1) — périmètre EFFECTIF = scope du compte ∩ filtre niveau
    //    demandé (sélecteur Maternelle/Primaire/Secondaire).
    //    ⭐ FIX 2026-12-19 : hasLevelFilter — jamais de tableau vide dans
    //    ANY($n::text[]) (HTTP 500 Prisma) ; [] → résultat vide immédiat.
    const levelIds = await computeEffectiveLevelIds(this.prisma, tenantId, user?.scope, schoolLevelId);
    if (hasLevelFilter(levelIds)) {
      params.push(levelIds);
      extraWhere += enrollmentLevelExistsSql('se2', 'srs', params.length);
    } else if (Array.isArray(levelIds)) {
      return []; // périmètre résolu vide → aucune ligne (fail-closed)
    }

    if (classId) {
      params.push(classId);
      extraWhere += ` AND se."classId" = $${params.length}`;
    }
    if (minScoreDelta) {
      const delta = parseFloat(minScoreDelta);
      if (!isNaN(delta)) {
        params.push(delta);
        extraWhere += ` AND (srs."scoreDelta" IS NOT NULL AND srs."scoreDelta" < -$${params.length})`;
      }
    }

    const rows = await this.prisma.$queryRawUnsafe<any[]>(
      `SELECT srs.*,
              st."firstName" || ' ' || st."lastName" as "studentName",
              st."matricule" as "studentMatricule",
              c.name as "className",
              c.id as "classId",
              sl.code as "schoolLevelCode",
              sl.label as "schoolLevelLabel"
       FROM student_risk_scores srs
       JOIN students st ON st.id = srs."studentId"
       LEFT JOIN (
         SELECT DISTINCT ON (sed."studentId") sed."studentId", sed."classId", sed."schoolLevelId"
         FROM student_enrollments sed
         WHERE sed."tenantId" = $1 AND sed."academicYearId" = $2
         ORDER BY sed."studentId", sed."createdAt" DESC
       ) se ON se."studentId" = srs."studentId"
       LEFT JOIN classes c ON c.id = se."classId"
       LEFT JOIN school_levels sl ON sl.id = se."schoolLevelId"
       WHERE srs."tenantId" = $1 AND srs."academicYearId" = $2 AND srs."quarterId" = $3
         AND srs."dropoutRiskFlag" = true
       ${extraWhere}
       ORDER BY 
         CASE WHEN srs."scoreDelta" IS NOT NULL THEN srs."scoreDelta" ELSE 0 END ASC,
         srs."totalScore" DESC`,
      params,
    );

    return rows.map(r => ({
      ...r,
      studentName: r.studentName || '—',
      studentMatricule: r.studentMatricule || '—',
      className: r.className || '—',
      // Raison(s) du décrochage (dérivée des sourceData)
      dropoutReasons: this.deriveDropoutReasons(r),
    }));
  }

  /**
   * GET /risk-score/dropout/stats
   * Statistiques agrégées sur le décrochage.
   */
  @Get('stats')
  async getDropoutStats(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Query('academicYearId') academicYearId: string,
    @Query('quarterId') quarterIdParam?: string,
    @Query('schoolLevelId') schoolLevelId?: string,
  ) {
    assertDirectionAccess(user);
    if (!academicYearId) {
      throw new BadRequestException('academicYearId est requis');
    }
    // ⭐ 2026-12-18 — quarterId optionnel : résolu automatiquement.
    const quarterId = await this.calculator.resolveQuarterId(tenantId, academicYearId, quarterIdParam);
    if (!quarterId) {
      throw new BadRequestException('Aucune période académique définie pour cette année scolaire');
    }

    // ⭐ 2026-12-18 (I1) — périmètre EFFECTIF = scope ∩ filtre niveau demandé.
    //    ⭐ FIX 2026-12-19 : garde anti-tableau-vide (HTTP 500 Prisma).
    const levelIds = await computeEffectiveLevelIds(this.prisma, tenantId, user?.scope, schoolLevelId);
    const params: any[] = [tenantId, academicYearId, quarterId];
    let levelFilter = '';
    if (hasLevelFilter(levelIds)) {
      params.push(levelIds);
      levelFilter = enrollmentLevelExistsSql('se2', 'student_risk_scores', params.length);
    }

    const rows = await this.prisma.$queryRawUnsafe<any[]>(
      `SELECT 
         COUNT(*) as total_students,
         COUNT(*) FILTER (WHERE "dropoutRiskFlag" = true) as dropout_count,
         COUNT(*) FILTER (WHERE "dropoutRiskFlag" = true AND "riskLevel" = 'HIGH') as dropout_high,
         COUNT(*) FILTER (WHERE "dropoutRiskFlag" = true AND "riskLevel" = 'CRITICAL') as dropout_critical,
         COALESCE(AVG("scoreDelta") FILTER (WHERE "dropoutRiskFlag" = true), 0) as avg_score_delta,
         COALESCE(MIN("scoreDelta") FILTER (WHERE "dropoutRiskFlag" = true), 0) as worst_score_delta
       FROM student_risk_scores
       WHERE "tenantId" = $1 AND "academicYearId" = $2 AND "quarterId" = $3 ${levelFilter}`,
      params,
    );

    // ⭐ bySchoolLevel — décrochage par niveau du périmètre (indépendant du
    //    filtre client) : cartes par niveau de l'onglet Décrochage.
    //    ⭐ FIX 2026-12-19 : garde anti-tableau-vide (HTTP 500 Prisma).
    const scopeIds = scopeLevelIdsOf(user?.scope);
    const byLevelParams: any[] = [tenantId, academicYearId, quarterId];
    let scopeLevelFilter = '';
    if (hasLevelFilter(scopeIds)) {
      byLevelParams.push(scopeIds);
      scopeLevelFilter = enrollmentLevelExistsSql('seb', 'srs', byLevelParams.length);
    }
    const byLevelRows = await this.prisma.$queryRawUnsafe<any[]>(
      `SELECT sl.code as "levelCode", sl.label as "levelLabel",
              COUNT(*) as total,
              COUNT(*) FILTER (WHERE srs."dropoutRiskFlag" = true) as dropout
       FROM student_risk_scores srs
       JOIN (
         SELECT DISTINCT ON (sed."studentId") sed."studentId", sed."schoolLevelId"
         FROM student_enrollments sed
         WHERE sed."tenantId" = $1 AND sed."academicYearId" = $2
         ORDER BY sed."studentId", sed."createdAt" DESC
       ) se ON se."studentId" = srs."studentId"
       JOIN school_levels sl ON sl.id = se."schoolLevelId"
       WHERE srs."tenantId" = $1 AND srs."academicYearId" = $2 AND srs."quarterId" = $3 ${scopeLevelFilter}
       GROUP BY sl.code, sl.label, sl."order"
       ORDER BY sl."order" ASC`,
      byLevelParams,
    );

    const r = rows[0] || {};
    const total = Number(r.total_students) || 0;
    const dropoutCount = Number(r.dropout_count) || 0;

    return {
      totalStudents: total,
      dropoutCount,
      dropoutRate: total > 0 ? (dropoutCount / total) * 100 : 0,
      bySeverity: {
        HIGH: Number(r.dropout_high) || 0,
        CRITICAL: Number(r.dropout_critical) || 0,
      },
      bySchoolLevel: byLevelRows.map(b => ({
        levelCode: b.levelCode,
        levelLabel: b.levelLabel,
        totalStudents: Number(b.total) || 0,
        dropoutCount: Number(b.dropout) || 0,
      })),
      avgScoreDelta: Number(r.avg_score_delta) || 0,
      worstScoreDelta: Number(r.worst_score_delta) || 0,
    };
  }

  /**
   * GET /risk-score/dropout/trends
   * Tendance du décrochage sur les trimestres de l'année.
   */
  @Get('trends')
  async getDropoutTrends(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Query('academicYearId') academicYearId: string,
    @Query('schoolLevelId') schoolLevelId?: string,
  ) {
    assertDirectionAccess(user);
    if (!academicYearId) {
      throw new BadRequestException('academicYearId est requis');
    }

    // ⭐ 2026-12-18 (I1) — périmètre EFFECTIF = scope ∩ filtre niveau demandé.
    //    ⭐ FIX 2026-12-19 : garde anti-tableau-vide (HTTP 500 Prisma).
    const levelIds = await computeEffectiveLevelIds(this.prisma, tenantId, user?.scope, schoolLevelId);
    const trendParams: any[] = [tenantId, academicYearId];
    let levelFilter = '';
    if (hasLevelFilter(levelIds)) {
      trendParams.push(levelIds);
      levelFilter = enrollmentLevelExistsSql('se2', 'srs', trendParams.length);
    }

    // ⭐ 2026-12-18 — tendances UNIFIÉES sur les DEUX tables de périodes :
    //    academic_periods (source de vérité, dates correctes) UNION quarters
    //    (historique éventuel, sans doublon par id ni par nom) — fini le
    //    tableau de tendances vide quand la ligne quarters est absente ou
    //    aberrante chez un tenant.
    const rows = await this.prisma.$queryRawUnsafe<any[]>(
      `WITH periods AS (
         SELECT ap.id AS "periodId", ap.name AS "periodName",
                ap."periodOrder"::int AS "periodNumber", ap."startDate"
         FROM academic_periods ap
         WHERE ap."tenantId" = $1 AND ap."academicYearId" = $2
         UNION ALL
         SELECT q.id, q.name, q.number::int, q."startDate"
         FROM quarters q
         WHERE q."tenantId" = $1 AND q."academicYearId" = $2
           AND NOT EXISTS (
             SELECT 1 FROM academic_periods ap2
             WHERE ap2."tenantId" = $1 AND ap2."academicYearId" = $2
               AND ap2.id = q.id
           )
           AND NOT EXISTS (
             SELECT 1 FROM academic_periods ap3
             WHERE ap3."tenantId" = $1 AND ap3."academicYearId" = $2
               AND ap3.name = q.name
           )
       )
       SELECT p."periodId" AS "quarterId",
              p."periodName" AS "quarterName",
              p."periodNumber" AS "quarterNumber",
              COUNT(srs.id) as total_students,
              COUNT(srs.id) FILTER (WHERE srs."dropoutRiskFlag" = true) as dropout_count,
              COALESCE(AVG(srs."totalScore"), 0) as avg_score,
              COALESCE(AVG(srs."conductScore"), 0) as avg_conduct,
              COALESCE(AVG(srs."pedagogyScore"), 0) as avg_pedagogy,
              COALESCE(AVG(srs."attendanceScore"), 0) as avg_attendance
       FROM periods p
       LEFT JOIN student_risk_scores srs ON srs."quarterId" = p."periodId"
         AND srs."tenantId" = $1
         AND srs."academicYearId" = $2 ${levelFilter}
       GROUP BY p."periodId", p."periodName", p."periodNumber", p."startDate"
       ORDER BY p."startDate" ASC NULLS LAST`,
      trendParams,
    );

    return rows.map(r => ({
      quarterId: r.quarterId,
      quarterName: r.quarterName,
      quarterNumber: r.quarterNumber,
      totalStudents: Number(r.total_students) || 0,
      dropoutCount: Number(r.dropout_count) || 0,
      dropoutRate: Number(r.total_students) > 0
        ? (Number(r.dropout_count) / Number(r.total_students)) * 100
        : 0,
      averages: {
        total: Number(r.avg_score) || 0,
        conduct: Number(r.avg_conduct) || 0,
        pedagogy: Number(r.avg_pedagogy) || 0,
        attendance: Number(r.avg_attendance) || 0,
      },
    }));
  }

  // ─── HELPERS ──────────────────────────────────────────────────────────

  private deriveDropoutReasons(score: any): string[] {
    const reasons: string[] = [];
    const sourceData = typeof score.sourceData === 'string'
      ? JSON.parse(score.sourceData || '{}')
      : score.sourceData || {};

    // Raison 1 : dégradation du score
    if (score.scoreDelta !== null && score.scoreDelta !== undefined && score.scoreDelta < -5) {
      reasons.push(`Score en baisse de ${Math.abs(score.scoreDelta).toFixed(1)} pts vs trimestre précédent`);
    }

    // Raison 2 : taux d'absence élevé
    const attendance = sourceData.attendance;
    if (attendance && attendance.absenceRate > 0.15) {
      reasons.push(`Taux d'absence élevé : ${(attendance.absenceRate * 100).toFixed(0)}% (${attendance.absent} jours)`);
    }

    // Raison 3 : chute de conduite
    const conduct = sourceData.conduct;
    if (conduct && (conduct.reference - conduct.final) >= 5) {
      reasons.push(`Conduite en chute : ${conduct.final}/${conduct.reference} (-${conduct.reference - conduct.final} pts)`);
    }

    // Raison 4 : moyenne pédagogique faible
    const pedagogy = sourceData.pedagogy;
    if (pedagogy && pedagogy.generalAverage < 8) {
      reasons.push(`Moyenne pédagogique faible : ${pedagogy.generalAverage.toFixed(1)}/20`);
    }

    return reasons;
  }
}
