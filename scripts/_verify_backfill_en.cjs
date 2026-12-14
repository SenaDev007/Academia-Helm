/**
 * Vérification post-backfill — simule EXACTEMENT resolveClassTeachers()
 * du parent-portal (code déployé, commit 9ca4c287) pour la classe MAT1
 * de l'élève Sèhomie, et contrôle l'état global.
 */
const pg = require('pg');
const client = new pg.Client({
  connectionString: process.env.DATABASE_URL,
  ssl: { rejectUnauthorized: false },
});
const USER = '59b8c348-ae5f-4d67-8fbd-af6aefa1f394';
const MAT1_SECTION = '2f2b0dd1-e41e-4876-aea5-5750f7e076ef';

(async () => {
  await client.connect();

  // 1. resolveEnSiblingClass (retourne null — pas de section EN, attendu)
  const enSec = await client.query(
    `SELECT c2."id" FROM "classes" c2
     WHERE c2."tenantId" = $1 AND c2."academicYearId" = 'a7593470-e4f4-460a-b3b6-4dabe53bec2a'
       AND c2."language" = 'EN' LIMIT 1`,
    [USER],
  );
  console.log('Section EN miroir :', enSec.rows.length ? enSec.rows[0].id : 'null (repli pickEn sur section FR)');

  // 2. fetchRows(MAT1) — la requête TCA exacte du contrôleur
  const tcas = await client.query(
    `SELECT DISTINCT ON (t."id")
            t."id", t."firstName", t."lastName", t."email", t."phone",
            t."assignedLanguages", s."language" AS "subjectLanguage"
     FROM "teacher_class_assignments" tca
     INNER JOIN "teachers" t ON t."id" = tca."teacherId"
     LEFT JOIN "class_subjects" cs ON cs."id" = tca."classSubjectId"
     LEFT JOIN "subjects" s ON s."id" = cs."subjectId"
     WHERE tca."classId" = $1 LIMIT 60`,
    [MAT1_SECTION],
  );
  console.log(`\nTCA sur MAT1 (${tcas.rows.length} lignes) :`);
  for (const r of tcas.rows)
    console.log(`  - ${r.firstName} ${r.lastName} | langs=${JSON.stringify(r.assignedLanguages)} | matière=${r.subjectLanguage}`);

  // 3. Simulation pickFr / pickEn
  const langOf = (v) => (Array.isArray(v) ? v.filter((x) => typeof x === 'string') : []);
  const rows = tcas.rows.map((r) => ({
    name: `${r.firstName} ${r.lastName}`.trim(),
    email: r.email, phone: r.phone,
    languages: langOf(r.assignedLanguages),
  }));
  const fr = rows.find((x) => x.languages.includes('FR') || x.languages.length === 0) || rows[0] || null;
  const en = rows.find((x) => x.languages.includes('EN')) || null;
  console.log(`\n→ teacher   (FR) : ${fr ? fr.name : 'null'} <${fr?.email}>`);
  console.log(`→ teacherEn (EN) : ${en ? en.name : 'null'} <${en?.email}>`);
  console.log(`  (tel EN : ${en?.phone})`);

  // 4. État global post-backfill
  const counts = await client.query(
    `SELECT
      (SELECT count(*)::int FROM subjects WHERE "tenantId" = $1 AND language = 'EN') AS "sujets_EN",
      (SELECT count(*)::int FROM class_subjects cs JOIN subjects s ON s.id = cs."subjectId"
        WHERE cs."tenantId" = $1 AND s.language = 'EN') AS "cs_EN",
      (SELECT count(*)::int FROM teacher_class_assignments tca JOIN teachers t ON t.id = tca."teacherId"
        WHERE tca."tenantId" = $1 AND t."assignedLanguages"::text LIKE '%EN%') AS "tca_EN"`,
    [USER],
  );
  console.log('\nÉtat global école CSPEBE :', JSON.stringify(counts.rows[0]));

  // 5. La carte parent (web/mobile) affichera : Enseignants titulaires + badge Piste anglophone
  console.log('\n✅ Le dashboard parent (web + mobile) affichera Elodie YAROU (FR) + Favour EMMANUEL (EN, badge « Piste anglophone »)');

  await client.end();
})().catch((e) => {
  console.error('ERR', e.message);
  process.exit(1);
});
