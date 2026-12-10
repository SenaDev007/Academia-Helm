// ============================================================================
// DIAGNOSTIC — Enseignants : nombre exact d'élèves par classe
// Compare les deux sources de vérité pour CSP Mon Avenir Plus N'Dali :
//   • student_enrollments (source du NI promoteur / module Élèves)
//   • class_students     (source du NI enseignant / teacher-portal)
// Usage : DATABASE_URL="…" node scripts/diag_teacher_students.mjs
// ============================================================================
import pg from 'pg';

const TENANT = process.env.TENANT_ID ?? 'e0aaa032-bf95-494a-8dfb-7ea62d9fcdeb'; // CSP Mon Avenir Plus N'Dali
const LOOK = process.env.CLASS_LOOK ?? '6'; // classes 6e (A/B)

const q = async (client, sql, params = []) => (await client.query(sql, params)).rows;

async function main() {
  const client = new pg.Client({ connectionString: process.env.DATABASE_URL });
  await client.connect();

  const year = (await q(client,
    `SELECT id, "startDate", "endDate", name FROM academic_years WHERE "tenantId"=$1 AND "isActive"=true`,
    [TENANT]))[0];
  console.log(`Tenant      : ${TENANT}`);
  console.log(`Année active: ${year?.name ?? '?'} (${year?.id})\n`);
  const yearId = year.id;

  // 1. Classes ciblées (6e A / 6e B)
  const classes = await q(client, `
    SELECT c.id, c.name, sl.name AS level
      FROM classes c JOIN school_levels sl ON sl.id = c."schoolLevelId"
     WHERE c."tenantId" = $1 AND LOWER(c.name) LIKE $2
     ORDER BY c.name`, [TENANT, `%${LOOK}%`]);
  console.log(`Classes « %${LOOK}% » : ${classes.length}`);
  for (const c of classes) console.log(`  • ${c.name} (${c.level}) — ${c.id}`);

  for (const c of classes) {
    console.log(`\n────── ${c.name} ──────`);

    const enr = await q(client, `
      SELECT status, COUNT(*)::int AS n
        FROM student_enrollments
       WHERE "tenantId"=$1 AND "classId"=$2 AND "academicYearId"=$3
       GROUP BY status ORDER BY status`, [TENANT, c.id, yearId]);
    console.log('  student_enrollments (année active):');
    for (const r of enr) console.log(`    ${r.status}: ${r.n}`);

    const cs = await q(client, `
      SELECT status, "academicYearId", ay.name AS year, COUNT(*)::int AS n
        FROM class_students cs LEFT JOIN academic_years ay ON ay.id = cs."academicYearId"
       WHERE cs."tenantId"=$1 AND cs."classId"=$2
       GROUP BY status, cs."academicYearId", ay.name ORDER BY ay.name, status`, [TENANT, c.id]);
    console.log('  class_students (toutes années):');
    for (const r of cs) console.log(`    ${r.year ?? '?'} · ${r.status}: ${r.n}`);

    const dup = await q(client, `
      SELECT COUNT(DISTINCT s.id)::int AS distinct_students,
             COUNT(*)::int AS rows
        FROM class_students cs JOIN students s ON s.id = cs."studentId"
       WHERE cs."tenantId"=$1 AND cs."classId"=$2 AND cs.status='ACTIVE'`, [TENANT, c.id]);
    console.log(`  → requête enseignant (sans filtre année): rows=${dup[0].rows}, students distincts=${dup[0].distinct_students}`);

    // Élèves de student_enrollments ABSENTS de class_students (année active, ACTIVE)
    const missing = await q(client, `
      SELECT COUNT(DISTINCT se."studentId")::int AS n
        FROM student_enrollments se
       WHERE se."tenantId"=$1 AND se."classId"=$2 AND se."academicYearId"=$3
         AND se.status IN ('ACTIVE','RE_ENROLLED')
         AND NOT EXISTS (
           SELECT 1 FROM class_students cs
            WHERE cs."tenantId"=$1 AND cs."classId"=$2 AND cs."academicYearId"=$3
              AND cs."studentId"=se."studentId" AND cs.status='ACTIVE')`, [TENANT, c.id, yearId]);
    console.log(`  → élèves inscrits (enrollments) SANS ligne class_student ACTIVE année active : ${missing[0].n}`);
  }

  // 2. Vision globale par classe (année active) pour les deux sources
  const global = await q(client, `
    WITH enr AS (
      SELECT "classId", COUNT(*)::int AS n
        FROM student_enrollments
       WHERE "tenantId"=$1 AND "academicYearId"=$2 AND status IN ('ACTIVE','RE_ENROLLED')
       GROUP BY "classId"),
         cs AS (
      SELECT "classId", COUNT(DISTINCT "studentId")::int AS n
        FROM class_students
       WHERE "tenantId"=$1 AND "academicYearId"=$2 AND status='ACTIVE'
       GROUP BY "classId")
    SELECT c.name, COALESCE(enr.n,0) AS enrollments, COALESCE(cs.n,0) AS class_students
      FROM classes c
      LEFT JOIN enr ON enr."classId" = c.id
      LEFT JOIN cs  ON cs."classId"  = c.id
     WHERE c."tenantId"=$1
     ORDER BY c.name`, [TENANT, yearId]);
  console.log('\n════ COMPARATIF GLOBAL (année active, inscrits ACTIVE+RE_ENROLLED vs class_students ACTIVE distincts) ════');
  for (const r of global) {
    const flag = (r.enrollments !== r.class_students) ? '  ← ÉCART' : '';
    console.log(`  ${r.name.padEnd(18)} enrollments=${String(r.enrollments).padStart(3)}  class_students=${String(r.class_students).padStart(3)}${flag}`);
  }

  await client.end();
}

main().catch((e) => { console.error('ERREUR:', e.message); process.exit(1); });
