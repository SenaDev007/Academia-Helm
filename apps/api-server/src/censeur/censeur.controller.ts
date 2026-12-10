/**
 * ============================================================================
 * CENSEUR CONTROLLER — Espace Censeur
 * ============================================================================
 *
 * ⭐ 2026-12-12 (audit global promoteur) — endpoints consommés par le WEB
 *    (CensorWorkspace.tsx : GET /api/censeur/visits|exams|councils via BFF)
 *    ET par le MOBILE Flutter (censeur_repository.dart : _get('/censeur/…'))
 *    mais qui n'existaient pas → 404 silencieux, onglets « Visites de
 *    classes », « Calendrier des évaluations » et « Conseils de classe »
 *    videusement vides des DEUX côtés.
 *
 * Réponses = TABLEAUX PLATS (le web fait `Array.isArray(d) ? d : []`, le
 * mobile `_asMapList(d)` tolère les deux formes).
 *
 * RBAC : CENSEUR + direction (les mêmes rôles que l'espace censeur web).
 */

import { Controller, Get, Query, UseGuards } from '@nestjs/common';
import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { TenantGuard } from '../common/guards/tenant.guard';
import { TenantId } from '../common/decorators/tenant-id.decorator';
import { AcademicYearId } from '../common/decorators/academic-year-id.decorator';
import { CenseurService } from './censeur.service';

@Controller('censeur')
@UseGuards(JwtAuthGuard, TenantGuard)
export class CenseurController {
  constructor(private readonly censeurService: CenseurService) {}

  /** GET /censeur/visits?academicYearId=&schoolLevelId= */
  @Get('visits')
  async getVisits(
    @TenantId() tenantId: string,
    @AcademicYearId() academicYearId: string,
    @Query('academicYearId') academicYearIdQuery?: string,
    @Query('schoolLevelId') schoolLevelId?: string,
  ) {
    return this.censeurService.getVisits(
      tenantId,
      academicYearId || academicYearIdQuery || '',
      schoolLevelId || undefined,
    );
  }

  /** GET /censeur/exams?academicYearId=&schoolLevelId= */
  @Get('exams')
  async getExamSchedule(
    @TenantId() tenantId: string,
    @AcademicYearId() academicYearId: string,
    @Query('academicYearId') academicYearIdQuery?: string,
    @Query('schoolLevelId') schoolLevelId?: string,
  ) {
    return this.censeurService.getExamSchedule(
      tenantId,
      academicYearId || academicYearIdQuery || '',
      schoolLevelId || undefined,
    );
  }

  /** GET /censeur/councils?academicYearId=&schoolLevelId= */
  @Get('councils')
  async getCouncils(
    @TenantId() tenantId: string,
    @AcademicYearId() academicYearId: string,
    @Query('academicYearId') academicYearIdQuery?: string,
    @Query('schoolLevelId') schoolLevelId?: string,
  ) {
    return this.censeurService.getCouncils(
      tenantId,
      academicYearId || academicYearIdQuery || '',
      schoolLevelId || undefined,
    );
  }
}
