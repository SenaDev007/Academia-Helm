/**
 * ============================================================================
 * RISK SCORE CALCULATOR SERVICE
 * ============================================================================
 *
 * Calcule le score de risque d'un élève en croisant 3 signaux :
 *   1. Conduite (conduct_ledger) — 40 pts
 *   2. Pédagogie (StudentPeriodAverage) — 40 pts
 *   3. Assiduité (AttendanceRecord) — 20 pts
 *
 * Formule :
 *   conductScore    = 40 × (1 - conduct_final / conduct_reference) + bonus severity
 *   pedagogyScore   = 40 × max(0, (reference - generalAverage) / reference)
 *   attendanceScore = 12×absenceRate + 5×lateRate + 3×unexcusedRate
 *   totalScore      = conductScore + pedagogyScore + attendanceScore (0-100)
 *
 * Catégories : LOW (0-19) / MODERATE (20-39) / HIGH (40-69) / CRITICAL (70+)
 *
 * Dropout flag : true si dégradation vs trimestre précédent > seuil
 * ============================================================================
 */

import { Injectable, Logger } from '@nestjs/common';
import { PrismaService } from '../database/prisma.service';
import {
  OFFICIAL_LIST_ENROLLMENT_STATUSES,
  OFFICIAL_LIST_EXCLUDED_STUDENT_STATUSES,
} from '../common/constants/official-list-statuses';

export interface RiskScoreSourceData {
  conduct?: {
    reference: number;
    deducted: number;
    final: number;
    sanctionCount: number;
    criticalCount: number;
  };
  pedagogy?: {
    generalAverage: number;
    classAverage?: number;
    rank?: number;
    classSize?: number;
  };
  attendance?: {
    totalDays: number;
    absent: number;
    late: number;
    excused: number;
    absenceRate: number;
    lateRate: number;
    unexcusedRate: number;
  };
}

export interface RiskScoreResult {
  conductScore: number;
  pedagogyScore: number;
  attendanceScore: number;
  totalScore: number;
  riskLevel: 'LOW' | 'MODERATE' | 'HIGH' | 'CRITICAL';
  dropoutRiskFlag: boolean;
  sourceData: RiskScoreSourceData;
  previousQuarterScore?: number;
  scoreDelta?: number;
}

export interface RiskScoreSettings {
  conductWeight: number;
  pedagogyWeight: number;
  attendanceWeight: number;
  lowThreshold: number;
  moderateThreshold: number;
  highThreshold: number;
  dropoutScoreDeltaThreshold: number;
  dropoutAbsenceRateThreshold: number;
  dropoutConductDropThreshold: number;
  pedagogyReferenceAverage: number;
  isEnabled: boolean;
}

@Injectable()
export class RiskScoreCalculatorService {
  private readonly logger = new Logger(RiskScoreCalculatorService.name);

  constructor(private readonly prisma: PrismaService) {}

