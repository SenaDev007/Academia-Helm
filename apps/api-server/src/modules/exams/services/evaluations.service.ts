/**
 * ============================================================================
 * EVALUATIONS SERVICE - MODULE 3
 * ============================================================================
 *
 * Gestion du cycle de vie des évaluations (devoirs, compositions, examens
 * blancs, épreuves pratiques, oraux, évaluations mensuelles/certificatives).
 *
 * Cycle de vie :
 *   DRAFT → PLANNED → OPEN_FOR_GRADING → SUBMITTED → VALIDATED → LOCKED
 *                                                ↘ CANCELLED (depuis n'importe quel état)
 *
 * Endpoints supportés :
 *   - findAll (GET /evaluations)
 *   - findOne (GET /evaluations/:id)
 *   - create (POST /evaluations) → status=PLANNED
 *   - update (PATCH /evaluations/:id) — bloqué si VALIDATED/LOCKED/CANCELLED
 *   - remove (DELETE /evaluations/:id) — hard delete PROPRE (notes + lots +
 *     déblocages + évaluation), sauf LOCKED protégée
 *   - open (POST /evaluations/:id/open) — PLANNED → OPEN_FOR_GRADING
 *   - submitForValidation (PATCH /evaluations/:id/submit)
 *   - validate (PATCH /evaluations/:id/validate)
 *   - cancel (POST /evaluations/:id/cancel) — any → CANCELLED
 * ============================================================================
 */

import { Injectable, NotFoundException, BadRequestException } from '@nestjs/common';
import { PrismaService } from '../../../database/prisma.service';
import { NotificationService } from '../../../notifications/notification.service';
import { AcademicAuditService } from './academic-audit.service';

