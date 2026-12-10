/**
 * ============================================================================
 * EDUC MASTER IMPORT CONTROLLER — Importation des notes vers Educ Master
 * ============================================================================
 *
 * Endpoints :
 *   POST /api/exams/educ-master/parse
 *     Body: multipart/form-data with file=Excel + classId + academicYearId
 *     Response: { format, sheets, students, warnings }
 *
 *   POST /api/exams/educ-master/match
 *     Body: { classId, academicYearId, excelStudents: [...] }
 *     Response: { matches, ourStudents, unmatchedExcel, unmatchedOur }
 *
 *   POST /api/exams/educ-master/fill
 *     Body: multipart/form-data with file=Excel + classId + academicYearId +
 *           periodId + level + studentMapping
 *     Response: PDF binaire (Excel rempli)
 *
 * ⭐ Niveau maternelle NON supporté — l'endpoint renvoie 400 si level=maternelle
 *
 * ⭐ 2026-12-10 — Nouvelle génération directe (onglet « Importation Educmaster »
 *    du module Examen, juste après Bulletins) — GET :
 *   GET /api/exams/educ-master/notes-export/secondaire
 *       ?academicYearId=&classId=&periodId=
 *     → Excel binaire : une feuille par matière (Moy. interro | Devoir 1 | Devoir 2)
 *       + feuille Conduite, élèves triés alphabétiquement, matricules EduMaster.
 *       Nom de fichier : notes-premier-trimestre-<classe>.xlsx
 *   GET /api/exams/educ-master/notes-export/primaire
 *       ?academicYearId=&classId=&kind=formative|sommative1|sommative2|sommative3
 *     → Excel binaire : feuille unique « Notes - <classe> » avec les matières
 *       du template primaire (Note obtenue = CM, Note perfectionnement = CP).
 *       Nom de fichier : note-evaluation-formative-<classe>.xlsx etc.
 * ============================================================================
 */

import {
  Controller, Post, Body, Get, Query, UseGuards, Res, Headers, Logger, BadRequestException,
} from '@nestjs/common';
import { Response } from 'express';
import { JwtAuthGuard } from '../../../auth/guards/jwt-auth.guard';
import { RolesGuard } from '../../../auth/guards/roles.guard';
import { PermissionsGuard } from '../../../auth/guards/permissions.guard';
import { Permissions } from '../../../auth/decorators/permissions.decorator';
import { TenantId } from '../../../common/decorators/tenant-id.decorator';
import { CurrentUser } from '../../../common/decorators/current-user.decorator';
import { EducMasterService } from './educ-master.service';
import { EducMasterNotesExportService } from './educ-master-notes-export.service';
import type { ExcelStudent, FillOptions } from './educ-master.service';

@Controller('exams/educ-master')
@UseGuards(JwtAuthGuard, RolesGuard, PermissionsGuard)
export class EducMasterController {
  private readonly logger = new Logger(EducMasterController.name);

  constructor(
    private readonly educMasterService: EducMasterService,
    private readonly notesExportService: EducMasterNotesExportService,
  ) {}

