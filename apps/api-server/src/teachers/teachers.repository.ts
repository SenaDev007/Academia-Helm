import { Injectable } from '@nestjs/common';
import { PrismaService } from '../database/prisma.service';

@Injectable()
export class TeachersRepository {
  constructor(private readonly prisma: PrismaService) {}

  async create(teacherData: any): Promise<any> {
    return this.prisma.teacher.create({ data: teacherData });
  }

  async findOne(id: string, tenantId: string): Promise<any | null> {
    return this.prisma.teacher.findFirst({
      where: { id, tenantId },
      include: { department: true, subject: true, academicYear: true },
    });
  }

  async findAll(tenantId: string, departmentId?: string, status?: string): Promise<any[]> {
    const where: any = { tenantId };
    if (departmentId) {
      where.departmentId = departmentId;
    }
    if (status) {
      where.status = status;
    }
    return this.prisma.teacher.findMany({
      where,
      include: { department: true },
      orderBy: { lastName: 'asc', firstName: 'asc' },
    });
  }

  async update(id: string, tenantId: string, teacherData: any): Promise<any> {
    await this.prisma.teacher.update({
      where: { id },
      data: teacherData,
    });
    return this.findOne(id, tenantId);
  }

  /**
   * ⭐ LOT 222 — SYNCHRO INVERSE RH : l'email du Teacher (module Pédagogie)
   *    modifié doit suivre dans la fiche Staff RH (même personne, retrouvée
   *    par matricule). Sans cela, les deux adresses dérivent et la
   *    régénération d'identifiants RH enverrait le mot de passe à l'ANCIENNE
   *    adresse alors que la connexion par matricule résout via teachers.email
   *    (et inversement). Best-effort : jamais bloquant pour l'édition.
   */
  async syncStaffEmailFromTeacher(tenantId: string, matricule: string | null | undefined, email: string | null | undefined): Promise<void> {
    const normalized = (email || '').trim().toLowerCase();
    const mat = (matricule || '').trim();
    if (!normalized || !mat) return;
    const staff = await this.prisma.staff.findFirst({
      where: {
        tenantId,
        OR: [
          { tenantMatricule: { equals: mat, mode: 'insensitive' } },
          { globalMatricule: { equals: mat, mode: 'insensitive' } },
          { employeeNumber: { equals: mat, mode: 'insensitive' } },
        ],
      },
      select: { id: true, email: true },
    });
    if (!staff) return;
    if ((staff.email || '').trim().toLowerCase() === normalized) return;
    await this.prisma.staff.update({
      where: { id: staff.id },
      data: { email: normalized },
    });
  }

  async delete(id: string, tenantId: string): Promise<void> {
    await this.prisma.teacher.delete({ where: { id } });
  }
}
