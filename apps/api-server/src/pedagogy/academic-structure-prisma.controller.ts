/**
 * ============================================================================
 * ACADEMIC STRUCTURE PRISMA CONTROLLER - MODULE 2
 * ============================================================================
 */

import {
  Controller,
  Get,
  Post,
  Put,
  Patch,
  Delete,
  Body,
  Param,
  Query,
  Req,
  UseGuards,
} from '@nestjs/common';
import { AcademicStructurePrismaService } from './academic-structure-prisma.service';
import { PrismaService } from '../database/prisma.service';
import { DuplicateStructureDto } from './dto/duplicate-structure.dto';
import { CreateAcademicLevelDto } from './dto/create-academic-level.dto';
import { UpdateAcademicLevelDto } from './dto/update-academic-level.dto';
import { CreateAcademicCycleDto } from './dto/create-academic-cycle.dto';
import { UpdateAcademicCycleDto } from './dto/supplementary-dtos';
import { CreateAcademicClassDto } from './dto/create-academic-class.dto';
import { UpdateAcademicClassDto } from './dto/update-academic-class.dto';
import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { TenantId } from '../common/decorators/tenant-id.decorator';
import { CurrentUser } from '../common/decorators/current-user.decorator';
import { resolveSchoolLevelFilter } from '../common/context/resolve-school-level';

@Controller('pedagogy/academic-structure')
@UseGuards(JwtAuthGuard)
export class AcademicStructurePrismaController {
  constructor(
    private readonly service: AcademicStructurePrismaService,
    private readonly prisma: PrismaService,
  ) {}

  /** Duplication annuelle : structure source → année cible (transaction + audit). */
  @Post('duplicate')
  async duplicateStructure(
    @TenantId() tenantId: string,
    @Body() body: DuplicateStructureDto,
    @CurrentUser() user: { id?: string },
  ) {
    return this.service.duplicateStructure(
      tenantId,
      body.fromAcademicYearId,
      body.toAcademicYearId,
      user?.id ?? null,
    );
  }

  // ---------- Levels ----------
  @Get('levels')
  async findAllLevels(
    @TenantId() tenantId: string,
    @Query('academicYearId') academicYearId: string,
  ) {
    if (!academicYearId) {
      return [];
    }
    return this.service.findAllLevels(tenantId, academicYearId);
  }

  @Post('levels')
  async createLevel(
    @TenantId() tenantId: string,
    @Body() body: CreateAcademicLevelDto,
  ) {
    return this.service.createLevel({ ...body, tenantId });
  }

  @Put('levels/:id')
  async updateLevel(
    @Param('id') id: string,
    @TenantId() tenantId: string,
    @Body() body: UpdateAcademicLevelDto,
  ) {
    return this.service.updateLevel(id, tenantId, body);
  }

  @Get('levels/:id')
  async getLevel(@Param('id') id: string, @TenantId() tenantId: string) {
    return this.service.getLevelOrThrow(id, tenantId);
  }

  // ---------- Cycles ----------
  @Get('cycles')
  async findAllCycles(
    @TenantId() tenantId: string,
    @Query('academicYearId') academicYearId: string,
    @Query('levelId') levelId?: string,
  ) {
    if (!academicYearId) return [];
    return this.service.findAllCycles(tenantId, academicYearId, levelId);
  }

  @Post('cycles')
  async createCycle(
    @TenantId() tenantId: string,
    @Body() body: CreateAcademicCycleDto,
  ) {
    return this.service.createCycle({ ...body, tenantId });
  }

  @Put('cycles/:id')
  async updateCycle(
    @Param('id') id: string,
    @TenantId() tenantId: string,
    @Body() body: UpdateAcademicCycleDto,
  ) {
    return this.service.updateCycle(id, tenantId, body);
  }

  @Get('cycles/:id')
  async getCycle(@Param('id') id: string, @TenantId() tenantId: string) {
    return this.service.getCycleOrThrow(id, tenantId);
  }

