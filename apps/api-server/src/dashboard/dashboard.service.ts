/**
 * ============================================================================
 * DASHBOARD SERVICE - SERVICE POUR LES DONNÉES DES DASHBOARDS
 * ============================================================================
 */

import { Injectable, Logger } from '@nestjs/common';
import { PrismaService } from '../database/prisma.service';
import { AccessScope } from '../common/context/access-scope.service';

/**
 * ⭐ 2026-12-17 (retour promoteur « les stats du directeur maternel+primaire
 * prennent en compte tout le système jusqu'au secondaire ») — helper de
 * scoping : quand l'utilisateur a un périmètre RESTREINT (scope résolu,
 * allLevels=false), les requêtes sont filtrées sur SES niveaux ; un scope
 * transverse (promoteur, DG…) ou non résolu ne filtre RIEN (rétro-compat).
 */
function scopedLevelIds(scope: AccessScope | null | undefined): string[] | null {
  if (!scope || !scope.resolved || scope.allLevels) return null;
  const ids = Array.isArray(scope.levelIds) ? scope.levelIds.filter(Boolean) : [];
  return ids.length > 0 ? ids : null;
}

@Injectable()
export class DashboardService {
  private readonly logger = new Logger(DashboardService.name);

  constructor(private readonly prisma: PrismaService) {}

  /**
   * KPIs pour le dashboard Promoteur
   */
  async getPromoterKpis(tenantId: string, academicYearId?: string): Promise<any[]> {
    try {
      // TODO: Implémenter les vraies requêtes Prisma
      // Pour l'instant, retourner des données de base

      // Situation Financière
      const totalRevenue = await this.getTotalRevenue(tenantId, academicYearId);
      
      // Performance Académique
      const averageGrade = await this.getAverageGrade(tenantId, academicYearId);
      
      // Impayés
      const unpaidAmount = await this.getUnpaidAmount(tenantId);
      
      // Conformité
      const complianceScore = await this.getComplianceScore(tenantId);

      return [
        {
          title: 'Situation Financière',
          value: new Intl.NumberFormat('fr-FR', {
            style: 'currency',
            currency: 'XOF',
          }).format(totalRevenue),
          subtitle: 'Revenus totaux',
        },
        {
          title: 'Performance Académique',
          value: averageGrade.toFixed(2),
          subtitle: 'Moyenne générale',
        },
        {
          title: 'Impayés',
          value: new Intl.NumberFormat('fr-FR', {
            style: 'currency',
            currency: 'XOF',
          }).format(unpaidAmount),
          subtitle: 'Montant total',
        },
        {
          title: 'Conformité',
          value: `${complianceScore}%`,
          subtitle: 'Score de conformité',
        },
      ];
    } catch (error) {
      this.logger.error(`Error fetching promoter KPIs: ${error.message}`);
      throw error;
    }
  }

  /**
   * KPIs pour le dashboard Directeur
   */
  async getDirectorKpis(tenantId: string, academicYearId?: string, scope?: AccessScope | null): Promise<any[]> {
    try {
      // Effectifs par niveau (⭐ 2026-12-17 : SCOPÉ par le périmètre utilisateur)
      const enrollmentByLevel = await this.getEnrollmentByLevel(tenantId, academicYearId, scope);
      const totalEnrollment = enrollmentByLevel.reduce((sum: number, item: any) => sum + item.count, 0);
      
      // Absences critiques
      const criticalAbsences = await this.getCriticalAbsencesCount(tenantId, academicYearId, scope);
      
      // Fiches à valider
      const pendingValidations = await this.getPendingValidations(tenantId, academicYearId);
      
      // État recouvrement
      const recoveryRate = await this.getRecoveryRate(tenantId, academicYearId, scope);

      return [
        {
          title: 'Effectifs par Niveau',
          value: totalEnrollment,
          subtitle: 'Total élèves',
        },
        {
          title: 'Absences Critiques',
          value: criticalAbsences,
          subtitle: 'À traiter',
        },
        {
          title: 'Fiches à Valider',
          value: pendingValidations,
          subtitle: 'En attente',
        },
        {
          title: 'État Recouvrement',
          value: `${recoveryRate}%`,
          subtitle: 'Taux de recouvrement',
        },
      ];
    } catch (error) {
      this.logger.error(`Error fetching director KPIs: ${error.message}`);
      throw error;
    }
  }

