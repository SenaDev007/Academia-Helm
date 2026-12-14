/**
 * ============================================================================
 * STUDENT DOSSIER CONTROLLER - API DOSSIER SCOLAIRE
 * ============================================================================
 * 
 * Controller pour gérer le dossier scolaire numérique de l'élève
 * RBAC strict selon le rôle utilisateur
 * 
 * ============================================================================
 */

import {
  Controller,
  Get,
  Post,
  Put,
  Param,
  Body,
  Query,
  UseGuards,
  Request,
  Res,
  ForbiddenException,
  Logger,
} from '@nestjs/common';
import { Response } from 'express';
import { JwtAuthGuard } from '@/auth/guards/jwt-auth.guard';
import { RolesGuard } from '@/auth/guards/roles.guard';
import { Roles } from '@/auth/decorators/roles.decorator';
import { StudentDossierService } from '../services/student-dossier.service';
import { PublicVerificationService } from '../services/public-verification.service';
import { PrismaService } from '../../database/prisma.service';

// ⭐ 1.0.10 (refonte dossier numérique) — rôles autorisés à consulter/générer
//    le dossier complet : inclut le PROMOTEUR et la SECRETAIRE (avant, la route
//    PDF était limitée à DIRECTEUR/ADMIN — le promoteur avait un 403).
// ⭐ 1.0.14 (demande promoteur) — la secrétaire comptable (SECRETAIRE_COMPTABLE)
//    et le comptable sont aussi admis : le RolesGuard applique en plus la fusion
//    SECRETAIRE ↔ SECRETAIRE_COMPTABLE, ces entrées les rendent explicites.
const DOSSIER_ROLES = [
  'ADMIN', 'DIRECTOR', 'SCHOOL_ADMIN', 'DIRECTEUR',
  'DIRECTEUR_GENERAL', 'DIRECTEUR_ETABLISSEMENT', 'SUPER_DIRECTOR',
  'PROMOTER', 'SCHOOL_OWNER', 'BOARD_PRESIDENT', 'SECRETARY', 'SECRETAIRE',
  'SECRETAIRE_COMPTABLE', 'COMPTABLE',
  'TEACHER',
];

@Controller('students')
@UseGuards(JwtAuthGuard, RolesGuard)
export class StudentDossierController {
  private readonly logger = new Logger(StudentDossierController.name);

  constructor(
    private readonly dossierService: StudentDossierService,
    private readonly verificationService: PublicVerificationService,
    private readonly prisma: PrismaService,
  ) {}

  /**
   * ⭐ FIX 2026-12-14 (sécurité + portail parent) — vérification
   *    parent↔élève : le rôle PARENT était déjà autorisé sur cette route
   *    MAIS sans vérification d'appartenance (TODO) → n'importe quel parent
   *    pouvait lire le dossier de n'importe quel élève. Même pattern que
   *    parent-portal.controller (resolveGuardianId + student_guardians).
   */
  private async resolveGuardianId(tenantId: string, userId: string): Promise<string | null> {
    const byUserId: any = await this.prisma.$queryRawUnsafe(
      `SELECT "id" FROM "guardians" WHERE "userId" = $1 AND "tenantId" = $2 LIMIT 1`,
      userId, tenantId,
    ).catch(() => []);
    if (byUserId && byUserId.length > 0) return byUserId[0].id;

    const directGuardian: any = await this.prisma.$queryRawUnsafe(
      `SELECT "id" FROM "guardians" WHERE "id" = $1 AND "tenantId" = $2 LIMIT 1`,
      userId, tenantId,
    ).catch(() => []);
    if (directGuardian && directGuardian.length > 0) return directGuardian[0].id;

    const userRows: any = await this.prisma.$queryRawUnsafe(
      // ⭐ 2026-12-14 — FIX : la table users n'a PAS de colonne « phone »
      //    (Prisma + migrations) → l'ancien SELECT "email", "phone" échouait
      //    systématiquement (column does not exist) et le catch() silencieux
      //    tuait AUSSI le fallback email : aucun guardian n'était résolu par
      //    email sur cette route. Email seul (les parents se connectent par
      //    email — users.email @unique).
      `SELECT "email" FROM "users" WHERE "id" = $1 AND "tenantId" = $2 LIMIT 1`,
      userId, tenantId,
    ).catch(() => []);
    if (userRows && userRows.length > 0 && userRows[0].email) {
      const byEmail: any = await this.prisma.$queryRawUnsafe(
        `SELECT "id" FROM "guardians" WHERE "email" = $1 AND "tenantId" = $2 LIMIT 1`,
        userRows[0].email, tenantId,
      ).catch(() => []);
      if (byEmail && byEmail.length > 0) return byEmail[0].id;
    }
    return null;
  }