  // ---------- Classes ----------
  @Get('classes')
  async findAllClasses(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Req() req: any,
    @Query('academicYearId') academicYearId: string,
    @Query('levelId') levelId?: string,
    @Query('cycleId') cycleId?: string,
    @Query('isActive') isActive?: string,
    @Query('includeInactive') includeInactive?: string,
  ) {
    if (!academicYearId) return [];
    const filters: any = {};
    if (levelId) filters.levelId = levelId;
    if (cycleId) filters.cycleId = cycleId;
    if (isActive !== undefined) {
      // Explicit isActive overrides everything
      filters.isActive = isActive === 'true';
    } else if (includeInactive === 'true') {
      // Admin view: include inactive classes (no isActive filter)
      filters.includeInactive = true;
    }
    // Default: filters.isActive stays undefined → service applies isActive=true
    // ⭐ 2026-09-15 : header du sélecteur global (x-school-level-id) résolu en
    //    CODE de niveau (MATERNELLE/PRIMAIRE/SECONDAIRE) pour le mapping vers
    //    les libellés Module 2 (level.name) — le promoteur qui choisit
    //    « Maternelle » ne voit que les classes Maternelle.
    try {
      const rawHeaderLevel = req?.headers?.['x-school-level-id'];
      const headerLevel = (Array.isArray(rawHeaderLevel) ? rawHeaderLevel[0] : rawHeaderLevel || '').trim();
      if (headerLevel && headerLevel.toUpperCase() !== 'ALL') {
        const resolved = await resolveSchoolLevelFilter(this.prisma, tenantId, headerLevel);
        if (resolved && resolved.length === 1) {
          const sl = await this.prisma.schoolLevel.findUnique({
            where: { id: resolved[0] },
            select: { code: true },
          });
          if (sl?.code) filters.schoolLevelCode = sl.code;
        }
      }
    } catch { /* résolution best-effort */ }
    // ⭐ 2026-09-15 : scope niveau serveur — un directeur ne voit que les
    //    classes de son périmètre ; le promoteur voit tout.
    return this.service.findAllClasses(tenantId, academicYearId, filters, user?.scope);
  }

  @Post('classes')
  async createClass(
    @TenantId() tenantId: string,
    @Body() body: CreateAcademicClassDto,
  ) {
    // Auto-generate code if not provided (Prisma requires it)
    const code = body.code || `${body.name.replace(/\s/g, '').toUpperCase().substring(0, 8)}-${Date.now().toString(36).toUpperCase()}`;
    return this.service.createClass({ ...body, code, tenantId } as any);
  }

  @Put('classes/:id')
  async updateClass(
    @Param('id') id: string,
    @TenantId() tenantId: string,
    @Body() body: UpdateAcademicClassDto,
  ) {
    return this.service.updateClass(id, tenantId, body as any);
  }

  /**
   * ⭐ FIX lot 214 (2026-12-05) — route PATCH dédiée. NB : @Put + @Patch sur le
   *    MÊME handler ne fonctionne PAS dans NestJS (les métadonnées de route sont
   *    écrasées par le dernier décorateur exécuté — ordre bas-haut — seule la
   *    route PUT était enregistrée, le PATCH restait en 404). Handler séparé
   *    qui délègue au même service.
   */
  @Patch('classes/:id')
  async updateClassPatch(
    @Param('id') id: string,
    @TenantId() tenantId: string,
    @Body() body: UpdateAcademicClassDto,
  ) {
    return this.service.updateClass(id, tenantId, body as any);
  }

  @Get('classes/:id')
  async getClass(@Param('id') id: string, @TenantId() tenantId: string) {
    return this.service.getClassOrThrow(id, tenantId);
  }

  @Put('classes/:id/deactivate')
  async deactivateClass(@Param('id') id: string, @TenantId() tenantId: string) {
    return this.service.deactivateClass(id, tenantId);
  }