  /**
   * ⭐ 2026-12-18 (retour promoteur — « l'espace directeur doit être
   *    automatique et dynamique ») — résolution AUTOMATIQUE du trimestre
   *    courant quand l'appelant n'en fournit pas :
   *      1. quarterId explicite → utilisé tel quel ;
   *      2. période ACTIVE (isActive=true) de l'année ;
   *      3. période CONTENANT aujourd'hui (startDate ≤ now ≤ endDate) ;
   *      4. à défaut la PREMIÈRE période future ;
   *      5. à défaut la DERNIÈRE période de l'année (periodOrder desc).
   * Retourne null si l'année n'a aucune période (l'appelant répond alors
   * avec un message clair).
   */
  async resolveQuarterId(
    tenantId: string,
    academicYearId: string,
    quarterId?: string | null,
  ): Promise<string | null> {
    if (quarterId && quarterId.trim()) return quarterId.trim();
    const periods = (await this.prisma.academicPeriod.findMany({
      where: { tenantId, academicYearId },
      orderBy: [{ periodOrder: 'asc' }],
      select: {
        id: true, name: true, type: true, periodOrder: true,
        startDate: true, endDate: true, isActive: true, isClosed: true,
      },
    })) as any[];

    // ⭐ 2026-12-18 (I1) — REPLI quarters : un tenant sans academic_periods
    //    (année créée avant la migration des périodes) reste servie par la
    //    table quarters historique — fin du 400 « Aucune période académique
    //    définie » qui vidait l'Espace Directeur de ces écoles.
    if (periods.length === 0) {
      const quarters = await this.prisma.quarter.findMany({
        where: { tenantId, academicYearId },
        orderBy: [{ number: 'asc' }],
        select: {
          id: true, name: true, number: true,
          startDate: true, endDate: true, isCurrent: true,
        },
      });
      if (quarters.length === 0) return null;
      const current = quarters.find((q: any) => q.isCurrent);
      if (current) return current.id;
      const now = new Date();
      const containing = quarters.find(
        (q: any) => new Date(q.startDate) <= now && now <= new Date(q.endDate),
      );
      if (containing) return containing.id;
      const future = quarters.find((q: any) => new Date(q.startDate) > now);
      if (future) return future.id;
      const last = [...quarters].sort((a: any, b: any) => b.number - a.number)[0];
      return last?.id ?? null;
    }

    const active = periods.find((p) => p.isActive && !p.isClosed);
    if (active) return active.id;

    const now = new Date();
    const containing = periods.find(
      (p) => new Date(p.startDate) <= now && now <= new Date(p.endDate),
    );
    if (containing) return containing.id;

    const future = periods.find((p) => new Date(p.startDate) > now);
    if (future) return future.id;

    const last = [...periods].sort((a, b) => b.periodOrder - a.periodOrder)[0];
    return last?.id ?? null;
  }

  /**
   * Calcule le score de risque pour un élève + trimestre donné.
   */
  async calculateForStudent(
    tenantId: string,
    studentId: string,
    academicYearId: string,
    quarterId: string,
  ): Promise<RiskScoreResult | null> {
    // 1. Charger les settings du tenant
    const settings = await this.getSettings(tenantId);
    if (!settings.isEnabled) {
      return null;
    }

    // 2. Charger les 3 sources de données en parallèle
    const [conductData, pedagogyData, attendanceData] = await Promise.all([
      this.loadConductData(tenantId, studentId, quarterId),
      this.loadPedagogyData(tenantId, studentId, academicYearId, quarterId),
      this.loadAttendanceData(tenantId, studentId, academicYearId, quarterId),
    ]);

    const sourceData: RiskScoreSourceData = {
      conduct: conductData,
      pedagogy: pedagogyData,
      attendance: attendanceData,
    };

    // 3. Calculer les 3 sous-scores (normalisés sur 100 puis pondérés)
    const conductScoreRaw = this.calculateConductScore(conductData, settings);
    const pedagogyScoreRaw = this.calculatePedagogyScore(pedagogyData, settings);
    const attendanceScoreRaw = this.calculateAttendanceScore(attendanceData, settings);

    // Pondération selon les settings (par défaut 40/40/20)
    const totalWeight = settings.conductWeight + settings.pedagogyWeight + settings.attendanceWeight;
    const conductScore = totalWeight > 0 ? (conductScoreRaw * settings.conductWeight / 100) : 0;
    const pedagogyScore = totalWeight > 0 ? (pedagogyScoreRaw * settings.pedagogyWeight / 100) : 0;
    const attendanceScore = totalWeight > 0 ? (attendanceScoreRaw * settings.attendanceWeight / 100) : 0;

    const totalScore = Math.round((conductScore + pedagogyScore + attendanceScore) * 10) / 10;

    // 4. Catégorisation
    const riskLevel = this.categorize(totalScore, settings);

    // 5. Comparaison vs trimestre précédent (pour dropout flag)
    const previousScore = await this.loadPreviousQuarterScore(tenantId, studentId, academicYearId, quarterId);
    const scoreDelta = previousScore != null ? Math.round((totalScore - previousScore) * 10) / 10 : undefined;

    // 6. Dropout flag : dégradation significative
    const dropoutRiskFlag = this.computeDropoutFlag({
      scoreDelta,
      attendanceData,
      conductData,
      settings,
    });

    return {
      conductScore: Math.round(conductScore * 10) / 10,
      pedagogyScore: Math.round(pedagogyScore * 10) / 10,
      attendanceScore: Math.round(attendanceScore * 10) / 10,
      totalScore,
      riskLevel,
      dropoutRiskFlag,
      sourceData,
      previousQuarterScore: previousScore,
      scoreDelta,
    };
  }

