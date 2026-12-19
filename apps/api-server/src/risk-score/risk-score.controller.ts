/**
 * ============================================================================
 * RISK SCORE CONTROLLER
 * ============================================================================
 *
 * Endpoints :
 *   GET  /risk-score/students              — Liste des scores par élève
 *   GET  /risk-score/students/:id          — Détail du score d'un élève
 *   GET  /risk-score/dashboard             — Statistiques agrégées
 *   GET  /risk-score/settings              — Configuration du tenant
 *   PUT  /risk-score/settings              — Modifier la configuration
 *   POST /risk-score/recalculate           — Recalculer pour tout le tenant
 * ============================================================================
 */

import {
  Controller, Get, Post, Put, Body, Param, Query, Logger, BadRequestException, ForbiddenException,
} from '@nestjs/common';
import { TenantId } from '../common/decorators/tenant-id.decorator';
import { CurrentUser } from '../common/decorators/current-user.decorator';
import { PrismaService } from '../database/prisma.service';
import { RiskScoreCalculatorService } from './risk-score-calculator.service';
import {
  scopeLevelIds, isDirectionAccess, recalculationLevelIds,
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

@Controller('risk-score')
export class RiskScoreController {
  private readonly logger = new Logger(RiskScoreController.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly calculator: RiskScoreCalculatorService,
  ) {}

  /**
   * GET /risk-score/students
   * Liste les scores de risque pour un tenant + trimestre.
   * Filtres : quarterId (auto), riskLevel, classId, dropoutOnly, schoolLevelId.
   */
  @Get('students')
  async listStudentScores(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Query('academicYearId') academicYearId: string,
    @Query('quarterId') quarterIdParam?: string,
    @Query('riskLevel') riskLevel?: string,
    @Query('classId') classId?: string,
    @Query('dropoutOnly') dropoutOnly?: string,
    @Query('schoolLevelId') schoolLevelId?: string,
    @Query('limit') limit?: string,
  ) {
    assertDirectionAccess(user);
    if (!academicYearId) {
      throw new BadRequestException('academicYearId est requis');
    }
    // ⭐ 2026-12-18 — quarterId OPTIONNEL : résolu automatiquement (période
    //    active / courante) — l'espace directeur devient automatique.
    const quarterId = await this.calculator.resolveQuarterId(tenantId, academicYearId, quarterIdParam);
    if (!quarterId) {
      throw new BadRequestException(
        'Aucune période académique définie pour cette année scolaire — créez les trimestres dans Paramètres → Année scolaire',
      );
    }

    const maxLimit = Math.min(parseInt(limit || '500', 10), 1000);
    const params: any[] = [tenantId, academicYearId, quarterId];
    let extraWhere = '';

    // ⭐ 2026-12-18 (I1) — périmètre EFFECTIF = scope du compte ∩ filtre niveau
    //    demandé (sélecteur Maternelle/Primaire/Secondaire) ; filtre aligné sur
    //    le NIVEAU D'INSCRIPTION (même colonne que le recalcul).
    //    ⭐ FIX 2026-12-19 : hasLevelFilter — un tableau VIDE n'est JAMAIS bindé
    //    dans ANY($n::text[]) (Prisma ne sait pas typer un array vide → HTTP 500
    //    sur tout l'Espace Directeur) ; [] (compte scopé sans niveau) = résultat
    //    vide immédiat, fail-closed sans requête SQL.
    const levelIds = await computeEffectiveLevelIds(this.prisma, tenantId, user?.scope, schoolLevelId);
    if (hasLevelFilter(levelIds)) {
      params.push(levelIds);
      extraWhere += enrollmentLevelExistsSql('se2', 'srs', params.length);
    } else if (Array.isArray(levelIds)) {
      return []; // périmètre résolu vide → aucune ligne (fail-closed)
    }
    if (riskLevel) {
      params.push(riskLevel);
      extraWhere += ` AND srs."riskLevel" = $${params.length}`;
    }
    if (classId) {
      params.push(classId);
      extraWhere += ` AND se."classId" = $${params.length}`;
    }
    if (dropoutOnly === 'true') {
      extraWhere += ` AND srs."dropoutRiskFlag" = true`;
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
       ${extraWhere}
       ORDER BY srs."totalScore" DESC
       LIMIT ${maxLimit}`,
      params,
    );

    return rows.map(r => ({
      ...r,
      studentName: r.studentName || '—',
      studentMatricule: r.studentMatricule || '—',
      className: r.className || '—',
      schoolLevelCode: r.schoolLevelCode || null,
      schoolLevelLabel: r.schoolLevelLabel || null,
    }));
  }

  /**
   * GET /risk-score/students/:id
   * Détail du score d'un élève (avec sourceData pour audit).
   */
  @Get('students/:id')
  async getStudentScore(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Param('id') studentId: string,
    @Query('academicYearId') academicYearId: string,
    @Query('quarterId') quarterIdParam?: string,
  ) {
    assertDirectionAccess(user);
    if (!academicYearId) {
      throw new BadRequestException('academicYearId est requis');
    }
    const quarterId = await this.calculator.resolveQuarterId(tenantId, academicYearId, quarterIdParam);
    if (!quarterId) {
      throw new BadRequestException('Aucune période académique définie pour cette année scolaire');
    }

    // ⭐ Périmètre niveau fail-closed — l'élève demandé doit être dans le
    // périmètre du compte connecté (fin de la lecture par UUID hors périmètre).
    // ⭐ 2026-12-18 (I1) — FIX bind $5 : le paramètre du filtre niveau est
    //    désormais poussé dans le tableau params (avant : SQL avec $5 non
    //    bindé → erreur Prisma 500 sur la fiche détail de tout directeur scopé).
    const levelIds = scopeLevelIdsOf(user?.scope);
    const params: any[] = [tenantId, studentId, academicYearId, quarterId];
    let scopeFilter = '';
    if (hasLevelFilter(levelIds)) {
      params.push(levelIds);
      scopeFilter = enrollmentLevelExistsSql('se3', 'srs', params.length);
    }

    const rows = await this.prisma.$queryRawUnsafe<any[]>(
      `SELECT srs.*, 
              st."firstName" || ' ' || st."lastName" as "studentName",
              st."matricule" as "studentMatricule",
              c.name as "className"
       FROM student_risk_scores srs
       JOIN students st ON st.id = srs."studentId"
       LEFT JOIN student_enrollments se ON se."studentId" = srs."studentId"
         AND se."academicYearId" = srs."academicYearId"
       LEFT JOIN classes c ON c.id = se."classId"
       WHERE srs."tenantId" = $1 AND srs."studentId" = $2 
         AND srs."academicYearId" = $3 AND srs."quarterId" = $4
       ${scopeFilter}
       LIMIT 1`,
      params,
    );

    if (rows.length === 0) {
      // Pas de score en cache → calculer à la volée
      const result = await this.calculator.calculateForStudent(
        tenantId, studentId, academicYearId, quarterId,
      );
      if (!result) {
        return { found: false, message: 'Risk score module disabled or no data available' };
      }
      return {
        found: true,
        cached: false,
        ...result,
        studentId,
      };
    }

    return {
      found: true,
      cached: true,
      ...rows[0],
    };
  }

  /**
   * GET /risk-score/dashboard
   * Statistiques agrégées pour le tableau de bord Directeur.
   * ⭐ 2026-12-18 (I1) — paramètre schoolLevelId (sélecteur Maternelle /
   *    Primaire / Secondaire, intersecté avec le périmètre du compte) +
   *    agrégation bySchoolLevel : une ligne par niveau du périmètre (le
   *    promoteur voit les 3 niveaux, le directeur MAT_PRI ses 2 niveaux…)
   *    pour les cartes « par niveau scolaire » de l'Espace Directeur.
   */
  @Get('dashboard')
  async getDashboard(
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
    // ⭐ 2026-12-18 — quarterId OPTIONNEL : résolu automatiquement (période
    //    active / courante de l'année) — plus de blocage « Sélectionnez un
    //    trimestre » quand l'année ne porte pas activeQuarterId.
    const quarterId = await this.calculator.resolveQuarterId(tenantId, academicYearId, quarterIdParam);
    if (!quarterId) {
      throw new BadRequestException(
        'Aucune période académique définie pour cette année scolaire — créez les trimestres dans Paramètres → Année scolaire',
      );
    }

    // ⭐ Périmètre EFFECTIF (scope ∩ filtre demandé) pour les stats globales.
    const levelIds = await computeEffectiveLevelIds(this.prisma, tenantId, user?.scope, schoolLevelId);
    const params: any[] = [tenantId, academicYearId, quarterId];
    let levelFilter = '';
    if (hasLevelFilter(levelIds)) {
      params.push(levelIds);
      levelFilter = enrollmentLevelExistsSql('se2', 'student_risk_scores', params.length);
    } else if (Array.isArray(levelIds)) {
      // Périmètre résolu vide → tableau de bord vide (fail-closed, sans SQL).
      return {
        total: 0,
        byLevel: { LOW: 0, MODERATE: 0, HIGH: 0, CRITICAL: 0 },
        bySchoolLevel: [],
        dropoutCount: 0,
        averages: { total: 0, conduct: 0, pedagogy: 0, attendance: 0 },
        calculatedAt: new Date().toISOString(),
        resolvedQuarterId: quarterId,
      };
    }

    const rows = await this.prisma.$queryRawUnsafe<any[]>(
      `SELECT 
         COUNT(*) as total,
         COUNT(*) FILTER (WHERE "riskLevel" = 'LOW') as low,
         COUNT(*) FILTER (WHERE "riskLevel" = 'MODERATE') as moderate,
         COUNT(*) FILTER (WHERE "riskLevel" = 'HIGH') as high,
         COUNT(*) FILTER (WHERE "riskLevel" = 'CRITICAL') as critical,
         COUNT(*) FILTER (WHERE "dropoutRiskFlag" = true) as dropout,
         COALESCE(AVG("totalScore"), 0) as avg_score,
         COALESCE(AVG("conductScore"), 0) as avg_conduct,
         COALESCE(AVG("pedagogyScore"), 0) as avg_pedagogy,
         COALESCE(AVG("attendanceScore"), 0) as avg_attendance
       FROM student_risk_scores
       WHERE "tenantId" = $1 AND "academicYearId" = $2 AND "quarterId" = $3 ${levelFilter}`,
      params,
    );

    // ⭐ bySchoolLevel — périmètre du compte SEULEMENT (indépendant du filtre
    //    client) : les cartes par niveau restent visibles même quand un seul
    //    niveau est sélectionné (navigation directe entre niveaux).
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
              COUNT(*) FILTER (WHERE srs."riskLevel" = 'HIGH') as high,
              COUNT(*) FILTER (WHERE srs."riskLevel" = 'CRITICAL') as critical,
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
    return {
      total: Number(r.total) || 0,
      byLevel: {
        LOW: Number(r.low) || 0,
        MODERATE: Number(r.moderate) || 0,
        HIGH: Number(r.high) || 0,
        CRITICAL: Number(r.critical) || 0,
      },
      bySchoolLevel: byLevelRows.map(b => ({
        levelCode: b.levelCode,
        levelLabel: b.levelLabel,
        total: Number(b.total) || 0,
        high: Number(b.high) || 0,
        critical: Number(b.critical) || 0,
        dropout: Number(b.dropout) || 0,
      })),
      dropoutCount: Number(r.dropout) || 0,
      averages: {
        total: Number(r.avg_score) || 0,
        conduct: Number(r.avg_conduct) || 0,
        pedagogy: Number(r.avg_pedagogy) || 0,
        attendance: Number(r.avg_attendance) || 0,
      },
      calculatedAt: new Date().toISOString(),
      resolvedQuarterId: quarterId,
    };
  }

  /**
   * GET /risk-score/settings
   * Récupère la configuration du tenant.
   */
  @Get('settings')
  async getSettings(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
  ) {
    assertDirectionAccess(user);
    const rows = await this.prisma.$queryRawUnsafe<any[]>(
      `SELECT * FROM risk_score_settings WHERE "tenantId" = $1 LIMIT 1`,
      [tenantId],
    );
    if (rows.length === 0) {
      // Retourner les valeurs par défaut
      return {
        conductWeight: 40,
        pedagogyWeight: 40,
        attendanceWeight: 20,
        lowThreshold: 20,
        moderateThreshold: 40,
        highThreshold: 70,
        dropoutScoreDeltaThreshold: 10,
        dropoutAbsenceRateThreshold: 0.15,
        dropoutConductDropThreshold: 5,
        pedagogyReferenceAverage: 10,
        isEnabled: true,
      };
    }
    return rows[0];
  }

  /**
   * PUT /risk-score/settings
   * Modifie la configuration (Directeur only).
   */
  @Put('settings')
  async updateSettings(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Body() body: {
      conductWeight?: number;
      pedagogyWeight?: number;
      attendanceWeight?: number;
      lowThreshold?: number;
      moderateThreshold?: number;
      highThreshold?: number;
      dropoutScoreDeltaThreshold?: number;
      dropoutAbsenceRateThreshold?: number;
      dropoutConductDropThreshold?: number;
      pedagogyReferenceAverage?: number;
      isEnabled?: boolean;
    },
  ) {
    assertDirectionAccess(user);
    // Validation : les poids doivent sommer à 100
    const cw = body.conductWeight ?? 40;
    const pw = body.pedagogyWeight ?? 40;
    const aw = body.attendanceWeight ?? 20;
    if (cw + pw + aw !== 100) {
      throw new BadRequestException(
        `Les pondérations doivent sommer à 100 (actuel: ${cw + pw + aw})`,
      );
    }

    await this.prisma.$executeRawUnsafe(
      `INSERT INTO risk_score_settings 
        ("tenantId", "conductWeight", "pedagogyWeight", "attendanceWeight",
         "lowThreshold", "moderateThreshold", "highThreshold",
         "dropoutScoreDeltaThreshold", "dropoutAbsenceRateThreshold", "dropoutConductDropThreshold",
         "pedagogyReferenceAverage", "isEnabled", "createdAt", "updatedAt")
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, now(), now())
       ON CONFLICT ("tenantId")
       DO UPDATE SET
         "conductWeight" = $2,
         "pedagogyWeight" = $3,
         "attendanceWeight" = $4,
         "lowThreshold" = $5,
         "moderateThreshold" = $6,
         "highThreshold" = $7,
         "dropoutScoreDeltaThreshold" = $8,
         "dropoutAbsenceRateThreshold" = $9,
         "dropoutConductDropThreshold" = $10,
         "pedagogyReferenceAverage" = $11,
         "isEnabled" = $12,
         "updatedAt" = now()`,
      tenantId,
      cw, pw, aw,
      body.lowThreshold ?? 20,
      body.moderateThreshold ?? 40,
      body.highThreshold ?? 70,
      body.dropoutScoreDeltaThreshold ?? 10,
      body.dropoutAbsenceRateThreshold ?? 0.15,
      body.dropoutConductDropThreshold ?? 5,
      body.pedagogyReferenceAverage ?? 10,
      body.isEnabled ?? true,
    );

    this.logger.log(`Risk score settings updated by ${user?.id} for tenant ${tenantId}`);
    return { success: true };
  }

  /**
   * POST /risk-score/recalculate
   * Recalcule les scores pour TOUS les élèves du tenant + trimestre.
   * (Directeur only — opération lourde)
   */
  @Post('recalculate')
  async recalculate(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Body() body: { academicYearId: string; quarterId?: string },
  ) {
    assertDirectionAccess(user);
    if (!body.academicYearId) {
      throw new BadRequestException('academicYearId est requis');
    }
    // ⭐ 2026-12-18 — quarterId optionnel : résolu automatiquement.
    const quarterId = await this.calculator.resolveQuarterId(tenantId, body.academicYearId, body.quarterId);
    if (!quarterId) {
      throw new BadRequestException('Aucune période académique définie pour cette année scolaire');
    }

    // ⭐ Périmètre du recalcul : un directeur ne recalcule QUE ses niveaux
    // (fail-closed) — le promoteur recalcule tout le tenant.
    const levelIds = recalculationLevelIds(user);
    this.logger.log(
      `Risk score recalculation requested by ${user?.id} for tenant ${tenantId}, quarter ${quarterId}` +
        (levelIds ? ` (scope: ${levelIds.length} niveau(x))` : ' (tous niveaux)'),
    );

    const result = await this.calculator.calculateForAllStudents(
      tenantId,
      body.academicYearId,
      quarterId,
      levelIds,
    );

    return {
      success: true,
      ...result,
      message: `${result.calculated} élève(s) recalculé(s), ${result.errors} erreur(s)`,
    };
  }
}
