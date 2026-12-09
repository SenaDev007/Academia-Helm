#!/usr/bin/env node
/* eslint-disable no-console */
/**
 * ═══════════════════════════════════════════════════════════════════════════
 * MIGRATION STATUTS — École « Mon Avenir Plus » (retour promoteur 2026-12-09)
 * ═══════════════════════════════════════════════════════════════════════════
 * Les élèves (maternelle, primaire, secondaire) sont officiellement INSCRITS
 * mais portent encore le statut ADMITTED (« Admis ») sur leur inscription de
 * l'année courante. Cette migration les fait passer :
 *   • RE_ENROLLED (« Réinscrit ») si l'élève a AU MOINS une inscription dans
 *     une année scolaire ANTÉRIEURE de l'école (ancien élève qui revient) ;
 *   • ACTIVE (« Inscrit ») sinon (nouvel élève).
 *
 * ⚠️ Sécurités :
 *   - DRY-RUN par défaut : uniquement des SELECT + aperçu détaillé ;
 *   - --apply : UPDATE en TRANSACTION, avec compte rendu par niveau ;
 *   - seuls les statuts ADMITTED sont touchés (jamais PRE_REGISTERED,
 *     ACTIVE, RE_ENROLLED, PROMOTED…) ;
 *   - StudentAcademicRecord.enrollmentStatus est synchronisé à l'identique.
 *
 * USAGE :
 *   DATABASE_URL="postgresql://…" node scripts/migrate_mon_avenir_plus_inscrits.mjs
 *   DATABASE_URL="postgresql://…" node scripts/migrate_mon_avenir_plus_inscrits.mjs --apply
 * ═══════════════════════════════════════════════════════════════════════════
 */
import pg from 'pg';

const APPLY = process.argv.includes('--apply');
const cs = process.env.DATABASE_URL || '';
if (!cs.startsWith('postgresql')) {
  console.error(
    '❌ DATABASE_URL requis (chaîne Neon à jour — les mots de passe stockés\n' +
      '   dans les anciens scripts ont été ROTÉS). Ex. :\n' +
      '   export DATABASE_URL="postgresql://neondb_owner:<NEW-PASSWORD>@ep-…neon.tech/AcademiaHelm?sslmode=require"',
  );
  process.exit(1);
}

const client = new pg.Client({ connectionString: cs, ssl: { rejectUnauthorized: false } });

