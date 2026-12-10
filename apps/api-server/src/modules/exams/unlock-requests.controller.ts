import { Controller, Get, Post, Body, Param, Query, UseGuards, Patch, NotFoundException, BadRequestException } from '@nestjs/common';
import { JwtAuthGuard } from '../../auth/guards/jwt-auth.guard';
import { RolesGuard } from '../../auth/guards/roles.guard';
import { PermissionsGuard } from '../../auth/guards/permissions.guard';
import { TenantId } from '../../common/decorators/tenant-id.decorator';
import { AcademicYearId } from '../../common/decorators/academic-year-id.decorator';
import { UserId } from '../../auth/decorators/user-id.decorator';
import { Permissions } from '../../auth/decorators/permissions.decorator';
import { PrismaService } from '../../database/prisma.service';

/**
 * ============================================================================
 * UNLOCK REQUESTS CONTROLLER - MODULE EXAMEN
 * ============================================================================
 *
 * Gestion des demandes de déverrouillage d'évaluations :
 *   - Un enseignant soumet une demande quand il veut modifier des notes
 *     déjà soumises/validées.
 *   - La direction (DIRECTOR/PROMOTER/ADMIN) voit les demandes dans un TABLEAU
 *     (même présentation que « Saisie des notes » — bande déroulable) et peut
 *     approuver (l'évaluation repasse en OPEN_FOR_GRADING) ou les rejeter,
 *     individuellement OU EN MASSE (« Déverrouiller tout » / « Rejeter tout »),
 *     toujours de façon SÉQUENTIELLE.
 *   - La colonne « Enseignant » affiche le nom de l'enseignant à qui la classe
 *     a été AFFECTÉE (teacher_class_assignments), pas le user connecté.
 *
 * Endpoints :
 *   GET    /                                   — liste filtrée (par statut, classe, niveau)
 *   POST   /                                   — créer une demande (ouvert aux enseignants)
 *   POST   /bulk-approve                       — TOUT déverrouiller (séquentiel)
 *   POST   /bulk-reject                        — TOUT rejeter (séquentiel, motif requis)
 *   GET    /:id                                — détail d'une demande
 *   PATCH  /:id/approve                        — approuver (réouvre l'évaluation)
 *   PATCH  /:id/reject                         — rejeter (avec motif)
 * ============================================================================
 */
@Controller('institutional-exams/unlock-requests')
@UseGuards(JwtAuthGuard, RolesGuard, PermissionsGuard)
export class UnlockRequestsController {
  constructor(private readonly prisma: PrismaService) {}

  /**
   * Trace d'audit académique fire-and-forget (onglet Audit du module) —
   * même principe que EvaluationsService.traceAudit : ne JAMAIS bloquer
   * l'opération métier.
   */
  private traceAudit(
    tenantId: string,
    action: string,
    requestId: string,
    evaluationId: string | null,
    details: Record<string, any>,
    performedById?: string,
  ) {
    this.prisma
      .$queryRawUnsafe(
        `INSERT INTO academic_audit_logs (
           id, "tenantId", "entityType", "entityId", action,
           "newValue", "performedById", "createdAt"
         ) VALUES (
           gen_random_uuid(), $1, 'EVALUATION_UNLOCK_REQUEST', $2, $3,
           $4::jsonb, $5, NOW()
         )`,
        tenantId,
        requestId,
        action,
        JSON.stringify({ evaluationId, ...details }),
        performedById ?? null,
      )
      .catch((e: any) =>
        console.warn(`[AcademicAudit] échec log ${action} req=${requestId}: ${e?.message}`));
  }

  /**
   * ⭐ 2026-12-10 — Colonnes « granulaires » (studentIds/subjectIds/
   * studentNames/subjectNames). Elles sont ajoutées par le script de
   * migration idempotent `scripts/migrate-unlock-requests-granular.mjs`.
   * Pour rester robuste même si la migration n'a pas encore été exécutée
   * en production, on teste leur présence UNE fois puis on met en cache.
   */
  private granularColumnsChecked = false;
  private granularColumnsPresent = false;

