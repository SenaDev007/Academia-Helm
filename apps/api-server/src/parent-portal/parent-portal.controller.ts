/**
 * ============================================================================
 * PARENT PORTAL — Controller
 * ============================================================================
 *
 * Endpoints pour le portail parent (sécurisés via JwtAuthGuard) :
 *   GET  /parent/children          — Liste des enfants du parent connecté
 *   GET  /parent/children/:id       — Détail d'un enfant (infos + assiduité + scolarité)
 *   GET  /parent/payments/:studentId — Paiements + solde d'un enfant (StudentAccount)
 *   GET  /parent/attendance/:studentId — Assiduité d'un enfant
 *   GET  /parent/today/:studentId   — Suivi journalier (présence + cours + devoirs)
 *   GET  /parent/homeworks/:studentId — Devoirs d'un enfant
 *   GET  /parent/cahier-journal/:classId — Cahier journal validé de la classe
 *   GET  /parent/weeks/:classId     — Liste des semaines avec cahier journal
 *   GET  /parent/results/:studentId — Bulletins/Résultats d'un enfant (ReportCard)
 *   GET  /parent/receipts/:paymentId — Infos d'un reçu de paiement (JSON)
 *
 * Sécurité :
 *   - @UseGuards(JwtAuthGuard) exige un token JWT valide
 *   - @CurrentUser() fournit l'utilisateur connecté (user.id = userId)
 *   - resolveGuardianId() convertit userId → guardianId (via userId / id
 *     direct / email — NB : users n'a PAS de colonne phone, login par email)
 *   - assertStudentBelongsToGuardian() vérifie que l'élève demandé est bien
 *     lié au parent connecté (via StudentGuardian) → évite l'usurpation.
 *     ⭐ 2026-12-14 FAIL-CLOSED : si le guardian ne peut PAS être résolu,
 *     l'accès est REFUSÉ (avant : vérification skipée « utile pour les
 *     tests » → tout utilisateur authentifié du tenant pouvait lire les
 *     notes/bulletins/examens nationaux de n'importe quel élève).
 *
 * Compatibilité descendante :
 *   - Le paramètre `parentId` query string reste accepté (fallback) pour
 *     ne pas casser les intégrations existantes qui l'envoient encore.
 *     Si `parentId` query est fourni et différent de user.id, on privilégie
 *     tout de même user.id (sécurité — on ignore le parentId query).
 * ============================================================================
 */

import {
  Controller, Get, Param, Query, Res, BadRequestException,
  NotFoundException, Logger, UseGuards, ForbiddenException,
} from '@nestjs/common';
import { PrismaService } from '../database/prisma.service';
import { StorageService } from '../common/services/storage.service';
import { TenantId } from '../common/decorators/tenant-id.decorator';
import { CurrentUser } from '../common/decorators/current-user.decorator';
import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { Response } from 'express';

@Controller('parent')
@UseGuards(JwtAuthGuard)
export class ParentPortalController {
  private readonly logger = new Logger(ParentPortalController.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly storage: StorageService, // ⭐ 2026-12-14 — PDF certificats
  ) {}

  /**
   * Résoudre l'ID du guardian depuis l'userId du parent connecté.
   * Le parent se connecte avec son User (email/téléphone), mais ses enfants
   * sont liés via la table student_guardians (guardianId).
   *
   * Pattern (même que resolveTeacherId) :
   *   1. Chercher guardian par userId (colonnes guardians.userId ← users.id)
   *   2. Vérifier si userId est déjà un guardianId (importation manuelle)
   *   3. Fallback : matcher par email (User.email = Guardian.email)
   *      — les parents se connectent par email (users.email @unique) ; la
   *      table users n'a pas de colonne phone (docblock historique corrigé).
   *   Résolution impossible → null (les assertions passent alors en
   *   FAIL-CLOSED : accès refusé).
   */
  private async resolveGuardianId(tenantId: string, userId: string): Promise<string | null> {
    // 1. ✅ NOUVEAU : Chercher par userId (comme teachers) — le pattern officiel
    const byUserId: any = await this.prisma.$queryRawUnsafe(
      `SELECT "id" FROM "guardians" WHERE "userId" = $1 AND "tenantId" = $2 LIMIT 1`,
      userId, tenantId,
    ).catch(() => []);
    if (byUserId && byUserId.length > 0) {
      this.logger.log(`✅ Guardian resolved via userId: ${userId.substring(0, 8)}... → guardian ${byUserId[0].id.substring(0, 8)}...`);
      return byUserId[0].id;
    }

    // 2. Vérifier si userId est déjà un guardianId (rare — un User peut avoir
    //    le même id qu'un Guardian si l'admin a fait une importation manuelle)
    const directGuardian: any = await this.prisma.$queryRawUnsafe(
      `SELECT "id" FROM "guardians" WHERE "id" = $1 AND "tenantId" = $2 LIMIT 1`,
      userId, tenantId,
    ).catch(() => []);
    if (directGuardian && directGuardian.length > 0) {
      this.logger.log(`✅ Guardian resolved via direct ID match`);
      return directGuardian[0].id;
    }

    // 3. Chercher par User → email → Guardian
    const user: any = await this.prisma.$queryRawUnsafe(
      `SELECT "email" FROM "users" WHERE "id" = $1 AND "tenantId" = $2 LIMIT 1`,
      userId, tenantId,
    ).catch(() => []);

    if (user && user.length > 0) {
      const u = user[0];
      if (u.email) {
        const guardianByEmail: any = await this.prisma.$queryRawUnsafe(
          `SELECT "id" FROM "guardians" WHERE "email" = $1 AND "tenantId" = $2 LIMIT 1`,
          u.email, tenantId,
        ).catch(() => []);
        if (guardianByEmail && guardianByEmail.length > 0) {
          this.logger.log(`✅ Guardian resolved via email match: ${u.email}`);

          // ✅ Auto-backfill: set userId on the guardian for future lookups
          await this.prisma.$executeRawUnsafe(
            `UPDATE "guardians" SET "userId" = $1 WHERE "id" = $2 AND "userId" IS NULL`,
            userId, guardianByEmail[0].id,
          ).catch(() => {});

          return guardianByEmail[0].id;
        }
      }
    }

    // 4. Résolution impossible — ⭐ 2026-12-14 : retourner null (et plus
    //    « userId en guise de guardianId ») : le getChildren ne trouvera de
    //    toute façon aucun enfant avec un guardianId fictif, et les
    //    assertions passent en FAIL-CLOSED (accès refusé) au lieu de skipper.
    this.logger.warn(`⚠️ Guardian not resolved via userId/id/email for user ${userId}`);
    return null;
  }

