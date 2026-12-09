import { Injectable, NotFoundException } from '@nestjs/common';
import { DisciplineRepository } from './discipline.repository';
import { Discipline } from './entities/discipline.entity';
import { CreateDisciplineDto } from './dto/create-discipline.dto';
import { UpdateDisciplineDto } from './dto/update-discipline.dto';
import { toDate } from '../common/helpers/date.helper';

@Injectable()
export class DisciplineService {
  constructor(private readonly disciplineRepository: DisciplineRepository) {}

  async create(createDisciplineDto: CreateDisciplineDto, tenantId: string, createdBy?: string, reportedBy?: string): Promise<Discipline> {
    const createData: any = {
      ...createDisciplineDto,
      tenantId,
      createdBy,
      reportedBy: reportedBy || createdBy,
    };
    if (createDisciplineDto.incidentDate) {
      createData.incidentDate = toDate(createDisciplineDto.incidentDate as any);
    }
    return this.disciplineRepository.create(createData);
  }

  async findAll(
    tenantId: string,
    studentId?: string,
    startDate?: Date,
    endDate?: Date,
    scope?: any,
  ): Promise<Discipline[]> {
    return this.disciplineRepository.findAll(tenantId, studentId, startDate, endDate, scope);
  }

  async findOne(id: string, tenantId: string, scope?: any): Promise<Discipline> {
    const discipline = await this.disciplineRepository.findOne(id, tenantId, scope);
    if (!discipline) {
      throw new NotFoundException(`Discipline record with ID ${id} not found`);
    }
    return discipline;
  }

  async update(id: string, updateDisciplineDto: UpdateDisciplineDto, tenantId: string, scope?: any): Promise<Discipline> {
    await this.findOne(id, tenantId, scope);
    const updateData: any = { ...updateDisciplineDto };
    if (updateDisciplineDto.incidentDate !== undefined) {
      updateData.incidentDate = updateDisciplineDto.incidentDate ? toDate(updateDisciplineDto.incidentDate as any) : null;
    }
    return this.disciplineRepository.update(id, tenantId, updateData, scope);
  }

  async delete(id: string, tenantId: string, scope?: any): Promise<void> {
    await this.findOne(id, tenantId, scope);
    await this.disciplineRepository.delete(id, tenantId, scope);
  }
}

