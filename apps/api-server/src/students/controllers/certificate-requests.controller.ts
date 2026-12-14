/**
 * ============================================================================
 * CERTIFICATE REQUESTS CONTROLLER — Demandes de certificat de scolarité
 * ============================================================================
 *
 * ⭐ 2026-12-14 (demande promoteur) — Flux PARENT → ÉCOLE :
 *
 *   PARENT (web + mobile, portail parent) :
 *     POST /parent/certificate-requests   { studentId, note? }
 *         → crée une demande PENDING (1 seule active par élève/année) et
 *           notifie l'administration (cloche + sonnerie via le mécanisme
 *           existant : in_app_notifications + polling useNotifications +
 *           playNotificationSound).
 *     GET  /parent/certificate-requests   → suivi des demandes du parent.
 *
 *   ÉCOLE (module élèves → onglet certificats → sous-onglet « Demandes ») :
 *     GET   /students/certificate-requests    → liste (identité parent incluse)
 *     PATCH /students/certificate-requests/:id/process
 *           { status: APPROVED | REJECTED | COMPLETED, rejectionReason?,
 *             documentId? }
 *         → APPROVED  : école accepte → parent notifié (« en préparation »),
 *           l'école ouvre l'interface de génération existante ;
 *         → COMPLETED : certificat livré (documentId = student_documents.id,
 *           le POST /students/:id/certificates a déjà notifié le parent
 *           CERTIFICATE_GENERATED — pas de double notification) ;
 *         → REJECTED  : parent notifié avec le motif.
 * ============================================================================
 */

import {
  Body,
  Controller,
  ConflictException,
  ForbiddenException,
  Get,
  Param,
  ParseUUIDPipe,
  Patch,
  Post,
  UseGuards,
  BadRequestException,
  Logger,
  Query,
} from '@nestjs/common';
import { JwtAuthGuard } from '@/auth/guards/jwt-auth.guard';
import { RolesGuard } from '@/auth/guards/roles.guard';
import { Roles } from '@/auth/decorators/roles.decorator';
import { TenantId } from '@/common/decorators/tenant-id.decorator';
import { CurrentUser } from '@/common/decorators/current-user.decorator';
import { PrismaService } from '../../database/prisma.service';
import { NotificationService } from '../../notifications/notification.service';

// Rôles de gestion (mêmes rôles que la génération de certificats — cf.
// student-certificates.controller.ts CERTIFICATE_ROLES).
export const CERTIFICATE_REQUEST_ROLES = [
  'ADMIN', 'DIRECTOR', 'SCHOOL_ADMIN', 'DIRECTEUR',
  'DIRECTEUR_GENERAL', 'DIRECTEUR_ETABLISSEMENT', 'SUPER_DIRECTOR',
  'PROMOTER', 'PROMOTEUR', 'SCHOOL_OWNER',
  'SECRETARY', 'SECRETAIRE', 'SECRETAIRE_COMPTABLE', 'COMPTABLE',
];

// Rôles destinataires de la notification « demande reçue » (les mêmes + les
// variantes utilisées par notifyAdmissionStaff).
const STAFF_NOTIFICATION_ROLES = [
  ...CERTIFICATE_REQUEST_ROLES,
  'SECRETARY_GENERAL', 'CENSEUR', 'SURVEILLANT_GENERAL',
];

@Controller()
@UseGuards(JwtAuthGuard, RolesGuard)
export class CertificateRequestsController {
  private readonly logger = new Logger(CertificateRequestsController.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly notifications: NotificationService,
  ) {}

  // ═════════════════════════════════════════════════════════════════════════
  // PARENT — créer et suivre ses demandes
  // ═════════════════════════════════════════════════════════════════════════