  /**
   * GET /api/exams/educ-master/notes-export/secondaire
   *    Query: academicYearId, classId, periodId
   *    → Génération du fichier d'importation des notes SECONDAIRE pour
   *      Educ Master (une feuille par matière + Conduite).
   */
  @Get('notes-export/secondaire')
  @Permissions('exams.read')
  async exportSecondaireNotes(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Headers() headers: any,
    @Query('academicYearId') academicYearId: string,
    @Query('classId') classId: string,
    @Query('periodId') periodId: string,
    @Res() res: Response,
  ) {
    const resolvedTenantId = tenantId || user?.tenantId || user?.tenant_id || headers?.['x-tenant-id'] || headers?.['X-Tenant-Id'];
    if (!academicYearId || !classId || !periodId) {
      return res.status(400).json({ error: 'academicYearId, classId et periodId sont requis' });
    }
    try {
      const { buffer, filename } = await this.notesExportService.generateSecondaireNotes(
        resolvedTenantId, academicYearId, classId, periodId,
      );
      const safeName = filename.replace(/["\\]/g, '');
      res.set({
        'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'Content-Disposition': `attachment; filename="${encodeURIComponent(safeName)}"; filename*=UTF-8''${encodeURIComponent(safeName)}`,
        'Content-Length': buffer.length,
      });
      return res.end(buffer);
    } catch (err: any) {
      this.logger.error('Erreur export notes secondaire:', err);
      const status = err?.status || err?.getStatus?.() || 500;
      return res.status(status).json({ error: err.message || 'Erreur lors de la génération du fichier' });
    }
  }

  /**
   * GET /api/exams/educ-master/notes-export/primaire
   *    Query: academicYearId, classId, kind (formative|sommative1|sommative2|sommative3)
   *    → Génération du fichier d'importation des notes PRIMAIRE pour
   *      Educ Master (feuille unique « Notes - <classe> »).
   */
  @Get('notes-export/primaire')
  @Permissions('exams.read')
  async exportPrimaireNotes(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Headers() headers: any,
    @Query('academicYearId') academicYearId: string,
    @Query('classId') classId: string,
    @Query('kind') kind: string,
    @Res() res: Response,
  ) {
    const resolvedTenantId = tenantId || user?.tenantId || user?.tenant_id || headers?.['x-tenant-id'] || headers?.['X-Tenant-Id'];
    if (!academicYearId || !classId || !kind) {
      return res.status(400).json({ error: 'academicYearId, classId et kind sont requis' });
    }
    if (!['formative', 'sommative1', 'sommative2', 'sommative3'].includes(kind)) {
      return res.status(400).json({ error: "kind doit être formative, sommative1, sommative2 ou sommative3" });
    }
    try {
      const { buffer, filename } = await this.notesExportService.generatePrimaireNotes(
        resolvedTenantId, academicYearId, classId,
        kind as 'formative' | 'sommative1' | 'sommative2' | 'sommative3',
      );
      const safeName = filename.replace(/["\\]/g, '');
      res.set({
        'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'Content-Disposition': `attachment; filename="${encodeURIComponent(safeName)}"; filename*=UTF-8''${encodeURIComponent(safeName)}`,
        'Content-Length': buffer.length,
      });
      return res.end(buffer);
    } catch (err: any) {
      this.logger.error('Erreur export notes primaire:', err);
      const status = err?.status || err?.getStatus?.() || 500;
      return res.status(status).json({ error: err.message || 'Erreur lors de la génération du fichier' });
    }
  }

  /**
   * POST /api/exams/educ-master/parse
   *    Body: multipart/form-data with `file` (Excel) + `classId` + `academicYearId`
   *    Response: { format, sheets, students, warnings }
   */
  @Post('parse')
  @Permissions('exams.read')
  async parse(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Headers() headers: any,
    @Body() body: any,
    @Res() res: Response,
  ) {
    const resolvedTenantId = tenantId || user?.tenantId || user?.tenant_id || headers?.['x-tenant-id'] || headers?.['X-Tenant-Id'];
    const { fileBase64, fileName, classId, academicYearId } = body;

    if (!fileBase64) {
      return res.status(400).json({ error: 'fileBase64 (base64 du fichier Excel) est requis' });
    }
    if (!classId || !academicYearId) {
      return res.status(400).json({ error: 'classId et academicYearId sont requis' });
    }

    try {
      // Decode base64 → buffer (handle data URI prefix)
      const base64Data = fileBase64.replace(/^data:application\/vnd\.openxmlformats-officedocument\.spreadsheetml\.sheet;base64,/, '')
        .replace(/^data:application\/octet-stream;base64,/, '')
        .replace(/^data:[^;]+;base64,/, '');
      const buffer = Buffer.from(base64Data, 'base64');

      const parseResult = await this.educMasterService.parseExcel(buffer);
      return res.json(parseResult);
    } catch (err: any) {
      this.logger.error('Erreur parse Excel:', err);
      return res.status(500).json({ error: err.message || 'Erreur lors du parsing' });
    }
  }

  /**
   * POST /api/exams/educ-master/match
   *    Body: { classId, academicYearId, excelStudents: [...] }
   *    Response: { matches, ourStudents, unmatchedExcel, unmatchedOur }
   */
  @Post('match')
  @Permissions('exams.read')
  async match(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Headers() headers: any,
    @Body() body: any,
    @Res() res: Response,
  ) {
    const resolvedTenantId = tenantId || user?.tenantId || user?.tenant_id || headers?.['x-tenant-id'] || headers?.['X-Tenant-Id'];
    const { classId, academicYearId, excelStudents } = body;

    if (!classId || !academicYearId) {
      return res.status(400).json({ error: 'classId et academicYearId sont requis' });
    }
    if (!Array.isArray(excelStudents)) {
      return res.status(400).json({ error: 'excelStudents (array) est requis' });
    }

    try {
      const result = await this.educMasterService.matchStudents(
        resolvedTenantId, academicYearId, classId, excelStudents as ExcelStudent[],
      );
      return res.json(result);
    } catch (err: any) {
      this.logger.error('Erreur match students:', err);
      return res.status(500).json({ error: err.message || 'Erreur lors du matching' });
    }
  }

  /**
   * POST /api/exams/educ-master/fill
   *    Body: { fileBase64, fileName, classId, academicYearId, periodId, level,
   *            studentMapping,                       // correspondances VALIDÉES uniquement
   *            nameCorrections?: [{ studentId, nom, prenoms }] } // noms EduMaster validés → corriger notre base
   *    Response: Excel binaire rempli (application/vnd.openxmlformats-officedocument.spreadsheetml.sheet)
   *              + en-tête X-Educ-Master-Summary (JSON du résumé du remplissage)
   *
   * ⭐ 2026-12-10 — Le fichier uploadé est utilisé EXACTEMENT tel quel (même
   *    ordre que EduMaster). Les élèves « ignorés » restent dans le fichier
   *    (ligne présente, notes vides). Après validation des correspondances :
   *      – les noms EduMaster validés « bien écrits » corrigent NOTRE base ;
   *      – les matricules EduMaster du template sont enregistrés dans notre
   *        base (champ educMasterMatricule de chaque élève validé).
   */
  @Post('fill')
  @Permissions('exams.read')
  async fill(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Headers() headers: any,
    @Body() body: any,
    @Res() res: Response,
  ) {
    const resolvedTenantId = tenantId || user?.tenantId || user?.tenant_id || headers?.['x-tenant-id'] || headers?.['X-Tenant-Id'];
    const { fileBase64, fileName, classId, academicYearId, periodId, level, studentMapping, rowMapping, nameCorrections } = body;

    if (!fileBase64 || !classId || !academicYearId || !periodId || !level) {
      return res.status(400).json({ error: 'fileBase64, classId, academicYearId, periodId et level sont requis' });
    }
    if (level === 'MATERNELLE') {
      return res.status(400).json({ error: 'L\'importation Educ Master n\'est pas disponible pour la maternelle' });
    }
    if (!studentMapping || typeof studentMapping !== 'object') {
      return res.status(400).json({ error: 'studentMapping (object { excelMatricule: ourStudentId }) est requis' });
    }
    if (nameCorrections !== undefined && !Array.isArray(nameCorrections)) {
      return res.status(400).json({ error: 'nameCorrections doit être un tableau [{ studentId, nom, prenoms }]' });
    }
    if (rowMapping !== undefined && !Array.isArray(rowMapping)) {
      return res.status(400).json({ error: 'rowMapping doit être un tableau [{ sheetName, row, matricule, studentId }]' });
    }

    try {
      // Decode base64 → buffer
      const base64Data = fileBase64.replace(/^data:[^;]+;base64,/, '');
      const buffer = Buffer.from(base64Data, 'base64');

      const options: FillOptions = {
        tenantId: resolvedTenantId,
        academicYearId,
        classId,
        periodId,
        level: level === 'SECONDAIRE' ? 'SECONDAIRE' : 'PRIMAIRE',
        studentMapping,
        rowMapping: Array.isArray(rowMapping) ? rowMapping : undefined,
        nameCorrections: Array.isArray(nameCorrections)
          ? (nameCorrections as Array<{ studentId: string; nom: string; prenoms: string }>)
          : undefined,
      };

      const { buffer: filledBuffer, summary } = await this.educMasterService.fillExcel(buffer, options);

      // Generate download filename
      const safeName = (fileName || 'educ_master_rempli').replace(/\.xlsx$/i, '').replace(/[^\w\-]/g, '_');
      res.set({
        'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'Content-Disposition': `attachment; filename="${safeName}_rempli.xlsx"`,
        'Content-Length': filledBuffer.length,
        // Résumé du remplissage (validés / ignorés / corrections / matricules)
        // — URI-encodé car les valeurs peuvent contenir des accents.
        'X-Educ-Master-Summary': encodeURIComponent(JSON.stringify(summary)),
      });
      res.end(filledBuffer);
    } catch (err: any) {
      this.logger.error('Erreur fill Excel:', err);
      return res.status(500).json({ error: err.message || 'Erreur lors du remplissage' });
    }
  }
}
