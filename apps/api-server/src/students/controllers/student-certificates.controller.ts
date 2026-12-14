/**
 * ============================================================================
 * STUDENT CERTIFICATES CONTROLLER — Certificat de scolarité (école → parent)
 * ============================================================================
 *
 * ⭐ 2026-12-14 (demande promoteur) — Aujourd'hui le certificat de scolarité
 * est généré CÔTÉ NAVIGATEUR (jsPDF) et n'est JAMAIS transmis au serveur :
 * le parent ne peut pas le recevoir. Ce contrôleur ferme la boucle :
 *
 *   POST /students/:studentId/certificates
 *     Body : { pdfDataUrl: 'data:application/pdf;base64,…',
 *              academicYearId?, directorName?, issuedAt? }
 *     1. décode le data URL → Buffer (PDF ≤ 10 Mo) ;
 *     2. archive sur R2/S3 (StorageService.uploadBuffer) ;
 *     3. crée StudentDocument (documentType SCHOOL_CERTIFICATE) ;
 *     4. notifie chaque responsable légal connecté (InAppNotification +
 *        Web Push + FCM fire-and-forget) — pattern bulletin-delivery
 *        (jamais bloquant).
 *
 *   GET /students/:studentId/certificates
 *     Liste des certificats archivés (administration).
 *
 * Le parent lit ses documents via le portail parent :
 *   GET /parent/children/:studentId/documents
 *   GET /parent/documents/:documentId/file
 * ============================================================================
 */

import {
  Body,
  Controller,
  ForbiddenException,
  Get,
  Param,
  ParseUUIDPipe,
  Post,
  UseGuards,
  BadRequestException,
  Logger,
} from '@nestjs/common';
import { JwtAuthGuard } from '@/auth/guards/jwt-auth.guard';
import { RolesGuard } from '@/auth/guards/roles.guard';
import { Roles } from '@/auth/decorators/roles.decorator';
import { TenantId } from '@/common/decorators/tenant-id.decorator';
import { CurrentUser } from '@/common/decorators/current-user.decorator';
import { PrismaService } from '../../database/prisma.service';
import { StorageService } from '../../common/services/storage.service';
import { NotificationService } from '../../notifications/notification.service';

// Rôles de gestion (miroir DOSSIER_ROLES du dossier scolaire) : l'école qui
// génère le certificat (secrétariat, direction, comptabilité, promoteur).
const CERTIFICATE_ROLES = [
  'ADMIN', 'DIRECTOR', 'SCHOOL_ADMIN', 'DIRECTEUR',
  'DIRECTEUR_GENERAL', 'DIRECTEUR_ETABLISSEMENT', 'SUPER_DIRECTOR',
  'PROMOTER', 'PROMOTEUR', 'SCHOOL_OWNER',
  'SECRETARY', 'SECRETAIRE', 'SECRETAIRE_COMPTABLE', 'COMPTABLE',
];

@Controller('students')
@UseGuards(JwtAuthGuard, RolesGuard)
export class StudentCertificatesController {
  private readonly logger = new Logger(StudentCertificatesController.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly storage: StorageService,
    private readonly notifications: NotificationService,
  ) {}