  private async assertStudentBelongsToGuardian(
    tenantId: string,
    userId: string,
    studentId: string,
  ): Promise<void> {
    const guardianId = await this.resolveGuardianId(tenantId, userId);
    if (!guardianId || guardianId === userId) {
      // ⭐ 2026-12-14 — FAIL-CLOSED (aligné sur parent-portal) : sans guardian
      //    résolu, l'accès au dossier d'un élève est REFUSÉ (avant : skip →
      //    tout utilisateur authentifié du tenant pouvait lire n'importe quel
      //    dossier via les rôles élargis).
      this.logger.warn(
        `Dossier PARENT: ACCÈS REFUSÉ — guardian non résolu pour user ${userId}`,
      );
      throw new ForbiddenException(
        "Aucun dossier parent n'est relié à votre compte — contactez l'établissement.",
      );
    }
    const link: any = await this.prisma.$queryRawUnsafe(
      `SELECT 1 FROM "student_guardians"
       WHERE "guardianId" = $1 AND "studentId" = $2 AND "tenantId" = $3
       LIMIT 1`,
      guardianId, studentId, tenantId,
    ).catch(() => []);
    if (!link || link.length === 0) {
      throw new ForbiddenException("Vous n'avez pas accès à cet élève");
    }
  }

  /**
   * GET /api/students/:studentId/dossier
   * Récupère le dossier scolaire complet d'un élève
   * ⭐ 1.0.12 — rôles élargis (DOSSIER_ROLES) : le PROMOTEUR et la SECRETAIRE
   *    avaient un 403 sur cette route (elle alimente le dossier numérique).
   * ⭐ FIX 2026-12-14 — pour PARENT/STUDENT, vérification stricte de
   *    l'appartenance (fin du TODO : trou de sécurité comblé — le portail
   *    parent ouvre désormais le dossier de SON enfant via cette route).
   */
  @Get(':studentId/dossier')
  @Roles(...DOSSIER_ROLES, 'PARENT', 'STUDENT')
  async getDossier(
    @Param('studentId') studentId: string,
    @Query('academicYearId') academicYearId?: string,
    @Request() req?: any,
  ) {
    const tenantId = req.user.tenantId;

    // Vérifier les permissions selon le rôle
    if (req.user.role === 'PARENT' || req.user.role === 'STUDENT') {
      await this.assertStudentBelongsToGuardian(tenantId, req.user.id, studentId);
    }

    return this.dossierService.getStudentDossier(tenantId, studentId, academicYearId);
  }

