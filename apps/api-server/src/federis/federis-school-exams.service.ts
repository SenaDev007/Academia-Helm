/**
 * FederisSchoolExamsService — Examens nationaux côté établissement (CEP / BEPC / Bac / CAP)
 * ═══════════════════════════════════════════════════════════════════════════
 * Academia Helm ↔ Academia Federis (2026-09-27 — CAP ajouté le 2026-09-29).
 *
 * Le patronat regroupe les écoles privées d'un département et organise les
 * examens inter-écoles. Quatre examens nationaux sanctionnent la fin de cycle :
 *
 *   CEP  — Certificat d'Études Primaires       → élèves de CM2
 *   BEPC — Brevet d'Études du Premier Cycle    → élèves de 3ème
 *   BAC  — Baccalauréat (séries A1, C, D…)     → élèves de Terminale
 *   CAP  — Certificat d'Aptitude Professionnelle → élèves de Terminale CAP
 *          (filières techniques et professionnelles : mécanique, couture,
 *          électricité, menuiserie, coiffure…)
 *
 * Depuis le module Examen de l'école (onglet « Examens nationaux ») :
 *
 *   GET  /federis/school/national-exams
 *        Éligibilité dynamique : selon les niveaux activés (structure) et les
 *        classes réellement existantes (CM2 / 3ème / Terminale / Terminale
 *        CAP), seuls les sous-onglets correspondants s'affichent.
 *   GET  /federis/school/national-exams/:examType/candidates
 *        Liste des élèves éligibles pour l'année courante — CM2 (CEP),
 *        3ème (BEPC), Terminale catégorisés PAR SÉRIE (Bac), classes CAP
 *        regroupées par FILIÈRE (le nom de classe porte la filière).
 *   POST /federis/school/national-exams/:examType/selection
 *        Sélection officielle (cases à cocher) — l'école écarte les élèves
 *        en carence qu'elle ne s'engage pas à présenter.
 *   POST /federis/school/national-exams/:examType/submit
 *        Envoi TEMPS RÉEL de la liste au(x) patronat(s) rattaché(s) :
 *        création/mise à jour des ExamCandidate côté Federis + notification
 *        de l'équipe du patronat + double audit école/patronat.
 *
 * Règles transverses :
 *   - NO ACADEMIC YEAR = NO DATA ; jamais de suppression physique
 *     (retrait d'un candidat → status WITHDRAWN, pas de delete).
 *   - Lecture : tout membre de l'établissement ; sélection/envoi : direction
 *     et secrétariat (pattern federis-school.service).
 *   - L'envoi cible uniquement les patronats JOINED disposant d'une campagne
 *     d'examen active correspondante (niveau CM2 / 3EME / TERMINALE).
 */

import {
  Injectable,
  BadRequestException,
  ForbiddenException,
  NotFoundException,
  Logger,
} from '@nestjs/common';
import { PrismaService } from '../database/prisma.service';
import { NotificationService } from '../notifications/notification.service';
import { FEDERIS_PLANS, type FederisPlanCode } from './federis-patronat.service';
// ⭐ FIX « tenant SCHOOL » (2026-09-29) : les écoles réelles créées par
//    l'onboarding Helm ont type = MATERNELLE / PRIMAIRE / SECONDAIRE / MIXTE
//    (et non 'SCHOOL'). Source unique : common/constants/school-tenant-types.
import { isSchoolTenantType } from '../common/constants/school-tenant-types';
// ⭐ Délibération et relevés de notes (2026-09-30) — réception côté école :
//    board unifié du patronat + accès sécurisé aux relevés distribués
import { FederisDeliberationService } from './federis-deliberation.service';
import { FederisGradesService } from './federis-grades.service';
import { FederisPdfService } from './federis-pdf.service';
// ⭐ T27 (2026-10-01) — Téléchargement en bloc (ZIP) + envoi des relevés aux
//    parents (email + Helm Connect + cloche) : mêmes canaux que les bulletins
//    et les distinctions (pattern distinctions-notification.service).
import { createZipArchive, safeReleveFileName } from './zip-writer';
import { EmailService } from '../communication/services/email.service';
import { ChatService } from '../communication/services/chat.service';
import { ParentUserProvisioningService } from '../students/services/parent-user-provisioning.service';
import { renderEmail, escHtml } from '../hr/recruitment-email-templates';
// ⭐ FIX CYCLE D'IMPORTS (2026-09-30) : les fonctions de rapprochement
//    (classMatchesExam, resolveSeriesFromClassNames, federisLevelMatchesType)
//    et le type NationalExamType vivent désormais dans le module FEUILLE
//    federis-exam-matching (zéro import) — federis-patronat.service les
//    consomme SANS importer ce service (avant : patronat → school-exams →
//    deliberation/grades/pdf → patronat = cycle runtime → TDZ au boot SWC,
//    crash-loop Railway « Cannot access 'FederisPatronatService' before
//    initialization »).
import {
  classMatchesExam,
  federisLevelMatchesType,
  resolveSeriesFromClassNames,
  candidateIdentityKey,
  type NationalExamType,
} from './federis-exam-matching';

// Ré-export du type pour la compatibilité de l'API publique (type-only :
// éliminé par SWC — aucune arête runtime).
export type { NationalExamType } from './federis-exam-matching';

// ── DTO ─────────────────────────────────────────────────────────────────────

// ⭐ FIX 2026-09-29 « property studentIds should not exist / property
//    academicYearId should not exist » (envoi au patronat — Examens nationaux) :
//    le ValidationPipe global (main.ts — whitelist: true + forbidNonWhitelisted:
//    true) rejette TOUTE propriété dépourvue de décorateur class-validator
//    (pattern documenté dans federis-patronat.service.ts — InitCheckoutDto).
//    De plus, l'AcademicYearEnforcementInterceptor juge l'injection de
//    academicYearId « sûre » quand le DTO n'a AUCUNE règle de validation et
//    l'injecte dans le body → double rejet 400. Les décorateurs rétablissent :
//    1) studentIds accepté, 2) injection bloquée (DTO avec règles mais sans
//    academicYearId déclaré).
import { IsArray, IsOptional, IsString } from 'class-validator';

export class SaveSelectionDto {
  /** Identifiants des élèves officiellement présentés (Student.id). */
  @IsArray()
  @IsString({ each: true })
  studentIds!: string[];
}

export class SubmitSelectionDto {
  /** Optionnel : remplace la sélection enregistrée si fournie. */
  @IsOptional()
  @IsArray()
  @IsString({ each: true })
  studentIds?: string[];
}

// ── Définitions des examens nationaux ───────────────────────────────────────

// (type NationalExamType : importé + ré-exporté depuis federis-exam-matching.ts)

interface ExamTypeDef {
  type: NationalExamType;
  label: string;
  fullLabel: string;
  /** Niveau fédéré correspondant (NationalExam.level côté patronat). */
  federisLevel: string;
  order: number;
  /** Description de la classe éligible (pour l'UI). */
  eligibleClass: string;
  /** Le Bac est catégorisé par séries (A1, C, D…). */
  hasSeries: boolean;
}