  private async ensureGranularColumns(): Promise<boolean> {
    if (this.granularColumnsChecked) return this.granularColumnsPresent;
    this.granularColumnsChecked = true;
    try {
      const cols = await this.prisma.$queryRawUnsafe<{ column_name: string }[]>(
        `SELECT column_name FROM information_schema.columns
         WHERE table_name = 'evaluation_unlock_requests'
           AND column_name IN ('studentIds','subjectIds','studentNames','subjectNames')`,
      );
      this.granularColumnsPresent =
        Array.isArray(cols) && (cols as any[]).length >= 4;
    } catch {
      this.granularColumnsPresent = false;
    }
    return this.granularColumnsPresent;
  }

  /**
   * Liste des demandes de déverrouillage.
   * Filtres supportés : status, classId, schoolLevelId, academicYearId, language.
   */
  @Get()
  @Permissions('exams.read')
  async findAll(
    @TenantId() tenantId: string,
    @AcademicYearId() academicYearId: string,
    @Query() filters: any,
  ) {
    // Colonnes granulaires présentes ? (cache interne, dégradation propre)
    const granular = await this.ensureGranularColumns();

    // ⭐ V10b — Construction paramétrée propre (plus de positions calculées) :
    // isole par niveau (schoolLevelId) ET piste linguistique (language) —
    // les sections EN partagent le schoolLevelId de leur miroir FR.
    // Règle linguistique : FR = classes FR + classes non marquées (historique),
    // EN = classes EN marquées uniquement.
    //
    // ⭐ FIX 2026-12-10 — « Rien n'apparaît dans l'onglet déverrouillage » :
    //   les demandes créées AVANT la résolution du niveau portent
    //   schoolLevelId = NULL (la table evaluations n'a PAS de colonne
    //   schoolLevelId — le contrôleur evaluations.controller.ts insérait
    //   donc toujours NULL). Avec le filtre strict ur."schoolLevelId" = $i,
    //   ces lignes étaient invisibles pour le directeur. On accepte désormais
    //   : niveau explicite sur la demande OU (NULL sur la demande ET niveau
    //   de la classe rattachée) — les vieilles demandes redeviennent visibles.
    const params: any[] = [tenantId];
    let whereSql = `WHERE ur."tenantId" = $1`;
    const push = (value: any, fragment: (idx: number) => string) => {
      params.push(value);
      whereSql += ` AND ${fragment(params.length)}`;
    };

    if (filters.status) push(filters.status, (i) => `ur.status = $${i}`);
    if (filters.classId) push(filters.classId, (i) => `ur."classId" = $${i}`);
    if (filters.schoolLevelId) {
      push(
        filters.schoolLevelId,
        (i) => `(ur."schoolLevelId" = $${i} OR (ur."schoolLevelId" IS NULL AND c."schoolLevelId" = $${i}))`,
      );
    }
    if (academicYearId) push(academicYearId, (i) => `e."academicYearId" = $${i}`);
    if (filters.language) {
      const lang = String(filters.language).toUpperCase();
      const frUnmarked = lang === 'FR' ? `OR (c."language" IS NULL AND atr.code IS NULL)` : '';
      push(lang, (i) => `(
        c."language" = $${i}::text
        OR atr.code = $${i}::text
        ${frUnmarked}
      )`);
    }

    const requests = await this.prisma.$queryRawUnsafe(`
      SELECT
        ur.id, ur."tenantId", ur."evaluationId", ur."requestedById", ur."classId",
        ur."subjectId", ur."periodId", ur."schoolLevelId", ur.reason, ur.status,
        ur."reviewedById", ur."reviewedAt", ur."reviewComment",
        ur."createdAt", ur."updatedAt"
        ${granular ? `,
        ur."studentIds", ur."subjectIds", ur."studentNames", ur."subjectNames"` : ''},
        e.title AS "evaluationTitle",
        e.status AS "evaluationStatus",
        e."evaluationDate",
        c.name AS "className",
        s.name AS "subjectName",
        et.code AS "evaluationTypeCode",
        et.name AS "evaluationTypeName",
        sl.code AS "schoolLevelCode",
        sl.name AS "schoolLevelName",
        ap.name AS "periodName",
        u_req."firstName" AS "requestedByFirstName",
        u_req."lastName" AS "requestedByLastName",
        u_req.email AS "requestedByEmail",
        u_rev."firstName" AS "reviewedByFirstName",
        u_rev."lastName" AS "reviewedByLastName",
        atch."assignedTeacherFirstName",
        atch."assignedTeacherLastName"
      FROM evaluation_unlock_requests ur
      LEFT JOIN evaluations e ON e.id = ur."evaluationId"
      LEFT JOIN classes c ON c.id = ur."classId"
      LEFT JOIN academic_tracks atr ON atr.id = c."academicTrackId"
      LEFT JOIN subjects s ON s.id = ur."subjectId"
      LEFT JOIN evaluation_types et ON et.id = e."evaluationTypeId"
      LEFT JOIN school_levels sl ON sl.id = ur."schoolLevelId"
      LEFT JOIN academic_periods ap ON ap.id = ur."periodId"
      LEFT JOIN users u_req ON u_req.id = ur."requestedById"
      LEFT JOIN users u_rev ON u_rev.id = ur."reviewedById"
      LEFT JOIN LATERAL (
        -- ⭐ 2026-12-10 — Colonne « Enseignant » : le nom de l'enseignant À QUI
        -- LA CLASSE A ÉTÉ AFFECTÉE (teacher_class_assignments) et non le user
        -- connecté ni le simple demandeur. Priorité : (1) l'affectation de la
        -- matière de la demande, (2) l'affectation de l'année scolaire de
        -- l'évaluation, (3) l'affectation la plus récente.
        SELECT t."firstName" AS "assignedTeacherFirstName",
               t."lastName" AS "assignedTeacherLastName"
        FROM teacher_class_assignments tca
        JOIN teachers t ON t.id = tca."teacherId"
        LEFT JOIN class_subjects cs ON cs.id = tca."classSubjectId"
        WHERE tca."classId" = ur."classId"
          AND tca."tenantId" = ur."tenantId"
        ORDER BY
          (cs."subjectId" = ur."subjectId") DESC NULLS LAST,
          (tca."academicYearId" = e."academicYearId") DESC NULLS LAST,
          tca."createdAt" DESC
        LIMIT 1
      ) atch ON true
      ${whereSql}
      ORDER BY ur."createdAt" DESC
      LIMIT 200
    `, ...params);

    return requests;
  }

