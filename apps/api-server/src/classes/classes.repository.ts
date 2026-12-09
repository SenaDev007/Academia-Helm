import { Injectable } from '@nestjs/common';
import { PrismaService } from '../database/prisma.service';
import { AccessScope } from '../common/context/access-scope.service';

@Injectable()
export class ClassesRepository {
  constructor(private readonly prisma: PrismaService) {}

  /**
   * ⭐ ISOLATION PAR NIVEAU — périmètre serveur (AccessScopeService).
   *    - scope absent / non résolu / allLevels (promoteur, plateforme) → aucun
   *      filtre additionnel (comportement transverse inchangé) ;
   *    - compte restreint (staff/affectations RH/rôle suffixé) → les classes
   *      hors périmètre sont INVISIBLES, même sans header x-school-level-id
   *      (cas natif Flutter, appels BFF, anciens clients) ;
   *    - le filtre explicite (header/query) ne peut qu'AFFINER dans le
   *      périmètre — AccessScopeGuard renvoie déjà 403 hors périmètre.
   */
  private scopeLevelFilter(
    scope?: AccessScope | null,
    schoolLevelId?: string,
  ): Record<string, unknown> | null {
    const explicit =
      schoolLevelId && schoolLevelId !== 'ALL' ? schoolLevelId : null;
    if (explicit) return { schoolLevelId: explicit };
    if (!scope || !scope.resolved || scope.allLevels) return null;
    if (!scope.levelIds || scope.levelIds.length === 0) {
      // Périmètre résolu mais vide : compte sans niveau autorisé → rien.
      return { schoolLevelId: '__NO_LEVEL_IN_SCOPE__' };
    }
    return { schoolLevelId: { in: scope.levelIds } };
  }

  async create(classData: any): Promise<any> {
    return this.prisma.class.create({ data: classData });
  }

  async findOne(id: string, tenantId: string, schoolLevelId: string, scope?: AccessScope | null): Promise<any | null> {
    return this.prisma.class.findFirst({
      where: {
        id,
        tenantId,
        ...(this.scopeLevelFilter(scope, schoolLevelId) ?? {}),
      },
      include: { academicYear: true },
    });
  }