const EXAM_DEFS: Record<NationalExamType, ExamTypeDef> = {
  CEP: {
    type: 'CEP',
    label: 'CEP',
    fullLabel: 'Certificat d\u2019Études Primaires',
    federisLevel: 'CM2',
    order: 1,
    eligibleClass: 'Élèves de CM2 (fin du cycle primaire)',
    hasSeries: false,
  },
  BEPC: {
    type: 'BEPC',
    label: 'BEPC',
    fullLabel: 'Brevet d\u2019Études du Premier Cycle',
    federisLevel: '3EME',
    order: 2,
    eligibleClass: 'Élèves de 3ème (fin du premier cycle du secondaire)',
    hasSeries: false,
  },
  BAC: {
    type: 'BAC',
    label: 'Baccalauréat',
    fullLabel: 'Baccalauréat — séries A1, C, D…',
    federisLevel: 'TERMINALE',
    order: 3,
    eligibleClass: 'Élèves de Terminale, par série (fin du second cycle)',
    hasSeries: true,
  },
  // ⭐ CAP (2026-09-29) — 4e examen national : filières techniques et
  //    professionnelles. Regroupement PAR CLASSE (le nom de classe porte la
  //    filière : « Terminale CAP Mécanique », « CAP 2 Couture »…).
  CAP: {
    type: 'CAP',
    label: 'CAP',
    fullLabel: 'Certificat d\u2019Aptitude Professionnelle',
    federisLevel: 'CAP',
    order: 4,
    eligibleClass:
      'Élèves de Terminale CAP, par filière professionnelle et technique (mécanique, couture, électricité, menuiserie…)',
    hasSeries: false,
  },
};

/** Statuts d'examen fédéré qui n'acceptent plus de candidats. */
const EXAM_BLOCKED_STATUSES = ['COMPLETED', 'CANCELLED', 'ARCHIVED', 'RESULTS_PUBLISHED'];

/** Rôles de direction autorisés à sélectionner/envoyer les listes (pattern Helm). */
const SCHOOL_DIRECTION_ROLES = [
  'PROMOTEUR',
  'PROMOTER',
  'SCHOOL_OWNER',
  'DIRECTEUR',
  'DIRECTOR',
  'DIRECTRICE',
  'DIRECTEUR_GENERAL',
  'DIRECTEUR_ETABLISSEMENT',
  'DIRECTEUR_ADJOINT',
  'PROVISEUR',
  'ADMIN',
  'SECRETAIRE',
  'SECRETARY',
  'SECRETAIRE_COMPTABLE',
  'SUPER_ADMIN',
];

const SCHOOL_DIRECTION_ROLE_PREFIX =
  /^(PROMOTEUR|DIRECTEUR|DIRECTRICE|SECRETAIRE|SECRETAIRE_COMPTABLE)_(MAT|PRI|SEC|MAT_PRI)/;

@Injectable()
export class FederisSchoolExamsService {
  private readonly logger = new Logger(FederisSchoolExamsService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly notificationService: NotificationService,
    private readonly deliberationService: FederisDeliberationService,
    private readonly gradesService: FederisGradesService,
    private readonly pdfService: FederisPdfService,
    // ⭐ T27 — canaux d'envoi aux parents (pattern distinctions)
    private readonly emailService: EmailService,
    private readonly chatService: ChatService,
    private readonly parentUserProvisioningService: ParentUserProvisioningService,
  ) {}

  // ── Contexte école ────────────────────────────────────────────────────────

  /**
   * Contexte école : tenant SCHOOL actif + appartenance de l'utilisateur.
   * `requireDirection` réserve la sélection/l'envoi à la direction et au
   * secrétariat (décision officielle de l'établissement).
   */
  private async resolveSchoolContext(
    tenantId: string,
    userId: string,
    role?: string,
    requireDirection = false,
  ) {
    const tenant = await this.prisma.tenant.findUnique({
      where: { id: tenantId },
      select: { id: true, name: true, type: true, status: true },
    });
    if (!tenant || tenant.status !== 'active') {
      throw new ForbiddenException('Tenant introuvable ou inactif.');
    }
    if (!isSchoolTenantType(tenant.type)) {
      throw new ForbiddenException(
        'Les examens nationaux sont réservés aux établissements Academia Helm.',
      );
    }

    const user = await this.prisma.user.findUnique({
      where: { id: userId },
      select: { id: true, tenantId: true, role: true, isSuperAdmin: true, status: true },
    });
    if (!user || user.status !== 'active') {
      throw new ForbiddenException('Compte introuvable ou inactif.');
    }

    let belongs = user.tenantId === tenantId || user.isSuperAdmin;
    if (!belongs) {
      const link = await this.prisma.userTenant.findFirst({
        where: { userId, tenantId },
        select: { id: true },
      });
      belongs = !!link;
    }
    if (!belongs) {
      throw new ForbiddenException("Vous n'appartenez pas à cet établissement.");
    }

    if (requireDirection) {
      const effectiveRole = role ?? user.role ?? '';
      if (
        !user.isSuperAdmin &&
        !SCHOOL_DIRECTION_ROLES.includes(effectiveRole) &&
        !SCHOOL_DIRECTION_ROLE_PREFIX.test(effectiveRole)
      ) {
        throw new ForbiddenException(
          "La sélection et l'envoi des candidats aux examens nationaux sont réservés à la direction et au secrétariat de l'établissement.",
        );
      }
    }

    return { tenant, user };
  }

  private async getActiveYear(tenantId: string) {
    return this.prisma.academicYear.findFirst({
      where: { tenantId, isActive: true },
      orderBy: { startDate: 'desc' },
    });
  }

  private assertExamType(examType: string): NationalExamType {
    const t = (examType ?? '').toUpperCase() as NationalExamType;
    if (!(t in EXAM_DEFS)) {
      throw new BadRequestException(
        `Type d'examen inconnu : ${examType} (valeurs attendues : CEP, BEPC, BAC, CAP).`,
      );
    }
    return t;
  }

  /**
   * Classes éligibles au type d'examen pour l'année courante :
   * rapprochement par nom de classe physique, de classe officielle
   * (AcademicClass via officialClassId) ET de niveau académique — le
   * domaine technique (CAP) se détecte aussi via la classe officielle et
   * son niveau (ex. niveau « Technique » / « CAP » du module Pédagogie).
   */
  private async getEligibleClasses(tenantId: string, academicYearId: string, type: NationalExamType) {
    const classes = await this.prisma.class.findMany({
      where: { tenantId, academicYearId },
      include: {
        officialClass: {
          select: {
            id: true,
            name: true,
            series: { select: { name: true } },
            level: { select: { name: true } },
          },
        },
      },
      orderBy: { name: 'asc' },
    });

    return classes.filter((c) =>
      classMatchesExam(
        [c.name, c.officialClass?.name, c.officialClass?.level?.name],
        type,
      ),
    );
  }

  /** Patronats rattachés (JOINED) avec, pour chacun, la campagne fédérée correspondante. */
  private async getJoinedPatronatsWithExam(
    schoolTenantId: string,
    type: NationalExamType,
  ) {
    const links = await this.prisma.patronatSchool.findMany({
      where: { schoolTenantId, status: 'JOINED' },
      include: {
        patronat: { select: { id: true, name: true, tenantId: true, territoryName: true } },
      },
      orderBy: { joinedAt: 'asc' },
    });

    const result: {
      linkId: string;
      patronatId: string | null;
      patronatTenantId: string;
      patronatName: string;
      exam: {
        id: string;
        code: string;
        name: string;
        level: string;
        status: string;
      } | null;
      reason: string | null;
    }[] = [];

    for (const link of links) {
      const patronatTenantId = link.tenantId;
      const patronatName =
        link.patronat?.name ?? 'Patronat';
      let exam: typeof result[number]['exam'] = null;
      let reason: string | null = null;

      const year = await this.getActiveYear(patronatTenantId);
      if (!year) {
        reason = 'Aucune année scolaire active côté patronat.';
      } else {
        const exams = await this.prisma.nationalExam.findMany({
          where: {
            tenantId: patronatTenantId,
            academicYearId: year.id,
          },
          select: { id: true, code: true, name: true, level: true, status: true },
          orderBy: { createdAt: 'desc' },
        });
        exam =
          exams.find(
            (e) =>
              federisLevelMatchesType(e.level, type) &&
              !EXAM_BLOCKED_STATUSES.includes(e.status),
          ) ?? null;
        if (!exam) {
          reason = `Aucune campagne ${EXAM_DEFS[type].label} active pour cette année scolaire.`;
        }
      }

      result.push({
        linkId: link.id,
        patronatId: link.patronatId,
        patronatTenantId,
        patronatName,
        exam,
        reason,
      });
    }

    return result;
  }