  /**
   * Vérifie qu'un studentId est bien lié au guardian du parent connecté.
   * Lève une ForbiddenException sinon → empêche l'accès aux données d'un
   * enfant qui n'appartient pas au parent.
   *
   * ⭐ 2026-12-14 — FAIL-CLOSED : si la résolution guardianId échoue, l'accès
   * est REFUSÉ (un parent réel a toujours un Guardian relié par userId ou
   * email — provisioning « Envoyer aux parents » + backfill email). L'ancien
   * mode « skip » laissait tout utilisateur authentifié du tenant lire les
   * données de n'importe quel élève (trou de sécurité).
   */
  private async assertStudentBelongsToGuardian(
    tenantId: string,
    userId: string,
    studentId: string,
  ): Promise<void> {
    const guardianId = await this.resolveGuardianId(tenantId, userId);
    if (!guardianId || guardianId === userId) {
      this.logger.warn(
        `assertStudentBelongsToGuardian: ACCÈS REFUSÉ — guardian non résolu pour user ${userId}`,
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
      this.logger.warn(
        `assertStudentBelongsToGuardian: ACCÈS REFUSÉ — user ${userId} (guardian ${guardianId}) a demandé studentId ${studentId} qui ne lui appartient pas`,
      );
      throw new ForbiddenException("Vous n'avez pas accès à cet élève");
    }
  }

  /**
   * Vérifie qu'un classId est bien la classe d'un des enfants du parent connecté.
   * Évite qu'un parent consulte le cahier journal d'une classe qui n'est pas
   * celle de son enfant.
   */
  private async assertClassBelongsToGuardian(
    tenantId: string,
    userId: string,
    classId: string,
    academicYearId: string,
  ): Promise<void> {
    const guardianId = await this.resolveGuardianId(tenantId, userId);
    if (!guardianId || guardianId === userId) {
      // ⭐ 2026-12-14 — FAIL-CLOSED (même règle que assertStudentBelongsToGuardian)
      this.logger.warn(
        `assertClassBelongsToGuardian: ACCÈS REFUSÉ — guardian non résolu pour user ${userId}`,
      );
      throw new ForbiddenException(
        "Aucun dossier parent n'est relié à votre compte — contactez l'établissement.",
      );
    }

    const link: any = await this.prisma.$queryRawUnsafe(
      `SELECT 1 FROM "student_guardians" sg
       INNER JOIN "student_enrollments" se ON se."studentId" = sg."studentId"
       WHERE sg."guardianId" = $1 AND sg."tenantId" = $2
       AND se."classId" = $3 AND se."academicYearId" = $4
       AND se."status" IN ('ACTIVE', 'ADMITTED', 'ENROLLED', 'CONFIRMED', 'RE_ENROLLED', 'PROMOTED', 'VALIDATED')
       LIMIT 1`,
      guardianId, tenantId, classId, academicYearId,
    ).catch(() => []);

    if (!link || link.length === 0) {
      this.logger.warn(
        `assertClassBelongsToGuardian: ACCÈS REFUSÉ — user ${userId} (guardian ${guardianId}) a demandé classId ${classId} qui ne correspond à aucun de ses enfants`,
      );
      throw new ForbiddenException("Vous n'avez pas accès à cette classe");
    }
  }

  /**
   * ⭐ 2026-12-14 — PISTE ANGLOPHONE : traduction code FR → code EN
   *    (même table que BilingualStructureService.GRADE_FR_TO_EN, dupliquée
   *    ici en local pour éviter une dépendance circulaire).
   *    Ex: 'CI' → 'P1', 'MAT1' → 'NUR1', 'CE1_A' → 'P3_A' (préfixe).
   */
  private static readonly GRADE_FR_TO_EN: Record<string, string> = {
    MAT1: 'NUR1',
    MAT2: 'NUR2',
    CI: 'P1',
    CP: 'P2',
    CE1: 'P3',
    CE2: 'P4',
    CM1: 'P5',
    CM2: 'P6',
  };

  private translateCodeFrToEn(code: string): string {
    if (!code) return '';
    const map = ParentPortalController.GRADE_FR_TO_EN;
    if (map[code]) return map[code];
    for (const [fr, en] of Object.entries(map)) {
      if (code.startsWith(fr)) return code.replace(fr, en);
    }
    return code;
  }

  /**
   * ⭐ 2026-12-14 — PISTE ANGLOPHONE : résolution de la section EN miroir
   *    d'une classe FR (écoles bilingues). Les enseignants anglophones sont
   *    affectés aux SECTIONS EN (Primary One = CI, etc. — cf.
   *    bilingual-structure.service autoCreateEnSectionForFrSection :
   *    language='EN', officialClassId → AcademicClass languageTrack='EN',
   *    code traduit CI→P1) : sans ce pont, le parent ne voit RIEN de la
   *    piste EN (enseignant, cahier journal, devoirs).
   *    Retourne null pour une école monolingue (aucune classe language='EN').
   */
  private async resolveEnSiblingClass(
    tenantId: string,
    classId: string,
  ): Promise<string | null> {
    try {
      const fr: any = await this.prisma.$queryRawUnsafe(
        `SELECT c."academicYearId", c."officialClassId", c."code" AS "secCode",
                ac."code" AS "acCode"
         FROM "classes" c
         LEFT JOIN "pedagogy_academic_classes" ac ON ac."id" = c."officialClassId"
         WHERE c."id" = $1 LIMIT 1`,
        classId,
      ).catch(() => []);
      if (!fr || fr.length === 0) return null;
      const { academicYearId, acCode, secCode } = fr[0];
      if (!academicYearId) return null;

      const enAcCode = this.translateCodeFrToEn(acCode || '');
      const enSecCode = this.translateCodeFrToEn(secCode || '');

      // Section EN miroir : section physique language='EN' liée à
      // l'AcademicClass EN (code traduit), ou code de section traduit.
      const en: any = await this.prisma.$queryRawUnsafe(
        `SELECT c2."id"
         FROM "classes" c2
         WHERE c2."tenantId" = $1 AND c2."academicYearId" = $2
           AND c2."language" = 'EN'
           AND ( c2."officialClassId" IN (
                   SELECT "id" FROM "pedagogy_academic_classes"
                   WHERE "tenantId" = $1 AND "academicYearId" = $2
                     AND "code" = $3 )
                 OR ($4::text <> '' AND c2."code" = $4) )
         LIMIT 1`,
        tenantId, academicYearId, enAcCode || '\u0000none', enSecCode,
      ).catch(() => []);
      return en?.[0]?.id || null;
    } catch {
      return null;
    }
  }

  /**
   * ⭐ 2026-12-14 — RÉSOLUTION DES ENSEIGNANTS PAR PISTE (écoles bilingues).
   * Miroir du pattern bulletins.controller.ts :1629-1760 :
   *   • FR = professeur principal (classes.mainTeacherId PAR SECTION →
   *     AcademicClass.mainTeacherId hérité) puis TCA avec assignedLanguages
   *     « FR »/null (ou matière de langue FR/null) ;
   *   • EN = TCA avec assignedLanguages contenant « EN » (ou matière EN),
   *     puis main teacher EN. null = école non bilingue ou aucun enseignant.
   * Le parent reçoit { teacher (FR, rétro-compatible), teacherEn }.
   */
  private async resolveClassTeachers(
    tenantId: string,
    academicYearId: string,
    classId: string,
  ): Promise<{ fr: any; en: any }> {
    const langOf = (v: any): string[] =>
      Array.isArray(v) ? v.filter((x) => typeof x === 'string') : [];
    const has = (langs: string[], code: string) =>
      langs.includes(code) || langs.length === 0; // null = héritage FR
    const shape = (r: any) => ({
      id: r.id,
      name: `${r.firstName} ${r.lastName}`.trim(),
      email: r.email,
      phone: r.phone,
      languages: langOf(r.assignedLanguages),
    });

    try {
      // 1. Professeur principal (PAR SECTION, LOT 217 → héritage AcademicClass).
      //    ⭐ PISTE ANGLOPHONE : les enseignants EN sont affectés à la SECTION
      //    EN miroir → on résout d'abord cette section puis on refait les deux
      //    requêtes pour elle (sinon teacherEn restait null).
      const fetchRows = async (cid: string) => {
        const mains: any = await this.prisma.$queryRawUnsafe(
          `SELECT t."id", t."firstName", t."lastName", t."email", t."phone",
                  t."assignedLanguages"
           FROM "classes" c
           LEFT JOIN "pedagogy_academic_classes" ac ON ac."id" = c."officialClassId"
           INNER JOIN "teachers" t ON t."id" = COALESCE(c."mainTeacherId", ac."mainTeacherId")
           WHERE c."id" = $1 LIMIT 2`,
          cid,
        ).catch(() => []);
        const tcas: any = await this.prisma.$queryRawUnsafe(
          `SELECT DISTINCT ON (t."id")
                  t."id", t."firstName", t."lastName", t."email", t."phone",
                  t."assignedLanguages", s."language" AS "subjectLanguage"
           FROM "teacher_class_assignments" tca
           INNER JOIN "teachers" t ON t."id" = tca."teacherId"
           LEFT JOIN "class_subjects" cs ON cs."id" = tca."classSubjectId"
           LEFT JOIN "subjects" s ON s."id" = cs."subjectId"
           WHERE tca."classId" = $1 LIMIT 60`,
          cid,
        ).catch(() => []);
        return {
          mainRows: (mains || []).map(shape),
          tcaRows: (tcas || []).map(shape),
          rawTcas: tcas || [],
        };
      };

      const pickFr = (r: { mainRows: any[]; tcaRows: any[] }): any =>
        r.mainRows.find((x: any) => has(x.languages, 'FR')) ||
        r.mainRows[0] ||
        r.tcaRows.find((x: any) =>
          (x.languages.includes('FR') || x.languages.length === 0)) ||
        r.tcaRows[0] ||
        null;

      const pickEn = (r: {
        mainRows: any[]; tcaRows: any[]; rawTcas: any[];
      }): any => {
        const enTcaSubject = r.rawTcas.find(
          (x: any) => x.subjectLanguage === 'EN',
        );
        return (
          r.tcaRows.find((x: any) => x.languages.includes('EN')) ||
          (enTcaSubject ? shape(enTcaSubject) : null) ||
          r.mainRows.find((x: any) => x.languages.includes('EN')) ||
          null
        );
      };

      const frRows = await fetchRows(classId);
      const fr = pickFr(frRows);

      // EN : d'abord la section miroir (source de vérité bilingue), puis en
      // repli legacy les affectations posées directement sur la classe FR.
      let en: any = null;
      const enClassId = await this.resolveEnSiblingClass(tenantId, classId);
      if (enClassId) {
        const enRows = await fetchRows(enClassId);
        en = pickEn(enRows);
      }
      if (!en) en = pickEn(frRows);

      return { fr: fr || null, en };
    } catch {
      return { fr: null, en: null };
    }
  }

  /**
   * ⭐ 2026-12-14 — Vérité financière par enfant : arriérés RÉELS
   * (Σ fee_arrears ouverts — même source que le module Paiement
   * /parent/finance/breakdown :564-579) + total des RÉDUCTIONS appliquées
   * (Σ fee_overrides : montant standard − montant personnalisé).
   */
  private async resolveFinanceTruth(
    tenantId: string,
    academicYearId: string,
    studentId: string,
  ): Promise<{ actualArrears: number; reductionTotal: number }> {
    try {
      const arrears: any = await this.prisma.$queryRawUnsafe(
        `SELECT COALESCE(SUM("balanceDue"), 0)::float as "total"
         FROM "fee_arrears"
         WHERE "studentId" = $1 AND "tenantId" = $2 AND "academicYearId" = $3
         AND "status" IN ('OPEN', 'PARTIALLY_PAID')`,
        studentId, tenantId, academicYearId,
      ).catch(() => []);
      const reductions: any = await this.prisma.$queryRawUnsafe(
        `SELECT COALESCE(SUM(GREATEST(fs."totalAmount" - fo."customAmount", 0)), 0)::float as "total"
         FROM "fee_overrides" fo
         JOIN "fee_structures" fs ON fs."id" = fo."feeStructureId"
         WHERE fo."studentId" = $1 AND fo."tenantId" = $2
         AND fo."customAmount" < fs."totalAmount"`,
        studentId, tenantId,
      ).catch(() => []);
      return {
        actualArrears: Number(arrears?.[0]?.total) || 0,
        reductionTotal: Number(reductions?.[0]?.total) || 0,
      };
    } catch {
      return { actualArrears: 0, reductionTotal: 0 };
    }
  }

  /**
   * GET /parent/children?academicYearId=Y
   * Liste des enfants liés au parent connecté + solde scolarité.
   *
   * (Le paramètre `parentId` est ignoré — on utilise toujours l'utilisateur
   * connecté via @CurrentUser pour des raisons de sécurité.)
   */
  @Get('children')
  async getChildren(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Query('parentId') _legacyParentId: string, // ignoré, conservé pour compat
    @Query('academicYearId') academicYearId: string,
  ) {
    const userId = user?.id;
    if (!userId) throw new BadRequestException('Utilisateur non authentifié');

    const guardianId = await this.resolveGuardianId(tenantId, userId);

    // ⭐ 2026-12-14 — mode bilingue de l'école (SettingsBilingual.isEnabled)
    //    exposé à chaque enfant : les UIs parent (web + mobile) l'utilisent
    //    pour afficher l'espace/les sections de la piste anglophone.
    const bilingualRow: any = await this.prisma.$queryRawUnsafe(
      `SELECT "isEnabled" FROM "settings_bilingual" WHERE "tenantId" = $1 LIMIT 1`,
      tenantId,
    ).catch(() => []);
    const bilingualEnabled = !!(bilingualRow?.[0]?.isEnabled);

    // Récupérer les élèves liés à ce guardian
    // ⭐ FIX 2026-12-14 — gender normalisé en sortie ('M'/'F'/'MASCULIN'/… →
    //    'MALE'/'FEMALE') : le web (child.gender === 'MALE' ? 'Garçon' : 'Fille')
    //    et le mobile affichent ainsi TOUJOURS le bon genre.
    const children: any = await this.prisma.$queryRawUnsafe(
      `SELECT s."id", s."firstName", s."lastName",
              CASE
                WHEN UPPER(REPLACE(REPLACE(s."gender", 'É', 'E'), 'Ç', 'C'))
                     IN ('MALE','M','MASCULIN','HOMME','GARCON','GARÇON') THEN 'MALE'
                WHEN UPPER(REPLACE(REPLACE(s."gender", 'É', 'E'), 'Ç', 'C'))
                     IN ('FEMALE','F','FEMININ','FÉMININ','FEMME','FILLE') THEN 'FEMALE'
                ELSE s."gender"
              END as "gender",
              s."matricule",
              s."dateOfBirth", s."photoUrl",
              se."classId", c."name" as "className",
              se."academicClassId", ac."name" as "academicClassName",
              sl."name" as "levelName", sl."code" as "levelCode",
              se."status" as "enrollmentStatus",
              sg."relationship", sg."isPrimary"
       FROM "students" s
       INNER JOIN "student_enrollments" se ON se."studentId" = s."id"
       INNER JOIN "student_guardians" sg ON sg."studentId" = s."id"
       LEFT JOIN "classes" c ON c."id" = se."classId"
       LEFT JOIN "pedagogy_academic_classes" ac ON ac."id" = se."academicClassId"
       LEFT JOIN "school_levels" sl ON sl."id" = se."schoolLevelId"
       WHERE s."tenantId" = $1
       AND se."academicYearId" = $2
       AND se."status" IN ('ACTIVE', 'ADMITTED', 'ENROLLED', 'CONFIRMED', 'RE_ENROLLED', 'PROMOTED', 'VALIDATED')
       AND sg."guardianId" = $3
       ORDER BY s."lastName", s."firstName"`,
      tenantId, academicYearId, guardianId,
    ).catch(() => []);

    // Enrichir avec le solde scolarité (StudentAccount) + vérité financière
    // (arriérés réels + réductions) + enseignants FR/EN (écoles bilingues).
    const enriched = await Promise.all(
      (children || []).map(async (child: any) => {
        const account: any = await this.prisma.$queryRawUnsafe(
          `SELECT "id", "totalDue", "totalPaid", "balance", "arrearsAmount", "status"
           FROM "student_accounts"
           WHERE "studentId" = $1 AND "tenantId" = $2 AND "academicYearId" = $3
           LIMIT 1`,
          child.id, tenantId, academicYearId,
        ).catch(() => []);

        const acc = account && account.length > 0 ? account[0] : null;

        // ⭐ 2026-12-14 — enseignants PAR PISTE (FR + EN si bilingue) :
        //    prof principal réel (LOT 217) puis affectations filtrées par
        //    assignedLanguages — plus de LIMIT 1 arbitraire.
        const { fr, en } = child.classId
          ? await this.resolveClassTeachers(tenantId, academicYearId, child.classId)
          : { fr: null, en: null };

        // Vérité financière (miroir du module Paiement : actualArrears).
        const financeTruth = await this.resolveFinanceTruth(
          tenantId, academicYearId, child.id,
        );

        return {
          ...child,
          teacher: fr,
          teacherEn: en,
          bilingualEnabled,
          account: acc
            ? {
                ...acc,
                actualArrears: financeTruth.actualArrears,
                reductionTotal: financeTruth.reductionTotal,
              }
            : {
                totalDue: 0,
                totalPaid: 0,
                balance: 0,
                arrearsAmount: 0,
                actualArrears: 0,
                reductionTotal: 0,
                status: 'N/A',
              },
        };
      }),
    );

    return enriched;
  }

  /**
   * GET /parent/children/:studentId?academicYearId=Y
   * Détail d'un enfant : infos + effectifs classe + assiduité + enseignant + solde.
   */
  @Get('children/:studentId')
  async getChildDetail(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Param('studentId') studentId: string,
    @Query('academicYearId') academicYearId: string,
  ) {
    // Vérifier que l'élève appartient bien au parent connecté
    await this.assertStudentBelongsToGuardian(tenantId, user?.id, studentId);

    // Infos élève
    // ⭐ FIX 2026-12-14 — gender normalisé en sortie (même CASE que la liste).
    const students: any = await this.prisma.$queryRawUnsafe(
      `SELECT s."id", s."firstName", s."lastName",
              CASE
                WHEN UPPER(REPLACE(REPLACE(s."gender", 'É', 'E'), 'Ç', 'C'))
                     IN ('MALE','M','MASCULIN','HOMME','GARCON','GARÇON') THEN 'MALE'
                WHEN UPPER(REPLACE(REPLACE(s."gender", 'É', 'E'), 'Ç', 'C'))
                     IN ('FEMALE','F','FEMININ','FÉMININ','FEMME','FILLE') THEN 'FEMALE'
                ELSE s."gender"
              END as "gender",
              s."matricule",
              s."dateOfBirth", s."photoUrl", s."placeOfBirth",
              se."classId", c."name" as "className",
              sl."name" as "levelName", sl."code" as "levelCode",
              se."status" as "enrollmentStatus"
       FROM "students" s
       INNER JOIN "student_enrollments" se ON se."studentId" = s."id"
       LEFT JOIN "classes" c ON c."id" = se."classId"
       LEFT JOIN "school_levels" sl ON sl."id" = se."schoolLevelId"
       WHERE s."id" = $1 AND s."tenantId" = $2
       AND se."academicYearId" = $3 LIMIT 1`,
      studentId, tenantId, academicYearId,
    );

    if (!students || students.length === 0) {
      throw new NotFoundException('Élève non trouvé');
    }
    const student = students[0];

    // Effectifs de la classe
    // ⭐ FIX 2026-12-14 — « zéro fille, zéro garçon » : les élèves inscrits via
    //    le formulaire d'admission web portent gender='M'/'F' (AdmissionForm.tsx),
    //    d'autres flux écrivent 'MALE'/'FEMALE' (enum backend) ou les libellés
    //    FR ('MASCULIN'/'FEMININ', 'HOMME'/'FEMME', 'GARÇON'/'FILLE').
    //    Le comptage historique ne reconnaissait que MALE/FEMALE → 0 partout.
    //    On compte désormais TOUTES les variantes (insensible à la casse/accents).
    //    ⚠️ Ajout du statut 'CONFIRMED' (aligné sur getChildren — il manquait).
    let classStats: any = null;
    if (student.classId) {
      const stats: any = await this.prisma.$queryRawUnsafe(
        `SELECT COUNT(*)::int as "total",
           COUNT(CASE WHEN UPPER(REPLACE(REPLACE(s."gender", 'É', 'E'), 'Ç', 'C'))
                      IN ('MALE','M','MASCULIN','HOMME','GARCON','GARÇON')
                      THEN 1 END)::int as "boys",
           COUNT(CASE WHEN UPPER(REPLACE(REPLACE(s."gender", 'É', 'E'), 'Ç', 'C'))
                      IN ('FEMALE','F','FEMININ','FÉMININ','FEMME','FILLE')
                      THEN 1 END)::int as "girls"
         FROM "student_enrollments" se
         INNER JOIN "students" s ON s."id" = se."studentId"
         WHERE se."classId" = $1 AND se."academicYearId" = $2
         AND se."status" IN ('ACTIVE', 'ADMITTED', 'ENROLLED', 'CONFIRMED', 'RE_ENROLLED', 'PROMOTED', 'VALIDATED')`,
        student.classId, academicYearId,
      ).catch(() => []);
      classStats = stats?.[0] || null;
    }

    // ⭐ 2026-12-14 — Enseignants PAR PISTE (FR + EN si école bilingue) :
    //    prof principal réel (mainTeacherId LOT 217) + affectations filtrées
    //    par assignedLanguages — le parent voit les DEUX pistes.
    const { fr, en } = student.classId
      ? await this.resolveClassTeachers(tenantId, academicYearId, student.classId)
      : { fr: null, en: null };

    // Résumé assiduité (ce mois)
    const attendance: any = await this.prisma.$queryRawUnsafe(
      `SELECT COUNT(*)::int as "totalDays",
         COUNT(CASE WHEN "status" = 'PRESENT' THEN 1 END)::int as "present",
         COUNT(CASE WHEN "status" = 'ABSENT' THEN 1 END)::int as "absent",
         COUNT(CASE WHEN "status" = 'LATE' THEN 1 END)::int as "late"
       FROM "attendance_records"
       WHERE "studentId" = $1 AND "tenantId" = $2
       AND "date" >= date_trunc('month', CURRENT_DATE)`,
      studentId, tenantId,
    ).catch(() => []);

    // Solde scolarité (StudentAccount) + vérité financière (arriérés réels
    // fee_arrears + total des réductions fee_overrides — miroir module Paiement).
    const account: any = await this.prisma.$queryRawUnsafe(
      `SELECT "id", "totalDue", "totalPaid", "balance", "arrearsAmount", "status"
       FROM "student_accounts"
       WHERE "studentId" = $1 AND "tenantId" = $2 AND "academicYearId" = $3
       LIMIT 1`,
      studentId, tenantId, academicYearId,
    ).catch(() => []);
    const financeTruth = await this.resolveFinanceTruth(
      tenantId, academicYearId, studentId,
    );
    const accRow = account?.[0] || {
      totalDue: 0, totalPaid: 0, balance: 0, arrearsAmount: 0, status: 'N/A',
    };

    return {
      ...student,
      classStats,
      teacher: fr,
      teacherEn: en,
      attendance: attendance?.[0] || { totalDays: 0, present: 0, absent: 0, late: 0 },
      account: {
        ...accRow,
        actualArrears: financeTruth.actualArrears,
        reductionTotal: financeTruth.reductionTotal,
      },
    };
  }

  /**
   * GET /parent/payments/:studentId?academicYearId=Y
   * Solde + historique paiements (depuis StudentAccount + FinanceTransaction).
   */
  @Get('payments/:studentId')
  async getPayments(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Param('studentId') studentId: string,
    @Query('academicYearId') academicYearId: string,
  ) {
    if (!academicYearId) throw new BadRequestException('academicYearId est requis');
    await this.assertStudentBelongsToGuardian(tenantId, user?.id, studentId);

    // Solde depuis StudentAccount
    const account: any = await this.prisma.$queryRawUnsafe(
      `SELECT "id", "totalDue", "totalPaid", "balance", "arrearsAmount", "status"
       FROM "student_accounts"
       WHERE "studentId" = $1 AND "tenantId" = $2 AND "academicYearId" = $3
       LIMIT 1`,
      studentId, tenantId, academicYearId,
    ).catch(() => []);

    const acc = account?.[0] || { totalDue: 0, totalPaid: 0, balance: 0, arrearsAmount: 0, status: 'N/A' };

    // Historique des paiements (FinanceTransaction)
    // ⚠️ FIX: finance_transactions n'a PAS de colonne studentId — seulement studentAccountId.
    // On join via student_accounts pour filtrer par studentId.
    const transactions: any = await this.prisma.$queryRawUnsafe(
      `SELECT ft."id", ft."amount", ft."createdAt", ft."paymentMethod",
              ft."receiptNumber", ft."reference", ft."notes", ft."type"
       FROM "finance_transactions" ft
       INNER JOIN "student_accounts" sa ON sa."id" = ft."studentAccountId"
       WHERE sa."studentId" = $1 AND ft."tenantId" = $2
       AND ft."type" = 'PAYMENT'
       ORDER BY ft."createdAt" DESC LIMIT 50`,
      studentId, tenantId,
    ).catch(() => []);

    // Fallback : anciens paiements (table payments)
    const legacyPayments: any = await this.prisma.$queryRawUnsafe(
      `SELECT p."id", p."amount", p."paymentDate", p."paymentMethod",
              p."receiptNumber", p."reference", p."status", p."notes",
              p."createdAt", p."transactionType"
       FROM "payments" p
       WHERE p."studentId" = $1 AND p."tenantId" = $2
       AND p."status" = 'completed'
       ORDER BY p."paymentDate" DESC LIMIT 50`,
      studentId, tenantId,
    ).catch(() => []);

    return {
      totalDue: acc.totalDue || 0,
      totalPaid: acc.totalPaid || 0,
      totalRemaining: acc.balance || 0,
      arrears: acc.arrearsAmount || 0,
      status: acc.status || 'N/A',
      transactions: transactions || [],
      legacyPayments: legacyPayments || [],
    };
  }

  /**
   * GET /parent/finance/:studentId/breakdown?academicYearId=Y
   *
   * Détail financier complet d'un enfant pour le parent connecté :
   *   - Frais d'inscription ou réinscription (selon enrollmentType NEW/REPEAT)
   *   - Frais de scolarité (avec override/personnalisation si applicable)
   *   - Autres frais (cantine, examen, transport...)
   *   - Réductions appliquées (motif, montant original, montant personnalisé)
   *   - Arriérés par année scolaire (année + montant restant)
   *   - Total dû, total payé, restant à payer
   *   - Transactions récentes (50 dernières)
   *
   * Sécurité : assertStudentBelongsToGuardian() vérifie que l'élève
   * appartient bien au parent connecté.
   */
  @Get('finance/:studentId/breakdown')
  async getFinanceBreakdown(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Param('studentId') studentId: string,
    @Query('academicYearId') academicYearId: string,
  ) {
    if (!academicYearId) throw new BadRequestException('academicYearId est requis');
    await this.assertStudentBelongsToGuardian(tenantId, user?.id, studentId);

    // 1. StudentAccount
    const accountRows: any = await this.prisma.$queryRawUnsafe(
      `SELECT "id", "totalDue", "totalPaid", "balance", "arrearsAmount",
              "carriedArrears", "status", "isBlocked"
       FROM "student_accounts"
       WHERE "studentId" = $1 AND "tenantId" = $2 AND "academicYearId" = $3
       LIMIT 1`,
      studentId, tenantId, academicYearId,
    ).catch(() => []);
    const account = accountRows?.[0] || null;

    if (!account) {
      return {
        hasAccount: false,
        enrollmentType: null,
        breakdowns: [],
        overrides: [],
        feeArrears: [],
        transactions: [],
        totals: { totalDue: 0, totalPaid: 0, balance: 0, arrearsAmount: 0, carriedArrears: 0 },
      };
    }

    // 2. Enrollment type (NEW vs REPEAT) pour distinguer inscription/réinscription
    const enrollmentRows: any = await this.prisma.$queryRawUnsafe(
      `SELECT "enrollmentType", "isNewStudent"
       FROM "student_enrollments"
       WHERE "studentId" = $1 AND "tenantId" = $2 AND "academicYearId" = $3
       LIMIT 1`,
      studentId, tenantId, academicYearId,
    ).catch(() => []);
    const enrollment = enrollmentRows?.[0] || {};
    const enrollmentType = enrollment.enrollmentType || 'NEW';
    const isNewStudent = enrollment.isNewStudent ?? (enrollmentType === 'NEW');

    // 3. AccountBreakdowns avec FeeStructure + Override
    // ⚠️ account_breakdowns n'a PAS de tenantId — le tenant est sur student_accounts
    // ✅ On récupère fs."totalAmount" (montant STANDARD de la classe/niveau) pour
    // comparer avec fo."customAmount" (montant personnalisé) et détecter l'override.
    // ab."initialAmount" est déjà le montant APRÈS override (calculé à la création).
    const breakdowns: any = await this.prisma.$queryRawUnsafe(
      `SELECT ab."id", ab."initialAmount", ab."adjustedAmount", ab."paidAmount",
              ab."remainingAmount",
              fs."id" as "feeStructureId", fs."name" as "feeName",
              fs."feeType", fs."customFeeTypeLabel", fs."isMandatory", fs."isActive",
              fs."totalAmount" as "standardAmount",
              fo."customAmount" as "overrideCustomAmount", fo."reason" as "overrideReason"
       FROM "account_breakdowns" ab
       INNER JOIN "fee_structures" fs ON fs."id" = ab."feeStructureId"
       LEFT JOIN "fee_overrides" fo ON fo."feeStructureId" = fs."id" AND fo."studentId" = $1
       WHERE ab."studentAccountId" = $2
       ORDER BY
         CASE fs."feeType"
           WHEN 'INSCRIPTION' THEN 1
           WHEN 'REINSCRIPTION' THEN 2
           WHEN 'TUITION' THEN 3
           WHEN 'CANTEEN' THEN 4
           WHEN 'EXAMEN' THEN 5
           ELSE 6
         END`,
      studentId, account.id,
    ).catch(() => []);

    // 4. FeeArrears (arriérés par année)
    const feeArrears: any = await this.prisma.$queryRawUnsafe(
      `SELECT fa."id", fa."academicYearId", fa."totalDue", fa."totalPaid",
              fa."balanceDue", fa."status", fa."notes",
              ay."name" as "academicYearName", ay."label" as "academicYearLabel"
       FROM "fee_arrears" fa
       LEFT JOIN "academic_years" ay ON ay."id" = fa."academicYearId"
       WHERE fa."studentId" = $1 AND fa."tenantId" = $2
       AND fa."status" IN ('OPEN', 'PARTIALLY_PAID')
       AND fa."balanceDue" > 0
       ORDER BY ay."startDate" DESC`,
      studentId, tenantId,
    ).catch(() => []);

    const actualArrears = (feeArrears || []).reduce(
      (sum: number, a: any) => sum + Number(a.balanceDue || 0), 0,
    );

    // 5. Transactions récentes
    const transactions: any = await this.prisma.$queryRawUnsafe(
      `SELECT ft."id", ft."amount", ft."createdAt", ft."paymentMethod",
              ft."receiptNumber", ft."reference", ft."notes", ft."type"
       FROM "finance_transactions" ft
       WHERE ft."studentAccountId" = $1 AND ft."tenantId" = $2
       AND ft."type" = 'PAYMENT'
       ORDER BY ft."createdAt" DESC LIMIT 50`,
      account.id, tenantId,
    ).catch(() => []);

    // 6. Formater les breakdowns pour le frontend
    // ✅ Détection d'override : comparer le montant STANDARD (fs.totalAmount) avec
    // le montant PERSONNALISÉ (fo.customAmount). Si ils diffèrent → override actif.
    // ab.initialAmount/adjustedAmount sont déjà le montant après override.
    const formattedBreakdowns = (breakdowns || []).map((b: any) => {
      const standardAmount = Number(b.standardAmount || 0);
      const overrideCustomAmount = b.overrideCustomAmount ? Number(b.overrideCustomAmount) : null;
      const hasOverride = overrideCustomAmount !== null && overrideCustomAmount !== standardAmount;
      const reductionAmount = hasOverride ? standardAmount - overrideCustomAmount : 0;
      const reductionPercentage = hasOverride && standardAmount > 0
        ? Math.round((reductionAmount / standardAmount) * 100)
        : 0;
      const feeTypeLabel = this.getFeeTypeLabel(b.feeType, enrollmentType);
      return {
        id: b.id,
        feeStructureId: b.feeStructureId,
        feeName: b.feeName,
        feeType: b.feeType,
        feeTypeLabel,
        customFeeTypeLabel: b.customFeeTypeLabel,
        isMandatory: b.isMandatory,
        // Montant standard de la classe/niveau (avant personnalisation)
        standardAmount,
        // Montant après personnalisation (ce que l'élève doit réellement)
        adjustedAmount: Number(b.adjustedAmount),
        paidAmount: Number(b.paidAmount),
        remainingAmount: Number(b.remainingAmount),
        // Personnalisation / Override
        hasOverride,
        overrideCustomAmount: hasOverride ? overrideCustomAmount : null,
        overrideReason: b.overrideReason || null,
        reductionAmount: hasOverride ? reductionAmount : 0,
        reductionPercentage: hasOverride ? reductionPercentage : 0,
        isPersonalized: hasOverride,
      };
    });

    return {
      hasAccount: true,
      accountId: account.id,
      enrollmentType,
      isNewStudent,
      breakdowns: formattedBreakdowns,
      feeArrears: (feeArrears || []).map((a: any) => ({
        id: a.id,
        academicYearId: a.academicYearId,
        academicYearName: a.academicYearName || a.academicYearLabel || 'Année précédente',
        totalDue: Number(a.totalDue),
        totalPaid: Number(a.totalPaid),
        balanceDue: Number(a.balanceDue),
        status: a.status,
        notes: a.notes,
      })),
      actualArrears,
      transactions: (transactions || []).map((t: any) => ({
        id: t.id,
        amount: Number(t.amount),
        date: t.createdAt,
        paymentMethod: t.paymentMethod,
        receiptNumber: t.receiptNumber,
        reference: t.reference,
        notes: t.notes,
      })),
      totals: {
        totalDue: Number(account.totalDue),
        totalPaid: Number(account.totalPaid),
        balance: Number(account.balance),
        arrearsAmount: Number(account.arrearsAmount),
        carriedArrears: Number(account.carriedArrears || 0),
        status: account.status,
        isBlocked: account.isBlocked,
      },
    };
  }

  /** Convertit le FeeType en label lisible, en tenant compte du type d'élève. */
  private getFeeTypeLabel(feeType: string, enrollmentType: string): string {
    switch (feeType) {
      case 'INSCRIPTION':
        return enrollmentType === 'NEW' ? "Frais d'inscription" : 'Frais de réinscription';
      case 'REINSCRIPTION':
        return 'Frais de réinscription';
      case 'TUITION':
        return 'Scolarité';
      case 'CANTEEN':
        return 'Cantine';
      case 'EXAMEN':
        return "Frais d'examen";
      case 'OTHER':
        return 'Autre frais';
      default:
        return feeType;
    }
  }

  /**
   * GET /parent/attendance/:studentId?month=YYYY-MM|YYYY-MM-DD&academicYearId=Y
   * Assiduité d'un enfant par mois — OU par année scolaire complète.
   *
   * ⭐ FIX 2026-12-14 — « erreur du serveur » côté mobile :
   *   1. Le cast `$3::date` échouait sur 'YYYY-MM' selon la locale/datestyle du
   *      serveur → 500 systématique dès que `month=` était fourni (le web ne
   *      l'envoie jamais). Le mois est désormais normalisé en 'YYYY-MM-01'
   *      côté serveur AVANT tout cast.
   *   2. Nouveau mode `academicYearId=` → renvoie TOUTE l'année scolaire
   *      (vue trimestres/mois du web — page attendance auto-générée).
   */
  @Get('attendance/:studentId')
  async getAttendance(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Param('studentId') studentId: string,
    @Query('month') monthStr?: string,
    @Query('academicYearId') academicYearId?: string,
  ) {
    await this.assertStudentBelongsToGuardian(tenantId, user?.id, studentId);

    // ⭐ 2026-12-14 — pistes : l'enregistreur de chaque journée est exposé
    //    (nom + assignedLanguages) pour que les UIs parent des écoles
    //    bilingues puissent présenter l'assiduité par piste FR/EN.
    let query = `SELECT ar."date", ar."status", ar."notes",
                        ar."recordedBy",
                        rt."firstName" AS "recorderFirstName",
                        rt."lastName" AS "recorderLastName",
                        rt."assignedLanguages" AS "recorderLanguages"
                 FROM "attendance_records" ar
                 LEFT JOIN "users" u ON u."id" = ar."recordedBy"
                 LEFT JOIN "teachers" rt ON rt."userId" = u."id"
                 WHERE ar."studentId" = $1 AND ar."tenantId" = $2`;
    const params: any[] = [studentId, tenantId];

    // Mode 1 — année scolaire complète (vue trimestres du web + mobile).
    if (academicYearId && academicYearId.trim()) {
      params.push(academicYearId.trim());
      const n = params.length;
      query += ` AND ar."academicYearId" = $${n}`;
      query += ` ORDER BY ar."date" DESC LIMIT 500`;
    } else if (monthStr && monthStr.trim()) {
      // ⭐ Normalisation défensive : 'YYYY-MM' → 'YYYY-MM-01', 'YYYYMM' →
      //    'YYYY-MM-01' — le cast ::date ne peut plus échouer.
      let month = monthStr.trim();
      const m = /^(\d{4})-(\d{2})$/.exec(month);
      if (m) {
        month = `${m[1]}-${m[2]}-01`;
      } else if (/^\d{6}$/.test(month)) {
        month = `${month.substring(0, 4)}-${month.substring(4, 6)}-01`;
      }
      params.push(month);
      const n = params.length;
      query += ` AND date_trunc('month', ar."date") = date_trunc('month', $${n}::date)`;
      query += ` ORDER BY ar."date" DESC LIMIT 200`;
    } else {
      query += ` AND ar."date" >= date_trunc('month', CURRENT_DATE)`;
      query += ` ORDER BY ar."date" DESC LIMIT 100`;
    }

    return this.prisma.$queryRawUnsafe(query, ...params);
  }

  /**
   * GET /parent/today/:studentId?academicYearId=Y
   * Suivi journalier : présence du jour + cours déroulés + devoirs donnés.
   */
  @Get('today/:studentId')
  async getTodaySummary(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Param('studentId') studentId: string,
    @Query('academicYearId') academicYearId: string,
  ) {
    await this.assertStudentBelongsToGuardian(tenantId, user?.id, studentId);

    const today = new Date().toISOString().split('T')[0];

    // 1. Présence du jour
    const attendance: any = await this.prisma.$queryRawUnsafe(
      `SELECT "status", "notes"
       FROM "attendance_records"
       WHERE "studentId" = $1 AND "tenantId" = $2 AND "date" = $3::date
       LIMIT 1`,
      studentId, tenantId, today,
    ).catch(() => []);

    // 2. Récupérer le classId de l'élève
    const enrollment: any = await this.prisma.$queryRawUnsafe(
      `SELECT se."classId", c."name" as "className"
       FROM "student_enrollments" se
       LEFT JOIN "classes" c ON c."id" = se."classId"
       WHERE se."studentId" = $1 AND se."tenantId" = $2
       AND se."academicYearId" = $3 LIMIT 1`,
      studentId, tenantId, academicYearId,
    ).catch(() => []);

    const classId = enrollment?.[0]?.classId || null;
    const className = enrollment?.[0]?.className || '—';

    // ⭐ PISTE ANGLOPHONE — les devoirs/journaux EN sont posés sur la section
    //    miroir (language='EN') : on interroge les DEUX classes.
    let trackClassIds: string[] = classId ? [classId] : [];
    if (classId) {
      const enClassId = await this.resolveEnSiblingClass(tenantId, classId);
      if (enClassId) trackClassIds.push(enClassId);
    }

    // 3. Cahier journal du jour (entries JSON) — FR en principal, les deux
    //    pistes exposées via journals[] (écoles bilingues).
    let cahierJournal: any = null;
    let journals: any[] = [];
    if (trackClassIds.length > 0) {
      // Calculer le lundi de la semaine
      const now = new Date();
      const day = now.getDay();
      const diff = day === 0 ? -6 : 1 - day;
      const monday = new Date(now);
      monday.setDate(now.getDate() + diff);
      const weekStart = monday.toISOString().split('T')[0];

      const cj: any = await this.prisma.$queryRawUnsafe(
        `SELECT cj."entries", cj."observations", cj."status",
                c."language" AS "classLanguage"
         FROM "cahier_journal_entries" cj
         LEFT JOIN "classes" c ON c."id" = cj."classId"
         WHERE cj."tenantId" = $1 AND cj."classId" = ANY($2::text[])
         AND cj."weekStartDate" = $3::date LIMIT 2`,
        tenantId, trackClassIds, weekStart,
      ).catch(() => []);

      const trackOfRow = (r: any): string =>
        r.classLanguage === 'EN' || r.classLanguage === 'FR'
          ? r.classLanguage
          : 'FR';
      const dayNames = ['dimanche', 'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi'];
      const todayKey = dayNames[now.getDay()];
      const parseEntries = (raw: any) => {
        let entries = raw;
        if (typeof entries === 'string') {
          try { entries = JSON.parse(entries); } catch { entries = {}; }
        }
        return entries ?? {};
      };

      journals = (cj || []).map((row: any) => ({
        track: trackOfRow(row),
        todayEntries: parseEntries(row.entries)[todayKey] || {},
        status: row.status,
        observations: row.observations,
      }));

      const mainRow =
        (cj || []).find((r: any) => trackOfRow(r) === 'FR') || (cj || [])[0];
      if (mainRow) {
        cahierJournal = {
          todayEntries: parseEntries(mainRow.entries)[todayKey] || {},
          status: mainRow.status,
          observations: mainRow.observations,
        };
      }
    }

    // 4. Devoirs donnés (HomeworkEntry) — les DEUX pistes (FR + EN miroir),
    //    avec la langue de la matière (le filtrage UI est déjà parité).
    let homeworks: any[] = [];
    if (trackClassIds.length > 0) {
      homeworks = await this.prisma.$queryRawUnsafe(
        `SELECT h."id", h."title", h."description", h."dueDate", h."maxScore",
                s."name" as "subjectName", s."language" as "subjectLanguage"
         FROM "homework_entries" h
         LEFT JOIN "subjects" s ON s."id" = h."subjectId"
         WHERE h."tenantId" = $1 AND h."classId" = ANY($2::text[])
         AND h."academicYearId" = $3
         AND h."dueDate" >= CURRENT_DATE
         ORDER BY h."dueDate" ASC LIMIT 20`,
        tenantId, trackClassIds, academicYearId,
      ).catch(() => []);

      // Statut de chaque devoir pour cet élève
      if (homeworks.length > 0) {
        const hwIds = homeworks.map((h: any) => h.id);
        const taskStatus: any = await this.prisma.$queryRawUnsafe(
          `SELECT "homeworkEntryId", "status", "score", "appreciation", "observation"
           FROM "pedagogical_task_students"
           WHERE "studentId" = $1 AND "homeworkEntryId" = ANY($2::text[])`,
          studentId, hwIds,
        ).catch(() => []);

        const statusMap = new Map<string, any>();
        for (const t of (taskStatus || [])) {
          statusMap.set(t.homeworkEntryId, t);
        }
        homeworks = homeworks.map((h: any) => ({
          ...h,
          taskStatus: statusMap.get(h.id) || null,
        }));
      }
    }

    return {
      date: today,
      attendance: attendance?.[0] || null,
      className,
      cahierJournal,
      // ⭐ PISTE ANGLOPHONE — journaux par piste (FR principal rétro-compat.)
      journals,
      homeworks,
    };
  }

  /**
   * GET /parent/homeworks/:studentId?academicYearId=Y
   * Tous les devoirs d'un enfant (avec statut).
   */
  @Get('homeworks/:studentId')
  async getHomeworks(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Param('studentId') studentId: string,
    @Query('academicYearId') academicYearId: string,
    @Query('taskType') taskType?: string,
    @Query('from') from?: string,
    @Query('to') to?: string,
  ) {
    await this.assertStudentBelongsToGuardian(tenantId, user?.id, studentId);

    // Récupérer le classId
    const enrollment: any = await this.prisma.$queryRawUnsafe(
      `SELECT se."classId"
       FROM "student_enrollments" se
       WHERE se."studentId" = $1 AND se."tenantId" = $2
       AND se."academicYearId" = $3 LIMIT 1`,
      studentId, tenantId, academicYearId,
    ).catch(() => []);

    if (!enrollment || enrollment.length === 0) return [];

    const classId = enrollment[0].classId;
    if (!classId) return [];

    // ⭐ PISTE ANGLOPHONE — devoirs posés sur la section EN miroir aussi.
    const trackClassIds: string[] = [classId];
    const enClassId = await this.resolveEnSiblingClass(tenantId, classId);
    if (enClassId) trackClassIds.push(enClassId);

    // ⭐ Étendre le SELECT pour inclure tous les champs ajoutés par la refonte Travaux & Suivi :
    //    taskType, status, presentationDate, attachments, observations, lessonPlanId
    //    + filtre optionnel par taskType (HOMEWORK | RESEARCH | LESSON | RECITATION | PRACTICAL | PROJECT)
    //    + filtre optionnel par plage de dates (from / to — format YYYY-MM-DD)
    let sql = `
      SELECT h."id", h."title", h."description", h."dueDate", h."maxScore",
             h."createdAt", h."taskType", h."status" AS "hwStatus",
             h."presentationDate", h."attachments", h."observations",
             h."lessonPlanId",
             s."name" AS "subjectName", s."code" AS "subjectCode",
             s."language" AS "subjectLanguage",
             c."name" AS "className", c."language" AS "classLanguage"
      FROM "homework_entries" h
      LEFT JOIN "subjects" s ON s."id" = h."subjectId"
      LEFT JOIN "classes" c ON c."id" = h."classId"
      WHERE h."tenantId" = $1 AND h."classId" = ANY($2::text[])
      AND h."academicYearId" = $3
    `;
    const params: any[] = [tenantId, trackClassIds, academicYearId];
    let paramIdx = 4;

    if (taskType) {
      sql += ` AND h."taskType" = $${paramIdx++}`;
      params.push(taskType);
    }
    if (from) {
      sql += ` AND h."dueDate" >= $${paramIdx++}`;
      params.push(new Date(from));
    }
    if (to) {
      sql += ` AND h."dueDate" <= $${paramIdx++}`;
      params.push(new Date(to));
    }
    sql += ` ORDER BY h."dueDate" DESC LIMIT 80`;

    const homeworks: any = await this.prisma.$queryRawUnsafe(sql, ...params).catch(() => []);

    // Statut pour cet élève
    if (homeworks.length > 0) {
      const hwIds = homeworks.map((h: any) => h.id);
      const taskStatus: any = await this.prisma.$queryRawUnsafe(
        `SELECT "homeworkEntryId", "status", "score", "appreciation", "observation", "evaluatedAt", "parentNotified"
         FROM "pedagogical_task_students"
         WHERE "studentId" = $1 AND "homeworkEntryId" = ANY($2::text[])`,
        studentId, hwIds,
      ).catch(() => []);

      const statusMap = new Map<string, any>();
      for (const t of (taskStatus || [])) {
        statusMap.set(t.homeworkEntryId, t);
      }
      return homeworks.map((h: any) => ({
        ...h,
        taskStatus: statusMap.get(h.id) || null,
      }));
    }

    return homeworks;
  }

  /**
   * GET /parent/results/:studentId?academicYearId=Y
   * Bulletins d'un enfant (depuis ReportCard).
   *
   * ⭐ 2026-11-23 — WORKFLOW DE SIGNATURE : le flux « Signer (Directeur) →
   *    Activer → Signer (Enseignant) → Renvoyer → Envoyer aux parents »
   *    aboutit au statut PARENT_SENT (jamais VALIDATED/PUBLISHED) — le filtre
   *    précédent rendait donc invisibles pour le parent les bulletins qui
   *    venaient de lui être envoyés. PARENT_SENT est désormais inclus.
   *    ⭐ Le nom de la période est résolu via academic_periods (le workflow
   *    stocke l'AcademicPeriod.id dans quarterId — le join sur quarters
   *    seul renvoyait quarterName = null) et le type d'évaluation
   *    (EM1, EC, EP…) est exposé pour l'affichage.
   */
  @Get('results/:studentId')
  async getResults(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Param('studentId') studentId: string,
    @Query('academicYearId') academicYearId: string,
  ) {
    await this.assertStudentBelongsToGuardian(tenantId, user?.id, studentId);

    const reportCards: any = await this.prisma.$queryRawUnsafe(
      `SELECT rc."id", rc."type", rc."overallAverage", rc."rank", rc."status",
              rc."filePath", rc."publishedAt", rc."createdAt", rc."sentToParentAt",
              rc."evaluationTypeId", rc."evaluationTypeName", rc."evaluationTypeCode",
              rc."language", rc."quarterId", rc."schoolLevelId",
              sl."code" as "schoolLevelCode",
              COALESCE(ap."name", q."name") as "quarterName",
              COALESCE(ap."periodOrder", q."number") as "quarterNumber"
       FROM "report_cards" rc
       LEFT JOIN "academic_periods" ap ON ap."id" = rc."quarterId" AND ap."tenantId" = rc."tenantId"
       LEFT JOIN "quarters" q ON q."id" = rc."quarterId"
       LEFT JOIN "school_levels" sl ON sl."id" = rc."schoolLevelId"
       WHERE rc."studentId" = $1 AND rc."tenantId" = $2
       AND rc."academicYearId" = $3
       AND rc."status" IN ('VALIDATED', 'PUBLISHED', 'PARENT_SENT')
       ORDER BY rc."createdAt" DESC`,
      studentId, tenantId, academicYearId,
    ).catch(() => []);

    // ⭐ 2026-12-23 — FIN DES BULLETINS EN DOUBLE (« Trimestre 1, Trimestre
    //    Trimestre 1… ») : la génération peut créer 2 lignes identiques
    //    (double-clic validation + génération PDF concurrente) — on groupe
    //    par (type, période, type d'évaluation, langue) et on garde la
    //    meilleure ligne (statut le plus avancé, puis la plus récente).
    const STATUS_PRIORITY: Record<string, number> = {
      PARENT_SENT: 6, TEACHER_SIGNED: 5, DIRECTOR_SIGNED: 4,
      PUBLISHED: 3, VALIDATED: 2, DIRECTOR_SIGNED_DRAFT: 2, DRAFT: 1,
    };
    const deduped: any[] = [];
    const seen = new Map<string, number>();
    for (const rc of reportCards || []) {
      const key = `${rc.type || ''}|${rc.quarterId || ''}|${rc.evaluationTypeId || ''}|${rc.language || ''}`;
      const score =
        (STATUS_PRIORITY[rc.status] ?? 0) * 1e12 +
        new Date(rc.createdAt || 0).getTime();
      const prev = seen.get(key);
      if (prev === undefined) {
        seen.set(key, deduped.length);
        deduped.push(rc);
      } else if (score > (STATUS_PRIORITY[deduped[prev].status] ?? 0) * 1e12 + new Date(deduped[prev].createdAt || 0).getTime()) {
        deduped[prev] = rc;
      }
    }

    // ⭐ 2026-12-23 — MOIS RÉEL DE L'ÉVALUATION (règle promoteur 2026-12-18,
    //    comme le module Examen « Bulletin général ») : le libellé affiché au
    //    parent est recalculé côté front depuis les bornes de SESSION
    //    (min startDate / max endDate) des évaluations du type pour la classe
    //    de l'élève — le evaluationTypeName stocké peut porter un mois
    //    obsolète (calculé à la génération avec l'ancienne règle).
    const studentClass: any = await this.prisma.$queryRawUnsafe(
      `SELECT "classId" FROM "class_students"
       WHERE "studentId" = $1 AND "academicYearId" = $2 AND "tenantId" = $3
       LIMIT 1`,
      studentId, academicYearId, tenantId,
    ).catch(() => []);
    const classId: string | null = studentClass?.[0]?.classId || null;

    const periodIds = [...new Set(deduped.map((rc) => rc.quarterId).filter(Boolean))];
    const evalTypeIds = [...new Set(deduped.map((rc) => rc.evaluationTypeId).filter(Boolean))];
    const evalBounds = new Map<string, { startDate: string; endDate: string }>();
    if (periodIds.length > 0 && evalTypeIds.length > 0) {
      const rows: any = await this.prisma.$queryRawUnsafe(
        `SELECT e."periodId", e."evaluationTypeId",
                MIN(e."startDate") as "startDate", MAX(e."endDate") as "endDate"
         FROM "evaluations" e
         WHERE e."tenantId" = $1 AND e."academicYearId" = $2
           AND e."periodId" = ANY($3::text[]) AND e."evaluationTypeId" = ANY($4::text[])
           ${classId ? 'AND e."classId" = $5' : ''}
         GROUP BY 1, 2`,
        classId ? [tenantId, academicYearId, periodIds, evalTypeIds, classId]
                : [tenantId, academicYearId, periodIds, evalTypeIds],
      ).catch(() => []);
      for (const r of rows || []) {
        evalBounds.set(`${r.periodId}|${r.evaluationTypeId}`, {
          startDate: r.startDate,
          endDate: r.endDate,
        });
      }
    }
    for (const rc of deduped) {
      const b = rc.quarterId && rc.evaluationTypeId
        ? evalBounds.get(`${rc.quarterId}|${rc.evaluationTypeId}`)
        : null;
      rc.evaluationStartDate = b?.startDate ?? null;
      rc.evaluationEndDate = b?.endDate ?? null;
    }

    // Enrichir avec les items par matière
    const enriched = await Promise.all(
      deduped.map(async (rc: any) => {
        const items: any = await this.prisma.$queryRawUnsafe(
          `SELECT rci."subjectId", rci."average", rci."coefficient", rci."rank", rci."comments",
                  s."name" as "subjectName", s."language" as "subjectLanguage"
           FROM "report_card_items" rci
           LEFT JOIN "subjects" s ON s."id" = rci."subjectId"
           WHERE rci."reportCardId" = $1
           ORDER BY s."name"`,
          rc.id,
        ).catch(() => []);
        return { ...rc, items: items || [] };
      }),
    );

    // ⭐ 2026-12-23 — RANG PAR MATIÈRE (colonne « Rang » du portail parent) :
    //    les ReportCardItem.rank sont souvent NULL (le moteur PDF secondaire
    //    seul alimente secRank) — on calcule le rang de l'élève DANS SA CLASSE
    //    pour chaque (période × type d'évaluation × matière) par moyenne
    //    décroissante, source : les bulletins des élèves de la classe.
    if (classId) {
      const qIds = [...new Set(deduped.map((rc) => rc.quarterId).filter(Boolean))];
      const etIds = [...new Set(deduped.map((rc) => rc.evaluationTypeId || '').filter((v) => v !== ''))];
      const rankRows: any = await this.prisma.$queryRawUnsafe(
        `WITH fam AS (
           SELECT rc."id", rc."studentId", rc."quarterId",
                  COALESCE(rc."evaluationTypeId",'') AS "etKey", rc."schoolLevelId"
           FROM "report_cards" rc
           JOIN "class_students" cs ON cs."studentId" = rc."studentId"
            AND cs."classId" = $4 AND cs."academicYearId" = rc."academicYearId"
           WHERE rc."tenantId" = $1 AND rc."academicYearId" = $2
             AND rc."quarterId" = ANY($5::text[])
             AND COALESCE(rc."evaluationTypeId",'') = ANY($6::text[])
             AND rc."status" IN ('VALIDATED', 'PUBLISHED', 'PARENT_SENT',
                                 'DIRECTOR_SIGNED', 'TEACHER_SIGNED', 'DRAFT')
         )
         SELECT fam."studentId", fam."quarterId", fam."etKey",
                rci."subjectId",
                rci."average",
                RANK() OVER (
                  PARTITION BY fam."quarterId", fam."etKey", rci."subjectId"
                  ORDER BY rci."average" DESC
                )::int AS "rank"
         FROM fam
         JOIN "report_card_items" rci ON rci."reportCardId" = fam."id"
         JOIN "school_levels" sl ON sl."id" = fam."schoolLevelId"
         WHERE UPPER(sl."code") <> 'MATERNELLE'`,
        tenantId, academicYearId, studentId, classId, qIds,
        etIds.length > 0 ? etIds : [''],
      ).catch(() => []);
      const rankMap = new Map<string, number>();
      for (const r of rankRows || []) {
        rankMap.set(`${r.quarterId}|${r.etKey}|${r.subjectId}`, r.rank);
      }
      for (const rc of enriched) {
        if (rc.items?.length) {
          const etKey = rc.evaluationTypeId || '';
          rc.items = rc.items.map((it: any) => {
            const r = rankMap.get(`${rc.quarterId}|${etKey}|${it.subjectId ?? ''}`);
            return { ...it, computedRank: r ?? null };
          });
        }
      }
    }

    return enriched;
  }

  /**
   * GET /parent/grades/:studentId?academicYearId=Y
   * Notes détaillées d'un enfant par trimestre + type d'évaluation.
   *
   * Retourne les notes VALIDÉES (status=VALIDATED) depuis le Module Examen.
   * Groupées par trimestre (Quarter) puis par type d'évaluation (EM1, EM2, EC).
   *
   * ⭐ Sécurité : assertStudentBelongsToGuardian() vérifie que l'élève
   *    appartient bien au parent connecté.
   *
   * Format de retour :
   *   [
   *     {
   *       quarterId, quarterName, quarterNumber,
   *       evaluations: [
   *         {
   *           evaluationTypeId, evaluationTypeCode, evaluationTypeName,
   *           evaluationDate,
   *           subjects: [
   *             {
   *               subjectId, subjectName,
   *               score, maxScore, coefficient,
   *               isAbsent, qualitativeCode,
   *               appreciation (calculée depuis le score),
   *               status
   *             }
   *           ]
   *         }
   *       ]
   *     }
   *   ]
   */
  @Get('grades/:studentId')
  async getStudentGrades(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Param('studentId') studentId: string,
    @Query('academicYearId') academicYearId: string,
  ) {
    await this.assertStudentBelongsToGuardian(tenantId, user?.id, studentId);

    // ⭐ Récupérer TOUTES les notes validées de l'élève pour cette année
    // Jointures :
    //   grades → evaluations → evaluation_types, academic_periods, subjects
    //   grades → quarters (grades.periodId → quarters.id)
    //
    // ⭐ 2026-11-23 — FIX GROUPING « TEL TRIMESTRE, TELLE ÉVALUATION » : les
    //    grades sont créés avec periodId = NULL (le flux de saisie copie
    //    l'évaluation, pas la période — voir grades.service : « periodId du
    //    Grade référence Quarter… laisser null pour éviter P2003 »). Le join
    //    quarters sur g."periodId" renvoyait donc NULL → TOUTES les notes se
    //    regroupaient sous un unique trimestre « Non spécifié » dans le portail
    //    parent, au lieu d'un trimestre réel par période. Désormais la période
    //    de GROUPEMENT est celle de l'ÉVALUATION (evaluations.periodId →
    //    academic_periods — la vraie source « trimestre » du module Examen,
    //    exactement comme l'onglet Registre des notes), avec repli sur le
    //    quarters legacy pour les anciennes lignes.
    //
    // ⭐ 2026-12-23 — FIN DU VIDE « AUCUNE NOTE DISPONIBLE » : le filtre
    //    exclusif e.status='VALIDATED' masquait les notes VALIDÉES dont
    //    l'ÉVALUATION n'a pas basculé (secondaire : INT1 saisie + notes
    //    validées alors que l'évaluation reste OPEN_FOR_GRADING ; maternelle/
    //    primaire : évaluations verrouillées LOCKED après génération des
    //    bulletins ; écoles qui évaluent sans repasser par le bouton
    //    « Valider »). La source de vérité devient celle du moteur de
    //    bulletins (bulletins.service) : la NOTE (g.status='VALIDATED')
    //    OU l'évaluation validée/verrouillée.
    const grades: any = await this.prisma.$queryRawUnsafe(
      `SELECT
         g.id AS grade_id,
         g.score,
         g."maxScore",
         g.coefficient,
         g."isAbsent",
         g."qualitativeCode",
         g.status AS grade_status,
         g."evaluationId",
         e.title AS evaluation_title,
         e."evaluationDate",
         e."startDate" AS "evaluationStartDate",
         e."endDate" AS "evaluationEndDate",
         e.status AS evaluation_status,
         et.id AS "evaluationTypeId",
         et.code AS "evaluationTypeCode",
         et.name AS "evaluationTypeName",
         s.id AS "subjectId",
         s.name AS "subjectName",
         s.code AS "subjectCode",
         s.language AS "subjectLanguage",
         e.language AS "evaluationLanguage",
         c.id AS "classId",
         c.name AS "className",
         sl.code AS "schoolLevelCode",
         COALESCE(ap.id, q.id) AS "quarterId",
         COALESCE(ap.name, q.name) AS "quarterName",
         COALESCE(ap.periodOrder, q.number) AS "quarterNumber",
         ap.name AS "periodName"
       FROM grades g
       JOIN evaluations e ON e.id = g."evaluationId"
       LEFT JOIN evaluation_types et ON et.id = e."evaluationTypeId"
       LEFT JOIN subjects s ON s.id = e."subjectId"
       LEFT JOIN classes c ON c.id = e."classId"
       LEFT JOIN school_levels sl ON sl.id = c."schoolLevelId"
       LEFT JOIN quarters q ON q.id = g."periodId"
       LEFT JOIN academic_periods ap ON ap.id = e."periodId"
       WHERE g."studentId" = $1
         AND g."tenantId" = $2
         AND e."academicYearId" = $3
         AND (e.status IN ('VALIDATED', 'LOCKED') OR g.status = 'VALIDATED')
       ORDER BY COALESCE(ap.periodOrder, q.number) ASC, et.code ASC, s.name ASC`,
      studentId, tenantId, academicYearId,
    ).catch(() => []);

    // ⭐ Grouper par trimestre → type d'évaluation → matière
    const quarterMap = new Map<string, any>();

    for (const g of (grades || [])) {
      const quarterId = g.quarterId || '_no_quarter';
      const quarterName = g.quarterName || 'Non spécifié';
      const quarterNumber = g.quarterNumber || 0;

      if (!quarterMap.has(quarterId)) {
        quarterMap.set(quarterId, {
          quarterId,
          quarterName,
          quarterNumber,
          evaluations: new Map<string, any>(),
        });
      }

      const quarter = quarterMap.get(quarterId);
      const evalTypeId = g.evaluationTypeId || '_no_type';
      const evalTypeCode = g.evaluationTypeCode || 'EVAL';
      const evalTypeName = g.evaluationTypeName || 'Évaluation';
      // ⭐ 2026-12-14 — piste de l'évaluation (école bilingue) : FR par
      //    défaut (Evaluation.language @default("FR")) ; le groupe est
      //    SÉPARÉ par langue pour que le parent voie les deux pistes.
      const evalLanguage = g.evaluationLanguage || 'FR';

      const groupKey = `${evalTypeId}|${evalLanguage}`;
      if (!quarter.evaluations.has(groupKey)) {
        quarter.evaluations.set(groupKey, {
          evaluationTypeId: evalTypeId,
          evaluationTypeCode: evalTypeCode,
          evaluationTypeName: evalTypeName,
          evaluationDate: g.evaluationDate,
          // ⭐ 2026-12-18 — bornes de SESSION de l'évaluation : le MOIS du
          //    libellé enrichi (« Évaluation mensuelle 2 – mois de novembre
          //    2026 ») se dérive désormais de la DATE DE FIN (une évaluation
          //    du mois de novembre peut démarrer le 30 octobre). On suit la
          //    session complète : fin la plus tardive / début le plus tôt
          //    parmi les matières du groupe.
          evaluationStartDate: g.evaluationStartDate ?? null,
          evaluationEndDate: g.evaluationEndDate ?? null,
          language: evalLanguage,
          subjects: [],
        });
      }

      const evalGroup = quarter.evaluations.get(groupKey);
      // ⭐ 2026-12-18 — étendre les bornes de session au fil des matières.
      const extendBound = (
        field: 'evaluationStartDate' | 'evaluationEndDate',
        value: Date | null,
        keepMax: boolean,
      ) => {
        const current = evalGroup[field];
        if (value) {
          const v = new Date(value as any).getTime();
          const c = current ? new Date(current as any).getTime() : null;
          if (c == null || (keepMax ? v > c : v < c)) {
            evalGroup[field] = value;
          }
        }
      };
      extendBound('evaluationStartDate', g.evaluationStartDate ?? null, false);
      extendBound('evaluationEndDate', g.evaluationEndDate ?? null, true);

      // Calculer l'appréciation selon le niveau scolaire
      let appreciation = '—';
      if (g.schoolLevelCode === 'MATERNELLE') {
        // Maternelle : TS/S/PS
        if (g.qualitativeCode === 'TS') appreciation = 'Très Satisfaisant';
        else if (g.qualitativeCode === 'S') appreciation = 'Satisfaisant';
        else if (g.qualitativeCode === 'PS') appreciation = 'Peu Satisfaisant';
        else if (g.isAbsent) appreciation = 'Absent';
      } else {
        // Primaire/Secondaire : note /20
        if (g.isAbsent) appreciation = 'Absent';
        else if (g.score !== null) {
          if (g.score >= 16) appreciation = 'Très Bien';
          else if (g.score >= 14) appreciation = 'Bien';
          else if (g.score >= 12) appreciation = 'Assez Bien';
          else if (g.score >= 10) appreciation = 'Passable';
          else appreciation = 'Insuffisant';
        }
      }

      evalGroup.subjects.push({
        subjectId: g.subjectId,
        subjectName: g.subjectName,
        subjectCode: g.subjectCode,
        subjectLanguage: g.subjectLanguage || null,
        language: evalLanguage,
        score: g.isAbsent ? null : (typeof g.score === 'number' ? Number(g.score) : null),
        maxScore: Number(g.maxScore) || 20,
        coefficient: Number(g.coefficient) || 1,
        isAbsent: g.isAbsent || false,
        qualitativeCode: g.qualitativeCode,
        appreciation,
        status: g.grade_status,
      });
    }

    // Convertir Maps en arrays + trier
    const result = Array.from(quarterMap.values())
      .sort((a, b) => a.quarterNumber - b.quarterNumber)
      .map(q => ({
        ...q,
        evaluations: Array.from(q.evaluations.values())
          .sort((a, b) => a.evaluationTypeCode.localeCompare(b.evaluationTypeCode)),
      }));

    return result;
  }

  /**
   * GET /parent/receipts/:paymentId
   * Infos d'un reçu (JSON — utilisé par le frontend pour générer le PDF côté client).
   *
   * Sécurité : vérifie que le paiement concerne bien un élève du parent connecté.
   */
  @Get('receipts/:paymentId')
  async getReceipt(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Param('paymentId') paymentId: string,
    @Res() res: Response,
  ) {
    // 0. Récupérer le studentId du paiement pour vérifier l'appartenance
    const paymentOwner: any = await this.prisma.$queryRawUnsafe(
      `SELECT "studentId" FROM "payments" WHERE "id" = $1 AND "tenantId" = $2 LIMIT 1`,
      paymentId, tenantId,
    ).catch(() => []);

    let ownerId: string | null = null;
    if (paymentOwner && paymentOwner.length > 0) {
      ownerId = paymentOwner[0].studentId;
    } else {
      // Fallback sur finance_transactions
      const txOwner: any = await this.prisma.$queryRawUnsafe(
        `SELECT "studentId" FROM "finance_transactions" WHERE "id" = $1 AND "tenantId" = $2 LIMIT 1`,
        paymentId, tenantId,
      ).catch(() => []);
      if (txOwner && txOwner.length > 0) {
        ownerId = txOwner[0].studentId;
      }
    }

    if (ownerId) {
      await this.assertStudentBelongsToGuardian(tenantId, user?.id, ownerId);
    }
    const payment: any = await this.prisma.$queryRawUnsafe(
      `SELECT p."id", p."amount", p."paymentDate", p."paymentMethod",
              p."receiptNumber", p."reference", p."status", p."notes",
              p."feeName",
              s."firstName", s."lastName", s."matricule",
              t."name" as "tenantName", t."logoUrl", t."address", t."phone", t."email",
              se."classId", c."name" as "className",
              sl."name" as "levelName"
       FROM "payments" p
       INNER JOIN "students" s ON s."id" = p."studentId"
       LEFT JOIN "tenants" t ON t."id" = p."tenantId"
       LEFT JOIN "student_enrollments" se ON se."studentId" = s."id"
         AND se."tenantId" = p."tenantId"
         AND se."academicYearId" = p."academicYearId"
       LEFT JOIN "classes" c ON c."id" = se."classId"
       LEFT JOIN "school_levels" sl ON sl."id" = se."schoolLevelId"
       WHERE p."id" = $1 AND p."tenantId" = $2 LIMIT 1`,
      paymentId, tenantId,
    ).catch(() => []);

    if (!payment || payment.length === 0) {
      // Fallback sur FinanceTransaction si pas dans la table `payments`
      const tx: any = await this.prisma.$queryRawUnsafe(
        `SELECT ft."id", ft."amount", ft."createdAt" as "paymentDate",
                ft."paymentMethod", ft."receiptNumber", ft."reference",
                ft."status", ft."notes", ft."type",
                s."firstName", s."lastName", s."matricule",
                t."name" as "tenantName", t."logoUrl", t."address", t."phone", t."email",
                se."classId", c."name" as "className",
                sl."name" as "levelName"
         FROM "finance_transactions" ft
         INNER JOIN "students" s ON s."id" = ft."studentId"
         LEFT JOIN "tenants" t ON t."id" = ft."tenantId"
         LEFT JOIN "student_enrollments" se ON se."studentId" = s."id"
           AND se."tenantId" = ft."tenantId"
           AND se."academicYearId" = ft."academicYearId"
         LEFT JOIN "classes" c ON c."id" = se."classId"
         LEFT JOIN "school_levels" sl ON sl."id" = se."schoolLevelId"
         WHERE ft."id" = $1 AND ft."tenantId" = $2 LIMIT 1`,
        paymentId, tenantId,
      ).catch(() => []);

      if (!tx || tx.length === 0) {
        throw new NotFoundException('Paiement non trouvé');
      }

      const p = tx[0];
      res.json({
        paymentId: p.id,
        amount: p.amount,
        date: p.paymentDate,
        method: p.paymentMethod,
        receiptNumber: p.receiptNumber,
        reference: p.reference,
        status: p.status,
        notes: p.notes,
        feeName: 'Scolarité',
        student: `${p.firstName} ${p.lastName}`,
        matricule: p.matricule,
        className: p.className,
        levelName: p.levelName,
        school: {
          name: p.tenantName,
          logoUrl: p.logoUrl,
          address: p.address,
          phone: p.phone,
          email: p.email,
        },
      });
      return;
    }

    const p = payment[0];
    res.json({
      paymentId: p.id,
      amount: p.amount,
      date: p.paymentDate,
      method: p.paymentMethod,
      receiptNumber: p.receiptNumber,
      reference: p.reference,
      status: p.status,
      notes: p.notes,
      feeName: p.feeName || 'Scolarité',
      student: `${p.firstName} ${p.lastName}`,
      matricule: p.matricule,
      className: p.className,
      levelName: p.levelName,
      school: {
        name: p.tenantName,
        logoUrl: p.logoUrl,
        address: p.address,
        phone: p.phone,
        email: p.email,
      },
    });
  }

  /**
   * GET /parent/cahier-journal/:classId?weekStart=YYYY-MM-DD
   * Cahier journal hebdomadaire de la classe (visible par les parents).
   *
   * Retourne les entrées structurées par jour + les observations + le statut
   * de validation. Le parent peut consulter les cahiers journals passés.
   */
  @Get('cahier-journal/:classId')
  async getCahierJournal(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Param('classId') classId: string,
    @Query('academicYearId') academicYearId: string,
    @Query('weekStart') weekStartStr?: string,
  ) {
    // Vérifier que la classe correspond à un des enfants du parent connecté
    if (academicYearId) {
      await this.assertClassBelongsToGuardian(tenantId, user?.id, classId, academicYearId);
    }

    // Déterminer la semaine cible
    let weekStart: string;
    if (weekStartStr) {
      weekStart = weekStartStr;
    } else {
      // Calculer le lundi de la semaine courante
      const now = new Date();
      const day = now.getDay();
      const diff = day === 0 ? -6 : 1 - day;
      const monday = new Date(now);
      monday.setDate(now.getDate() + diff);
      weekStart = monday.toISOString().split('T')[0];
    }

    // ⭐ 2026-12-14 — écoles bilingues : TOUTES les entrées de la semaine
    //    (une par enseignant par piste) sont retournées avec la piste
    //    déduite d'assignedLanguages — le parent voit le journal FR ET EN.
    //    ⭐ PISTE ANGLOPHONE — les enseignants EN écrivent sur la section
    //    miroir (language='EN') : on interroge les DEUX classes (FR + miroir)
    //    et la piste de chaque entrée vient d'abord de la langue de section.
    const enSiblingId = await this.resolveEnSiblingClass(tenantId, classId);
    const journalClassIds = enSiblingId ? [classId, enSiblingId] : [classId];
    const cj: any = await this.prisma.$queryRawUnsafe(
      `SELECT cj."id", cj."entries", cj."observations", cj."status",
              cj."weekStartDate", cj."submittedAt", cj."validatedAt",
              cj."teacherSignature", cj."directorSignature",
              t."firstName" as "teacherFirstName", t."lastName" as "teacherLastName",
              t."email" as "teacherEmail", t."phone" as "teacherPhone",
              t."assignedLanguages" as "teacherLanguages",
              c."name" as "className", c."language" as "classLanguage",
              sl."code" as "levelCode", sl."name" as "levelName"
       FROM "cahier_journal_entries" cj
       LEFT JOIN "teachers" t ON t."id" = cj."teacherId"
       LEFT JOIN "classes" c ON c."id" = cj."classId"
       LEFT JOIN "school_levels" sl ON sl."id" = c."schoolLevelId"
       WHERE cj."tenantId" = $1 AND cj."classId" = ANY($2::text[])
       AND cj."weekStartDate" = $3::date
       ORDER BY cj."createdAt" ASC`,
      tenantId, journalClassIds, weekStart,
    ).catch(() => []);

    if (!cj || cj.length === 0) {
      // Retourner une structure vide plutôt que 404 — le parent doit voir
      // que le cahier n'est pas encore disponible pour cette semaine.
      return {
        available: false,
        weekStart,
        message: 'Cahier journal non disponible pour cette semaine.',
      };
    }

    const trackOf = (langs: any): string => {
      const list = Array.isArray(langs)
        ? langs.filter((x: any) => typeof x === 'string')
        : [];
      return list.includes('EN') && !list.includes('FR') ? 'EN' : 'FR';
    };
    const parseEntries = (raw: any) => {
      let entries = raw;
      if (typeof entries === 'string') {
        try { entries = JSON.parse(entries); } catch { entries = {}; }
      }
      return entries ?? {};
    };

    const journals = (cj || []).map((row: any) => ({
      id: row.id,
      // Langue de la section d'abord (miroir EN = piste EN certaine),
      // puis assignedLanguages de l'enseignant en repli.
      track:
        row.classLanguage === 'EN' || row.classLanguage === 'FR'
          ? row.classLanguage
          : trackOf(row.teacherLanguages),
      teacherName:
        `${row.teacherFirstName || ''} ${row.teacherLastName || ''}`.trim() || null,
      teacherEmail: row.teacherEmail || null,
      teacherPhone: row.teacherPhone || null,
      teacherLanguages: Array.isArray(row.teacherLanguages)
        ? row.teacherLanguages
        : [],
      entries: parseEntries(row.entries),
      observations: row.observations,
      status: row.status,
      submittedAt: row.submittedAt,
      validatedAt: row.validatedAt,
      teacherSignature: row.teacherSignature,
      directorSignature: row.directorSignature,
    }));

    // Entrée PRINCIPALE = piste FR (rétro-compatible) sinon première ligne.
    const main =
      journals.find((j: any) => j.track === 'FR') || journals[0];

    // Récupérer la liste des semaines disponibles (pour navigation frontend)
    // ⭐ PISTE ANGLOPHONE — semaines des DEUX classes, dédupliquées par
    //    semaine (DISTINCT ON — le statut affiché est celui de la 1ʳᵉ ligne).
    const availableWeeks: any = await this.prisma.$queryRawUnsafe(
      `SELECT DISTINCT ON ("weekStartDate")
              "weekStartDate"::text as "weekStart", "status"
       FROM "cahier_journal_entries"
       WHERE "tenantId" = $1 AND "classId" = ANY($2::text[])
       AND "academicYearId" = $3
       ORDER BY "weekStartDate" DESC`,
      tenantId, journalClassIds, academicYearId,
    ).catch(() => []);

    return {
      available: true,
      id: main.id,
      weekStart,
      className: cj[0].className,
      levelCode: cj[0].levelCode,
      levelName: cj[0].levelName,
      teacherName: main.teacherName,
      track: main.track,
      entries: main.entries,
      observations: main.observations,
      status: main.status,
      submittedAt: main.submittedAt,
      validatedAt: main.validatedAt,
      teacherSignature: main.teacherSignature,
      directorSignature: main.directorSignature,
      // ⭐ Bilingue : les journaux PAR PISTE (FR + EN quand renseignés).
      journals,
      availableWeeks: availableWeeks || [],
    };
  }

  /**
   * GET /parent/weeks/:classId
   * Liste des semaines ayant un cahier journal — pour navigation frontend.
   */
  @Get('weeks/:classId')
  async getAvailableWeeks(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Param('classId') classId: string,
    @Query('academicYearId') academicYearId: string,
  ) {
    if (academicYearId) {
      await this.assertClassBelongsToGuardian(tenantId, user?.id, classId, academicYearId);
    }

    // ⭐ PISTE ANGLOPHONE — semaines des DEUX sections (FR + miroir EN).
    const enSiblingId = await this.resolveEnSiblingClass(tenantId, classId);
    const journalClassIds = enSiblingId ? [classId, enSiblingId] : [classId];

    const weeks: any = await this.prisma.$queryRawUnsafe(
      `SELECT DISTINCT ON ("weekStartDate")
              "weekStartDate"::text as "weekStart", "status", "submittedAt"
       FROM "cahier_journal_entries"
       WHERE "tenantId" = $1 AND "classId" = ANY($2::text[])
       AND "academicYearId" = $3
       ORDER BY "weekStartDate" DESC`,
      tenantId, journalClassIds, academicYearId,
    ).catch(() => []);

    return weeks || [];
  }

  /**
   * ⭐ 2026-12-14 — GET /parent/monthly-plans/:classId
   *   ?academicYearId=Y&documentType=SCHEME_OF_WORK|WEEKLY_RECORD|PLAN&month=…
   *
   * Documents pédagogiques PAR PISTE pour les parents des écoles bilingues :
   * le Scheme of Work / Weekly Record of Work de la piste anglophone (grille
   * terms × semaines, mêmes données que l'espace pédagogique enseignant) ou
   * la planification mensuelle FR. La classe physique est résolue vers son
   * niveau officiel (classes.officialClassId → pedagogy_academic_classes :
   * CI/CP/…/MATERNELLE_GRANDS) puis les lignes `monthly_plans` du niveau sont
   * renvoyées groupées par matière, avec l'enseignant (nom + piste via
   * assignedLanguages) — le parent voit les documents des deux pistes.
   */
  @Get('monthly-plans/:classId')
  async getParentMonthlyPlans(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Param('classId') classId: string,
    @Query('academicYearId') academicYearId: string,
    @Query('documentType') documentType?: string,
    @Query('month') month?: string,
  ) {
    if (academicYearId) {
      await this.assertClassBelongsToGuardian(tenantId, user?.id, classId, academicYearId);
    }

    // Niveau officiel de la classe physique (code CI/CP/CE1/…).
    const level: any = await this.prisma.$queryRawUnsafe(
      `SELECT c."name" AS "className", c."officialClassId",
              ac."officialClassId" AS "acOfficial", ac."name" AS "acName",
              ac."code" AS "acCode"
       FROM "classes" c
       LEFT JOIN "pedagogy_academic_classes" ac ON ac."id" = c."officialClassId"
       WHERE c."id" = $1 LIMIT 1`,
      classId,
    ).catch(() => []);

    const className = level?.[0]?.className || '';
    const levelMatch = /\b(CI|CP|CE1|CE2|CM1|CM2|MATERNELLE_GRANDS)\b/i.exec(className);
    const classLevel =
      level?.[0]?.acOfficial ||
      level?.[0]?.acName ||
      (levelMatch ? levelMatch[1].toUpperCase() : null);
    if (!classLevel) return { available: false, classLevel: null, plans: [] };

    // ⭐ PISTE ANGLOPHONE — les plans EN (Scheme of Work / Weekly Record)
    //    sont stockés sous les CODES EN (P1..P6, NUR1/NUR2, et
    //    MATERNELLE_GRANDS pour la maternelle — cf.
    //    PedagogicalSpaceWorkspaceEN FR_TO_EN) : on interroge le niveau FR
    //    ET ses candidats EN dans une seule requête (ANY).
    const levelCandidates: string[] = [classLevel];
    const frGradeCode = (level?.[0]?.acCode || '').split('_')[0] || '';
    const enFromAc = this.translateCodeFrToEn(frGradeCode);
    if (enFromAc && enFromAc !== frGradeCode) levelCandidates.push(enFromAc);
    const enFromName = levelMatch
      ? this.translateCodeFrToEn(levelMatch[1].toUpperCase())
      : '';
    if (enFromName && !levelCandidates.includes(enFromName)) levelCandidates.push(enFromName);
    if (/MATERNELLE/i.test(className) && !levelCandidates.includes('MATERNELLE_GRANDS')) {
      levelCandidates.push('MATERNELLE_GRANDS');
    }

    const docType = ['SCHEME_OF_WORK', 'WEEKLY_RECORD', 'PLAN'].includes(documentType || '')
      ? documentType
      : null;

    let sql = `SELECT mp."id", mp."classLevel", mp."month", mp."weekNumber",
                      mp."domain", mp."subDomain", mp."content", mp."status",
                      mp."documentType", mp."teacherId", mp."isCustom",
                      t."firstName" AS "teacherFirstName",
                      t."lastName" AS "teacherLastName",
                      t."assignedLanguages" AS "teacherLanguages"
               FROM "monthly_plans" mp
               LEFT JOIN "teachers" t ON t."id" = mp."teacherId"
               WHERE mp."tenantId" = $1 AND mp."academicYearId" = $2
               AND mp."classLevel" = ANY($3::text[])`;
    const params: any[] = [tenantId, academicYearId, levelCandidates];
    let idx = 4;
    if (docType) {
      sql += ` AND mp."documentType" = $${idx++}`;
      params.push(docType);
    }
    if (month && month.trim()) {
      sql += ` AND mp."month" = $${idx++}`;
      params.push(month.trim());
    }
    sql += ` ORDER BY mp."domain" ASC, mp."weekNumber" ASC LIMIT 800`;

    const rows: any = await this.prisma.$queryRawUnsafe(sql, ...params).catch(() => []);

    // Groupement par (matière × piste) avec enseignant + piste — FR et EN
    // coexistent dans la réponse (badge EN côté UI), pas de mélange.
    const trackOf = (langs: any): string => {
      const list = Array.isArray(langs)
        ? langs.filter((x: any) => typeof x === 'string')
        : [];
      return list.includes('EN') && !list.includes('FR') ? 'EN' : 'FR';
    };
    const bySubject = new Map<string, any>();
    for (const r of rows || []) {
      const subject = r.domain || '—';
      const track = trackOf(r.teacherLanguages);
      const key = `${subject}|${track}`;
      if (!bySubject.has(key)) {
        bySubject.set(key, {
          subject,
          teacherName:
            `${r.teacherFirstName || ''} ${r.teacherLastName || ''}`.trim() || null,
          teacherLanguages: Array.isArray(r.teacherLanguages)
            ? r.teacherLanguages
            : [],
          track,
          status: r.status,
          month: r.month,
          cells: [],
        });
      }
      bySubject.get(key).cells.push({
        weekNumber: r.weekNumber,
        subDomain: r.subDomain,
        content: r.content,
        isCustom: r.isCustom || false,
      });
    }

    return {
      available: (rows || []).length > 0,
      classLevel,
      documentType: docType || 'PLAN',
      plans: Array.from(bySubject.values()),
    };
  }

  // ═════════════════════════════════════════════════════════════════════════
  // ⭐ 2026-12-14 — DOCUMENTS PARENT (certificat de scolarité) — retour
  //    direction : quand l'école génère le certificat de scolarité, le
  //    parent doit le RECEVOIR, le visualiser dans l'app et télécharger le
  //    PDF. Documents archivés par POST /students/:id/certificates.
  // ═════════════════════════════════════════════════════════════════════════

  /**
   * GET /parent/children/:studentId/documents
   * Documents officiels partageables de l'enfant (certificats de scolarité).
   */
  @Get('children/:studentId/documents')
  async getChildDocuments(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Param('studentId') studentId: string,
  ) {
    await this.assertStudentBelongsToGuardian(tenantId, user?.id, studentId);

    const rows: any = await this.prisma.$queryRawUnsafe(
      `SELECT id, "fileName", "filePath", "fileSize", "mimeType",
              "createdAt"::text as "createdAt", "uploadedBy",
              "academicYearId", "documentType"
         FROM "student_documents"
        WHERE "tenantId" = $1 AND "studentId" = $2
          AND "documentType" = 'SCHOOL_CERTIFICATE'
        ORDER BY "createdAt" DESC LIMIT 50`,
      tenantId, studentId,
    ).catch(() => []);

    return (rows || []).map((d: any) => ({
      id: d.id,
      documentType: d.documentType,
      fileName: d.fileName,
      fileSize: d.fileSize,
      mimeType: d.mimeType,
      createdAt: d.createdAt,
      academicYearId: d.academicYearId,
      // Le PDF se télécharge authentifié via cette route dédiée.
      downloadUrl: `/parent/documents/${d.id}/file`,
    }));
  }

  /**
   * GET /parent/documents/:documentId/file
   * Le PDF RÉEL du document (visualisation in-app + téléchargement).
   * Propriété vérifiée : le document doit appartenir à un enfant du parent
   * connecté (assertStudentBelongsToGuardian).
   */
  @Get('documents/:documentId/file')
  async getDocumentFile(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Param('documentId') documentId: string,
    @Res() res: Response,
  ) {
    const doc: any = await this.prisma.$queryRawUnsafe(
      `SELECT id, "studentId", "fileName", "filePath", "mimeType"
         FROM "student_documents"
        WHERE id = $1 AND "tenantId" = $2 LIMIT 1`,
      documentId, tenantId,
    ).catch(() => []);
    if (!doc || doc.length === 0) {
      throw new NotFoundException('Document introuvable');
    }
    await this.assertStudentBelongsToGuardian(tenantId, user?.id, doc[0].studentId);

    const buffer: Buffer = await this.storage.downloadFile(doc[0].filePath);
    const safeName: string = doc[0].fileName || 'document.pdf';
    const ascii = safeName
      .normalize('NFD')
      .replace(/[\u0300-\u036f]/g, '')
      .replace(/[^a-zA-Z0-9._-]+/g, '_');

    res.setHeader('Content-Type', doc[0].mimeType || 'application/pdf');
    res.setHeader('Content-Length', String(buffer.length));
    // inline → visualisable in-app ; le client peut aussi l'enregistrer.
    res.setHeader(
      'Content-Disposition',
      `inline; filename="${ascii}"; filename*=UTF-8''${encodeURIComponent(safeName)}`,
    );
    res.send(buffer);
  }
}
