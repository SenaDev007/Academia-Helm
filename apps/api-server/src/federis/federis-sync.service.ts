import { Injectable, Logger } from '@nestjs/common';
import { PrismaService } from '../database/prisma.service';
import { scheduleBootCatchup } from '../common/boot-catchup';

@Injectable()
export class FederisSyncService {
  private readonly logger = new Logger(FederisSyncService.name);

  constructor(private readonly prisma: PrismaService) {}

  /**
   * ⭐ AUDIT SOMMEIL STRICT §8 (2026-12-20) — ex-@Cron(EVERY_DAY_AT_MIDNIGHT) :
   *    rattrapage au BOOT uniquement. Synchronisation idempotente (upsert
   *    par patronat actif).
   */
  onApplicationBootstrap(): void {
    scheduleBootCatchup(this.logger, 'FederisSync', 60_000, () =>
      this.handleDailySync(),
    );
  }

  async handleDailySync() {
    this.logger.log('Starting daily Federis synchronization...');
    
    // 1. Récupérer tous les patronats actifs
    const patronats = await this.prisma.patronat.findMany({
      where: { status: 'ACTIVE' },
    });

    for (const patronat of patronats) {
      await this.syncPatronatDataWithRetry(patronat.id);
    }

    this.logger.log('Federis synchronization completed.');
  }

  /**
   * Synchronisation avec mécanisme de Retry (Spécification Module 3)
   */
  async syncPatronatDataWithRetry(patronatId: string, retries = 3) {
    try {
      return await this.syncPatronatData(patronatId);
    } catch (error) {
      if (retries > 0) {
        this.logger.warn(`Sync failed for ${patronatId}. Retrying... (${retries} left)`);
        await new Promise(resolve => setTimeout(resolve, 5000));
        return this.syncPatronatDataWithRetry(patronatId, retries - 1);
      }
      throw error;
    }
  }

  /**
   * Synchronise les données pour un patronat spécifique
   */
  async syncPatronatData(patronatId: string) {
    try {
      // ⭐ 2026-12-14 — lire l'état PRÉCÉDENT AVANT l'update : l'analyse
      //    ORION compare les effectifs actuels aux ANCIENS (l'ancien code
      //    relisait les stats qu'il venait d'écrire → comparaison toujours
      //    « identique » → aucune anomalie détectable, jamais).
      const previous = await this.prisma.patronat.findUnique({
        where: { id: patronatId },
        select: { metadata: true },
      });
      const previousStats = (previous?.metadata as any)?.stats;

      // Récupérer les écoles affiliées
      const affiliations = await this.prisma.patronatSchool.findMany({
        where: { patronatId, status: 'JOINED' },
        select: { schoolTenantId: true },
      });

      const schoolIds = affiliations.map(a => a.schoolTenantId).filter(Boolean) as string[];
      if (schoolIds.length === 0) return;

      // Calculer les statistiques consolidées
      const [studentCount, teacherCount, classCount, candidateCount] = await Promise.all([
        this.prisma.student.count({ where: { tenantId: { in: schoolIds }, isActive: true } }),
        this.prisma.teacher.count({ where: { tenantId: { in: schoolIds }, isActive: true } }),
        this.prisma.class.count({ where: { tenantId: { in: schoolIds }, isActive: true } }),
        this.prisma.examCandidate.count({ where: { schoolTenantId: { in: schoolIds } } }),
      ]);

      // Mettre à jour les métadonnées du patronat avec les stats fraîches
      // ⭐ 2026-12-14 — MERGE du JSON existant (l'ancien code écrasait TOUT
      //    le champ metadata : dernière publication, liens, etc. perdus).
      await this.prisma.patronat.update({
        where: { id: patronatId },
        data: {
          metadata: {
            ...(((previous?.metadata as any) ?? {}) as object),
            lastSync: new Date().toISOString(),
            stats: {
              studentCount,
              teacherCount,
              classCount,
              candidateCount,
              schoolCount: schoolIds.length,
            },
          },
        },
      });

      this.logger.debug(`Synced stats for patronat ${patronatId}: ${studentCount} students across ${schoolIds.length} schools.`);

      // 4. Analyse ORION (Phase 4 : Vigilance) — vs stats PRÉCÉDENTES
      await this.checkOrionAnomalies(patronatId, previousStats, {
        studentCount,
        schoolCount: schoolIds.length,
      });

    } catch (error) {
      this.logger.error(`Failed to sync data for patronat ${patronatId}`, error.stack);
    }
  }

  /**
   * Analyse ORION pour détecter des anomalies de remontée (Chutes de données)
   * ⭐ 2026-12-14 — FIX Prisma : le modèle OrionAlert n'a ni « type » (c'est
   *    « alertType »), ni « status » (acknowledged), et exige « description » ;
   *    Patronat n'a pas de currentAcademicYearId → année non renseignée.
   *    L'ancien code levait une PrismaClientValidationError À CHAQUE nuit.
   */
  private async checkOrionAnomalies(
    patronatId: string,
    previousStats: any,
    currentStats: any,
  ) {
    const oldStats = previousStats;
    if (!oldStats?.studentCount) return;

    // Détection d'une chute brutale d'élèves (> 20%)
    if (currentStats.studentCount < oldStats.studentCount * 0.8) {
      const patronat = await this.prisma.patronat.findUnique({
        where: { id: patronatId },
        select: { tenantId: true },
      });
      if (!patronat) return;
      await this.prisma.orionAlert.create({
        data: {
          tenantId: patronat.tenantId, // Le tenant Federis
          alertType: 'ANOMALY',
          severity: 'HIGH',
          title: 'Chute brutale des effectifs consolidés',
          description: `Les effectifs sont passés de ${oldStats.studentCount} à ${currentStats.studentCount}. Vérifiez la synchronisation des écoles.`,
          metadata: {
            previousStudentCount: oldStats.studentCount,
            currentStudentCount: currentStats.studentCount,
            patronatId,
          },
        }
      });
    }
  }

  /**
   * Force une synchronisation immédiate pour un tenant
   */
  async triggerImmediateSync(tenantId: string) {
    const patronat = await this.prisma.patronat.findFirst({
      where: { tenantId },
      select: { id: true },
    });

    if (!patronat) return;
    return this.syncPatronatData(patronat.id);
  }
}