  /**
   * GET /api/students/:studentId/academic-dossier
   * ⭐ 1.0.10 — génère le DOSSIER SCOLAIRE COMPLET en PDF (7 sections :
   *    identité, responsables, parcours année par année + école d'origine,
   *    bulletins, assiduité/discipline, documents, carte scolaire).
   * ⭐ 1.0.18 — TÉLÉCHARGEMENT EN BLOC (demande promoteur) : quand l'élève a
   *    des documents joints, la réponse devient une archive ZIP contenant
   *    TOUT dans un seul dossier — le PDF du dossier + les fichiers joints
   *    (Documents joints/). Sans document récupérable : PDF seul, inchangé.
   *    Content-Type application/zip vs application/pdf — le client s'adapte.
   */
  @Get(':studentId/academic-dossier')
  @Roles(...DOSSIER_ROLES, 'PARENT', 'STUDENT')
  async getAcademicDossierPdf(
    @Param('studentId') studentId: string,
    @Query('academicYearId') academicYearId: string | undefined,
    @Request() req: any,
    @Res() res: Response,
  ) {
    const tenantId = req.user.tenantId;
    // ⭐ FIX 2026-12-14 — PARENT/STUDENT admis sur le PDF du dossier avec
    //    vérification stricte d'appartenance (même règle que GET dossier).
    if (req.user?.role === 'PARENT' || req.user?.role === 'STUDENT') {
      await this.assertStudentBelongsToGuardian(tenantId, req.user.id, studentId);
    }
    const bundle = await this.dossierService.generateAcademicDossierBundle(
      tenantId,
      studentId,
      academicYearId,
    );

    // Nom de fichier sûr (accents/espaces) — pattern admission.controller :
    // fallback ASCII pour filename= + forme RFC 5987 pour filename*=UTF-8''.
    const asciiFallback =
      bundle.fileName
        .normalize('NFD')
        .replace(/[\u0300-\u036f]/g, '')
        .replace(/[^a-zA-Z0-9._-]+/g, '_')
        .replace(/^_+|_+$/g, '') || 'dossier-academique';
    const encodedFileName = encodeURIComponent(bundle.fileName)
      .replace(/'/g, '%27')
      .replace(/\(/g, '%28')
      .replace(/\)/g, '%29');

    res.setHeader('Content-Type', bundle.mimeType);
    res.setHeader(
      'Content-Disposition',
      `attachment; filename="${asciiFallback}"; filename*=UTF-8''${encodedFileName}`,
    );
    res.setHeader('Content-Length', bundle.buffer.length);
    return res.send(bundle.buffer);
  }

  /**
   * POST /api/students/:studentId/dossier/academic-record
   * Crée ou met à jour un enregistrement académique
   */
  @Post(':studentId/dossier/academic-record')
  @Roles('DIRECTEUR', 'DIRECTOR', 'ADMIN')
  async upsertAcademicRecord(
    @Param('studentId') studentId: string,
    @Body() data: any,
    @Request() req: any,
  ) {
    const tenantId = req.user.tenantId;
    const { academicYearId, ...recordData } = data;

    if (!academicYearId) {
      throw new Error('academicYearId est requis');
    }

    return this.dossierService.upsertAcademicRecord(
      tenantId,
      studentId,
      academicYearId,
      recordData,
    );
  }

  /**
   * POST /api/students/:studentId/dossier/disciplinary-summary
   * Crée ou met à jour un résumé disciplinaire
   */
  @Post(':studentId/dossier/disciplinary-summary')
  @Roles('DIRECTEUR', 'DIRECTOR', 'ADMIN')
  async upsertDisciplinarySummary(
    @Param('studentId') studentId: string,
    @Body() data: any,
    @Request() req: any,
  ) {
    const tenantId = req.user.tenantId;
    const { academicYearId, ...summaryData } = data;

    if (!academicYearId) {
      throw new Error('academicYearId est requis');
    }

    return this.dossierService.upsertDisciplinarySummary(
      tenantId,
      studentId,
      academicYearId,
      summaryData,
    );
  }

  /**
   * POST /api/students/:studentId/dossier/sync-disciplinary
   * Synchronise automatiquement le résumé disciplinaire
   */
  @Post(':studentId/dossier/sync-disciplinary')
  @Roles('DIRECTEUR', 'DIRECTOR', 'ADMIN')
  async syncDisciplinarySummary(
    @Param('studentId') studentId: string,
    @Body() body: { academicYearId: string },
    @Request() req: any,
  ) {
    const tenantId = req.user.tenantId;
    return this.dossierService.syncDisciplinarySummary(
      tenantId,
      studentId,
      body.academicYearId,
    );
  }

  /**
   * GET /api/students/:studentId/verification-qr
   * Retourne l'URL publique et l'image QR pour la carte scolaire (dossier / impression)
   * ⭐ 1.0.14 — SECRETARY/SECRETAIRE ajoutés (lecture seule, flux carte scolaire
   *    de la secrétaire) ; la génération/régénération du token reste direction.
   */
  @Get(':studentId/verification-qr')
  @Roles('DIRECTEUR', 'DIRECTOR', 'ADMIN', 'TEACHER', 'PARENT', 'STUDENT', 'SECRETARY', 'SECRETAIRE')
  async getVerificationQR(
    @Param('studentId') studentId: string,
    @Query('academicYearId') academicYearId: string,
    @Request() req: any,
  ) {
    const tenantId = req.user.tenantId;
    if (!academicYearId) throw new Error('academicYearId est requis');
    return this.verificationService.getStudentQRForDossier(tenantId, studentId, academicYearId);
  }

  /**
   * POST /api/students/:studentId/verification-token/generate
   * Génère un token de vérification publique pour un élève
   */
  @Post(':studentId/verification-token/generate')
  @Roles('DIRECTEUR', 'DIRECTOR', 'ADMIN')
  async generateVerificationToken(
    @Param('studentId') studentId: string,
    @Body() body: { academicYearId: string },
    @Request() req: any,
  ) {
    const tenantId = req.user.tenantId;
    return this.verificationService.generateVerificationToken(
      tenantId,
      studentId,
      body.academicYearId,
    );
  }

  /**
   * POST /api/students/:studentId/verification-token/regenerate
   * Régénère le token (révocable, anti-abus : 1 fois / 5 min). Rôle directeur uniquement.
   */
  @Post(':studentId/verification-token/regenerate')
  @Roles('DIRECTEUR', 'DIRECTOR', 'ADMIN')
  async regenerateVerificationToken(
    @Param('studentId') studentId: string,
    @Body() body: { academicYearId: string },
    @Request() req: any,
  ) {
    const tenantId = req.user.tenantId;
    return this.verificationService.regenerateToken(
      tenantId,
      studentId,
      body.academicYearId,
    );
  }

  /**
   * GET /api/students/verification/stats
   * Récupère les statistiques de vérification
   */
  @Get('verification/stats')
  @Roles('DIRECTEUR', 'DIRECTOR', 'ADMIN')
  async getVerificationStats(
    @Query('academicYearId') academicYearId?: string,
    @Request() req?: any,
  ) {
    const tenantId = req.user.tenantId;
    return this.verificationService.getVerificationStats(tenantId, academicYearId);
  }
}

