import { Injectable, NotFoundException, BadRequestException } from '@nestjs/common';
import { ClassesRepository } from './classes.repository';
import { Class } from './entities/class.entity';
import { CreateClassDto } from './dto/create-class.dto';
import { UpdateClassDto } from './dto/update-class.dto';
import { PaginationDto, PaginatedResponse } from '../common/dto/pagination.dto';
import { createPaginatedResponse } from '../common/helpers/pagination.helper';
import { AccessScope } from '../common/context/access-scope.service';

@Injectable()
export class ClassesService {
  constructor(private readonly classesRepository: ClassesRepository) {}

  async create(createClassDto: CreateClassDto, tenantId: string, createdBy?: string): Promise<Class> {
    // Mode "année stricte" : academicYearId est obligatoire
    if (!createClassDto.academicYearId) {
      throw new BadRequestException('academicYearId est obligatoire pour créer une classe.');
    }
    return this.classesRepository.create({
      ...createClassDto,
      tenantId,
      createdBy,
    });
  }

  async findAll(
    tenantId: string,
    schoolLevelId: string,
    pagination: PaginationDto,
    academicYearId?: string,
    scope?: AccessScope | null,
  ): Promise<PaginatedResponse<Class>> {
    // Mode "année stricte" : academicYearId fortement recommandé
    // (si non fourni, on retourne toutes les classes du tenant — mais l'interceptor
    // l'injecte automatiquement depuis le header, donc en pratique toujours présent)
    // ⭐ scope (AccessScopeService) : intersecte le périmètre niveau de l'utilisateur
    //    avec le filtre explicite — un compte restreint ne peut jamais élargir.
    const [data, total] = await Promise.all([
      this.classesRepository.findAll(tenantId, schoolLevelId, pagination, academicYearId, scope),
      this.classesRepository.count(tenantId, schoolLevelId, academicYearId, scope),
    ]);
    return createPaginatedResponse(data, total, pagination);
  }

  async findOne(
    id: string,
    tenantId: string,
    schoolLevelId: string,
    scope?: AccessScope | null,
  ): Promise<Class> {
    const classEntity = await this.classesRepository.findOne(id, tenantId, schoolLevelId, scope);
    if (!classEntity) {
      throw new NotFoundException(`Class with ID ${id} not found`);
    }
    return classEntity;
  }

  async update(
    id: string,
    updateClassDto: UpdateClassDto,
    tenantId: string,
    schoolLevelId: string,
  ): Promise<Class> {
    await this.findOne(id, tenantId, schoolLevelId);
    return this.classesRepository.update(id, tenantId, updateClassDto);
  }

  async delete(id: string, tenantId: string, schoolLevelId: string): Promise<void> {
    await this.findOne(id, tenantId, schoolLevelId);
    await this.classesRepository.delete(id, tenantId);
  }
}