  // ── 1. Éligibilité dynamique (onglet + sous-onglets) ─────────────────────

  async getEligibility(tenantId: string, userId: string, role?: string) {
    await this.resolveSchoolContext(tenantId, userId, role);

    const year = await this.getActiveYear(tenantId);
    if (!year) {
      return {
        academicYear: null,
        message:
          'Aucune année scolaire active — activez une année dans Paramètres pour préparer les examens nationaux.',
        patronats: [],
        exams: (Object.values(EXAM_DEFS) as ExamTypeDef[]).map((d) => ({
          ...d,
          available: false,
          classes: [] as string[],
          studentCount: 0,
          submission: null,
        })),
      };
    }

    const submissions = await this.prisma.schoolExamSubmission.findMany({
      where: { tenantId, academicYearId: year.id },
    });
    const submissionByType = new Map(submissions.map((s) => [s.examType, s]));

    const exams = [];
    for (const def of Object.values(EXAM_DEFS) as ExamTypeDef[]) {
      const eligibleClasses = await this.getEligibleClasses(tenantId, year.id, def.type);
      const classIds = eligibleClasses.map((c) => c.id);

      let studentCount = 0;
      if (classIds.length > 0) {
        studentCount = await this.prisma.classStudent.count({
          where: {
            tenantId,
            academicYearId: year.id,
            classId: { in: classIds },
            status: 'ACTIVE',
            student: { isActive: true },
          },
        });
      }

      const submission = submissionByType.get(def.type);
      exams.push({
        ...def,
        available: eligibleClasses.length > 0,
        classes: eligibleClasses.map((c) => c.name),
        studentCount,
        submission: submission
          ? {
              status: submission.status,
              count: Array.isArray(submission.candidateIds)
                ? (submission.candidateIds as string[]).length
                : 0,
              submittedAt: submission.submittedAt,
              patronatIds: submission.patronatIds,
            }
          : null,
      });
    }
    exams.sort((a, b) => a.order - b.order);

    // Patronats rattachés (toutes campagnes confondues) pour l'état général
    const links = await this.prisma.patronatSchool.findMany({
      where: { schoolTenantId: tenantId, status: 'JOINED' },
      include: {
        patronat: { select: { id: true, name: true, territoryName: true } },
      },
    });

    return {
      academicYear: { id: year.id, name: year.name, label: (year as any).label ?? year.name },
      patronats: links.map((l) => ({
        id: l.id,
        name: l.patronat?.name ?? 'Patronat',
        territoryName: l.patronat?.territoryName ?? null,
      })),
      exams,
    };
  }

  // ── 2. Liste des élèves éligibles (par sous-onglet) ───────────────────────

  async getCandidates(
    tenantId: string,
    userId: string,
    role: string | undefined,
    examType: string,
  ) {
    await this.resolveSchoolContext(tenantId, userId, role);
    const type = this.assertExamType(examType);
    const def = EXAM_DEFS[type];

    const year = await this.getActiveYear(tenantId);
    if (!year) {
      throw new BadRequestException(
        'Aucune année scolaire active (NO ACADEMIC YEAR = NO DATA).',
      );
    }

    const eligibleClasses = await this.getEligibleClasses(tenantId, year.id, type);
    if (eligibleClasses.length === 0) {
      return {
        examType: type,
        ...def,
        academicYear: { id: year.id, name: year.name },
        students: [],
        groups: [],
        submission: null,
        patronatCandidates: {},
      };
    }

    const classById = new Map(eligibleClasses.map((c) => [c.id, c]));

    const enrollments = await this.prisma.classStudent.findMany({
      where: {
        tenantId,
        academicYearId: year.id,
        classId: { in: eligibleClasses.map((c) => c.id) },
        status: 'ACTIVE',
        student: { isActive: true },
      },
      include: {
        student: {
          select: {
            id: true,
            firstName: true,
            lastName: true,
            matricule: true,
            studentCode: true,
            dateOfBirth: true,
            gender: true,
            photoUrl: true,
          },
        },
      },
      orderBy: [{ student: { lastName: 'asc' } }, { student: { firstName: 'asc' } }],
    });

    // Déduplication (un élève peut apparaître dans deux classes après transfert)
    const seen = new Set<string>();
    const students = [];
    for (const e of enrollments) {
      if (seen.has(e.studentId)) continue;
      seen.add(e.studentId);
      const klass = classById.get(e.classId);

      // Série : classe officielle (AcademicSeries) en priorité, sinon le nom
      const series = resolveSeriesFromClassNames(
        klass?.name,
        klass?.officialClass?.name,
        klass?.officialClass?.series?.name ?? null,
      );

      students.push({
        id: e.student.id,
        firstName: e.student.firstName,
        lastName: e.student.lastName,
        fullName: `${e.student.firstName} ${e.student.lastName}`,
        matricule: e.student.matricule ?? e.student.studentCode ?? null,
        dateOfBirth: e.student.dateOfBirth,
        gender: e.student.gender,
        photoUrl: e.student.photoUrl,
        className: klass?.name ?? null,
        series,
      });
    }

    // Sélection enregistrée
    const submission = await this.prisma.schoolExamSubmission.findFirst({
      where: { tenantId, academicYearId: year.id, examType: type },
    });
    const selectedIds = new Set(
      submission && Array.isArray(submission.candidateIds)
        ? (submission.candidateIds as string[])
        : [],
    );

    // Candidats déjà transmis aux patronats (par metadata.studentId)
    const targets = await this.getJoinedPatronatsWithExam(tenantId, type);
    const patronatCandidates: Record<string, string> = {};
    for (const t of targets) {
      if (!t.exam) continue;
      const existing = await this.prisma.examCandidate.findMany({
        where: { examId: t.exam.id, schoolTenantId: tenantId },
        select: { id: true, matricule: true, status: true, metadata: true },
      });
      for (const c of existing) {
        const studentId = (c.metadata as any)?.studentId;
        if (studentId) {
          patronatCandidates[studentId] =
            c.status === 'WITHDRAWN' ? 'WITHDRAWN' : 'TRANSMITTED';
        }
      }
    }

    // Groupes (Bac : par série ; CEP/BEPC : par classe)
    const groups: { key: string; label: string; count: number }[] = [];
    if (def.hasSeries) {
      const bySeries = new Map<string, number>();
      for (const s of students) {
        const key = s.series ?? 'NON PRECISEE';
        bySeries.set(key, (bySeries.get(key) ?? 0) + 1);
      }
      for (const [key, count] of [...bySeries.entries()].sort((a, b) => a[0].localeCompare(b[0]))) {
        groups.push({
          key,
          label: key === 'NON PRECISEE' ? 'Série non précisée' : `Série ${key}`,
          count,
        });
      }
    } else {
      const byClass = new Map<string, number>();
      for (const s of students) {
        const key = s.className ?? 'NON ASSIGNEE';
        byClass.set(key, (byClass.get(key) ?? 0) + 1);
      }
      for (const [key, count] of [...byClass.entries()].sort((a, b) => a[0].localeCompare(b[0]))) {
        groups.push({
          key,
          label: key === 'NON ASSIGNEE' ? 'Classe non assignée' : key,
          count,
        });
      }
    }

    return {
      examType: type,
      ...def,
      academicYear: { id: year.id, name: year.name },
      students: students.map((s) => ({
        ...s,
        selected: selectedIds.has(s.id),
        patronatStatus: patronatCandidates[s.id] ?? null,
      })),
      groups,
      submission: submission
        ? {
            status: submission.status,
            count: selectedIds.size,
            submittedAt: submission.submittedAt,
          }
        : null,
      patronatTargets: targets.map((t) => ({
        name: t.patronatName,
        exam: t.exam ? { code: t.exam.code, name: t.exam.name } : null,
        ready: !!t.exam,
        reason: t.reason,
      })),
    };
  }