  /**
   * ⭐ 2026-12-10 — TOUT DÉVERROUILLER (bouton « Déverrouiller tout »).
   * Traite les demandes UNE PAR UNE, DANS L'ORDRE (traitement séquentiel —
   * jamais Promise.all) : pour chaque demande PENDING → statut APPROVED +
   * réouverture de l'évaluation (OPEN_FOR_GRADING) pour permettre à
   * l'enseignant de corriger ses notes.
   * Body : { ids: string[], reviewComment? }
   */
  @Post('bulk-approve')
  @Permissions('exams.validate')
  async bulkApprove(
    @TenantId() tenantId: string,
    @UserId() userId: string,
    @Body() body: { ids?: string[]; reviewComment?: string },
  ) {
    const ids = Array.isArray(body?.ids)
      ? body.ids.filter((x) => typeof x === 'string' && x.length > 0)
      : [];
    if (ids.length === 0) {
      throw new BadRequestException('ids requis (au moins une demande)');
    }

    const approved: string[] = [];
    const skipped: Array<{ id: string; reason: string }> = [];
    const failed: Array<{ id: string; error: string }> = [];

    for (const id of ids) {
      try {
        const requests = await this.prisma.$queryRawUnsafe(
          `SELECT id, "evaluationId", status FROM evaluation_unlock_requests
           WHERE id = $1 AND "tenantId" = $2`,
          id,
          tenantId,
        );
        if (!Array.isArray(requests) || requests.length === 0) {
          skipped.push({ id, reason: 'NOT_FOUND' });
          continue;
        }
        const req = requests[0] as any;
        if (req.status !== 'PENDING') {
          skipped.push({ id, reason: `STATUS_${req.status}` });
          continue;
        }

        await this.prisma.$queryRawUnsafe(
          `UPDATE evaluation_unlock_requests
           SET status = 'APPROVED', "reviewedById" = $1, "reviewedAt" = NOW(),
               "reviewComment" = $2, "updatedAt" = NOW()
           WHERE id = $3`,
          userId,
          body.reviewComment?.trim() || null,
          id,
        );
        await this.prisma.$queryRawUnsafe(
          `UPDATE evaluations
           SET status = 'OPEN_FOR_GRADING', "updatedAt" = NOW()
           WHERE id = $1`,
          req.evaluationId,
        );
        // Audit — trace du déverrouillage groupé (même principe que l'unitaire).
        this.traceAudit(tenantId, 'UNLOCK_REQUEST_BULK_APPROVED', id, req.evaluationId, {
          reviewComment: body.reviewComment?.trim() || null,
          reopenedStatus: 'OPEN_FOR_GRADING',
          bulk: true,
        }, userId);
        approved.push(id);
      } catch (e: any) {
        failed.push({ id, error: e?.message || 'ERREUR_INCONNUE' });
      }
    }

    return {
      success: failed.length === 0,
      approvedCount: approved.length,
      skippedCount: skipped.length,
      failedCount: failed.length,
      approved,
      skipped,
      failed,
    };
  }