  // ---------- Sections physiques (subdivisions A/B/C, table `classes`) ----------
  //
  // ARCHITECTURE 3 COUCHES (voir commentaire dans academic-structure-prisma.service.ts) :
  //   1. Classroom       = classe officielle par année (Paramètres > Structure)
  //   2. AcademicClass   = abstraction pédagogique (Matière, Emplois du temps)
  //   3. Class (section) = subdivision physique réelle (Élèves, Bulletins, Affectations)
  //
  // Les endpoints ci-dessous permettent de gérer manuellement les sections
  // (subdivisions A/B/C) depuis l'UI « Sections par classe » de Paramètres.

  /** GET /sections?academicYearId=... — liste toutes les sections de l'année */
  @Get('sections')
  async findAllSections(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Req() req: any,
    @Query('academicYearId') academicYearId: string,
  ) {
    if (!academicYearId) return [];
    // ⭐ 2026-09-15 : header du sélecteur global résolu avec tolérance UUID →
    //    filtre explicite (affinage dans le périmètre serveur).
    let explicitLevel: string | undefined;
    try {
      const rawHeaderLevel = req?.headers?.['x-school-level-id'];
      const headerLevel = (Array.isArray(rawHeaderLevel) ? rawHeaderLevel[0] : rawHeaderLevel || '').trim();
      if (headerLevel && headerLevel.toUpperCase() !== 'ALL') {
        const resolved = await resolveSchoolLevelFilter(this.prisma, tenantId, headerLevel);
        if (resolved && resolved.length === 1) explicitLevel = resolved[0];
      }
    } catch { /* résolution best-effort */ }
    // ⭐ 2026-09-15 : scope niveau serveur — les sections physiques sont
    //    filtrées par le périmètre du directeur (Class.schoolLevelId).
    return this.service.findAllClassSections(tenantId, academicYearId, user?.scope, explicitLevel);
  }

  /** POST /sections — crée une nouvelle section (ex : « CE1 A ») */
  @Post('sections')
  async createSection(
    @TenantId() tenantId: string,
    @Query('tenant_id') queryTenantId: string,
    @Body() body: {
      academicYearId: string;
      academicClassId: string;
      name: string;
      code: string;
      capacity?: number;
      language?: string;
      tenantId?: string; // Override pour les rôles cross-tenant (ex: PROMOTEUR)
    },
  ) {
    // Utiliser le tenantId du body > query > JWT (priorité décroissante)
    const effectiveTenantId = body.tenantId || queryTenantId || tenantId;
    const { tenantId: _omit, ...sectionData } = body;
    return this.service.createClassSection({
      ...sectionData,
      tenantId: effectiveTenantId,
    });
  }

  /** DELETE /sections/:id — supprime une section (avec garde « au moins une section par classe ») */
  @Delete('sections/:id')
  async deleteSection(
    @Param('id') id: string,
    @TenantId() tenantId: string,
  ) {
    return this.service.deleteClassSection(id, tenantId);
  }

  /** PUT /sections/:id — met à jour une section (name, code, capacity) */
  @Put('sections/:id')
  async updateSection(
    @Param('id') id: string,
    @TenantId() tenantId: string,
    @Body() body: { name?: string; code?: string; capacity?: number | null; mainTeacherId?: string | null },
  ) {
    return this.service.updateClassSection(id, tenantId, body);
  }

  /** PATCH /sections/:id — alias PUT (métadonnées de route : handler séparé requis) */
  @Patch('sections/:id')
  async updateSectionPatch(
    @Param('id') id: string,
    @TenantId() tenantId: string,
    @Body() body: { name?: string; code?: string; capacity?: number | null; mainTeacherId?: string | null },
  ) {
    return this.service.updateClassSection(id, tenantId, body);
  }

  /**
   * POST /sections/sync?academicYearId=... — force la synchronisation automatique
   * (crée une section par défaut pour chaque AcademicClass active sans section).
   * Utile pour initialiser la table `classes` après déploiement.
   */
  @Post('sections/sync')
  async syncSections(
    @TenantId() tenantId: string,
    @Query('academicYearId') academicYearId: string,
  ) {
    if (!academicYearId) {
      return { error: 'academicYearId est requis' };
    }
    return this.service.syncClassSectionsFromAcademicClasses(tenantId, academicYearId);
  }