async function main() {
  await client.connect();

  // 1. Tenant « Mon Avenir Plus » (matching souple)
  const tenants = await client.query(
    `SELECT id, name FROM tenants WHERE LOWER(name) LIKE '%avenir%' OR LOWER(name) LIKE '%mon avenir%'`,
  );
  if (tenants.rows.length === 0) {
    console.error('❌ Tenant « Mon Avenir Plus » introuvable — tenants disponibles :');
    const all = await client.query(`SELECT id, name FROM tenants ORDER BY name`);
    for (const t of all.rows) console.log(`   - ${t.name} (${t.id})`);
    process.exit(1);
  }
  if (tenants.rows.length > 1) {
    console.log('⚠️ Plusieurs tenants correspondent :');
    for (const t of tenants.rows) console.log(`   - ${t.name} (${t.id})`);
  }
  const tenant = tenants.rows[0];
  console.log(`Tenant : ${tenant.name} (${tenant.id})`);

  // 2. Année scolaire ACTIVE
  const years = await client.query(
    `SELECT id, name, label FROM academic_years
      WHERE "tenantId" = $1 AND "isActive" = true ORDER BY "startDate" DESC`,
    [tenant.id],
  );
  if (years.rows.length === 0) {
    console.error('❌ Aucune année scolaire active pour ce tenant.');
    process.exit(1);
  }
  const year = years.rows[0];
  console.log(`Année active : ${year.label || year.name} (${year.id})`);

  // 3. Aperçu par niveau — AVANT
  const before = await client.query(
    `SELECT sl.name AS level, se.status, COUNT(*)::int AS n
       FROM student_enrollments se
       JOIN school_levels sl ON sl.id = se."schoolLevelId"
      WHERE se."tenantId" = $1 AND se."academicYearId" = $2
      GROUP BY sl.name, se.status
      ORDER BY sl.name, se.status`,
    [tenant.id, year.id],
  );
  console.log('\n── État ACTUEL des inscriptions (par niveau × statut) ──');
  for (const r of before.rows) console.log(`  ${r.level.padEnd(24)} ${r.status.padEnd(16)} ${r.n}`);

  // 4. Cibles : ADMITTED → ACTIVE ou RE_ENROLLED (ancien élève = inscription
  //    dans une année ANTÉRIEURE — comparaison par startDate de l'année)
  const targets = await client.query(
    `WITH prior AS (
        SELECT DISTINCT se2."studentId"
          FROM student_enrollments se2
          JOIN academic_years ay2 ON ay2.id = se2."academicYearId"
         WHERE se2."tenantId" = $1
           AND ay2."startDate" < (SELECT "startDate" FROM academic_years WHERE id = $2)
     )
     SELECT sl.name AS level,
            COUNT(*)::int AS total,
            COUNT(*) FILTER (WHERE s."studentId" IN (SELECT "studentId" FROM prior))::int AS reinscrits,
            COUNT(*) FILTER (WHERE s."studentId" NOT IN (SELECT "studentId" FROM prior))::int AS inscrits
       FROM student_enrollments se
       JOIN school_levels sl ON sl.id = se."schoolLevelId"
      LEFT JOIN prior s ON s."studentId" = se."studentId"
      WHERE se."tenantId" = $1 AND se."academicYearId" = $2 AND se.status = 'ADMITTED'
      GROUP BY sl.name ORDER BY sl.name`,
    [tenant.id, year.id],
  );

  const totalRow = targets.rows.reduce(
    (acc, r) => ({ total: acc.total + r.total, re: acc.re + r.reinscrits, ins: acc.ins + r.inscrits }),
    { total: 0, re: 0, ins: 0 },
  );
  console.log('\n── CIBLES de la migration (statut ADMITTED uniquement) ──');
  for (const r of targets.rows) {
    console.log(`  ${r.level.padEnd(24)} ${String(r.total).padStart(5)} élève(s) → ${r.inscrits} Inscrit(s) + ${r.reinscrits} Réinscrit(s)`);
  }
  console.log(`  ${'TOTAL'.padEnd(24)} ${String(totalRow.total).padStart(5)} élève(s) → ${totalRow.ins} Inscrit(s) + ${totalRow.re} Réinscrit(s)`);

  if (!APPLY) {
    console.log('\n🔍 DRY-RUN — aucun changement écrit.');
    console.log('   Lancer la vraie migration :  node scripts/migrate_mon_avenir_plus_inscrits.mjs --apply');
    await client.end();
    return;
  }

  // 5. APPLY — transaction unique
  await client.query('BEGIN');
  try {
    const upd = await client.query(
      `WITH prior AS (
          SELECT DISTINCT se2."studentId"
            FROM student_enrollments se2
            JOIN academic_years ay2 ON ay2.id = se2."academicYearId"
           WHERE se2."tenantId" = $1
             AND ay2."startDate" < (SELECT "startDate" FROM academic_years WHERE id = $2)
       )
       UPDATE student_enrollments se
          SET status = CASE WHEN EXISTS (
                        SELECT 1 FROM prior p WHERE p."studentId" = se."studentId"
                      ) THEN 'RE_ENROLLED' ELSE 'ACTIVE' END,
              "updatedAt" = NOW()
        WHERE se."tenantId" = $1 AND se."academicYearId" = $2 AND se.status = 'ADMITTED'
        RETURNING se.id, se.status, se."schoolLevelId"`,
      [tenant.id, year.id],
    );

    // Synchroniser StudentAcademicRecord (enrollmentStatus) sur le statut
    // réel de l'inscription (ACTIVE ou RE_ENROLLED) pour les mêmes élèves.
    const sync = await client.query(
      `UPDATE student_academic_records sar
          SET "enrollmentStatus" = se.status
         FROM student_enrollments se
        WHERE sar."studentId" = se."studentId"
          AND sar."academicYearId" = se."academicYearId"
          AND se."tenantId" = $1 AND se."academicYearId" = $2
          AND se.status IN ('ACTIVE', 'RE_ENROLLED')
          AND sar."enrollmentStatus" = 'ADMITTED'`,
      [tenant.id, year.id],
    );

    await client.query('COMMIT');
    const re = upd.rows.filter((r) => r.status === 'RE_ENROLLED').length;
    const ins = upd.rows.length - re;
    console.log(`\n✅ Migration appliquée : ${ins} Inscrit(s) + ${re} Réinscrit(s) = ${upd.rows.length} inscription(s) mises à jour.`);
    console.log(`   StudentAcademicRecord synchronisés : ${sync.rowCount}`);

    // 6. État APRÈS
    const after = await client.query(
      `SELECT sl.name AS level, se.status, COUNT(*)::int AS n
         FROM student_enrollments se
         JOIN school_levels sl ON sl.id = se."schoolLevelId"
        WHERE se."tenantId" = $1 AND se."academicYearId" = $2
        GROUP BY sl.name, se.status ORDER BY sl.name, se.status`,
      [tenant.id, year.id],
    );
    console.log('\n── État APRÈS (par niveau × statut) ──');
    for (const r of after.rows) console.log(`  ${r.level.padEnd(24)} ${r.status.padEnd(16)} ${r.n}`);
  } catch (e) {
    await client.query('ROLLBACK');
    console.error('❌ Migration annulée (ROLLBACK) :', e.message);
    process.exit(1);
  }
  await client.end();
}

main().catch((e) => {
  console.error('❌', e.message);
  process.exit(1);
});