  /**
   * POST /parent/certificate-requests
   * Le parent demande un certificat de scolarité pour son enfant.
   * Une seule demande active (PENDING/APPROVED) par élève et par année.
   */
  @Post('parent/certificate-requests')
  async createRequest(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Body() body: { studentId?: string; note?: string },
  ) {
    const studentId = (body?.studentId || '').trim();
    if (!studentId) {
      throw new BadRequestException('studentId requis');
    }

    // L'élève appartient-il au parent connecté ? (student_guardians ⨝ guardians)
    const link: any = await this.prisma.$queryRawUnsafe(
      `SELECT sg."studentId", g."id" AS "guardianId"
         FROM "student_guardians" sg
         JOIN "guardians" g ON g."id" = sg."guardianId"
        WHERE sg."studentId" = $1 AND sg."tenantId" = $2
          AND (g."userId" = $3 OR g."email" = $4)
        LIMIT 1`,
      studentId,
      tenantId,
      user?.id,
      user?.email,
    ).catch(() => []);
    if (!link || link.length === 0) {
      throw new ForbiddenException(
        "Cet élève n'est pas rattaché à votre compte parent",
      );
    }
    const guardianId: string | null = link[0].guardianId || null;

    const student: any = await this.prisma.student.findFirst({
      where: { id: studentId, tenantId },
      select: {
        id: true,
        firstName: true,
        lastName: true,
        matricule: true,
        academicYearId: true,
      },
    });
    if (!student) throw new ForbiddenException('Élève introuvable');
    const academicYearId = student.academicYearId;
    if (!academicYearId) {
      throw new BadRequestException(
        "Année scolaire de l'élève introuvable — réessayez plus tard",
      );
    }

    // Anti-doublon : une seule demande active par élève + année.
    const open = await this.prisma.certificateRequest.findFirst({
      where: {
        tenantId,
        studentId,
        academicYearId,
        status: { in: ['PENDING', 'APPROVED'] },
      },
      select: { id: true, status: true },
    });
    if (open) {
      throw new ConflictException(
        open.status === 'PENDING'
          ? "Une demande de certificat est déjà en attente pour cet élève — l'école va la traiter."
          : "Une demande a déjà été approuvée pour cet élève — le certificat arrive.",
      );
    }

    const request = await this.prisma.certificateRequest.create({
      data: {
        tenantId,
        academicYearId,
        studentId,
        requestedByUserId: user?.id,
        guardianId,
        note: (body?.note || '').trim().slice(0, 500) || null,
        status: 'PENDING',
      } as any,
    });

    // Notification administration — fire-and-forget (cloche + SONNERIE via
    // useNotifications côté web, FCM côté mobile).
    const studentName =
      `${student.firstName || ''} ${student.lastName || ''}`.trim();
    try {
      const staff: any = await this.prisma.$queryRawUnsafe(
        `SELECT "id" FROM "users"
          WHERE "tenantId" = $1 AND "role" = ANY($2::text[])
            AND "status" = 'ACTIVE' LIMIT 30`,
        tenantId,
        STAFF_NOTIFICATION_ROLES,
      );
      for (const s of staff || []) {
        await this.notifications
          .create({
            tenantId,
            recipientId: s.id,
            type: 'CERTIFICATE_REQUEST',
            title: 'Demande de certificat de scolarité',
            body: studentName
              ? `${studentName} — demande envoyée par un parent. À traiter dans Élèves → Certificats de scolarité → Demandes.`
              : 'Nouvelle demande de certificat de scolarité à traiter.',
            priority: 'HIGH',
            data: {
              url: '/app/students?tab=certificates&subtab=requests',
              requestId: request.id,
              studentId,
            },
            relatedEntityType: 'CertificateRequest',
            relatedEntityId: request.id,
          })
          .catch((e: any) =>
            this.logger.warn(`Notif staff échouée: ${e?.message}`),
          );
      }
      this.logger.log(
        `Demande certificat ${request.id} (student ${studentId}) — ${(staff || []).length} staff notifié(s)`,
      );
    } catch (e: any) {
      this.logger.warn(`Notifications staff impossibles: ${e?.message}`);
    }

    return { success: true, request };
  }

  /**
   * GET /parent/certificate-requests?academicYearId=Y
   * Demandes de certificat du parent connecté (toutes ses années).
   */
  @Get('parent/certificate-requests')
  async listMyRequests(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Query('academicYearId') academicYearId?: string,
  ) {
    const where: any = { tenantId, requestedByUserId: user?.id };
    if (academicYearId) where.academicYearId = academicYearId;
    const rows = await this.prisma.certificateRequest.findMany({
      where,
      orderBy: { createdAt: 'desc' },
      take: 50,
      select: {
        id: true,
        studentId: true,
        status: true,
        note: true,
        rejectionReason: true,
        documentId: true,
        createdAt: true,
        processedAt: true,
        student: {
          select: {
            id: true,
            firstName: true,
            lastName: true,
            matricule: true,
            classStudents: {
              select: { class: { select: { name: true } } },
              take: 1,
            },
          },
        },
      },
    });
    return {
      success: true,
      items: rows.map((r: any) => ({
        id: r.id,
        studentId: r.studentId,
        status: r.status,
        note: r.note,
        rejectionReason: r.rejectionReason,
        documentId: r.documentId,
        createdAt: r.createdAt,
        processedAt: r.processedAt,
        studentName:
          `${r.student?.firstName || ''} ${r.student?.lastName || ''}`.trim(),
        matricule: r.student?.matricule || null,
        className: r.student?.classStudents?.[0]?.class?.name || null,
      })),
    };
  }

  // ═════════════════════════════════════════════════════════════════════════
  // ÉCOLE — liste et traitement des demandes
  // ═════════════════════════════════════════════════════════════════════════

