import {
  Controller, Get, Post, Patch, Param, Query, Body,
  UseGuards, Res, ForbiddenException, Headers, NotFoundException,
  BadRequestException, Logger,
} from '@nestjs/common';
import { BulletinsService } from './services/bulletins.service';
import { BulletinPdfService } from './services/bulletin-pdf.service';
import { PrismaService } from '../../database/prisma.service';
// ⭐ 2026-09-16 — Cachets (circulaire nominatif + rectangulaire) et signature
//    du directeur appliqués automatiquement sur TOUS les bulletins.
import { DocumentSealsService } from '../../settings/services/document-seals.service';
// ⭐ 2026-11-23 — Archivage des bulletins PDF (R2/S3 → URL publique) pour
//    l'envoi WhatsApp aux parents + téléchargement depuis le portail parent.
import { StorageService } from '../../common/services/storage.service';
// ⭐ WhatsApp Cloud API — envoi direct par l'API officielle de Meta (CDC YEHI OR Tech §5/§10)
import { WhatsAppCloudService } from '../../communication/services/whatsapp-cloud.service';
import { Response } from 'express';
import { JwtAuthGuard } from '../../auth/guards/jwt-auth.guard';
import { RolesGuard } from '../../auth/guards/roles.guard';
import { PermissionsGuard } from '../../auth/guards/permissions.guard';
import { Permissions } from '../../auth/decorators/permissions.decorator';
// ⭐ 2026-11-23 — Partage WhatsApp des bulletins : route publique /bulletin/[token]
//    (repli quand l'archive R2/S3 est indisponible).
import { Public } from '../../auth/decorators/public.decorator';
import { TenantId } from '../../common/decorators/tenant-id.decorator';
import { AcademicYearId } from '../../common/decorators/academic-year-id.decorator';
import { UserId } from '../../auth/decorators/user-id.decorator';
import { CurrentUser } from '../../common/decorators/current-user.decorator';
// ⭐ 2026-11-23 — Identité secondaire : helper partagé (écoles combinées).
import { resolveLevelIdentityOverlay, applyLevelIdentityOverlay } from '../../common/context/resolve-level-identity';
import * as crypto from 'crypto';