  async findAll(
    tenantId: string,
    schoolLevelId: string,
    pagination: { skip: number; take: number },
    academicYearId?: string,
    scope?: AccessScope | null,
  ): Promise<any[]> {
    const where: any = {
      tenantId,
      // ⭐ Exclure les classes physiques dont la classe officielle
      //    (AcademicClass) est désactivée. Une AcademicClass est désactivée
      //    quand son EducationGrade.isEnabled=false (propagé par
      //    syncAcademicClassesFromEducationSettings et setGradeEnabled).
      //    Cela permet de masquer dans tous les sélecteurs les classes
      //    désactivées par le promoteur dans Paramètres > Structure.
      //
      //    ⚠️ Cas particulier : les classes physiques legacy sans officialClassId
      //    (créées avant la migration 20260628) ne sont pas filtrées, car on
      //    ne peut pas déterminer leur état d'activation. On les conserve
      //    pour ne pas casser les données existantes.
      OR: [
        { officialClass: { is: { isActive: true } } },
        { officialClassId: null },
      ],
    };
    const include: any = {
      schoolLevel: true,
      officialClass: {
        select: {
          id: true,
          name: true,
          code: true,
          isActive: true,
          // ⭐ AcademicLevel n'a pas de champ 'code' (uniquement name, orderIndex, etc.)
          // Ne pas sélectionner 'code' sur level — Prisma lèverait une erreur.
          level: { select: { id: true, name: true } },
        },
      },
    };

    // 'ALL' ou absent → ne pas filtrer par niveau explicite — MAIS le périmètre
    // serveur (scope) s'applique quand même pour les comptes restreints.
    const levelFilter = this.scopeLevelFilter(scope, schoolLevelId);
    if (levelFilter) Object.assign(where, levelFilter);

    if (academicYearId) {
      where.academicYearId = academicYearId;
      include.academicYear = true;
    }

    const results = await this.prisma.class.findMany({
      where,
      include,
      orderBy: { name: 'asc' },
      skip: pagination.skip,
      take: pagination.take,
    });

    // ⭐ RÉORGANISATION 2026-11-17 (module Examens — onglet Évaluations, vue
    //    par classe) : attacher l'effectif actif de chaque classe (champ
    //    additif `studentCount`, ignoré par les consommateurs existants).
    //    Les classes physiques n'ont généralement PAS de lignes ClassStudent
    //    (0 en production) — la vérité « effectif » vit dans student_enrollments.
    //    Mêmes statuts actifs que la grille de saisie des notes
    //    (grades.service.getGradingSheet) : ADMITTED, PRE_REGISTERED, ACTIVE,
    //    ENROLLED, RE_ENROLLED, VALIDATED, CONFIRMED, PENDING — seuls
    //    WITHDRAWN/TRANSFERRED sont exclus.
    const classIds = results.map((c: any) => c.id);
    if (classIds.length > 0) {
      const enrollmentCounts: Array<{ classId: string; academicYearId: string; _count: { _all: number } }> =
        await this.prisma.studentEnrollment.groupBy({
          by: ['classId', 'academicYearId'],
          where: {
            tenantId,
            classId: { in: classIds },
            status: {
              in: [
                'ACTIVE', 'ADMITTED', 'ENROLLED', 'PRE_REGISTERED',
                'RE_ENROLLED', 'VALIDATED', 'CONFIRMED', 'PENDING',
              ],
            },
          },
          _count: { _all: true },
        });
      const countByClassYear = new Map<string, number>();
      for (const row of enrollmentCounts) {
        // Une classe est annuelle (classes.academicYearId) : on ne compte que
        // les inscriptions de SON année (les inscriptions d'une autre année
        // d'une classe historique homonyme ne doivent pas gonfler l'effectif).
        const key = `${row.classId}|${row.academicYearId}`;
        countByClassYear.set(key, row._count._all);
      }
      for (const c of results as any[]) {
        c.studentCount = countByClassYear.get(`${c.id}|${c.academicYearId}`) ?? 0;
      }
    }

    return results;
  }

  async count(
    tenantId: string,
    schoolLevelId: string,
    academicYearId?: string,
    scope?: AccessScope | null,
  ): Promise<number> {
    const where: any = {
      tenantId,
      // ⭐ Même filtre que findAll : exclure les classes dont l'officialClass
      //    est inactive (grade désactivé), sauf les classes legacy sans
      //    officialClassId.
      OR: [
        { officialClass: { is: { isActive: true } } },
        { officialClassId: null },
      ],
    };
    const levelFilter = this.scopeLevelFilter(scope, schoolLevelId);
    if (levelFilter) Object.assign(where, levelFilter);
    if (academicYearId) {
      where.academicYearId = academicYearId;
    }
    return this.prisma.class.count({ where });
  }

  async update(id: string, tenantId: string, classData: any): Promise<any> {
    await this.prisma.class.updateMany({
      where: { id, tenantId },
      data: classData,
    });
    return this.prisma.class.findFirst({
      where: { id, tenantId },
      include: { academicYear: true },
    });
  }

  async delete(id: string, tenantId: string): Promise<void> {
    await this.prisma.class.deleteMany({
      where: { id, tenantId },
    });

    // ⭐ FIX (sept. 2026 — retour promoteur) : nettoyer les artefacts Helm
    //    Connect de la classe supprimée (communauté de classe + conversation
    //    + participants + messages — les FK sont ON DELETE CASCADE). Sinon la
    //    communauté de classe restait visible dans Helm Connect. Best-effort :
    //    ne jamais bloquer la suppression (la sync auto purge en secours).
    try {
      await this.prisma.$executeRawUnsafe(
        `DELETE FROM chat_conversations WHERE id IN (
           SELECT g."conversationId" FROM chat_auto_groups g
           WHERE g."classId" = $1 AND g."conversationId" IS NOT NULL
         )`,
        id,
      );
      await this.prisma.$executeRawUnsafe(
        `DELETE FROM chat_auto_groups WHERE "classId" = $1`,
        id,
      );
    } catch {
      // silencieux — la purge de syncAutoGroups rattrapera
    }
  }
}