  /**
   * POST /students/:studentId/certificates
   * Archive le PDF du certificat de scolarité généré par l'école et notifie
   * les responsables légaux. Le PDF arrive en data URL (base64) — même
   * pattern que l'upload de photo d'élève (upload-photo).
   */
  @Post(':studentId/certificates')
  @Roles(...CERTIFICATE_ROLES)
  async uploadCertificate(
    @Param('studentId', new ParseUUIDPipe({ version: '4' })) studentId: string,
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Body()
    body: {
      pdfDataUrl?: string;
      academicYearId?: string;
      directorName?: string;
      issuedAt?: string;
    },
  ) {
    const dataUrl = (body?.pdfDataUrl || '').trim();
    const m = /^data:(application\/pdf);base64,(.+)$/i.exec(dataUrl);
    if (!m) {
      throw new BadRequestException(
        'pdfDataUrl requis (data URL application/pdf en base64)',
      );
    }
    const buffer = Buffer.from(m[2], 'base64');
    if (buffer.length < 512) {
      throw new BadRequestException('PDF invalide (trop court)');
    }
    if (buffer.length > 10 * 1024 * 1024) {
      throw new BadRequestException('PDF trop volumineux (max 10 Mo)');
    }

    const student: any = await this.prisma.student.findFirst({
      where: { id: studentId, tenantId },
      select: {
        id: true,
        firstName: true,
        lastName: true,
        matricule: true,
        schoolLevelId: true,
        academicYearId: true,
      },
    });
    if (!student) {
      throw new ForbiddenException('Élève introuvable');
    }

    // 1. Archive R2/S3 (URL publique) — évite de stocker des mégaoctets en DB.
    const safeName = `${(student.lastName || 'eleve')}_${(student.firstName || '')}`
      .normalize('NFD')
      .replace(/[\u0300-\u036f]/g, '')
      .replace(/[^a-zA-Z0-9._-]+/g, '_')
      .replace(/^_+|_+$/g, '');
    const key = `students/${tenantId}/${studentId}/certificates/${Date.now()}-certificat-scolarite.pdf`;
    let fileUrl: string;
    try {
      fileUrl = await this.storage.uploadBuffer(buffer, key, 'application/pdf');
    } catch (e: any) {
      this.logger.error(`Archivage R2 impossible: ${e?.message} — repli data URL`);
      fileUrl = dataUrl; // repli : le filePath accepte une data URL
    }

    // 2. Document élève — type SCHOOL_CERTIFICATE (libellé FR dossier :
    //    « Certificat de scolarité »). academicYearId/schoolLevelId sont
    //    requis par le modèle StudentDocument — toujours présents sur
    //    Student (champs requis du schéma).
    const document = await this.prisma.studentDocument.create({
      data: {
        tenantId,
        academicYearId: body?.academicYearId || student.academicYearId,
        schoolLevelId: student.schoolLevelId,
        studentId,
        documentType: 'SCHOOL_CERTIFICATE',
        fileName: `certificat_scolarite_${safeName || Date.now()}.pdf`,
        filePath: fileUrl,
        fileSize: buffer.length,
        mimeType: 'application/pdf',
        uploadedBy: user?.id || null,
      } as any,
    });

    // 3. Notifications parents — fire-and-forget (pattern bulletin-delivery :
    //    aucun échec de canal ne bloque l'enregistrement).
    try {
      const guardianRows: any = await this.prisma.$queryRawUnsafe(
        `SELECT g."userId", g."firstName", g."lastName"
           FROM "student_guardians" sg
           JOIN "guardians" g ON g."id" = sg."guardianId"
          WHERE sg."studentId" = $1 AND sg."tenantId" = $2 AND g."userId" IS NOT NULL`,
        studentId,
        tenantId,
      );
      const studentName = `${student.firstName || ''} ${student.lastName || ''}`.trim();
      for (const g of guardianRows || []) {
        await this.notifications
          .create({
            tenantId,
            recipientId: g.userId,
            type: 'CERTIFICATE_GENERATED',
            title: 'Certificat de scolarité disponible',
            body:
              studentName
                ? `Le certificat de scolarité de ${studentName} est disponible dans Documents.`
                : 'Un certificat de scolarité est disponible dans Documents.',
            priority: 'HIGH',
            data: { studentId, documentId: document.id },
            relatedEntityType: 'StudentDocument',
            relatedEntityId: document.id,
          })
          .catch((e: any) =>
            this.logger.warn(`Notification parent échouée: ${e?.message}`),
          );
      }
      this.logger.log(
        `Certificat archivé (student ${studentId}, doc ${document.id}) — ${guardianRows?.length || 0} parent(s) notifié(s)`,
      );
    } catch (e: any) {
      this.logger.warn(`Notifications parents impossibles: ${e?.message}`);
    }

    return { success: true, document };
  }

  /**
   * GET /students/:studentId/certificates
   * Liste des certificats de scolarité archivés (administration).
   */
  @Get(':studentId/certificates')
  @Roles(...CERTIFICATE_ROLES)
  async listCertificates(
    @Param('studentId', new ParseUUIDPipe({ version: '4' })) studentId: string,
    @TenantId() tenantId: string,
  ) {
    const rows = await this.prisma.studentDocument.findMany({
      where: { studentId, tenantId, documentType: 'SCHOOL_CERTIFICATE' },
      orderBy: { createdAt: 'desc' },
      take: 50,
    });
    return { success: true, items: rows };
  }
}