  /**
   * GET /students/certificate-requests?academicYearId=Y&status=PENDING
   * Demandes reçues par l'école (identité du parent incluse).
   */
  @Get('students/certificate-requests')
  @Roles(...CERTIFICATE_REQUEST_ROLES)
  async listRequests(
    @TenantId() tenantId: string,
    @Query('academicYearId') academicYearId?: string,
    @Query('status') status?: string,
  ) {
    const where: any = { tenantId };
    if (academicYearId) where.academicYearId = academicYearId;
    if (status && ['PENDING', 'APPROVED', 'REJECTED', 'COMPLETED'].includes(status)) {
      where.status = status;
    }
    const rows: any = await this.prisma.$queryRawUnsafe(
      `SELECT cr."id", cr."studentId", cr."status", cr."note",
              cr."rejectionReason", cr."documentId",
              cr."createdAt"::text AS "createdAt",
              cr."processedAt"::text AS "processedAt",
              s."firstName" AS "studentFirstName",
              s."lastName" AS "studentLastName",
              s."matricule" AS "matricule",
              (SELECT c."name" FROM "class_students" cs
                 JOIN "classes" c ON c."id" = cs."classId"
                WHERE cs."studentId" = s."id"
                ORDER BY cs."enrollmentDate" DESC LIMIT 1) AS "className",
              g."firstName" AS "parentFirstName",
              g."lastName" AS "parentLastName",
              g."email" AS "parentEmail",
              g."phone" AS "parentPhone",
              u."email" AS "parentAccountEmail"
         FROM "certificate_requests" cr
         JOIN "students" s ON s."id" = cr."studentId"
         LEFT JOIN "guardians" g ON g."id" = cr."guardianId"
         LEFT JOIN "users" u ON u."id" = cr."requestedByUserId"
        WHERE cr."tenantId" = $1
          AND ($2::text IS NULL OR cr."academicYearId" = $2)
          AND ($3::text IS NULL OR cr."status" = $3)
        ORDER BY cr."createdAt" DESC
        LIMIT 100`,
      tenantId,
      academicYearId || null,
      status || null,
    ).catch(() => []);

    return { success: true, items: rows || [] };
  }

  /**
   * PATCH /students/certificate-requests/:id/process
   * Traitement de la demande par l'école :
   *   APPROVED  → parent notifié « en préparation » ;
   *   COMPLETED → certificat livré (documentId du student_documents créé par
   *               le flux existant — le parent a déjà reçu CERTIFICATE_GENERATED) ;
   *   REJECTED  → parent notifié avec le motif.
   */
  @Patch('students/certificate-requests/:id/process')
  @Roles(...CERTIFICATE_REQUEST_ROLES)
  async processRequest(
    @Param('id', new ParseUUIDPipe({ version: '4' })) id: string,
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Body() body: { status?: string; rejectionReason?: string; documentId?: string },
  ) {
    const status = (body?.status || '').toUpperCase();
    if (!['APPROVED', 'REJECTED', 'COMPLETED'].includes(status)) {
      throw new BadRequestException(
        'status doit valoir APPROVED, REJECTED ou COMPLETED',
      );
    }
    if (status === 'REJECTED' && !(body?.rejectionReason || '').trim()) {
      throw new BadRequestException('rejectionReason requis pour un refus');
    }

    const request = await this.prisma.certificateRequest.findFirst({
      where: { id, tenantId },
    });
    if (!request) throw new ForbiddenException('Demande introuvable');

    const updated = await this.prisma.certificateRequest.update({
      where: { id },
      data: {
        status,
        processedBy: user?.id || null,
        processedAt: new Date(),
        rejectionReason:
          status === 'REJECTED'
            ? (body?.rejectionReason || '').trim().slice(0, 500)
            : null,
        documentId: status === 'COMPLETED' ? body?.documentId || request.documentId : request.documentId,
      } as any,
    });

    // Notification du parent demandeur — fire-and-forget.
    try {
      const student: any = await this.prisma.student.findFirst({
        where: { id: request.studentId },
        select: { firstName: true, lastName: true },
      });
      const studentName =
        `${student?.firstName || ''} ${student?.lastName || ''}`.trim();
      const titles: Record<string, string> = {
        APPROVED: 'Demande de certificat approuvée',
        REJECTED: 'Demande de certificat refusée',
        COMPLETED: 'Certificat de scolarité livré',
      };
      const bodies: Record<string, string> = {
        APPROVED: studentName
          ? `L'école a approuvé votre demande pour ${studentName} — le certificat arrive dans Documents.`
          : "L'école a approuvé votre demande — le certificat arrive dans Documents.",
        REJECTED: studentName
          ? `Votre demande pour ${studentName} a été refusée : ${updated.rejectionReason}`
          : `Votre demande a été refusée : ${updated.rejectionReason}`,
        COMPLETED: studentName
          ? `Le certificat de scolarité de ${studentName} est disponible dans Documents (visualiser + télécharger le PDF).`
          : 'Le certificat de scolarité est disponible dans Documents.',
      };
      if (request.requestedByUserId) {
        await this.notifications
          .create({
            tenantId,
            recipientId: request.requestedByUserId,
            type: status === 'COMPLETED'
              ? 'CERTIFICATE_GENERATED'
              : `CERTIFICATE_REQUEST_${status}`,
            title: titles[status],
            body: bodies[status],
            priority: 'HIGH',
            data: {
              studentId: request.studentId,
              requestId: request.id,
              documentId: updated.documentId || undefined,
              url: '/app/parent/documents',
            },
            relatedEntityType: 'CertificateRequest',
            relatedEntityId: request.id,
          })
          .catch((e: any) =>
            this.logger.warn(`Notif parent échouée: ${e?.message}`),
          );
      }
    } catch (e: any) {
      this.logger.warn(`Notification parent impossible: ${e?.message}`);
    }

    return { success: true, request: updated };
  }
}