  /**
   * Calcule les scores pour TOUS les élèves d'un tenant + trimestre.
   * Utilisé par le cron quotidien ou l'endpoint /recalculate.
   * ⭐ 2026-12-18 — levelIds (périmètre du compte connecté) : un directeur
   *    ne recalcule QUE ses niveaux (fail-closed) ; null = tout le tenant.
   */
  async calculateForAllStudents(
    tenantId: string,
    academicYearId: string,
    quarterId: string,
    levelIds?: string[] | null,
  ): Promise<{ calculated: number; errors: number }> {
    // Récupérer tous les élèves ACTIFS du tenant pour cette année
    // ⭐ 2026-12-18 (I1 — « est-ce que les données sont bien calculées ? ») :
    //    le périmètre d'élèves suit la LISTE OFFICIELLE de l'application
    //    (ACTIVE/ADMITTED/RE_ENROLLED/PROMOTED/ENROLLED/VALIDATED — même
    //    constante que les modules élèves/carte scolaire). Avant : seul le
    //    statut ACTIVE était retenu → 484 réinscrits (RE_ENROLLED) absents
    //    de l'Espace Directeur chez Mon Avenir Plus.
    // ⭐ périmètre : StudentEnrollment.schoolLevelId ∈ scope (si restreint)
    const enrollmentWhere: any = {
      tenantId,
      academicYearId,
      status: { in: OFFICIAL_LIST_ENROLLMENT_STATUSES },
      // Défense croisée niveau ÉLÈVE (cf. official-list-statuses) : un élève
      // retiré (WITHDRAWN/TRANSFERRED/EXCLUDED/ARCHIVED côté Student) dont
      // l'inscription est restée ACTIVE ne doit pas entrer dans le périmètre.
      student: {
        status: { notIn: OFFICIAL_LIST_EXCLUDED_STUDENT_STATUSES },
      },
    };
    if (Array.isArray(levelIds)) {
      if (levelIds.length === 0) return { calculated: 0, errors: 0 };
      enrollmentWhere.schoolLevelId = { in: levelIds };
    }
    const enrollments = await this.prisma.studentEnrollment.findMany({
      where: enrollmentWhere,
      select: { studentId: true },
      distinct: ['studentId'],
    });

    let calculated = 0;
    let errors = 0;

    for (const enrollment of enrollments) {
      try {
        const result = await this.calculateForStudent(
          tenantId,
          enrollment.studentId,
          academicYearId,
          quarterId,
        );
        if (result) {
          await this.persistScore(tenantId, enrollment.studentId, academicYearId, quarterId, result);
          calculated++;
        }
      } catch (err: any) {
        errors++;
        this.logger.error(
          `calculateForAllStudents: failed for student ${enrollment.studentId}: ${err.message}`,
        );
      }
    }

    this.logger.log(
      `Risk scores calculated for tenant ${tenantId}, quarter ${quarterId}: ${calculated} OK, ${errors} errors`,
    );
    return { calculated, errors };
  }

  // ─── SOUS-SCORES ──────────────────────────────────────────────────────

  /**
   * Score conduite (0-100).
   * - 100 × (1 - conduct_final / conduct_reference) si conduct_final < conduct_reference
   * - 0 si conduct_final >= conduct_reference (aucun point déduit)
   * - Bonus +10 si sanctions CRITICAL récentes
   */
  private calculateConductScore(
    data: RiskScoreSourceData['conduct'] | undefined,
    settings: RiskScoreSettings,
  ): number {
    if (!data) return 0; // Pas de données → pas de risque détecté

    const reference = data.reference || 20;
    const final = data.final ?? reference;

    // Ratio de points déduits
    const deductionRatio = reference > 0 ? Math.max(0, 1 - final / reference) : 0;
    let score = deductionRatio * 100;

    // Bonus si sanctions critiques
    if (data.criticalCount > 0) {
      score = Math.min(100, score + 10);
    }

    return Math.round(score * 10) / 10;
  }