  // ── 3. Sélection officielle (brouillon persistant) ────────────────────────

  async saveSelection(
    tenantId: string,
    userId: string,
    role: string | undefined,
    examType: string,
    dto: SaveSelectionDto,
  ) {
    await this.resolveSchoolContext(tenantId, userId, role, true);
    const type = this.assertExamType(examType);

    const year = await this.getActiveYear(tenantId);
    if (!year) {
      throw new BadRequestException('Aucune année scolaire active.');
    }

    const ids = [...new Set(dto.studentIds ?? [])];
    if (ids.length === 0) {
      throw new BadRequestException(
        'Sélection vide — décochez puis envoyez, ou utilisez la sélection pour officialiser une liste.',
      );
    }
    if (ids.length > 2000) {
      throw new BadRequestException('Sélection limitée à 2 000 élèves par examen.');
    }

    // Les élèves doivent appartenir à l'école et être actifs
    const valid = await this.prisma.student.count({
      where: { id: { in: ids }, tenantId, isActive: true },
    });
    if (valid !== ids.length) {
      throw new BadRequestException(
        `${ids.length - valid} élève(s) de la sélection sont introuvables ou inactifs dans votre établissement.`,
      );
    }

    const existing = await this.prisma.schoolExamSubmission.findFirst({
      where: { tenantId, academicYearId: year.id, examType: type },
    });

    const data = {
      candidateIds: ids as any,
      status: 'DRAFT',
      metadata: {
        ...((existing?.metadata as any) ?? {}),
        lastSavedAt: new Date().toISOString(),
      },
    };

    const saved = existing
      ? await this.prisma.schoolExamSubmission.update({ where: { id: existing.id }, data })
      : await this.prisma.schoolExamSubmission.create({
          data: {
            tenantId,
            academicYearId: year.id,
            examType: type,
            ...data,
          },
        });

    return {
      examType: type,
      status: saved.status,
      count: ids.length,
      savedAt: saved.updatedAt,
    };
  }

  // ── 4. Envoi officiel au(x) patronat(s) rattaché(s) ───────────────────────

