import { Injectable, Logger, BadRequestException } from '@nestjs/common';
import { PrismaService } from '../database/prisma.service';
import { prismaCreateDefaults } from '../common/utils/prisma-helpers';

/**
 * ============================================================================
 * BilingualStructureService — Auto-création de la structure pédagogique EN
 * ============================================================================
 *
 * ⭐ BUT : Quand le mode bilingue est activé dans Settings → Bilingue, on
 *    crée automatiquement la structure pédagogique EN correspondante à la
 *    structure FR existante. Pareil quand l'utilisateur crée manuellement
 *    une nouvelle classe FR — l'équivalent EN est créé à la volée.
 *
 * ⭐ MAPPING FR → EN (conforme au système éducatif anglophone nigérian/béninois):
 *
 *    Classes (Grades) :
 *      Maternelle 1 → Nursery 1     (code MAT1 → NUR1)
 *      Maternelle 2 → Nursery 2     (code MAT2 → NUR2)
 *      CI           → Primary 1     (code CI   → P1)
 *      CP           → Primary 2     (code CP   → P2)
 *      CE1          → Primary 3     (code CE1  → P3)
 *      CE2          → Primary 4     (code CE2  → P4)
 *      CM1          → Primary 5     (code CM1  → P5)
 *      CM2          → Primary 6     (code CM2  → P6)
 *
 *    Niveaux :
 *      MATERNELLE → NURSERY
 *      PRIMAIRE   → PRIMARY
 *      (SECONDAIRE laissé pour plus tard — hors scope de cette V1)
 *
 * ⭐ AUCUNE duplication des élèves. Les élèves restent inscrits dans les
 *    sections FR. Les sections EN sont des miroirs vides (le teacher y
 *    saisit ses planifications/cahiers journal pour la piste EN, mais
 *    les effectifs restent comptabilisés dans la section FR).
 *
 * ⭐ OPÉRATIONS IDEMPOTENTES : si la structure EN existe déjà, on ne recrée
 *    pas. On peut appeler seedEnglishStructureForTenant() plusieurs fois.
 *
 * ⭐ AUCUNE OPÉRATION SUR LE SECONDAIRE dans cette V1. L'utilisateur a
 *    explicitement demandé de laisser le secondaire de côté pour l'instant.
 *
 * ⭐ MODÈLES PRISMA (vérifié dans schema.prisma) :
 *    - EducationLevel : tenantId, name, isEnabled, order  (PAS de isActive !)
 *    - EducationCycle : levelId, name, order  (PAS de tenantId, PAS de isActive !)
 *    - EducationGrade : cycleId, name, code, order, isEnabled  (PAS de tenantId, PAS de isActive !)
 *    - Classroom      : tenantId, academicYearId, gradeId, name, code, capacity, isActive, isArchived
 *    - AcademicLevel  : tenantId, academicYearId, name, orderIndex, isActive
 *    - AcademicCycle  : tenantId, academicYearId, levelId, name, orderIndex, isActive
 *    - AcademicClass  : tenantId, academicYearId, levelId, cycleId, name, code, capacity, languageTrack, isActive
 * ============================================================================
 */

@Injectable()
export class BilingualStructureService {
  private readonly logger = new Logger(BilingualStructureService.name);

  constructor(private readonly prisma: PrismaService) {}

  // ─────────────────────────────────────────────────────────────────────────
  // Mapping FR → EN (constantes)
  // ─────────────────────────────────────────────────────────────────────────

  /** Mapping code de grade FR → (nom EN, code EN). Seulement MATERNELLE + PRIMAIRE. */
  private static readonly GRADE_FR_TO_EN: Record<string, { name: string; code: string }> = {
    MAT1: { name: 'Nursery 1', code: 'NUR1' },
    MAT2: { name: 'Nursery 2', code: 'NUR2' },
    CI:   { name: 'Primary 1', code: 'P1' },
    CP:   { name: 'Primary 2', code: 'P2' },
    CE1:  { name: 'Primary 3', code: 'P3' },
    CE2:  { name: 'Primary 4', code: 'P4' },
    CM1:  { name: 'Primary 5', code: 'P5' },
    CM2:  { name: 'Primary 6', code: 'P6' },
  };

  /** Mapping inverse code EN → code FR (pour retrouver la classe FR jumelle). */
  private static readonly GRADE_EN_TO_FR: Record<string, string> = Object.entries(
    BilingualStructureService.GRADE_FR_TO_EN,
  ).reduce((acc, [frCode, en]) => {
    acc[en.code] = frCode;
    return acc;
  }, {} as Record<string, string>);

  /** Mapping nom de niveau FR → EN. */
  private static readonly LEVEL_FR_TO_EN: Record<string, string> = {
    MATERNELLE: 'NURSERY',
    PRIMAIRE: 'PRIMARY',
  };

  /**
   * ⭐ Lookup case-insensitive dans une map.
   *    Les noms en DB peuvent être 'MATERNELLE', 'Maternelle', ou 'maternelle'
   *    selon comment ils ont été créés. Ce helper gère tous les cas.
   */
  private static lookupCI<T>(map: Record<string, T>, key: string | undefined | null): T | undefined {
    if (!key) return undefined;
    const lower = key.toLowerCase();
    for (const [k, v] of Object.entries(map)) {
      if (k.toLowerCase() === lower) return v;
    }
    return undefined;
  }