  /**
   * KPIs pour le dashboard Comptable
   */
  async getAccountantKpis(tenantId: string, academicYearId?: string, scope?: AccessScope | null): Promise<any[]> {
    try {
      const today = new Date();
      today.setHours(0, 0, 0, 0);

      // Encaissements du jour
      const todayPayments = await this.getTodayPayments(tenantId, today, scope);
      
      // Impayés
      const unpaidInvoices = await this.getUnpaidInvoicesCount(tenantId, scope);
      
      // Rappels envoyés
      const remindersSent = await this.getRemindersSentCount(tenantId, today);
      
      // Clôture quotidienne
      const dailyClosure = await this.getDailyClosure(tenantId, today);

      return [
        {
          title: 'Encaissements du Jour',
          value: new Intl.NumberFormat('fr-FR', {
            style: 'currency',
            currency: 'XOF',
          }).format(todayPayments.total),
          subtitle: `${todayPayments.count} paiements`,
        },
        {
          title: 'Impayés',
          value: unpaidInvoices.count,
          subtitle: new Intl.NumberFormat('fr-FR', {
            style: 'currency',
            currency: 'XOF',
          }).format(unpaidInvoices.amount),
        },
        {
          title: 'Rappels Envoyés',
          value: remindersSent,
          subtitle: 'Aujourd\'hui',
        },
        {
          title: 'Clôture Quotidienne',
          value: dailyClosure ? 'Oui' : 'Non',
          subtitle: dailyClosure ? 'Clôturée' : 'En attente',
        },
      ];
    } catch (error) {
      this.logger.error(`Error fetching accountant KPIs: ${error.message}`);
      throw error;
    }
  }

  // Méthodes helper pour les requêtes Prisma
  private async getTotalRevenue(tenantId: string, academicYearId?: string): Promise<number> {
    try {
      const where: any = { tenantId };
      if (academicYearId) {
        where.academicYearId = academicYearId;
      }

      const result = await this.prisma.payment.aggregate({
        where: {
          ...where,
          status: 'completed', // Le statut est en lowercase dans Prisma
        },
        _sum: {
          amount: true,
        },
      });

      return result._sum.amount?.toNumber() || 0;
    } catch (error) {
      this.logger.warn(`Error calculating total revenue: ${error.message}`);
      return 0;
    }
  }

  private async getAverageGrade(tenantId: string, academicYearId?: string): Promise<number> {
    try {
      // TODO: Implémenter le calcul de la moyenne générale
      return 0;
    } catch (error) {
      this.logger.warn(`Error calculating average grade: ${error.message}`);
      return 0;
    }
  }

  private async getUnpaidAmount(tenantId: string): Promise<number> {
    try {
      // Utiliser StudentFee ou TuitionInstallment selon le modèle disponible
      // Pour l'instant, calculer depuis les paiements manquants
      const totalExpected = await this.prisma.payment.aggregate({
        where: { tenantId },
        _sum: { amount: true },
      });

      const totalPaid = await this.prisma.payment.aggregate({
        where: {
          tenantId,
          status: 'completed',
        },
        _sum: { amount: true },
      });

      const expected = totalExpected._sum.amount?.toNumber() || 0;
      const paid = totalPaid._sum.amount?.toNumber() || 0;
      
      return Math.max(0, expected - paid);
    } catch (error) {
      this.logger.warn(`Error calculating unpaid amount: ${error.message}`);
      return 0;
    }
  }

  private async getComplianceScore(tenantId: string): Promise<number> {
    // TODO: Implémenter le calcul du score de conformité
    return 95;
  }

  private async getEnrollmentByLevel(tenantId: string, academicYearId?: string, scope?: AccessScope | null): Promise<any[]> {
    try {
      const where: any = { tenantId, status: 'ACTIVE' };
      if (academicYearId) {
        where.academicYearId = academicYearId;
      }
      // ⭐ 2026-12-17 — périmètre utilisateur : le directeur n'agrège que SES
      //    niveaux (fin de la fuite « tout le système jusqu'au secondaire »).
      const scopeLevelIds = scopedLevelIds(scope);
      if (scopeLevelIds) {
        where.schoolLevelId = { in: scopeLevelIds };
      }

      // Utiliser groupBy au lieu de findMany + reduce (évite de charger toutes les données en mémoire)
      const enrollmentCounts = await this.prisma.studentEnrollment.groupBy({
        by: ['schoolLevelId'],
        where,
        _count: { id: true },
      });

      // Résoudre les noms des niveaux scolaires
      const levelIds = enrollmentCounts.map(e => e.schoolLevelId).filter(Boolean);
      const levels = levelIds.length > 0 ? await this.prisma.schoolLevel.findMany({
        where: { id: { in: levelIds } },
        select: { id: true, name: true },
      }) : [];
      const levelMap = new Map(levels.map(l => [l.id, l.name]));

      return enrollmentCounts.map(e => ({
        name: levelMap.get(e.schoolLevelId) || 'Non assigné',
        count: e._count.id,
      }));
    } catch (error) {
      this.logger.warn(`Error getting enrollment by level: ${error.message}`);
      return [];
    }
  }