  async submitSelection(
    tenantId: string,
    userId: string,
    role: string | undefined,
    examType: string,
    dto: SubmitSelectionDto,
  ) {
    const { tenant: school, user } = await this.resolveSchoolContext(
      tenantId,
      userId,
      role,
      true,
    );
    const type = this.assertExamType(examType);
    const def = EXAM_DEFS[type];

    const year = await this.getActiveYear(tenantId);
    if (!year) {
      throw new BadRequestException('Aucune année scolaire active.');
    }

    // Sélection : payload explicite sinon sélection enregistrée
    let studentIds: string[];
    if (dto.studentIds?.length) {
      studentIds = [...new Set(dto.studentIds)];
    } else {
      const saved = await this.prisma.schoolExamSubmission.findFirst({
        where: { tenantId, academicYearId: year.id, examType: type },
      });
      studentIds =
        saved && Array.isArray(saved.candidateIds) ? (saved.candidateIds as string[]) : [];
    }
    if (studentIds.length === 0) {
      throw new BadRequestException(
        'Aucun candidat sélectionné — cochez les élèves à présenter avant l\u2019envoi.',
      );
    }

    const students = await this.prisma.student.findMany({
      where: { id: { in: studentIds }, tenantId, isActive: true },
      select: {
        id: true,
        firstName: true,
        lastName: true,
        matricule: true,
        studentCode: true,
        dateOfBirth: true,
        gender: true,
      },
    });
    if (students.length !== studentIds.length) {
      throw new BadRequestException(
        'La sélection contient des élèves introuvables ou inactifs — rechargez la liste.',
      );
    }
    const studentById = new Map(students.map((s) => [s.id, s]));

    // Classes éligibles (pour conserver classe/série dans les métadonnées)
    const eligibleClasses = await this.getEligibleClasses(tenantId, year.id, type);
    const classById = new Map(eligibleClasses.map((c) => [c.id, c]));
    const enrollments = await this.prisma.classStudent.findMany({
      where: {
        tenantId,
        academicYearId: year.id,
        classId: { in: eligibleClasses.map((c) => c.id) },
        status: 'ACTIVE',
        studentId: { in: studentIds },
      },
    });
    const classByStudent = new Map<string, { className: string | null; series: string | null }>();
    for (const e of enrollments) {
      if (!classByStudent.has(e.studentId)) {
        const klass = classById.get(e.classId);
        classByStudent.set(e.studentId, {
          className: klass?.name ?? null,
          // ⭐ Série (Bac) : transmise au patronat pour un traitement PAR SÉRIE
          series: resolveSeriesFromClassNames(
            klass?.name,
            klass?.officialClass?.name,
            klass?.officialClass?.series?.name ?? null,
          ),
        });
      }
    }

    // Cibles : patronats rattachés avec campagne active correspondante
    const targets = await this.getJoinedPatronatsWithExam(tenantId, type);
    if (targets.length === 0) {
      throw new BadRequestException(
        "Aucun patronat rattaché — validez d'abord les demandes de rattachement dans le module Patronats & Examens fédérés.",
      );
    }
    const readyTargets = targets.filter((t) => t.exam);
    if (readyTargets.length === 0) {
      const details = targets
        .map((t) => `${t.patronatName} : ${t.reason ?? 'campagne introuvable'}`)
        .join(' ; ');
      throw new BadRequestException(
        `Aucune campagne ${def.label} active chez vos patronats rattachés. Détails : ${details}`,
      );
    }

    const reports: any[] = [];

    for (const target of readyTargets) {
      const exam = target.exam!;
      const patronatTenantId = target.patronatTenantId;

      // Quota de candidats du plan du patronat (portée : année scolaire du patronat)
      const patronat = await this.prisma.patronat.findFirst({
        where: { tenantId: patronatTenantId },
        select: { subscriptionPlan: true, name: true },
      });
      const plan =
        FEDERIS_PLANS[(patronat?.subscriptionPlan as FederisPlanCode)] ??
        FEDERIS_PLANS.ESSENTIEL;
      const patronatYear = await this.getActiveYear(patronatTenantId);
      const yearCount = patronatYear
        ? await this.prisma.examCandidate.count({
            where: { tenantId: patronatTenantId, academicYearId: patronatYear.id },
          })
        : await this.prisma.examCandidate.count({ where: { tenantId: patronatTenantId } });

      // Candidats existants de cette école pour cet examen (par metadata.studentId)
      // ⭐ 2026-09-30 — ANTI-DOUBLONS : on charge TOUS les candidats de
      //    l'examen (et pas seulement ceux de cette école). En plus du
      //    rapprochement par studentId, le rapprochement par IDENTITÉ
      //    (prénom + nom + date de naissance) évite de créer une SECONDE
      //    ligne pour un élève déjà importé par le patronat (Excel) ou
      //    ajouté manuellement — un doublon se retrouvait affecté à DEUX
      //    centres lors de la génération des numéros de table.
      const existing = await this.prisma.examCandidate.findMany({
        where: { examId: exam.id },
        select: {
          id: true,
          matricule: true,
          status: true,
          metadata: true,
          schoolTenantId: true,
          firstName: true,
          lastName: true,
          dateOfBirth: true,
        },
      });
      const existingByStudent = new Map<string, (typeof existing)[number]>();
      for (const c of existing) {
        const sid = (c.metadata as any)?.studentId;
        if (sid && c.schoolTenantId === tenantId) existingByStudent.set(sid, c);
      }
      const existingByIdentity = new Map<string, (typeof existing)[number]>();
      for (const c of existing) {
        const key = candidateIdentityKey(c.firstName, c.lastName, c.dateOfBirth);
        if (!existingByIdentity.has(key)) existingByIdentity.set(key, c);
      }

      const selectedSet = new Set(studentIds);
      let created = 0;
      let updated = 0;
      let withdrawn = 0;
      const createdIds: string[] = [];

      // Transaction : upsert des candidats + retraits + total
      await this.prisma.$transaction(async (tx) => {
        for (const sid of studentIds) {
          const s = studentById.get(sid);
          if (!s) continue;
          const info = classByStudent.get(sid) ?? { className: null, series: null };
          const klass = info.className;
          const series = info.series;
          const already = existingByStudent.get(sid);

          if (already) {
            // Mise à jour (réactivation si retiré auparavant)
            await tx.examCandidate.update({
              where: { id: already.id },
              data: {
                firstName: s.firstName,
                lastName: s.lastName,
                dateOfBirth: s.dateOfBirth,
                gender: s.gender,
                status: 'REGISTERED',
                metadata: {
                  ...((already.metadata as any) ?? {}),
                  studentId: sid,
                  schoolClass: klass,
                  // ⭐ Série (Bac) — l'envoi est traité PAR SÉRIE côté patronat
                  ...(series ? { series } : {}),
                  submissionUpdatedAt: new Date().toISOString(),
                },
              },
            });
            updated++;
          } else {
            // ⭐ 2026-09-30 — Rapprochement par IDENTITÉ avant création : un
            //    candidat identique (prénom + nom + date de naissance) existe
            //    déjà sur l'examen (import patronat Excel, ajout manuel,
            //    envoi d'une autre voie) → on MET À JOUR cette ligne et on
            //    la rattache à l'élève au lieu d'en créer une nouvelle.
            const sameIdentity = existingByIdentity.get(
              candidateIdentityKey(s.firstName, s.lastName, s.dateOfBirth),
            );
            if (
              sameIdentity &&
              (!sameIdentity.schoolTenantId || sameIdentity.schoolTenantId === tenantId)
            ) {
              await tx.examCandidate.update({
                where: { id: sameIdentity.id },
                data: {
                  firstName: s.firstName,
                  lastName: s.lastName,
                  dateOfBirth: s.dateOfBirth,
                  gender: s.gender,
                  schoolTenantId: tenantId,
                  patronatSchoolId: target.linkId,
                  status: 'REGISTERED',
                  metadata: {
                    ...((sameIdentity.metadata as any) ?? {}),
                    studentId: sid,
                    studentMatricule: s.matricule ?? s.studentCode ?? null,
                    schoolClass: klass,
                    // ⭐ Série (Bac) — l'envoi est traité PAR SÉRIE côté patronat
                    ...(series ? { series } : {}),
                    schoolName: school.name,
                    submissionUpdatedAt: new Date().toISOString(),
                  },
                },
              });
              updated++;
              continue;
            }
            if (yearCount + created + 1 > plan.maxCandidates) {
              throw new BadRequestException(
                `Quota de candidats de l'offre ${plan.name} du patronat ${target.patronatName} dépassé (${plan.maxCandidates} max). Le patronat doit passer à l'offre Institution.`,
              );
            }
            const matricule = await this.nextMatricule(exam.code, patronatTenantId, tx);
            const c = await tx.examCandidate.create({
              data: {
                tenantId: patronatTenantId,
                // La campagne n'existe que si l'année scolaire du patronat est
                // active — patronatYear est donc toujours défini ici.
                academicYearId: patronatYear!.id,
                examId: exam.id,
                patronatSchoolId: target.linkId,
                schoolTenantId: tenantId,
                firstName: s.firstName,
                lastName: s.lastName,
                dateOfBirth: s.dateOfBirth,
                gender: s.gender,
                matricule,
                registrationNumber: matricule,
                status: 'REGISTERED',
                createdBy: userId,
                metadata: {
                  source: 'SCHOOL_SUBMISSION',
                  studentId: sid,
                  studentMatricule: s.matricule ?? s.studentCode ?? null,
                  schoolClass: klass,
                  // ⭐ Série (Bac) — l'envoi est traité PAR SÉRIE côté patronat
                  ...(series ? { series } : {}),
                  schoolName: school.name,
                  submittedAt: new Date().toISOString(),
                },
              },
            });
            created++;
            createdIds.push(c.id);
          }
        }

        // Retraits : candidats transmis auparavant mais décochés depuis
        for (const [sid, already] of existingByStudent) {
          if (!selectedSet.has(sid) && already.status !== 'WITHDRAWN') {
            await tx.examCandidate.update({
              where: { id: already.id },
              data: {
                status: 'WITHDRAWN',
                metadata: {
                  ...((already.metadata as any) ?? {}),
                  withdrawnAt: new Date().toISOString(),
                  withdrawnBySchool: true,
                },
              },
            });
            withdrawn++;
          }
        }

        // Total à jour (candidats non retirés)
        const activeCount = await tx.examCandidate.count({
          where: { examId: exam.id, status: { not: 'WITHDRAWN' } },
        });
        await tx.nationalExam.update({
          where: { id: exam.id },
          data: { totalCandidates: activeCount },
        });
      });

      // Audit côté patronat
      await this.prisma.auditLog
        .create({
          data: {
            tenantId: patronatTenantId,
            userId,
            action: 'FEDERIS_SCHOOL_SUBMISSION',
            resource: 'NationalExam',
            resourceId: exam.id,
            tableName: 'exam_candidates',
            recordId: exam.id,
            newData: {
              schoolTenantId: tenantId,
              schoolName: school.name,
              examType: type,
              created,
              updated,
              withdrawn,
              total: studentIds.length,
            },
          },
        })
        .catch(() => undefined);

      // ⭐ Notification temps réel de l'équipe du patronat (fire-and-forget)
      await this.notifyPatronatTeam(
        patronatTenantId,
        target.patronatName,
        school.name,
        def.label,
        exam,
        studentIds.length,
      ).catch((err) => this.logger.warn(`Notification patronat échouée : ${err.message}`));

      reports.push({
        patronat: target.patronatName,
        exam: { id: exam.id, code: exam.code, name: exam.name },
        created,
        updated,
        withdrawn,
        total: studentIds.length,
      });
    }

    // Enregistrement de la soumission (SUBMITTED)
    const existingSubmission = await this.prisma.schoolExamSubmission.findFirst({
      where: { tenantId, academicYearId: year.id, examType: type },
    });
    const now = new Date();

    // ⭐ Répartition par série (Baccalauréat) — l'envoi est PAR SÉRIE, jamais
    //    un mélange : chaque série compte ses candidats transmis.
    const seriesBreakdown = def.hasSeries
      ? Object.entries(
          studentIds.reduce<Record<string, number>>((acc, sid) => {
            const series = classByStudent.get(sid)?.series ?? 'NON PRECISEE';
            acc[series] = (acc[series] ?? 0) + 1;
            return acc;
          }, {}),
        )
          .sort((a, b) => a[0].localeCompare(b[0]))
          .map(([series, count]) => ({ series, count }))
      : [];

    const submissionData = {
      candidateIds: studentIds as any,
      status: 'SUBMITTED',
      patronatIds: readyTargets.map((t) => t.patronatTenantId) as any,
      submittedAt: now,
      submittedBy: user.id,
      metadata: {
        ...((existingSubmission?.metadata as any) ?? {}),
        reports,
        ...(seriesBreakdown.length > 0 ? { seriesBreakdown } : {}),
        lastSubmissionAt: now.toISOString(),
      },
    };
    if (existingSubmission) {
      await this.prisma.schoolExamSubmission.update({
        where: { id: existingSubmission.id },
        data: submissionData,
      });
    } else {
      await this.prisma.schoolExamSubmission.create({
        data: { tenantId, academicYearId: year.id, examType: type, ...submissionData },
      });
    }

    // Audit côté école
    await this.prisma.auditLog
      .create({
        data: {
          tenantId,
          userId,
          action: 'SCHOOL_NATIONAL_EXAM_SUBMITTED',
          resource: 'SchoolExamSubmission',
          resourceId: `${tenantId}:${year.id}:${type}`,
          tableName: 'school_exam_submissions',
          recordId: type,
          newData: {
            examType: type,
            candidates: studentIds.length,
            patronats: readyTargets.map((t) => t.patronatName),
          },
        },
      })
      .catch(() => undefined);

    return {
      examType: type,
      label: def.label,
      submittedAt: now.toISOString(),
      candidates: studentIds.length,
      // ⭐ Répartition par série (Bac) — l'école voit exactement ce qui est
      //    transmis au patronat, série par série (jamais un mélange).
      seriesBreakdown,
      reports,
      skipped: targets
        .filter((t) => !t.exam)
        .map((t) => ({ patronat: t.patronatName, reason: t.reason })),
    };
  }