  /** Mapping nom de cycle FR → EN (les cycles correspondent 1:1 aux grades pour MATERNELLE+PRIMAIRE). */
  private static readonly CYCLE_FR_TO_EN: Record<string, string> = {
    'Maternelle 1': 'Nursery 1',
    'Maternelle 2': 'Nursery 2',
    CI: 'Primary 1',
    CP: 'Primary 2',
    CE1: 'Primary 3',
    CE2: 'Primary 4',
    CM1: 'Primary 5',
    CM2: 'Primary 6',
  };
  /**
   * ⭐ 2026-12-14 — Catalogue matières EN canonique (14) — miroir exact de
   * l'école démo et du backfill prod vérifié (commit 26c319d8). Programme
   * anglophone nigérian/béninois standard, Maternelle + Primaire.
   */
  private static readonly EN_SUBJECTS: Array<{ code: string; name: string; abbr: string }> = [
    { code: 'MATH-EN-01', name: 'Mathematics', abbr: 'MATH' },
    { code: 'ENG-EN-02', name: 'English Language', abbr: 'ENG' },
    { code: 'BS-EN-03', name: 'Basic Science', abbr: 'BS' },
    { code: 'SST-EN-04', name: 'Social Studies', abbr: 'SST' },
    { code: 'AGR-EN-05', name: 'Agricultural Science', abbr: 'AGR' },
    { code: 'CS-EN-06', name: 'Computer Science', abbr: 'CS' },
    { code: 'CIV-EN-07', name: 'Civic Education', abbr: 'CIV' },
    { code: 'VR-EN-08', name: 'Verbal Reasoning', abbr: 'VR' },
    { code: 'QR-EN-09', name: 'Quantitative Reasoning', abbr: 'QR' },
    { code: 'CCA-EN-10', name: 'Cultural and Creative Arts (CCA)', abbr: 'CCA' },
    { code: 'CRK-EN-11', name: 'Christian Religious Knowledge (CRK)', abbr: 'CRK' },
    { code: 'HW-EN-12', name: 'Handwriting', abbr: 'HW' },
    { code: 'DRW-EN-13', name: 'Drawing', abbr: 'DRW' },
    { code: 'PHE-EN-14', name: 'Physical and Health Education (PHE)', abbr: 'PHE' },
  ];


  /**
   * Traduit un nom de classe FR en nom EN.
   * Ex: "Sil CP A" → "Sil Primary 2 A"
   *     "CE1 B" → "Primary 3 B"
   *     "Maternelle 1" → "Nursery 1"
   *     "CM2 A" → "Primary 6 A"
   * Si la classe ne contient pas un code de niveau reconnu, on retourne le nom tel quel.
   */
  static translateClassNameFrToEn(frName: string): string {
    if (!frName) return '';
    let enName = frName;
    // Remplacer par ordre de longueur décroissante pour éviter les conflits
    const orderedKeys = ['Maternelle 1', 'Maternelle 2', 'CM1', 'CM2', 'CE1', 'CE2', 'CP', 'CI'];
    for (const frKey of orderedKeys) {
      const en = BilingualStructureService.CYCLE_FR_TO_EN[frKey];
      if (en && enName.includes(frKey)) {
        enName = enName.split(frKey).join(en);
        break;
      }
    }
    return enName;
  }

