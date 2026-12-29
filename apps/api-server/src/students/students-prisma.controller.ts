/**
 * ============================================================================
 * STUDENTS PRISMA CONTROLLER - MODULE 1
 * ============================================================================
 * 
 * Controller pour la gestion des élèves
 * Module 1 : Gestion des Élèves & Scolarité
 * 
 * ============================================================================
 */

import {
  Controller,
  Get,
  Post,
  Put,
  Delete,
  Body,
  Param,
  Query,
  UseGuards,
  ParseUUIDPipe,
  Req,
} from '@nestjs/common';
import { StudentsPrismaService } from './students-prisma.service';
import { CertificateDataService } from './services/certificate-data.service';
import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { TenantGuard } from '../common/guards/tenant.guard';
import { TenantId } from '../common/decorators/tenant-id.decorator';
import { SkipAcademicYear } from '../common/decorators/skip-academic-year.decorator';
import { CurrentUser } from '../common/decorators/current-user.decorator';
import { IMAGE_ONLY_DATA_URL_PIPE } from '../common/pipes/data-url-validation.pipe';
import {
  CreateStudentPrismaDto,
  UpdateStudentPrismaDto,
  UpdateStudentMedicalDto,
  EnrollStudentDto,
  ArchiveStudentDto,
  BulkStatusUpdateDto,
  BulkArchiveDto,
  BulkReenrollDto,
} from './dto';

@Controller('students')
@UseGuards(JwtAuthGuard, TenantGuard)
@SkipAcademicYear() // ⭐ Les routes CRUD de StudentsPrismaController gèrent
//    elles-mêmes les champs (dateOfBirth, gender, etc.) sans avoir besoin
//    de l'AcademicYearEnforcementInterceptor qui injecte academicYearId
//    dans le body. Cet intercepteur casse le PUT /students/:id en
//    injectant academicYearId qui peut changer l'année de l'élève.
export class StudentsPrismaController {
  constructor(
    private readonly studentsService: StudentsPrismaService,
    // ⭐ 2026-12-12 — certificat de scolarité : données dynamiques
    private readonly certificateDataService: CertificateDataService,
  ) {}

  /**
   * ⭐ 2026-12-12 — GET /students/:id/certificate-data — données DYNAMIQUES
   *    du certificat de scolarité (demande promoteur) : date d'inscription
   *    (première entrée), « élève du cours X depuis le … », numéro EduMaster,
   *    directeur/directrice DU NIVEAU + cachets officiels (source bulletins).
   *    Tout est modifiable côté client avant génération du PDF A5.
   */
  @Get(':id/certificate-data')
  async getCertificateData(
    @Param('id', new ParseUUIDPipe({ version: '4' })) id: string,
    @TenantId() tenantId: string,
    @Query('academicYearId') academicYearId?: string,
  ) {
    return this.certificateDataService.getCertificateData(
      tenantId, id, academicYearId || null,
    );
  }

  @Post()
  async create(
    @TenantId() tenantId: string,
    @Body() createDto: CreateStudentPrismaDto,
  ) {
    return this.studentsService.createStudent({
      ...createDto,
      tenantId,
    });
  }

  @Get()
  async findAll(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Query('academicYearId') academicYearId?: string,
    @Query('schoolLevelId') schoolLevelId?: string,
    @Query('status') status?: string,
    @Query('classId') classId?: string,
    @Query('search') search?: string,
    @Query('regimeType') regimeType?: string,
    @Query('hasArrears') hasArrears?: string,
    @Query('page') page?: string,
    @Query('limit') limit?: string,
    // ⭐ FIX 2026-11-18 « abandons de classe invisibles » : l'onglet Sorties &
    //    Abandons demande TOUTES les inscriptions (WITHDRAWN inclus) quand il
    //    filtre par classe — sinon le filtre `some` OFFICIAL_LIST vidait la
    //    liste (les abandons n'étaient visibles que dans le PDF).
    @Query('enrollmentScope') enrollmentScope?: string,
  ) {
    return this.studentsService.findAllStudents(tenantId, {
      academicYearId,
      schoolLevelId,
      status,
      classId,
      search,
      regimeType: regimeType || undefined,
      hasArrears: hasArrears === 'true' ? true : hasArrears === 'false' ? false : undefined,
      page: page ? parseInt(page, 10) : undefined,
      limit: limit ? parseInt(limit, 10) : undefined,
      enrollmentScope: enrollmentScope === 'ALL' ? 'ALL' : undefined,
    }, user?.scope ?? null);
  }

  @Get('statistics')
  async getStatistics(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Query('academicYearId') academicYearId: string,
    @Query('schoolLevelId') schoolLevelId?: string,
  ) {
    return this.studentsService.getStudentStatistics(
      tenantId,
      academicYearId,
      schoolLevelId,
      user?.scope ?? null,
    );
  }

  /**
   * GET /students/abandons?academicYearId=...&schoolLevelId=...
   * Liste les élèves abandonnés (status = WITHDRAWN) avec détails pour le
   * tableau de pilotage (effectifs + abandons + scolarités).
   * Chaque abandon inclut : student, class, paidAmount, dueAmount, exitDate.
   */
  @Get('abandons')
  async getAbandons(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Query('academicYearId') academicYearId: string,
    @Query('schoolLevelId') schoolLevelId?: string,
  ) {
    return this.studentsService.getAbandonedStudents(
      tenantId,
      academicYearId,
      schoolLevelId,
      user?.scope ?? null,
    );
  }

