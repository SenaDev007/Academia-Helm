import { Injectable } from '@nestjs/common';
import { PrismaService } from '../database/prisma.service';
import { applyLevelScope } from '../common/context/scope-where';

@Injectable()
export class AbsencesRepository {
  constructor(private readonly prisma: PrismaService) {}

  async create(absenceData: any): Promise<any> {
    return this.prisma.absence.create({ data: absenceData });
  }

  async findOne(id: string, tenantId: string, scope?: any): Promise<any | null> {
    const where: any = { id, tenantId };
    applyLevelScope(where, scope);
    return this.prisma.absence.findFirst({
      where,
      include: { student: true, class: true },
    });
  }

  async findAll(
    tenantId: string,
    studentId?: string,
    classId?: string,
    startDate?: Date,
    endDate?: Date,
    scope?: any,
  ): Promise<any[]> {
    const where: any = { tenantId };
    // ⭐ Isolation niveau scolaire : le périmètre du staff (AccessScope) est
    // appliqué serveur — un directeur/sc secrétaire PRIMARY ne voit que les
    // absences de son niveau (le promoteur/transverse voit tout, no-op).
    applyLevelScope(where, scope);

    if (studentId) {
      where.studentId = studentId;
    }
    if (classId) {
      where.classId = classId;
    }
    if (startDate || endDate) {
      where.date = {};
      if (startDate) {
        where.date.gte = startDate;
      }
      if (endDate) {
        where.date.lte = endDate;
      }
    }

    return this.prisma.absence.findMany({
      where,
      include: { student: true, class: true },
      orderBy: { date: 'desc' },
    });
  }

  async update(id: string, tenantId: string, absenceData: any, scope?: any): Promise<any> {
    const where: any = { id, tenantId };
    applyLevelScope(where, scope);
    await this.prisma.absence.updateMany({
      where,
      data: absenceData,
    });
    return this.findOne(id, tenantId, scope);
  }

  async delete(id: string, tenantId: string, scope?: any): Promise<void> {
    const where: any = { id, tenantId };
    applyLevelScope(where, scope);
    await this.prisma.absence.deleteMany({
      where,
    });
  }
}
