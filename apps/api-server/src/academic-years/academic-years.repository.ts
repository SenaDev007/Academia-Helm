import { Injectable } from '@nestjs/common';
import { PrismaService } from '../database/prisma.service';

/**
 * @deprecated Utilisez `AcademicYearSettingsService` (settings/services/)
 * à la place pour les nouveaux développements.
 *
 * ⭐ FIX 2026-12-12 — `findCurrent()` filtrait sur le champ `isCurrent` qui
 * n'existe PAS dans le schéma Prisma (qui utilise `isActive`) →
 * PrismaClientValidationError → 500 systématique. Or la réplique mobile
 * Flutter (27 fallbacks GET /academic-years/current : tableau de pilotage,
 * scolarité, finances, examens…) dépend de cet endpoint. Aligné sur la
 * source de vérité du web : `isActive: true`.
 *
 * Voir : `apps/api-server/src/settings/services/academic-year-settings.service.ts`
 */
@Injectable()
export class AcademicYearsRepository {
  constructor(private readonly prisma: PrismaService) {}

  async create(academicYearData: any): Promise<any> {
    return this.prisma.academicYear.create({ data: academicYearData });
  }

  async findOne(id: string, tenantId: string): Promise<any | null> {
    return this.prisma.academicYear.findFirst({
      where: { id, tenantId },
      include: { quarters: true },
    });
  }

  async findAll(tenantId: string): Promise<any[]> {
    return this.prisma.academicYear.findMany({
      where: { tenantId },
      orderBy: { startDate: 'desc' },
    });
  }

  async findCurrent(tenantId: string): Promise<any | null> {
    // ⭐ FIX 2026-12-12 — `isCurrent` n'existe pas dans le schéma Prisma
    //    (champ réel : `isActive`) → la requête levait une
    //    PrismaClientValidationError (500) et TOUS les fallbacks mobiles
    //    « année scolaire non sélectionnée » échouaient.
    return this.prisma.academicYear.findFirst({
      where: { tenantId, isActive: true },
      orderBy: { startDate: 'desc' },
    });
  }

  async update(id: string, tenantId: string, academicYearData: any): Promise<any> {
    await this.prisma.academicYear.update({
      where: { id },
      data: academicYearData,
    });
    return this.findOne(id, tenantId);
  }

  async delete(id: string, tenantId: string): Promise<void> {
    await this.prisma.academicYear.delete({ where: { id } });
  }
}