@Controller('institutional-exams/bulletins')
@UseGuards(JwtAuthGuard, RolesGuard, PermissionsGuard)
export class BulletinsController {
  // ⭐ 2026-12-20 (1.0.136) — logger manquant (envoi groupé Cloud) : la classe
  //    utilisait this.logger sans le déclarer — build Railway cassé.
  private readonly logger = new Logger(BulletinsController.name);
  // ============================================================================
  // ⭐ 2026-12-18 — ATTRIBUTION DES MOIS DES ÉVALUATIONS (miroir web
  // lib/evaluation-labels.ts) : le mois d'une évaluation = mois de sa DATE
  // DE FIN (une évaluation du mois de novembre peut démarrer le 30 octobre),
  // et deux évaluations mensuelles d'une même famille (EM/INT/DS/EN) d'un
  // même scope (classe × période) ne partagent jamais un mois — la 2e est
  // poussée au mois suivant (1re éval = octobre ⇒ 2e = novembre).
  // ============================================================================
  private static readonly EVAL_MONTHS_FR = [
    'janvier', 'février', 'mars', 'avril', 'mai', 'juin',
    'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre',
  ];
  private static readonly EVAL_MONTHS_EN = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];
  /** Familles d'évaluations mensuelles (ordre canonique interne). */
  private static readonly EVAL_FAMILIES: Array<{ family: string; codes: string[] }> = [
    { family: 'EM', codes: ['EM1', 'EM2', 'EM3', 'EM4', 'EC', 'EP'] },
    { family: 'INT', codes: ['INT1', 'INT2', 'IE1', 'IE2'] },
    { family: 'DS', codes: ['DS1', 'DS2'] },
    { family: 'EN', codes: ['FIRST_CA', 'FCA', 'SECOND_CA', 'SCA', 'EXAM', 'EXAMINATION'] },
  ];

  constructor(
    private readonly bulletinsService: BulletinsService,
    private readonly pdfService: BulletinPdfService,
    private readonly prisma: PrismaService,
    private readonly documentSealsService: DocumentSealsService,
    private readonly storageService: StorageService,
    private readonly whatsappCloudService: WhatsAppCloudService,
  ) {}

  // ═══════════════════════════════════════════════════════════════════════
  // ⭐ LOT 226 — ENVOI GROUPÉ BULLETINS : REGISTRE DE JOBS EN MÉMOIRE
  //
  // Exigence promoteur (21/12) : pendant l'envoi groupé, la barre de
  // progression doit montrer un pourcentage en temps réel ; à la fin, le
  // bilan doit distinguer les bulletins RÉELLEMENT envoyés des numéros
  // détectés HORS WhatsApp (pré-check contacts Meta + registre
  // whatsapp_invalid_numbers — même détection que l'onglet dédié).
  //
  // Le POST crée le job et rend la main immédiatement (jobId) ; la boucle
  // d'arrière-plan met à jour ce registre ; le GET progress/:jobId (front
  // web + mobile) poll toutes les ~1,5 s et affiche barre + pourcentage +
  // bilan final. Durée de vie : 2 h (purge opportuniste).
  // ═══════════════════════════════════════════════════════════════════════

  private groupSendJobs = new Map<
    string,
    {
      jobId: string;
      tenantId: string;
      kind: string;
      label: string;
      total: number;
      processed: number;
      sent: number;
      failed: number;
      invalid: Array<{ phone: string; studentName: string; parentName: string | null; detail?: string }>;
      failedDetails: Array<{ studentName: string; error: string }>;
      excludedNoPhone: Array<{ studentId: string; studentName: string; parentName: string | null }>;
      // ⭐ 2026-12-29 — RATTRAPAGE « Numéros non WhatsApp » : cibles ÉCARTÉES
      //    car leur bulletin (même clé période + type d'évaluation) est déjà
      //    PARENT_SENT — jamais renvoyées (aucun doublon, aucun crédit brûlé).
      alreadySent: Array<{ studentId: string; studentName: string; parentName: string | null; bulletin: string }>;
      currentStudent: string | null;
      status: 'running' | 'done';
      startedAt: number;
      finishedAt?: number;
    }
  >();

  private groupSendSnapshot(job: {
    jobId: string; kind: string; label: string; total: number; processed: number;
    sent: number; failed: number;
    invalid: Array<{ phone: string; studentName: string; parentName: string | null; detail?: string }>;
    failedDetails: Array<{ studentName: string; error: string }>;
    excludedNoPhone: Array<{ studentId: string; studentName: string; parentName: string | null }>;
    alreadySent?: Array<{ studentId: string; studentName: string; parentName: string | null; bulletin: string }>;
    currentStudent: string | null; status: 'running' | 'done';
    startedAt: number; finishedAt?: number;
  }) {
    const alreadySent = job.alreadySent || [];
    const percent = job.total > 0 ? Math.min(100, Math.round((job.processed / job.total) * 100)) : 0;
    return {
      jobId: job.jobId,
      kind: job.kind,
      label: job.label,
      status: job.status,
      total: job.total,
      processed: job.processed,
      percent,
      sent: job.sent,
      failed: job.failed,
      invalidCount: job.invalid.length,
      invalid: job.invalid,
      failedDetails: job.failedDetails,
      excludedNoPhone: job.excludedNoPhone,
      excludedNoPhoneCount: job.excludedNoPhone.length,
      // ⭐ 2026-12-29 — anti-doublon : cibles déjà servies (PARENT_SENT) écartées
      alreadySent,
      alreadySentCount: alreadySent.length,
      currentStudent: job.currentStudent,
      startedAt: job.startedAt,
      finishedAt: job.finishedAt ?? null,
      message: job.status === 'done'
        ? `${job.sent} bulletin(s) réellement envoyé(s) — ${alreadySent.length} déjà reçu(s), non renvoyé(s) — ${job.invalid.length} numéro(s) non WhatsApp — ${job.excludedNoPhone.length} écarté(s) sans numéro configuré — ${job.failed} échec(s).`
        : job.currentStudent
          ? `Envoi en cours… ${job.processed}/${job.total} (${percent} %) — ${job.currentStudent}`
          : `Envoi en cours… ${job.processed}/${job.total} (${percent} %)`,
    };
  }

  /** Purge opportuniste des jobs terminés depuis plus de 2 h. */
  private purgeGroupSendJobs(): void {
    const now = Date.now();
    for (const [id, job] of this.groupSendJobs) {
      const end = job.finishedAt ?? job.startedAt;
      if (job.status === 'done' && now - end > 2 * 60 * 60 * 1000) this.groupSendJobs.delete(id);
    }
  }

  /** Date EFFECTIVE d'une évaluation : endDate (date de fin) en priorité. */
  private evalEffectiveDate(ev: any): Date | null {
    const raw = ev?.endDate ?? ev?.evaluationDate ?? ev?.startDate ?? null;
    if (!raw) return null;
    const d = new Date(raw);
    return Number.isNaN(d.getTime()) ? null : d;
  }

  /** « mois de novembre 2026 » / « mois d'octobre 2026 » (FR) — « November 2026 » (EN). */
  private evalMonthLabel(d: Date, isEn: boolean): string {
    if (isEn) {
      return `${BulletinsController.EVAL_MONTHS_EN[d.getMonth()]} ${d.getFullYear()}`;
    }
    const mois = BulletinsController.EVAL_MONTHS_FR[d.getMonth()];
    const contraction = 'aàâeéèêëiîïoôuûùyh'.includes(mois[0]);
    return `mois ${contraction ? `d'${mois}` : `de ${mois}`} ${d.getFullYear()}`;
  }

  /**
   * Résout les mois PAR CODE pour un scope (classe × période) : mois le plus
   * fréquent des dates effectives (date de FIN prioritaire), puis correction
   * anti-collision familiale (mois strictement croissants dans chaque
   * famille, tri chronologique + ordre canonique EM1 < EM2 < EC < EP…).
   */
  private resolveEvalMonthsByCode(evals: any[]): Map<string, Date> {
    const familyIndex = new Map<string, { family: string; order: number }>();
    for (const { family, codes } of BulletinsController.EVAL_FAMILIES) {
      codes.forEach((code, i) => familyIndex.set(code, { family, order: i }));
    }
    const out = new Map<string, Date>();
    // 1. Mois brut par code (mois le plus fréquent des dates effectives).
    const countsByCode = new Map<string, Map<string, number>>();
    for (const ev of evals || []) {
      const code = String(ev?.evaluationType?.code ?? '').toUpperCase().trim();
      if (!code) continue;
      const d = this.evalEffectiveDate(ev);
      if (!d) continue;
      if (!countsByCode.has(code)) countsByCode.set(code, new Map());
      const counts = countsByCode.get(code)!;
      const mk = `${d.getFullYear()}-${String(d.getMonth()).padStart(2, '0')}`;
      counts.set(mk, (counts.get(mk) || 0) + 1);
    }
    const monthOf = (code: string): Date | null => {
      const counts = countsByCode.get(code);
      if (!counts) return null;
      let bestKey: string | null = null;
      let bestCount = -1;
      for (const [k, c] of counts) {
        // Égalité → le mois le plus ANCIEN l'emporte (clé 'YYYY-MM' paddée =
        // ordre lexicographique = ordre chronologique).
        if (c > bestCount || (c === bestCount && bestKey !== null && k < bestKey)) {
          bestKey = k;
          bestCount = c;
        }
      }
      if (!bestKey) return null;
      const [y, m] = bestKey.split('-').map(Number);
      return new Date(y, m, 1);
    };
    // 2. Familles : mois strictement croissants (anti-collision).
    const byFamily = new Map<string, string[]>();
    for (const code of countsByCode.keys()) {
      const fam = familyIndex.get(code)?.family;
      if (!fam) {
        const m = monthOf(code);
        if (m) out.set(code, m);
        continue;
      }
      if (!byFamily.has(fam)) byFamily.set(fam, []);
      byFamily.get(fam)!.push(code);
    }
    for (const codes of byFamily.values()) {
      const withMonth = codes
        .map((code) => ({
          code,
          month: monthOf(code),
          order: familyIndex.get(code)?.order ?? 99,
        }))
        .filter((x): x is { code: string; month: Date; order: number } => x.month !== null)
        .sort((a, b) => a.month.getTime() - b.month.getTime() || a.order - b.order);
      let prev: Date | null = null;
      for (const { code, month } of withMonth) {
        let assigned = month;
        if (prev && assigned.getTime() <= prev.getTime()) {
          // Collision (même mois que la précédente évaluation de la famille)
          // → pousse au mois suivant (gère le passage décembre → janvier).
          assigned = new Date(prev.getFullYear(), prev.getMonth() + 1, 1);
        }
        out.set(code, assigned);
        prev = assigned;
      }
    }
    return out;
  }

  /**
   * ⭐ 2026-12-18 — Libellés enrichis (nom complet + mois par DATE DE FIN,
   * anti-collision familiale) + colonnes du tableau PDF, résolus depuis
   * TOUTES les évaluations programmées de la classe × période (tous statuts —
   * une PLANNED a déjà sa date, miroir web buildEvalLabels). Utilisé par les
   * hydratations mobiles pour que le PDF serveur porte exactement le même
   * libellé que l'interface web.
   */
  private async buildEvalLabelsForScope(
    resolvedTenantId: string | undefined,
    academicYearId: string,
    classId: string | null | undefined,
    periodId: string | null | undefined,
    isEn: boolean,
  ): Promise<{ byCode: Map<string, string>; columnLabels: Record<string, string> }> {
    const empty = { byCode: new Map<string, string>(), columnLabels: {} as Record<string, string> };
    if (!resolvedTenantId || !classId || !periodId) return empty;
    const evals: any[] = await this.prisma.evaluation
      .findMany({
        where: {
          tenantId: resolvedTenantId,
          academicYearId,
          classId,
          periodId,
        },
        select: {
          evaluationDate: true,
          startDate: true,
          endDate: true,
          evaluationType: { select: { code: true, name: true } },
        },
        orderBy: { evaluationDate: 'asc' },
      })
      .catch(() => [] as any[]);
    if (!evals || evals.length === 0) return empty;

    const months = this.resolveEvalMonthsByCode(evals);
    const namesByCode = new Map<string, string>();
    for (const ev of evals) {
      const code = String(ev?.evaluationType?.code ?? '').toUpperCase().trim();
      if (code && !namesByCode.has(code)) {
        namesByCode.set(code, String(ev?.evaluationType?.name ?? '').trim() || code);
      }
    }
    const byCode = new Map<string, string>();
    for (const [code, name] of namesByCode) {
      const month = months.get(code);
      byCode.set(code, month ? `${name} – ${this.evalMonthLabel(month, isEn)}` : name);
    }
    // Colonnes du tableau PDF (EM/INT/DS/EN — le gabarit lit celles qu'il
    // connaît et ignore le reste ; le web envoie la même structure).
    const pick = (...codes: string[]): string | undefined => {
      for (const c of codes) {
        const v = byCode.get(c);
        if (v) return v;
      }
      return undefined;
    };
    const columnLabels: Record<string, string> = {
      em1: pick('EM1'),
      em2: pick('EM2'),
      ec: pick('EC'),
      ep: pick('EP'),
      int1: pick('INT1', 'IE1'),
      int2: pick('INT2', 'IE2'),
      ds1: pick('DS1'),
      ds2: pick('DS2'),
      fca: pick('FCA', 'FIRST_CA'),
      sca: pick('SCA', 'SECOND_CA'),
      exam: pick('EXAM', 'EXAMINATION'),
    };
    return { byCode, columnLabels };
  }


  @Get('class/:classId')
  @Permissions('exams.read')
  async getClassBulletins(
    @Param('classId') classId: string,
    @TenantId() tenantId: string,
    @AcademicYearId() academicYearId: string,
    @Query('periodId') periodId: string,
  ) {
    return this.bulletinsService.getClassBulletins(tenantId, academicYearId, periodId, classId);
  }

  @Post('class/:classId/generate')
  @Permissions('exams.manage')
  async generate(
    @Param('classId') classId: string,
    @TenantId() tenantId: string,
    @AcademicYearId() academicYearId: string,
    @Body('periodId') periodId: string,
  ) {
    return this.bulletinsService.generateClassAverages(tenantId, academicYearId, periodId, classId);
  }

  @Patch('class/:classId/publish')
  @Permissions('exams.publish')
  async publish(
    @Param('classId') classId: string,
    @TenantId() tenantId: string,
    @AcademicYearId() academicYearId: string,
    @Body('periodId') periodId: string,
    @UserId() userId: string,
  ) {
    return this.bulletinsService.publishClassBulletins(tenantId, academicYearId, periodId, classId, userId);
  }

  // ============================================================================
  // ⭐ VALIDATION DIRECTION + ENVOI DES BULLETINS (I2 — workflow simplifié)
  // Brouillon → Prêt à être envoyé aux parents (director-sign) → Envoyé parents
  // ============================================================================

  /**
   * Bouton unique « Prêt à être envoyé aux parents » : le directeur/promoteur
   * valide TOUS les bulletins d'une classe — les signatures enseignant et
   * directeur enregistrées sont récupérées AUTOMATIQUEMENT (aucun dessin
   * requis), et les boutons WhatsApp (envoie par WhatsApp / Cloud)
   * s'activent.
   * POST /institutional-exams/bulletins/class/:classId/director-sign
   * Body: { periodId, signature? (base64 — optionnelle) }
   */
  @Post('class/:classId/director-sign')
  @Permissions('exams.publish')
  async directorSignAll(
    @Param('classId') classId: string,
    @TenantId() tenantId: string,
    @AcademicYearId() academicYearId: string,
    @UserId() userId: string,
    @Body() body: {
      periodId: string;
      /** ⭐ 2026-12-18 (I2 — fin du workflow multi-étapes) : signature
       *   OPTIONNELLE — sans signature dessinée, la signature de direction
       *   enregistrée (Paramètres → Ma signature) est récupérée
       *   automatiquement, et le moteur PDF la résout de toute façon
       *   dynamiquement (school_directors → RH). */
      signature?: string;
      evaluationTypeId?: string;
      evaluationTypeName?: string;
      evaluationTypeCode?: string;
    },
  ) {
    return this.bulletinsService.directorSignAllBulletins(
      tenantId, academicYearId, body.periodId, classId, body.signature || '', userId,
      {
        evaluationTypeId: body.evaluationTypeId,
        evaluationTypeName: body.evaluationTypeName,
        evaluationTypeCode: body.evaluationTypeCode,
      },
    );
  }

  /**
   * ⭐ 2026-12-18 (I2 — retour promoteur) — FIN DU WORKFLOW MULTI-ÉTAPES.
   * Les routes « activate » (distribuer aux enseignants), « teacher-sign »
   * (signer enseignant) et « teacher-return » (renvoyer au directeur) sont
   * SUPPRIMÉES. Le workflow devient :
   *   Brouillon → bouton unique « Prêt à être envoyé aux parents »
   *   (director-sign : signatures enseignant + directeur récupérées
   *   automatiquement) → Envoyé aux parents (WhatsApp / Cloud / e-mail).
   * Les statuts historiques TEACHER_* restent acceptés en lecture et pour
   * l'éligibilité d'envoi (données déjà en base).
   */

  /**
   * Envoi des bulletins aux parents (éligible dès la validation direction).
   * POST /institutional-exams/bulletins/class/:classId/send-to-parents
   * Body: { periodId, criteria?: { blockIfArrears?, minPaymentPercentage? } }
   * Si criteria n'est pas fourni, utilise les critères configurés pour le tenant.
   */
  @Post('class/:classId/send-to-parents')
  @Permissions('exams.publish')
  async sendToParents(
    @Param('classId') classId: string,
    @TenantId() tenantId: string,
    @AcademicYearId() academicYearId: string,
    @UserId() userId: string,
    @Body() body: { periodId: string; criteria?: { blockIfArrears?: boolean; minPaymentPercentage?: number } },
  ) {
    // ⭐ Si aucun criteria n'est fourni dans le body, charger les critères configurés
    let criteria = body.criteria;
    if (!criteria) {
      const config = await this.bulletinsService.getSendingCriteria(tenantId);
      criteria = {
        blockIfArrears: config.blockIfArrears,
        minPaymentPercentage: config.minPaymentPercentage,
      };
    }
    return this.bulletinsService.sendBulletinsToParents(
      tenantId, academicYearId, body.periodId, classId, userId, criteria,
    );
  }

  /**
   * GET /institutional-exams/bulletins/class/:classId/workflow-status?periodId=X
   * Récupère le statut du workflow pour une classe + période
   */
  @Get('class/:classId/workflow-status')
  @Permissions('exams.read')
  async getWorkflowStatus(
    @Param('classId') classId: string,
    @TenantId() tenantId: string,
    @AcademicYearId() academicYearId: string,
    @Query('periodId') periodId: string,
  ) {
    return this.bulletinsService.getWorkflowStatus(tenantId, academicYearId, periodId, classId);
  }

  /**
   * ⭐ LOT 217 (2026-12-05) — GET /institutional-exams/bulletins/class/:classId/main-teacher
   *
   * Professeur principal de la classe RÉSOLU DYNAMIQUEMENT pour l'UI des
   * bulletins (interface directeur) :
   *   1a. `classes`.mainTeacherId — override PAR SECTION (6ème A ≠ 6ème B)
   *   1b. AcademicClass.mainTeacherId — héritage classe officielle
   *   2.  TeacherClassAssignment par classId (fallback legacy)
   *
   * Retourne { teacherName, teacherGender, signatureUrl } — signatureUrl =
   * signature numérique dessinée par l'enseignant dans son portail
   * (Paramètres → Ma signature) : pré-remplit la zone « Titulaire » /
   * « Professeur principal » de l'interface et du PDF.
   */
  @Get('class/:classId/main-teacher')
  @Permissions('exams.read')
  async getClassMainTeacher(
    @Param('classId') classId: string,
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Headers() headers: any,
  ) {
    const resolvedTenantId = tenantId || user?.tenantId || headers?.['x-tenant-id'];
    if (!resolvedTenantId || !classId) {
      return { teacherName: null, teacherGender: null, signatureUrl: null };
    }
    try {
      // 1a — override par section physique (lot 217)
      let mainTeacherId: string | null = null;
      const physicalClass: any[] = await this.prisma.$queryRawUnsafe(
        `SELECT "mainTeacherId", "officialClassId" FROM "classes" WHERE "id" = $1 LIMIT 1`,
        classId,
      ).catch(() => []);
      mainTeacherId = physicalClass?.[0]?.mainTeacherId || null;

      // 1b — héritage classe officielle
      if (!mainTeacherId && physicalClass?.[0]?.officialClassId) {
        const academicClass = await this.prisma.academicClass.findUnique({
          where: { id: physicalClass[0].officialClassId },
          select: { mainTeacherId: true },
        }).catch(() => null);
        mainTeacherId = academicClass?.mainTeacherId || null;
      }

      // 2 — fallback legacy TeacherClassAssignment par classId
      if (!mainTeacherId) {
        const tca = await this.prisma.teacherClassAssignment.findFirst({
          where: { classId, tenantId: resolvedTenantId },
          select: { teacherId: true },
        }).catch(() => null);
        mainTeacherId = tca?.teacherId || null;
      }

      if (!mainTeacherId) {
        return { teacherName: null, teacherGender: null, signatureUrl: null };
      }

      const t = await this.prisma.teacher.findFirst({
        where: { id: mainTeacherId, tenantId: resolvedTenantId },
        select: { firstName: true, lastName: true, gender: true, signatureUrl: true },
      }).catch(() => null);
      if (!t) return { teacherName: null, teacherGender: null, signatureUrl: null };

      const civility = t.gender === 'F' ? 'Mme' : (t.gender === 'M' ? 'M.' : '');
      const name = civility
        ? `${civility} ${(t.lastName || '').trim().toUpperCase()} ${(t.firstName || '').trim()}`.trim()
        : `${(t.lastName || '').trim().toUpperCase()} ${(t.firstName || '').trim()}`.trim();
      return { teacherName: name, teacherGender: t.gender || null, signatureUrl: t.signatureUrl || null };
    } catch {
      return { teacherName: null, teacherGender: null, signatureUrl: null };
    }
  }

  /**
   * GET /institutional-exams/bulletins/sending-criteria
   * Récupère les critères d'envoi des bulletins configurés pour le tenant
   */
  @Get('sending-criteria')
  @Permissions('exams.read')
  async getSendingCriteria(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Headers() headers: any,
  ) {
    const resolvedTenantId = tenantId || user?.tenantId || headers?.['x-tenant-id'];
    return this.bulletinsService.getSendingCriteria(resolvedTenantId);
  }

  /**
   * PUT /institutional-exams/bulletins/sending-criteria
   * Met à jour les critères d'envoi des bulletins
   */
  @Patch('sending-criteria')
  @Permissions('exams.publish')
  async updateSendingCriteria(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Headers() headers: any,
    @Body() body: any,
  ) {
    const resolvedTenantId = tenantId || user?.tenantId || headers?.['x-tenant-id'];
    return this.bulletinsService.updateSendingCriteria(resolvedTenantId, body, user?.id);
  }

  // ============================================================================
  // ⭐ ANNOTATIONS PAR ÉLÈVE (page 2 du carnet)
  // ============================================================================

  /**
   * GET /institutional-exams/bulletins/annotations?studentId=X&periodId=Y
   * Récupère les annotations sauvegardées pour un élève
   */
  @Get('annotations')
  @Permissions('exams.read')
  async getAnnotations(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Headers() headers: any,
    @AcademicYearId() academicYearId: string,
    @Query('studentId') studentId: string,
    @Query('periodId') periodId: string,
  ) {
    const resolvedTenantId = tenantId || user?.tenantId || headers?.['x-tenant-id'];
    return this.bulletinsService.getAnnotations(resolvedTenantId, academicYearId, periodId, studentId);
  }

  /**
   * PATCH /institutional-exams/bulletins/annotations
   * Sauvegarde les annotations d'un élève (assiduité, discipline, etc.)
   * Body: { studentId, periodId, assiduite?, discipline?, defautsMajeurs?,
   *         qualitesRemarquables?, analyseRecommandations?, directorVisa?,
   *         enTeacherComment?, enDirectorComment?, enAffectiveAssessment?,
   *         enPsychomotorAssessment? }
   */
  @Patch('annotations')
  @Permissions('exams.manage')
  async saveAnnotations(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Headers() headers: any,
    @AcademicYearId() academicYearId: string,
    @UserId() userId: string,
    @Body() body: {
      studentId: string;
      periodId: string;
      assiduite?: string;
      discipline?: string;
      defautsMajeurs?: string;
      qualitesRemarquables?: string;
      analyseRecommandations?: string;
      directorVisa?: string;
      // ⭐ Champs anglophones
      enTeacherComment?: string;
      enDirectorComment?: string;
      enAffectiveAssessment?: string;
      enPsychomotorAssessment?: string;
    },
  ) {
    const resolvedTenantId = tenantId || user?.tenantId || headers?.['x-tenant-id'];
    const { studentId, periodId, ...data } = body;
    return this.bulletinsService.saveAnnotations(
      resolvedTenantId, academicYearId, periodId, studentId, data, userId,
    );
  }

  /**
   * GET /institutional-exams/bulletins/auto-annotations?studentId=X&periodId=Y
   * ⭐ IA Auto-fill: Génère automatiquement les annotations basées sur
   * l'assiduité et les performances de l'élève
   */
  @Get('auto-annotations')
  @Permissions('exams.read')
  async autoGenerateAnnotations(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Headers() headers: any,
    @AcademicYearId() academicYearId: string,
    @Query('studentId') studentId: string,
    @Query('periodId') periodId: string,
  ) {
    const resolvedTenantId = tenantId || user?.tenantId || headers?.['x-tenant-id'];
    return this.bulletinsService.autoGenerateAnnotations(
      resolvedTenantId, academicYearId, periodId, studentId,
    );
  }

  /**
   * GET /institutional-exams/bulletins/teacher-bulletins?periodId=Y
   * ⭐ Récupère les bulletins distribués à l'enseignant connecté
   * (pour ses classes uniquement) — groupés par classe.
   *
   * Retourne :
   *   - `bulletins` : liste complète des bulletins (avec classId pour chacun)
   *   - `classes` : résumé par classe (id, name, total, counts par statut,
   *     currentStatus) — pour afficher directement la liste des classes
   *     sans avoir à rappeler workflow-status pour chaque classe.
   */
  @Get('teacher-bulletins')
  @Permissions('exams.read')
  async getTeacherBulletins(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Headers() headers: any,
    @AcademicYearId() academicYearId: string,
    @Query('periodId') periodId: string,
  ) {
    const resolvedTenantId = tenantId || user?.tenantId || headers?.['x-tenant-id'];
    const userId = user?.id;

    // ⭐ Resolve user.id → Teacher.id via email matching
    //    (same pattern as evaluations.service.ts and pedagogical-space.service.ts)
    //    The teachers table does NOT have a userId column — the link is by email.
    let teacherId: string | null = null;
    if (userId) {
      const userRow = await this.prisma.user.findFirst({
        where: { id: userId, tenantId: resolvedTenantId },
        select: { email: true },
      }).catch(() => null);

      if (userRow?.email) {
        const teacherRow = await this.prisma.teacher.findFirst({
          where: { email: userRow.email, tenantId: resolvedTenantId },
          select: { id: true },
        }).catch(() => null);
        teacherId = teacherRow?.id || null;
      }
    }

    // Get classes assigned to this teacher via TeacherClassAssignment
    let teacherClassIds: string[] = [];
    if (teacherId) {
      const assignments = await this.prisma.teacherClassAssignment.findMany({
        where: { teacherId: teacherId, tenantId: resolvedTenantId },
        select: { classId: true },
      }).catch(() => []);
      teacherClassIds = Array.from(new Set(
        assignments.map(a => a.classId).filter(Boolean) as string[]
      ));
    }

    // Build a map classId → className for fast lookup
    const classNameMap = new Map<string, string>();
    if (teacherClassIds.length > 0) {
      const classes = await this.prisma.class.findMany({
        where: { id: { in: teacherClassIds }, tenantId: resolvedTenantId },
        select: { id: true, name: true },
      }).catch(() => []);
      classes.forEach(c => classNameMap.set(c.id, c.name));
    }

    if (teacherClassIds.length === 0) {
      return {
        bulletins: [],
        classes: [],
        total: 0,
        message: 'Aucune classe assignée à cet enseignant.',
      };
    }

    // Get report cards with TEACHER_DISTRIBUTED or TEACHER_SIGNED status
    // (or any status if we want a complete workflow view)
    // ⭐ On récupère TOUS les bulletins (tous statuts) pour pouvoir afficher
    //    le workflow complet, mais on ne garde que les classes qui ont au moins
    //    un bulletin en TEACHER_DISTRIBUTED ou TEACHER_SIGNED (les "actifs").
    const allBulletins = await this.prisma.reportCard.findMany({
      where: {
        tenantId: resolvedTenantId,
        academicYearId,
        quarterId: periodId,
        student: {
          studentEnrollments: {
            some: { classId: { in: teacherClassIds }, academicYearId, tenantId: resolvedTenantId },
          },
        },
      },
      include: {
        student: {
          select: {
            id: true, firstName: true, lastName: true, matricule: true, gender: true,
            // Récupérer l'enrollment pour résoudre la classe de l'élève
            studentEnrollments: {
              where: { academicYearId, tenantId: resolvedTenantId, classId: { in: teacherClassIds } },
              select: { classId: true },
              take: 1,
            },
          },
        },
      },
      orderBy: { student: { lastName: 'asc' } },
    });

    // Build the bulletins list with classId resolved
    const bulletinsWithClass = allBulletins.map(b => {
      const enrollment = b.student.studentEnrollments?.[0];
      const classId = enrollment?.classId || '';
      return {
        id: b.id,
        studentId: b.studentId,
        studentName: `${b.student.lastName} ${b.student.firstName}`,
        matricule: b.student.matricule,
        status: b.status,
        classId,
        className: classNameMap.get(classId) || '',
        // ⭐ Infos du type d'évaluation (peuvent être null pour les anciens bulletins)
        evaluationTypeId: (b as any).evaluationTypeId || null,
        evaluationTypeName: (b as any).evaluationTypeName || null,
        evaluationTypeCode: (b as any).evaluationTypeCode || null,
        directorSignedAt: b.directorSignedAt,
        distributedAt: b.distributedToTeacherAt,
        teacherSignedAt: b.teacherSignedAt,
        directorSignature: b.directorSignature,
        teacherSignature: b.teacherSignature,
      };
    }).filter(b => b.classId); // ne garder que ceux dont on a pu résoudre la classe

    // ⭐ Build per-(class, evaluationType) summary — group by classId + evaluationTypeId
    //    Chaque entrée = un type d'évaluation distinct pour une classe (ex: "EM1 - CI A", "EC - CI A")
    const groupsMap = new Map<string, {
      classId: string;
      className: string;
      evaluationTypeId: string | null;
      evaluationTypeName: string;
      evaluationTypeCode: string;
      total: number;
      counts: Record<string, number>;
    }>();

    for (const b of bulletinsWithClass) {
      // Clé de groupe : classId + evaluationTypeId (ou 'NONE' si null)
      const evalTypeIdKey = b.evaluationTypeId || 'NONE';
      const groupKey = `${b.classId}|${evalTypeIdKey}`;
      if (!groupsMap.has(groupKey)) {
        groupsMap.set(groupKey, {
          classId: b.classId,
          className: b.className,
          evaluationTypeId: b.evaluationTypeId,
          evaluationTypeName: b.evaluationTypeName || 'Bulletin',
          evaluationTypeCode: b.evaluationTypeCode || '',
          total: 0,
          counts: {
            DRAFT: 0, DIRECTOR_SIGNED: 0, TEACHER_DISTRIBUTED: 0,
            TEACHER_SIGNED: 0, TEACHER_RETURNED: 0, PARENT_SENT: 0, BLOCKED: 0,
          },
        });
      }
      const c = groupsMap.get(groupKey)!;
      c.total += 1;
      if (c.counts[b.status] !== undefined) c.counts[b.status] += 1;
    }

    // Build final groups list with currentStatus — ⭐ 2026-12-17 (« BULLETIN
    //    TOUT COURT », vue lecture seule) : l'enseignant ne signe plus —
    //    l'onglet liste désormais TOUS les bulletins produits par la
    //    direction (DIRECTOR_SIGNED et au-delà), pas seulement ceux posés en
    //    attente de signature. Les groupes 100 % DRAFT/BLOCKED restent masqués.
    const classes = Array.from(groupsMap.values())
      .filter(c =>
        c.counts.DIRECTOR_SIGNED > 0 ||
        c.counts.TEACHER_DISTRIBUTED > 0 ||
        c.counts.TEACHER_SIGNED > 0 ||
        c.counts.TEACHER_RETURNED > 0 ||
        c.counts.PARENT_SENT > 0)
      .map(c => {
        const currentStatus =
          c.counts.PARENT_SENT > 0 ? 'PARENT_SENT' :
          c.counts.BLOCKED > 0 ? 'BLOCKED' :
          c.counts.TEACHER_RETURNED > 0 ? 'TEACHER_RETURNED' :
          c.counts.TEACHER_SIGNED > 0 ? 'TEACHER_SIGNED' :
          c.counts.TEACHER_DISTRIBUTED > 0 ? 'TEACHER_DISTRIBUTED' :
          c.counts.DIRECTOR_SIGNED > 0 ? 'DIRECTOR_SIGNED' :
          'DRAFT';
        return { ...c, currentStatus };
      })
      // ⭐ Tri : par classe puis par nom du type d'évaluation
      .sort((a, b) => {
        const cmp = a.className.localeCompare(b.className, 'fr');
        if (cmp !== 0) return cmp;
        return a.evaluationTypeName.localeCompare(b.evaluationTypeName, 'fr');
      });

    return {
      bulletins: bulletinsWithClass,
      classes,
      total: bulletinsWithClass.length,
    };
  }

  @Get('download/:studentId')
  @Permissions('exams.read')
  async downloadBulletin(
    @Param('studentId') studentId: string,
    @TenantId() tenantId: string,
    @AcademicYearId() academicYearId: string,
    @Query('periodId') periodId: string,
    @Res() res: Response,
  ) {
    // 1. VÉRIFICATION FINANCIÈRE (BLOQUAGE SI ARRIÉRÉS)
    const account = await this.prisma.studentAccount.findUnique({
      where: { studentId_academicYearId: { studentId, academicYearId } }
    });

    if (account && (Number(account.arrearsAmount) > 0 || account.isBlocked)) {
      throw new ForbiddenException('Accès au bulletin bloqué : Arriérés de scolarité détectés.');
    }

    // 2. RÉCUPÉRATION DES DONNÉES DU BULLETIN
    const bulletinData = await this.bulletinsService.getBulletinFullData(tenantId, academicYearId, periodId, studentId);

    // ⭐ 2026-09-16 — Cachets + signature du directeur appliqués automatiquement
    //    (cachet circulaire nominatif DIRECTEUR + cachet rectangulaire nom/poste
    //    + signature — même moteur que RH > Administration). Non bloquant.
    let directorSeals: {
      nominativeCircularDataUrl: string | null;
      nominativeRectangularDataUrl: string | null;
    } = { nominativeCircularDataUrl: null, nominativeRectangularDataUrl: null };
    try {
      const enrollment = await this.prisma.studentEnrollment.findFirst({
        where: { studentId, academicYearId, tenantId },
        select: { schoolLevelId: true },
      }).catch(() => null);
      const seals = await this.documentSealsService.getDirectorSeals(
        tenantId, enrollment?.schoolLevelId ?? null, 'FR',
        // ⭐ 2026-12-17 — les cachets sont gravés au NOM AFFICHÉ (cohérence
        //    nom au-dessus du trait ↔ cachets).
        (bulletinData as any)?.directorName ?? null,
      );
      directorSeals = {
        nominativeCircularDataUrl: seals.nominativeCircularDataUrl,
        nominativeRectangularDataUrl: seals.nominativeRectangularDataUrl,
      };
      (bulletinData as any).directorName = (bulletinData as any).directorName || seals.holderName;
      (bulletinData as any).directorSignature = (bulletinData as any).directorSignature || seals.signatureDataUrl;
    } catch {
      // Silent fail — bulletin généré sans cachets
    }

    // 3. GÉNÉRATION DU PDF
    const buffer = await this.pdfService.generateBulletin({ ...bulletinData, directorSeals } as any);

    res.set({
      'Content-Type': 'application/pdf',
      'Content-Disposition': `attachment; filename=bulletin_${studentId}.pdf`,
      'Content-Length': buffer.length,
    });

    res.end(buffer);
  }

  /**
   * ⭐ POST /institutional-exams/bulletins/generate-pdf
   *
   * Génère un PDF de bulletin à partir des données envoyées par le frontend.
   * Le frontend calcule les moyennes (même pattern que registre) et envoie
   * les données structurées au backend qui génère le PDF professionnel.
   *
   * ⭐ Le backend résout automatiquement le nom de l'enseignant titulaire
   *    de la classe de l'élève (via TeacherClassAssignment → Teacher).
   *    Le frontend n'a pas besoin de l'envoyer.
   *
   * Body: BulletinPdfData (toutes les données du bulletin)
   * Response: PDF binaire (application/pdf)
   */
  @Post('generate-pdf')
  @Permissions('exams.read')
  async generateBulletinPdf(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Headers() headers: any,
    @AcademicYearId() academicYearId: string,
    @Body() body: any,
    @Res() res: Response,
  ) {
    // ⭐ Robust tenantId resolution (same pattern as exams-prisma.controller)
    const resolvedTenantId = tenantId || user?.tenantId || user?.tenant_id || headers?.['x-tenant-id'] || headers?.['X-Tenant-Id'];

    // ⭐ 2026-12-11 — MODE « DEPUIS LA FICHE PERSISTÉE » (parité mobile 100 %) :
    //    même mécanique que whatsapp-link — l'app mobile n'ayant pas le moteur
    //    de calcul du navigateur, elle appelle cet endpoint avec un corps
    //    MINIMAL { studentId, periodId, scopeLang? } et le serveur reconstruit
    //    moyennes/rang/matières depuis la ReportCard + ReportCardItems
    //    persistées par le workflow (générer → signer → activer). Si aucune
    //    fiche n'existe encore, erreur explicite invitant à générer d'abord.
    if (!Array.isArray(body?.subjects) && body?.studentId && body?.periodId) {
      const hydrated = await this.hydrateBulletinBody(
        resolvedTenantId, academicYearId, body,
      );
      if (!hydrated) {
        throw new ForbiddenException(
          "Aucun bulletin disponible pour cet élève et cette période — vérifiez "
          + "que les notes de l'évaluation sont VALIDÉES (module Examens → "
          + "Validation), ou lancez d'abord « Générer les bulletins » "
          + "(module Examens → Bulletins), puis réessayez.",
        );
      }
    }

    // ⭐ 2026-11-23 — Toute la logique de résolution (branding, titulaire,
    //    directeur, cachets, conduite, identité secondaire…) est partagée avec
    //    l'endpoint whatsapp-link via buildBulletinPdfPayload().
    const { pdfData, filename, studentId, schoolLevelId } =
      await this.buildBulletinPdfPayload(resolvedTenantId, academicYearId, body);

    const buffer = await this.pdfService.generateBulletin(pdfData);

    // ⭐ 2026-11-23 — PERSISTANCE best-effort (non bloquant) : le bulletin
    //    généré est archivé (R2/S3 → URL publique) et rattaché au ReportCard
    //    (filePath + moyenne/rang + items par matière) pour que le parent
    //    puisse le télécharger depuis son portail (bouton « PDF » de la ligne
    //    du bulletin) — exactement le document que le directeur a généré.
    try {
      await this.persistBulletinDocument(resolvedTenantId, academicYearId, pdfData, buffer, studentId, schoolLevelId);
    } catch {
      // Silent fail — le téléchargement du directeur reste servi même si l'archive échoue
    }

    res.set({
      'Content-Type': 'application/pdf',
      'Content-Disposition': `attachment; filename="${filename}"`,
      'Content-Length': buffer.length,
    });

    res.end(buffer);
  }

  /**
   * ⭐ POST /institutional-exams/bulletins/whatsapp-link
   *
   * Envoi du bulletin d'un élève aux parents par WhatsApp — MÊME PATTERN QUE
   * LE MODULE FINANCE / Encaissement (transactions → « lien wa.me ») :
   * message prédéfini professionnel (école, moyenne, rang, mention) + bulletin
   * PDF téléchargeable par LIEN PUBLIC. Le director UI appelle cet endpoint
   * depuis le bouton « Envoyer par WhatsApp » de chaque élève ; il reçoit :
   *   - url       : lien wa.me avec le message pré-rempli (numéro du tuteur)
   *                 → window.open → WhatsApp (app/Web du téléphone de l'école)
   *                 s'ouvre, il ne reste qu'à cliquer Envoyer — depuis le
   *                 numéro de l'école vers le numéro WhatsApp du parent
   *   - message   : le message complet (débogage/confirmation)
   *   - pdfUrl    : URL publique du PDF (incluse dans le message — le parent
   *                 le télécharge directement ; archive R2/S3, sinon repli
   *                 /bulletin/[token] valable 30 jours)
   *   ⭐ PAS d'API WhatsApp directe (retour promoteur : « nous n'utilisons pas
   *      l'API directe de WhatsApp, ça ne peut pas fonctionner par API
   *      directe ») — plus de base64 à télécharger/joindre manuellement.
   *
   * Body : même payload que POST generate-pdf (le frontend calcule les
   * moyennes — le PDF est strictement identique à celui du bouton
   * « Générer PDF »).
   */
  @Post('whatsapp-link')
  @Permissions('exams.read')
  async getWhatsAppLink(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Headers() headers: any,
    @AcademicYearId() academicYearId: string,
    @Body() body: any,
  ) {
    const resolvedTenantId = tenantId || user?.tenantId || user?.tenant_id || headers?.['x-tenant-id'] || headers?.['X-Tenant-Id'];

    // ⭐ 2026-12-09 — MODE « DEPUIS LA FICHE PERSISTÉE » (parité mobile) :
    //    le web construit le payload complet côté client (moyennes calculées
    //    dans le navigateur). L'app mobile n'ayant pas ce moteur de calcul,
    //    elle appelle cet endpoint avec un corps MINIMAL
    //    { studentId, periodId, scopeLang? } — le serveur reconstruit alors
    //    moyennes/rang/matières depuis la ReportCard + ReportCardItems
    //    persistées par le workflow (générer → signer → envoyer). Si aucune
    //    fiche n'existe encore, erreur explicite invitant à générer d'abord.
    if (!Array.isArray(body?.subjects) && body?.studentId && body?.periodId) {
      const hydrated = await this.hydrateBulletinBody(
        resolvedTenantId, academicYearId, body,
      );
      if (!hydrated) {
        throw new ForbiddenException(
          "Aucun bulletin disponible pour cet élève et cette période — vérifiez "
          + "que les notes de l'évaluation sont VALIDÉES (module Examens → "
          + "Validation), ou lancez d'abord « Générer les bulletins » "
          + "(module Examens → Bulletins), puis réessayez l'envoi WhatsApp.",
        );
      }
    }

    const { pdfData, filename, studentId, schoolLevelId } =
      await this.buildBulletinPdfPayload(resolvedTenantId, academicYearId, body);

    // 1. Rendre le PDF (même gabarit que « Générer PDF »)
    const buffer = await this.pdfService.generateBulletin(pdfData);

    // 2. Archiver en URL publique (R2/S3) + persister sur le ReportCard
    //    ⭐ 2026-11-23 — RETOUR PROMOTEUR : « nous n'utilisons pas l'API directe
    //       de WhatsApp, ça ne peut pas fonctionner par API directe — utilisez
    //       le même pattern que le module finance (encaissement) ». Le PDF
    //       n'est PLUS livré en base64 à télécharger/joindre manuellement :
    //       le message contient TOUJOURS un lien public de téléchargement.
    //       (a) archive R2/S3 (pdfUrl) ;
    //       (b) REPLI : si l'archive est indisponible, les octets sont stockés
    //           dans bulletin_pdf_shares avec un token public 30 jours — page
    //           /bulletin/[token] (même garantie que /receipt/[token] du
    //           module finance : le parent obtient toujours son PDF).
    let pdfUrl: string | null = null;
    try {
      const key = `bulletins/${resolvedTenantId}/${studentId || 'eleve'}/bulletin-${(body.periodId || 'periode')}${body.evaluationTypeId ? `-${body.evaluationTypeId}` : ''}.pdf`;
      const stored = await this.storageService.uploadBuffer(buffer, key);
      if (typeof stored === 'string' && /^https?:\/\//.test(stored)) pdfUrl = stored;
    } catch {
      // Storage indisponible — repli bulletin_pdf_shares ci-dessous
    }
    if (!pdfUrl && studentId) {
      try {
        const shareToken = crypto.randomBytes(24).toString('hex');
        const periodIdForShare = body.periodId || null;
        await this.prisma.bulletinPdfShare.deleteMany({
          where: { tenantId: resolvedTenantId, studentId, periodId: periodIdForShare },
        }).catch(() => null);
        await this.prisma.bulletinPdfShare.create({
          data: {
            tenantId: resolvedTenantId,
            academicYearId,
            studentId,
            periodId: periodIdForShare,
            shareToken,
            fileName: filename,
            pdf: buffer,
            expiresAt: new Date(Date.now() + 30 * 24 * 60 * 60 * 1000),
          },
        });
        // Purge opportuniste des liens expirés (tous tenants — non bloquant)
        this.prisma.bulletinPdfShare.deleteMany({
          where: { expiresAt: { lt: new Date() } },
        }).catch(() => null);
        const frontendUrl = process.env.FRONTEND_URL || process.env.NEXT_PUBLIC_APP_URL || 'https://academiahelm.com';
        pdfUrl = `${frontendUrl}/bulletin/${shareToken}`;
      } catch {
        // Silent fail — le message part sans lien de repli (rare : storage ET DB indisponibles)
      }
    }
    // ⭐ 2026-11-23 — Persistance + MARQUAGE PARENT_SENT : la direction a
    //    déclenché l'envoi du bulletin au parent (bouton « Envoyer par
    //    WhatsApp ») — le bulletin doit devenir VISIBLE dans le PORTAIL PARENT
    //    (onglet Bulletins : items par matière + bouton PDF = l'archive
    //    publique posée par persistBulletinDocument), sinon la requête parent
    //    filtre status IN (VALIDATED, PUBLISHED, PARENT_SENT) et la ligne
    //    resterait DRAFT/invisible bien qu'envoyée. Fonctionne pour toutes les
    //    pistes (FR maternelle/primaire/secondaire + EN Report Book + vues par
    //    matière trimestrielle/annuelle). Best-effort : l'échec de la
    //    persistance ne bloque JAMAIS le lien wa.me.
    let persistedReportCardId: string | null = null;
    try {
      persistedReportCardId = await this.persistBulletinDocument(
        resolvedTenantId, academicYearId, pdfData, buffer, studentId, schoolLevelId,
        // fallbackFilePath : lien public /bulletin/[token] si l'archive R2/S3
        // est indisponible — le parent conserve son bouton PDF (page publique
        // qui streame les octets depuis bulletin_pdf_shares, 30 jours).
        pdfUrl,
      );
    } catch {
      // Silent fail — l'envoi WhatsApp ne doit jamais être bloqué par la persistance
    }
    if (persistedReportCardId) {
      try {
        await this.prisma.reportCard.update({
          where: { id: persistedReportCardId },
          data: {
            status: 'PARENT_SENT',
            sentToParentAt: new Date(),
            sentToParentBy: user?.id || null,
          },
        });
      } catch {
        // Silent fail — le marquage ne bloque pas non plus le lien wa.me
      }
    }

    // 3. Contacts du tuteur (tuteur principal en priorité, sinon 1er tuteur
    //    avec téléphone — même résolution que le module Finances)
    let parentPhone: string | null = null;
    let parentName: string | null = null;
    if (studentId) {
      try {
        const sgs: any[] = await this.prisma.studentGuardian.findMany({
          where: { studentId },
          include: { guardian: { select: { firstName: true, lastName: true, phone: true, email: true } } },
        });
        const primary = sgs.find((sg: any) => sg.isPrimary && sg.guardian?.phone)
          || sgs.find((sg: any) => sg.guardian?.phone)
          || sgs.find((sg: any) => sg.isPrimary && sg.guardian);
        if (primary?.guardian) {
          parentPhone = primary.guardian.phone || null;
          parentName = `${primary.guardian.firstName || ''} ${primary.guardian.lastName || ''}`.trim() || null;
        }
      } catch {
        // Silent fail — bulletin sans tuteur renseigné
      }
    }

    // 4. Message WhatsApp prédéfini — structuré et professionnel
    //    ⭐ 2026-11-24 — TROIS correctifs promoteur :
    //      (a) FIN des emojis 📊🏅⭐ dans le texte — certains clients WhatsApp
    //          (Desktop/WebView via lien wa.me) affichent un losange « � » à
    //          la place des emojis hors plan BMP : message 100 % texte,
    //          rendu propre partout ;
    //      (b) rang accordé au sexe de l'élève — « 1ère » pour une fille
    //          (studentGender F/FEMALE), « 1er » pour un garçon ;
    //      (c) piste EN : « Position: 1st of 30 » (ordinal anglais) au lieu
    //          du « Rang : 1er » français qui restait collé au message EN.
    const isEn = body.scopeLang === 'EN';
    const isFeminine = body.studentGender === 'FEMALE' || body.studentGender === 'F';
    const isMaternelle = !!body.isMaternelle;
    const totalStudents = body.totalStudents ?? null;
    const generalAverage = typeof body.generalAverage === 'number' ? body.generalAverage : null;
    const classRank = body.classRank ?? null;
    const appreciation = body.appreciationGlobale || null;
    const scaleLabel = isEn ? '/100' : '/20';
    const avgLine = isMaternelle
      ? (appreciation ? (isEn ? `Overall result: ${appreciation}` : `Résultat global : ${appreciation}`) : null)
      : (generalAverage !== null ? (isEn ? `General average: ${Number(generalAverage).toFixed(2)}${scaleLabel}` : `Moyenne générale : ${Number(generalAverage).toFixed(2)}${scaleLabel}`) : null);
    // Ordinal français accordé (1er/1ère) et ordinal anglais (1st/2nd/3rd)
    const frOrdinal = (n: number) => (n === 1 ? (isFeminine ? '1ère' : '1er') : `${n}e`);
    const enOrdinalW = (n: number) => {
      const rem10 = n % 10, rem100 = n % 100;
      const suf = rem10 === 1 && rem100 !== 11 ? 'st'
        : rem10 === 2 && rem100 !== 12 ? 'nd'
        : rem10 === 3 && rem100 !== 13 ? 'rd' : 'th';
      return `${n}${suf}`;
    };
    const rankLine = isEn
      ? (classRank && totalStudents
        ? `Position: ${enOrdinalW(Number(classRank))} of ${totalStudents}`
        : (classRank ? `Position: ${enOrdinalW(Number(classRank))}` : null))
      : (classRank && totalStudents
        ? `Rang : ${frOrdinal(Number(classRank))} sur ${totalStudents}`
        : (classRank ? `Rang : ${frOrdinal(Number(classRank))}` : null));
    const mentionLine = !isMaternelle && appreciation
      ? (isEn ? `Mention: ${appreciation}` : `Mention : ${appreciation}`)
      : null;

    const schoolName = pdfData.schoolName || "l'établissement";
    const studentName = body.studentName || 'l\'élève';
    // ⭐ 2026-11-24 — Élision « de Élise » → « d'Élise » (même correctif que le
    //    titre PDF « Bulletin d'évaluation » — plus de « bulletin de É… »).
    const deStudent = /^[aeiouyàâéèêëîïôûùœyh]/i.test(studentName)
      ? `d'${studentName}` : `de ${studentName}`;
    const periodPart = [
      body.periodName,
      body.evaluationTypeName ? `${isEn ? 'Evaluation' : 'Évaluation'} : ${body.evaluationTypeName}` : null,
    ].filter(Boolean).join(' · ');
    const contactLine = [
      pdfData.schoolPhone ? `Tél : ${pdfData.schoolPhone}` : null,
      pdfData.schoolEmail ? `Email : ${pdfData.schoolEmail}` : null,
    ].filter(Boolean).join(' · ');

    if (isEn) {
      // ⭐ 2026-12-09 — Formule POLIE « Dear Sir/Madam » (retour promoteur) :
      //    plus d'apposition du nom brut du tuteur — salutation respectueuse
      //    générique, le genre des tuteurs n'étant pas fiable en base.
      const message = `Dear Sir/Madam,\n\n`
        + `${schoolName} — Academic year ${body.academicYearName || ''}\n\n`
        + `Please find below ${studentName}'s report card (${body.className || ''}) for ${periodPart || 'the current period'}.\n\n`
        + (avgLine ? `${avgLine}\n` : '')
        + (rankLine ? `${rankLine}\n` : '')
        + (mentionLine ? `${mentionLine}\n` : '')
        + `\nThe report card PDF (signed by the Head teacher and the class teacher) is attached to this message.`
        + (pdfUrl ? `\nYou may also download it here:\n${pdfUrl}` : '')
        + `\n\nWe remain at your disposal for any further information.\n\nKind regards,\nThe Management — ${schoolName}`;
      const phoneForWaMe = this.normalizePhoneForWaMe(parentPhone);
      return {
        url: phoneForWaMe ? `https://wa.me/${phoneForWaMe}?text=${encodeURIComponent(message)}` : '',
        phone: parentPhone,
        parentName,
        hasPhone: !!parentPhone,
        message,
        pdfUrl,
        filename,
        studentName,
      };
    }

    // ⭐ 2026-12-09 — Formule POLIE « Bonjour Monsieur/Madame » (retour
    //    promoteur) : plus d'apposition du nom brut du tuteur dans la
    //    salutation — le genre des tuteurs n'étant pas fiable en base, la
    //    formule générique respectueuse s'applique à TOUS les messages
    //    (envoi unitaire ET envoi groupé Cloud, lien wa.me + Cloud API).
    const message = `Bonjour Monsieur/Madame,\n\n`
      + `${schoolName} — Année scolaire ${body.academicYearName || ''}\n\n`
      + `Nous vous transmettons le bulletin ${deStudent} (${body.className || 'classe non précisée'}) — ${periodPart || 'période courante'}.\n\n`
      + (avgLine ? `${avgLine}\n` : '')
      + (rankLine ? `${rankLine}\n` : '')
      + (mentionLine ? `${mentionLine}\n` : '')
      + `\nLe bulletin PDF, visé par le directeur et l'enseignant titulaire, est joint à ce message.`
      + (pdfUrl ? `\nVous pouvez également le télécharger ici :\n${pdfUrl}` : '')
      + `\n\nNous restons à votre disposition pour toute information complémentaire${contactLine ? ` (${contactLine})` : ''}.\n\nCordialement,\nLa Direction — ${schoolName}`;

    const phoneForWaMe = this.normalizePhoneForWaMe(parentPhone);
    return {
      url: phoneForWaMe ? `https://wa.me/${phoneForWaMe}?text=${encodeURIComponent(message)}` : '',
      phone: parentPhone,
      parentName,
      hasPhone: !!parentPhone,
      message,
      pdfUrl,
      filename,
      studentName,
    };
  }

  /**
   * ⭐ POST /institutional-exams/bulletins/whatsapp-send-cloud — CDC YEHI OR Tech §5/§10
   *
   * Envoi DIRECT du bulletin par l'API officielle WhatsApp Cloud de Meta via le
   * service central WhatsAppCloudService (modèle approuvé `bulletin_disponible`,
   * crédits du plan de l'école). Le parent reçoit la notification WhatsApp sur
   * son téléphone SANS manipulation manuelle — fin du lien wa.me à cliquer
   * depuis le téléphone de l'école (le lien wa.me reste disponible en parallèle).
   *
   * Chaîne : PDF (même gabarit « Générer PDF ») → archive publique (R2/S3 ou
   * repli /bulletin/[token] 30 jours) → consentement → modèle → coût →
   * réservation atomique → file → Meta (wamid) → statuts webhook (delivered
   * débite, failed libère). Le bulletin est marqué PARENT_SENT (visible portail
   * parent) exactement comme le flux lien wa.me.
   *
   * Réponse :
   *   - success + status QUEUED/ACCEPTED → envoi parti (l'API Cloud est asynchrone)
   *   - status BLOCKED_QUOTA + needsPlan → quota/plan manquant (invitation Paramètres → WhatsApp)
   *   - hasPhone=false → aucun tuteur avec téléphone
   */
  @Post('whatsapp-send-cloud')
  @Permissions('exams.read')
  async sendWhatsAppCloud(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Headers() headers: any,
    @AcademicYearId() academicYearId: string,
    @Body() body: any,
  ) {
    const resolvedTenantId = tenantId || user?.tenantId || user?.tenant_id || headers?.['x-tenant-id'] || headers?.['X-Tenant-Id'];
    return this.sendOneBulletinCloud(resolvedTenantId, academicYearId, user, body);
  }

  /**
   * ⭐ LOT 225 + LOT 226 — ENVOI GROUPÉ par l'API WhatsApp Cloud (exigence promoteur).
   * POST /institutional-exams/bulletins/whatsapp-send-cloud-group
   *   body : { classId, periodId?, evaluationTypeId?, periodName?, evaluationTypeName?, studentName?,
   *            kind?: 'evaluation' | 'vue-par-matiere-trimestriel' | 'vue-par-matiere-annuel',
   *            targets?: [{ studentId, studentName, matricule?, payload? }] }
   *
   * Comportement :
   *   - le système VÉRIFIE les numéros WhatsApp (tuteur principal) de chaque
   *     élève : les parents SANS numéro configuré sont ÉCARTÉS de l'envoi
   *     groupé (liste retournée, ils restent envoyables par lien wa.me) ;
   *   - si le QUOTA de l'école ne suffit pas pour tous les destinataires
   *     écartés du non-configurés, l'envoi groupé est REFUSÉ
   *     (status QUOTA_INSUFFICIENT) et l'UI propose de passer par l'envoi
   *     par lien WhatsApp — aucun appel Meta inutile ;
   *   - sinon chaque bulletin (PDF identique à « Générer PDF ») est rendu,
   *     archivé, marqué PARENT_SENT et notifié au tuteur via le modèle
   *     bulletin_disponible — le traitement part EN ARRIÈRE-PLAN pour ne pas
   *     dépasser les délais HTTP sur les grandes classes ; chaque message est
   *     tracé dans l'Historique des envois de l'onglet WhatsApp (crédits,
   *     statut Meta) et les échecs de quota s'y retrouvent avec Renvoyer.
   *
   * ⭐ LOT 226 (exigence promoteur 21/12) — PROGRESSION + BILAN :
   *   - la réponse renvoie un jobId ; le front (web + mobile) poll
   *     GET …/whatsapp-send-cloud-group/progress/:jobId (~1,5 s) et affiche
   *     un modal avec barre de progression + pourcentage en temps réel ;
   *   - chaque destinataire est PRÉ-CHECKÉ auprès de Meta (contacts
   *     blocking=wait, registre whatsapp_invalid_numbers) AVANT le rendu PDF :
   *     un numéro hors WhatsApp ne consomme ni PDF, ni upload, ni crédit —
   *     il alimente le compteur « numéros non WhatsApp » du bilan final ;
   *   - à la fin, le bilan distingue : bulletins RÉELLEMENT envoyés (file +
   *     acceptation de la chaîne Cloud), numéros non WhatsApp détectés,
   *     écartés sans numéro configuré, échecs (avec motif).
   *
   * ⭐ Mode `targets` (LOT 226) — bulletins TRIMESTRIELS et ANNUELS
   *   (vue par matière, maternelle + primaire) : le front calcule déjà les
   *   moyennes EM1/EM2/EC/EP ; il envoie la liste complète des payloads
   *   par élève (même contrat que l'envoi unitaire whatsapp-send-cloud).
   */
  @Post('whatsapp-send-cloud-group')
  @Permissions('exams.read')
  async sendWhatsAppCloudGroup(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Headers() headers: any,
    @AcademicYearId() academicYearId: string,
    @Body() body: any,
  ) {
    const resolvedTenantId = tenantId || user?.tenantId || user?.tenant_id || headers?.['x-tenant-id'] || headers?.['X-Tenant-Id'];
    // ⭐ 2026-12-26 — piste linguistique du corps standard (mobile) : le champ
    //    « language » du mobile devient « scopeLang » pour l'hydratation et le
    //    gabarit PDF. Les payloads cibles sont normalisés dans
    //    sendOneBulletinCloud.
    this.normalizeScopeLang(body);
    const classId = body?.classId;
    if (!classId) {
      throw new BadRequestException('classId requis pour l\'envoi groupé');
    }

    // ⭐ LOT 226 — mode `targets` (vue par matière trimestriel/annuel) :
    //    le front fournit la liste des élèves AVEC leur payload complet.
    const kind = String(body?.kind || 'evaluation');
    const targetsIn: Array<any> = Array.isArray(body?.targets) ? body.targets : [];
    const targetsMode = targetsIn.length > 0;

    // 1. Élèves visés
    //    - mode standard : élèves actifs de la classe (même filtre que « Envoyer aux parents »)
    //    - mode targets : les élèves fournis (payloads déjà calculés côté front)
    let students: Array<{ id: string; firstName: string; lastName: string; matricule: string | null }> = [];
    let payloadsByStudent = new Map<string, any>();
    if (targetsMode) {
      const ids = targetsIn.map((t) => String(t?.studentId || '')).filter(Boolean);
      if (ids.length === 0) {
        throw new BadRequestException('targets vide — aucun élève à servir');
      }
      const rows = await this.prisma.student.findMany({
        where: { id: { in: ids }, tenantId: resolvedTenantId },
        select: { id: true, firstName: true, lastName: true, matricule: true },
        orderBy: [{ lastName: 'asc' }, { firstName: 'asc' }],
      });
      students = rows;
      for (const t of targetsIn) {
        if (t?.studentId) payloadsByStudent.set(String(t.studentId), t?.payload || null);
      }
    } else {
      const enrollments = await this.prisma.studentEnrollment.findMany({
        where: { tenantId: resolvedTenantId, academicYearId, classId, status: { in: ['ACTIVE', 'ADMITTED', 'ENROLLED', 'CONFIRMED', 'RE_ENROLLED', 'PROMOTED', 'VALIDATED'] } },
        select: { studentId: true },
      });
      const studentIds = enrollments.map((e) => e.studentId).filter(Boolean);
      if (studentIds.length === 0) {
        throw new NotFoundException('Aucun élève actif dans cette classe');
      }
      students = await this.prisma.student.findMany({
        where: { id: { in: studentIds }, tenantId: resolvedTenantId },
        select: { id: true, firstName: true, lastName: true, matricule: true },
        orderBy: [{ lastName: 'asc' }, { firstName: 'asc' }],
      });
    }

    // ⭐ 2026-12-29 — RATTRAPAGE « Numéros non WhatsApp » (sous-onglet web) :
    //    body.studentIds restreint l'envoi à CES élèves uniquement (mode
    //    standard — corps minimal hydraté côté serveur, fidèle depuis
    //    l'audit 2026-12-26 : notes VALIDÉES du type demandé d'abord). Les
    //    élèves hors de la classe / de l'année sont ignorés.
    const catchUpIds: string[] = Array.isArray(body?.studentIds)
      ? body.studentIds.map((v: any) => String(v || '')).filter(Boolean)
      : [];
    if (!targetsMode && catchUpIds.length > 0) {
      const allowed = new Set(students.map((s) => s.id));
      const wanted = catchUpIds.filter((id) => allowed.has(id));
      if (wanted.length === 0) {
        throw new NotFoundException('Aucun des élèves fournis n\'appartient à cette classe');
      }
      students = students.filter((s) => wanted.includes(s.id));
    }

    // 2. Tuteur principal de chaque élève — les numéros « configurés » (présents)
    const guardians = await this.prisma.studentGuardian.findMany({
      where: { studentId: { in: students.map((s) => s.id) } },
      include: { guardian: { select: { firstName: true, lastName: true, phone: true } } },
      // ⭐ le tuteur PRIMAIRE d'abord (même priorité que l'envoi unitaire)
      orderBy: { isPrimary: 'desc' },
    });
    const guardianByStudent = new Map<string, { phone: string | null; name: string | null }>();
    for (const sg of guardians as any[]) {
      const g = sg.guardian;
      if (!g) continue;
      const prev = guardianByStudent.get(sg.studentId);
      const candidate = { phone: g.phone || null, name: `${g.firstName || ''} ${g.lastName || ''}`.trim() || null };
      if (!prev) {
        guardianByStudent.set(sg.studentId, candidate);
      } else if (!prev.phone && candidate.phone) {
        // priorité au premier tuteur AVEC numéro (sg.isPrimary déjà ordonné par la requête ?)
        guardianByStudent.set(sg.studentId, candidate);
      }
    }

    const withPhone: Array<{ studentId: string; studentName: string; matricule: string | null; phone: string; parentName: string | null }> = [];
    const withoutPhone: Array<{ studentId: string; studentName: string; parentName: string | null }> = [];
    for (const st of students) {
      const studentName = `${st.firstName || ''} ${st.lastName || ''}`.trim() || st.matricule || st.id;
      const g = guardianByStudent.get(st.id);
      if (g?.phone) {
        withPhone.push({ studentId: st.id, studentName, matricule: st.matricule || null, phone: g.phone, parentName: g.name });
      } else {
        withoutPhone.push({ studentId: st.id, studentName, parentName: g?.name || null });
      }
    }

    // ⭐ 2026-12-29 — GARDE ANTI-DOUBLON (exigence promoteur : « éviter qu'on
    //    renvoie à nouveau les bulletins aux parents qui avaient déjà reçu »).
    //    Chaque cible est comparée à la clé PERSISTÉE de son bulletin :
    //    - bulletin TYPÉ (evaluationTypeId présent — évaluation EN/FR) : fiche
    //      (élève, période, type) status PARENT_SENT → ÉCARTÉE ;
    //    - bulletin NON TYPÉ (trimestriel/annuel — evaluationTypeId null) :
    //      fiche (élève, période, evaluationTypeName = « Bulletin trimestriel »
    //      ou « Bulletin annuel ») PARENT_SENT → ÉCARTÉE ;
    //    - `includeAlreadySent: true` BYPASSE la garde (renvoi explicite).
    //    Les cibles écartées remontent dans le bilan (alreadySent) — aucun
    //    rendu PDF, aucun crédit, aucun double message au parent.
    const jobAlreadySent: Array<{ studentId: string; studentName: string; parentName: string | null; bulletin: string }> = [];
    if (body?.includeAlreadySent !== true) {
      const bodyEvalTypeId = targetsMode ? null : (body?.evaluationTypeId || null);
      const bodyBulletinName = targetsMode ? '' : String(body?.evaluationTypeName || body?.evaluationTypeCode || '');
      const guardTargets = withPhone.map((t) => {
        const payload = targetsMode ? (payloadsByStudent.get(t.studentId) || null) : null;
        const evaluationTypeId = targetsMode
          ? (payload?.evaluationTypeId || payload?.evaluationType?.id || null)
          : bodyEvalTypeId;
        const bulletin = targetsMode
          ? String(payload?.evaluationTypeName || body?.evaluationTypeName || '')
          : bodyBulletinName;
        return {
          studentId: t.studentId,
          studentName: t.studentName,
          parentName: t.parentName,
          bulletin,
          periodId: String(payload?.periodId || body?.periodId || '') || null,
          evaluationTypeId: evaluationTypeId || null,
        };
      });
      const skippedKeys = await this.filterAlreadySentTargets(resolvedTenantId, academicYearId, guardTargets);
      if (skippedKeys.size > 0) {
        const kept: typeof withPhone = [];
        for (let i = 0; i < withPhone.length; i++) {
          const t = withPhone[i];
          const g = guardTargets[i];
          const key = g.evaluationTypeId
            ? `${t.studentId}::${g.evaluationTypeId}`
            : `${t.studentId}::__untyped__${g.bulletin}`;
          if (skippedKeys.has(key)) {
            jobAlreadySent.push({ studentId: t.studentId, studentName: t.studentName, parentName: t.parentName, bulletin: g.bulletin || 'bulletin' });
          } else {
            kept.push(t);
          }
        }
        withPhone.length = 0;
        withPhone.push(...kept);
        if (jobAlreadySent.length > 0) {
          this.logger.log(`[Bulletins groupé Cloud] garde anti-doublon : ${jobAlreadySent.length} cible(s) déjà servie(s) écartée(s) (classe ${classId})`);
        }
      }
    }

    // 3. Contrôle du QUOTA avant tout envoi : le quota doit couvrir TOUS les
    //    destinataires configurés, sinon refus + proposition du lien WhatsApp.
    const sub = await this.prisma.schoolWhatsappSubscription.findUnique({
      where: { tenantId: resolvedTenantId },
      select: { status: true, creditsQuota: true, topupCredits: true, creditsUsed: true, creditsReserved: true },
    });
    const remaining = sub
      ? Math.max(0, sub.creditsQuota + sub.topupCredits - sub.creditsUsed - sub.creditsReserved)
      : 0;
    const planActive = !!sub && ['ACTIVE', 'QUOTA_REACHED'].includes(sub.status);
    if (!planActive || remaining < withPhone.length) {
      this.logger.warn(`[Bulletins groupé Cloud] refusé (classe ${classId}) : plan actif=${planActive}, restant=${remaining}, nécessaires=${withPhone.length}`);
      return {
        success: false,
        status: 'QUOTA_INSUFFICIENT',
        planActive,
        remaining,
        needed: withPhone.length,
        excludedNoPhone: withoutPhone,
        alreadySent: jobAlreadySent,
        error: !planActive
          ? 'Aucun plan WhatsApp actif — activez un plan dans Paramètres → WhatsApp ou passez par l\'envoi par lien WhatsApp.'
          : `Quota insuffisant : ${remaining} crédit(s) restant(s) pour ${withPhone.length} parents configurés — rechargez ou passez par l\'envoi par lien WhatsApp.`,
      };
    }

    // 4. Traitement EN ARRIÈRE-PLAN (rendu PDF par élève) — la réponse HTTP
    //    repart immédiatement avec le jobId ; le front poll progress/:jobId.
    //    ⭐ LOT 226 : pré-check contacts Meta par destinataire AVANT le rendu
    //    PDF — les numéros hors WhatsApp alimentent le bilan sans consommer
    //    de crédits ni de rendus PDF.
    const periodLabel = body.periodName || body.evaluationTypeName || 'la période courante';
    const jobLabel = String(body?.label || (targetsMode
      ? (kind === 'vue-par-matiere-annuel' ? 'Bulletins annuels' : 'Bulletins trimestriels')
      : 'Bulletins d\'évaluation'));
    const jobId = crypto.randomUUID();
    const job: {
      jobId: string; tenantId: string; kind: string; label: string;
      total: number; processed: number; sent: number; failed: number;
      invalid: Array<{ phone: string; studentName: string; parentName: string | null; detail?: string }>;
      failedDetails: Array<{ studentName: string; error: string }>;
      excludedNoPhone: Array<{ studentId: string; studentName: string; parentName: string | null }>;
      // ⭐ 2026-12-29 — cibles déjà servies écartées par la garde anti-doublon
      alreadySent: Array<{ studentId: string; studentName: string; parentName: string | null; bulletin: string }>;
      currentStudent: string | null; status: 'running' | 'done';
      startedAt: number; finishedAt?: number;
    } = {
      jobId,
      tenantId: resolvedTenantId || '',
      kind,
      label: jobLabel,
      total: withPhone.length,
      processed: 0,
      sent: 0,
      failed: 0,
      invalid: [],
      failedDetails: [],
      excludedNoPhone: withoutPhone,
      // ⭐ 2026-12-29 — cibles déjà servies écartées par la garde anti-doublon
      alreadySent: jobAlreadySent,
      currentStudent: null,
      status: 'running',
      startedAt: Date.now(),
    };
    this.purgeGroupSendJobs();
    this.groupSendJobs.set(jobId, job);

    void (async () => {
      for (const target of withPhone) {
        job.currentStudent = target.studentName;
        try {
          // ── a. PRÉ-CHECK contacts Meta (registre + contacts blocking=wait).
          //       Invalide ⇒ aucun rendu PDF, aucun crédit — compté dans le bilan.
          const pre = await this.whatsappCloudService
            .precheckRecipientForGroup(resolvedTenantId || '', target.phone, {
              templateKey: 'bulletin_published',
              variables: {
                student_name: target.studentName,
                class_name: String(body?.className || ''),
                parent_name: target.parentName || '',
              },
            })
            .catch(() => ({ ok: true, checked: false }) as { ok: boolean; checked?: boolean; error?: string });
          if (!pre.ok) {
            job.invalid.push({
              phone: target.phone,
              studentName: target.studentName,
              parentName: target.parentName,
              detail: pre.error || 'Numéro hors WhatsApp',
            });
            // ⭐ processed est incrémenté par le finally — le continue passe
            //    par lui avant le tour suivant.
            continue;
          }

          // ── b. Rendu PDF + archivage + enfilage Cloud (chaîne LOT 224/225).
          const payloadOverride = payloadsByStudent.get(target.studentId) || null;
          // ⭐ 2026-12-26 — AUDIT GROUPÉ : en mode targets, un élève SANS payload
          //    ne doit JAMAIS retomber sur le corps de classe (hydratation
          //    serveur = ancienne méthode, risque de fiche empoisonnée). Échec
          //    EXPLICITE de CET élève — l'envoi des autres continue — jamais un
          //    bulletin dont les notes ne viennent pas de l'écran.
          if (targetsMode && !payloadOverride) {
            throw new Error('Payload du bulletin manquant pour cet élève — rechargez la classe puis relancez l\'envoi groupé.');
          }
          const result = await this.sendOneBulletinCloud(resolvedTenantId, academicYearId, user, {
            ...(payloadOverride || body),
            studentId: target.studentId,
            studentName: target.studentName,
            // ⭐ le backend résout l'élève par MATRICULE dans buildBulletinPdfPayload
            studentMatricule: (payloadOverride?.studentMatricule as string) || target.matricule || undefined,
          });
          if (result?.success) {
            job.sent += 1;
          } else {
            const errText = String(result?.error || result?.status || 'échec');
            if (result?.status === 'INVALID_NUMBER' || errText.includes('hors WhatsApp') || result?.errorCode === '131026') {
              job.invalid.push({
                phone: String(result?.phone || target.phone),
                studentName: target.studentName,
                parentName: target.parentName,
                detail: errText,
              });
            } else {
              job.failed += 1;
              job.failedDetails.push({ studentName: target.studentName, error: errText });
              this.logger.warn(`[Bulletins groupé Cloud] ${target.studentName} : ${errText}`);
            }
          }
        } catch (err: any) {
          job.failed += 1;
          job.failedDetails.push({ studentName: target.studentName, error: String(err?.message || err) });
          this.logger.error(`[Bulletins groupé Cloud] ${target.studentName} : ${err?.message || err}`);
        } finally {
          job.processed += 1;
        }
      }
      job.status = 'done';
      job.currentStudent = null;
      job.finishedAt = Date.now();
      this.logger.log(
        `[Bulletins groupé Cloud] classe ${classId} (${periodLabel}) : ${job.sent} envoyé(s), `
        + `${job.invalid.length} numéro(s) non WhatsApp, ${job.failed} échec(s), ${withoutPhone.length} écarté(s) sans numéro WhatsApp`,
      );
    })();

    return {
      success: true,
      status: 'STARTED',
      jobId,
      kind,
      label: jobLabel,
      started: withPhone.length,
      excludedNoPhone: withoutPhone,
      alreadySent: jobAlreadySent,
      periodLabel,
      message: `Envoi groupé lancé pour ${withPhone.length} parent(s) configuré(s)${jobAlreadySent.length ? ` — ${jobAlreadySent.length} déjà servi(s), non renvoyé(s)` : ''}${withoutPhone.length ? ` — ${withoutPhone.length} élève(s) écarté(s) sans numéro WhatsApp` : ''}. Suivez la progression dans le modal d'envoi.`,
    };
  }

  /**
   * ⭐ LOT 226 — PROGRESSION de l'envoi groupé (poll front web + mobile).
   * GET /institutional-exams/bulletins/whatsapp-send-cloud-group/progress/:jobId
   * → { status, total, processed, percent, sent, failed, invalidCount, invalid[],
   *     failedDetails[], excludedNoPhone[], currentStudent, message }
   */
  @Get('whatsapp-send-cloud-group/progress/:jobId')
  @Permissions('exams.read')
  async whatsappGroupSendProgress(
    @Param('jobId') jobId: string,
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Headers() headers: any,
  ) {
    const resolvedTenantId = tenantId || user?.tenantId || user?.tenant_id || headers?.['x-tenant-id'] || headers?.['X-Tenant-Id'];
    const job = this.groupSendJobs.get(jobId);
    if (!job || (resolvedTenantId && job.tenantId && job.tenantId !== resolvedTenantId)) {
      throw new NotFoundException('Envoi groupé introuvable (expiré ou identifiant inconnu).');
    }
    return this.groupSendSnapshot(job);
  }

  /**
   * ⭐ 2026-12-29 — SOUS-ONGLET WEB « Numéros non WhatsApp » (exigence
   *    promoteur : « répertorier par classe les numéros et les parents qui
   *    n'ont pas en fait de numéro WhatsApp afin de pouvoir modifier ces
   *    numéros-là, enregistrer ces numéros directement et pouvoir leur
   *    envoyer les différents bulletins dont ils ont été exceptés »).
   *
   * GET /institutional-exams/bulletins/whatsapp-missing-numbers?classId=…
   *   → pour CHAQUE élève actif de l'année (classe ciblée ou toutes) :
   *     - tuteur PRINCIPAL résolu (même priorité que l'envoi groupé :
   *       isPrimary d'abord, premier tuteur AVEC numéro ensuite) ;
   *     - statut NO_PHONE (aucun numéro configuré — écarté des envois groupés)
   *       ou NOT_WHATSAPP (numéro présent mais consigné dans le registre
   *       whatsapp_invalid_numbers — pré-check Meta / webhook 131026) ;
   *     - sentCount = fiches PARENT_SENT de l'élève cette année (contexte).
   *   Les élèves dont le tuteur a un numéro NORMAL sont absents de la liste.
   */
  @Get('whatsapp-missing-numbers')
  @Permissions('exams.read')
  async whatsappMissingNumbers(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Headers() headers: any,
    @AcademicYearId() academicYearId: string,
    @Query('classId') classId?: string,
  ) {
    const resolvedTenantId = tenantId || user?.tenantId || user?.tenant_id || headers?.['x-tenant-id'] || headers?.['X-Tenant-Id'];
    if (!resolvedTenantId) {
      throw new BadRequestException('École introuvable (tenant)');
    }

    // 1. Élèves actifs (même filtre que l'envoi groupé) + leur classe.
    const enrollments = await this.prisma.studentEnrollment.findMany({
      where: {
        tenantId: resolvedTenantId,
        academicYearId,
        status: { in: ['ACTIVE', 'ADMITTED', 'ENROLLED', 'CONFIRMED', 'RE_ENROLLED', 'PROMOTED', 'VALIDATED'] },
        ...(classId ? { classId } : {}),
      },
      select: { studentId: true, classId: true },
    });
    const classByStudent = new Map<string, string | null>();
    for (const e of enrollments) {
      if (e.studentId && !classByStudent.has(e.studentId)) classByStudent.set(e.studentId, e.classId || null);
    }
    const studentIds = Array.from(classByStudent.keys());
    if (studentIds.length === 0) {
      return { success: true, items: [], totals: { students: 0, noPhone: 0, notWhatsapp: 0 } };
    }

    const students = await this.prisma.student.findMany({
      where: { id: { in: studentIds }, tenantId: resolvedTenantId },
      select: { id: true, firstName: true, lastName: true, matricule: true },
    });

    // 2. Tuteurs (primaire d'abord — même résolution que l'envoi groupé).
    const guardians = await this.prisma.studentGuardian.findMany({
      where: { studentId: { in: studentIds } },
      include: {
        guardian: { select: { id: true, firstName: true, lastName: true, phone: true, relationship: true } },
      },
      orderBy: { isPrimary: 'desc' },
    });
    const guardianByStudent = new Map<string, { id: string; name: string | null; phone: string | null; relationship: string | null } | null>();
    for (const sg of guardians as any[]) {
      const g = sg.guardian;
      if (!g) continue;
      const candidate = {
        id: g.id,
        name: `${g.firstName || ''} ${g.lastName || ''}`.trim() || null,
        phone: g.phone || null,
        relationship: sg.relationship || g.relationship || null,
      };
      const prev = guardianByStudent.get(sg.studentId);
      if (!prev) {
        guardianByStudent.set(sg.studentId, candidate);
      } else if (!prev.phone && candidate.phone) {
        guardianByStudent.set(sg.studentId, candidate);
      }
    }

    // 3. Registre « Numéros non WhatsApp » (numéros SANS « + », uniques/école).
    const registry = await this.prisma.whatsappInvalidNumber.findMany({
      where: { tenantId: resolvedTenantId },
      select: { phone: true, reason: true, attempts: true, detectedAt: true, lastAttemptAt: true },
    });
    const digits = (p: string | null | undefined) => String(p || '').replace(/[^0-9]/g, '');
    const registryByPhone = new Map<string, any>();
    for (const r of registry) registryByPhone.set(digits(r.phone), r);

    // 4. Bulletins déjà envoyés (PARENT_SENT) — contexte par élève.
    const sentCards = await this.prisma.reportCard.findMany({
      where: { tenantId: resolvedTenantId, academicYearId, studentId: { in: studentIds }, status: 'PARENT_SENT' },
      select: { studentId: true },
    });
    const sentCountByStudent = new Map<string, number>();
    for (const c of sentCards) sentCountByStudent.set(c.studentId, (sentCountByStudent.get(c.studentId) || 0) + 1);

    // 5. Construction de la liste — UNIQUEMENT les élèves concernés.
    type MissingItem = {
      studentId: string; studentName: string; matricule: string | null; classId: string | null;
      guardianId: string | null; guardianName: string | null; relationship: string | null;
      phone: string | null; status: 'NO_PHONE' | 'NOT_WHATSAPP';
      reason: string | null; attempts: number | null; detectedAt: string | null; lastAttemptAt: string | null;
      sentCount: number;
    };
    const items: MissingItem[] = [];
    for (const st of students) {
      const g = guardianByStudent.get(st.id);
      const phone = g?.phone || null;
      const reg = phone ? registryByPhone.get(digits(phone)) : null;
      let status: 'NO_PHONE' | 'NOT_WHATSAPP' | null = null;
      if (reg) status = 'NOT_WHATSAPP';
      else if (!phone) status = 'NO_PHONE';
      if (!status) continue; // numéro normal — pas concerné
      items.push({
        studentId: st.id,
        studentName: `${st.firstName || ''} ${st.lastName || ''}`.trim() || st.matricule || st.id,
        matricule: st.matricule || null,
        classId: classByStudent.get(st.id) || null,
        guardianId: g?.id || null,
        guardianName: g?.name || null,
        relationship: g?.relationship || null,
        phone,
        status,
        reason: reg?.reason || null,
        attempts: reg?.attempts ?? null,
        detectedAt: reg?.detectedAt ? new Date(reg.detectedAt).toISOString() : null,
        lastAttemptAt: reg?.lastAttemptAt ? new Date(reg.lastAttemptAt).toISOString() : null,
        sentCount: sentCountByStudent.get(st.id) || 0,
      });
    }
    items.sort((a, b) => a.studentName.localeCompare(b.studentName, 'fr'));

    return {
      success: true,
      items,
      totals: {
        students: items.length,
        noPhone: items.filter((i) => i.status === 'NO_PHONE').length,
        notWhatsapp: items.filter((i) => i.status === 'NOT_WHATSAPP').length,
      },
    };
  }

  /**
   * ⭐ 2026-12-29 — SOUS-ONGLET WEB « Numéros non WhatsApp » — CORRECTION
   *    DIRECTE du numéro du tuteur (exigence promoteur : « modifier ces
   *    numéros-là, enregistrer ces numéros directement »).
   *
   * PATCH /institutional-exams/bulletins/whatsapp-missing-numbers/guardian-phone
   *   body : { guardianId, phone, previousPhone? }
   *   - met à jour guardian.phone (scopé école) ;
   *   - purge les entrées du registre pour l'ANCIEN numéro (obsolète) ET le
   *     nouveau (le parent vient d'activer WhatsApp — le pré-check Meta
   *     ré-évaluera et re-consignera si le numéro est réellement hors
   *     WhatsApp : auto-réparation, aucun blocage injuste durable).
   */
  @Patch('whatsapp-missing-numbers/guardian-phone')
  @Permissions('exams.read')
  async whatsappMissingNumberUpdate(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Headers() headers: any,
    @Body() body: { guardianId?: string; phone?: string; previousPhone?: string },
  ) {
    const resolvedTenantId = tenantId || user?.tenantId || user?.tenant_id || headers?.['x-tenant-id'] || headers?.['X-Tenant-Id'];
    if (!resolvedTenantId) {
      throw new BadRequestException('École introuvable (tenant)');
    }
    const guardianId = String(body?.guardianId || '').trim();
    if (!guardianId) {
      throw new BadRequestException('guardianId requis');
    }
    // Normalisation : espaces/tirets/points/parenthèses retirés, « + » autorisé
    // en tête ; au moins 8 chiffres sinon rejet (coordonnée erronée = envois
    // morts + crédits brûlés).
    const rawPhone = String(body?.phone || '').trim();
    const normalized = rawPhone.replace(/[\s.\-()]/g, '');
    const digitCount = normalized.replace(/[^0-9]/g, '').length;
    if (!normalized || digitCount < 8) {
      throw new BadRequestException('Numéro invalide — au moins 8 chiffres sont requis.');
    }

    const existing = await this.prisma.guardian.findFirst({
      where: { id: guardianId, tenantId: resolvedTenantId },
      select: { id: true, firstName: true, lastName: true, phone: true },
    });
    if (!existing) {
      throw new NotFoundException('Responsable introuvable dans cette école');
    }

    const previousPhone = existing.phone || String(body?.previousPhone || '').trim() || null;
    const updated = await this.prisma.guardian.update({
      where: { id: guardianId },
      data: { phone: normalized },
      select: { id: true, firstName: true, lastName: true, phone: true },
    });

    // Purge du registre (ancien numéro obsolète + nouveau numéro ré-évalué).
    const digits = (p: string | null | undefined) => String(p || '').replace(/[^0-9]/g, '');
    const purgeTargets = Array.from(new Set([digits(previousPhone), digits(normalized)]))
      .filter((p) => p.length >= 6);
    let purged = 0;
    if (purgeTargets.length > 0) {
      try {
        const res = await this.prisma.whatsappInvalidNumber.deleteMany({
          where: { tenantId: resolvedTenantId, phone: { in: purgeTargets } },
        });
        purged = res.count || 0;
      } catch {
        // best-effort — la purge n'empêche jamais l'enregistrement du numéro
      }
    }

    return {
      success: true,
      guardian: updated,
      previousPhone,
      purgedRegistryEntries: purged,
      message: `Numéro enregistré pour ${updated.firstName || ''} ${updated.lastName || ''}`.trim()
        + (purged > 0 ? ` — ${purged} entrée(s) du registre « Numéros non WhatsApp » purgée(s).` : '.'),
    };
  }

  /**
   * ⭐ 2026-12-29 — GARDE ANTI-DOUBLON des envois groupés (sous-onglet web
   *    « Numéros non WhatsApp » + rattrapage d'envois). Retourne l'ensemble
   *    des clés cibles dont le bulletin (même clé persistée) est déjà
   *    PARENT_SENT : `studentId::evaluationTypeId` (bulletin typé) ou
   *    `studentId::__untyped__<evaluationTypeName>` (trimestriel/annuel).
   *    Best-effort : en cas d'échec DB, la garde est IGNORÉE (jamais bloquant).
   */
  private async filterAlreadySentTargets(
    resolvedTenantId: string | undefined,
    academicYearId: string,
    targets: Array<{
      studentId: string; studentName: string; parentName: string | null;
      bulletin: string; periodId: string | null; evaluationTypeId: string | null;
    }>,
  ): Promise<Set<string>> {
    const skipped = new Set<string>();
    if (!resolvedTenantId || targets.length === 0) return skipped;
    try {
      const targetIds = Array.from(new Set(targets.map((t) => t.studentId).filter(Boolean)));
      if (targetIds.length === 0) return skipped;
      const periodIds = Array.from(new Set(targets.map((t) => t.periodId).filter(Boolean))) as string[];
      const typedIds = Array.from(new Set(targets.map((t) => t.evaluationTypeId).filter(Boolean))) as string[];
      const untypedNames = Array.from(new Set(
        targets.filter((t) => !t.evaluationTypeId && t.bulletin).map((t) => t.bulletin),
      ));

      if (typedIds.length > 0) {
        const rows = await this.prisma.reportCard.findMany({
          where: {
            tenantId: resolvedTenantId,
            academicYearId,
            studentId: { in: targetIds },
            evaluationTypeId: { in: typedIds },
            status: 'PARENT_SENT',
          },
          select: { studentId: true, evaluationTypeId: true, quarterId: true },
        });
        for (const r of rows) {
          if (r.quarterId && periodIds.length > 0 && !periodIds.includes(r.quarterId)) continue;
          skipped.add(`${r.studentId}::${r.evaluationTypeId}`);
        }
      }
      for (const name of untypedNames) {
        const rows = await this.prisma.reportCard.findMany({
          where: {
            tenantId: resolvedTenantId,
            academicYearId,
            studentId: { in: targetIds },
            OR: [{ evaluationTypeId: null }, { evaluationTypeId: '' }],
            evaluationTypeName: name,
            status: 'PARENT_SENT',
          },
          select: { studentId: true, quarterId: true },
        });
        for (const r of rows) {
          if (r.quarterId && periodIds.length > 0 && !periodIds.includes(r.quarterId)) continue;
          skipped.add(`${r.studentId}::__untyped__${name}`);
        }
      }
    } catch (err: any) {
      this.logger.warn(`[Bulletins groupé Cloud] garde anti-doublon ignorée (échec DB) : ${err?.message || err}`);
    }
    return skipped;
  }

  /**
   * Envoi UNITAIRE d'un bulletin via la chaîne Cloud (extrait du lot 224,
   * réutilisé par l'endpoint individuel ET l'envoi groupé LOT 225).
   */
  private async sendOneBulletinCloud(
    resolvedTenantId: string | undefined,
    academicYearId: string,
    user: any,
    body: any,
  ) {
    // ⭐ 2026-12-26 — piste linguistique : mapping « language » (mobile) →
    //    « scopeLang » (backend) pour les payloads cibles et les corps minimaux.
    this.normalizeScopeLang(body);
    // ⭐ FIX 2026-12-15 (retour promoteur : « l'envoi groupé API ne fonctionne
    //    pas ») — l'envoi unitaire ET l'envoi groupé (LOT 225) partent d'un
    //    corps SANS subjects : il doit être HYDRATÉ comme generate-pdf /
    //    whatsapp-link (fiche ReportCard, repli notes VALIDÉES) — sinon le
    //    PDF rendu était VIDE (aucune matière) et le parent recevait un
    //    document sans notes.
    if (!Array.isArray(body?.subjects) && body?.studentId && body?.periodId) {
      const hydrated = await this.hydrateBulletinBody(
        resolvedTenantId, academicYearId, body,
      );
      if (!hydrated) {
        return {
          success: false,
          error: "Aucun bulletin disponible pour cet élève et cette période — "
            + "notes non validées ou bulletin jamais généré.",
        };
      }
    }

    const { pdfData, filename, studentId: studentIdFromMatricule, schoolLevelId } =
      await this.buildBulletinPdfPayload(resolvedTenantId, academicYearId, body);

    // ⭐ INCIDENT 2026-12-21 — FILET ANTI-BULLETIN-VIDE : si le frontend n'a
    //    PAS fourni de matières (corps minimal mobile / envoi groupé standard)
    //    et que l'hydratation n'a produit AUCUNE matière (fiche-coquille sans
    //    items + notes non validées), l'envoi échoue EXPLICITEMENT au lieu de
    //    transmettre au parent un PDF 0.00/20 sans notes. Les flux web qui
    //    fournissent subjects (même vide — cas maternelle) restent inchangés.
    const frontProvidedSubjects = Array.isArray(body?.subjects);
    if (
      !frontProvidedSubjects &&
      (!Array.isArray(pdfData?.subjects) || (pdfData.subjects as any[]).length === 0)
    ) {
      this.logger.warn(
        `[Bulletins Cloud] envoi REFUSÉ — bulletin sans notes (studentId=${body?.studentId}, ` +
        `periodId=${body?.periodId}, evaluationTypeId=${body?.evaluationTypeId ?? '-'})`,
      );
      return {
        success: false,
        status: 'EMPTY_BULLETIN',
        error: 'Bulletin sans notes — aucune matière évaluée disponible (fiche vide ou notes non '
          + 'validées). Générez/validez les notes puis relancez ; aucun bulletin erroné n\'a été transmis.',
      };
    }
    // ⭐ LOT 226 — repli explicite : l'envoi groupé passe l'ID élève RÉSOLU
    //    en base (mode payloads / vue par matière). Si la résolution par
    //    matricule échoue (matricule manquant), l'ID du corps garde l'envoi
    //    fonctionnel (archivage, portail parent, résolution du tuteur).
    const studentId = studentIdFromMatricule || body?.studentId || null;

    // 1. Rendre le PDF (même gabarit que « Générer PDF »)
    const buffer = await this.pdfService.generateBulletin(pdfData);

    // 2. Archiver en URL publique (R2/S3) + repli bulletin_pdf_shares —
    //    le parent reçoit le lien de téléchargement DANS le message WhatsApp.
    let pdfUrl: string | null = null;
    let fallbackShareToken: string | null = null;
    try {
      // ⭐ FIX CACHE CDN (20/12) — clé UNIQUE par envoi (horodatage) : l'ancienne
      //    clé stable {période}-{évaluation}.pdf était écrasée à chaque envoi
      //    mais le CDN (downloads.academiahelm.com) continuait de servir les
      //    ANCIENS octets (prouvé : MD5 identique 16:16 vs 16:32) — Meta comme
      //    le parent pouvaient recevoir un bulletin périmé (ex. gabarit sans
      //    notes). L'archive du portail parent (persistBulletinDocument) garde
      //    sa clé stable : le portail affiche toujours la dernière version.
      const stamp = Date.now();
      const key = `bulletins/${resolvedTenantId}/${studentId || 'eleve'}/bulletin-${(body.periodId || 'periode')}${body.evaluationTypeId ? `-${body.evaluationTypeId}` : ''}-${stamp}.pdf`;
      const stored = await this.storageService.uploadBuffer(buffer, key);
      if (typeof stored === 'string' && /^https?:\/\//.test(stored)) pdfUrl = stored;
    } catch {
      // Storage indisponible — repli bulletin_pdf_shares ci-dessous
    }
    if (!pdfUrl && studentId) {
      try {
        const shareToken = crypto.randomBytes(24).toString('hex');
        const periodIdForShare = body.periodId || null;
        await this.prisma.bulletinPdfShare.deleteMany({
          where: { tenantId: resolvedTenantId, studentId, periodId: periodIdForShare },
        }).catch(() => null);
        await this.prisma.bulletinPdfShare.create({
          data: {
            tenantId: resolvedTenantId,
            academicYearId,
            studentId,
            periodId: periodIdForShare,
            shareToken,
            fileName: filename,
            pdf: buffer,
            expiresAt: new Date(Date.now() + 30 * 24 * 60 * 60 * 1000),
          },
        });
        this.prisma.bulletinPdfShare.deleteMany({
          where: { expiresAt: { lt: new Date() } },
        }).catch(() => null);
        const frontendUrl = process.env.FRONTEND_URL || process.env.NEXT_PUBLIC_APP_URL || 'https://academiahelm.com';
        pdfUrl = `${frontendUrl}/bulletin/${shareToken}`;
        fallbackShareToken = shareToken;
      } catch {
        // Silent fail — le message part sans lien (rare : storage ET DB indisponibles)
      }
    }

    // 3. Persistance + marquage PARENT_SENT (visible portail parent — même
    //    garantie que le flux lien wa.me). Best-effort, jamais bloquant.
    try {
      const persistedReportCardId = await this.persistBulletinDocument(
        resolvedTenantId, academicYearId, pdfData, buffer, studentId, schoolLevelId,
        pdfUrl,
      );
      if (persistedReportCardId) {
        await this.prisma.reportCard.update({
          where: { id: persistedReportCardId },
          data: {
            status: 'PARENT_SENT',
            sentToParentAt: new Date(),
            sentToParentBy: user?.id || null,
          },
        }).catch(() => null);
      }
    } catch {
      // Silent fail
    }

    // 4. Tuteur principal (même résolution que le module finance)
    let parentPhone: string | null = null;
    let parentName: string | null = null;
    if (studentId) {
      try {
        const sgs: any[] = await this.prisma.studentGuardian.findMany({
          where: { studentId },
          include: { guardian: { select: { firstName: true, lastName: true, phone: true } } },
        });
        const primary = sgs.find((sg: any) => sg.isPrimary && sg.guardian?.phone)
          || sgs.find((sg: any) => sg.guardian?.phone)
          || sgs.find((sg: any) => sg.isPrimary && sg.guardian);
        if (primary?.guardian) {
          parentPhone = primary.guardian.phone || null;
          parentName = `${primary.guardian.firstName || ''} ${primary.guardian.lastName || ''}`.trim() || null;
        }
      } catch {
        // Silent fail
      }
    }
    if (!parentPhone) {
      return {
        success: false,
        status: 'NO_PHONE',
        hasPhone: false,
        error: 'Numéro de tuteur manquant',
        parentName,
        filename,
      };
    }

    // 5. Envoi via la chaîne Cloud (CDC §5) — modèle bulletin_published_pdf
    //    ⭐ 2026-12-20 — NOUVEAU MODÈLE PROMOTEUR (10 variables + PDF JOINT) :
    //    Meta interdit d'éditer un modèle approuvé (2388124 verrou 24 h) →
    //    recréation bulletin_published_pdf APPROVED sur le WABA 2379627572877752.
    //    Corps : parent {{1}} · élève {{2}} · classe {{3}} · période {{4}} ·
    //    évaluation {{5}} · moyenne {{6}} · rang {{7}} · lien {{8}} ·
    //    WhatsApp école {{9}} · téléphone école {{10}} (8-10 injectés par le
    //    service central : branding + pdfUrl).
    //    Header DOCUMENT : lien R2 direct quand disponible, sinon upload
    //    resumable du buffer (uploadDocumentHandle).
    const periodLabel = body.periodName || body.evaluationTypeName || 'la période courante';
    const isFeminine = body.studentGender === 'FEMALE' || body.studentGender === 'F';
    const averageScore = typeof body.generalAverage === 'number'
      ? Number(body.generalAverage).toFixed(2)
      : '—';
    const rankLabel = body.classRank != null
      ? `${body.classRank}${body.classRank === 1 ? (isFeminine ? 'ère' : 'er') : 'e'}`
        + (body.totalStudents ? ` sur ${body.totalStudents}` : '')
      : '—';
    // Lien R2/S3 = PDF direct (header link) ; lien de repli /bulletin/{token} =
    // page HTML (interdit en header link) → upload resumable du buffer.
    let headerDocumentLink: string | undefined;
    let headerDocumentHandle: string | undefined;
    if (pdfUrl && !fallbackShareToken) {
      headerDocumentLink = pdfUrl;
    } else if (buffer?.length) {
      headerDocumentHandle = await this.whatsappCloudService.uploadDocumentHandle(
        buffer, filename || 'bulletin.pdf',
      );
    }
    const cloud = await this.whatsappCloudService.send({
      tenantId: resolvedTenantId,
      module: 'exams',
      templateKey: 'bulletin_published',
      to: parentPhone,
      variables: {
        parent_name: parentName || 'Cher parent',
        student_name: body.studentName || 'l\'élève',
        class_name: body.className || '—',
        period_name: String(periodLabel),
        evaluation_label: body.evaluationTypeName || String(periodLabel),
        average_score: averageScore,
        rank_label: rankLabel,
        bulletin_link: pdfUrl || '',
        // ⭐ FIX « sans nom » (20/12) : nom de fichier lisible du PDF joint
        //    (affiché par WhatsApp sous le document).
        __header_document_filename: filename || 'bulletin.pdf',
        ...(headerDocumentHandle ? { __header_document_handle: headerDocumentHandle } : {}),
        ...(headerDocumentLink ? { __header_document_link: headerDocumentLink } : {}),
      },
      recipientName: parentName || undefined,
      recipientType: 'PARENT',
      recipientId: studentId || undefined,
      // ⭐ 2026-12-20 — contact DYNAMIQUE : directeur/directrice du niveau
      //    scolaire de l'élève (module examens — directive promoteur).
      contactContext: { studentId: studentId || undefined },
      relatedEntityId: studentId || undefined,
      relatedEntityType: 'ReportCard',
      triggeredBy: 'STAFF',
      triggeredByUserId: user?.id,
    });

    return {
      ...cloud,
      phone: parentPhone,
      parentName,
      hasPhone: true,
      pdfUrl,
      fallbackShareToken,
      filename,
      studentName: body.studentName,
    };
  }

  /**
   * ⭐ 2026-11-23 — GET /institutional-exams/bulletins/public/:token — PUBLIC
   *
   * Sert le PDF d'un bulletin partagé via WhatsApp (page publique
   * /bulletin/[token] — même pattern que /receipt/[token]/[id] du module
   * finance). Utilisé en REPLI quand l'archive R2/S3 est indisponible :
   * whatsapp-link stocke alors les octets dans bulletin_pdf_shares avec un
   * token secret (hex 48, expiration 30 jours) et met ce lien dans le
   * message — le parent obtient toujours son PDF.
   *
   * ⚠️ POST /whatsapp-send (API WhatsApp directe Gupshup) a été RETIRÉ sur
   *    retour promoteur : « nous n'utilisons pas l'API directe de WhatsApp,
   *    ça ne peut pas fonctionner par API directe » — le bouton utilise
   *    désormais le lien wa.me de whatsapp-link (pattern finance
   *    encaissement), envoyé depuis le téléphone de l'école.
   */
  @Public()
  @Get('public/:token')
  async getPublicSharedBulletin(
    @Param('token') token: string,
    @Res() res: Response,
  ) {
    if (!token || !/^[0-9a-f]{16,64}$/i.test(token)) {
      throw new NotFoundException('Lien de bulletin invalide.');
    }
    const share = await this.prisma.bulletinPdfShare.findUnique({
      where: { shareToken: token },
    }).catch(() => null);
    if (!share) throw new NotFoundException('Bulletin indisponible — lien inconnu.');
    if (share.expiresAt.getTime() < Date.now()) {
      // Purge opportuniste + message clair pour le parent
      await this.prisma.bulletinPdfShare.deleteMany({
        where: { expiresAt: { lt: new Date() } },
      }).catch(() => null);
      throw new NotFoundException('Ce lien de bulletin a expiré — demandez un nouvel envoi à l\'établissement.');
    }

    res.set({
      'Content-Type': 'application/pdf',
      'Content-Disposition': `attachment; filename="${share.fileName || 'bulletin.pdf'}"`,
      'Content-Length': share.pdf.length,
    });
    res.end(share.pdf);
  }

  /**
   * ⭐ Normalisation du numéro de tuteur pour wa.me — même règle que le module
   *    Finances (reçus) : « 01XXXXXXXX » (Bénin) → 229XXXXXXXX, +XXX → XXX…
   */
  private normalizePhoneForWaMe(phone: string | null): string {
    if (!phone) return '';
    let cleaned = phone.replace(/[\s\-().]/g, '').trim();
    if (/^01\d{8}$/.test(cleaned)) {
      cleaned = '229' + cleaned.substring(2);
    } else if (/^\d{8}$/.test(cleaned) && !cleaned.startsWith('00')) {
      cleaned = '229' + cleaned;
    } else if (cleaned.startsWith('+')) {
      cleaned = cleaned.substring(1);
    } else if (cleaned.startsWith('00')) {
      cleaned = cleaned.substring(2);
    }
    return cleaned;
  }

  /**
   * ⭐ private hydrateWhatsAppBodyFromReportCard (2026-12-09, parité mobile) —
   *    le WEB construit le payload complet du bulletin côté client (moyennes
   *    calculées dans le navigateur). L'APP MOBILE n'ayant pas ce moteur de
   *    calcul, elle appelle POST /whatsapp-link avec un corps minimal
   *    { studentId, periodId, scopeLang? } : cette méthode reconstruit
   *    subjects / moyenne / rang / classe / période depuis la ReportCard +
   *    ReportCardItems persistées par le workflow bulletins (générer →
   *    signer → envoyer).
   *
   *    ⭐ FIX 2026-12-15 (retour promoteur : « le bouton Aperçu / Enregistrer
   *    PDF / WhatsApp / Toute la classe ne fonctionne pas » — sous-onglet
   *    Bulletin d'évaluation, mobile) — CONTRAT DU GABARIT PDF respecté :
   *    - subjects = { name, score, qualitativeCode, isAbsent, appreciation,
   *      cm, cp, coefficient } — l'ANCIEN mapping émettait
   *      `average`/`weightedAverage`, clés que bulletin-pdf.service ne lit
   *      JAMAIS (il lit `score`/`cm`/`cp`) → bulletin rendu VIDE ;
   *    - stats complètes : classAverage / highestAverage / lowestAverage /
   *      totalStudents calculées sur les fiches de la CLASSE (même période),
   *      plus classSize ;
   *    - evaluationTypeId / evaluationTypeName / evaluationTypeCode propagés
   *      depuis la ReportCard (le libellé du PDF ne restera plus brut).
   *    Retourne false si aucune fiche n'existe — l'appelant tente alors le
   *    repli « depuis les notes VALIDÉES » (hydrateWhatsAppBodyFromValidated
   *    Grades) puis jette une erreur explicite si les deux échouent.
   */
  private async hydrateWhatsAppBodyFromReportCard(
    resolvedTenantId: string | undefined,
    academicYearId: string,
    body: any,
  ): Promise<boolean> {
    if (!resolvedTenantId || !body?.studentId || !body?.periodId) return false;
    // ⭐ FIX 2026-12-20 (retour promoteur : « le bulletin envoyé par WhatsApp
    //    n'a AUCUNE note — seulement l'en-tête du tableau ») — la fiche était
    //    choisie par { studentId, quarterId } SEUL, sans evaluationTypeId ni
    //    tri : avec plusieurs fiches par trimestre (Vue par matière + chaque
    //    évaluation), findFirst renvoyait une fiche SANS ReportCardItems
    //    (ex. fiche « Vue par matière » jamais alimentée) → subjects=[] →
    //    PDF vide de notes. Désormais :
    //      1. le type d'évaluation demandé (body.evaluationTypeId) filtre la
    //         recherche quand il est fourni (le flux UI sélectionne
    //         l'évaluation → on rend LA fiche de CETTE évaluation) ;
    //      2. les fiches candidates sont triées createdAt DESC ;
    //      3. on PRÉFÈRE toujours une fiche qui PORTE des items (des notes) —
    //         une fiche vide ne masque plus les données réelles ;
    //      4. repli : ⭐ SUPERSEDÉ 2026-12-26 — l'ancien « toutes les fiches de
    //         la période » servait la DERNIÈRE fiche créée (EM2) quand le type
    //         demandé (EC) n'en avait pas → anomalie « envoi groupé EC,
    //         parents reçoivent EM2 ». Le repli est désormais restreint au
    //         MÊME type (fiche, puis notes VALIDÉES filtrées) — échec honnête
    //         sinon. Les fiches sans notes restent exclues (point 3 intact).
    const baseWhere: any = {
      tenantId: resolvedTenantId,
      academicYearId,
      studentId: body.studentId,
      quarterId: body.periodId,
    };
    const findCards = (where: any): Promise<any[]> =>
      this.prisma.reportCard
        .findMany({
          where,
          include: {
            items: { include: { subject: { select: { name: true } } } },
          },
          orderBy: { createdAt: 'desc' },
        })
        .catch(() => []);
    const withNotes = (rows: any[]): any[] =>
      rows.filter((c: any) => Array.isArray(c.items) && c.items.length > 0);
    let withItems: any[] = [];
    if (body.evaluationTypeId) {
      // ⭐ 2026-12-26 — ANOMALIE « envoi groupé EC → parents reçoivent EM2 »
      //    (Mon Avenir Plus) : l'ANCIEN repli (ci-dessous, supprimé) reprenait
      //    TOUTES les fiches de la période (tri createdAt DESC) quand le type
      //    demandé n'avait aucune fiche avec des notes → le bulletin ENVOYÉ
      //    était celui de la DERNIÈRE évaluation créée (EM2) au lieu de
      //    l'évaluation demandée (EC). Désormais : quand un type est demandé,
      //    AUCUNE fiche d'un autre type ne peut être servie. Repli unique =
      //    « notes VALIDÉES » du MÊME type (hydrateWhatsAppBodyFromValidated
      //    Grades, désormais filtré par type) ; sinon échec honnête de l'envoi
      //    (visible dans le bilan du groupé) — jamais un mauvais bulletin.
      withItems = withNotes(
        await findCards({ ...baseWhere, evaluationTypeId: body.evaluationTypeId }),
      );
    } else {
      // Sans type demandé : fiches d'ÉVALUATION d'abord (typées, les plus
      // récentes — flux « Bulletin d'évaluation »), puis fiches de période
      // NON typées (trimestriel/annuel) en repli — une fiche d'évaluation ne
      // doit pas masquer le bulletin de période, ni l'inverse.
      withItems = withNotes(
        await findCards({ ...baseWhere, evaluationTypeId: { not: null } }),
      );
      if (withItems.length === 0) {
        withItems = withNotes(await findCards(baseWhere));
      }
    }
    // ⭐ INCIDENT 2026-12-21 (retour parents CSP Mon Avenir Plus : « bulletin
    //    reçu SANS notes — moyenne 0.00/20, aucune matière ») — les envois du
    //    20/12 17:55-17:57 ont rendu des PDF VIDES depuis des fiches-coquilles
    //    SANS items (créées vides par un flux de masse) : la fiche retenue
    //    (cards[0]) existait mais sans aucune note → subjects=[] → PDF 0.00
    //    transmis au parent. Désormais : AUCUNE fiche avec des notes ⇒ return
    //    false → le repli « notes VALIDÉES » (hydrateWhatsAppBodyFromValidated
    //    Grades) produit les vraies notes, ou l'envoi échoue HONNÊTEMENT —
    //    jamais de bulletin erroné transmis.
    const card = withItems[0] || null;
    if (!card) return false;

    const [student, enrollment, quarter, academicYear, classmates] = await Promise.all([
      this.prisma.student
        .findUnique({
          where: { id: body.studentId },
          select: { firstName: true, lastName: true, gender: true, matricule: true },
        })
        .catch(() => null),
      this.prisma.studentEnrollment
        .findFirst({
          where: { tenantId: resolvedTenantId, academicYearId, studentId: body.studentId },
          select: {
            // ⭐ 2026-12-18 — classId : nécessaire pour recalculer le libellé
            //    enrichi (mois par DATE DE FIN) depuis les évaluations
            //    programmées de la classe × période.
            classId: true,
            class: { select: { name: true, schoolLevel: { select: { code: true } } } },
            schoolLevel: { select: { code: true } },
          },
        })
        .catch(() => null),
      this.prisma.quarter
        .findFirst({ where: { id: body.periodId }, select: { name: true } })
        .catch(() => null),
      this.prisma.academicYear
        .findFirst({ where: { id: academicYearId }, select: { label: true, name: true } })
        .catch(() => null),
      // ⭐ FIX 2026-12-15 — stats de la CLASSE : fiches de la même période +
      //    même niveau (miroir du compteur web « sur N »).
      this.prisma.reportCard
        .findMany({
          where: {
            tenantId: resolvedTenantId,
            academicYearId,
            quarterId: body.periodId,
            schoolLevelId: (card as any).schoolLevelId,
          },
          select: { studentId: true, overallAverage: true },
        })
        .catch(() => [] as Array<{ studentId: string; overallAverage: number }>),
    ]);

    const items: any[] = Array.isArray((card as any).items) ? (card as any).items : [];
    const subjects = items
      .map((it: any) => {
        // comments peut contenir le JSON {cm, cp, comment} persisté par la
        // saisie CM/CP du primaire — on le déplie comme grades.service.
        let cm: number | null = null;
        let cp: number | null = null;
        let appreciation: string = it.comments ?? '';
        if (appreciation && appreciation.startsWith('{') && appreciation.includes('"cm"')) {
          try {
            const parsed = JSON.parse(appreciation);
            cm = parsed.cm ?? null;
            cp = parsed.cp ?? null;
            appreciation = parsed.comment ?? '';
          } catch {
            // texte libre — conservé tel quel
          }
        }
        const avgNum = it.average == null || isNaN(Number(it.average)) ? null : Number(it.average);
        const coefNum = Number(it.coefficient ?? 1) || 1;
        return {
          name: it.subject?.name ?? 'Matière',
          // ⭐ subjectId : jointure avec les grades (CM/CP réels, ci-dessous).
          subjectId: it.subjectId ?? null,
          // ⭐ CONTRAT PDF : `score` (et non `average`) — bulletin-pdf.service
          //    lit s.score / s.cm / s.cp / s.qualitativeCode / s.isAbsent.
          score: avgNum,
          qualitativeCode: null,
          isAbsent: false,
          appreciation: appreciation || '',
          // ⭐ 2026-12-29 — EPS d'un élève inapte au sport (persistée avec
          // comments='INAPTE') : affichée mais EXCLUE des totaux de moyennes.
          isInapte: (appreciation || '').trim().toUpperCase() === 'INAPTE',
          cm: cm == null ? null : Number(cm),
          cp: cp == null ? null : Number(cp),
          coefficient: coefNum,
          rank: it.rank ?? null,
          // ⭐ 2026-12-24 — CONDUITE coefficient 1 (totaux PDF secondaire) : le
          //    gabarit trimestriel lit s.secMoyenne / s.secCoef / s.secNoteCoef.
          //    Sans ces champs, les lignes hydratées depuis la fiche persistée
          //    (mobile) affichaient « — » partout avec coef 1 → « TOTAL DES
          //    COEFFICIENTS » réduit (voire = 1, seulement la Conduite) et
          //    « TOTAL DES MOYENNES » faux. secHasSlot: false = pas de
          //    composantes INT/DS sur une fiche (les colonnes affichent « — »
          //    et non « ABS »).
          secMoyenne: avgNum,
          secCoef: coefNum,
          secNoteCoef: avgNum != null ? avgNum * coefNum : null,
          secRank: it.rank ?? null,
          secHasSlot: false,
          secInt1: null,
          secInt2: null,
          secMoyInter: null,
          secDs1: null,
          secDs2: null,
        };
      })
      .sort((a: any, b: any) => String(a.name).localeCompare(String(b.name)));
    const countedSubjects = subjects.filter((x: any) => !x.isInapte);
    const totalCoefficient = countedSubjects.reduce(
      (s: number, x: any) => s + (Number(x.coefficient) || 0), 0,
    );
    const totalWeighted = countedSubjects.reduce(
      (s: number, x: any) => s + (Number(x.score) || 0) * (Number(x.coefficient) || 0), 0,
    );

    // ⭐ FIX 2026-12-15 — stats complètes de la classe (moyenne de classe,
    //    plus forte / plus faible, effectif) — champs lus par le gabarit PDF.
    const averages: number[] = (classmates as any[])
      .map((c: any) => Number(c?.overallAverage))
      .filter((v: number) => Number.isFinite(v));
    const classAverage =
      averages.length > 0
        ? averages.reduce((s: number, v: number) => s + v, 0) / averages.length
        : null;
    const highestAverage = averages.length > 0 ? Math.max(...averages) : null;
    const lowestAverage = averages.length > 0 ? Math.min(...averages) : null;
    // ⭐ FIX « 21e sur 9 » / « Effectif : 9 » (retour promoteur 20/12) —
    //    l'effectif affiché doit être celui de la CLASSE (enrôlements réels,
    //    ex. CP A = 43 élèves), PAS le nombre de fiches du NIVEAU scolaire
    //    (les fiches sont partagées par level → 9 = artefact). Repli : fiches
    //    de classe puis fiches du niveau, pour ne jamais afficher 0.
    let classSize: number | null = null;
    if (enrollment?.classId) {
      classSize = await this.prisma.studentEnrollment
        .count({
          where: { tenantId: resolvedTenantId, academicYearId, classId: enrollment.classId },
        })
        .catch(() => null);
    }
    if (!classSize && enrollment?.classId) {
      classSize = await this.prisma.classStudent
        .count({
          where: {
            tenantId: resolvedTenantId,
            academicYearId,
            classId: enrollment.classId,
            status: 'ACTIVE',
          },
        })
        .catch(() => null);
    }
    if (!classSize) classSize = averages.length || null;

    // ⭐ FIX CRITIQUE (retour promoteur 20/12 : « le bulletin CP A n'a aucune
    //    note ») — le NIVEAU ne doit PAS venir de student_enrollments.schoolLevelId
    //    (colonne dénormalisée : chez CSP les enrôlements CP A/CP B portent
    //    « MATERNELLE » alors que la CLASSE est PRIMAIRE) ni de
    //    report_cards.schoolLevelId (copiée de l'enrôlement au moment de la
    //    génération). Le niveau VÉRIDIQUE est celui de la CLASSE
    //    (classes.schoolLevelId → PRIMAIRE) — sinon le gabarit maternelle
    //    (TS/S/PS) est rendu à la place du gabarit primaire (CM/CP/Total /20)
    //    et les notes numériques n'apparaissent jamais.
    const classLevelCode = String(
      (enrollment as any)?.class?.schoolLevel?.code ?? '',
    ).toUpperCase();
    const enrollmentLevelCode = String(enrollment?.schoolLevel?.code ?? '').toUpperCase();
    const levelCode = classLevelCode || enrollmentLevelCode;
    const isMaternelle = levelCode.includes('MAT');
    const isSecondaryLevel = levelCode.includes('SEC');

    // ⭐ CM/CP RÉELS depuis les grades VALIDÉS de l'évaluation (même source que
    //    le web : grade.comment JSON {cm, cp, comment}) — les ReportCardItems
    //    ne portent que l'agrégat (average) et l'appréciation en texte libre,
    //    donc le gabarit primaire recevait cm/cp null (approximation 0,9 au
    //    mieux). Portée : l'évaluation demandée, sinon toutes les évaluations
    //    programmées de la classe pour la période. Best-effort, jamais bloquant.
    if (enrollment?.classId && subjects.length > 0) {
      try {
        const evalWhere: any = {
          tenantId: resolvedTenantId,
          classId: enrollment.classId,
          periodId: body.periodId,
        };
        if (body.evaluationTypeId) evalWhere.evaluationTypeId = body.evaluationTypeId;
        const evals = await this.prisma.evaluation
          .findMany({ where: evalWhere, select: { id: true } })
          .catch(() => []);
        if (evals.length > 0) {
          const gradeRows = await this.prisma.grade
            .findMany({
              where: {
                tenantId: resolvedTenantId,
                studentId: body.studentId,
                evaluationId: { in: evals.map((e: any) => e.id) },
                status: 'VALIDATED',
              },
              select: { subjectId: true, score: true, comment: true, isAbsent: true },
            })
            .catch(() => []);
          const bySubject = new Map<string, any>();
          for (const g of gradeRows) {
            // Dernière note gagnante par matière (sécurité multi-lignes).
            bySubject.set(g.subjectId, g);
          }
          for (const s of subjects) {
            const g = bySubject.get((s as any).subjectId || '');
            if (!g) continue;
            if (typeof g.score === 'number' || g.score != null) {
              (s as any).score = Number(g.score);
            }
            if (g.comment && String(g.comment).startsWith('{') && String(g.comment).includes('"cm"')) {
              try {
                const parsed = JSON.parse(g.comment);
                if (parsed.cm != null) (s as any).cm = Number(parsed.cm);
                if (parsed.cp != null) (s as any).cp = Number(parsed.cp);
                if (parsed.comment) (s as any).appreciation = parsed.comment;
              } catch {
                // commentaire non JSON — conservé tel quel
              }
            }
            if (g.isAbsent) (s as any).isAbsent = true;
          }
        }
      } catch {
        // best-effort : sans grades, cm/cp retombent sur l'approximation du gabarit
      }
    }

    body.subjects = subjects;
    body.generalAverage = card.overallAverage;
    body.classRank = (card as any).rank ?? null;
    body.classAverage = body.classAverage ?? classAverage;
    body.highestAverage = body.highestAverage ?? highestAverage;
    body.lowestAverage = body.lowestAverage ?? lowestAverage;
    body.classSize = classSize;
    body.totalStudents = classSize;
    body.totalCoefficient = totalCoefficient;
    body.totalWeighted = totalWeighted;
    body.isMaternelle = isMaternelle;
    body.isSecondaryLevel = isSecondaryLevel;
    body.isSecondary = isSecondaryLevel && body.scopeLang !== 'EN';
    // ⭐ FIX 2026-12-17 (retour promoteur) — ANNOTATIONS en mode hydraté
    //    (mobile / fiche persistée) : la ReportCard porte les annotations
    //    saisies au web (assiduité, discipline, défauts majeurs, qualités
    //    remarquables, analyse, visa directeur). Sans cette copie, le PDF
    //    mobile affichait ces champs VIDES (lignes pointillées) même quand
    //    ils étaient remplis — le rendu manuscrit rouge n'apparaissait jamais.
    body.assiduite = body.assiduite || (card as any).assiduite || null;
    body.discipline = body.discipline || (card as any).discipline || null;
    body.defautsMajeurs = body.defautsMajeurs || (card as any).defautsMajeurs || null;
    body.qualitesRemarquables = body.qualitesRemarquables || (card as any).qualitesRemarquables || null;
    body.analyseRecommandations = body.analyseRecommandations || (card as any).analyseRecommandations || null;
    body.directorVisa = body.directorVisa || (card as any).directorVisa || null;
    // ⭐ FIX 2026-12-15 — libellé du type d'évaluation propagé (le PDF n'a
    //    plus un titre vide / code brut quand il vient du mode hydraté).
    // ⭐⭐ FIX 2026-12-26 — 2e vague de l'anomalie « envoi groupé EC → parents
    //    reçoivent EM2 » (Mon Avenir Plus, preuve DB 12:52) : les fiches
    //    créées AVANT le fix d'agrégation (11:50 UTC) portent des champs
    //    DÉNORMALISÉS EMPOISONNÉS — evaluationTypeCode=« EM2 » et
    //    evaluationTypeName=« Évaluation mensuelle 2 – … » sur des fiches
    //    typées EC (36 fiches constatées, notes pourtant EC). La sélection de
    //    la fiche par evaluationTypeId était donc CORRECTE (bonnes notes) mais
    //    l'ancien code recopiait code+nom de la fiche quand le body ne les
    //    portait pas, puis l'auto-correction du mois (ci-dessous) réimposait
    //    le libellé du CODE EMPOISONNÉ par-dessus le libellé CORRECT envoyé
    //    par le web → PDF et message WhatsApp titrés « Évaluation mensuelle 2 »
    //    avec des notes EC. Désormais, quand le type est DEMANDÉ
    //    (body.evaluationTypeId), le code et le nom sont résolus depuis la
    //    TABLE evaluation_types (source de vérité) — jamais depuis la fiche —
    //    et la fiche est auto-réparée si ses champs dénormalisés divergent
    //    (même contrat que persistBulletinDocument, qui répare aussi).
    const requestedEvalType: { id: string; code: string | null; name: string } | null = body.evaluationTypeId
      ? await this.prisma.evaluationType
          .findUnique({
            where: { id: body.evaluationTypeId },
            select: { id: true, code: true, name: true },
          })
          .catch(() => null)
      : null;
    if (requestedEvalType) {
      body.evaluationTypeId = requestedEvalType.id;
      body.evaluationTypeCode = requestedEvalType.code || body.evaluationTypeCode || null;
      body.evaluationTypeName = requestedEvalType.name || body.evaluationTypeName || null;
      // Auto-réparation de la fiche (données empoisonnées par l'ancien bug) —
      // best-effort, jamais bloquant pour l'envoi.
      if (
        ((card as any).evaluationTypeCode ?? null) !== (body.evaluationTypeCode ?? null) ||
        ((card as any).evaluationTypeName ?? null) !== (body.evaluationTypeName ?? null)
      ) {
        await this.prisma.reportCard
          .update({
            where: { id: (card as any).id },
            data: {
              evaluationTypeId: requestedEvalType.id,
              evaluationTypeCode: body.evaluationTypeCode,
              evaluationTypeName: body.evaluationTypeName,
            },
          })
          .catch(() => null);
      }
    } else {
      if (!(body.evaluationTypeName) && (card as any).evaluationTypeName) {
        body.evaluationTypeName = (card as any).evaluationTypeName;
      }
      if (!(body.evaluationTypeId) && (card as any).evaluationTypeId) {
        body.evaluationTypeId = (card as any).evaluationTypeId;
      }
      if (!(body.evaluationTypeCode) && (card as any).evaluationTypeCode) {
        body.evaluationTypeCode = (card as any).evaluationTypeCode;
      }
    }
    // ⭐ 2026-12-18 — AUTO-CORRECTION DU MOIS (exigence promoteur) : les
    //    fiches générées AVANT la règle « mois par DATE DE FIN » peuvent
    //    porter un mois erroné (une évaluation 30 oct → 2 nov avait été
    //    considérée « mois d'octobre » parce qu'octobre figurait dans la
    //    date de DÉBUT). On RECALCULE le libellé enrichi depuis les
    //    évaluations programmées de la classe × période (tous statuts) :
    //    le mois vient de la date de FIN, et la 2e évaluation du trimestre
    //    est poussée au mois suivant si elle « collisionne » avec la 1re.
    //    Les colonnes du tableau PDF (EM1/EM2/EC/EP, INT/DS, FCA/SCA/EXAM)
    //    sont également fournies quand le client ne les envoie pas (mobile).
    try {
      const scopeLabels = await this.buildEvalLabelsForScope(
        resolvedTenantId,
        academicYearId,
        enrollment?.classId ?? null,
        body.periodId,
        String(body.scopeLang ?? '').toUpperCase() === 'EN',
      );
      const codeKey = String(body.evaluationTypeCode ?? '').toUpperCase().trim();
      if (codeKey && scopeLabels.byCode.has(codeKey)) {
        body.evaluationTypeName = scopeLabels.byCode.get(codeKey)!;
      }
      if (!body.evalColumnLabels || typeof body.evalColumnLabels !== 'object') {
        body.evalColumnLabels = scopeLabels.columnLabels;
      }
    } catch {
      // Silent fail — on garde le libellé persisté de la fiche.
    }
    body.studentName =
      body.studentName ||
      [student?.firstName, student?.lastName].filter(Boolean).join(' ') ||
      null;
    body.studentMatricule = body.studentMatricule || student?.matricule || null;
    body.studentGender = body.studentGender || student?.gender || null;
    body.admissionNumber = body.admissionNumber || student?.matricule || null;
    body.className = body.className || enrollment?.class?.name || null;
    body.periodName = body.periodName || quarter?.name || null;
    body.academicYearName =
      body.academicYearName || academicYear?.label || academicYear?.name || '';
    return true;
  }

  /**
   * ⭐ NEW 2026-12-15 — hydrateWhatsAppBodyFromValidatedGrades — REPLI au
   *    mode « fiche persistée » : reconstruit le bulletin d'évaluation depuis
   *    les évaluations VALIDÉES de la classe (exam_grades), SANS exiger que
   *    « Générer les bulletins » (workflow ReportCard) ait été lancé.
   *    C'est exactement la donnée affichée à l'écran par le sous-onglet
   *    « Bulletin d'évaluation » du mobile (évaluations VALIDATED → grilles
   *    batchées → bulletin par élève) — le PDF correspond donc à ce que la
   *    direction voit, et les boutons Aperçu / Enregistrer PDF / WhatsApp /
   *    Toute la classe fonctionnent même sans workflow.
   *
   *    Mapping par niveau (miroir du rendu écran exams_bulletin_docs.dart) :
   *    - maternelle FR : qualitativeCode TS/S/PS → subjects[].qualitativeCode ;
   *    - primaire FR : score = CM + CP (grade.comment JSON) → score + cm/cp ;
   *    - secondaire FR : slots INT1/INT2/DS1/DS2 (sec*) ou évaluation simple ;
   *    - piste EN : composants FCA/SCA/EXAM → firstCA/secondCA/exam/total.
   */
  private async hydrateWhatsAppBodyFromValidatedGrades(
    resolvedTenantId: string | undefined,
    academicYearId: string,
    body: any,
  ): Promise<boolean> {
    if (!resolvedTenantId || !body?.studentId || !body?.periodId) return false;

    // 1. Classe de l'élève (enrollment, repli class_students piste anglophone).
    const enrollment = await this.prisma.studentEnrollment
      .findFirst({
        where: { tenantId: resolvedTenantId, academicYearId, studentId: body.studentId },
        select: {
          classId: true,
          schoolLevel: { select: { code: true } },
          class: { select: { name: true } },
        },
      })
      .catch(() => null);
    let classId: string | null = enrollment?.classId ?? null;
    let levelCode = String(enrollment?.schoolLevel?.code ?? '').toUpperCase();
    if (!classId) {
      const cs = await this.prisma.classStudent
        .findFirst({
          where: {
            tenantId: resolvedTenantId,
            academicYearId,
            studentId: body.studentId,
            status: 'ACTIVE',
          },
          select: { classId: true, schoolLevel: { select: { code: true } } },
        })
        .catch(() => null);
      if (cs?.classId) {
        classId = cs.classId;
        levelCode = String(cs.schoolLevel?.code ?? '').toUpperCase();
      }
    }
    if (!classId) return false;

    // 2. Évaluations VALIDÉES de la classe pour la période (source écran).
    //    ⭐ 2026-12-26 — ANOMALIE « envoi groupé EC → parents reçoivent EM2 »
    //    (Mon Avenir Plus) : ce repli agrégeait les évaluations VALIDÉES de
    //    TOUS les types de la période ; matière par matière, la DERNIÈRE
    //    évaluation créée gagnait (mainBySubject écrasé à chaque tour) → le
    //    bulletin reconstruit portait les notes d'EM2 alors que l'EC était
    //    demandée. Désormais : un type demandé (piste FR) filtre les
    //    évaluations — les notes servies sont EXCLUSIVEMENT celles de
    //    l'évaluation demandée ; aucune validée de ce type ⇒ échec honnête.
    //    Piste EN : sans filtre — le Report Book agrège par nature
    //    FCA+SCA+EXAM (composants de types distincts).
    const isEn = String(body.scopeLang ?? '').toUpperCase() === 'EN';
    const evalWhere: any = {
      tenantId: resolvedTenantId,
      academicYearId,
      classId,
      periodId: body.periodId,
      status: 'VALIDATED',
    };
    if (body.evaluationTypeId && !isEn) {
      evalWhere.evaluationTypeId = body.evaluationTypeId;
    }
    const evals = await this.prisma.evaluation
      .findMany({
        where: evalWhere,
        include: {
          subject: { select: { name: true, coefficient: true } },
          evaluationType: { select: { id: true, name: true, code: true } },
        },
        orderBy: { createdAt: 'asc' },
      })
      .catch(() => [] as any[]);
    if (evals.length === 0) return false;

    // 3. Notes de ces évaluations (toute la classe — pour moyennes/rangs).
    const grades = await this.prisma.grade
      .findMany({
        where: {
          tenantId: resolvedTenantId,
          evaluationId: { in: evals.map((e: any) => e.id) },
        },
        select: {
          studentId: true,
          evaluationId: true,
          subjectId: true,
          score: true,
          qualitativeCode: true,
          isAbsent: true,
          absenceType: true,
          comment: true,
        },
      })
      .catch(() => [] as any[]);
    const byStudent = new Map<string, Map<string, any>>();
    for (const g of grades as any[]) {
      if (!g?.studentId || !g?.evaluationId) continue;
      const rec = byStudent.get(g.studentId) ?? new Map<string, any>();
      rec.set(g.evaluationId, g);
      byStudent.set(g.studentId, rec);
    }
    const rows = byStudent.get(body.studentId);
    if (!rows || rows.size === 0) return false;

    // 4. Slot par évaluation (miroir secondaryNoteKey mobile/web) + composant
    //    EN (FCA/SCA/EXAM).
    const SECONDARY_SLOTS = ['INT1', 'INT2', 'DS1', 'DS2'];
    const slotOf = (ev: any): string | null => {
      const code = String(ev?.evaluationType?.code ?? '').toUpperCase().trim();
      const name = String(ev?.evaluationType?.name ?? '').toUpperCase().trim();
      if (code === 'INT1' || code === 'IE1') return 'INT1';
      if (code === 'INT2' || code === 'IE2') return 'INT2';
      if (code === 'DS1') return 'DS1';
      if (code === 'DS2') return 'DS2';
      if (name.includes('INTERROGATION') && name.includes('1')) return 'INT1';
      if (name.includes('INTERROGATION') && name.includes('2')) return 'INT2';
      if (name.includes('DEVOIR SURVEILL') && name.includes('1')) return 'DS1';
      if (name.includes('DEVOIR SURVEILL') && name.includes('2')) return 'DS2';
      return null;
    };
    const enComponentOf = (ev: any): 'CA1' | 'CA2' | 'EXAM' | null => {
      const code = String(ev?.evaluationType?.code ?? '').toUpperCase().trim();
      const name = String(ev?.evaluationType?.name ?? '').toUpperCase().trim();
      if (code === 'FCA' || name.includes('FIRST')) return 'CA1';
      if (code === 'SCA' || name.includes('SECOND')) return 'CA2';
      if (code === 'EXAM' || name.includes('EXAM')) return 'EXAM';
      return null;
    };
    const cmCpOf = (g: any): { cm: number | null; cp: number | null; text: string } => {
      const raw = typeof g?.comment === 'string' ? g.comment : '';
      if (raw.startsWith('{') && raw.includes('"cm"')) {
        try {
          const p = JSON.parse(raw);
          return {
            cm: p.cm == null ? null : Number(p.cm),
            cp: p.cp == null ? null : Number(p.cp),
            text: p.comment ?? '',
          };
        } catch {
          // JSON invalide — traité comme texte libre
        }
      }
      return { cm: null, cp: null, text: raw };
    };
    const numOrNull = (v: any): number | null =>
      v == null ? null : (typeof v === 'number' ? v : Number(v) || null);

    // ⭐ 2026-12-26 — AUDIT GROUPÉ : demande TYPÉE (évaluation précise demandée
    //    — piste FR) = bulletin d'ÉVALUATION, pas vue consolidée : chaque
    //    matière porte LA note de CETTE évaluation (miroir web
    //    buildBulletinPayload : score simple + rang de matière), même pour les
    //    slots secondaires (INT1 demandé = colonne Note du tableau simple).
    const typedFrRequest = !!body.evaluationTypeId;

    // Scores par évaluation sur TOUTE la classe — rangs PAR MATIÈRE (colonne
    // « Rang » du tableau d'évaluation, miroir web sc.subjectRank). Les
    // absents (isAbsent) sont exclus, comme pour la moyenne générale.
    const classScoresByEval = new Map<string, Array<{ sid: string; val: number }>>();
    for (const [sid, rec] of byStudent.entries()) {
      for (const ev of evals as any[]) {
        const g = rec.get(ev.id);
        if (!g || g.isAbsent === true) continue;
        const cc = cmCpOf(g);
        const sc = numOrNull(g.score);
        const v = sc != null ? sc : (cc.cm != null || cc.cp != null ? (cc.cm ?? 0) + (cc.cp ?? 0) : null);
        if (v == null) continue;
        const arr = classScoresByEval.get(ev.id) ?? [];
        arr.push({ sid, val: v });
        classScoresByEval.set(ev.id, arr);
      }
    }
    const rankOfEval = (evalId: string, sid: string): number | null => {
      const arr = classScoresByEval.get(evalId);
      if (!arr || arr.length === 0) return null;
      const sorted = [...arr].sort((a, b) => b.val - a.val);
      const idx = sorted.findIndex((r) => r.sid === sid);
      return idx >= 0 ? idx + 1 : null;
    };

    // 5. Agrégation par matière — évaluation principale (non typée) + slots.
    //    (isEn déclaré en §2 — filtrage par type d'évaluation demandé.)
    const mainBySubject = new Map<string, any>();
    const slotsBySubject = new Map<string, Map<string, { ev: any; g: any }>>();
    const enBySubject = new Map<string, Map<string, { ev: any; g: any }>>();
    for (const ev of evals as any[]) {
      const sid = String(ev.subjectId ?? '');
      if (!sid) continue;
      const g = rows.get(ev.id);
      const slot = slotOf(ev);
      const comp = enComponentOf(ev);
      if (isEn && comp) {
        const rec = enBySubject.get(sid) ?? new Map<string, { ev: any; g: any }>();
        rec.set(comp, { ev, g });
        enBySubject.set(sid, rec);
      } else if (!typedFrRequest && slot && SECONDARY_SLOTS.includes(slot)) {
        const rec = slotsBySubject.get(sid) ?? new Map<string, { ev: any; g: any }>();
        rec.set(slot, { ev, g });
        slotsBySubject.set(sid, rec);
      } else if (g) {
        mainBySubject.set(sid, { ev, g });
      }
    }

    // 6. Ordre des matières : gabarit de la classe (class_subjects — lié à la
    //    classe physique OU à sa classe officielle, miroir mobile), repli
    //    ordre d'arrivée (miroir bBuildStudents écran).
    let orderedSubjects: Array<{ id: string; name: string }> = [];
    try {
      const physical = await this.prisma.class
        .findUnique({ where: { id: classId }, select: { officialClassId: true, name: true } })
        .catch(() => null);
      const csWhere: any = {
        tenantId: resolvedTenantId,
        academicYearId,
        OR: [
          { classId },
          ...(physical?.officialClassId
            ? [{ academicClassId: physical.officialClassId }]
            : []),
        ],
      };
      const csRows = await this.prisma.classSubject
        .findMany({
          where: csWhere,
          select: { subjectId: true },
          orderBy: { createdAt: 'asc' },
        })
        .catch(() => [] as any[]);
      const seen = new Set<string>();
      for (const cs of csRows as any[]) {
        const sid = String(cs.subjectId ?? '');
        if (sid && !seen.has(sid)) {
          seen.add(sid);
          orderedSubjects.push({ id: sid, name: '' });
        }
      }
    } catch {
      // repli : ordre d'arrivée ci-dessous
    }
    for (const sid of [...mainBySubject.keys(), ...slotsBySubject.keys(), ...enBySubject.keys()]) {
      if (!orderedSubjects.some((s) => s.id === sid)) {
        orderedSubjects.push({ id: sid, name: '' });
      }
    }

    const subjectName = (sid: string, ev: any): string =>
      String(ev?.subject?.name ?? ev?.evaluationType?.name ?? 'Matière');

    const enGradeFor = (t: number | null): string | null => {
      if (t == null) return null;
      if (t >= 90) return 'A+';
      if (t >= 80) return 'A';
      if (t >= 70) return 'B';
      if (t >= 60) return 'C';
      if (t >= 50) return 'D';
      return 'F';
    };
    const enRemarkFor = (t: number | null): string => {
      if (t == null) return '—';
      if (t >= 90) return 'Outstanding';
      if (t >= 80) return 'Very Good';
      if (t >= 70) return 'Good';
      if (t >= 60) return 'Fair';
      if (t >= 50) return 'Pass';
      if (t >= 40) return 'Weak';
      return 'Very Weak';
    };

    const subjects: any[] = [];
    for (const subj of orderedSubjects) {
      const sid = subj.id;
      const main = mainBySubject.get(sid);
      const slots = slotsBySubject.get(sid);
      const en = enBySubject.get(sid);
      if (isEn && en && en.size > 0) {
        // Piste EN — Report Book /100 (1st CA + 2nd CA + Exam).
        const fca = numOrNull(en.get('CA1')?.g?.score);
        const sca = numOrNull(en.get('CA2')?.g?.score);
        const exm = numOrNull(en.get('EXAM')?.g?.score);
        const parts = [fca, sca, exm].filter((v): v is number => v != null);
        const total = parts.length > 0 ? parts.reduce((s, v) => s + v, 0) : null;
        const ev0 = (en.get('CA1') ?? en.get('CA2') ?? en.get('EXAM'))?.ev;
        const g0 = (en.get('CA1') ?? en.get('CA2') ?? en.get('EXAM'))?.g;
        subjects.push({
          id: sid,
          name: subjectName(sid, ev0),
          score: total,
          qualitativeCode: null,
          isAbsent: parts.length === 0 && (g0?.isAbsent ?? false),
          absenceType: g0?.absenceType ?? null,
          appreciation: cmCpOf(g0).text || '—',
          cm: null,
          cp: null,
          firstCA: fca,
          secondCA: sca,
          exam: exm,
          total,
          grade: enGradeFor(total),
          remark: enRemarkFor(total),
        });
      } else if (main) {
        const cc = cmCpOf(main.g);
        const sc = numOrNull(main.g.score);
        const score = sc != null ? sc : (cc.cm != null || cc.cp != null ? (cc.cm ?? 0) + (cc.cp ?? 0) : null);
        subjects.push({
          id: sid,
          name: subjectName(sid, main.ev),
          score,
          qualitativeCode: main.g.qualitativeCode ?? null,
          isAbsent: main.g.isAbsent === true,
          absenceType: main.g.absenceType ?? null,
          appreciation: cc.text || '',
          cm: cc.cm,
          cp: cc.cp,
          // ⭐ 2026-12-26 — rang PAR MATIÈRE depuis les notes de la classe
          //    (colonne « Rang » du tableau simple — miroir web sc.subjectRank).
          subjectPosition: rankOfEval(main.ev.id, body.studentId),
        });
      } else if (slots && slots.size > 0) {
        // Secondaire consolidé — moyenne INT1/INT2 puis (MoyInt+DS1+DS2)/3.
        const slotVal = (key: string): number | null => numOrNull(slots.get(key)?.g?.score);
        const int1 = slotVal('INT1');
        const int2 = slotVal('INT2');
        const ds1 = slotVal('DS1');
        const ds2 = slotVal('DS2');
        const moyInter =
          int1 != null && int2 != null ? (int1 + int2) / 2 : (int1 ?? int2);
        const present = [moyInter, ds1, ds2].filter((v): v is number => v != null);
        const moyenne =
          present.length > 0 ? present.reduce((s, v) => s + v, 0) / present.length : null;
        const ev0 = (slots.get('INT1') ?? slots.get('INT2') ?? slots.get('DS1') ?? slots.get('DS2'))!.ev;
        const g0 = (slots.get('INT1') ?? slots.get('INT2') ?? slots.get('DS1') ?? slots.get('DS2'))!.g;
        subjects.push({
          id: sid,
          name: subjectName(sid, ev0),
          score: moyenne,
          qualitativeCode: null,
          isAbsent: present.length === 0 && (g0?.isAbsent ?? false),
          absenceType: g0?.absenceType ?? null,
          appreciation: cmCpOf(g0).text || '',
          cm: null,
          cp: null,
          // ⭐ 2026-12-24 — CONDUITE coefficient 1 (totaux PDF) : le gabarit
          //    secondaire recalcule « TOTAL DES COEFFICIENTS / TOTAL DES MOYENNES
          //    » depuis les lignes rendues — sans secCoef ici, chaque matière
          //    comptait coef 1 (Σ = nombre de matières au lieu de Σ réel, ex. 21)
          //    et la moyenne trimestrielle du PDF hydraté était fausse.
          secCoef: (ev0 as any)?.subject?.coefficient != null
            ? Number((ev0 as any).subject.coefficient)
            : 1,
          secInt1: int1,
          secInt2: int2,
          secDs1: ds1,
          secDs2: ds2,
          secMoyInter: moyInter,
          secMoyenne: moyenne,
          secHasSlot: true,
        });
      }
    }
    if (subjects.length === 0) return false;

    // 7. Moyennes / rang / stats de classe (miroir _averageOf écran :
    //    moyenne simple des notes /20 par matière présente).
    // ⭐ 2026-12-24 — CONDUITE (coefficient 1) : batch conduct_ledger +
    //    sanctions du trimestre (formule identique à l'endpoint
    //    /discipline/conduct/students-batch). La conduite compte désormais
    //    dans la moyenne et le rang — miroir web (loadBulletins recalcule la
    //    moyenne APRÈS l'injection __conduct__) — sinon le PDF hydraté
    //    serveur (payload mobile minimal) affichait une moyenne SANS la
    //    conduite alors que le tableau la montrait.
    const conductScoresByStudent = new Map<string, number>();
    try {
      const evalStudentIds = [...byStudent.keys()];
      if (evalStudentIds.length > 0 && body.periodId && academicYearId) {
        const [ledgerRows, sanctionsRows, conductSettingsRow] = await Promise.all([
          this.prisma.conductLedger.findMany({
            where: {
              tenantId: resolvedTenantId,
              quarterId: body.periodId,
              studentId: { in: evalStudentIds },
            },
            select: { studentId: true, conductFinal: true },
          }).catch(() => [] as any[]),
          this.prisma.sanction.findMany({
            where: {
              tenantId: resolvedTenantId,
              academicYearId,
              status: 'ACTIVE',
              studentId: { in: evalStudentIds },
            },
            select: { studentId: true, pointsDeducted: true, quarterId: true },
          }).catch(() => [] as any[]),
          this.prisma.conductSetting.findFirst({
            where: { tenantId: resolvedTenantId, academicYearId },
            orderBy: { createdAt: 'desc' },
          }).catch(() => null),
        ]);
        const baseline =
          conductSettingsRow ? Number((conductSettingsRow as any).conductReference) : 17;
        const ledgerBySid = new Map<string, any>(
          (ledgerRows as any[]).map((l) => [String(l.studentId), l]),
        );
        const pointsBySid = new Map<string, number>();
        for (const s of sanctionsRows as any[]) {
          // Seulement les sanctions du trimestre courant (ou legacy sans quarter).
          if (s.quarterId && String(s.quarterId) !== String(body.periodId)) continue;
          const sid = String(s.studentId ?? '');
          if (!sid) continue;
          pointsBySid.set(sid, (pointsBySid.get(sid) || 0) + (Number(s.pointsDeducted) || 0));
        }
        for (const sid of evalStudentIds) {
          const ledger = ledgerBySid.get(sid);
          if (ledger) {
            const v = Number(ledger.conductFinal);
            if (!isNaN(v) && v > 0) conductScoresByStudent.set(sid, v);
          } else {
            const pts = pointsBySid.get(sid) || 0;
            if (pts > 0) conductScoresByStudent.set(sid, Math.max(0, baseline - pts));
          }
        }
      }
    } catch {
      // Conduite indisponible → moyenne sans conduite (comportement historique)
    }
    const averagesByStudent = new Map<string, number>();
    for (const [sid, rec] of byStudent.entries()) {
      const vals: number[] = [];
      for (const ev of evals as any[]) {
        const g = rec.get(ev.id);
        if (!g || g.isAbsent === true) continue;
        const cc = cmCpOf(g);
        const sc = numOrNull(g.score);
        const v = sc != null ? sc : (cc.cm != null || cc.cp != null ? (cc.cm ?? 0) + (cc.cp ?? 0) : null);
        if (v != null) vals.push(v);
      }
      // ⭐ 2026-12-24 — la conduite entre dans la moyenne (coefficient 1 :
      //    moyenne simple = une note de plus dans le lot).
      const conductAvg = conductScoresByStudent.get(sid);
      if (conductAvg != null) vals.push(conductAvg);
      if (vals.length > 0) {
        averagesByStudent.set(sid, vals.reduce((s, v) => s + v, 0) / vals.length);
      }
    }
    const ranked = [...averagesByStudent.entries()]
      .sort((a, b) => b[1] - a[1]);
    const rank = ranked.findIndex(([sid]) => sid === body.studentId) + 1;
    const classAvg =
      ranked.length > 0 ? ranked.reduce((s, [, v]) => s + v, 0) / ranked.length : null;
    const highest = ranked.length > 0 ? ranked[0][1] : null;
    const lowest = ranked.length > 0 ? ranked[ranked.length - 1][1] : null;
    const totalStudents = ranked.length;

    // 8. Libellés : période + type d'évaluation enrichi (même règle que le
    //    web : nom du type quand toutes les évaluations partagent le même).
    const [quarter, academicYear] = await Promise.all([
      this.prisma.quarter
        .findFirst({ where: { id: body.periodId }, select: { name: true } })
        .catch(() => null),
      this.prisma.academicYear
        .findFirst({ where: { id: academicYearId }, select: { label: true, name: true } })
        .catch(() => null),
    ]);
    const typeIds = new Set<string>(evals.map((e: any) => String(e.evaluationTypeId ?? '')));
    let evalTypeName: string | null = null;
    let evalTypeId: string | null = null;
    let evalTypeCode: string | null = null;
    if (typeIds.size === 1) {
      const t = evals[0]?.evaluationType;
      evalTypeId = t?.id ?? null;
      evalTypeName = t?.name ?? null;
      evalTypeCode = t?.code ?? null;
    }

    // ⭐ 2026-12-18 — MOIS PAR DATE DE FIN + ANTI-COLLISION (exigence
    //    promoteur) : le libellé du type devient « Évaluation mensuelle 2 –
    //    mois de novembre 2026 » même quand l'évaluation DÉMARRE le 30
    //    octobre (le mois vient de la date de FIN), et la 2e évaluation du
    //    trimestre ne peut pas porter le mois de la 1re (EM1 = octobre ⇒
    //    EM2 = novembre). Résolu depuis TOUTES les évaluations programmées
    //    de la classe × période (tous statuts — miroir web buildEvalLabels)
    //    pour que le PDF mobile porte le même libellé que le web.
    const scopeLabels = await this.buildEvalLabelsForScope(
      resolvedTenantId, academicYearId, classId, body.periodId, isEn,
    );
    if (evalTypeCode) {
      const enriched = scopeLabels.byCode.get(evalTypeCode.toUpperCase());
      if (enriched) evalTypeName = enriched;
    }
    // ⭐ Colonnes enrichies du tableau PDF (EM1/EM2/EC/EP, INT/DS, FCA/SCA/
    //    EXAM) — le web les envoie dans son payload, le mobile les reçoit
    //    désormais aussi via l'hydratation serveur.
    if (!body.evalColumnLabels || typeof body.evalColumnLabels !== 'object') {
      body.evalColumnLabels = scopeLabels.columnLabels;
    }

    const levelIsMat = levelCode.includes('MAT');
    const levelIsSec = levelCode.includes('SEC');
    const hasSlots = subjects.some((s) => s.secHasSlot === true);

    const student = await this.prisma.student
      .findUnique({
        where: { id: body.studentId },
        select: { firstName: true, lastName: true, gender: true, matricule: true },
      })
      .catch(() => null);

    body.subjects = subjects;
    body.numberOfSubjects = subjects.length;
    body.generalAverage = averagesByStudent.get(body.studentId) ?? null;
    body.classRank = rank > 0 ? rank : null;
    body.classAverage = classAvg;
    body.highestAverage = highest;
    body.lowestAverage = lowest;
    body.totalStudents = totalStudents;
    body.classSize = totalStudents;
    body.isMaternelle = levelIsMat;
    body.isSecondaryLevel = levelIsSec;
    // Secondaire : bulletin consolidé (slots INT/DS) sinon bulletin
    // d'évaluation simple (Discipline | Note /20 | Rang | Appréciation).
    body.isSecondary = levelIsSec && hasSlots && body.scopeLang !== 'EN';
    body.isSecondaryEval = levelIsSec && !hasSlots && body.scopeLang !== 'EN';
    body.evaluationTypeId = body.evaluationTypeId ?? evalTypeId;
    body.evaluationTypeCode = body.evaluationTypeCode ?? evalTypeCode;
    // ⭐ 2026-12-26 — LIBELLÉ ENRICHI PRIORITAIRE (miroir du chemin fiche et du
    //    web) : le mois par date de FIN figure même quand le client (mobile)
    //    n'envoie que le nom brut du type — le PDF et le message WhatsApp
    //    portent « Évaluation mensuelle 2 – mois de novembre 2026 », pas
    //    « Évaluation mensuelle 2 ».
    const enrichedCodeKey = String(body.evaluationTypeCode ?? '').toUpperCase().trim();
    if (enrichedCodeKey && scopeLabels.byCode.has(enrichedCodeKey)) {
      body.evaluationTypeName = scopeLabels.byCode.get(enrichedCodeKey)!;
    } else {
      body.evaluationTypeName = body.evaluationTypeName ?? evalTypeName;
    }
    body.studentName =
      body.studentName ||
      [student?.firstName, student?.lastName].filter(Boolean).join(' ') ||
      null;
    body.studentMatricule = body.studentMatricule || student?.matricule || null;
    body.studentGender = body.studentGender || student?.gender || null;
    body.admissionNumber = body.admissionNumber || student?.matricule || null;
    body.className = body.className || enrollment?.class?.name || null;
    body.periodName = body.periodName || quarter?.name || null;
    body.academicYearName =
      body.academicYearName || academicYear?.label || academicYear?.name || '';
    return true;
  }

  /**
   * ⭐ NEW 2026-12-15 — hydrateBulletinBody — point d'entrée unique du mode
   *    « corps minimal » : fiche persistée (ReportCard) d'abord, repli
   *    notes VALIDÉES ensuite. Retourne true si le corps a été hydraté.
   *
   *    ⭐⭐ 2026-12-26 — AUDIT ENVOIS GROUPÉS (exigence promoteur : « quel que
   *    soit le niveau scolaire, quel que soit le type d'évaluation, que les
   *    données soient vraiment bien mappées — pas de problème dans une autre
   *    école ») — POUR UNE DEMANDE TYPÉE (piste FR), LES NOTES VALIDÉES DU
   *    TYPE DEMANDÉ PASSENT DÉSORMAIS AVANT LA FICHE :
   *    - les fiches ReportCard créées par l'ANCIEN envoi groupé standard
   *      peuvent porter, SUR LE BON TYPE, des moyennes/rangs/notes
   *      empoisonnés (Mon Avenir Plus : fiches EC avec moyennes EM2) —
   *      l'ordre « fiche d'abord » les servait INDÉFINIMENT sur les écoles
   *      qui n'envoient que par le mobile (persistBulletinDocument
   *      réimposait les valeurs empoisonnées = auto-confirmation) ;
   *    - les notes VALIDÉES du type demandé sont la MÊME source que l'écran
   *      (« même méthode que l'envoi individuel ») : elles font foi ;
   *    - la fiche ne fournit plus que les DÉCORATIONS administratives
   *      (annotations assiduité/discipline/… — mergeBulletinAnnotations-
   *      FromReportCard) et elle est réparée au premier envoi par
   *      persistBulletinDocument (moyenne/rang/notes du document émis) ;
   *    - sans notes validées du type demandé → repli fiche du MÊME type
   *      (comportement historique — jamais un autre type, cf. 2026-12-26).
   */
  private async hydrateBulletinBody(
    resolvedTenantId: string | undefined,
    academicYearId: string,
    body: any,
  ): Promise<boolean> {
    // ⭐ 2026-12-26 — AUDIT GROUPÉ : normalisation de la PISTE LINGUISTIQUE —
    //    le mobile envoie « language » (« FR » | « EN ») sur les envois
    //    WhatsApp pendant que tout le backend lit « scopeLang ». Sans ce
    //    mapping, une classe EN envoyée depuis le mobile était hydratée et
    //    rendue en FR (mauvais gabarit, notes agrégées à la française).
    //    N'écrase jamais un scopeLang explicite du payload.
    this.normalizeScopeLang(body);
    const typedFrRequest = !!body?.evaluationTypeId
      && String(body?.scopeLang ?? '').toUpperCase() !== 'EN';
    if (typedFrRequest) {
      const fromGrades = await this.hydrateWhatsAppBodyFromValidatedGrades(
        resolvedTenantId, academicYearId, body,
      );
      if (fromGrades) {
        await this.mergeBulletinAnnotationsFromReportCard(resolvedTenantId, academicYearId, body);
        return true;
      }
      // Pas de notes validées du type demandé (workflow sans validation des
      // évaluations) → repli fiche du MÊME type ci-dessous.
    }
    if (await this.hydrateWhatsAppBodyFromReportCard(resolvedTenantId, academicYearId, body)) {
      return true;
    }
    if (typedFrRequest) {
      // Déjà tentée (même filtre) sans succès au-dessus — éviter un 2e appel.
      return false;
    }
    return this.hydrateWhatsAppBodyFromValidatedGrades(resolvedTenantId, academicYearId, body);
  }

  /**
   * ⭐ 2026-12-26 — Normalisation de la piste linguistique : le mobile envoie
   *    « language » (FR|EN) sur les corps MINIMAUX (envoi groupé, envoi
   *    unitaire WhatsApp) pendant que le backend lit « scopeLang » partout
   *    (hydratation, gabarit PDF, message wa.me EN). N'écrase jamais un
   *    scopeLang explicite — no-op sinon.
   */
  private normalizeScopeLang(body: any): void {
    if (!body || typeof body !== 'object') return;
    if (body.scopeLang == null || body.scopeLang === '') {
      const lang = String(body.language ?? '').toUpperCase();
      if (lang === 'EN' || lang === 'FR') body.scopeLang = lang;
    }
  }

  /**
   * ⭐ 2026-12-26 — Fusion des DÉCORATIONS administratives de la fiche du type
   *    demandé (annotations page 2 : assiduité, discipline, défauts majeurs,
   *    qualités remarquables, analyse, visa directeur) dans un corps déjà
   *    hydraté depuis les notes VALIDÉES. Le corps garde la priorité (un
   *    payload portant déjà ses annotations n'est jamais écrasé). Best-effort :
   *    fiche absente ou illisible → annotations absentes (lignes pointillées,
   *    comme un bulletin jamais annoté) — jamais bloquant.
   */
  private async mergeBulletinAnnotationsFromReportCard(
    resolvedTenantId: string | undefined,
    academicYearId: string,
    body: any,
  ): Promise<void> {
    if (!resolvedTenantId || !body?.studentId || !body?.periodId) return;
    try {
      const card = await this.prisma.reportCard.findFirst({
        where: {
          tenantId: resolvedTenantId,
          academicYearId,
          studentId: body.studentId,
          quarterId: body.periodId,
          ...(body.evaluationTypeId
            ? { evaluationTypeId: body.evaluationTypeId }
            : { OR: [{ evaluationTypeId: null }, { evaluationTypeId: '' }] }),
        },
        orderBy: { createdAt: 'desc' },
      });
      if (!card) return;
      body.assiduite = body.assiduite || (card as any).assiduite || null;
      body.discipline = body.discipline || (card as any).discipline || null;
      body.defautsMajeurs = body.defautsMajeurs || (card as any).defautsMajeurs || null;
      body.qualitesRemarquables = body.qualitesRemarquables || (card as any).qualitesRemarquables || null;
      body.analyseRecommandations = body.analyseRecommandations || (card as any).analyseRecommandations || null;
      body.directorVisa = body.directorVisa || (card as any).directorVisa || null;
    } catch {
      // best-effort — jamais bloquant
    }
  }

  /**
   * ⭐ private buildBulletinPdfPayload — résolution COMPLÈTE des données d'un
   *    bulletin PDF à partir du payload frontend (mêmes résolutions backend
   *    qu'avant la refactorisation : branding, titulaire multi-tier, directeur,
   *    cachets, conduite/distinctions/assiduité, enseignants par matière,
   *    identité secondaire). Partagé par generate-pdf et whatsapp-link pour
   *    garantir que le PDF WhatsApp est strictement identique au PDF généré.
   */
  private async buildBulletinPdfPayload(
    resolvedTenantId: string | undefined,
    academicYearId: string,
    body: any,
  ): Promise<{ pdfData: any; filename: string; studentId: string | null; schoolLevelId: string | null }> {
    // ⭐ 2026-10-05 — OPTIMISATION 504 : paralléliser les requêtes indépendantes
    //    pour réduire le temps de réponse. Avant : getTenantBranding (1-2
    //    requêtes) PUIS student findFirst (1 requête) → 3 requêtes séquentielles
    //    juste pour démarrer. Désormais : 1 vague parallèle de 2 requêtes
    //    (branding + student), puis 1 vague parallèle pour les dépendances.
    let [branding, student] = await Promise.all([
      this.getTenantBranding(resolvedTenantId),
      body.studentMatricule && resolvedTenantId
        ? this.prisma.student.findFirst({
            where: { matricule: body.studentMatricule, tenantId: resolvedTenantId },
            select: { id: true, dateOfBirth: true, photoUrl: true },
          }).catch(() => null)
        : Promise.resolve(null),
    ]);

    // ⭐ Résolution automatique du nom de l'enseignant titulaire de la classe
    //    de l'élève (via StudentEnrollment → TeacherClassAssignment → Teacher)
    let teacherName: string | null = null;
    let teacherGender: string | null = null;
    // ⭐ LOT 217 — signature du professeur principal (Teacher.signatureUrl)
    //    récupérée automatiquement lors de la résolution Tier 1 ci-dessous.
    let mainTeacherSignatureUrl: string | null = null;
    let studentAge: number | null = null;
    let admissionNumber: string | null = null;
    let directorName: string | null = null;
    let directorSignature: string | null = null;
    let studentSchoolLevelId: string | null = null;
    let studentPhotoUrl: string | null = null;
    // ⭐ 2026-10-06 — Store enrollment in outer scope so the teacher-by-subject
    //    section can reuse it without redundant queries.
    let resolvedEnrollment: any = null;
    // ⭐ 2026-10-05 — On a déjà récupéré student.id + photoUrl dans la vague 1.
    //    On réutilise directement, plus besoin de refaire un findFirst.
    if (student?.photoUrl) {
      studentPhotoUrl = student.photoUrl;
    } else if (student?.id) {
      try {
        const photo = await this.prisma.studentPhoto.findFirst({
          where: { studentId: student.id },
          select: { originalUrl: true, hdUrl: true, thumbnailUrl: true },
        }).catch(() => null);
        if (photo) {
          studentPhotoUrl = photo.hdUrl || photo.originalUrl || photo.thumbnailUrl || null;
        }
      } catch {
        // Silent fail — pas de photo, le placeholder "Photo" s'affiche
      }
    }

    if (student?.dateOfBirth) {
      const birth = new Date(student.dateOfBirth);
      const now = new Date();
      let age = now.getFullYear() - birth.getFullYear();
      const mDiff = now.getMonth() - birth.getMonth();
      if (mDiff < 0 || (mDiff === 0 && now.getDate() < birth.getDate())) age--;
      if (age >= 0 && age < 150) studentAge = age;
    }

    if (student && body.studentMatricule && resolvedTenantId && academicYearId) {
      try {
        // ⭐ Vague 2 : enrollment. On lance enrollment seul ici car c'est la
        //    seule requête qui ne dépend que de student.id.
        //    ⭐ 2026-10-06 — FALLBACK ClassStudent : les élèves anglophones
        //    peuvent être liés à la classe via class_students (ClassStudent)
        //    SANS StudentEnrollment.classId. Si enrollment est null, on
        //    cherche le classId + schoolLevelId via ClassStudent.
        let enrollment = await this.prisma.studentEnrollment.findFirst({
          where: { studentId: student.id, academicYearId, tenantId: resolvedTenantId },
          select: { classId: true, schoolLevelId: true, academicClassId: true },
        }).catch(() => null);

        // ⭐ Fallback ClassStudent : si pas d'enrollment ou pas de classId,
        //    on cherche via class_students (piste anglophone).
        if (!enrollment || !enrollment.classId) {
          const classStudent = await this.prisma.classStudent.findFirst({
            where: { studentId: student.id, academicYearId, tenantId: resolvedTenantId, status: 'ACTIVE' },
            select: { classId: true, schoolLevelId: true },
          }).catch(() => null);
          if (classStudent) {
            if (!enrollment) {
              enrollment = {
                classId: classStudent.classId,
                schoolLevelId: classStudent.schoolLevelId,
                academicClassId: null,
              };
            } else if (!enrollment.classId) {
              enrollment.classId = classStudent.classId;
            }
            if (!enrollment.schoolLevelId && classStudent.schoolLevelId) {
              enrollment.schoolLevelId = classStudent.schoolLevelId;
            }
          }
        }

        studentSchoolLevelId = enrollment?.schoolLevelId || null;
        resolvedEnrollment = enrollment; // ⭐ Store for reuse in teacher-by-subject section

        // ⭐ 2026-10-05 — RÉSOLUTION DU TITULAIRE DE CLASSE (multi-tier) :
        //
        //    Problème : le frontend envoie scopeLang = 'EN' pour un bulletin
        //    anglophone, mais l'ancienne logique ne filtrait les
        //    TeacherClassAssignment QUE par classId (classe physique). Or
        //    l'école a 2 configurations parallèles :
        //    - Module RH > Administration : équipes pédagogiques séparées FR
        //      vs EN (StaffAdminAssignment.academicTrackId).
        //    - Module Pédagogie > Affectation : enseignants anglophones
        //      affectés aux classes miroirs (Primary One = CI, etc.).
        //    Sans filtrer par track, on récupérait souvent le titulaire FR
        //    même pour un bulletin EN, car les 2 classes (CI FR et Primary
        //    One EN) partageaient parfois le même classId historique.
        //
        //    Stratégie multi-tier (3 sources, par ordre de fiabilité) :
        //    1. AcademicClass.mainTeacherId — le titulaire configuré
        //       explicitement pour la classe officielle (CI ou Primary One).
        //       C'est la source de vérité du module Pédagogie > Affectation.
        //    2. TeacherClassAssignment filtré par classId + Teacher.assignedLanguages
        //       contenant scopeLang — garantit qu'on récupère un enseignant
        //       de la bonne piste (FR ou EN) assigné à cette classe physique.
        //    3. Fallback : TeacherClassAssignment filtré par classId seul
        //       (comportement legacy — utile si assignedLanguages n'est pas
        //       rempli, par ex. écoles monolingues).
        const scopeLang = (body.scopeLang === 'EN') ? 'EN' : 'FR';

        // Tier 1 — professeur principal RÉSOLU PAR SECTION puis classe officielle :
        //   1a. `classes`.mainTeacherId (LOT 217) — la section physique (6ème A)
        //       peut avoir SON propre professeur principal, différent de 6ème B.
        //   1b. AcademicClass.mainTeacherId (Pédagogie > Affectation) — héritage.
        //       C'est la source de vérité du module Pédagogie > Affectation.
        if (enrollment?.classId || enrollment?.academicClassId) {
          try {
            // 1a — override par section physique (lot 217)
            let resolvedMainTeacherId: string | null = null;
            if (enrollment.classId) {
              const physicalClass: any = await this.prisma.$queryRawUnsafe(
                `SELECT "mainTeacherId" FROM "classes" WHERE "id" = $1 LIMIT 1`,
                enrollment.classId,
              ).catch(() => []);
              resolvedMainTeacherId = physicalClass?.[0]?.mainTeacherId || null;
            }
            // 1b — héritage classe officielle (comportement historique)
            if (!resolvedMainTeacherId && enrollment.academicClassId) {
              const academicClass = await this.prisma.academicClass.findUnique({
                where: { id: enrollment.academicClassId },
                select: { mainTeacherId: true, languageTrack: true, name: true },
              }).catch(() => null);
              resolvedMainTeacherId = academicClass?.mainTeacherId || null;
            }

            if (resolvedMainTeacherId) {
              const mainTeacher = await this.prisma.teacher.findFirst({
                where: { id: resolvedMainTeacherId, tenantId: resolvedTenantId },
                select: { firstName: true, lastName: true, gender: true, assignedLanguages: true, signatureUrl: true },
              }).catch(() => null);

              if (mainTeacher) {
                const langs = Array.isArray(mainTeacher.assignedLanguages)
                  ? (mainTeacher.assignedLanguages as any[])
                  : (typeof mainTeacher.assignedLanguages === 'string'
                    ? (() => { try { return JSON.parse(mainTeacher.assignedLanguages as any); } catch { return []; } })()
                    : []);
                const matchesTrack = !langs || langs.length === 0
                  || langs.some((l: any) => String(l).toUpperCase() === scopeLang);
                if (matchesTrack) {
                  const last = (mainTeacher.lastName || '').trim().toUpperCase();
                  const first = (mainTeacher.firstName || '').trim();
                  const civility = mainTeacher.gender === 'F' ? 'Mme' : (mainTeacher.gender === 'M' ? 'M.' : '');
                  teacherName = civility ? `${civility} ${last} ${first}`.trim() : `${last} ${first}`.trim();
                  teacherGender = mainTeacher.gender || null;
                  // ⭐ LOT 217 — signature enregistrée par l'enseignant (portail
                  //    enseignant → Paramètres) : auto-embed dans le bulletin.
                  mainTeacherSignatureUrl = mainTeacher.signatureUrl || null;
                }
              }
            }
          } catch {
            // Silent fail — on retombe sur TeacherClassAssignment ci-dessous
          }
        }

        // ⭐ Vague 3 (parallèle) : 4 requêtes indépendantes à lancer en
        //    parallèle dès qu'on a enrollment.classId + enrollment.schoolLevelId :
        //    1. TeacherClassAssignment (Tier 2 raw SQL filtré par scopeLang,
        //       ou Tier 3 fallback par classId seul si Tier 1 déjà trouvé →
        //       on passe null pour skip)
        //    2. schoolLevel (si schoolLevelId — pour code du niveau)
        const [
          tca,
          levelRow,
        ] = await Promise.all([
          // ⭐ Tier 2/3 — TeacherClassAssignment (uniquement si Tier 1 n'a
          //    pas trouvé l'enseignant)
          (!teacherName && enrollment?.classId)
            ? (async () => {
                try {
                  // Tier 2 : filtre par classId + Teacher.assignedLanguages
                  // contenant scopeLang. On accepte aussi assignedLanguages
                  // IS NULL (= enseignant non typé, valide pour les 2 pistes).
                  const tcaRows: any[] = await this.prisma.$queryRawUnsafe(
                    `SELECT tca."teacherId"
                     FROM teacher_class_assignments tca
                     JOIN teachers t ON t.id = tca."teacherId"
                     WHERE tca."classId" = $1
                       AND tca."tenantId" = $2
                       AND (t."assignedLanguages" IS NULL
                            OR t."assignedLanguages"::jsonb @> CAST($3 AS jsonb)
                            OR t."assignedLanguages"::jsonb = 'null'
                            OR t."assignedLanguages"::jsonb = '[]')
                     LIMIT 1`,
                    enrollment.classId,
                    resolvedTenantId,
                    JSON.stringify([scopeLang]),
                  );
                  if (Array.isArray(tcaRows) && tcaRows.length > 0 && tcaRows[0]?.teacherId) {
                    return { teacherId: tcaRows[0].teacherId };
                  }
                  // Tier 3 — Fallback legacy : TeacherClassAssignment par classId seul
                  return await this.prisma.teacherClassAssignment.findFirst({
                    where: { classId: enrollment.classId, tenantId: resolvedTenantId },
                    select: { teacherId: true },
                  }).catch(() => null);
                } catch {
                  // Tier 3 — Fallback legacy
                  return await this.prisma.teacherClassAssignment.findFirst({
                    where: { classId: enrollment.classId, tenantId: resolvedTenantId },
                    select: { teacherId: true },
                  }).catch(() => null);
                }
              })()
            : Promise.resolve(null),
          studentSchoolLevelId
            ? this.prisma.schoolLevel.findUnique({
                where: { id: studentSchoolLevelId },
                select: { code: true },
              }).catch(() => null)
            : Promise.resolve(null),
        ]);

        // ⭐ Vague 4 (parallèle) : teacher + academicTrack (les 2 dépendent
        //    respectivement de tca.teacherId et de directorLang — ce dernier
        //    ne dépend pas de tca, donc on peut paralléliser).
        const directorLang = (body.scopeLang === 'EN') ? 'EN' : 'FR';
        const levelCode = (levelRow?.code || '').toUpperCase().trim();
        const targetLevelCodes =
          ['MAT', 'MATERNELLE'].includes(levelCode) ? ['MAT', 'MAT_PRI', 'ALL'] :
          ['PRI', 'PRIMAIRE'].includes(levelCode) ? ['PRI', 'MAT_PRI', 'ALL'] :
          ['SEC', 'SECONDAIRE'].includes(levelCode) ? ['SEC', 'ALL'] :
          ['MAT_PRI'].includes(levelCode) ? ['MAT_PRI', 'ALL'] : null;

        const [
          teacher,
          trackRow,
        ] = await Promise.all([
          tca?.teacherId
            ? this.prisma.teacher.findFirst({
                where: { id: tca.teacherId },
                select: { firstName: true, lastName: true, gender: true },
              }).catch(() => null)
            : Promise.resolve(null),
          targetLevelCodes
            ? this.prisma.academicTrack.findFirst({
                where: { tenantId: resolvedTenantId, code: directorLang },
                select: { id: true },
              }).catch(() => null)
            : Promise.resolve(null),
        ]);

        if (teacher) {
          const last = (teacher.lastName || '').trim().toUpperCase();
          const first = (teacher.firstName || '').trim();
          const civility = teacher.gender === 'F' ? 'Mme' : (teacher.gender === 'M' ? 'M.' : '');
          teacherName = civility ? `${civility} ${last} ${first}`.trim() : `${last} ${first}`.trim();
          teacherGender = teacher.gender || null;
        }

        // ⭐ Vague 5 (parallèle) : staffAdminAssignment + school_directors.
        //    Les 2 dépendent de targetLevelCodes (et school_directors dépend
        //    aussi de directorLang). On peut les paralléliser.
        const trackUuid = trackRow?.id || null;
        let staffAssignments: any[] = [];
        let directorRows: any[] = [];
        if (targetLevelCodes) {
          [staffAssignments, directorRows] = await Promise.all([
            this.prisma.staffAdminAssignment.findMany({
              where: {
                tenantId: resolvedTenantId,
                isActive: true,
                schoolLevelCode: { in: targetLevelCodes },
                adminRole: { in: ['DIRECTEUR_GENERAL', 'DIRECTEUR', 'PROVISEUR', 'DIRECTEUR_DES_ETUDES', 'DIRECTEUR_ADJOINT'] },
                OR: [
                  { academicTrackId: null },
                  ...(trackUuid ? [{ academicTrackId: trackUuid }] : []),
                ],
                AND: [
                  { OR: [{ academicYearId: null }, { academicYearId }] },
                ],
              },
              include: {
                staff: { select: { firstName: true, lastName: true, gender: true } },
              },
              orderBy: { startDate: 'desc' },
            }).catch(() => []),
            this.prisma.$queryRawUnsafe<any[]>(
              `SELECT * FROM school_directors
               WHERE "tenantId" = $1 AND "schoolLevelId" = $2 AND "language" = $3 AND "isActive" = true
               LIMIT 1`,
              resolvedTenantId, studentSchoolLevelId, directorLang,
            ).catch(() => []),
          ]);

          if (Array.isArray(staffAssignments) && staffAssignments.length > 0) {
            // 4d. Priorité hiérarchique (même ordre que ADMIN_ROLE_PRIORITY)
            const ROLE_PRIORITY = ['DIRECTEUR_GENERAL', 'DIRECTEUR', 'PROVISEUR', 'DIRECTEUR_DES_ETUDES', 'DIRECTEUR_ADJOINT'];
            const sorted = [...staffAssignments].sort((a: any, b: any) => {
              const pa = ROLE_PRIORITY.indexOf(a.adminRole);
              const pb = ROLE_PRIORITY.indexOf(b.adminRole);
              if (pa !== pb) return (pa === -1 ? 99 : pa) - (pb === -1 ? 99 : pb);
              // Affectation de l'année d'abord, permanente ensuite
              const ya = a.academicYearId ? 0 : 1;
              const yb = b.academicYearId ? 0 : 1;
              if (ya !== yb) return ya - yb;
              return new Date(b.startDate).getTime() - new Date(a.startDate).getTime();
            });
            const best: any = sorted[0];
            if (best?.staff) {
              const last = (best.staff.lastName || '').trim().toUpperCase();
              const first = (best.staff.firstName || '').trim();
              const civility = best.staff.gender === 'F' ? 'Mme' : (best.staff.gender === 'M' ? 'M.' : '');
              directorName = civility ? `${civility} ${last} ${first}`.trim() : `${last} ${first}`.trim();
            }
          }

          // ⭐ school_directors : signature + nom (si pas déjà trouvé via RH)
          if (Array.isArray(directorRows) && directorRows.length > 0) {
            const director = directorRows[0];
            // ⭐ Priorité : signatureDataUrl (canvas) > signatureUploadedUrl (upload PNG)
            directorSignature = director.signatureDataUrl || director.signatureUploadedUrl || null;
            if (!directorName) directorName = director.fullName || null;
          } else if (studentSchoolLevelId) {
            // ⭐ Fallback : si pas de directeur pour cette langue, essayer l'autre langue
            const fallbackLang = directorLang === 'FR' ? 'EN' : 'FR';
            try {
              const fallbackRows: any = await this.prisma.$queryRawUnsafe(
                `SELECT * FROM school_directors
                 WHERE "tenantId" = $1 AND "schoolLevelId" = $2 AND "language" = $3 AND "isActive" = true
                 LIMIT 1`,
                resolvedTenantId, studentSchoolLevelId, fallbackLang,
              );
              if (Array.isArray(fallbackRows) && fallbackRows.length > 0) {
                const director = fallbackRows[0];
                directorSignature = director.signatureDataUrl || director.signatureUploadedUrl || null;
                if (!directorName) directorName = director.fullName || null;
              }
            } catch (dirErr) {
              // Silent fail
            }
          }
        }
      } catch (e) {
        // Silent fail — on n'a pas réussi à résoudre le teacher/directeur, le PDF est quand même généré
      }
    }

    // ⭐ 2026-09-16 — CACHETS & SIGNATURE OFFICIELS DU DIRECTEUR (automatiques) :
    //    - Cachet circulaire nominatif (mention DIRECTEUR au centre) ;
    //    - Cachet nominatif rectangulaire (nom + poste) ;
    //    - Signature (school_directors, sinon signature persistée du flux
    //      « Lien signature » RH > Administration).
    //    Même moteur de génération que le module Personnel (effet encre PNG).
    //    Non bloquant : en cas d'échec, le bulletin est généré sans cachets.
    //    ⭐ 2026-10-05 — `directorLang` déclaré plus haut (lignes 702) dans la
    //    portée du bloc `if (student ...)`. On le redéclare ici pour la
    //    portée externe (cachets). Pas de conflit car le bloc `if (student ...)`
    //    a sa propre portée.
    const sealsDirectorLang = (body.scopeLang === 'EN') ? 'EN' : 'FR';
    let directorSeals: {
      nominativeCircularDataUrl: string | null;
      nominativeRectangularDataUrl: string | null;
    } = { nominativeCircularDataUrl: null, nominativeRectangularDataUrl: null };
    try {
      const seals = await this.documentSealsService.getDirectorSeals(
        resolvedTenantId, studentSchoolLevelId, sealsDirectorLang,
        // ⭐ 2026-12-17 — les cachets sont gravés au NOM AFFICHÉ (résolu plus
        //    haut dans ce bloc, RH en priorité) : fin de l'incohérence
        //    « cachet Léontine DEVO / nom affiché Karim HELM ».
        directorName ?? null,
      );
      if (seals.holderName && !directorName) directorName = seals.holderName;
      if (!directorSignature && seals.signatureDataUrl) directorSignature = seals.signatureDataUrl;
      directorSeals = {
        nominativeCircularDataUrl: seals.nominativeCircularDataUrl,
        nominativeRectangularDataUrl: seals.nominativeRectangularDataUrl,
      };
    } catch {
      // Silent fail — le bulletin reste généré sans cachets
    }

    // ⭐ 2026-10-05 — studentPhotoUrl : déjà résolu plus haut (lignes 638-652)
    //    dans la vague 1+2 (optimisation 504). On supprime l'ancien bloc
    //    séquentiel qui refaisait un student.findFirst + studentPhoto.findFirst
    //    (2 requêtes supplémentaires séquentielles). Le commentaire ci-dessous
    //    documente l'ancien comportement pour la postérité.
    // [SUPPRIMÉ — studentPhotoUrl résolu dans la vague 1+2 plus haut]

    // ⭐ SECONDAIRE — Résolution de la conduite (conduct_ledger) + distinction/sanction
    //    ⭐ 2026-09-28 — Étendu à isSecondaryEval (Bulletin d'évaluation) en plus
    //       de isSecondary (Bulletin trimestriel). Les 2 variantes secondaires
    //       affichent la conduite dans le bulletin PDF, donc les 2 doivent
    //       résoudre le conduct_ledger. Avant, seul le bulletin trimestriel
    //       récupérait la conduite — l'évaluation n'affichait jamais la ligne
    //       « Conduite » dans le PDF.
    let conductScore: number | null = null;
    let conductReference: number | null = null;
    let distinctionLabel: string | null = null;
    let distinctionType: 'DISTINCTION' | 'SANCTION' | null = null;
    // ⭐ 2026-09-28 — Toutes les distinctions/sanctions pour affichage cases à cocher
    let allDistinctions: Array<{ label: string; type: string; minScore: number; maxScore: number }> | null = null;
    // ⭐ 2026-09-28 — Assiduité (total d'heures depuis module Vie Scolaire)
    let assiduityHours: number | null = null;
    let sanctionCount: number | null = null;

    // ⭐ 2026-09-29 — isAnySecondary étendu pour inclure aussi le bulletin EN
    //    Report Book (body.isSecondaryLevel). Avant, seuls isSecondary (FR
    //    trimestriel) et isSecondaryEval (FR évaluation) déclenchaient la
    //    résolution de la conduite. Désormais le bulletin EN secondaire
    //    (Report Book) résout aussi la conduite depuis le module Vie Scolaire.
    //    ⭐ Source de vérité = backend (conduct_ledger + sanctions).
    const isAnySecondary = body.isSecondary || body.isSecondaryEval || body.isSecondaryLevel;
    // ⭐ 2026-09-29 — quarterId déclaré dans la portée externe pour être
    //    accessible à la fois par le bloc conduct_ledger (lignes 868-942)
    //    ET par le bloc assiduité (lignes 990-1018). Avant, quarterId était
    //    déclaré à l'intérieur du premier `if (conductStudent)` → hors de
    //    portée pour le second.
    // ⭐ 2026-09-30 — FIX RÉGRESSION : activeSanctions doit aussi être dans
    //    la portée externe car le bloc assiduité (second if conductStudent)
    //    le réutilise. Avant, activeSanctions était const à l'intérieur du
    //    premier if → inaccessible depuis le second if → assiduityHours et
    //    sanctionCount restaient null → le PDF n'affichait plus les sanctions.
    let resolvedQuarterId: string | null = null;
    let resolvedActiveSanctions: any[] = [];
    let resolvedConductStudent: { id: string } | null = null;
    if (isAnySecondary && body.studentMatricule && resolvedTenantId && academicYearId) {
      try {
        // ⭐ 2026-09-30 — OPTIMISATION : paralléliser les requêtes indépendantes
        //    pour réduire le temps de réponse et éviter le 504 (gateway timeout).
        //    Avant : 6 requêtes séquentielles → ~3-6s sur Neon (cold start) →
        //    504 sur Railway (gateway timeout 30s). Désormais : 2 vagues
        //    parallèles (élève+quarter, puis ledger+settings+sanctions).
        //    ⭐ FIX 2026-09-30 : le periodId envoyé par le frontend est un
        //    AcademicPeriod.id, PAS un Quarter.id. Le conduct_ledger.quarterId
        //    stocke en réalité l'AcademicPeriod.id. On utilise donc directement
        //    body.periodId comme quarterId, sans vérifier la table quarters.

        // Vague 1 (parallèle) : ⭐ 2026-10-06 — RÉUTILISATION : on a déjà
        //    student.id depuis la vague 1 (ligne 616). Plus besoin de refaire
        //    un student.findFirst — économie d'1 round trip sur Neon.
        //    On lance juste conductSetting en parallèle avec school_academic_settings.
        const conductStudent = student ? { id: student.id } : null;
        const [conductSettings, settings] = await Promise.all([
          this.prisma.conductSetting.findFirst({
            where: { tenantId: resolvedTenantId, academicYearId },
            orderBy: { createdAt: 'desc' },
          }).catch(() => null),
          // ⭐ 2026-10-06 — school_academic_settings parallélisé avec
          //    conductSetting (au lieu d'être séquentiel après la vague 2).
          this.prisma.$queryRawUnsafe<any[]>(
            `SELECT config FROM school_academic_settings
             WHERE "tenantId" = $1 AND "levelCode" = 'SECONDAIRE'
               AND ("isActive" = true OR status = 'ACTIVE')
             ORDER BY "createdAt" DESC LIMIT 1`,
            resolvedTenantId,
          ).catch(() => []),
        ]);

        // ⭐ FIX 2026-09-30 : utiliser directement body.periodId comme quarterId
        //    (le conduct_ledger.quarterId stocke l'AcademicPeriod.id).
        resolvedQuarterId = body.periodId || null;
        resolvedConductStudent = conductStudent;

        if (conductStudent) {
          // Vague 2 (parallèle) : conduct_ledger + sanctions
          //    Ces 2 requêtes sont indépendantes → on les lance en parallèle.
          const [ledgerRow, activeSanctions] = await Promise.all([
            resolvedQuarterId
              ? this.prisma.conductLedger.findFirst({
                  where: { tenantId: resolvedTenantId, studentId: conductStudent.id, quarterId: resolvedQuarterId },
                  select: { conductReference: true, totalPointsDeducted: true, conductFinal: true },
                }).catch(() => null)
              : Promise.resolve(null),
            this.prisma.sanction.findMany({
              where: { tenantId: resolvedTenantId, academicYearId, studentId: conductStudent.id, status: 'ACTIVE' },
              select: { pointsDeducted: true, hoursAttributed: true, quarterId: true },
            }).catch(() => []),
          ]);

          // ⭐ 2026-09-30 — Sauvegarder activeSanctions dans la portée externe
          //    pour que le bloc assiduité puisse le réutiliser.
          resolvedActiveSanctions = activeSanctions;

          if (ledgerRow) {
            conductScore = Number(ledgerRow.conductFinal) || null;
            conductReference = Number(ledgerRow.conductReference) || 17;
          }

          // ⭐ 2026-09-28 — FALLBACK : si pas de conduct_ledger (l'élève n'a pas
          //    de ledger pour ce trimestre), calculer depuis les sanctions :
          //    conductScore = conduct_reference - Σ(points_deducted des sanctions
          //    actives). Si pas de sanction non plus → conductScore =
          //    conduct_reference (note de départ).
          if (conductScore === null) {
            if (conductSettings) {
              conductReference = Number(conductSettings.conductReference) || 17;
            }
            // ⭐ Si on a un quarterId, ne compter QUE les sanctions de ce
            //    trimestre (ou sans quarterId = legacy).
            const filteredSanctions = resolvedQuarterId
              ? activeSanctions.filter(s => !s.quarterId || s.quarterId === resolvedQuarterId)
              : activeSanctions;
            const totalDeducted = filteredSanctions.reduce((sum, s) => sum + (Number(s.pointsDeducted) || 0), 0);
            conductScore = Math.max(0, (conductReference ?? 17) - totalDeducted);
          }
        }

        // 4. Récupérer les distinctions depuis school_academic_settings
        //    ⭐ 2026-10-06 — Cette requête est désormais parallélisée avec
        //    conductSetting dans la vague 1 ci-dessus (variable `settings`).
        //    L'ancien appel séquentiel a été supprimé pour économiser 1 round
        //    trip sur Neon.

        if (settings.length > 0 && settings[0].config) {
          const cfg = typeof settings[0].config === 'string'
            ? JSON.parse(settings[0].config)
            : settings[0].config;

          // ⭐ LOT 219 — MENTIONS DU CONSEIL DE CLASSE : la config réelle des
          //    écoles (Paramètres académiques) stocke « mentions » :
          //      [{ label: "Très Bien", minScore: 16, maxScore: 20,
          //         appreciation: "Félicitations du jury" }, ... ]
          //    Le bloc « Mention du conseil de classe » du bulletin doit lister
          //    les MENTIONS DU CONSEIL définies par l'école :
          //      - style « distinctions » (legacy) : {label, type, minScore, maxScore}
          //        → utilisées telles quelles ;
          //      - style « mentions » : la mention du conseil = l'APPRECIATION
          //        (« Félicitations du jury », « Encouragements »,
          //        « Tableau d'honneur », « Avertissement »…) ; une mention sans
          //        appreciation (ex : « Passable ») ne produit pas de case.
          //    Sanction si le texte contient avertissement/blâme/exclusion/mis en garde.
          const SANCTION_RE = /avertissement|bl\u00e2me|blame|exclusion|mis en garde/i;
          const typeOf = (d: any): 'DISTINCTION' | 'SANCTION' => {
            if (d?.type === 'DISTINCTION' || d?.type === 'SANCTION') return d.type;
            return SANCTION_RE.test(`${d?.label || ''} ${d?.appreciation || ''}`) ? 'SANCTION' : 'DISTINCTION';
          };

          const legacyDistinctions: any[] = Array.isArray(cfg.distinctions) ? cfg.distinctions : [];
          const mentionsCfg: any[] = Array.isArray(cfg.mentions) ? cfg.mentions : [];

          // Construire la liste de cases du bloc conseil
          let councilItems: Array<{ label: string; type: 'DISTINCTION' | 'SANCTION'; minScore: number; maxScore: number }> = [];
          if (legacyDistinctions.length > 0) {
            councilItems = legacyDistinctions.map((d: any) => ({
              label: d.label, type: typeOf(d),
              minScore: d.minScore, maxScore: d.maxScore,
            }));
          } else if (mentionsCfg.length > 0) {
            // Cases = appreciations non vides (dédupliquées, sans doublon de libellé)
            const seen = new Set<string>();
            for (const m of mentionsCfg) {
              const text = String(m?.appreciation || '').trim();
              if (!text || seen.has(text.toLowerCase())) continue;
              seen.add(text.toLowerCase());
              councilItems.push({
                label: text,
                type: SANCTION_RE.test(text) ? 'SANCTION' : 'DISTINCTION',
                minScore: Number(m?.minScore ?? 0),
                maxScore: Number(m?.maxScore ?? 20),
              });
            }
            // École sans appreciations définies → repli sur les labels
            if (councilItems.length === 0) {
              councilItems = mentionsCfg.map((m: any) => ({
                label: m?.label || '', type: typeOf(m),
                minScore: Number(m?.minScore ?? 0), maxScore: Number(m?.maxScore ?? 20),
              }));
            }
          }

          if (councilItems.length > 0) {
            allDistinctions = councilItems;

            // Case cochée = mention du conseil correspondant à la moyenne
            if (typeof body.generalAverage === 'number') {
              const avg = body.generalAverage;
              if (legacyDistinctions.length > 0) {
                // Style « distinctions » legacy : label de la distinction qui matche
                for (const d of legacyDistinctions) {
                  if (avg >= Number(d?.minScore ?? 0) && avg <= Number(d?.maxScore ?? 20)) {
                    distinctionLabel = d.label;
                    distinctionType = typeOf(d);
                    break;
                  }
                }
              } else {
                // Style « mentions » : appreciation de la mention qui matche
                for (const m of mentionsCfg) {
                  if (avg >= Number(m?.minScore ?? 0) && avg <= Number(m?.maxScore ?? 20)) {
                    const text = String(m?.appreciation || '').trim();
                    if (text) {
                      distinctionLabel = text;
                      distinctionType = SANCTION_RE.test(text) ? 'SANCTION' : 'DISTINCTION';
                    }
                    break;
                  }
                }
              }
            }
          }
        }

        // 5. ⭐ 2026-09-28 — Récupérer le total d'heures d'assiduité depuis
        //    le module Vie Scolaire (Σ sanction.hoursAttributed pour l'élève
        //    + trimestre courant, status ACTIVE). Affiché dans le bloc
        //    « Assiduité » de la page 2 du bulletin secondaire.
        //    On réutilise `resolvedConductStudent` et `resolvedActiveSanctions`
        //    (déclarés dans la portée externe) et `resolvedQuarterId`
        //    (déjà résolu plus haut — priorité body.periodId).
        //    ⭐ 2026-09-30 — FIX RÉGRESSION : avant, activeSanctions était
        //    inaccessible depuis ce bloc (portée de bloc const) →
        //    assiduityHours et sanctionCount restaient null → le PDF
        //    n'affichait plus les sanctions.
        if (resolvedConductStudent) {
          if (resolvedQuarterId) {
            // ⭐ On réutilise resolvedActiveSanctions (sauvegardé dans la
            //    portée externe). On filtre par quarterId (ou quarterId=null
            //    pour les sanctions legacy sans trimestre).
            const filteredAssiduitySanctions = resolvedActiveSanctions.filter(
              s => !s.quarterId || s.quarterId === resolvedQuarterId,
            );
            assiduityHours = filteredAssiduitySanctions.reduce((sum, s) => sum + (Number(s.hoursAttributed) || 0), 0);
            sanctionCount = filteredAssiduitySanctions.length;
          }
        }
      } catch {
        // Silent fail — pas de conduite/distinction, le bulletin reste généré
      }
    }

    // ⭐ 2026-09-28 — RÉSOUDRE LE NOM DE L'ENSEIGNANT PAR MATIÈRE
    //    Pour chaque matière de body.subjects[], on cherche l'enseignant
    //    assigné à (classe, matière) via TeacherClassAssignment + ClassSubject.
    //    On ne fait cet appel QUE pour les bulletins secondaires (les seuls
    //    qui affichent la colonne « Professeur »), pour éviter la latence
    //    sur les bulletins primaire/maternelle/anglophone qui n'en ont pas
    //    besoin.
    let resolvedSubjects = body.subjects;
    if (Array.isArray(body.subjects) && body.subjects.length > 0
        && (body.isSecondary || body.isSecondaryEval)
        && student?.id && resolvedTenantId && academicYearId) {
      try {
        // ⭐ 2026-10-06 — RÉUTILISATION : on a déjà student.id (vague 1) et
        //    enrollment (vague 2, stocké dans resolvedEnrollment). Plus
        //    besoin de refaire 2 requêtes séquentielles (student.findFirst +
        //    studentEnrollment.findFirst) — économie de ~2-4s sur Neon cold.
        //    Pour les élèves anglophones, resolvedEnrollment peut venir de
        //    ClassStudent (fallback) avec academicClassId=null mais classId
        //    non-null — c'est suffisant pour TeacherClassAssignment.

        // 2. Pour chaque matière, résoudre le teacher via TeacherClassAssignment
        //    ⚠️ TeacherClassAssignment n'a PAS de subjectId direct ; la
        //    relation est via ClassSubject (FK classSubjectId → ClassSubject
        //    qui a subjectId). On filtre donc par `classSubject.subjectId`.
        const subjectIds: string[] = body.subjects
          .map((s: any) => s.id)
          .filter((id: any) => typeof id === 'string' && id.length > 0);

        if (subjectIds.length > 0 && (resolvedEnrollment?.classId || resolvedEnrollment?.academicClassId)) {
          // ⭐ Stratégie : on tente d'abord par classe physique (classId
          //    sur TeacherClassAssignment), puis par classe officielle
          //    (academicClassId sur ClassSubject via classSubject). Les 2
          //    chemins coexistent dans le schéma Prisma — l'un des deux
          //    aura des données selon comment l'école a configuré ses
          //    affectations.
          const classFilters: any[] = [];
          if (resolvedEnrollment?.classId) {
            classFilters.push({ classId: resolvedEnrollment.classId });
          }
          if (resolvedEnrollment?.academicClassId) {
            classFilters.push({ classSubject: { academicClassId: resolvedEnrollment.academicClassId } });
          }

            const assignments = await this.prisma.teacherClassAssignment.findMany({
              where: {
                tenantId: resolvedTenantId,
                academicYearId,
                classSubject: { subjectId: { in: subjectIds } },
                OR: classFilters,
              },
              include: {
                teacher: { select: { firstName: true, lastName: true, gender: true } },
                classSubject: { select: { subjectId: true } },
              },
            }).catch(() => []);

            // Construire la map subjectId → teacherName
            const teacherBySubject = new Map<string, string>();
            for (const a of assignments) {
              const sid = a.classSubject?.subjectId;
              if (!sid) continue;
              if (teacherBySubject.has(sid)) continue; // premier trouvé gagne
              if (a.teacher) {
                const last = (a.teacher.lastName || '').trim().toUpperCase();
                const first = (a.teacher.firstName || '').trim();
                const civility = a.teacher.gender === 'F' ? 'Mme'
                  : (a.teacher.gender === 'M' ? 'M.' : '');
                const name = civility
                  ? `${civility} ${last} ${first}`.trim()
                  : `${last} ${first}`.trim();
                if (name) teacherBySubject.set(sid, name);
              }
            }

            // 3. Réinjecter les teacherName dans subjects[]
            resolvedSubjects = body.subjects.map((s: any) => ({
              ...s,
              teacherName: s.teacherName
                || teacherBySubject.get(s.id)
                || null,
            }));
          }
      } catch {
        // Silent fail — on retombe sur body.subjects tel quel
      }
    }

    // ⭐ 2026-09-29 — REFONTE : le backend est la SOURCE DE VÉRITÉ pour la conduite.
    //    Avant : le frontend injectait une matière « Conduite » (synthetic subject
    //    id __conduct__) avec un score calculé côté frontend (mais les URLs
    //    /api/discipline/conduct et /api/discipline/sanctions étaient fausses →
    //    fetchs retournaient null → tous les élèves affichaient 17/20 = default).
    //    Désormais : le frontend n'injecte PLUS Conduite. Le backend :
    //      1. résout conductScore depuis conduct_ledger (ou calcul depuis sanctions)
    //      2. INJECTE la matière Conduite dans subjects[] si elle n'existe pas
    //         (notamment pour le bulletin EN Report Book où le frontend n'envoie
    //         jamais de matière Conduite)
    //      3. ou MET À JOUR le score de la matière Conduite existante si le
    //         frontend en a envoyé une (rétro-compatibilité)
    //    ⭐ Source de vérité = backend (conduct_ledger + sanctions du module
    //    Vie Scolaire, configuré par l'école).
    let subjectsWithConduite = resolvedSubjects;
    if (isAnySecondary && conductScore !== null && Array.isArray(resolvedSubjects)) {
      const existingConduiteIdx = resolvedSubjects.findIndex(
        (s: any) => s.name && s.name.toLowerCase() === 'conduite',
      );
      if (existingConduiteIdx >= 0) {
        // Mise à jour de la matière existante
        subjectsWithConduite = resolvedSubjects.map((s: any) => {
          if (s.name && s.name.toLowerCase() === 'conduite') {
            return {
              ...s,
              score: conductScore,
              // ⭐ Pour EN Report Book : on remplit aussi firstCA/secondCA/exam/total
              //    pour que la matière Conduite s'affiche correctement dans le
              //    tableau 10 colonnes (FCA/SCA/EXAM/Total/100). On met le score
              //    en Total /100 et on calcule firstCA/secondCA/exam à 0 (la
              //    matière Conduite n'a pas de composantes CA).
              firstCA: s.firstCA ?? null,
              secondCA: s.secondCA ?? null,
              exam: s.exam ?? null,
              total: s.total ?? conductScore,
              // ⭐ Pour FR trimestriel/évaluation : on remplit secMoyenne + secNoteCoef
              secMoyenne: s.secMoyenne ?? conductScore,
              secNoteCoef: s.secNoteCoef ?? (conductScore * (s.secCoef ?? 1)),
              // ⭐ 2026-09-29 — FIX ABS dans colonne « Moyenne d'interrogation » :
              //    secHasSlot: true déclenchait l'affichage « ABS » quand secInt1/
              //    secInt2/secMoyInter étaient null (cell(v) → v === null &&
              //    secHasSlot ? 'ABS' : '—'). Or la Conduite n'a PAS de composantes
              //    INT1/INT2/DS1/DS2 (ce sont des notes d'évaluations), donc on
              //    force secHasSlot: false pour que les colonnes vides affichent
              //    « — » et non « ABS ».
              secHasSlot: false,
              secInt1: null,
              secInt2: null,
              secMoyInter: null,
              secDs1: null,
              secDs2: null,
              appreciation: conductScore >= (conductReference ?? 17) * 0.6 ? 'Satisfaisant' : 'À améliorer',
            };
          }
          return s;
        });
      } else {
        // ⭐ Injection de la matière Conduite (cas du bulletin EN Report Book
        //    où le frontend n'envoie pas de matière Conduite)
        const conductSubject: any = {
          id: '__conduct__',
          name: 'Conduite',
          coefficient: 1,
          score: conductScore,
          isAbsent: false,
          appreciation: conductScore >= (conductReference ?? 17) * 0.6 ? 'Satisfaisant' : 'À améliorer',
          // Pour le bulletin FR secondaire (buildHtmlSecondaire)
          // ⭐ 2026-09-29 — FIX ABS dans colonne « Moyenne d'interrogation » :
          //    secHasSlot: true déclenchait l'affichage « ABS » quand secInt1/
          //    secInt2/secMoyInter étaient null (cell(v) → v === null &&
          //    secHasSlot ? 'ABS' : '—'). Or la Conduite n'a PAS de composantes
          //    INT1/INT2/DS1/DS2 (ce sont des notes d'évaluations), donc on
          //    doit mettre secHasSlot: false pour que les colonnes vides
          //    affichent « — » et non « ABS ».
          secCoef: 1,
          secMoyenne: conductScore,
          secNoteCoef: conductScore,
          secHasSlot: false,
          secInt1: null,
          secInt2: null,
          secMoyInter: null,
          secDs1: null,
          secDs2: null,
          // Pour le bulletin EN Report Book (buildHtmlAnglophone)
          firstCA: null,
          secondCA: null,
          exam: null,
          total: conductScore,
        };
        subjectsWithConduite = [...resolvedSubjects, conductSubject];
      }
    }

    // ⭐ 2026-12-24 — COHÉRENCE TOTALE CONDUITE (coefficient 1) : recalcul de
    //    la moyenne générale du payload depuis les lignes FINALES (matières +
    //    Conduite coef 1). La page 1 du PDF recalcule déjà le rapport des
    //    totaux rendus ; sans ce recalcul, la page 2 (« Moyenne trimestrielle
    //    »), le message WhatsApp et la fiche persistée (ReportCard) pouvaient
    //    afficher une moyenne SANS la conduite (payload front sans la ligne
    //    Conduite : race au clic, ou hydratation mobile) — incohérente avec
    //    le tableau de la page 1.
    //    • Second cycle (4e → Term) : Σ(note coef) / Σ(coefficients), la
    //      conduite coef 1 et sa note y entrent comme une matière.
    //    • Premier cycle (6e/5e) : moyenne SIMPLE des moyennes rendues, la
    //      conduite compte comme une matière (miroir du moteur web).
    //    Piste EN : lignes sans secMoyenne (moyennes /100) → aucun recadrage.
    if (isAnySecondary && Array.isArray(subjectsWithConduite) && subjectsWithConduite.length > 0) {
      const mRows = subjectsWithConduite.filter(
        (s: any) => typeof s?.secMoyenne === 'number' && !isNaN(s.secMoyenne),
      );
      if (mRows.length > 0) {
        if (body.secJunior === true) {
          body.generalAverage =
            mRows.reduce((sum: number, s: any) => sum + (s.secMoyenne as number), 0) / mRows.length;
        } else {
          const cSumR = mRows.reduce(
            (sum: number, s: any) => sum + (typeof s.secCoef === 'number' ? s.secCoef : 1), 0,
          );
          const nSumR = mRows.reduce(
            (sum: number, s: any) => sum + (typeof s.secNoteCoef === 'number'
              ? s.secNoteCoef
              : (s.secMoyenne as number) * (typeof s.secCoef === 'number' ? s.secCoef : 1)),
            0,
          );
          if (cSumR > 0) body.generalAverage = nSumR / cSumR;
        }
      }
    }

    // ⭐ 2026-11-13 — Identité secondaire : écoles combinées — le secondaire peut
    //    porter un nom/logo/contacts DIFFÉRENTS (tenant_level_identity_profiles).
    //    Overlay appliqué AVANT la fusion pdfData. L'élève précis
    //    (studentSchoolLevelId) prime sur le flag du front ; overlay null ⇒
    //    branding global inchangé (maternelle/primaire = identité par défaut).
    //    ⭐ 2026-11-15 — PRIORITÉ INVERSÉE quand l'identité secondaire est configurée :
    //    le front envoie TOUJOURS l'identité globale (useSchoolIdentity) dans
    //    body.school* — l'ancienne fusion `body.school* || branding.school*`
    //    écrasait donc l'overlay secondaire à chaque coup (le nom/contacts du
    //    secondaire ne s'affichaient jamais dans les PDF). Désormais :
    //    overlay secondaire > body > branding global ; sans overlay (maternelle/
    //    primaire, ou secondaire non configuré) l'ancienne priorité est gardée.
    let secondaryIdentityApplied = false;
    if (isAnySecondary) {
      const secOverlay = await resolveLevelIdentityOverlay(
        this.prisma,
        resolvedTenantId,
        studentSchoolLevelId ? { schoolLevelId: studentSchoolLevelId } : { isSecondary: true },
      );
      if (secOverlay) {
        secondaryIdentityApplied = true;
        // Helper partagé : remplace les champs canoniques non vides (schoolName).
        const mergedBranding: any = applyLevelIdentityOverlay(branding, secOverlay);
        // Mapping local : champs canoniques de l'overlay → noms school* lus par
        // la fusion pdfData ci-dessous (le template consomme schoolLogo/…).
        branding = {
          ...mergedBranding,
          schoolLogo: secOverlay.logoUrl || mergedBranding.schoolLogo || null,
          schoolAddress: secOverlay.address || mergedBranding.schoolAddress || null,
          schoolPhone: secOverlay.phonePrimary || mergedBranding.schoolPhone || null,
          schoolEmail: secOverlay.email || mergedBranding.schoolEmail || null,
          schoolSlogan: secOverlay.slogan || mergedBranding.schoolSlogan || null,
        };
      }
    }
    const schoolField = (key: 'schoolName' | 'schoolLogo' | 'schoolAddress' | 'schoolPhone' | 'schoolEmail' | 'schoolSlogan') => {
      const fromBody = (body as any)[key];
      const fromBranding = (branding as any)[key];
      return secondaryIdentityApplied ? (fromBranding || fromBody) : (fromBody || fromBranding);
    };

    // Fusionner les données du frontend avec le branding + teacherName résolu
    const pdfData = {
      ...body,
      subjects: subjectsWithConduite,
      schoolName: schoolField('schoolName'),
      schoolLogo: schoolField('schoolLogo'),
      schoolAddress: schoolField('schoolAddress'),
      schoolPhone: schoolField('schoolPhone'),
      schoolEmail: schoolField('schoolEmail'),
      schoolSlogan: schoolField('schoolSlogan'),
    // ⭐ Nom du titulaire : priorité au backend (résolu via Teacher),
    //    fallback sur ce que le frontend a envoyé (pour rétro-compat)
      teacherName: teacherName || body.teacherName || null,
      teacherGender: teacherGender || body.teacherGender || null,
      // ⭐ LOT 217 — SIGNATURE AUTOMATIQUE du professeur principal :
      //    si le directeur n'a pas dessiné de signature dans l'UI, le PDF
      //    embarque celle enregistrée par l'enseignant lui-même dans son
      //    portail (Paramètres → Ma signature, Teacher.signatureUrl).
      teacherSignature: body.teacherSignature || mainTeacherSignatureUrl || null,
      // ⭐ Champs anglophones : résolus backend (âge + admission number)
      studentAge: body.studentAge ?? studentAge,
      admissionNumber: body.admissionNumber || admissionNumber || body.studentMatricule || null,
      // ⭐ Photo de l'élève : résolue depuis student_photos (priorité au backend)
      studentPhotoUrl: studentPhotoUrl || body.studentPhotoUrl || null,
      // ⭐ SECONDAIRE — Conduite + Distinction/Sanction (résolues backend)
      // ⭐ 2026-09-29 — conductScore/conductReference TOUJOURS prioritaires côté
      //    backend (résolu depuis conduct_ledger ou calculé depuis sanctions).
      //    Le frontend envoie aussi conductScore (depuis son useEffect __conduct__)
      //    mais cette valeur peut être la baseline (si le frontend n'a pas trouvé
      //    le ledger). On ignore body.conductScore si le backend a résolu une valeur.
      conductScore: conductScore !== null ? conductScore : (body.conductScore ?? null),
      conductReference: conductReference ?? body.conductReference ?? null,
      // ⭐ 2026-09-29 — isSecondaryLevel : passé explicitement au PDF service
      //    pour que buildHtmlAnglophone sache s'il doit afficher la section
      //    Conduct (uniquement pour le bulletin EN secondary, pas EN primary).
      isSecondaryLevel: body.isSecondaryLevel ?? false,
      // ⭐ 2026-09-28 — Assiduité (total d'heures depuis module Vie Scolaire)
      assiduityHours: assiduityHours ?? body.assiduityHours ?? null,
      sanctionCount: sanctionCount ?? body.sanctionCount ?? null,
      distinctionLabel: distinctionLabel || body.distinctionLabel || null,
      distinctionType: distinctionType || body.distinctionType || null,
      // ⭐ 2026-09-28 — Toutes les distinctions pour cases à cocher
      allDistinctions: allDistinctions || body.allDistinctions || null,
      // ⭐ Directeur : résolu backend depuis school_directors (par niveau + langue)
      //    Priorité au backend si trouvé, sinon fallback sur ce que le frontend a envoyé
      directorName: directorName || body.directorName || null,
      directorSignature: directorSignature || body.directorSignature || null,
      // ⭐ 2026-09-16 — Cachets nominatifs automatiques (data-URL) du directeur
      directorSeals,
    };

    // ⭐ Nom du fichier : bulletin_[élève]_[type éval]_[trimestre].pdf
    const safeName = (body.studentName || 'eleve').replace(/\s+/g, '_').replace(/[^\w\-]/g, '');
    const safeEvalType = (body.evaluationTypeCode || body.evaluationTypeName || 'eval').replace(/\s+/g, '_').replace(/[^\w\-]/g, '');
    const safePeriod = (body.periodName || 'periode').replace(/\s+/g, '_').replace(/[^\w\-]/g, '');
    const filename = `bulletin_${safeName}_${safeEvalType}_${safePeriod}.pdf`;

    return {
      pdfData,
      filename,
      studentId: student?.id ?? null,
      schoolLevelId: studentSchoolLevelId ?? null,
    };
  }

  /**
   * ⭐ private persistBulletinDocument — rattache le bulletin PDF généré au
   *    ReportCard de l'élève (filePath = URL publique de l'archive R2/S3) et
   *    alimente les données de synthèse (moyenne générale, rang, items par
   *    matière) pour l'affichage dans le PORTAIL PARENT (onglet « Bulletins » :
   *    ligne par matière + bouton PDF → exactement le document généré par le
   *    directeur). Best-effort : aucun échec ici ne bloque le téléchargement.
   *
   *    ⭐ 2026-11-23 — fallbackFilePath : si l'archive R2/S3 est indisponible,
   *    le lien public de repli (/bulletin/[token], 30 jours — octets dans
   *    bulletin_pdf_shares) est utilisé comme filePath — le parent conserve
   *    TOUJOURS son bouton PDF. Retourne l'ID de la ligne ReportCard (l'appelant
   *    whatsapp-link marque alors PARENT_SENT + sentToParentAt).
   *
   *    ⚠️ Ne touche JAMAIS au statut du workflow — seuls
   *    filePath/generatedAt/overallAverage/rank/items sont mis à jour ; la
   *    ligne est créée en DRAFT si elle n'existe pas (l'appelant marque).
   */
  private async persistBulletinDocument(
    resolvedTenantId: string | undefined,
    academicYearId: string,
    pdfData: any,
    buffer: Buffer,
    studentId: string | null,
    schoolLevelId: string | null,
    fallbackFilePath: string | null = null,
  ): Promise<string | null> {
    if (!resolvedTenantId || !studentId || !pdfData?.periodId) return null;

    // 1. Archiver le PDF (clé déterministe — une re-génération écrase l'ancien)
    let filePath: string | null = null;
    try {
      const key = `bulletins/${resolvedTenantId}/${studentId}/bulletin-${pdfData.periodId}${pdfData.evaluationTypeId ? `-${pdfData.evaluationTypeId}` : ''}.pdf`;
      const stored = await this.storageService.uploadBuffer(buffer, key);
      // URL publique (R2/S3/Blob) uniquement — un chemin relatif local ne serait
      // pas téléchargeable depuis le portail parent.
      if (typeof stored === 'string' && /^https?:\/\//.test(stored)) filePath = stored;
    } catch {
      // Storage indisponible — repli : lien public /bulletin/[token] fourni
      //    par l'appelant (les octets sont déjà dans bulletin_pdf_shares).
      filePath = fallbackFilePath && /^https?:\/\//.test(fallbackFilePath) ? fallbackFilePath : null;
    }
    if (!filePath) filePath = fallbackFilePath && /^https?:\/\//.test(fallbackFilePath) ? fallbackFilePath : null;
    if (!filePath) return null;

    // 2. Retrouver/créer la ligne ReportCard (clé du workflow : tenant + année
    //    + élève + période + type d'évaluation) SANS toucher au statut.
    const where: any = {
      tenantId: resolvedTenantId,
      academicYearId,
      studentId,
      quarterId: pdfData.periodId,
    };
    if (pdfData.evaluationTypeId) {
      where.evaluationTypeId = pdfData.evaluationTypeId;
    } else {
      where.OR = [{ evaluationTypeId: null }, { evaluationTypeId: '' }];
    }

    const existing = await this.prisma.reportCard.findFirst({ where }).catch(() => null);

    const generalAverage = typeof pdfData.generalAverage === 'number'
      ? pdfData.generalAverage
      : (typeof pdfData.generalAverage === 'string' && !isNaN(Number(pdfData.generalAverage))
        ? Number(pdfData.generalAverage)
        : 0);
    const classRank = typeof pdfData.classRank === 'number' ? Math.round(pdfData.classRank) : null;

    let reportCardId: string;
    if (existing) {
      await this.prisma.reportCard.update({
        where: { id: existing.id },
        data: {
          filePath,
          generatedAt: new Date(),
          // ⭐⭐ FIX 2026-12-26 (2e vague, retour promoteur : « les moyennes ne
          //    sont pas les vraies notes des élèves ») — AUTO-RÉPARATION DES
          //    NOTES comme pour les libellés ci-dessous : les fiches créées par
          //    l'ANCIEN envoi groupé standard (hydratation depuis fiches d'un
          //    autre type) portaient les NOTES d'une autre évaluation
          //    (Soulémou ADAMOU, CSP Mon Avenir Plus : fiche EC avec
          //    overallAverage 13,43/rang 17 = ses notes EM2 ; moyenne EC réelle
          //    16,44). L'ancienne règle « existing.overallAverage || general »
          //    conservait ÉTERNELLEMENT la valeur empoisonnée — la base ne se
          //    réparait jamais au fil des envois. Désormais : la moyenne et le
          //    rang du document ÉMIS (payload fidèle à l'écran) font foi — le
          //    portail parent et le mobile s'alignent au premier (re)envoi.
          overallAverage: generalAverage > 0 ? generalAverage : (existing.overallAverage || 0),
          ...(classRank != null ? { rank: classRank } : (existing.rank != null ? {} : { rank: null })),
          // ⭐⭐ FIX 2026-12-26 — auto-réparation du libellé à chaque (re)génération
          //    ou envoi : les fiches créées par l'ancien bug d'agrégation portaient
          //    code/nom d'un AUTRE type (ex. « EM2 » sur une fiche typée EC —
          //    Mon Avenir Plus 26/12). Le document rendu étant fidèle au type du
          //    payload, on réaligne les champs dénormalisés sur CE type — la base
          //    se corrige d'elle-même au premier envoi, sans migration manuelle.
          ...(pdfData.evaluationTypeId
            ? {
                evaluationTypeId: pdfData.evaluationTypeId,
                evaluationTypeCode: pdfData.evaluationTypeCode ?? null,
                evaluationTypeName: pdfData.evaluationTypeName ?? null,
              }
            : {}),
        },
      });
      reportCardId = existing.id;
    } else {
      if (!schoolLevelId) return null; // impossible de créer la ligne sans niveau
      const created = await this.prisma.reportCard.create({
        data: {
          tenantId: resolvedTenantId,
          academicYearId,
          schoolLevelId,
          studentId,
          quarterId: pdfData.periodId,
          type: 'BULLETIN',
          overallAverage: generalAverage,
          rank: classRank,
          status: 'DRAFT',
          filePath,
          generatedAt: new Date(),
          evaluationTypeId: pdfData.evaluationTypeId || null,
          evaluationTypeName: pdfData.evaluationTypeName || null,
          evaluationTypeCode: pdfData.evaluationTypeCode || null,
        },
      });
      reportCardId = created.id;
    }

    // 3. Items par matière (tableau du portail parent) — remplacés à chaque
    //    génération pour refléter exactement le document émis. Seules les
    //    matières réelles (UUID) avec une moyenne numérique sont écrites.
    const subjects: any[] = Array.isArray(pdfData.subjects) ? pdfData.subjects : [];
    const itemRows = subjects
      .filter((s: any) => s?.id && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(String(s.id)))
      .map((s: any) => {
        const average = typeof s.score === 'number'
          ? s.score
          : typeof s.secMoyenne === 'number'
            ? s.secMoyenne
            : typeof s.total === 'number'
              ? s.total
              : null;
        const coefficient = typeof s.coefficient === 'number'
          ? s.coefficient
          : typeof s.secCoef === 'number'
            ? s.secCoef
            : 1;
        const rank = typeof s.subjectRank === 'number'
          ? s.subjectRank
          : typeof s.secRank === 'number'
            ? s.secRank
            : null;
        // ⭐ 2026-12-29 — EPS d'un élève INAPTE au sport : pas de moyenne, mais
        // on persiste la ligne avec comments='INAPTE' (portail parent + mobile
        // afficheront « INAPTE ») sans fausser les moyennes générales.
        const isInapte = s?.isInapte === true || String(s?.appreciation || '').trim().toUpperCase() === 'INAPTE';
        return (average !== null || isInapte) ? {
          reportCardId,
          subjectId: String(s.id),
          average: average !== null ? average : 0,
          coefficient,
          rank: rank !== null ? Math.round(rank) : null,
          comments: isInapte ? 'INAPTE' : (s.appreciation || null),
        } : null;
      })
      .filter(Boolean) as any[];

    if (itemRows.length > 0) {
      await this.prisma.reportCardItem.deleteMany({ where: { reportCardId } }).catch(() => {});
      await this.prisma.reportCardItem.createMany({
        data: itemRows.map((r: any) => ({
          tenantId: resolvedTenantId!,
          academicYearId,
          schoolLevelId: schoolLevelId!,
          ...r,
        })),
      }).catch(() => {});
    }

    // ⭐ 2026-11-23 — Retourne l'ID de la ligne ReportCard (pour marquer
    //    PARENT_SENT au moment de l'envoi WhatsApp — le parent doit voir le
    //    bulletin ET son PDF dans son portail dès que la direction envoie).
    return reportCardId;
  }

  /**
   * ⭐ PATCH /institutional-exams/bulletins/director-visa
   *
   * Met à jour le visa du directeur pour un élève donné (par période + année).
   * Auto-save : appelé à chaque sortie de ligne (blur) côté frontend.
   * Crée ou met à jour le ReportCard correspondant.
   *
   * Body: { studentId, periodId, directorVisa, academicYearId?, schoolLevelId? }
   */
  @Patch('director-visa')
  @Permissions('exams.manage')
  async updateDirectorVisa(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Headers() headers: any,
    @AcademicYearId() academicYearId: string,
    @Body() body: {
      studentId: string;
      periodId: string;
      directorVisa: string;
      schoolLevelId?: string;
    },
  ) {
    const resolvedTenantId = tenantId || user?.tenantId || headers?.['x-tenant-id'];
    if (!resolvedTenantId) throw new ForbiddenException('Tenant ID requis');
    if (!body.studentId || !body.periodId) {
      throw new ForbiddenException('studentId et periodId sont requis');
    }

    // Récupérer l'enrollment pour schoolLevelId et classId
    const enrollment = await this.prisma.studentEnrollment.findFirst({
      where: { tenantId: resolvedTenantId, academicYearId, studentId: body.studentId },
      select: { schoolLevelId: true, classId: true },
    });
    const schoolLevelId = body.schoolLevelId || enrollment?.schoolLevelId;
    if (!schoolLevelId) {
      throw new ForbiddenException('schoolLevelId non résolu pour cet élève');
    }

    // Upsert ReportCard — met à jour directorVisa ou crée le ReportCard
    const existing = await this.prisma.reportCard.findFirst({
      where: {
        tenantId: resolvedTenantId,
        academicYearId,
        studentId: body.studentId,
        quarterId: body.periodId,
      },
    });

    const now = new Date();
    if (existing) {
      const updated = await this.prisma.reportCard.update({
        where: { id: existing.id },
        data: {
          directorVisa: body.directorVisa,
          directorVisaUpdatedAt: now,
        },
      });
      return { success: true, reportCardId: updated.id, directorVisa: updated.directorVisa, updatedAt: now };
    }

    const created = await this.prisma.reportCard.create({
      data: {
        tenantId: resolvedTenantId,
        academicYearId,
        schoolLevelId,
        studentId: body.studentId,
        quarterId: body.periodId,
        type: 'BULLETIN',
        overallAverage: 0,
        status: 'DRAFT',
        directorVisa: body.directorVisa,
        directorVisaUpdatedAt: now,
      },
    });
    return { success: true, reportCardId: created.id, directorVisa: created.directorVisa, updatedAt: now, created: true };
  }

  /**
   * ⭐ GET /institutional-exams/bulletins/director-visa
   *
   * Récupère le visa du directeur pour un élève + période donnés.
   * Query: ?studentId=X&periodId=Y
   */
  @Get('director-visa')
  @Permissions('exams.read')
  async getDirectorVisa(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Headers() headers: any,
    @AcademicYearId() academicYearId: string,
    @Query('studentId') studentId: string,
    @Query('periodId') periodId: string,
  ) {
    const resolvedTenantId = tenantId || user?.tenantId || headers?.['x-tenant-id'];
    if (!resolvedTenantId || !studentId || !periodId) {
      return { directorVisa: null, updatedAt: null };
    }

    const reportCard = await this.prisma.reportCard.findFirst({
      where: {
        tenantId: resolvedTenantId,
        academicYearId,
        studentId,
        quarterId: periodId,
      },
      select: { directorVisa: true, directorVisaUpdatedAt: true },
    });

    return {
      directorVisa: reportCard?.directorVisa ?? null,
      updatedAt: reportCard?.directorVisaUpdatedAt ?? null,
    };
  }

  /**
   * Récupère le branding du tenant (logo, nom, contact).
   */
  private async getTenantBranding(tenantId: string) {
    try {
      const profile = await this.prisma.tenantIdentityProfile.findFirst({
        where: { tenantId, isActive: true },
        select: { schoolName: true, logoUrl: true, address: true, phonePrimary: true, email: true, slogan: true },
      });

      if (profile?.schoolName) {
        const apiBaseUrl = 'https://api.academiahelm.com';
        return {
          schoolName: profile.schoolName,
          schoolLogo: profile.logoUrl ? `${apiBaseUrl}/api/tenants/${tenantId}/logo` : null,
          schoolAddress: profile.address,
          schoolPhone: profile.phonePrimary,
          schoolEmail: profile.email,
          schoolSlogan: profile.slogan,
        };
      }

      const tenant = await this.prisma.tenant.findUnique({ where: { id: tenantId }, select: { name: true } });
      return { schoolName: tenant?.name || 'Établissement' };
    } catch {
      return { schoolName: 'Établissement' };
    }
  }
}
