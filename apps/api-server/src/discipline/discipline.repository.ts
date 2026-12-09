import { Injectable } from '@nestjs/common';
import { PrismaService } from '../database/prisma.service';
import { applyLevelScope } from '../common/context/scope-where';

@Injectable()
export class DisciplineRepository {
  constructor(private readonly prisma: PrismaService) {}

  async create(disciplineData: any): Promise<any> {
    return this.prisma.discipline.create({ data: disciplineData });
  }

  async findOne(id: string, tenantId: string, scope?: any): Promise<any | null> {
    const where: any = { id, tenantId };
    applyLevelScope(where, scope);
    return this.prisma.discipline.findFirst({
      where,
      include: { student: true, reporter: true },
    });
  }

  async findAll(
    tenantId: string,
    studentId?: string,
    startDate?: Date,
    endDate?: Date,
    scope?: any,
  ): Promise<any[]> {
    const where: any = { tenantId };
    // ⭐ Isolation niveau scolaire : périmètre du staff appliqué serveur
    // (le mobile passe déjà schoolLevelId en query — le guard valide qu'il
    // est dans le périmètre, et ici on force l'intersection).
    applyLevelScope(where, scope);

    if (studentId) {
      where.studentId = studentId;
    }
    if (startDate || endDate) {
      where.incidentDate = {};
      if (startDate) {
        where.incidentDate.gte = startDate;
      }
      if (endDate) {
        where.incidentDate.lte = endDate;
      }
    }

    return this.prisma.discipline.findMany({
      where,
      include: { student: true, reporter: true },
      orderBy: { incidentDate: 'desc' },
    });
  }

  async update(id: string, tenantId: string, disciplineData: any, scope?: any): Promise<any> {
    const where: any = { id, tenantId };
    applyLevelScope(where, scope);
    await this.prisma.discipline.updateMany({
      where,
      data: disciplineData,
    });
    return this.findOne(id, tenantId, scope);
  }

  async delete(id: string, tenantId: string, scope?: any): Promise<void> {
    const where: any = { id, tenantId };
    applyLevelScope(where, scope);
    await this.prisma.discipline.deleteMany({
      where,
    });
  }
}