  /**
   * Score pédagogie (0-100).
   * - 100 × max(0, (reference - generalAverage) / reference) si generalAverage < reference
   * - 0 si generalAverage >= reference
   * - Bonus +10 si rank < 75% de la classe (en difficulté relative)
   */
  private calculatePedagogyScore(
    data: RiskScoreSourceData['pedagogy'] | undefined,
    settings: RiskScoreSettings,
  ): number {
    if (!data) return 0;

    const reference = settings.pedagogyReferenceAverage || 10;
    const avg = data.generalAverage ?? reference;

    // Ratio d'écart par rapport à la référence
    const deficitRatio = reference > 0 ? Math.max(0, (reference - avg) / reference) : 0;
    let score = deficitRatio * 100;

    // Bonus si l'élève est dans le dernier quartile de sa classe
    if (data.rank && data.classSize && data.classSize > 0) {
      const rankRatio = data.rank / data.classSize;
      if (rankRatio > 0.75) {
        score = Math.min(100, score + 10);
      }
    }

    return Math.round(score * 10) / 10;
  }

  /**
   * Score assiduité (0-100).
   * - 60% × tauxAbsence (non justifiée)
   * - 25% × tauxRetard
   * - 15% × tauxNonExcusé (absences sans justification)
   * Plancher à 100 si tauxAbsence > 30%.
   */
  private calculateAttendanceScore(
    data: RiskScoreSourceData['attendance'] | undefined,
    settings: RiskScoreSettings,
  ): number {
    if (!data || data.totalDays === 0) return 0;

    const absenceRate = data.absenceRate || 0;
    const lateRate = data.lateRate || 0;
    const unexcusedRate = data.unexcusedRate || 0;

    let score = (absenceRate * 60) + (lateRate * 25) + (unexcusedRate * 15);
    score = Math.min(100, score * 100);

    // Plancher 100 si plus de 30% d'absences
    if (absenceRate > 0.30) {
      score = 100;
    }

    return Math.round(score * 10) / 10;
  }

  // ─── HELPERS ──────────────────────────────────────────────────────────

  private categorize(score: number, settings: RiskScoreSettings): 'LOW' | 'MODERATE' | 'HIGH' | 'CRITICAL' {
    if (score >= settings.highThreshold) return 'CRITICAL';
    if (score >= settings.moderateThreshold) return 'HIGH';
    if (score >= settings.lowThreshold) return 'MODERATE';
    return 'LOW';
  }

  private computeDropoutFlag(params: {
    scoreDelta?: number;
    attendanceData?: RiskScoreSourceData['attendance'];
    conductData?: RiskScoreSourceData['conduct'];
    settings: RiskScoreSettings;
  }): boolean {
    const { scoreDelta, attendanceData, conductData, settings } = params;

    // Dégradation significative du score vs N-1
    if (scoreDelta !== undefined && scoreDelta < -settings.dropoutScoreDeltaThreshold) {
      return true;
    }

    // Taux d'absence élevé
    if (attendanceData && attendanceData.absenceRate > settings.dropoutAbsenceRateThreshold) {
      return true;
    }

    // Chute de conduite (si on a les données — comparer avec référence)
    if (conductData) {
      const conductDrop = conductData.reference - conductData.final;
      if (conductDrop >= settings.dropoutConductDropThreshold) {
        return true;
      }
    }

    return false;
  }

