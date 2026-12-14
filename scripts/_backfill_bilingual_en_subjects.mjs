/**
 * ⭐ BACKFILL BILINGUE — matières anglophones + programmes EN + affectations
 *    dérivées du cahier journal (preuves terrain).
 *
 * CONTEXTE (2026-12-14, école CSPEBE « Eveil d'Afrique Education ») :
 * Le portail parent n'affichait JAMAIS l'enseignant anglophone car :
 *   1. L'école bilingue (settings_bilingual.isEnabled) n'avait AUCUNE
 *      matière EN dans son catalogue (le seed « Créer la structure EN »
 *      crée les niveaux/cycles/grades/classes mais PAS les matières —
 *      par design elles sont créées manuellement) ;
 *   2. Donc aucune affectation EN (teacher_class_assignments) possible ;
 *   3. Donc resolveClassTeachers() (parent-portal) ne résolvait rien.
 *
 * Le pattern de référence est celui de l'école démo (tenant Academia Helm) :
 * chaque classe officielle FR (MAT1…CM2) porte 9 matières FR + 14 matières
 * EN dans class_subjects (academicClassId → AcademicClass FR), et les
 * enseignants EN sont affectés via TCA (classId = section FR) sur les
 * matières EN. Le dashboard parent résout alors teacherEn via le repli
 * pickEn(frRows) — commit 9ca4c287.
 *
 * CE SCRIPT (idempotent, ON CONFLICT DO NOTHING partout) :
 *   A. Crée le catalogue EN canonique (14 matières × Maternelle/Primaire,
 *      mêmes codes/libellés que l'école démo — programme anglophone
 *      nigérian/béninois standard) pour tout tenant bilingue qui n'en a pas ;
 *   B. Crée les class_subjects EN sur chaque AcademicClass FR du scope
 *      bilingue (MAT1, MAT2, CI, CP, CE1, CE2, CM1, CM2) de l'année courante ;
 *   C. Affectations dérivées de PREUVES : pour chaque enseignant EN qui a
 *      écrit le cahier journal d'une classe SANS y avoir de TCA → on pose
 *      les TCA sur les matières EN de cette classe (l'enseignante anglophone
 *      qui tient le cahier journal de la classe EST l'enseignante de la
 *      piste EN de cette classe). Vérifié : ne touche PAS l'école démo.
 *
 * Usage :
 *   DRY_RUN=1 node scripts/_backfill_bilingual_en_subjects.mjs   (défaut : dry)
 *   APPLY=1   node scripts/_backfill_bilingual_en_subjects.mjs   (exécute)
 * DATABASE_URL requis (Neon prod).
 */
import pg from 'pg';
import crypto from 'crypto';

const DRY = !process.env.APPLY;
const client = new pg.Client({
  connectionString: process.env.DATABASE_URL,
  ssl: { rejectUnauthorized: false },
});

const uuid = () => crypto.randomUUID();