  // ═══════════════════════════════════════════════════════════════════════
  // 5. DÉLIBÉRATION ET RELEVÉS DE NOTES (réception — 2026-09-30)
  //    Le patronat publie les résultats puis distribue les relevés : chaque
  //    école retrouve ici les décisions de SES candidats et leurs relevés.
  // ═══════════════════════════════════════════════════════════════════════

  /**
   * Résultats de délibération + relevés distribués pour un type d'examen :
   * par campagne des patronats rattachés, la liste des admissibles et des
   * ajournés de l'école (matricule, nom, moyenne, décision du jury) et
   * l'état de distribution des relevés de notes.
   *
   * Confidentialité : une campagne n'apparaît que si ses résultats sont
   * publiés OU si au moins un relevé a été distribué aux écoles.
   */
  async getDeliberationResults(
    tenantId: string,
    userId: string,
    role: string | undefined,
    examType: string,
  ) {
    await this.resolveSchoolContext(tenantId, userId, role);
    const type = this.assertExamType(examType);
    const def = EXAM_DEFS[type];

    // Patronats rattachés (JOINED)
    const links = await this.prisma.patronatSchool.findMany({
      where: { schoolTenantId: tenantId, status: 'JOINED' },
      select: {
        tenantId: true,
        patronat: { select: { name: true } },
      },
    });
    const patronatTenantIds = links.map((l) => l.tenantId);
    if (patronatTenantIds.length === 0) {
      return {
        examType: type,
        label: def.label,
        fullLabel: def.fullLabel,
        message:
          'Aucun patronat rattaché — validez les demandes de rattachement dans le module « Patronats & Examens fédérés ».',
        exams: [],
      };
    }

    // Candidats de CETTE école pour les campagnes du type (patronats rattachés)
    const candidates: Array<{ id: string; examId: string; status: string }> =
      await this.prisma.examCandidate.findMany({
        where: {
          schoolTenantId: tenantId,
          exam: { tenantId: { in: patronatTenantIds }, examType: type },
        },
        select: { id: true, examId: true, status: true },
      });
    const examIds = [...new Set(candidates.map((c) => c.examId))];
    if (examIds.length === 0) {
      return {
        examType: type,
        label: def.label,
        fullLabel: def.fullLabel,
        message:
          'Aucun candidat transmis pour ce type d\u2019examen — les résultats apparaîtront ici dès que le patronat délibère.',
        exams: [],
      };
    }

    const exams = [];
    for (const examId of examIds) {
      const examRow = await this.prisma.nationalExam.findUnique({
        where: { id: examId },
        select: {
          id: true,
          code: true,
          name: true,
          examType: true,
          level: true,
          status: true,
          tenantId: true,
        },
      });
      if (!examRow) continue;

      // Confidentialité : campagnes publiées ou relevés déjà distribués
      const dispatchCount = await this.prisma.examDocument.count({
        where: { examId, documentType: 'RELEVE_NOTES', status: 'PUBLISHED' },
      });
      if (examRow.status !== 'RESULTS_PUBLISHED' && dispatchCount === 0) continue;

      const board = await this.deliberationService.buildDeliberationBoard(
        examRow.tenantId,
        examId,
      );
      const schoolCandidateIds = new Set(
        candidates.filter((c) => c.examId === examId).map((c) => c.id),
      );
      const admissibles = board.admissibles.filter((r) => schoolCandidateIds.has(r.candidateId));
      const ajournes = board.ajournes.filter((r) => schoolCandidateIds.has(r.candidateId));
      const releves = [...admissibles, ...ajournes].filter((r) => r.releveDispatched);
      const patronatLink = links.find((l) => l.tenantId === examRow.tenantId);

      exams.push({
        exam: {
          id: examRow.id,
          code: examRow.code,
          name: examRow.name,
          examType: examRow.examType,
          level: examRow.level,
          status: examRow.status,
          isPrimary: board.exam.isPrimary,
        },
        patronatName: patronatLink?.patronat?.name ?? 'Patronat',
        academicYearLabel: board.academicYearLabel,
        deliberation: board.deliberation
          ? {
              juryName: board.deliberation.juryName,
              status: board.deliberation.status,
              deliberatedAt: board.deliberation.deliberatedAt,
              publication: board.deliberation.publication,
            }
          : null,
        rules: board.rules,
        stats: {
          total: admissibles.length + ajournes.length,
          admissibles: admissibles.length,
          // ⭐ T27 (2026-10-01) — FIX carte statistique « 0 ajourné » : la carte
          //    doit refléter le TABLEAU affiché (liste des ajournés = tout ce
          //    qui n'est pas ADMIS : AJOURNE + EN_ATTENTE + cas jury), pas le
          //    seul sous-ensemble decision === 'AJOURNE' (un candidat « cas
          //    limite » figurait dans le tableau mais pas dans la carte).
          ajournes: ajournes.length,
          releves: releves.length,
        },
        dispatchedAt: board.dispatch.lastDispatchAt,
        relevesDispatched: releves.length,
        admissibles,
        ajournes,
      });
    }

    return {
      examType: type,
      label: def.label,
      fullLabel: def.fullLabel,
      hasSeries: def.hasSeries,
      exams,
    };
  }

  /**
   * ⭐ T27 (2026-10-01) — Résolution du board d'une campagne FILTRÉ aux candidats
   * de CETTE école, avec uniquement les relevés DÉJÀ DISTRIBUÉS (garde-fou
   * identique au PDF individuel : generateRelevePdfForSchool → getReleveForSchool).
   * Partagé par le téléchargement en bloc (ZIP) et l'envoi aux parents.
   */
  private async resolveSchoolReleveRows(
    tenantId: string,
    examId: string,
    scope: 'admissibles' | 'ajournes' | 'all',
  ) {
    const examRow = await this.prisma.nationalExam.findUnique({
      where: { id: examId },
      select: { id: true, code: true, name: true, examType: true, tenantId: true, status: true },
    });
    if (!examRow) throw new NotFoundException('Examen introuvable.');

    const candidates = await this.prisma.examCandidate.findMany({
      where: { examId, schoolTenantId: tenantId },
      select: { id: true, matricule: true, firstName: true, lastName: true, metadata: true },
    });
    const schoolCandidateIds = new Set(candidates.map((c) => c.id));
    if (schoolCandidateIds.size === 0) {
      throw new BadRequestException(
        'Aucun candidat de votre établissement pour cette campagne.',
      );
    }

    const board = await this.deliberationService.buildDeliberationBoard(
      examRow.tenantId,
      examId,
    );
    const inSchool = (rows: any[]) => rows.filter((r) => schoolCandidateIds.has(r.candidateId));
    const admissibles = inSchool(board.admissibles ?? []).filter((r) => r.releveDispatched);
    const ajournes = inSchool(board.ajournes ?? []).filter((r) => r.releveDispatched);

    const rows =
      scope === 'admissibles' ? admissibles : scope === 'ajournes' ? ajournes : [...admissibles, ...ajournes];
    if (rows.length === 0) {
      throw new BadRequestException(
        scope === 'admissibles'
          ? "Aucun relevé d'admissible n'a encore été distribué à votre établissement pour cette campagne."
          : scope === 'ajournes'
            ? "Aucun relevé d'ajourné n'a encore été distribué à votre établissement pour cette campagne."
            : "Aucun relevé n'a encore été distribué à votre établissement pour cette campagne.",
      );
    }

    return {
      exam: examRow,
      rows,
      byId: new Map(candidates.map((c) => [c.id, c])),
    };
  }