  /**
   * ⭐ 2026-12-10 — TOUT REJETER (bouton « Rejeter tout »).
   * Traitement séquentiel, dans l'ordre ; motif obligatoire (min 5 caractères),
   * appliqué à chaque demande rejetée. Aucune évaluation n'est réouverte.
   * Body : { ids: string[], reviewComment }
   */
  @Post('bulk-reject')
  @Permissions('exams.validate')
  async bulkReject(
    @TenantId() tenantId: string,
    @UserId() userId: string,
    @Body() body: { ids?: string[]; reviewComment?: string },
  ) {
    if (!body?.reviewComment || body.reviewComment.trim().length < 5) {
      throw new BadRequestException('reviewComment requis (min 5 caractères)');
    }
    const ids = Array.isArray(body?.ids)
      ? body.ids.filter((x) => typeof x === 'string' && x.length > 0)
      : [];
    if (ids.length === 0) {
      throw new BadRequestException('ids requis (au moins une demande)');
    }

    const rejected: string[] = [];
    const skipped: Array<{ id: string; reason: string }> = [];
    const failed: Array<{ id: string; error: string }> = [];

    for (const id of ids) {
      try {
        const requests = await this.prisma.$queryRawUnsafe(
          `SELECT id, status FROM evaluation_unlock_requests
           WHERE id = $1 AND "tenantId" = $2`,
          id,
          tenantId,
        );
        if (!Array.isArray(requests) || requests.length === 0) {
          skipped.push({ id, reason: 'NOT_FOUND' });
          continue;
        }
        const req = requests[0] as any;
        if (req.status !== 'PENDING') {
          skipped.push({ id, reason: `STATUS_${req.status}` });
          continue;
        }

        await this.prisma.$queryRawUnsafe(
          `UPDATE evaluation_unlock_requests
           SET status = 'REJECTED', "reviewedById" = $1, "reviewedAt" = NOW(),
               "reviewComment" = $2, "updatedAt" = NOW()
           WHERE id = $3`,
          userId,
          body.reviewComment.trim(),
          id,
        );
        // Audit — trace du rejet groupé (même principe que l'unitaire).
        this.traceAudit(tenantId, 'UNLOCK_REQUEST_BULK_REJECTED', id, null, {
          reviewComment: body.reviewComment.trim(),
          bulk: true,
        }, userId);
        rejected.push(id);
      } catch (e: any) {
        failed.push({ id, error: e?.message || 'ERREUR_INCONNUE' });
      }
    }

    return {
      success: failed.length === 0,
      rejectedCount: rejected.length,
      skippedCount: skipped.length,
      failedCount: failed.length,
      rejected,
      skipped,
      failed,
    };
  }