  private async getCriticalAbsencesCount(tenantId: string, academicYearId?: string, scope?: AccessScope | null): Promise<number> {
    try {
      const where: any = { tenantId };
      // ⭐ 2026-12-17 — absences scoppées par le niveau du directeur
      //    (le modèle Absence porte schoolLevelId dénormalisé).
      const levelIds = scopedLevelIds(scope);
      if (levelIds) {
        where.schoolLevelId = { in: levelIds };
      }
      
      // Les absences critiques sont celles non justifiées récentes (7 derniers jours)
      const sevenDaysAgo = new Date();
      sevenDaysAgo.setDate(sevenDaysAgo.getDate() - 7);

      return await this.prisma.absence.count({
        where: {
          ...where,
          isJustified: false,
          date: {
            gte: sevenDaysAgo,
          },
        },
      });
    } catch (error) {
      this.logger.warn(`Error getting critical absences: ${error.message}`);
      return 0;
    }
  }

  private async getPendingValidations(tenantId: string, academicYearId?: string): Promise<number> {
    // TODO: Implémenter le comptage des fiches à valider
    return 0;
  }

  private async getRecoveryRate(tenantId: string, academicYearId?: string, scope?: AccessScope | null): Promise<number> {
    try {
      // Calculer le taux de recouvrement basé sur les paiements
      // ⭐ 2026-12-17 — paiement scoppé par le niveau du directeur
      //    (le modèle Payment porte schoolLevelId dénormalisé).
      const paymentWhere: any = { tenantId };
      const levelIds = scopedLevelIds(scope);
      if (levelIds) {
        paymentWhere.schoolLevelId = { in: levelIds };
      }
      const totalPayments = await this.prisma.payment.count({
        where: paymentWhere,
      });

      const completedPayments = await this.prisma.payment.count({
        where: {
          ...paymentWhere,
          status: 'completed',
        },
      });

      if (totalPayments === 0) return 100;
      return Math.round((completedPayments / totalPayments) * 100);
    } catch (error) {
      this.logger.warn(`Error calculating recovery rate: ${error.message}`);
      return 0;
    }
  }

  private async getTodayPayments(tenantId: string, today: Date, scope?: AccessScope | null): Promise<{ total: number; count: number }> {
    try {
      const tomorrow = new Date(today);
      tomorrow.setDate(tomorrow.getDate() + 1);

      // ⭐ 2026-12-17 — encaissements scoppés par le niveau de l'utilisateur
      const scopeWhere: any = {};
      const levelIds = scopedLevelIds(scope);
      if (levelIds) {
        scopeWhere.schoolLevelId = { in: levelIds };
      }

      // FIX OOM: Use aggregate instead of loading all payments
      const [result, count] = await Promise.all([
        this.prisma.payment.aggregate({
          where: {
            tenantId,
            ...scopeWhere,
            paymentDate: { gte: today, lt: tomorrow },
            status: 'completed',
          },
          _sum: { amount: true },
        }),
        this.prisma.payment.count({
          where: {
            tenantId,
            ...scopeWhere,
            paymentDate: { gte: today, lt: tomorrow },
            status: 'completed',
          },
        }),
      ]);

      return { total: result._sum.amount?.toNumber() ?? 0, count };
    } catch (error) {
      this.logger.warn(`Error getting today payments: ${error.message}`);
      return { total: 0, count: 0 };
    }
  }

  private async getUnpaidInvoicesCount(tenantId: string, scope?: AccessScope | null): Promise<{ count: number; amount: number }> {
    try {
      // FIX OOM: Use aggregate instead of loading all unpaid payments
      const unpaidWhere: any = { tenantId, status: { not: 'completed' } };
      // ⭐ 2026-12-17 — impayés scoppés par le niveau de l'utilisateur
      const levelIds = scopedLevelIds(scope);
      if (levelIds) {
        unpaidWhere.schoolLevelId = { in: levelIds };
      }
      const result = await this.prisma.payment.aggregate({
        where: unpaidWhere,
        _sum: { amount: true },
        _count: { id: true },
      });

      return { count: result._count.id, amount: result._sum.amount?.toNumber() ?? 0 };
    } catch (error) {
      this.logger.warn(`Error getting unpaid invoices: ${error.message}`);
      return { count: 0, amount: 0 };
    }
  }

  private async getRemindersSentCount(tenantId: string, today: Date): Promise<number> {
    // TODO: Implémenter le comptage des rappels envoyés
    return 0;
  }

  private async getDailyClosure(tenantId: string, today: Date): Promise<boolean> {
    // TODO: Implémenter la vérification de clôture quotidienne
    return false;
  }
}