  private async getSettings(tenantId: string): Promise<RiskScoreSettings> {
    const raw = await this.prisma.$queryRawUnsafe<any[]>(
      `SELECT * FROM risk_score_settings WHERE "tenantId" = $1 LIMIT 1`,
      [tenantId],
    );
    const row = raw[0];
    if (!row) {
      // Valeurs par défaut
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
    return {
      conductWeight: row.conductWeight ?? 40,
      pedagogyWeight: row.pedagogyWeight ?? 40,
      attendanceWeight: row.attendanceWeight ?? 20,
      lowThreshold: row.lowThreshold ?? 20,
      moderateThreshold: row.moderateThreshold ?? 40,
      highThreshold: row.highThreshold ?? 70,
      dropoutScoreDeltaThreshold: row.dropoutScoreDeltaThreshold ?? 10,
      dropoutAbsenceRateThreshold: row.dropoutAbsenceRateThreshold ?? 0.15,
      dropoutConductDropThreshold: row.dropoutConductDropThreshold ?? 5,
      pedagogyReferenceAverage: row.pedagogyReferenceAverage ?? 10,
      isEnabled: row.isEnabled ?? true,
    };
  }

  private async loadConductData(
    tenantId: string,
    studentId: string,
    quarterId: string,
  ): Promise<RiskScoreSourceData['conduct'] | undefined> {
    const rows = await this.prisma.$queryRawUnsafe<any[]>(
      `SELECT cl.*, 
              (SELECT COUNT(*) FROM sanctions s 
               WHERE s."studentId" = cl."studentId" 
                 AND s."quarterId" = cl."quarterId"
                 AND s."tenantId" = cl."tenantId"
                 AND s.status = 'ACTIVE') as sanction_count,
              (SELECT COUNT(*) FROM sanctions s 
               JOIN discipline_rules dr ON dr.id = s."ruleId"
               WHERE s."studentId" = cl."studentId" 
                 AND s."quarterId" = cl."quarterId"
                 AND s."tenantId" = cl."tenantId"
                 AND s.status = 'ACTIVE'
                 AND dr.severity = 'CRITICAL') as critical_count
       FROM conduct_ledger cl
       WHERE cl."tenantId" = $1 AND cl."studentId" = $2 AND cl."quarterId" = $3
       LIMIT 1`,
      [tenantId, studentId, quarterId],
    );
    if (rows.length === 0) return undefined;
    const r = rows[0];
    return {
      reference: Number(r.conduct_reference) || 20,
      deducted: Number(r.total_points_deducted) || 0,
      final: (Number(r.conduct_final) ?? Number(r.conduct_reference)) || 20,
      sanctionCount: Number(r.sanction_count) || 0,
      criticalCount: Number(r.critical_count) || 0,
    };
  }

  private async loadPedagogyData(
    tenantId: string,
    studentId: string,
    academicYearId: string,
    quarterId: string,
  ): Promise<RiskScoreSourceData['pedagogy'] | undefined> {
    // (a) Source historique StudentPeriodAverage (si alimentée par le tenant)
    const avg = await this.prisma.studentPeriodAverage.findFirst({
      where: {
        tenantId,
        studentId,
        academicYearId,
        periodId: quarterId,
      },
      select: {
        generalAverage: true,
        classRank: true,
        classId: true,
      },
    });
    if (avg) {
      // Récupérer la taille de la classe + moyenne de classe
      const classStats = await this.prisma.studentPeriodAverage.aggregate({
        where: {
          tenantId,
          academicYearId,
          periodId: quarterId,
          classId: avg.classId,
        },
        _avg: { generalAverage: true },
        _count: { id: true },
      });

      return {
        generalAverage: avg.generalAverage,
        classAverage: classStats._avg.generalAverage ?? undefined,
        rank: avg.classRank || undefined,
        classSize: classStats._count.id || undefined,
      };
    }

    // ⭐ (b) 2026-12-18 — source de vérité RÉELLE : les NOTES saisies
    //    (grades reliées aux évaluations de la période via evaluation.
    //    periodId) — student_period_averages n'est JAMAIS alimenté par le
    //    pipeline notes/bulletins, d'où un espace directeur vide. Même
    //    convention que MobileBffService.gradeAnalytics : Σ(score×coef)/Σcoef,
    //    absents exclus.
    const rows = await this.prisma.$queryRawUnsafe<any[]>(
      `WITH student_grades AS (
         SELECT g."score" * COALESCE(g."coefficient", 1) AS weighted,
                COALESCE(g."coefficient", 1) AS coef
         FROM grades g
         JOIN evaluations e ON e.id = g."evaluationId"
         WHERE g."tenantId" = $1 AND g."studentId" = $2
           AND e."periodId" = $3
           AND g."score" IS NOT NULL
           AND COALESCE(g."isAbsent", false) = false
       ),
       student_total AS (
         SELECT SUM(weighted) AS tw, SUM(coef) AS tc FROM student_grades
       ),
       class_totals AS (
         SELECT g."studentId",
                SUM(g."score" * COALESCE(g."coefficient", 1)) AS tw,
                SUM(COALESCE(g."coefficient", 1)) AS tc
         FROM grades g
         JOIN evaluations e ON e.id = g."evaluationId"
         WHERE g."tenantId" = $1
           AND e."periodId" = $3
           AND g."score" IS NOT NULL
           AND COALESCE(g."isAbsent", false) = false
           AND g."studentId" IN (
             SELECT se."studentId" FROM student_enrollments se
             WHERE se."tenantId" = $1 AND se."academicYearId" = $4
               AND se."status" = 'ACTIVE'
               AND se."classId" = (
                 SELECT se2."classId" FROM student_enrollments se2
                 WHERE se2."tenantId" = $1 AND se2."studentId" = $2
                   AND se2."academicYearId" = $4 AND se2."status" = 'ACTIVE'
                 ORDER BY CASE WHEN se2."classId" IS NOT NULL THEN 0 ELSE 1 END
                 LIMIT 1
               )
           )
         GROUP BY g."studentId"
       )
       SELECT
         (SELECT tw / NULLIF(tc, 0) FROM student_total) AS "studentAverage",
         (SELECT COUNT(*) FROM student_grades) AS "gradeCount",
         (SELECT AVG(tw / NULLIF(tc, 0)) FROM class_totals WHERE tc > 0) AS "classAverage",
         (SELECT COUNT(*) FROM class_totals WHERE tc > 0) AS "classSize",
         (SELECT COUNT(*) + 1 FROM class_totals ct2
           WHERE ct2.tc > 0
             AND (ct2.tw / ct2.tc) > COALESCE(
               (SELECT tw / NULLIF(tc, 0) FROM student_total), -1)) AS "rank"`,
      [tenantId, studentId, quarterId, academicYearId],
    );
    if (rows.length === 0) return undefined;
    const r = rows[0];
    const gradeCount = Number(r.gradeCount) || 0;
    if (gradeCount === 0 || r.studentAverage == null) return undefined;

    return {
      generalAverage: Number(r.studentAverage),
      classAverage: r.classAverage != null ? Number(r.classAverage) : undefined,
      rank: r.rank != null ? Number(r.rank) : undefined,
      classSize: r.classSize != null ? Number(r.classSize) : undefined,
    };
  }

  private async loadAttendanceData(
    tenantId: string,
    studentId: string,
    academicYearId: string,
    quarterId: string,
  ): Promise<RiskScoreSourceData['attendance'] | undefined> {
    // ⭐ 2026-12-18 — fenêtre de la période : le quarterId résolu est un ID
    //    d'academic_periods (période active de l'année). academic_periods est
    //    la source de vérité (dates correctes) ; quarters n'est qu'un repli
    //    (chez certains tenants la ligne quarters porte des dates aberrantes).
    const period = await this.prisma.academicPeriod.findFirst({
      where: { id: quarterId, tenantId },
      select: { startDate: true, endDate: true },
    });
    let startDate: Date | null = period?.startDate ? new Date(period.startDate) : null;
    let endDate: Date | null = period?.endDate ? new Date(period.endDate) : null;

    if (!startDate || !endDate) {
      const quarter = await this.prisma.quarter.findFirst({
        where: { id: quarterId, tenantId },
        select: { startDate: true, endDate: true },
      });
      startDate = quarter?.startDate ? new Date(quarter.startDate) : null;
      endDate = quarter?.endDate ? new Date(quarter.endDate) : null;
    }
    if (!startDate || !endDate) return undefined;

    // Tolérance amont : les pointages effectués quelques jours avant la
    // rentrée officielle comptent pour la période (données réelles observées).
    const windowStart = new Date(startDate);
    windowStart.setDate(windowStart.getDate() - 14);

    const records = await this.prisma.attendanceRecord.findMany({
      where: {
        tenantId,
        studentId,
        academicYearId,
        date: {
          gte: windowStart,
          lte: endDate,
        },
      },
      select: { status: true },
    });

    if (records.length === 0) return undefined;

    const totalDays = records.length;
    const absent = records.filter(r => r.status === 'ABSENT').length;
    const absentHalf = records.filter(r => r.status === 'ABSENT_HALF').length;
    const late = records.filter(r => r.status === 'LATE').length;
    const excused = records.filter(r => r.status === 'EXCUSED').length;

    // ⭐ Fin du double comptage : absenceRate = ABSENT (1 j) + ABSENT_HALF
    //    (½ j) sur totalDays — l'ancien code sommait absent + unexcused (=
    //    absent) → taux ×2. unexcused = absences non justifiées (ABSENT).
    const absentEquivalent = absent + 0.5 * absentHalf;
    const unexcused = absent;

    return {
      totalDays,
      absent: absentEquivalent,
      late,
      excused,
      absenceRate: totalDays > 0 ? absentEquivalent / totalDays : 0,
      lateRate: totalDays > 0 ? late / totalDays : 0,
      unexcusedRate: totalDays > 0 ? unexcused / totalDays : 0,
    };
  }

  private async loadPreviousQuarterScore(
    tenantId: string,
    studentId: string,
    academicYearId: string,
    currentQuarterId: string,
  ): Promise<number | null> {
    // ⭐ 2026-12-18 — robuste aux DEUX tables de périodes : le courant est un
    //    id d'academic_periods (résolution auto) mais des scores historiques
    //    peuvent être rattachés à des ids de quarters. On cherche le score le
    //    plus récent attaché à une période ANTÉRIEURE (fin avant le début du
    //    courant), sans JOIN quarters obligatoire.
    const rows = await this.prisma.$queryRawUnsafe<any[]>(
      `WITH current_period AS (
         SELECT id, "startDate", "endDate", "periodOrder" FROM academic_periods
         WHERE id = $4 AND "tenantId" = $1
         UNION ALL
         SELECT id, "startDate", "endDate", number::int AS "periodOrder" FROM quarters
         WHERE id = $4 AND "tenantId" = $1
       ),
       cp AS (SELECT * FROM current_period LIMIT 1),
       earlier_periods AS (
         SELECT ap.id FROM academic_periods ap CROSS JOIN cp
         WHERE ap."tenantId" = $1 AND ap."academicYearId" = $3 AND ap.id <> $4
           AND (cp."startDate" IS NULL OR COALESCE(ap."endDate", ap."startDate") < cp."startDate")
         UNION ALL
         SELECT q.id FROM quarters q CROSS JOIN cp
         WHERE q."tenantId" = $1 AND q."academicYearId" = $3 AND q.id <> $4
           AND (cp."startDate" IS NULL OR COALESCE(q."endDate", q."startDate") < cp."startDate")
       )
       SELECT srs."totalScore"
       FROM student_risk_scores srs
       WHERE srs."tenantId" = $1
         AND srs."studentId" = $2
         AND srs."academicYearId" = $3
         AND srs."quarterId" IN (SELECT id FROM earlier_periods)
       ORDER BY srs."calculatedAt" DESC
       LIMIT 1`,
      [tenantId, studentId, academicYearId, currentQuarterId],
    );
    return rows.length > 0 ? Number(rows[0].totalScore) : null;
  }

  /**
   * Persiste le score calculé en DB (upsert).
   */
  async persistScore(
    tenantId: string,
    studentId: string,
    academicYearId: string,
    quarterId: string,
    result: RiskScoreResult,
  ): Promise<void> {
    await this.prisma.$executeRawUnsafe(
      `INSERT INTO student_risk_scores 
        ("tenantId", "academicYearId", "quarterId", "studentId",
         "conductScore", "pedagogyScore", "attendanceScore", "totalScore",
         "riskLevel", "dropoutRiskFlag", "sourceData",
         "previousQuarterScore", "scoreDelta", "calculatedAt", "createdAt", "updatedAt")
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11::jsonb, $12, $13, now(), now(), now())
       ON CONFLICT ("tenantId", "studentId", "quarterId")
       DO UPDATE SET
         "conductScore" = $5,
         "pedagogyScore" = $6,
         "attendanceScore" = $7,
         "totalScore" = $8,
         "riskLevel" = $9,
         "dropoutRiskFlag" = $10,
         "sourceData" = $11::jsonb,
         "previousQuarterScore" = $12,
         "scoreDelta" = $13,
         "calculatedAt" = now(),
         "updatedAt" = now()`,
      tenantId, academicYearId, quarterId, studentId,
      result.conductScore, result.pedagogyScore, result.attendanceScore, result.totalScore,
      result.riskLevel, result.dropoutRiskFlag,
      JSON.stringify(result.sourceData),
      result.previousQuarterScore ?? null,
      result.scoreDelta ?? null,
    );
  }
}