  // ============================================================================
  // ⭐ BULK ACTIONS — Actions multiples sur un groupe d'élèves
  // ============================================================================
  // ⚠️ Ces routes DOIVENT être déclarées AVANT @Get(':id') sinon NestJS
  //    interprète "bulk-status" comme un UUID et échoue (ParseUUIDPipe).

  /**
   * POST /students/bulk-status
   * Change le statut de plusieurs élèves en une seule requête.
   */
  @Post('bulk-status')
  async bulkUpdateStatus(
    @TenantId() tenantId: string,
    @Body() dto: BulkStatusUpdateDto,
    @Req() req: any,
  ) {
    const userId = req?.user?.id || req?.user?.sub || null;
    return this.studentsService.bulkUpdateStatus(tenantId, dto, userId);
  }

  /**
   * POST /students/bulk-archive
   * Archive plusieurs élèves (pas de suppression physique — audit log par élève).
   */
  @Post('bulk-archive')
  async bulkArchive(
    @TenantId() tenantId: string,
    @Body() dto: BulkArchiveDto,
    @Req() req: any,
  ) {
    const userId = req?.user?.id || req?.user?.sub || null;
    return this.studentsService.bulkArchive(tenantId, dto, userId);
  }

  /**
   * POST /students/bulk-reenroll
   * Réinscrit plusieurs élèves pour une nouvelle année académique.
   * Optionnellement les affecte à une classe cible.
   */
  @Post('bulk-reenroll')
  async bulkReenroll(
    @TenantId() tenantId: string,
    @Body() dto: BulkReenrollDto,
  ) {
    return this.studentsService.bulkReenroll(tenantId, dto);
  }

  @Get(':id')
  async findOne(
    @Param('id', new ParseUUIDPipe({ version: '4' })) id: string,
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
  ) {
    return this.studentsService.findStudentById(id, tenantId, user?.scope ?? null);
  }

  @Put(':id')
  async update(
    @Param('id', new ParseUUIDPipe({ version: '4' })) id: string,
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Body() updateDto: UpdateStudentPrismaDto,
  ) {
    // ⭐ FIX 2026-09-23 : transmettre user.scope au service (anti-IDOR) —
    //    son absence faisait crasher assertLevelInScope (500 « reading 'resolved' »)
    //    sur TOUTE modification d'élève (onglet Inscription).
    return this.studentsService.updateStudent(id, tenantId, updateDto, user?.scope ?? null);
  }

  /**
   * ⭐ 2026-12-29 — GET /students/:id/medical — Données médicales + aptitude
   * sportive (étape « Santé & Sport » ; serviront au module infirmerie).
   */
  @Get(':id/medical')
  async getMedical(
    @Param('id', new ParseUUIDPipe({ version: '4' })) id: string,
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
  ) {
    return this.studentsService.getStudentMedical(id, tenantId, user?.scope ?? null);
  }

  /**
   * ⭐ 2026-12-29 — PUT /students/:id/medical — Mise à jour des données
   * médicales et de l'aptitude sportive (post-inscription — fiche élève).
   */
  @Put(':id/medical')
  async updateMedical(
    @Param('id', new ParseUUIDPipe({ version: '4' })) id: string,
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Body() body: UpdateStudentMedicalDto,
  ) {
    return this.studentsService.updateStudentMedical(id, tenantId, body, user?.scope ?? null);
  }

  @Post(':id/archive')
  async archive(
    @Param('id', new ParseUUIDPipe({ version: '4' })) id: string,
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Body() body: ArchiveStudentDto,
  ) {
    // ⭐ FIX 2026-09-23 : userId (audit) + scope (anti-IDOR) transmis
    return this.studentsService.archiveStudent(
      id,
      tenantId,
      body.reason,
      user?.id || user?.sub,
      user?.scope ?? null,
    );
  }

  @Post(':id/enroll')
  async enroll(
    @Param('id', new ParseUUIDPipe({ version: '4' })) id: string,
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Body() enrollDto: EnrollStudentDto,
  ) {
    return this.studentsService.enrollStudent({
      ...enrollDto,
      tenantId,
      studentId: id,
    }, user?.scope ?? null);
  }

  /**
   * POST /students/:id/upload-photo
   * Upload photo d'élève via data URL (base64) — pattern identique au RH (staff).
   * Body: { photoDataUrl: string }
   * Le pipe IMAGE_ONLY_DATA_URL_PIPE valide le format (image/*, max 5 Mo).
   */
  @Post(':id/upload-photo')
  async uploadPhoto(
    @Param('id', new ParseUUIDPipe({ version: '4' })) id: string,
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Body('photoDataUrl', IMAGE_ONLY_DATA_URL_PIPE) photoDataUrl: string,
  ) {
    return this.studentsService.uploadStudentPhotoDataUrl(id, tenantId, photoDataUrl, user?.scope ?? null);
  }

  /**
   * DELETE /students/:id/photo
   * ⭐ FIX 2026-09-23 « photo impossible à supprimer » : l'UI de modification
   * (onglet Inscription) permettait de retirer la photo du formulaire, mais
   * AUCUN endpoint de suppression n'existait — l'ancienne photo restait en
   * base (student_photos + Student.photoUrl) à vie. Ce endpoint supprime
   * l'enregistrement photo ET remet Student.photoUrl à null.
   */
  @Delete(':id/photo')
  async deletePhoto(
    @Param('id', new ParseUUIDPipe({ version: '4' })) id: string,
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
  ) {
    return this.studentsService.deleteStudentPhoto(id, tenantId, user?.scope ?? null);
  }
}