  /**
   * Traduit un code de classe FR en code EN.
   * Ex: "CI" → "P1", "MAT1" → "NUR1", "CE1_A" → "P3_A"
   * Si le code ne correspond à aucun grade FR reconnu, retourne le code tel quel.
   */
  static translateClassCodeFrToEn(frCode: string): string {
    if (!frCode) return '';
    if (BilingualStructureService.GRADE_FR_TO_EN[frCode]) {
      return BilingualStructureService.GRADE_FR_TO_EN[frCode].code;
    }
    for (const [frGrade, en] of Object.entries(BilingualStructureService.GRADE_FR_TO_EN)) {
      if (frCode.startsWith(frGrade)) {
        return frCode.replace(frGrade, en.code);
      }
    }
    return frCode;
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Phase 1 — Seed de la structure EN complète (appelé à l'activation bilingue)
  // ─────────────────────────────────────────────────────────────────────────

  /**
   * ⭐ Méthode principale — appelée quand le mode bilingue est activé.
   *    Crée l'ensemble de la structure EN miroir pour le tenant.
   *
   * Étapes (idempotentes — ne recrée pas ce qui existe déjà) :
   *   1. EducationLevel EN (NURSERY, PRIMARY)
   *   2. EducationCycle EN (Nursery 1, Nursery 2, Primary 1-6)
   *   3. EducationGrade EN (NUR1, NUR2, P1-P6)
   *   4. Classroom EN (pour chaque FR Classroom avec un grade dans le scope)
   *   5. AcademicLevel EN (NURSERY, PRIMARY)
   *   6. AcademicCycle EN (Nursery 1, Nursery 2, Primary 1-6)
   *   7. AcademicClass EN (languageTrack='EN', code P1-P6/NUR1-NUR2)
   *
   * ⚠️ Ne crée PAS :
   *   - Les sections physiques (Class) — créées à la volée par l'utilisateur
   *     automatiquement dans la section EN jumelle via le système de piste)
   *   - Les TeacherClassAssignment — l'utilisateur assigne les teachers manuellement
   *
   * ⭐ 2026-12-14 — GÉNÉRALISATION : le seed crée AUSSI les matières EN (catalogue
   *   canonique 14 matières × Maternelle/Primaire) et les cartes matières EN
   *   (class_subjects) sur chaque AcademicClass FR du scope bilingue.
   *   AVANT : « matières EN créées manuellement par l'admin » → une école bilingue
   *   sans matières EN était BLOQUÉE : impossible d'affecter son enseignant
   *   anglophone nulle part → la carte « Piste anglophone » du dashboard parent
   *   (web + mobile) n'apparaissait JAMAIS (cf. CSPEBE, débloquée par backfill
   *   manuel — commit 26c319d8). Désormais AUTOMATIQUE pour TOUTES les écoles
   *   bilingues, à l'activation comme au re-lancement manuel.
   */
  async seedEnglishStructureForTenant(tenantId: string): Promise<{
    educationLevelsCreated: number;
    educationCyclesCreated: number;
    educationGradesCreated: number;
    classroomsCreated: number;
    academicLevelsCreated: number;
    academicCyclesCreated: number;
    academicClassesCreated: number;
    skipped: number;
    // ⭐ 2026-12-14 — matières EN (généralisation)
    enSubjectsCreated: number;
    enClassSubjectsCreated: number;
  }> {
    this.logger.log(`[BilingualStructure] Seeding EN structure for tenant ${tenantId}`);

    const stats = {
      educationLevelsCreated: 0,
      educationCyclesCreated: 0,
      educationGradesCreated: 0,
      classroomsCreated: 0,
      academicLevelsCreated: 0,
      academicCyclesCreated: 0,
      academicClassesCreated: 0,
      skipped: 0,
      // ⭐ 2026-12-14 — matières EN (généralisation, cf. seedEnglishSubjectsForTenant)
      enSubjectsCreated: 0,
      enClassSubjectsCreated: 0,
    };

    // ─── Étape 1-3 : EducationLevel + EducationCycle + EducationGrade EN ───
    // ⭐ Attention aux champs Prisma réels :
    //    - EducationLevel : isEnabled (pas isActive)
    //    - EducationCycle : PAS de tenantId, PAS de isActive
    //    - EducationGrade : isEnabled (pas isActive), PAS de tenantId
    // ⭐ Recherche case-insensitive des niveaux FR (la DB peut contenir
    //    'MATERNELLE', 'Maternelle', ou 'maternelle' selon l'historique).
    for (const [frLevelName, enLevelName] of Object.entries(BilingualStructureService.LEVEL_FR_TO_EN)) {
      const frLevel = await this.prisma.educationLevel.findFirst({
        where: { tenantId, name: { equals: frLevelName, mode: 'insensitive' } },
        include: { cycles: { include: { grades: true } } },
      });
      if (!frLevel) {
        this.logger.debug(`[BilingualStructure] FR level ${frLevelName} not found — skipping`);
        continue;
      }

      // 1. Créer ou récupérer le niveau EN ( champ isEnabled, pas isActive )
      let enLevel = await this.prisma.educationLevel.findFirst({
        where: { tenantId, name: { equals: enLevelName, mode: 'insensitive' } },
      });
      if (!enLevel) {
        enLevel = await this.prisma.educationLevel.create({
          data: {
            ...prismaCreateDefaults(),
            tenantId,
            name: enLevelName,
            order: frLevel.order,
            isEnabled: true,
          },
        });
        stats.educationLevelsCreated++;
        this.logger.debug(`[BilingualStructure] Created EducationLevel EN: ${enLevelName}`);
      }

      // 2-3. Pour chaque cycle FR, créer le cycle EN + son grade EN
      //    ⭐ EducationCycle n'a PAS de tenantId ni isActive (uniquement levelId, name, order)
      for (const frCycle of frLevel.cycles) {
        const enCycleName = BilingualStructureService.lookupCI(BilingualStructureService.CYCLE_FR_TO_EN, frCycle.name);
        if (!enCycleName) {
          stats.skipped++;
          continue;
        }

        let enCycle = await this.prisma.educationCycle.findFirst({
          where: { levelId: enLevel.id, name: enCycleName },
        });
        if (!enCycle) {
          enCycle = await this.prisma.educationCycle.create({
            data: {
              ...prismaCreateDefaults(),
              levelId: enLevel.id,
              name: enCycleName,
              order: frCycle.order,
            },
          });
          stats.educationCyclesCreated++;
        }

        // ⭐ EducationGrade : isEnabled (pas isActive), PAS de tenantId
        for (const frGrade of frCycle.grades) {
          const enGradeInfo = BilingualStructureService.lookupCI(BilingualStructureService.GRADE_FR_TO_EN, frGrade.code);
          if (!enGradeInfo) {
            stats.skipped++;
            continue;
          }
          // ⭐ EducationGrade n'a pas de contrainte d'unicité sur (tenantId, code) —
          //    seulement sur (cycleId, code). Donc on cherche par cycleId+code.
          const existingEnGrade = await this.prisma.educationGrade.findFirst({
            where: { cycleId: enCycle.id, code: enGradeInfo.code },
          });
          if (existingEnGrade) continue;
          await this.prisma.educationGrade.create({
            data: {
              ...prismaCreateDefaults(),
              cycleId: enCycle.id,
              name: enGradeInfo.name,
              code: enGradeInfo.code,
              order: frGrade.order,
              isEnabled: true,
            },
          });
          stats.educationGradesCreated++;
        }
      }
    }

    // ─── Étape 4 : Classroom EN — pour chaque FR Classroom dans le scope ───
    //    ⭐ On parcourt TOUTES les années académiques du tenant pour que le seed
    //    rattrape aussi les classes créées AVANT l'activation du mode bilingue.
    //    Opération idempotente : ne recrée pas ce qui existe déjà.
    //    ⭐ Recherche case-insensitive des grade codes (la DB peut contenir
    //    'CI', 'ci', ou 'Ci' selon l'historique de saisie).
    const frGradeCodes = Object.keys(BilingualStructureService.GRADE_FR_TO_EN);
    const academicYears = await this.prisma.academicYear.findMany({
      where: { tenantId },
      select: { id: true },
    });

    for (const year of academicYears) {
      const frClassrooms = await this.prisma.classroom.findMany({
        where: {
          tenantId,
          academicYearId: year.id,
          isArchived: false,
          grade: { code: { in: frGradeCodes, mode: 'insensitive' } },
        },
        include: {
          grade: {
            include: {
              cycle: {
                include: {
                  level: true, // ⭐ pour connaître le niveau FR (MATERNELLE/PRIMAIRE)
                },
              },
            },
          },
        },
      });

      this.logger.debug(`[BilingualStructure] Year ${year.id}: found ${frClassrooms.length} FR classrooms to mirror`);

      for (const frClassroom of frClassrooms) {
        const enGradeInfo = BilingualStructureService.lookupCI(
          BilingualStructureService.GRADE_FR_TO_EN,
          frClassroom.grade.code,
        );
        if (!enGradeInfo) {
          this.logger.warn(`[BilingualStructure] Classroom ${frClassroom.name}: grade code '${frClassroom.grade.code}' not in mapping — skipping`);
          continue;
        }

        // ⭐ Déterminer le niveau EN correspondant au niveau FR du classroom
        //    ex: frClassroom.grade.cycle.level.name = 'PRIMAIRE' → enLevelName = 'PRIMARY'
        //    ⭐ Case-insensitive: 'Primaire', 'PRIMAIRE', 'primaire' → tous mappent vers 'PRIMARY'
        const frLevelName = frClassroom.grade?.cycle?.level?.name || '';
        const enLevelName = BilingualStructureService.lookupCI(
          BilingualStructureService.LEVEL_FR_TO_EN,
          frLevelName,
        );
        if (!enLevelName) {
          this.logger.warn(
            `[BilingualStructure] Classroom ${frClassroom.name}: FR level '${frLevelName}' not in mapping — skipping (likely SECONDAIRE or custom level)`,
          );
          stats.skipped++;
          continue;
        }

        // ⭐ Trouver le niveau EN SPÉCIFIQUE (NURSERY ou PRIMARY, pas n'importe lequel)
        const enLevel = await this.prisma.educationLevel.findFirst({
          where: { tenantId, name: { equals: enLevelName, mode: 'insensitive' } },
        });
        if (!enLevel) {
          this.logger.warn(`[BilingualStructure] Classroom ${frClassroom.name}: EN level '${enLevelName}' not found — skipping`);
          continue;
        }

        // ⭐ Trouver le cycle EN qui porte le même nom que le grade EN
        //    ex: pour CE2 → enGradeInfo.name = 'Primary 4' → cycle EN 'Primary 4'
        const enCycle = await this.prisma.educationCycle.findFirst({
          where: { levelId: enLevel.id, name: { equals: enGradeInfo.name, mode: 'insensitive' } },
        });
        if (!enCycle) {
          this.logger.warn(`[BilingualStructure] Classroom ${frClassroom.name}: EN cycle '${enGradeInfo.name}' not found — skipping`);
          continue;
        }

        // ⭐ Trouver le grade EN dans ce cycle
        const enGrade = await this.prisma.educationGrade.findFirst({
          where: { cycleId: enCycle.id, code: enGradeInfo.code },
        });
        if (!enGrade) {
          this.logger.warn(`[BilingualStructure] Classroom ${frClassroom.name}: EN grade '${enGradeInfo.code}' not found — skipping`);
          continue;
        }

        const enName = BilingualStructureService.translateClassNameFrToEn(frClassroom.name);
        const enCode = BilingualStructureService.translateClassCodeFrToEn(frClassroom.code || frClassroom.name);

        const existing = await this.prisma.classroom.findFirst({
          where: { tenantId, academicYearId: year.id, name: enName },
        });
        if (existing) continue;

        await this.prisma.classroom.create({
          data: {
            ...prismaCreateDefaults(),
            tenantId,
            academicYearId: year.id,
            gradeId: enGrade.id,
            name: enName,
            code: enCode,
            capacity: frClassroom.capacity,
            isActive: true,
            isArchived: false,
          },
        });
        stats.classroomsCreated++;
      }
    }

    // ─── Étape 5-7 : AcademicLevel + AcademicCycle + AcademicClass EN ───
    // ⭐ AcademicLevel/AcademicCycle utilisent orderIndex (pas order) et isActive
    for (const year of academicYears) {
      const frAcademicLevels = await this.prisma.academicLevel.findMany({
        where: { tenantId, academicYearId: year.id },
        include: {
          cycles: {
            include: {
              classes: true,
            },
          },
        },
      });

      for (const frAcademicLevel of frAcademicLevels) {
        // ⭐ Case-insensitive: 'Maternelle', 'MATERNELLE', 'Primaire', 'PRIMAIRE' → tous mappent
        const enLevelName = BilingualStructureService.lookupCI(
          BilingualStructureService.LEVEL_FR_TO_EN,
          frAcademicLevel.name,
        );
        if (!enLevelName) {
          this.logger.debug(`[BilingualStructure] AcademicLevel '${frAcademicLevel.name}' not in mapping — skipping`);
          continue;
        }

        // 5. Créer AcademicLevel EN (orderIndex, pas order)
        let enAcademicLevel = await this.prisma.academicLevel.findFirst({
          where: { tenantId, academicYearId: year.id, name: { equals: enLevelName, mode: 'insensitive' } },
        });
        if (!enAcademicLevel) {
          enAcademicLevel = await this.prisma.academicLevel.create({
            data: {
              ...prismaCreateDefaults(),
              tenantId,
              academicYearId: year.id,
              name: enLevelName,
              orderIndex: frAcademicLevel.orderIndex,
              isActive: true,
            },
          });
          stats.academicLevelsCreated++;
        }

        // 6-7. Pour chaque cycle FR, créer l'AcademicCycle EN + AcademicClass EN
        for (const frAcademicCycle of frAcademicLevel.cycles) {
          const enCycleName = BilingualStructureService.lookupCI(
            BilingualStructureService.CYCLE_FR_TO_EN,
            frAcademicCycle.name,
          );
          if (!enCycleName) continue;

          // ⭐ AcademicCycle a bien tenantId, academicYearId, levelId, orderIndex, isActive
          //    ⚠️ PAS de champ 'code' sur AcademicCycle (uniquement name)
          let enAcademicCycle = await this.prisma.academicCycle.findFirst({
            where: { tenantId, academicYearId: year.id, levelId: enAcademicLevel.id, name: { equals: enCycleName, mode: 'insensitive' } },
          });
          if (!enAcademicCycle) {
            enAcademicCycle = await this.prisma.academicCycle.create({
              data: {
                ...prismaCreateDefaults(),
                tenantId,
                academicYearId: year.id,
                levelId: enAcademicLevel.id,
                name: enCycleName,
                orderIndex: frAcademicCycle.orderIndex,
                isActive: true,
              },
            });
            stats.academicCyclesCreated++;
          }

          // Pour chaque AcademicClass FR, créer l'AcademicClass EN
          for (const frAcademicClass of frAcademicCycle.classes) {
            const frGradeCode = frAcademicClass.code?.split('_')[0] || frAcademicClass.code;
            // ⭐ Case-insensitive grade code lookup
            const enGradeInfo = BilingualStructureService.lookupCI(
              BilingualStructureService.GRADE_FR_TO_EN,
              frGradeCode,
            );
            if (!enGradeInfo) {
              this.logger.debug(`[BilingualStructure] AcademicClass '${frAcademicClass.name}' (code='${frAcademicClass.code}'): grade code '${frGradeCode}' not in mapping — skipping`);
              continue;
            }

            const enClassName = BilingualStructureService.translateClassNameFrToEn(frAcademicClass.name);
            const enClassCode = BilingualStructureService.translateClassCodeFrToEn(frAcademicClass.code);

            const existing = await this.prisma.academicClass.findFirst({
              where: { tenantId, academicYearId: year.id, code: enClassCode },
            });
            if (existing) continue;

            await this.prisma.academicClass.create({
              data: {
                ...prismaCreateDefaults(),
                tenantId,
                academicYearId: year.id,
                levelId: enAcademicLevel.id,
                cycleId: enAcademicCycle.id,
                name: enClassName,
                code: enClassCode,
                capacity: frAcademicClass.capacity,
                languageTrack: 'EN',
                isActive: true,
              },
            });
            stats.academicClassesCreated++;
          }
        }
      }
    }

    // ⭐ 2026-12-14 — GÉNÉRALISATION : matières EN + cartes matières EN.
    //    Voir seedEnglishSubjectsForTenant ci-dessous. Non-bloquant : la
    //    structure EN déjà créée plus haut reste valable même si cette étape échoue.
    try {
      const subjStats = await this.seedEnglishSubjectsForTenant(tenantId);
      stats.enSubjectsCreated = subjStats.subjectsCreated;
      stats.enClassSubjectsCreated = subjStats.classSubjectsCreated;
    } catch (subjErr: any) {
      this.logger.warn(
        `[BilingualStructure] EN subject seeding failed for tenant ${tenantId} (non-bloquant): ${subjErr.message}`,
      );
    }

    this.logger.log(
      `[BilingualStructure] Seed complete for tenant ${tenantId}: ` +
        `${stats.educationLevelsCreated} levels, ${stats.educationCyclesCreated} cycles, ` +
        `${stats.educationGradesCreated} grades, ${stats.classroomsCreated} classrooms, ` +
        `${stats.academicLevelsCreated} academic levels, ${stats.academicCyclesCreated} academic cycles, ` +
        `${stats.academicClassesCreated} academic classes, ` +
        `${stats.enSubjectsCreated} EN subjects, ${stats.enClassSubjectsCreated} EN class_subjects, ` +
        `${stats.skipped} skipped (out of scope)`,
    );

    return stats;
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Phase 1bis — 2026-12-14 — Matières EN : généralisation pour TOUTES les
  // écoles bilingues (fini le backfill manuel école par école)
  // ─────────────────────────────────────────────────────────────────────────

  /**
   * ⭐ 2026-12-14 — Seed des matières anglophones + cartes matières (class_subjects).
   *
   * POURQUOI : resolveClassTeachers (parent-portal) résout l'enseignant EN via
   * les TCA posées sur les matières EN des classes FR (pattern école démo) ou
   * via la section EN miroir. Sans matières EN dans le catalogue du tenant,
   * l'école ne peut affecter son enseignant anglophone NULLE PART → teacherEn
   * reste null → la carte « Piste anglophone » du dashboard parent (web + mobile)
   * n'apparaît jamais. Ce seed garantit que CHAQUE école bilingue dispose du
   * catalogue et des cartes, à l'activation du mode bilingue comme au
   * re-lancement manuel (POST /settings/bilingual/seed-en-structure).
   *
   * IDÉMPOTENT — ne recrée rien de ce qui existe déjà (mêmes règles que le
   * backfill vérifié en prod, commit 26c319d8) :
   *   1. Catalogue EN canonique (14 matières, programme anglophone
   *      nigérian/béninois standard) par niveau existant (Maternelle et/ou
   *      Primaire — chaque niveau est traité indépendamment) ;
   *   2. class_subjects EN sur chaque AcademicClass FR du scope bilingue
   *      (MAT1, MAT2, CI…CM2, suffixes _… acceptés), weeklyHours/coefficient
   *      en miroir des lignes FR de la classe.
   * Ne crée PAS d'affectations (TCA) — l'école affecte ses enseignants dans
   * Enseignants & Affectations (bascule « Piste EN ») ; la carte parent
   * apparaît dès qu'un enseignant est affecté.
   */
  async seedEnglishSubjectsForTenant(tenantId: string): Promise<{
    subjectsCreated: number;
    classSubjectsCreated: number;
  }> {
    const stats = { subjectsCreated: 0, classSubjectsCreated: 0 };

    // Année courante du tenant — même convention que le backfill vérifié :
    // l'année qui porte le plus de class_subjects, sinon la dernière par label.
    const grouped = await this.prisma.classSubject.groupBy({
      by: ['academicYearId'],
      where: { tenantId },
      _count: { academicYearId: true },
    });
    let yearId: string | undefined;
    if (grouped.length) {
      yearId = [...grouped].sort(
        (a, b) => b._count.academicYearId - a._count.academicYearId,
      )[0].academicYearId;
    }
    if (!yearId) {
      const y = await this.prisma.academicYear.findFirst({
        where: { tenantId },
        orderBy: { label: 'desc' },
      });
      yearId = y?.id;
    }
    if (!yearId) {
      this.logger.warn(
        `[BilingualStructure] No academic year for tenant ${tenantId} — EN subject seeding skipped`,
      );
      return stats;
    }

    // 1. Catalogue EN par niveau existant (Maternelle et/ou Primaire,
    //    indépendamment — une école sans maternelle reçoit quand même sa
    //    piste EN sur le Primaire).
    const levels = await this.prisma.schoolLevel.findMany({
      where: { tenantId },
      select: { id: true, name: true },
    });
    const maternelle = levels.find((l) => (l.name || '').toLowerCase().startsWith('matern'));
    const primaire = levels.find((l) => (l.name || '').toLowerCase().startsWith('prima'));
    for (const level of [maternelle, primaire]) {
      if (!level) continue;
      const { created } = await this.ensureEnSubjectCatalogForLevel(tenantId, yearId, level);
      stats.subjectsCreated += created;
    }

    // 2. Cartes matières EN sur chaque AcademicClass FR du scope bilingue.
    const allFr = await this.prisma.academicClass.findMany({
      where: {
        tenantId,
        academicYearId: yearId,
        OR: [{ languageTrack: null }, { languageTrack: 'FR' }],
      },
      select: { id: true, code: true },
    });
    const inScope = allFr.filter((ac) =>
      BilingualStructureService.lookupCI(
        BilingualStructureService.GRADE_FR_TO_EN,
        (ac.code || '').split('_')[0] || ac.code || '',
      ) != null,
    );
    for (const ac of inScope) {
      stats.classSubjectsCreated += await this.ensureEnSubjectCardsForFrClass(tenantId, yearId, ac.id);
    }

    this.logger.log(
      `[BilingualStructure] EN subjects seeded for tenant ${tenantId}: ` +
        `${stats.subjectsCreated} subjects, ${stats.classSubjectsCreated} class_subjects ` +
        `(${inScope.length} FR class(es) in scope: ${inScope.map((c) => c.code).join(', ')})`,
    );
    return stats;
  }

  /**
   * Catalogue EN canonique d'un niveau — 14 matières (miroir exact de l'école
   * démo / du backfill prod vérifié). Idempotent : conserve les lignes
   * existantes, ne touche jamais aux matières EN personnalisées de l'école.
   */
  private async ensureEnSubjectCatalogForLevel(
    tenantId: string,
    academicYearId: string,
    level: { id: string; name: string },
  ): Promise<{ subjects: Array<{ id: string }>; created: number }> {
    // weeklyHours du Subject : miroir des matières FR du niveau, sinon 120/240.
    const frRows = await this.prisma.subject.findMany({
      where: { tenantId, academicYearId, schoolLevelId: level.id, language: 'FR' },
      select: { weeklyHours: true },
    });
    const wh =
      frRows.map((r) => r.weeklyHours).find((v) => v != null) ??
      ((level.name || '').toLowerCase().startsWith('matern') ? 120 : 240);

    const subjects: Array<{ id: string }> = [];
    let created = 0;
    for (const s of BilingualStructureService.EN_SUBJECTS) {
      const existing = await this.prisma.subject.findFirst({
        where: { tenantId, academicYearId, schoolLevelId: level.id, code: s.code },
        select: { id: true },
      });
      if (existing) {
        subjects.push(existing);
        continue;
      }
      const row = await this.prisma.subject.create({
        data: {
          ...prismaCreateDefaults(),
          tenantId,
          academicYearId,
          schoolLevelId: level.id,
          academicTrackId: null,
          name: s.name,
          code: s.code,
          abbreviation: s.abbr,
          coefficient: 1,
          language: 'EN',
          weeklyHours: wh,
          description: null,
        },
      });
      created++;
      subjects.push(row);
    }
    return { subjects, created };
  }

  /**
   * Cartes matières EN (class_subjects) d'une AcademicClass FR — posées sur la
   * classe FR (pattern école démo : academicClassId → classe officielle FR,
   * classId null), weeklyHours/coefficient en miroir des lignes FR de la
   * classe. Idempotent. Crée le catalogue du niveau au besoin (généralisation :
   * fonctionne même si le seed complet n'a jamais été re-lancé). Retourne le
   * nombre de cartes créées.
   */
  private async ensureEnSubjectCardsForFrClass(
    tenantId: string,
    academicYearId: string,
    frAcademicClassId: string,
  ): Promise<number> {
    // Classe FR + scope (grade bilingue MAT1…CM2, préfixe du code avant '_')
    const frAc = await this.prisma.academicClass.findFirst({
      where: { id: frAcademicClassId, tenantId },
      select: { id: true, code: true },
    });
    if (!frAc) return 0;
    const gradeCode = (frAc.code || '').split('_')[0] || frAc.code || '';
    if (!BilingualStructureService.lookupCI(BilingualStructureService.GRADE_FR_TO_EN, gradeCode)) return 0;

    // Niveau de la classe : via les matières FR liées (schoolLevelId), sinon
    // heuristique du code (MAT* → Maternelle, sinon Primaire).
    const levels = await this.prisma.schoolLevel.findMany({
      where: { tenantId },
      select: { id: true, name: true },
    });
    const maternelle = levels.find((l) => (l.name || '').toLowerCase().startsWith('matern'));
    const primaire = levels.find((l) => (l.name || '').toLowerCase().startsWith('prima'));
    const linked = await this.prisma.classSubject.findFirst({
      where: { academicClassId: frAc.id, subject: { language: 'FR' } },
      include: { subject: { select: { schoolLevelId: true } } },
    });
    const linkedLevelId = linked?.subject.schoolLevelId;
    const level =
      linkedLevelId === maternelle?.id ? maternelle :
      linkedLevelId === primaire?.id ? primaire :
      /^MAT/i.test(frAc.code || '') ? maternelle : primaire;
    if (!level) return 0;

    // Catalogue EN du niveau (créé si absent — d'où la généralisation)
    const { subjects } = await this.ensureEnSubjectCatalogForLevel(tenantId, academicYearId, level);

    // Valeurs miroir FR de la classe (MIN des lignes FR, comme le backfill)
    const agg = await this.prisma.classSubject.aggregate({
      where: { academicClassId: frAc.id, subject: { language: 'FR' } },
      _min: { weeklyHours: true, coefficient: true },
    });
    const wh = agg._min.weeklyHours ?? 0;
    const coef = agg._min.coefficient ?? 1;

    let created = 0;
    for (const subj of subjects) {
      const existing = await this.prisma.classSubject.findFirst({
        where: { academicClassId: frAc.id, subjectId: subj.id, academicYearId },
        select: { id: true },
      });
      if (existing) continue;
      await this.prisma.classSubject.create({
        data: {
          ...prismaCreateDefaults(),
          tenantId,
          classId: null,
          subjectId: subj.id,
          academicYearId,
          weeklyHours: wh,
          academicClassId: frAc.id,
          coefficient: coef,
        },
      });
      created++;
    }
    return created;
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Phase 2 — Auto-création à la volée
  // ─────────────────────────────────────────────────────────────────────────

  /**
   * À appeler APRÈS création d'un Classroom FR (dans education-structure.service.ts → createClassroom).
   * Crée le Classroom EN miroir si le grade FR est dans le scope (MATERNELLE+PRIMAIRE).
   */
  async autoCreateEnClassroomForFrClassroom(
    tenantId: string,
    frClassroom: { id: string; gradeId: string; name: string; code: string | null; capacity: number | null; academicYearId: string },
  ): Promise<{ id: string; name: string; code: string | null } | null> {
    const bilingualEnabled = await this.isBilingualEnabled(tenantId);
    if (!bilingualEnabled) return null;

    const frGrade = await this.prisma.educationGrade.findUnique({
      where: { id: frClassroom.gradeId },
      include: { cycle: { include: { level: true } } },
    });
    if (!frGrade) return null;

    const enGradeInfo = BilingualStructureService.lookupCI(BilingualStructureService.GRADE_FR_TO_EN, frGrade.code);
    if (!enGradeInfo) return null;

    // ⭐ Déterminer le niveau EN correspondant au niveau FR du classroom
    //    ex: frGrade.cycle.level.name = 'PRIMAIRE' → enLevelName = 'PRIMARY'
    //    ⭐ Case-insensitive: gère 'Primaire', 'PRIMAIRE', etc.
    const frLevelName = frGrade?.cycle?.level?.name || '';
    const enLevelName = BilingualStructureService.lookupCI(BilingualStructureService.LEVEL_FR_TO_EN, frLevelName);
    if (!enLevelName) return null; // Niveau FR hors scope (ex: SECONDAIRE)

    // ⭐ Trouver le niveau EN SPÉCIFIQUE (NURSERY ou PRIMARY, pas n'importe lequel)
    const enLevel = await this.prisma.educationLevel.findFirst({
      where: { tenantId, name: { equals: enLevelName, mode: 'insensitive' } },
    });
    if (!enLevel) return null;

    // ⭐ Trouver le cycle EN qui porte le même nom que le grade EN
    const enCycle = await this.prisma.educationCycle.findFirst({
      where: { levelId: enLevel.id, name: { equals: enGradeInfo.name, mode: 'insensitive' } },
    });
    if (!enCycle) return null;

    // ⭐ Trouver le grade EN dans ce cycle
    const enGrade = await this.prisma.educationGrade.findFirst({
      where: { cycleId: enCycle.id, code: enGradeInfo.code },
    });
    if (!enGrade) {
      this.logger.warn(`[BilingualStructure] EN grade ${enGradeInfo.code} not found — run seedEnglishStructureForTenant first`);
      return null;
    }

    const enName = BilingualStructureService.translateClassNameFrToEn(frClassroom.name);
    const enCode = BilingualStructureService.translateClassCodeFrToEn(frClassroom.code || frClassroom.name);

    const existing = await this.prisma.classroom.findFirst({
      where: { tenantId, academicYearId: frClassroom.academicYearId, name: enName },
    });
    if (existing) return existing;

    const enClassroom = await this.prisma.classroom.create({
      data: {
        ...prismaCreateDefaults(),
        tenantId,
        academicYearId: frClassroom.academicYearId,
        gradeId: enGrade.id,
        name: enName,
        code: enCode,
        capacity: frClassroom.capacity,
        isActive: true,
        isArchived: false,
      },
    });
    this.logger.log(`[BilingualStructure] Auto-created EN Classroom ${enName} for FR ${frClassroom.name}`);
    return enClassroom;
  }

  /**
   * À appeler APRÈS création d'une AcademicClass FR.
   * Crée l'AcademicClass EN miroir si elle est dans le scope.
   */
  async autoCreateEnAcademicClassForFrAcademicClass(
    tenantId: string,
    frAcademicClass: { id: string; levelId: string; cycleId: string; name: string; code: string; capacity: number | null; academicYearId: string },
  ): Promise<{ id: string; name: string; code: string } | null> {
    const bilingualEnabled = await this.isBilingualEnabled(tenantId);
    if (!bilingualEnabled) return null;

    // ⭐ 2026-12-14 — GÉNÉRALISATION : garantir les cartes matières EN sur la
    // classe FR nouvellement créée (catalogue créé au besoin) pour que l'école
    // puisse affecter immédiatement un enseignant anglophone à cette classe.
    try {
      await this.ensureEnSubjectCardsForFrClass(tenantId, frAcademicClass.academicYearId, frAcademicClass.id);
    } catch (e: any) {
      this.logger.warn(`[BilingualStructure] Failed to ensure EN subject cards for ${frAcademicClass.code}: ${e.message}`);
    }

    const frLevel = await this.prisma.academicLevel.findUnique({
      where: { id: frAcademicClass.levelId },
    });
    if (!frLevel) return null;
    // ⭐ Case-insensitive level name lookup
    const enLevelName = BilingualStructureService.lookupCI(BilingualStructureService.LEVEL_FR_TO_EN, frLevel.name);
    if (!enLevelName) return null;

    const frCycle = await this.prisma.academicCycle.findUnique({
      where: { id: frAcademicClass.cycleId },
    });
    if (!frCycle) return null;
    // ⭐ Case-insensitive cycle name lookup
    const enCycleName = BilingualStructureService.lookupCI(BilingualStructureService.CYCLE_FR_TO_EN, frCycle.name);
    if (!enCycleName) return null;

    const enAcademicLevel = await this.prisma.academicLevel.findFirst({
      where: { tenantId, academicYearId: frAcademicClass.academicYearId, name: { equals: enLevelName, mode: 'insensitive' } },
    });
    if (!enAcademicLevel) return null;

    const enAcademicCycle = await this.prisma.academicCycle.findFirst({
      where: { tenantId, academicYearId: frAcademicClass.academicYearId, levelId: enAcademicLevel.id, name: { equals: enCycleName, mode: 'insensitive' } },
    });
    if (!enAcademicCycle) return null;

    const enClassName = BilingualStructureService.translateClassNameFrToEn(frAcademicClass.name);
    const enClassCode = BilingualStructureService.translateClassCodeFrToEn(frAcademicClass.code);

    const existing = await this.prisma.academicClass.findFirst({
      where: { tenantId, academicYearId: frAcademicClass.academicYearId, code: enClassCode },
    });
    if (existing) return existing;

    const enAcademicClass = await this.prisma.academicClass.create({
      data: {
        ...prismaCreateDefaults(),
        tenantId,
        academicYearId: frAcademicClass.academicYearId,
        levelId: enAcademicLevel.id,
        cycleId: enAcademicCycle.id,
        name: enClassName,
        code: enClassCode,
        capacity: frAcademicClass.capacity,
        languageTrack: 'EN',
        isActive: true,
      },
    });
    this.logger.log(`[BilingualStructure] Auto-created EN AcademicClass ${enClassName} for FR ${frAcademicClass.name}`);
    return enAcademicClass;
  }

  /**
   * À appeler APRÈS création d'une section physique FR (Class).
   * Crée la section EN miroir si l'AcademicClass FR est dans le scope.
   *
   * ⚠️ NE duplique PAS les élèves. La section EN est vide.
   */
  async autoCreateEnSectionForFrSection(
    tenantId: string,
    frSection: { id: string; name: string; code: string; officialClassId: string | null; schoolLevelId: string; academicYearId: string; capacity: number | null },
  ): Promise<{ id: string; name: string; code: string } | null> {
    const bilingualEnabled = await this.isBilingualEnabled(tenantId);
    if (!bilingualEnabled) return null;

    if (!frSection.officialClassId) return null;

    const frAcademicClass = await this.prisma.academicClass.findFirst({
      where: { id: frSection.officialClassId, tenantId },
    });
    if (!frAcademicClass) return null;

    // ⭐ 2026-12-14 — GÉNÉRALISATION : idem pour une nouvelle section FR —
    // sa classe officielle FR doit porter les cartes matières EN (catalogue
    // créé au besoin), sinon l'école ne peut y affecter aucun enseignant EN.
    try {
      await this.ensureEnSubjectCardsForFrClass(tenantId, frSection.academicYearId, frAcademicClass.id);
    } catch (e: any) {
      this.logger.warn(`[BilingualStructure] Failed to ensure EN subject cards for ${frAcademicClass.code}: ${e.message}`);
    }

    const frGradeCode = frAcademicClass.code?.split('_')[0] || frAcademicClass.code;
    const enGradeInfo = BilingualStructureService.GRADE_FR_TO_EN[frGradeCode];
    if (!enGradeInfo) return null;

    const enClassCode = BilingualStructureService.translateClassCodeFrToEn(frAcademicClass.code);
    const enAcademicClass = await this.prisma.academicClass.findFirst({
      where: { tenantId, academicYearId: frSection.academicYearId, code: enClassCode },
    });
    if (!enAcademicClass) return null;

    const enTrack = await this.prisma.academicTrack.findFirst({
      where: { tenantId, code: 'EN' },
    });

    const enName = BilingualStructureService.translateClassNameFrToEn(frSection.name);
    const enCode = BilingualStructureService.translateClassCodeFrToEn(frSection.code);

    const existing = await this.prisma.class.findFirst({
      where: { tenantId, academicYearId: frSection.academicYearId, code: enCode, language: 'EN' },
    });
    if (existing) return existing;

    const enSection = await this.prisma.class.create({
      data: {
        ...prismaCreateDefaults(),
        tenantId,
        academicYearId: frSection.academicYearId,
        schoolLevelId: frSection.schoolLevelId,
        academicTrackId: enTrack?.id || null,
        officialClassId: enAcademicClass.id,
        language: 'EN',
        name: enName,
        code: enCode,
        capacity: frSection.capacity,
      },
    });
    this.logger.log(`[BilingualStructure] Auto-created EN section ${enName} for FR ${frSection.name}`);
    return enSection;
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Helper — vérifier si le mode bilingue est activé
  // ─────────────────────────────────────────────────────────────────────────

  private async isBilingualEnabled(tenantId: string): Promise<boolean> {
    const settings = await this.prisma.settingsBilingual.findUnique({
      where: { tenantId },
      select: { isEnabled: true },
    });
    return !!settings?.isEnabled;
  }
}