/** Catalogue EN canonique — miroir exact de l'école démo (14 matières). */
const EN_SUBJECTS = [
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

/** Scope bilingue (même table que BilingualStructureService.GRADE_FR_TO_EN). */
const BILINGUAL_GRADES = ['MAT1', 'MAT2', 'CI', 'CP', 'CE1', 'CE2', 'CM1', 'CM2'];

const log = (...a) => console.log(...a);

(async () => {
  await client.connect();
  log(`\n========== BACKFILL BILINGUE EN — mode ${DRY ? 'DRY RUN' : 'APPLY'} ==========\n`);

  // ── Tenants bilingues ──
  const { rows: tenants } = await client.query(
    `SELECT sb."tenantId", t."name" FROM "settings_bilingual" sb
     LEFT JOIN "tenants" t ON t."id" = sb."tenantId"
     WHERE sb."isEnabled" = true`,
  );
  log(`Écoles bilingues : ${tenants.map((t) => `${t.name} (${t.tenantId.slice(0, 8)})`).join(', ')}`);

  for (const { tenantId, name: schoolName } of tenants) {
    log(`\n───────── ${schoolName} ─────────`);

    // Année courante = celle des class_subjects existants (convention du tenant)
    let yearId;
    const { rows: yr } = await client.query(
      `SELECT "academicYearId", count(*)::int AS n FROM "class_subjects"
       WHERE "tenantId" = $1 GROUP BY "academicYearId" ORDER BY n DESC LIMIT 1`,
      [tenantId],
    );
    if (yr.length) yearId = yr[0].academicYearId;
    else {
      const { rows: y2 } = await client.query(
        `SELECT "id" FROM "academic_years" WHERE "tenantId" = $1 ORDER BY "label" DESC LIMIT 1`,
        [tenantId],
      );
      yearId = y2[0]?.id;
    }
    if (!yearId) { log('  ⚠️ Aucune année académique — ignoré'); continue; }
    log(`  Année : ${yearId}`);

    // Niveaux Maternelle / Primaire
    const { rows: levels } = await client.query(
      `SELECT "id", "name" FROM "school_levels"
       WHERE "tenantId" = $1 AND "name" ILIKE 'matern%' OR "tenantId" = $1 AND "name" ILIKE 'prima%'`,
      [tenantId],
    );
    const maternelleId = levels.find((l) => /matern/i.test(l.name))?.id;
    const primaireId = levels.find((l) => /prima/i.test(l.name))?.id;
    if (!maternelleId || !primaireId) {
      log(`  ⚠️ Niveaux Maternelle/Primaire introuvables (${levels.map((l) => l.name).join(', ')}) — ignoré`);
      continue;
    }

    // WeeklyHours par niveau : miroir des matières FR du tenant (fallback 120/240)
    const { rows: whRows } = await client.query(
      `SELECT sl."name" AS level, s."weeklyHours"
       FROM subjects s LEFT JOIN school_levels sl ON sl.id = s."schoolLevelId"
       WHERE s."tenantId" = $1 AND s."academicYearId" = $2 AND s."language" = 'FR'`,
      [tenantId, yearId],
    );
    const whOf = (lvl) => {
      const vals = whRows.filter((r) => r.level && r.level.toLowerCase().startsWith(lvl.slice(0, 6).toLowerCase())).map((r) => r.weeklyHours).filter((v) => v != null);
      return vals.length ? vals[0] : (lvl === 'Maternelle' ? 120 : 240);
    };

    // ── A. Catalogue EN (14 × 2 niveaux) ──
    let subjectsCreated = 0;
    const enSubjectsByLevel = { Maternelle: [], Primaire: [] };
    for (const [levelName, levelId] of [['Maternelle', maternelleId], ['Primaire', primaireId]]) {
      for (const s of EN_SUBJECTS) {
        const { rows: existing } = await client.query(
          `SELECT "id" FROM subjects WHERE "tenantId" = $1 AND "academicYearId" = $2
             AND "schoolLevelId" = $3 AND code = $4 LIMIT 1`,
          [tenantId, yearId, levelId, s.code],
        );
        if (existing.length) {
          enSubjectsByLevel[levelName].push({ id: existing[0].id, ...s });
          continue;
        }
        const id = uuid();
        if (!DRY) {
          await client.query(
            `INSERT INTO subjects ("id", "tenantId", "academicYearId", "schoolLevelId",
               "academicTrackId", "name", "code", "coefficient", "createdAt", "updatedAt",
               "language", "weeklyHours", "description", "abbreviation")
             VALUES ($1,$2,$3,$4,NULL,$5,$6,1,NOW(),NOW(),'EN',$7,NULL,$8)
             ON CONFLICT ("tenantId", "academicYearId", "schoolLevelId", code) DO NOTHING`,
            [id, tenantId, yearId, levelId, s.name, s.code, whOf(levelName), s.abbr],
          );
        }
        subjectsCreated++;
        enSubjectsByLevel[levelName].push({ id, ...s });
      }
    }
    log(`  A. Matières EN créées : ${subjectsCreated} (catalogue ${EN_SUBJECTS.length}×2, existantes conservées)`);

    // ── B. class_subjects EN sur chaque AcademicClass FR du scope ──
    const { rows: frAcs } = await client.query(
      `SELECT ac."id", ac."code"
       FROM "pedagogy_academic_classes" ac
       WHERE ac."tenantId" = $1 AND ac."academicYearId" = $2
         AND (ac."languageTrack" IS NULL OR ac."languageTrack" = 'FR')
         AND (${BILINGUAL_GRADES.map((g, i) => `ac."code" = $${3 + i}`).join(' OR ')}
              OR ${BILINGUAL_GRADES.map((g, i) => `ac."code" LIKE $${3 + i} || '_%'`).join(' OR ')})`,
      [tenantId, yearId, ...BILINGUAL_GRADES],
    );

    let csCreated = 0;
    const enCsByAc = {}; // academicClassId → [class_subject rows]
    for (const ac of frAcs) {
      // Niveau de la classe : via les matières FR déjà liées, sinon heuristique code
      const { rows: lv } = await client.query(
        `SELECT s."schoolLevelId" FROM "class_subjects" cs
         JOIN subjects s ON s."id" = cs."subjectId"
         WHERE cs."academicClassId" = $1 AND s."language" = 'FR' LIMIT 1`,
        [ac.id],
      );
      const levelName =
        lv[0]?.schoolLevelId === maternelleId ? 'Maternelle'
        : lv[0]?.schoolLevelId === primaireId ? 'Primaire'
        : /^MAT/i.test(ac.code) ? 'Maternelle' : 'Primaire';

      // Valeurs FR miroir (weeklyHours/coefficient de la classe)
      const { rows: frVals } = await client.query(
        `SELECT COALESCE(MIN(cs."weeklyHours"), 0)::int AS wh, COALESCE(MIN(cs."coefficient"), 1) AS coef
         FROM "class_subjects" cs JOIN subjects s ON s."id" = cs."subjectId"
         WHERE cs."academicClassId" = $1 AND s."language" = 'FR'`,
        [ac.id],
      );
      const wh = frVals[0]?.wh ?? 0;
      const coef = frVals[0]?.coef ?? 1;

      enCsByAc[ac.id] = [];
      for (const subj of enSubjectsByLevel[levelName]) {
        const { rows: existing } = await client.query(
          `SELECT "id" FROM "class_subjects"
           WHERE "academicClassId" = $1 AND "subjectId" = $2 AND "academicYearId" = $3 LIMIT 1`,
          [ac.id, subj.id, yearId],
        );
        if (existing.length) { enCsByAc[ac.id].push(existing[0]); continue; }
        const csId = uuid();
        if (!DRY) {
          await client.query(
            `INSERT INTO "class_subjects" ("id", "tenantId", "classId", "subjectId",
               "academicYearId", "weeklyHours", "createdAt", "updatedAt",
               "academicClassId", "coefficient")
             VALUES ($1,$2,NULL,$3,$4,$5,NOW(),NOW(),$6,$7)
             ON CONFLICT ("academicClassId", "subjectId", "academicYearId") DO NOTHING`,
            [csId, tenantId, subj.id, yearId, wh, ac.id, coef],
          );
        }
        csCreated++;
        enCsByAc[ac.id].push({ id: csId });
      }
    }
    log(`  B. class_subjects EN créés : ${csCreated} sur ${frAcs.length} classe(s) FR (${frAcs.map((a) => a.code).join(', ')})`);

    // ── C. TCA dérivées du cahier journal (preuves) ──
    const { rows: evidence } = await client.query(
      `SELECT DISTINCT t."id" AS "teacherId", t."firstName", t."lastName",
              cje."classId", c."code" AS "classCode", cje."academicYearId",
              (SELECT count(*)::int FROM "cahier_journal_entries" cje2
                WHERE cje2."teacherId" = t."id" AND cje2."classId" = cje."classId") AS "nbJournaux"
       FROM "teachers" t
       INNER JOIN "cahier_journal_entries" cje ON cje."teacherId" = t."id"
       LEFT JOIN "classes" c ON c."id" = cje."classId"
       WHERE t."tenantId" = $1
         AND t."assignedLanguages"::text LIKE '%EN%'
         AND NOT EXISTS (
           SELECT 1 FROM "teacher_class_assignments" tca
           WHERE tca."teacherId" = t."id" AND tca."classId" = cje."classId")`,
      [tenantId],
    );

    let tcaCreated = 0;
    for (const ev of evidence) {
      // section FR de la classe → AcademicClass FR → class_subjects EN
      const { rows: sec } = await client.query(
        `SELECT c."officialClassId" FROM "classes" c WHERE c."id" = $1 LIMIT 1`,
        [ev.classId],
      );
      const acId = sec[0]?.officialClassId;
      const enCs = acId ? (enCsByAc[acId] || []) : [];
      // Si les class_subjects EN viennent d'être créés en DRY, on les relit pour l'aperçu
      const target = enCs.length ? enCs : (acId ? (await client.query(
        `SELECT cs."id" FROM "class_subjects" cs JOIN subjects s ON s."id" = cs."subjectId"
         WHERE cs."academicClassId" = $1 AND s."language" = 'EN' AND cs."academicYearId" = $2`,
        [acId, ev.academicYearId],
      )).rows : []);
      log(`  C. Preuve : ${ev.firstName} ${ev.lastName} (${ev.nbJournaux} journaux) → classe ${ev.classCode}`);
      for (const cs of target) {
        const { rows: dup } = await client.query(
          `SELECT 1 FROM "teacher_class_assignments"
           WHERE "teacherId" = $1 AND "classSubjectId" = $2 AND "classId" = $3 AND "academicYearId" = $4 LIMIT 1`,
          [ev.teacherId, cs.id, ev.classId, ev.academicYearId],
        );
        if (dup.length) continue;
        if (!DRY) {
          await client.query(
            `INSERT INTO "teacher_class_assignments"
               ("id", "tenantId", "teacherId", "classSubjectId", "academicYearId", "createdAt", "updatedAt", "classId")
             VALUES ($1,$2,$3,$4,$5,NOW(),NOW(),$6)
             ON CONFLICT ("teacherId", "classSubjectId", "classId", "academicYearId") DO NOTHING`,
            [uuid(), tenantId, ev.teacherId, cs.id, ev.academicYearId, ev.classId],
          );
        }
        tcaCreated++;
      }
    }
    log(`  C. Affectations EN dérivées des journaux : ${tcaCreated}`);
  }

  log(`\n========== ${DRY ? 'DRY RUN terminé (rien d’écrit — relancer avec APPLY=1)' : 'APPLY terminé'} ==========\n`);
  await client.end();
})().catch((e) => {
  console.error('❌', e.message);
  process.exit(1);
});