  /**
   * POST /api/pedagogy/academic-structure/cleanup-test-data
   * Supprime toutes les données de test (levels, cycles, classes, subjects)
   * dont le nom contient "test" (insensible à la casse).
   * À utiliser avec précaution — supprime définitivement.
   */
  @Post('cleanup-test-data')
  async cleanupTestData(@TenantId() tenantId: string) {
    const results = {
      levels: 0,
      cycles: 0,
      classes: 0,
      subjects: 0,
      rooms: 0,
      details: [] as string[],
    };

    // Delete test levels
    try {
      const testLevels = await this.prisma.academicLevel.findMany({
        where: { tenantId, name: { contains: 'test', mode: 'insensitive' } },
        select: { id: true, name: true },
      });
      for (const l of testLevels) {
        await this.prisma.academicLevel.delete({ where: { id: l.id } }).catch(() => {});
        results.details.push(`Deleted level: ${l.name}`);
      }
      results.levels = testLevels.length;
    } catch (e: any) {
      results.details.push(`Levels cleanup error: ${e.message}`);
    }

    // Delete test cycles
    try {
      const testCycles = await this.prisma.academicCycle.findMany({
        where: { tenantId, name: { contains: 'test', mode: 'insensitive' } },
        select: { id: true, name: true },
      });
      for (const c of testCycles) {
        await this.prisma.academicCycle.delete({ where: { id: c.id } }).catch(() => {});
        results.details.push(`Deleted cycle: ${c.name}`);
      }
      results.cycles = testCycles.length;
    } catch (e: any) {
      results.details.push(`Cycles cleanup error: ${e.message}`);
    }

    // Delete test classes (AcademicClass)
    try {
      const testClasses = await this.prisma.academicClass.findMany({
        where: {
          tenantId,
          OR: [
            { name: { contains: 'test', mode: 'insensitive' } },
            { code: { contains: 'test', mode: 'insensitive' } },
          ],
        },
        select: { id: true, name: true, code: true },
      });
      for (const c of testClasses) {
        await this.prisma.academicClass.delete({ where: { id: c.id } }).catch(() => {});
        results.details.push(`Deleted class: ${c.name} (${c.code})`);
      }
      results.classes = testClasses.length;
    } catch (e: any) {
      results.details.push(`Classes cleanup error: ${e.message}`);
    }

    // Delete ONLY test subjects (name or code contains 'test') — never all subjects
    try {
      const testSubjects = await this.prisma.subject.findMany({
        where: {
          tenantId,
          OR: [
            { name: { contains: 'test', mode: 'insensitive' } },
            { code: { contains: 'test', mode: 'insensitive' } },
          ],
        },
        select: { id: true, name: true, code: true },
      });
      let subjectsDeleted = 0;
      for (const s of testSubjects) {
        await this.prisma.subject.delete({ where: { id: s.id } }).catch(() => {});
        subjectsDeleted++;
        results.details.push(`Deleted subject: ${s.name} (${s.code})`);
      }
      results.subjects = subjectsDeleted;
    } catch (e: any) {
      results.details.push(`Subjects cleanup error: ${e.message}`);
    }

    // Delete test rooms
    try {
      const testRooms = await this.prisma.room.findMany({
        where: {
          tenantId,
          OR: [
            { roomName: { contains: 'test', mode: 'insensitive' } },
            { roomCode: { contains: 'test', mode: 'insensitive' } },
          ],
        },
        select: { id: true, roomName: true },
      });
      for (const r of testRooms) {
        await this.prisma.room.delete({ where: { id: r.id } }).catch(() => {});
        results.details.push(`Deleted room: ${r.roomName}`);
      }
      results.rooms = testRooms.length;
    } catch (e: any) {
      results.details.push(`Rooms cleanup error: ${e.message}`);
    }

    return {
      success: true,
      message: `Nettoyage terminé : ${results.levels} niveau(x), ${results.cycles} cycle(s), ${results.classes} classe(s), ${results.subjects} matière(s), ${results.rooms} salle(s) supprimé(s)`,
      ...results,
    };
  }
}