@Injectable()
export class EvaluationsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly notificationService: NotificationService,
    private readonly academicAuditService: AcademicAuditService,
  ) {}

  /**
   * ⭐ V1 audit — trace d'audit académique fire-and-forget : alimente
   *    academic_audit_logs (onglet Audit du module Examens, vide depuis
   *    la création car logAction n'était appelé nulle part).
   *    Ne doit JAMAIS bloquer l'opération métier.
   */
  private traceAudit(
    tenantId: string,
    academicYearId: string | null | undefined,
    action: string,
    evaluationId: string,
    oldValue: any,
    newValue: any,
    performedById?: string,
  ) {
    this.academicAuditService
      .logAction(tenantId, {
        academicYearId: academicYearId ?? undefined,
        entityType: 'EVALUATION',
        entityId: evaluationId,
        action,
        oldValue: oldValue ?? undefined,
        newValue: newValue ?? undefined,
        performedById: performedById ?? undefined,
      })
      .catch((e: any) => {
        // silencieux — l'audit ne doit pas casser le flux métier
        console.warn(`[AcademicAudit] échec log ${action} eval=${evaluationId}: ${e?.message}`);
      });
  }

  /**
   * ⭐ V10e — Résolution d'un type d'évaluation PAR NIVEAU.
   *
   * Le frontend envoie souvent le CODE (ex. "EM1") car les types viennent de
   * school_academic_settings.config.assessmentTypes (sans UUID). Or un même
   * code existe pour PLUSIEURS niveaux (EM1 Maternelle, EM1 Primaire…).
   * L'ancienne résolution findFirst({ code }) renvoyait un type d'un AUTRE
   * niveau → les bulletins (qui listent les types filtrés par schoolLevelId)
   * ne trouvaient aucune évaluation → « Aucun élève / aucune note validée ».
   *
   * Ordre de résolution :
   *   1. UUID exact (si le frontend envoie l'id)
   *   2. Type scopé au schoolLevelId des classes ciblées (code + niveau)
   *   3. Type global du tenant (code, schoolLevelId null)
   *   4. Fallback historique (premier type du code, any niveau)
   */
  private async resolveEvaluationType(
    tenantId: string,
    evaluationTypeIdOrCode: string,
    classIds: string[],
  ) {
    // 1. UUID exact
    const byId = await this.prisma.evaluationType.findFirst({
      where: { id: evaluationTypeIdOrCode },
    });
    if (byId) return byId;

    // Niveau scolaire des classes ciblées (résolu une fois, réutilisé)
    let levelId: string | null = null;
    if (classIds.length > 0) {
      const targetClasses = await this.prisma.class.findMany({
        where: { id: { in: classIds }, tenantId },
        select: { schoolLevelId: true },
      });
      const levelIds = [
        ...new Set(targetClasses.map((c) => c.schoolLevelId).filter(Boolean)),
      ];
      if (levelIds.length === 1) {
        levelId = levelIds[0];
        // 2. Type scopé au schoolLevelId des classes ciblées
        const scopedType = await this.prisma.evaluationType.findFirst({
          where: {
            code: evaluationTypeIdOrCode,
            tenantId,
            schoolLevelId: levelId,
          },
        });
        if (scopedType) return scopedType;
      }
    }

    // 3. Type global du tenant (non scopé à un niveau)
    const globalType = await this.prisma.evaluationType.findFirst({
      where: {
        code: evaluationTypeIdOrCode,
        tenantId,
        schoolLevelId: null,
      },
    });
    if (globalType) return globalType;

    // 4. Fallback historique — MAIS jamais un type scopé à un AUTRE niveau :
    //    si les classes ciblent le niveau N, un type du code scopé à N'≠N
    //    casserait les écrans qui filtrent par schoolLevelId (bulletins,
    //    types par niveau). On n'accepte ici que global (null) ou même niveau.
    const fallback = await this.prisma.evaluationType.findFirst({
      where: {
        code: evaluationTypeIdOrCode,
        tenantId,
        ...(levelId
          ? { OR: [{ schoolLevelId: null }, { schoolLevelId: levelId }] }
          : {}),
      },
    });
    if (fallback) return fallback;

    // 5. ⭐ V10e — AUTO-CRÉATION pour la piste anglophone :
    //    les types EN (FIRST_CA / SECOND_CA / EXAM / FCA / SCA…) viennent de
    //    school_academic_settings.config.assessmentTypes et n'existent PAS
    //    dans evaluation_types → la création d'évaluations EN échouait avec
    //    « Type d'évaluation non trouvé ». On crée le type à la volée, scopé
    //    au niveau des classes ciblées (même logique que les types FR).
    // ⭐ V10g — Barèmes anglophones corrigés : First CA /20, Second CA /20,
    // Examination /60 → récapitulatif trimestriel = 20+20+60 = /100 par matière.
    const EN_TYPE_PRESETS: Record<string, { name: string; maxScore: number }> = {
      FIRST_CA: { name: 'First CA', maxScore: 20 },
      SECOND_CA: { name: 'Second CA', maxScore: 20 },
      FCA: { name: 'First CA', maxScore: 20 },
      SCA: { name: 'Second CA', maxScore: 20 },
      EXAM: { name: 'Examination', maxScore: 60 },
      EXAMINATION: { name: 'Examination', maxScore: 60 },
    };
    const preset = EN_TYPE_PRESETS[evaluationTypeIdOrCode.toUpperCase()];
    const prettified = preset?.name
      ?? evaluationTypeIdOrCode
        .toLowerCase()
        .split(/[_\s-]+/)
        .map((w) => w.charAt(0).toUpperCase() + w.slice(1))
        .join(' ');

    return this.prisma.evaluationType.create({
      data: {
        tenantId,
        schoolLevelId: levelId,
        code: evaluationTypeIdOrCode,
        name: prettified,
        isSystem: false,
        defaultMaxScore: preset?.maxScore ?? 20,
        defaultCoefficient: 1,
      },
    });
  }

  /**
   * ⭐ lot 221 — L'enseignant est-il affecté au SEUL secondaire ?
   *    On inspecte les niveaux scolaires de TOUTES ses classes (affectations
   *    directes + classes officielles des ClassSubject + sections physiques).
   *    Toutes SECONDARY ⇒ true. Aucune classe résolue ⇒ false (pas de filtre).
   *    (Miroir backend du hook frontend useSecondaryOnlyUser.)
   */
  private async teacherIsSecondaryOnly(
    tenantId: string,
    teacherId: string,
    assignments: { classId: string | null; classSubjectId: string }[],
    classSubjects: { id: string; subjectId: string; classId: string | null; academicClassId: string | null }[],
  ): Promise<boolean> {
    try {
      const classIds = new Set<string>();
      for (const a of assignments) if (a.classId) classIds.add(a.classId);
      const academicClassIds = new Set<string>();
      for (const cs of classSubjects) {
        if (cs.classId) classIds.add(cs.classId);
        if (cs.academicClassId) academicClassIds.add(cs.academicClassId);
      }
      if (academicClassIds.size > 0) {
        const sections = await this.prisma.class.findMany({
          where: { tenantId, officialClassId: { in: Array.from(academicClassIds) } },
          select: { id: true },
        });
        for (const s of sections) classIds.add(s.id);
      }
      if (classIds.size === 0) return false;
      const rows = await this.prisma.class.findMany({
        where: { tenantId, id: { in: Array.from(classIds) } },
        select: { schoolLevel: { select: { code: true } } },
      });
      if (rows.length === 0) return false;
      return rows.every((r) => /SECOND/i.test(String(r.schoolLevel?.code || '')));
    } catch {
      return false;
    }
  }

  /**
   * Liste les évaluations filtrées
   */
  async findAll(tenantId: string, academicYearId: string, filters: any) {
    const where: any = {
      tenantId,
      academicYearId,
    };

    // ⭐ LOT 222 — filtre NIVEAU DIFFÉRÉ : pour un enseignant (teacherId),
    //    le périmètre est défini par SES AFFECTATIONS (classe × matière).
    //    Le schoolLevelId envoyé par le portail est le niveau du PROFIL
    //    teacher — qui peut diverger du niveau réel de ses classes (dérive
    //    de données réelle : profil rattaché « Maternelle » alors que sa
    //    classe CP A est « Primaire » → where.class.schoolLevelId excluait
    //    TOUTES ses évaluations → onglet « Mes évaluations » vide, cas
    //    Joseph CHALLA / CSP Mon Avenir Plus N'Dali, 2026-12-06).
    //    Le filtre niveau ne s'applique donc qu'aux appelants SANS teacherId
    //    résolu (direction, secrétariat, bulletins…) — voir en bas de la
    //    méthode (applyLevelFilter).
    const levelFilterWanted: string | null = filters.schoolLevelId || null;
    let teacherScopeResolved = false;
    if (filters.classId) where.classId = filters.classId;
    // ⭐ Accepter les statuses séparés par virgule (ex: 'OPEN_FOR_GRADING,SUBMITTED')
    if (filters.status) {
      const statuses = String(filters.status).split(',').map(s => s.trim()).filter(Boolean);
      if (statuses.length === 1) {
        where.status = statuses[0];
      } else if (statuses.length > 1) {
        where.status = { in: statuses };
      }
    }
    if (filters.periodId) where.periodId = filters.periodId;
    if (filters.subjectId) where.subjectId = filters.subjectId;
    if (filters.teacherId) {
      // ⭐ Le frontend envoie users.id OU teachers.id (user.teacherId du
      //    portail enseignant — exact pour les doubles casquettes).
      //    ⭐ lot 221 (fix « Mes évaluations vide ») : un teachers.id direct
      //    tombait dans le filtre « teacherId seul » (règle 1) — les
      //    évaluations programmées par la direction (teacherId null) et les
      //    règles d'affectations (classe × matière) étaient IGNORÉS → 0
      //    évaluation affichée. On résout donc les DEUX cas vers Teacher.id.
      //    (même pattern que pedagogical-space.service.ts resolveTeacherId)
      const directTeacher = await this.prisma.teacher.findFirst({
        where: { id: filters.teacherId, tenantId },
        select: { id: true },
      });
      const user = directTeacher
        ? null
        : await this.prisma.user.findFirst({
            where: { id: filters.teacherId, tenantId },
            select: { email: true },
          });
      if (user?.email || directTeacher) {
        const teacher = directTeacher
          ? directTeacher
          : await this.prisma.teacher.findFirst({
              where: { email: user!.email, tenantId },
              select: { id: true },
            });
        if (teacher) {
          // ⭐ LOT 222 — périmètre enseignant RÉSOLU : les affectations sont
          //    autoritaires, le filtre niveau (schoolLevelId) est ignoré pour
          //    cet appelant (voir le commentaire en tête de méthode).
          teacherScopeResolved = true;
          // ⭐ Clarification utilisateur (2026-09-15) : l'enseignant SPÉCIALISÉ
          // (ex : Anglais / Informatique dans les écoles non bilingues) ne doit
          // voir, pour la saisie des notes, QUE les évaluations de SA matière —
          // pas toutes les évaluations de ses classes.
          //
          // On construit donc les couples (classe × matière) que l'enseignant
          // enseigne VRAIMENT depuis ses TeacherClassAssignment :
          //   - a.classId = section physique (titulaire : toutes ses matières)
          //   - a.classId NULL + cs.academicClassId (spécialiste itinérant
          //     « toutes sections » : Anglais, Informatique)
          // Le titulaire, affecté à toutes les matières régulières de sa
          // section, continue de voir toutes les évaluations de sa classe.
          //
          // On garde DEUX filets de sécurité :
          //   1. teacherId direct (évaluations où il est explicitement assigné) ;
          //   2. les évaluations de ses classes SANS enseignant assigné
          //      (teacherId null — personne d'autre ne les verrait sinon).
          //
          // ⚠️ Côté directeur / promoteur (pas de filtre teacherId ici), toutes
          // les matières restent visibles : le calcul des notes et des moyennes
          // tient compte de l'anglais et de l'informatique.
          const teacherAssignments = await this.prisma.teacherClassAssignment.findMany({
            where: { tenantId, academicYearId, teacherId: teacher.id },
            select: { classId: true, classSubjectId: true },
          });
          const teacherClassIds = Array.from(new Set(
            teacherAssignments
              .map((a) => a.classId)
              .filter(Boolean) as string[]
          ));

          if (teacherAssignments.length > 0) {
            // Résoudre les ClassSubject des affectations (subjectId + classes)
            const csIds = Array.from(new Set(teacherAssignments.map((a) => a.classSubjectId)));
            const classSubjects = await this.prisma.classSubject.findMany({
              where: { id: { in: csIds } },
              select: { id: true, subjectId: true, classId: true, academicClassId: true },
            });
            const csById = new Map(classSubjects.map((cs) => [cs.id, cs]));

            // ⭐ Résoudre les SECTIONS PHYSIQUES des classes officielles
            //    impliquées : les affectations itinérantes (classId NULL) sont
            //    posées au niveau de l'AcademicClass, mais les évaluations
            //    référencent les classes physiques (CE1 A, CE1 B…) — sans cette
            //    résolution, le spécialiste ne verrait pas les évaluations de
            //    sa matière créées pour une section précise.
            const academicClassIds = Array.from(new Set(
              classSubjects.map((cs) => cs.academicClassId).filter(Boolean) as string[]
            ));
            const physicalSections = academicClassIds.length > 0
              ? await this.prisma.academicClass.findMany({
                  where: { id: { in: academicClassIds } },
                  select: { id: true, physicalClasses: { select: { id: true } } },
                })
              : [];
            const sectionsByAcademic = new Map<string, string[]>();
            for (const ac of physicalSections) {
              sectionsByAcademic.set(ac.id, (ac.physicalClasses || []).map((pc) => pc.id));
            }

            // ⭐ 2026-12-17 — ALIGNEMENT DIRECTION / ENSEIGNANT (« 9 matières au
            //    lieu des 7 programmées ») : le périmètre enseignant (règles 2/3
            //    ci-dessous) ramenait aussi les évaluations de l'AUTRE piste
            //    (miroirs EN posés sur la même classe officielle) que la
            //    direction ne voit PAS (elle filtre par language) — d'où des
            //    matières en plus côté enseignant. On déduit la piste de SES
            //    classes physiques RÉELLES (class.language — même source que le
            //    stamping language des évaluations, cf. create/bulk) :
            //    toutes EN → filtre EN, toutes FR → filtre FR, mixte
            //    (spécialiste des deux pistes) → aucun filtre.
            const teacherTrackClassIds = Array.from(new Set<string>([
              ...teacherClassIds,
              ...Array.from(sectionsByAcademic.values()).flat(),
            ]));
            if (teacherTrackClassIds.length > 0) {
              const trackClasses = await this.prisma.class.findMany({
                where: { id: { in: teacherTrackClassIds }, tenantId },
                select: { language: true },
              }).catch(() => [] as { language: string | null }[]);
              const trackLangs = new Set<string>(
                trackClasses.map((c) => (c.language === 'EN' ? 'EN' : 'FR')),
              );
              if (trackLangs.size === 1) {
                where.language = Array.from(trackLangs)[0];
              }
            }

            // Couples (classId candidat × subjectId) — couvre sections physiques
            // ET classes officielles (les évaluations référencent les deux).
            // ⭐ LOT 225 (« uniquement pour SA classe ») : l'expansion aux
            //    sections sœurs (CP B, CP C…) ne s'applique qu'aux affectations
            //    ITINÉRANTES (classId NULL). Un TITULAIRE de section (a.classId
            //    = CP A) ne voit plus les évaluations de CP B/CP C — avant, les
            //    sections physiques de TOUTE classe officielle de ses
            //    affectations étaient ajoutées et le titulaire de CP A voyait
            //    les évaluations des autres sections de « CP ».
            const pairConditions: any[] = [];
            for (const a of teacherAssignments) {
              const cs = csById.get(a.classSubjectId);
              if (!cs) continue;
              const cids = new Set<string>();
              if (a.classId) {
                // Titulaire de section : UNIQUEMENT sa section.
                cids.add(a.classId);
              } else {
                // Itinérant « toutes sections » : sections physiques de la
                // classe officielle + l'id officiel (filet de sécurité).
                if (cs.classId) cids.add(cs.classId);
                if (cs.academicClassId) {
                  cids.add(cs.academicClassId);
                  for (const sid of sectionsByAcademic.get(cs.academicClassId) || []) {
                    cids.add(sid);
                  }
                }
              }
              for (const cid of cids) {
                pairConditions.push({ AND: [{ classId: cid }, { subjectId: cs.subjectId }] });
              }
            }

            // ⭐ lot 221 — Enseignant du SECONDAIRE : « un enseignant, une
            //    matière ». Les évaluations de ses classes SANS enseignant
            //    assigné (rule 3) ne lui sont visibles QUE pour SES matières
            //    (affectations Pédagogie). Sinon il verrait — et devrait
            //    saisir les notes de — TOUTES les matières de ses classes.
            //    Primaire / Maternelle : inchangé (le titulaire voit tout).
            const unassignedInMyClasses: any[] = [];
            if (teacherClassIds.length > 0) {
              const isSecondaryOnly = await this.teacherIsSecondaryOnly(
                tenantId, teacher.id, teacherAssignments, classSubjects,
              );
              const taughtSubjectIds = Array.from(new Set(
                classSubjects.map((cs) => cs.subjectId).filter(Boolean) as string[],
              ));
              if (isSecondaryOnly && taughtSubjectIds.length > 0) {
                unassignedInMyClasses.push({
                  AND: [
                    { teacherId: null },
                    { classId: { in: teacherClassIds } },
                    { subjectId: { in: taughtSubjectIds } },
                  ],
                });
              } else {
                unassignedInMyClasses.push({
                  AND: [{ teacherId: null }, { classId: { in: teacherClassIds } }],
                });
              }
            }

            if (pairConditions.length > 0 || unassignedInMyClasses.length > 0) {
              where.OR = [
                // (1) Évaluations où l'enseignant est directement assigné
                { teacherId: teacher.id },
                // (2) Évaluations correspondant à SES couples (classe × matière)
                ...pairConditions,
                // (3) Évaluations de ses classes SANS enseignant assigné
                //     (⭐ lot 221 : restreintes à SES matières au secondaire)
                ...unassignedInMyClasses,
              ];
            } else {
              // Affectations sans classe résolue → filtrer par teacherId uniquement
              where.teacherId = teacher.id;
            }
          } else {
            // Pas d'assignations → filtrer par teacherId uniquement
            where.teacherId = teacher.id;
          }
        } else {
          // Pas de profil Teacher → retourner vide
          where.teacherId = '__NO_TEACHER__';
        }
      } else {
        // User non trouvé → peut-être que teacherId est déjà un Teacher.id
        where.teacherId = filters.teacherId;
      }
    }

    // ⭐ LOT 222 — application du filtre niveau DIFFÉRÉ : uniquement pour les
    //    appelants SANS périmètre enseignant résolu (direction, secrétariat,
    //    bulletins…). Pour un enseignant, SES affectations définissent déjà
    //    les classes visibles — le niveau de son PROFIL ne doit pas pouvoir
    //    masquer ses classes réelles (dérive Maternelle/Primaire, CHALLA).
    if (levelFilterWanted && !teacherScopeResolved) {
      where.class = { schoolLevelId: levelFilterWanted };
    }

    // ⭐ 2026-12-17 — PÉRIMÈTRE ENSEIGNANT : exclure les évaluations CANCELLED
    //    (soft-cancel d'une reprogrammation avec notes — conservées en base
    //    pour l'historique). La direction les retire déjà de ses vues côté
    //    client : l'enseignant ne doit voir que les matières réellement
    //    programmées. Un filtre status explicite reste prioritaire.
    if (teacherScopeResolved && !filters.status) {
      where.status = { not: 'CANCELLED' };
    }
    if (filters.evaluationTypeId) where.evaluationTypeId = filters.evaluationTypeId;
    // ⭐ 2026-10-01 — Filtre par piste linguistique sur l'ÉVALUATION (pas sur
    //    la classe). Chaque évaluation porte son propre champ `language`
    //    ('FR' ou 'EN') défini au moment de la création. Cela permet de
    //    séparer les évaluations FR et EN même quand les classes sont partagées
    //    (miroirs Nursery/Maternelle). Avant, le filtre portait sur la classe
    //    (where.class.language=...) ce qui mélangeait les évaluations quand
    //    les classes étaient FR marquées mais utilisées comme miroirs EN.
    // ⭐ 2026-12-17 — si la piste a déjà été déduite du périmètre enseignant
    //    (voir plus haut), elle est autoritaire : on n'écrase pas avec la
    //    valeur envoyée par le portail.
    if (filters.language && !where.language) {
      where.language = String(filters.language).toUpperCase();
    }

    // ⭐ FIX PERF (2026-09-21 — « plus d'une minute pour charger les
    //    évaluations », toasts « délai dépassé ») : la liste était renvoyée
    //    avec des relations COMPLÈTES (subject: true, evaluationType: true,
    //    period: true, gradeScale: true + classe entière) → payload de
    //    plusieurs Mo à l'échelle d'une école (des centaines d'évaluations ×
    //    toutes les colonnes de 5 tables), transferé puis re-parse à chaque
    //    ouverture d'onglet. Les 8 vues consommatrices (evaluations, grades,
    //    validation, registre, recap, bulletins, dashboard, espace enseignant)
    //    n'utilisent qu'une fraction de ces champs : on projète EXACTEMENT
    //    ce qui est consommé — payload divisé par ~10, plus aucun timeout.
    return this.prisma.evaluation.findMany({
      where,
      select: {
        id: true,
        classId: true,
        subjectId: true,
        evaluationTypeId: true,
        periodId: true,
        teacherId: true,
        title: true,
        description: true,
        evaluationDate: true,
        startDate: true,
        endDate: true,
        maxScore: true,
        coefficient: true,
        status: true,
        // ⭐ 2026-10-01 — Inclure le champ language de l'évaluation
        language: true,
        createdAt: true,
        updatedAt: true,
        class: {
          // schoolLevel.code : détection du niveau (maternelle/primaire) côté
          // espace enseignant (teacher/exams) — seuls id+code sont nécessaires.
          select: {
            id: true,
            name: true,
            schoolLevelId: true,
            schoolLevel: { select: { id: true, code: true, name: true } },
          },
        },
        subject: {
          // coefficient + language : utilisés par les bulletins (moyennes
          // pondérées + isolation linguistique)
          select: { id: true, name: true, coefficient: true, language: true },
        },
        evaluationType: {
          select: { id: true, name: true, code: true },
        },
        period: {
          select: { id: true, name: true },
        },
        _count: {
          select: { grades: true }
        }
      },
      orderBy: { evaluationDate: 'desc' },
    });
  }

  /**
   * Récupère une évaluation par son ID
   */
  async findOne(id: string, tenantId: string) {
    const evaluation = await this.prisma.evaluation.findFirst({
      where: { id, tenantId },
      include: {
        class: true,
        subject: true,
        evaluationType: true,
        period: true,
        gradeScale: true,
        grades: {
          include: {
            student: {
              select: {
                id: true,
                firstName: true,
                lastName: true,
                matricule: true,
              }
            }
          }
        },
        creator: {
          select: { id: true, firstName: true, lastName: true, email: true }
        },
        validator: {
          select: { id: true, firstName: true, lastName: true, email: true }
        },
        _count: { select: { grades: true } }
      }
    });

    if (!evaluation) throw new NotFoundException('Évaluation non trouvée');
    return evaluation;
  }

  /**
   * Crée une nouvelle évaluation
   */
  async create(tenantId: string, academicYearId: string, data: any) {
    // ⭐ V10e — Validation du type d'évaluation par id OU par code,
    // résolu PAR NIVEAU (le code "EM1" existe pour Maternelle ET Primaire).
    const type = await this.resolveEvaluationType(
      tenantId,
      data.evaluationTypeId,
      data.classId ? [data.classId] : [],
    );

    if (!type) throw new NotFoundException('Type d\'évaluation non trouvé');

    // Vérifier que la période n'est pas clôturée
    if (data.periodId) {
      const period = await this.prisma.academicPeriod.findUnique({
        where: { id: data.periodId },
      });
      if (period?.isClosed) {
        throw new BadRequestException('La période est clôturée — impossible de créer une nouvelle évaluation.');
      }
    }

    // ⭐ PISTE ANGLOPHONE (2026-12-14) — langue par défaut = langue de la
    //    CLASSE (section miroir language='EN' → évaluation EN) : évite les
    //    évaluations EN étiquetées FR (groupées au mauvais onglet chez le
    //    parent) quand le frontend ne passe pas language.
    let evalLanguage: string = (data as any).language || '';
    if (!evalLanguage) {
      try {
        const cls = await this.prisma.class.findFirst({
          where: { id: data.classId },
          select: { language: true },
        });
        evalLanguage = cls?.language === 'EN' ? 'EN' : 'FR';
      } catch {
        evalLanguage = 'FR';
      }
    }

    return this.prisma.evaluation.create({
      data: {
        tenantId,
        academicYearId,
        classId: data.classId,
        subjectId: data.subjectId,
        periodId: data.periodId,
        // ⭐ Utiliser l'UUID résolu (type.id), pas le code brut envoyé par le frontend
        evaluationTypeId: type.id,
        title: data.title || null,
        description: data.description || null,
        evaluationDate: data.evaluationDate ? new Date(data.evaluationDate) : new Date(),
        startDate: data.startDate ? new Date(data.startDate) : null,
        endDate: data.endDate ? new Date(data.endDate) : null,
        maxScore: data.maxScore ?? type.defaultMaxScore ?? 20,
        coefficient: data.coefficient ?? type.defaultCoefficient ?? 1,
        teacherId: data.teacherId || null,
        gradeScaleId: data.gradeScaleId || null,
        status: 'PLANNED',
        createdBy: data.createdBy || null,
        // ⭐ 2026-10-01 — Marquer la piste linguistique de l'évaluation
        language: evalLanguage,
      },
      include: {
        class: true,
        subject: true,
        evaluationType: true,
        period: true,
        gradeScale: true,
      },
    });
  }

  /**
   * ⭐ Crée plusieurs évaluations en une seule transaction (bulk create).
   * Utilisé quand l'admin sélectionne plusieurs classes + plusieurs matières
   * dans le modal de création — on génère une évaluation par combinaison.
   *
   * Exemple : 2 classes × 3 matières = 6 évaluations créées.
   *
   * Le teacherId est résolu automatiquement via TeacherClassAssignment :
   * pour chaque (classe × matière), on cherche l'enseignant assigné.
   */
  async createBulk(tenantId: string, academicYearId: string, data: {
    classIds: string[];
    subjectIds?: string[];
    periodId: string;
    evaluationTypeId: string;
    title?: string;
    description?: string;
    evaluationDate: string;
    startDate?: string;
    endDate?: string;
    maxScore?: number;
    coefficient?: number;
    createdBy?: string;
    /** ⭐ 2026-10-01 — Piste linguistique ('FR' ou 'EN'). Définit la piste
     *  de l'évaluation pour le filtrage. Par défaut 'FR'. */
    language?: string;
    /**
     * ⭐ FIX 2026-11-17 (« gymnastique » module Examens) :
     * Respecter les coefficients définis PAR MATIÈRE dans le module
     * Pédagogie (class_subjects.coefficient, affectés via
     * Pédagogie > Matières & Programmes). Quand ce flag est actif, chaque
     * évaluation créée reprend le coefficient de sa matière pour SA classe ;
     * en repli : data.coefficient, sinon defaultCoefficient du type, sinon 1.
     */
    respectSubjectCoefficients?: boolean;
    /**
     * ⭐ RÉORGANISATION 2026-11-17 (onglet Évaluations — vue par classe) :
     * Matières PROPRES À CHAQUE CLASSE — { [classId]: subjectId[] }.
     * Chaque classe du multi-select est évaluée sur SES matières affectées
     * dans Pédagogie > Matières & Programmes (plus d'intersection entre
     * classes : la 6e A peut composer 7 matières pendant que la 4e en compose 8).
     * Repli : data.subjectIds appliqué à toutes les classes (comportement
     * historique, rétro-compatible avec les autres appelants).
     */
    subjectsByClass?: Record<string, string[]>;
  }) {
    // ⭐ V10e — Validation du type par id OU par code, résolu PAR NIVEAU
    // (le code "EM1" existe pour Maternelle ET Primaire : sans le scope
    // par niveau, findFirst renvoyait le type d'un AUTRE niveau et les
    // bulletins — qui filtrent par schoolLevelId — ne trouvaient rien).
    const type = await this.resolveEvaluationType(
      tenantId,
      data.evaluationTypeId,
      data.classIds || [],
    );
    if (!type) throw new NotFoundException('Type d\'évaluation non trouvé');

    // Vérifier que la période n'est pas clôturée
    const period = await this.prisma.academicPeriod.findUnique({
      where: { id: data.periodId },
    });
    if (period?.isClosed) {
      throw new BadRequestException('La période est clôturée — impossible de créer des évaluations.');
    }

    // ⭐ RÉORGANISATION 2026-11-17 : avec subjectsByClass (matières propres à
    //    chaque classe), subjectIds n'est plus obligatoire — chaque classe
    //    apporte SA liste. Repli historique : subjectIds global.
    const hasSubjectsByClass =
      !!data.subjectsByClass &&
      Object.values(data.subjectsByClass).some((list) => Array.isArray(list) && list.length > 0);
    if (!data.classIds?.length || (!hasSubjectsByClass && !data.subjectIds?.length)) {
      throw new BadRequestException('Au moins une classe et une matière sont requises.');
    }

    // ⭐ Résoudre les enseignants assignés + les coefficients par matière
    //
    // Le modèle TeacherClassAssignment ne possède PAS de `subjectId` direct.
    // Il possède `classSubjectId` (FK vers ClassSubject) + `classId` (classe physique).
    // Pour résoudre l'enseignant et le coefficient pour (classId × subjectId), il faut donc :
    //   1. Trouver les ClassSubject dont classe ∈ classIds (directement OU via
    //      classes.officialClassId → pedagogy_academic_classes) ET subjectId ∈ subjectIds
    //   2. Pour chaque ClassSubject trouvé, chercher les TeacherClassAssignment
    //      avec `classSubjectId` correspondant (et `classId` si défini).
    //
    // ⭐ FIX 2026-11-17 : les évaluations sont créées pour les classes
    //    OPÉRATIONNELLES (table `classes`), mais les affectations
    //    Pédagogie > Matières & Programmes vivent dans class_subjects avec
    //    academicClassId = classe OFFICIELLE (pedagogy_academic_classes).
    //    Le lien opérationnel → officiel est classes.officialClassId.
    //    Avant ce fix, la correspondance ne matchait JAMAIS (academicClassId
    //    comparé aux IDs opérationnels) → aucun enseignant résolu, aucun
    //    coefficient de matière disponible.
    //    Ce bloc alimente aussi coefMap pour respectSubjectCoefficients.

    // Étape 0 : charger les classes opérationnelles + leur classe officielle
    const operationalClasses = await this.prisma.class.findMany({
      where: { id: { in: data.classIds } },
      select: { id: true, name: true, officialClassId: true, language: true },
    });
    // ⭐ PISTE ANGLOPHONE — langue par défaut PAR CLASSE (miroir EN → EN).
    const classLanguageById = new Map(
      operationalClasses.map(
        (c) => [c.id, c.language === 'EN' ? 'EN' : 'FR'] as [string, string],
      ),
    );
    const officialClassIds = Array.from(
      new Set(
        operationalClasses
          .map((c) => c.officialClassId)
          .filter((v): v is string => !!v),
      ),
    );

    // ⭐ RÉORGANISATION 2026-11-17 — résolution des matières PAR CLASSE :
    //    - subjectsByClass fourni (modal simplifié : classes + trimestre +
    //      types, matières auto) → chaque classe utilise SA liste propre ;
    //    - sinon → data.subjectIds appliqué à toutes (comportement historique).
    const subjectsForClass = (classId: string): string[] => {
      const own = data.subjectsByClass?.[classId];
      if (Array.isArray(own) && own.length > 0) {
        return Array.from(new Set(own.filter(Boolean)));
      }
      return Array.from(new Set((data.subjectIds || []).filter(Boolean)));
    };
    // Union de toutes les matières impliquées (pour les requêtes en aval)
    const allInvolvedSubjectIds = Array.from(
      new Set([
        ...(data.subjectIds || []),
        ...data.classIds.flatMap((cid) => subjectsForClass(cid)),
      ].filter(Boolean)),
    );

    // Étape 1 : récupérer les ClassSubject pour les (classe × matière) demandées
    // ⭐ ClassSubject.classId est deprecated (souvent null en production).
    // On cherche par academicClassId (la relation utilisée en production),
    // en incluant les classes officielles des classes opérationnelles demandées.
    const classSubjects = await this.prisma.classSubject.findMany({
      where: {
        tenantId,
        subjectId: { in: allInvolvedSubjectIds },
        OR: [
          { classId: { in: data.classIds } },
          { academicClassId: { in: [...data.classIds, ...officialClassIds] } },
        ],
      },
      select: {
        id: true,
        classId: true,
        academicClassId: true,
        subjectId: true,
        coefficient: true,
      },
    });

    // Étape 2 : construire les maps indexées par classe OPÉRATIONNELLE :
    //   csMap   : `${classId}|${subjectId}` → classSubjectId (résolution enseignant)
    //   coefMap : `${classId}|${subjectId}` → coefficient de la matière pour cette classe
    const csMap = new Map<string, string>();
    const coefMap = new Map<string, number>();
    for (const cs of classSubjects) {
      // Propriétaires opérationnels de ce ClassSubject :
      //  - la classe physique si cs.classId la référence directement
      //  - les classes opérationnelles dont officialClassId = cs.academicClassId
      //  - cs.academicClassId lui-même s'il fait partie des classIds demandés
      const owners = new Set<string>();
      if (cs.classId && data.classIds.includes(cs.classId)) owners.add(cs.classId);
      if (cs.academicClassId) {
        if (data.classIds.includes(cs.academicClassId)) owners.add(cs.academicClassId);
        for (const op of operationalClasses) {
          if (op.officialClassId === cs.academicClassId) owners.add(op.id);
        }
      }
      for (const opClassId of owners) {
        const key = `${opClassId}|${cs.subjectId}`;
        if (!csMap.has(key)) {
          csMap.set(key, cs.id);
          if (cs.coefficient !== null && cs.coefficient !== undefined) {
            coefMap.set(key, cs.coefficient);
          }
        }
      }
    }

    // Étape 3 : récupérer les TeacherClassAssignment pour ces classSubjectId
    // ⭐ LOT 225 (fix « CP A voit CP C ») : on récupère AUSSI la SECTION
    //    physique (classId) de chaque affectation — un ClassSubject officiel
    //    (ex : « CP » × Mathématiques) est PARTAGÉ entre les sections CP A,
    //    CP B et CP C ; l'ancien code prenait « le premier trouvé » sans
    //    orderBy ni filtre section et stampait le MÊME enseignant sur toutes
    //    les sections (reproduit en production : les 9 évaluations de CP A
    //    portées par la titulaire de CP C, 2026-12-06).
    const classSubjectIds = Array.from(csMap.values());
    const assignments = classSubjectIds.length > 0
      ? await this.prisma.teacherClassAssignment.findMany({
          where: {
            tenantId,
            academicYearId,
            classSubjectId: { in: classSubjectIds },
            OR: [{ classId: { in: data.classIds } }, { classId: null }],
          },
          select: { classSubjectId: true, teacherId: true, classId: true },
          orderBy: { createdAt: 'asc' },
        })
      : [];

    // ⭐ LOT 225 — résolution PAR SECTION avec priorité déterministe :
    //   priorité 1 : affectation de la SECTION exacte (titulaire, classId =
    //                section physique demandée) ;
    //   priorité 2 : affectation itinérante « toutes sections » (classId
    //                NULL sur le ClassSubject de la classe officielle) ;
    //   priorité 3 : affectation d'une AUTRE section du même ClassSubject
    //                (dernier recours — jamais avant les priorités 1/2,
    //                c'était la cause du croisement CP A/CP C).
    const sectionTeacher = new Map<string, string>(); // `${classId}|${classSubjectId}` → teacherId
    const itinerantTeacher = new Map<string, string>(); // classSubjectId → teacherId
    const otherSectionTeacher = new Map<string, string>(); // classSubjectId → teacherId
    for (const a of assignments) {
      if (!a.teacherId) continue;
      if (a.classId) {
        const key = `${a.classId}|${a.classSubjectId}`;
        if (!sectionTeacher.has(key)) sectionTeacher.set(key, a.teacherId);
        if (!otherSectionTeacher.has(a.classSubjectId)) {
          otherSectionTeacher.set(a.classSubjectId, a.teacherId);
        }
      } else if (!itinerantTeacher.has(a.classSubjectId)) {
        itinerantTeacher.set(a.classSubjectId, a.teacherId);
      }
    }

    // Construire la map finale `${classId}|${subjectId}` → teacherId
    const teacherMap = new Map<string, string>();
    for (const [key, csId] of csMap.entries()) {
      const classId = key.split('|')[0];
      const teacherId =
        sectionTeacher.get(`${classId}|${csId}`) ??
        itinerantTeacher.get(csId) ??
        otherSectionTeacher.get(csId) ??
        null;
      if (teacherId) {
        teacherMap.set(key, teacherId);
      }
    }

    // Générer toutes les combinaisons
    const evaluationsToCreate: Array<{
      tenantId: string;
      academicYearId: string;
      classId: string;
      subjectId: string;
      periodId: string;
      evaluationTypeId: string;
      title: string | null;
      description: string | null;
      evaluationDate: Date;
      startDate: Date | null;
      endDate: Date | null;
      maxScore: number;
      coefficient: number;
      teacherId: string | null;
      status: string;
      createdBy: string | null;
      language: string;
    }> = [];

    // ⭐ RÉORGANISATION 2026-11-17 — classes sans AUCUNE matière : on refuse
    //    TOUTE la requête avec un message explicite (le modal simplifié exige
    //    que chaque classe sélectionnée ait ses matières configurées dans
    //    Pédagogie > Matières & Programmes — l'école doit les y définir d'abord).
    const classNameById = new Map(
      operationalClasses.map((c) => [c.id, c.name] as [string, string]),
    );
    const classesWithoutSubjects = data.classIds.filter(
      (cid) => subjectsForClass(cid).length === 0,
    );
    if (classesWithoutSubjects.length > 0) {
      const displayNames = classesWithoutSubjects.map(
        (cid) => classNameById.get(cid) || cid,
      );
      throw new BadRequestException(
        `Aucune matière n'est affectée à : ${displayNames.join(', ')} — ` +
        'affectez d\'abord les matières de ces classes dans Pédagogie > Matières & Programmes.',
      );
    }

    for (const classId of data.classIds) {
      // ⭐ Matières PROPRES à cette classe (subjectsByClass) — une classe peut
      //    composer 7 matières pendant qu'une autre en compose 8.
      for (const subjectId of subjectsForClass(classId)) {
        const teacherId = teacherMap.get(`${classId}|${subjectId}`) || null;
        // ⭐ FIX 2026-11-17 : coefficient PAR MATIÈRE — quand
        //    respectSubjectCoefficients est actif, on reprend le coefficient
        //    configuré dans Pédagogie > Matières & Programmes pour cette
        //    matière DANS cette classe (class_subjects.coefficient via
        //    classes.officialClassId). Repli : coefficient global du
        //    formulaire, puis defaultCoefficient du type, puis 1.
        const subjectCoef = data.respectSubjectCoefficients
          ? coefMap.get(`${classId}|${subjectId}`)
          : undefined;
        evaluationsToCreate.push({
          tenantId,
          academicYearId,
          classId,
          subjectId,
          periodId: data.periodId,
          // ⭐ Utiliser l'UUID résolu (type.id), pas le code brut envoyé par le frontend
          // (data.evaluationTypeId peut être "EM1" si le type vient de
          // school_academic_settings.config.assessmentTypes — code, pas UUID).
          evaluationTypeId: type.id,
          title: data.title || null,
          description: data.description || null,
          evaluationDate: data.evaluationDate ? new Date(data.evaluationDate) : new Date(),
          // ⭐ Persister startDate et endDate (intervalle de la session d'évaluation)
          startDate: data.startDate ? new Date(data.startDate) : null,
          endDate: data.endDate ? new Date(data.endDate) : null,
          maxScore: data.maxScore ?? type.defaultMaxScore ?? 20,
          coefficient:
            (subjectCoef !== undefined && !Number.isNaN(subjectCoef) ? subjectCoef : undefined) ??
            data.coefficient ??
            type.defaultCoefficient ??
            1,
          teacherId,
          status: 'PLANNED',
          createdBy: data.createdBy || null,
          // ⭐ 2026-10-01 — Marquer la piste linguistique de l'évaluation
          //    (⭐ 2026-12-14 — défaut = langue de la CLASSE, pas 'FR' aveugle)
          language: data.language || classLanguageById.get(classId) || 'FR',
        });
      }
    }

    // ⭐ FIX 2026-11-19 (garde-fou universel — idempotence du bulk create) :
    //    AVANT, re-programmer une session existante (même classe × matière ×
    //    type × période × MÊMES dates) créait une évaluation DUPLIQUÉE à côté
    //    de l'existante → deux jeux dans la même session (classe × type ×
    //    période × dates) → statuts mélangés [VALIDATED + PLANNED] → badge
    //    « Planifiée » après validation de la direction, notes en double dans
    //    la fiche de saisie (cf. CP B Mon Avenir Plus : badge « Planifiée »
    //    malgré validation). Désormais, toute combinaison déjà programmée
    //    (statut non annulé) est IGNORÉE — l'école est invitée à éditer la
    //    session existante (l'édition par diff préserve les notes) ou à
    //    changer les dates. Le compte des ignorées est retourné.
    const sessionStartDate: Date | null = data.startDate ? new Date(data.startDate) : null;
    const sessionEndDate: Date | null = data.endDate ? new Date(data.endDate) : null;
    const pairConditions = data.classIds.flatMap((classId) =>
      subjectsForClass(classId).map((subjectId) => ({
        classId,
        subjectId,
      })),
    );
    const existingSessionEvals = pairConditions.length > 0
      ? await this.prisma.evaluation.findMany({
          where: {
            tenantId,
            academicYearId,
            evaluationTypeId: type.id,
            periodId: data.periodId,
            startDate: sessionStartDate,
            endDate: sessionEndDate,
            status: { not: 'CANCELLED' },
            OR: pairConditions,
          },
          select: { classId: true, subjectId: true },
        })
      : [];
    const existingSessionKeys = new Set(
      existingSessionEvals.map((e) => `${e.classId}|${e.subjectId}`),
    );
    const duplicateEvaluations = evaluationsToCreate.filter(
      (ev) => existingSessionKeys.has(`${ev.classId}|${ev.subjectId}`),
    );
    const uniqueEvaluationsToCreate = evaluationsToCreate.filter(
      (ev) => !existingSessionKeys.has(`${ev.classId}|${ev.subjectId}`),
    );

    // Créer toutes les évaluations en transaction
    const result = uniqueEvaluationsToCreate.length > 0
      ? await this.prisma.$transaction(
          uniqueEvaluationsToCreate.map((evalData) =>
            this.prisma.evaluation.create({ data: evalData })
          )
        )
      : [];

    // ⭐ Notifier les enseignants qu'une évaluation a été programmée pour eux.
    // Fire-and-forget — ne bloque jamais la réponse au client.
    if (teacherMap.size > 0) {
      // Récupérer les noms de classe/matière/type pour les notifications
      const [classes, subjects, evalType] = await Promise.all([
        this.prisma.class.findMany({
          where: { id: { in: data.classIds } },
          select: { id: true, name: true },
        }),
        this.prisma.subject.findMany({
          where: { id: { in: allInvolvedSubjectIds } },
          select: { id: true, name: true },
        }),
        Promise.resolve(type),
      ]);

      const classNameById = new Map(classes.map((c) => [c.id, c.name]));
      const subjectNameById = new Map(subjects.map((s) => [s.id, s.name]));

      const evaluationNotifs = result.map((ev) => ({
        id: ev.id,
        title: ev.title,
        evaluationDate: ev.evaluationDate,
        className: classNameById.get(ev.classId) || '—',
        subjectName: subjectNameById.get(ev.subjectId) || '—',
        teacherId: ev.teacherId,
        evaluationTypeName: evalType?.name,
      }));

      void this.notificationService
        .notifyTeachersEvaluationScheduled({
          tenantId,
          academicYearId,
          evaluations: evaluationNotifs,
        })
        .catch((err) =>
          console.error(
            '[EvaluationsService.createBulk] notification failed:',
            err,
          ),
        );
    }

    return {
      created: result.length,
      evaluations: result,
      teachersAssigned: teacherMap.size,
      // ⭐ FIX 2026-11-19 — combinaisons déjà programmées (ignorées, garde-fou
      // anti-doublons de session — cf. idempotence du bulk create ci-dessus).
      skippedDuplicates: duplicateEvaluations.length,
      // ⭐ RÉORGANISATION 2026-11-17 — avec subjectsByClass, le nombre de
      //    matières diffère PAR CLASSE (7 pour la 6e, 8 pour la 4e…) — on
      //    rapporte l'union des matières impliquées, pas une Croix produit.
      message:
        `${result.length} évaluation(s) créée(s) pour ${data.classIds.length} classe(s) × ${allInvolvedSubjectIds.length} matière(s) (union des matières par classe). ` +
        `${teacherMap.size} enseignant(s) auto-assigné(s).` +
        (duplicateEvaluations.length > 0
          ? ` ⚠ ${duplicateEvaluations.length} combinaison(s) déjà programmée(s) pour les MÊMES dates ignorée(s) — modifiez la session existante (les notes sont préservées) ou changez les dates pour programmer une seconde session.`
          : ''),
    };
  }

  /**
   * Met à jour une évaluation
   * Bloqué si status ∈ {VALIDATED, LOCKED, CANCELLED}
   */
  async update(id: string, tenantId: string, data: any) {
    const evaluation = await this.prisma.evaluation.findFirst({
      where: { id, tenantId },
    });

    if (!evaluation) throw new NotFoundException('Évaluation non trouvée');

    const lockedStatuses = ['VALIDATED', 'LOCKED', 'CANCELLED'];
    if (lockedStatuses.includes(evaluation.status)) {
      throw new BadRequestException(
        `Impossible de modifier une évaluation avec le statut "${evaluation.status}".`
      );
    }

    // Champs autorisés à la mise à jour
    const allowedFields = [
      'title', 'description', 'evaluationDate', 'startDate', 'endDate',
      'maxScore', 'coefficient',
      'teacherId', 'gradeScaleId', 'classId', 'subjectId', 'periodId', 'evaluationTypeId',
    ];
    const updateData: any = {};
    for (const field of allowedFields) {
      if (data[field] !== undefined) {
        if ((field === 'evaluationDate' || field === 'startDate' || field === 'endDate') && data[field]) {
          updateData[field] = new Date(data[field]);
        } else {
          updateData[field] = data[field];
        }
      }
    }

    // ⭐ FIX 2026-09-12 (modification multiple) : le frontend manipule les types
    // d'évaluation par CODE (EM1, FIRST_CA… — issus de school_academic_settings),
    // mais evaluation_types.id est un UUID. Sans résolution, un PATCH avec un
    // code cassait la FK (P2003). On résout code → UUID via la même logique que
    // create() (scoped au niveau de la classe de l'évaluation).
    if (updateData.evaluationTypeId && !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(updateData.evaluationTypeId)) {
      const resolvedType = await this.resolveEvaluationType(
        tenantId,
        updateData.evaluationTypeId,
        evaluation.classId ? [evaluation.classId] : [],
      );
      if (resolvedType) {
        updateData.evaluationTypeId = resolvedType.id;
      } else {
        delete updateData.evaluationTypeId;
      }
    }

    return this.prisma.evaluation.update({
      where: { id },
      data: updateData,
      include: {
        class: true,
        subject: true,
        evaluationType: true,
        period: true,
        gradeScale: true,
      },
    });
  }

  /**
   * Supprime une évaluation — SUPPRESSION DÉFINITIVE PROPRE (2026-12-10)
   *
   * ⭐ FIX 2026-12-10 (retour promoteur « ça met partiellement en ligne /
   *    résidus dans le back-office ») : l'ancien comportement basculait
   *    l'évaluation en statut CANCELLED (soft-cancel) quand elle portait
   *    des notes. Résultat : la carte de session affichait « Partiellement
   *    annulée » et la ligne CANCELLED restait À VIE dans le back-office
   *    (résidu), même après le retrait de la matière de la programmation.
   *    → Désormais, retirer une matière supprime TOUT, en une transaction :
   *      1. Ses notes (elles ne comptent plus nulle part — la matière ne
   *         sera pas évaluée) ;
   *      2. Son lot de validation, quel que soit son statut (ni dans la
   *         file, ni orphelin dans l'historique de validation) ;
   *      3. Ses demandes de déblocage éventuelles ;
   *      4. La ligne d'évaluation elle-même (hard delete).
   *    → AUCUN résidu : ni statut « Partiellement annulée », ni zombies
   *    CANCELLED, ni lots orphelins. Seules les évaluations LOCKED
   *    (délibération/conseil — acte officiel) restent protégées : leur
   *    suppression passe par un déblocage explicite (exam_unlock_requests).
   *    Comportement demandé par le promoteur : le retrait d'une matière avec
   *    notes déjà saisies doit être possible, fluide et PROPRE, pour tous
   *    les tenants.
   */
  async remove(id: string, tenantId: string) {
    const evaluation = await this.prisma.evaluation.findFirst({
      where: { id, tenantId },
      include: { _count: { select: { grades: true } } }
    });

    if (!evaluation) throw new NotFoundException('Évaluation non trouvée');

    // Seules les évaluations LOCKED (verrouillées par délibération/conseil —
    // acte officiel) restent protégées : leur suppression passe par un
    // déblocage explicite (exam_unlock_requests). Tous les autres statuts
    // (VALIDÉES comprises) sont supprimables — proprement, sans résidu.
    if (evaluation.status === 'LOCKED') {
      throw new BadRequestException(
        `Impossible de supprimer une évaluation verrouillée (délibération). Débloquez-la d'abord via une demande de déblocage.`
      );
    }

    // ⭐ FIX 2026-12-10 — suppression DÉFINITIVE transactionnelle : plus
    //    AUCUN résidu côté back-office (l'ancien soft-cancel CANCELLED
    //    laissait la ligne à vie dans l'historique et faisait afficher
    //    « Partiellement annulée » sur la carte de session).
    await this.prisma.$transaction(async (tx) => {
      // 1. Supprimer les notes rattachées — elles ne doivent plus exister
      //    (la matière est retirée de la session : registre, bulletins et
      //    moyennes n'en tiendront jamais compte). Les demandes de
      //    correction rattachées partent en cascade (onDelete: Cascade).
      await tx.grade.deleteMany({ where: { evaluationId: id } });

      // 2. Supprimer le lot de validation rattaché (TOUT statut — PENDING,
      //    APPROVED, REJECTED) : l'entrée ne doit rester ni dans la file de
      //    l'onglet Validation ni comme orphelin de l'historique. La FK
      //    étant obligatoire (unique), la ligne DOIT partir avant
      //    l'évaluation.
      await tx.gradeValidationBatch.deleteMany({ where: { evaluationId: id } });

      // 3. Supprimer les demandes de déblocage éventuelles (table brute,
      //    hors schéma Prisma) — sinon la FK bloquerait la suppression.
      try {
        await tx.$executeRawUnsafe(
          `DELETE FROM evaluation_unlock_requests WHERE "evaluationId" = $1`,
          id,
        );
      } catch (e: any) {
        // Table absente sur certains environnements — silencieux.
        console.warn(`[remove] unlock_requests cleanup: ${e?.message}`);
      }

      // 4. Hard delete de l'évaluation — AUCUNE ligne CANCELLED résiduelle.
      await tx.evaluation.delete({ where: { id } });
    });

    // ⭐ V1 audit — tracer la suppression définitive (matière retirée de la
    //    programmation) pour l'audit académique.
    this.traceAudit(
      tenantId,
      (evaluation as any).academicYearId,
      'EVALUATION_DELETE',
      id,
      {
        status: evaluation.status,
        classId: evaluation.classId,
        subjectId: evaluation.subjectId,
        periodId: evaluation.periodId,
        gradesCount: evaluation._count.grades,
      },
      { deleted: true },
      undefined,
    );

    return { id, deleted: true, gradesDeleted: evaluation._count.grades };
  }

  /**
   * Ouvre une évaluation pour la saisie des notes
   * Transition : PLANNED → OPEN_FOR_GRADING
   */
  async open(id: string, tenantId: string) {
    const evaluation = await this.prisma.evaluation.findFirst({
      where: { id, tenantId },
    });

    if (!evaluation) throw new NotFoundException('Évaluation non trouvée');

    // ⭐ V1 audit — idempotence : GradingSheet « Enregistrer et valider »
    //    appelle POST /:id/open APRÈS la sauvegarde des notes. Au 2e passage
    //    (re-validation, correction après retour), l'évaluation est déjà
    //    OPEN_FOR_GRADING et le 400 « doit être en statut PLANNED ou DRAFT »
    //    bloquait le workflow alors que les notes étaient déjà sauvées.
    //    → on accepte désormais OPEN_FOR_GRADING comme no-op (réponse 200).
    if (evaluation.status === 'OPEN_FOR_GRADING') {
      return evaluation;
    }

    if (evaluation.status !== 'PLANNED' && evaluation.status !== 'DRAFT') {
      throw new BadRequestException(
        `L'évaluation doit être en statut PLANNED ou DRAFT pour être ouverte. Statut actuel: ${evaluation.status}`
      );
    }

    return this.prisma.evaluation.update({
      where: { id },
      data: { status: 'OPEN_FOR_GRADING' },
      include: {
        class: true,
        subject: true,
        evaluationType: true,
      },
    });
  }

  /**
   * Soumet une évaluation pour validation
   * Transition : OPEN_FOR_GRADING → SUBMITTED
   */
  async submitForValidation(id: string, tenantId: string) {
    const evaluation = await this.prisma.evaluation.findFirst({
      where: { id, tenantId },
    });

    if (!evaluation) throw new NotFoundException('Évaluation non trouvée');

    // ⭐ Accepter la soumission depuis OPEN_FOR_GRADING ou PLANNED
    if (!['OPEN_FOR_GRADING', 'PLANNED', 'SUBMITTED'].includes(evaluation.status)) {
      throw new BadRequestException(
        `L'évaluation doit être ouverte à la saisie ou planifiée pour être soumise. Statut actuel: ${evaluation.status}`
      );
    }

    // ⭐ Ne pas vérifier les grades ici — ils viennent d'être sauvegardés
    // dans la même transaction côté frontend. La vérification peut échouer
    // à cause d'un délai de propagation.

    return this.prisma.$transaction(async (tx) => {
      // 1. Mettre à jour le statut de l'évaluation
      const updatedEval = await tx.evaluation.update({
        where: { id },
        data: { status: 'SUBMITTED' },
      });

      // 2. Créer le lot de validation (si pas déjà existant)
      // ⭐ GradeValidationBatch.periodId référence Quarter (non-nullable).
      // On doit trouver un Quarter correspondant à l'AcademicPeriod de l'évaluation.
      const existingBatch = await tx.gradeValidationBatch.findFirst({
        where: { evaluationId: evaluation.id }
      });

      if (!existingBatch) {
        // Chercher un Quarter pour cette année scolaire
        const quarter = await tx.quarter.findFirst({
          where: { tenantId: evaluation.tenantId, academicYearId: evaluation.academicYearId },
        });

        if (quarter) {
          await tx.gradeValidationBatch.create({
            data: {
              tenantId: evaluation.tenantId,
              academicYearId: evaluation.academicYearId,
              periodId: quarter.id,
              evaluationId: evaluation.id,
              classId: evaluation.classId,
              subjectId: evaluation.subjectId,
              status: 'PENDING',
              submittedById: evaluation.createdBy || 'SYSTEM',
              submittedAt: new Date(),
            },
          });
        } else {
          // Pas de Quarter → créer un Quarter par défaut pour cette année
          const newQuarter = await tx.quarter.create({
            data: {
              tenantId: evaluation.tenantId,
              academicYearId: evaluation.academicYearId,
              name: 'Trimestre 1',
              number: 1,
              startDate: new Date(),
              endDate: new Date(new Date().setFullYear(new Date().getFullYear() + 1)),
              isCurrent: true,
            },
          });
          await tx.gradeValidationBatch.create({
            data: {
              tenantId: evaluation.tenantId,
              academicYearId: evaluation.academicYearId,
              periodId: newQuarter.id,
              evaluationId: evaluation.id,
              classId: evaluation.classId,
              subjectId: evaluation.subjectId,
              status: 'PENDING',
              submittedById: evaluation.createdBy || 'SYSTEM',
              submittedAt: new Date(),
            },
          });
        }
      }

      return updatedEval;
    });
  }

  /**
   * Valide une évaluation (Admin/Directeur)
   * Transition : SUBMITTED → VALIDATED
   */
  async validate(id: string, tenantId: string, validatedBy: string) {
    const evaluation = await this.prisma.evaluation.findFirst({
      where: { id, tenantId },
    });

    if (!evaluation) throw new NotFoundException('Évaluation non trouvée');

    if (evaluation.status !== 'SUBMITTED') {
      throw new BadRequestException(
        `L'évaluation doit être soumise pour être validée. Statut actuel: ${evaluation.status}`
      );
    }

    const result = await this.prisma.$transaction(async (tx) => {
      const updatedEval = await tx.evaluation.update({
        where: { id },
        data: {
          status: 'VALIDATED',
          validatedById: validatedBy,
          validatedAt: new Date(),
        },
      });

      // Verrouiller les notes associées
      await tx.grade.updateMany({
        where: { evaluationId: id },
        data: { status: 'VALIDATED' },
      });

      // ⭐ FIX 2026-11-19 — clôturer le lot de validation PENDING associé
      //    (miroir de approveBatch) : la validation directe via
      //    PATCH /evaluations/:id/validate (bouton « Valider toutes » de
      //    l'onglet Validation) laissait le lot « PENDING » pour toujours
      //    alors que l'évaluation venait d'être VALIDATED — 25 lots
      //    orphelins constatés le 2026-11-19 (Mon Avenir Plus) après les
      //    validations 6ème A / CP A / CP B.
      await tx.gradeValidationBatch.updateMany({
        where: { evaluationId: id, status: 'PENDING' },
        data: {
          status: 'APPROVED',
          reviewedById: validatedBy,
          reviewedAt: new Date(),
          reviewComment: 'Validation directe (PATCH /evaluations/:id/validate)',
        },
      });

      return updatedEval;
    });

    // ⭐ V1 audit — trace la validation (notes verrouillées)
    this.traceAudit(
      tenantId, (evaluation as any).academicYearId, 'GRADE_VALIDATE', id,
      { status: evaluation.status }, { status: 'VALIDATED' }, validatedBy,
    );

    return result;
  }

  /**
   * Annule une évaluation
   * Transition : any → CANCELLED
   * L'évaluation reste visible dans l'historique.
   *
   * ⭐ FIX 2026-11-19 (garde-fou) : clôture aussi le lot de validation PENDING
   *    éventuel — une évaluation annulée ne doit JAMAIS rester dans la file
   *    de l'onglet Validation. Les notes sont conservées (archive — annulation
   *    ≠ retrait de la programmation ; la suppression propre des notes passe
   *    par remove()).
   */
  async cancel(id: string, tenantId: string, reason?: string) {
    const evaluation = await this.prisma.evaluation.findFirst({
      where: { id, tenantId },
    });

    if (!evaluation) throw new NotFoundException('Évaluation non trouvée');

    if (evaluation.status === 'CANCELLED') {
      throw new BadRequestException('L\'évaluation est déjà annulée.');
    }

    if (evaluation.status === 'VALIDATED' || evaluation.status === 'LOCKED') {
      throw new BadRequestException(
        `Impossible d'annuler une évaluation ${evaluation.status}. Contactez un administrateur.`
      );
    }

    const updated = await this.prisma.$transaction(async (tx) => {
      // 1. Clôturer le lot de validation PENDING éventuel (hygiène — ne doit
      //    plus apparaître dans l'onglet Validation après annulation).
      await tx.gradeValidationBatch.updateMany({
        where: { evaluationId: id, status: 'PENDING' },
        data: {
          status: 'REJECTED',
          reviewedAt: new Date(),
          reviewComment: reason
            ? `Évaluation annulée — ${reason}`
            : 'Évaluation annulée',
        },
      });

      // 2. Annulation (historique conservé)
      return tx.evaluation.update({
        where: { id },
        data: {
          status: 'CANCELLED',
          // ⚠️ On conserve l'évaluation dans l'historique — elle reste visible
          // avec le badge "Annulée". La raison peut être ajoutée dans description.
          ...(reason ? { description: `[ANNULÉE — ${reason}] ${evaluation.description || ''}` } : {}),
        },
      });
    });

    // ⭐ V1 audit — trace l'annulation/rejet avec son motif
    this.traceAudit(
      tenantId, (evaluation as any).academicYearId, 'GRADE_REJECT', id,
      { status: evaluation.status }, { status: 'CANCELLED', reason: reason ?? null }, undefined,
    );

    return updated;
  }
}