  /**
   * Détail d'une demande.
   */
  @Get(':id')
  @Permissions('exams.read')
  async findOne(@Param('id') id: string, @TenantId() tenantId: string) {
    const requests = await this.prisma.$queryRawUnsafe(`
      SELECT
        ur.*, e.title AS "evaluationTitle", e.status AS "evaluationStatus",
        c.name AS "className", s.name AS "subjectName",
        et.code AS "evaluationTypeCode", et.name AS "evaluationTypeName"
      FROM evaluation_unlock_requests ur
      LEFT JOIN evaluations e ON e.id = ur."evaluationId"
      LEFT JOIN classes c ON c.id = ur."classId"
      LEFT JOIN subjects s ON s.id = ur."subjectId"
      LEFT JOIN evaluation_types et ON et.id = e."evaluationTypeId"
      WHERE ur.id = $1 AND ur."tenantId" = $2
    `, id, tenantId);

    if (!Array.isArray(requests) || requests.length === 0) {
      throw new NotFoundException('Demande non trouvée');
    }
    return requests[0];
  }

  /**
   * Crée une demande de déverrouillage.
   * Body : { evaluationId, reason, classId?, subjectId?, periodId?, schoolLevelId? }
   */
  @Post()
  @Permissions('exams.manage')
  async create(
    @TenantId() tenantId: string,
    @UserId() userId: string,
    @Body() body: any,
  ) {
    if (!body.evaluationId) throw new BadRequestException('evaluationId requis');
    if (!body.reason || body.reason.trim().length < 10) {
      throw new BadRequestException('reason requis (min 10 caractères)');
    }

    // Récupérer l'évaluation pour les infos contexte
    const evals = await this.prisma.$queryRawUnsafe(`
      SELECT id, "classId", "subjectId", "periodId", "academicYearId", status
      FROM evaluations WHERE id = $1 AND "tenantId" = $2
    `, body.evaluationId, tenantId);

    if (!Array.isArray(evals) || evals.length === 0) {
      throw new NotFoundException('Évaluation non trouvée');
    }
    const ev = evals[0] as any;

    // ⭐ FIX 2026-12-10 — Résoudre le niveau scolaire depuis la CLASSE
    // (la table evaluations n'a pas de colonne schoolLevelId ; sans cela,
    // la demande était créée avec schoolLevelId = NULL et disparaissait
    // du filtrage par niveau côté direction).
    let schoolLevelId: string | null = body.schoolLevelId || null;
    if (!schoolLevelId && ev.classId) {
      try {
        const cls = await this.prisma.$queryRawUnsafe(
          `SELECT "schoolLevelId" FROM classes WHERE id = $1 LIMIT 1`,
          ev.classId,
        );
        if (Array.isArray(cls) && cls.length > 0) {
          schoolLevelId = (cls[0] as any).schoolLevelId || null;
        }
      } catch {
        schoolLevelId = null;
      }
    }

    // Vérifier qu'il n'y a pas déjà une demande PENDING pour cette évaluation
    const existing = await this.prisma.$queryRawUnsafe(`
      SELECT id, status FROM evaluation_unlock_requests
      WHERE "evaluationId" = $1 AND "tenantId" = $2 AND status = 'PENDING'
      LIMIT 1
    `, body.evaluationId, tenantId);

    if (Array.isArray(existing) && existing.length > 0) {
      return {
        success: false,
        message: 'Une demande de déverrouillage est déjà en attente pour cette évaluation',
        existingRequestId: existing[0].id,
      };
    }

    // Créer la demande
    const granular = await this.ensureGranularColumns();
    const insertSql = granular
      ? `INSERT INTO evaluation_unlock_requests (
          id, "tenantId", "evaluationId", "requestedById",
          "classId", "subjectId", "periodId", "schoolLevelId",
          "studentIds", "subjectIds", "studentNames", "subjectNames",
          reason, status, "createdAt", "updatedAt"
        ) VALUES (
          gen_random_uuid(), $1, $2, $3, $4, $5, $6, $7,
          $8::jsonb, $9::jsonb, $10, $11,
          $12, 'PENDING', NOW(), NOW()
        ) RETURNING id`
      : `INSERT INTO evaluation_unlock_requests (
          id, "tenantId", "evaluationId", "requestedById",
          "classId", "subjectId", "periodId", "schoolLevelId",
          reason, status, "createdAt", "updatedAt"
        ) VALUES (
          gen_random_uuid(), $1, $2, $3, $4, $5, $6, $7,
          $8, 'PENDING', NOW(), NOW()
        ) RETURNING id`;

    const created = await this.prisma.$queryRawUnsafe(
      insertSql,
      tenantId,
      body.evaluationId,
      userId,
      body.classId || ev.classId,
      body.subjectId || ev.subjectId,
      body.periodId || ev.periodId,
      schoolLevelId,
      ...(granular
        ? [
            JSON.stringify(Array.isArray(body.studentIds) ? body.studentIds : []),
            JSON.stringify(Array.isArray(body.subjectIds) ? body.subjectIds : []),
            body.studentNames || null,
            body.subjectNames || null,
          ]
        : []),
      body.reason.trim(),
    );

    return {
      success: true,
      message: 'Demande de déverrouillage envoyée à l\'administration',
      requestId: Array.isArray(created) && created.length > 0 ? created[0].id : null,
    };
  }
  /**
   * Approuver une demande — repasse l'évaluation en OPEN_FOR_GRADING.
   */
  @Patch(':id/approve')
  @Permissions('exams.validate')
  async approve(
    @Param('id') id: string,
    @TenantId() tenantId: string,
    @UserId() userId: string,
    @Body() body: { reviewComment?: string },
  ) {
    // Vérifier que la demande existe et est PENDING
    const requests = await this.prisma.$queryRawUnsafe(`
      SELECT id, "evaluationId", status FROM evaluation_unlock_requests
      WHERE id = $1 AND "tenantId" = $2
    `, id, tenantId);

    if (!Array.isArray(requests) || requests.length === 0) {
      throw new NotFoundException('Demande non trouvée');
    }
    const req = requests[0] as any;
    if (req.status !== 'PENDING') {
      throw new BadRequestException(`La demande n'est plus en attente (statut actuel: ${req.status})`);
    }

    // Marquer la demande comme APPROVED
    await this.prisma.$queryRawUnsafe(`
      UPDATE evaluation_unlock_requests
      SET status = 'APPROVED', "reviewedById" = $1, "reviewedAt" = NOW(),
          "reviewComment" = $2, "updatedAt" = NOW()
      WHERE id = $3
    `, userId, body.reviewComment || null, id);

    // Repasser l'évaluation en OPEN_FOR_GRADING pour permettre la modification
    await this.prisma.$queryRawUnsafe(`
      UPDATE evaluations
      SET status = 'OPEN_FOR_GRADING', "updatedAt" = NOW()
      WHERE id = $1
    `, req.evaluationId);

    // Audit — l'onglet Audit du module garde la trace du déverrouillage.
    this.traceAudit(tenantId, 'UNLOCK_REQUEST_APPROVED', id, req.evaluationId, {
      reviewComment: body.reviewComment || null,
      reopenedStatus: 'OPEN_FOR_GRADING',
    }, userId);

    // ⭐ Notification à l'enseignant (remplace l'ancien TODO) : la cloche
    //    NotificationService est alimentée fire-and-forget — si elle échoue,
    //    l'approbation reste valide.
    const notif = await this.prisma.$queryRawUnsafe(`
      SELECT "requestedById", "classId" FROM evaluation_unlock_requests
      WHERE id = $1
    `, id).catch(() => null);
    const requestedById =
      Array.isArray(notif) && notif.length > 0 ? (notif[0] as any).requestedById : null;
    if (requestedById) {
      // Cloche in-app (table in_app_notifications — modèle InAppNotification).
      this.prisma
        .$queryRawUnsafe(
          `INSERT INTO in_app_notifications (
             id, "tenantId", "recipientId", type, title, body,
             priority, "relatedEntityType", "relatedEntityId", "isRead", "createdAt"
           ) VALUES (
             gen_random_uuid(), $1, $2, 'EXAM_UNLOCK_APPROVED', $3, $4,
             'HIGH', 'Evaluation', $5, false, NOW()
           )`,
          tenantId,
          requestedById,
          'Demande de déverrouillage approuvée',
          'Votre demande de déverrouillage a été approuvée — vous pouvez maintenant corriger les notes de cette évaluation.',
          req.evaluationId ?? null,
        )
        .catch(() => { /* silencieux */ });
    }

    return {
      success: true,
      message: 'Demande approuvée — l\'évaluation est maintenant modifiable',
      evaluationId: req.evaluationId,
    };
  }