  /**
   * ⭐ T27 — Téléchargement EN BLOC des relevés de notes : une archive ZIP
   * contenant un PDF officiel par candidat. Scope « admissibles » ou
   * « ajournes » (boutons distincts côté école). Lecture : tout membre de
   * l'établissement (même garde que le PDF individuel).
   */
  async getSchoolRelevesBulkZip(
    tenantId: string,
    userId: string,
    role: string | undefined,
    examType: string,
    examId: string,
    scope: 'admissibles' | 'ajournes',
  ): Promise<{ buffer: Buffer; filename: string }> {
    await this.resolveSchoolContext(tenantId, userId, role);
    this.assertExamType(examType);
    if (scope !== 'admissibles' && scope !== 'ajournes') {
      throw new BadRequestException("Scope invalide (attendu : admissibles | ajournes).");
    }

    const { exam, rows } = await this.resolveSchoolReleveRows(tenantId, examId, scope);

    const entries: Array<{ name: string; data: Buffer }> = [];
    const failures: Array<{ matricule: string; error: string }> = [];
    for (const row of rows) {
      try {
        const { buffer } = await this.pdfService.generateRelevePdfForSchool(
          tenantId,
          userId,
          examId,
          row.candidateId,
        );
        entries.push({
          name: safeReleveFileName(row.matricule, `${row.fullName}`),
          data: buffer,
        });
      } catch (err: any) {
        failures.push({ matricule: row.matricule, error: err?.message ?? 'erreur inconnue' });
      }
    }

    if (entries.length === 0) {
      throw new BadRequestException(
        `Aucun relevé n'a pu être généré (${failures.length} échec(s)). ${failures[0]?.error ?? ''}`.trim(),
      );
    }

    const buffer = createZipArchive(entries);
    const scopeLabel = scope === 'admissibles' ? 'admissibles' : 'ajournes';
    return {
      buffer,
      filename: `Releves_${exam.code}_${scopeLabel}_${entries.length}_candidats.zip`,
    };
  }

  /**
   * ⭐ T27 — Envoi des relevés de notes AUX PARENTS (email + Helm Connect +
   * cloche de notification) — exactement le pattern des bulletins/distinctions :
   *   1. Email avec le PDF officiel en pièce jointe ;
   *   2. Message Helm Connect avec le PDF en pièce jointe (création du compte
   *      parent si nécessaire via ParentUserProvisioningService) ;
   *   3. Notification cloche (in-app) pointant vers l'espace parents.
   * Réservé à la direction / secrétariat (décision officielle de l'école).
   */
  async sendRelevesToParents(
    tenantId: string,
    userId: string,
    role: string | undefined,
    examType: string,
    examId: string,
    scope: 'admissibles' | 'ajournes' | 'all',
  ) {
    await this.resolveSchoolContext(tenantId, userId, role, true);
    this.assertExamType(examType);

    const { exam, rows, byId } = await this.resolveSchoolReleveRows(tenantId, examId, scope);

    // Branding école pour l'email (rendu renderEmail — pattern distinctions)
    const branding = await this.getSchoolBranding(tenantId);

    const details: Array<{
      matricule: string;
      fullName: string;
      studentLinked: boolean;
      parentName: string | null;
      parentEmail: string | null;
      email: 'sent' | 'skipped' | 'failed';
      helmConnect: 'sent' | 'skipped' | 'failed';
      bell: 'sent' | 'skipped' | 'failed';
      note?: string;
    }> = [];
    let ok = 0;

    for (const row of rows) {
      const candidate = byId.get(row.candidateId);
      const studentId: string | null = (candidate?.metadata as any)?.studentId ?? null;
      const entry: (typeof details)[number] = {
        matricule: row.matricule,
        fullName: row.fullName,
        studentLinked: !!studentId,
        parentName: null,
        parentEmail: null,
        email: 'skipped',
        helmConnect: 'skipped',
        bell: 'skipped',
        note: studentId ? undefined : 'candidat sans rattachage élève (transmission antérieure à la T23)',
      };

      let pdfBuffer: Buffer | null = null;
      try {
        pdfBuffer = (
          await this.pdfService.generateRelevePdfForSchool(tenantId, userId, examId, row.candidateId)
        ).buffer;
      } catch (err: any) {
        entry.note = `PDF indisponible : ${err?.message ?? 'erreur'}`;
        details.push(entry);
        continue;
      }

      if (!studentId) {
        details.push(entry);
        continue;
      }

      // ── Contacts du tuteur principal (pattern distinctions) ──
      const guardians = await this.prisma.studentGuardian
        .findMany({
          where: { studentId, tenantId },
          include: { guardian: true },
        })
        .catch(() => [] as any[]);
      const primary = guardians.find((g: any) => g.isPrimary) ?? guardians[0];
      if (primary?.guardian) {
        entry.parentName =
          `${primary.guardian.firstName || ''} ${primary.guardian.lastName || ''}`.trim() ||
          'Parent';
        entry.parentEmail = primary.guardian.email || null;
      }

      // ── 1. EMAIL avec pièce jointe ──
      if (entry.parentEmail) {
        try {
          const subject = `Relevé de notes ${exam.code} — ${row.fullName}`;
          const decisionLine =
            row.decision === 'ADMIS'
              ? 'Votre enfant est déclaré(e) <b>admis(e)</b> par le jury.'
              : row.decisionLabel
                ? `Décision du jury : <b>${escHtml(row.decisionLabel)}</b>.`
                : '';
          const bodyContent = `
            <div style="padding:24px 0;">
              <h2 style="color:#0A2A5E;font-size:22px;margin-bottom:16px;">Relevé de notes — ${escHtml(exam.name)}</h2>
              <p>Bonjour Monsieur/Madame,</p>
              <p>Nous mettons à votre disposition le relevé de notes officiel de
              <strong>${escHtml(row.fullName)}</strong> (matricule ${escHtml(row.matricule)})
              pour l'examen <strong>${escHtml(exam.name)}</strong> (${escHtml(exam.code)}).</p>
              ${decisionLine ? `<p>${decisionLine}</p>` : ''}
              <p>Le relevé officiel est joint à cet email. Vous le retrouverez également
              dans votre espace parents et dans votre conversation Helm Connect.</p>
              <p style="margin-top:24px;color:#64748b;font-size:14px;">Cordialement,<br/>La Direction — ${escHtml(branding.schoolName)}</p>
            </div>
          `;
          const html = renderEmail(
            { schoolName: branding.schoolName, logoUrl: branding.logoUrl } as any,
            bodyContent,
            'Examens nationaux',
          );
          await this.emailService.sendCategorized({
            tenantId,
            category: 'PEDAGOGIE',
            subCategory: 'NATIONAL_EXAM_RELEVE',
            module: 'exams',
            to: entry.parentEmail,
            toName: entry.parentName ?? 'Parent',
            recipientType: 'PARENT',
            subject,
            html,
            text: `Relevé de notes ${exam.code} — ${row.fullName} : le relevé officiel est joint à cet email.`,
            fromName: branding.schoolName || 'Academia Helm',
            triggeredBy: 'STAFF',
            relatedEntityType: 'NationalExam',
            relatedEntityId: examId,
            attachments: [
              {
                filename: safeReleveFileName(row.matricule, row.fullName),
                content: pdfBuffer,
                contentType: 'application/pdf',
              },
            ],
          } as any);
          entry.email = 'sent';
        } catch (err: any) {
          entry.email = 'failed';
          entry.note = `email : ${err?.message ?? 'erreur'}`;
        }
      }

      // ── 2. HELM CONNECT (chat + PDF en pièce jointe) + 3. CLOCHE ──
      try {
        const provisioning = await this.parentUserProvisioningService
          .ensureUserForPrimaryGuardianOfStudent(tenantId, studentId);
        if (provisioning?.userId) {
          const conversation = await this.chatService.createOrGetDirectConversation(
            tenantId,
            userId,
            provisioning.userId,
          );
          const caption = [
            `<b>Relevé de notes — ${escHtml(exam.name)}</b>`,
            ``,
            `Bonjour Monsieur/Madame,`,
            `Voici le relevé de notes officiel de ${escHtml(row.fullName)}`,
            `pour l'examen ${escHtml(exam.code)} (${escHtml(exam.name)}).`,
            row.decisionLabel ? `Décision du jury : ${escHtml(row.decisionLabel)}.` : '',
            ``,
            `Cordialement,`,
            `La Direction — ${escHtml(branding.schoolName)}`,
          ]
            .filter((l) => l !== '')
            .join('\n');
          const fileName = safeReleveFileName(row.matricule, row.fullName);
          const fakeFile = {
            buffer: pdfBuffer,
            originalname: fileName,
            mimetype: 'application/pdf',
            size: pdfBuffer.length,
            fieldname: 'file',
            encoding: '7bit',
            destination: '',
            filename: fileName,
            path: '',
          } as unknown as Express.Multer.File;
          await this.chatService.sendAttachmentMessage(
            tenantId,
            userId,
            conversation.id,
            { type: 'DOCUMENT', file: fakeFile, content: caption },
          );
          entry.helmConnect = 'sent';

          await this.notificationService
            .create({
              tenantId,
              recipientId: provisioning.userId,
              type: 'NATIONAL_EXAM_RELEVE',
              title: `Relevé de notes — ${row.fullName}`,
              body: `Le relevé de notes officiel de ${row.fullName} pour l'examen ${exam.name} (${exam.code}) est disponible dans votre espace parents.`,
              priority: 'HIGH',
              data: {
                // ⭐ 2026-12-14 — deep-link onglet « Examens nationaux »
                //    (la page web lit ?tab= pour présélectionner l'onglet).
                url: '/app/parent/results?tab=examens',
                examId,
                candidateId: row.candidateId,
                studentId,
              },
              relatedEntityType: 'NationalExam',
              relatedEntityId: examId,
            })
            .catch(() => undefined);
          entry.bell = 'sent';
        }
      } catch (err: any) {
        if (entry.helmConnect !== 'sent') entry.helmConnect = 'failed';
        if (entry.bell !== 'sent') entry.bell = 'failed';
      }

      if (entry.email === 'sent' || entry.helmConnect === 'sent') ok++;
      details.push(entry);
    }

    // Audit côté école
    await this.prisma.auditLog
      .create({
        data: {
          tenantId,
          userId,
          action: 'SCHOOL_NATIONAL_EXAM_RELEVES_SENT_TO_PARENTS',
          resource: 'ExamCandidate',
          resourceId: `${tenantId}:${examId}`,
          tableName: 'exam_candidates',
          recordId: exam.code,
          newData: {
            examCode: exam.code,
            scope,
            candidates: rows.length,
            delivered: ok,
          },
        },
      })
      .catch(() => undefined);

    return {
      success: true,
      scope,
      exam: { id: exam.id, code: exam.code, name: exam.name },
      total: rows.length,
      delivered: ok,
      emailSent: details.filter((d) => d.email === 'sent').length,
      helmConnectSent: details.filter((d) => d.helmConnect === 'sent').length,
      bellSent: details.filter((d) => d.bell === 'sent').length,
      withoutStudentLink: details.filter((d) => !d.studentLinked).length,
      withoutParentEmail: details.filter((d) => d.studentLinked && !d.parentEmail).length,
      details,
      message: `${ok}/${rows.length} relevé(s) délivré(s) aux parents (email et/ou Helm Connect).`,
    };
  }

