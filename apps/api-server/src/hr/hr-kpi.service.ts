/**
 * ============================================================================
 * HR KPI SERVICE - MODULE 5 (v2 — SCHEMA-ALIGNED)
 * ============================================================================
 *
 * Service pour la gestion des KPIs RH (Analytics)
 * Aligné sur les modèles Prisma réels.
 *
 * Modèles utilisés:
 *  - Staff (roleType, pas category)
 *  - Payroll (batch mensuel avec totalAmount)
 *  - PayrollItem (lignes individuelles)
 *  - LeaveRequest (congés, pas leave)
 *
 * ============================================================================
 */

import { Injectable } from '@nestjs/common';
import { PrismaService } from '../database/prisma.service';
import { AccessScope } from '../common/context/access-scope.service';
import { resolveSchoolLevelFilter } from '../common/context/resolve-school-level';

@Injectable()
export class HrKpiService {
  constructor(private readonly prisma: PrismaService) {}

  /**
   * Calcule un snapshot KPI RH
   *
   * ⭐ 2026-12-18 (retour promoteur) — PÉRIMÈTRE NIVEAU SCOLAIRE : un directeur
   *    maternelle+primaire ne doit pas voir les effectifs du secondaire dans
   *    son cockpit RH. Le scope JWT est la source de vérité ; le paramètre
   *    client schoolLevelId ne fait que rétrécir (intersection forcée).
   *    La masse salariale (Payroll) reste transverse (aucune dimension niveau).
   */
  async generateSnapshot(
    tenantId: string,
    academicYearId: string,
    scope?: AccessScope | null,
    schoolLevelId?: string,
  ) {
    // 0. Périmètre niveau — scope serveur + intersection filtre client.
    let effectiveLevelIds: string[] | null = null;
    if (scope?.resolved && !scope.allLevels && Array.isArray(scope.levelIds) && scope.levelIds.length > 0) {
      effectiveLevelIds = scope.levelIds;
    }
    if (schoolLevelId && schoolLevelId !== 'ALL') {
      const resolvedIds = await resolveSchoolLevelFilter(this.prisma, tenantId, schoolLevelId);
      if (resolvedIds?.length) {
        if (effectiveLevelIds) {
          const allowed = new Set(effectiveLevelIds);
          const inter = resolvedIds.filter((id) => allowed.has(id));
          effectiveLevelIds = inter.length > 0 ? inter : effectiveLevelIds;
        } else {
          effectiveLevelIds = resolvedIds;
        }
      }
    }
    const staffLevelWhere = effectiveLevelIds?.length
      ? { schoolLevelId: { in: effectiveLevelIds } }
      : {};

    // 1. Effectifs — use groupBy instead of loading all staff into memory
    const [totalCount, roleGroups] = await Promise.all([
      this.prisma.staff.count({ where: { tenantId, status: 'ACTIVE', ...staffLevelWhere } }),
      this.prisma.staff.groupBy({
        by: ['roleType'],
        where: { tenantId, status: 'ACTIVE', ...staffLevelWhere },
        _count: true,
      }),
    ]);

    const totalStaff = totalCount;
    let totalTeachers = 0;
    let totalAdmin = 0;
    for (const g of roleGroups) {
      if (g.roleType === 'TEACHER') totalTeachers = g._count;
      if (g.roleType === 'ADMIN') totalAdmin = g._count;
    }

    // 2. Masse salariale (dernier lot validé ou payé)
    const latestPayroll = await this.prisma.payroll.findFirst({
      where: { tenantId, academicYearId, status: { in: ['VALIDATED', 'PAID'] } },
      orderBy: { endDate: 'desc' },
    });

    let monthlyPayroll = 0;
    let cnssCharges = 0;

    if (latestPayroll) {
      monthlyPayroll = Number(latestPayroll.totalAmount);

      // Récupérer la CNSS via aggregate instead of loading all items
      const cnssStats = await this.prisma.payrollItem.aggregate({
        where: { payrollId: latestPayroll.id },
        _sum: { cnssEmployer: true, cnssEmployee: true },
      });
      cnssCharges = Number(cnssStats._sum.cnssEmployer ?? 0) + Number(cnssStats._sum.cnssEmployee ?? 0);
    }

    // 3. Congés actifs (LeaveRequest)
    const leaveCount = await this.prisma.leaveRequest.count({
      where: {
        tenantId,
        academicYearId,
        status: 'APPROVED',
        startDate: { lte: new Date() },
        endDate: { gte: new Date() },
      },
    });

    // 4. Contrats en attente de signature — ⭐ V1 audit : le KPI « En attente
    //    signature » du dashboard RH lisait data.kpi.pendingSignatureStaff qui
    //    n'existait JAMAIS dans la réponse (toujours 0). On calcule ici le vrai
    //    nombre : contrats non résiliés, non annulés, jamais signés (signedAt null).
    const pendingSignatureContracts = await this.prisma.contract.count({
      where: {
        tenantId,
        signedAt: null,
        terminatedAt: null,
        status: { in: ['DRAFT', 'PENDING', 'ACTIVE'] },
      },
    });

    return {
      totalStaff,
      totalTeachers,
      totalAdmin,
      monthlyPayroll,
      cnssCharges,
      leaveCount,
      pendingSignatureContracts,
      calculatedAt: new Date(),
    };
  }

  /**
   * Récupère l'évolution de la masse salariale (6 derniers mois)
   */
  async getPayrollEvolution(tenantId: string, academicYearId: string) {
    const payrolls = await this.prisma.payroll.findMany({
      where: { tenantId, academicYearId },
      orderBy: { startDate: 'asc' },
      take: 6,
    });

    return payrolls.map(p => ({
      month: p.month,
      total: Number(p.totalAmount),
    }));
  }

  /**
   * Récupère la répartition par roleType (pas category)
   * ⭐ 2026-12-18 — périmètre niveau scolaire (scope JWT).
   */
  async getStaffDistribution(tenantId: string, scope?: AccessScope | null) {
    const groups = await this.prisma.staff.groupBy({
      by: ['roleType'],
      where: {
        tenantId,
        status: 'ACTIVE',
        ...(scope?.resolved && !scope.allLevels && Array.isArray(scope.levelIds) && scope.levelIds.length > 0
          ? { schoolLevelId: { in: scope.levelIds } }
          : {}),
      },
      _count: true,
    });

    return groups.map(g => ({
      roleType: g.roleType,
      count: g._count,
    }));
  }
}