  /**
   * Rejeter une demande.
   */
  @Patch(':id/reject')
  @Permissions('exams.validate')
  async reject(
    @Param('id') id: string,
    @TenantId() tenantId: string,
    @UserId() userId: string,
    @Body() body: { reviewComment: string },
  ) {
    if (!body.reviewComment || body.reviewComment.trim().length < 5) {
      throw new BadRequestException('reviewComment requis (min 5 caractères)');
    }

    const requests = await this.prisma.$queryRawUnsafe(`
      SELECT id, status, "requestedById", "evaluationId" FROM evaluation_unlock_requests
      WHERE id = $1 AND "tenantId" = $2
    `, id, tenantId);

    if (!Array.isArray(requests) || requests.length === 0) {
      throw new NotFoundException('Demande non trouvée');
    }
    const req = requests[0] as any;
    if (req.status !== 'PENDING') {
      throw new BadRequestException(`La demande n'est plus en attente (statut actuel: ${req.status})`);
    }

    await this.prisma.$queryRawUnsafe(`
      UPDATE evaluation_unlock_requests
      SET status = 'REJECTED', "reviewedById" = $1, "reviewedAt" = NOW(),
          "reviewComment" = $2, "updatedAt" = NOW()
      WHERE id = $3
    `, userId, body.reviewComment.trim(), id);

    // Audit — motif de rejet tracé pour l'onglet Audit.
    this.traceAudit(tenantId, 'UNLOCK_REQUEST_REJECTED', id, req.evaluationId ?? null, {
      reviewComment: body.reviewComment.trim(),
    }, userId);

    // ⭐ Notification à l'enseignant (remplace l'ancien TODO) — fire-and-forget.
    if (req.requestedById) {
      this.prisma
        .$queryRawUnsafe(
          `INSERT INTO in_app_notifications (
             id, "tenantId", "recipientId", type, title, body,
             priority, "relatedEntityType", "relatedEntityId", "isRead", "createdAt"
           ) VALUES (
             gen_random_uuid(), $1, $2, 'EXAM_UNLOCK_REJECTED', $3, $4,
             'HIGH', 'Evaluation', $5, false, NOW()
           )`,
          tenantId,
          req.requestedById,
          'Demande de déverrouillage rejetée',
          `Votre demande de déverrouillage a été rejetée. Motif : ${body.reviewComment.trim()}`,
          req.evaluationId ?? null,
        )
        .catch(() => { /* silencieux */ });
    }

    return {
      success: true,
      message: 'Demande rejetée — l\'enseignant sera notifié',
    };
  }
}