  /** Branding de l'école pour les emails aux parents (pattern distinctions). */
  private async getSchoolBranding(tenantId: string) {
    try {
      const profile = await this.prisma.tenantIdentityProfile.findFirst({
        where: { tenantId, isActive: true },
        select: { schoolName: true, logoUrl: true },
      });
      return {
        schoolName: profile?.schoolName || 'Établissement',
        logoUrl: profile?.logoUrl || undefined,
      };
    } catch {
      return { schoolName: 'Établissement' };
    }
  }

  /**
   * Relevé de notes d'un candidat (données structurées pour la visualisation
   * dans l'interface) — réservé à l'école qui a présenté le candidat et
   * uniquement si le relevé lui a été distribué.
   */
  async getSchoolReleve(
    tenantId: string,
    userId: string,
    role: string | undefined,
    examType: string,
    examId: string,
    candidateId: string,
  ) {
    await this.resolveSchoolContext(tenantId, userId, role);
    this.assertExamType(examType);
    return this.gradesService.getReleveForSchool(tenantId, userId, examId, candidateId);
  }

  /**
   * PDF du relevé de notes d'un candidat (généré par le backend, rendu
   * identique au document officiel du patronat) — mêmes garde-fous école.
   */
  async getSchoolRelevePdf(
    tenantId: string,
    userId: string,
    role: string | undefined,
    examType: string,
    examId: string,
    candidateId: string,
  ): Promise<{ buffer: Buffer; filename: string }> {
    await this.resolveSchoolContext(tenantId, userId, role);
    this.assertExamType(examType);
    return this.pdfService.generateRelevePdfForSchool(
      tenantId,
      userId,
      examId,
      candidateId,
    );
  }

  /** Matricule candidat séquentiel (pattern federis-exams.service). */
  private async nextMatricule(
    examCode: string,
    patronatTenantId: string,
    tx?: any,
  ): Promise<string> {
    const client = tx ?? this.prisma;
    const count = await client.examCandidate.count({ where: { tenantId: patronatTenantId } });
    const yr = new Date().getFullYear();
    let seq = count + 1;
    for (let i = 0; i < 50; i++) {
      const candidate = `${examCode}-${yr}-${String(seq).padStart(5, '0')}`;
      const exists = await client.examCandidate.findUnique({ where: { matricule: candidate } });
      if (!exists) return candidate;
      seq++;
    }
    return `${examCode}-${yr}-${Date.now()}`;
  }

  /** Notification in-app de l'équipe du patronat (membres actifs). */
  private async notifyPatronatTeam(
    patronatTenantId: string,
    patronatName: string,
    schoolName: string,
    examLabel: string,
    exam: { id: string; code: string; name: string },
    count: number,
  ) {
    const members = await this.prisma.patronatUser.findMany({
      where: { tenantId: patronatTenantId, isActive: true },
      select: { userId: true },
      take: 50,
    });
    if (members.length === 0) return;

    for (const m of members) {
      await this.notificationService
        .create({
          tenantId: patronatTenantId,
          recipientId: m.userId,
          type: 'FEDERIS_SCHOOL_SUBMISSION',
          title: `Nouveaux candidats ${examLabel} — ${schoolName}`,
          body: `${schoolName} vient d'envoyer sa liste officielle de ${count} candidat(s) pour l'examen ${exam.name} (${exam.code}). Les candidats sont disponibles dans le module Candidats.`,
          priority: 'HIGH',
          data: {
            url: '/federis/candidates',
            examId: exam.id,
            examCode: exam.code,
            // ⭐ 2026-12-14 — la clé reflète le contenu (avant : nom de
            //    l'école rangé sous « schoolTenantId », trompeur).
            schoolName,
            count,
          },
          relatedEntityType: 'NationalExam',
          relatedEntityId: exam.id,
        })
        .catch((e) => this.logger.warn(`Notif membre patronat échouée : ${e.message}`));
    }
    this.logger.log(
      `Soumission ${examLabel} de ${schoolName} : ${members.length} membre(s) du patronat ${patronatName} notifié(s).`,
    );
  }
}
