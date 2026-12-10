/**
 * ============================================================================
 * MIGRATION IDEMPOTENTE — Demandes de déverrouillage (module Examens)
 * ============================================================================
 *
 * Contexte (bug « rien n'apparaît dans l'onglet demande de déverrouillage ») :
 *   1. Les demandes étaient créées avec schoolLevelId = NULL (la table
 *      evaluations n'a pas de colonne schoolLevelId) → le filtre par niveau
 *      de la direction les excluait toutes.
 *      → On BACKFILL schoolLevelId depuis la classe rattachée.
 *   2. Le modal web envoie les élèves/matières concernés (sélection
 *      granulaire) mais le backend n'avait nulle part où les stocker.
 *      → On ajoute 4 colonnes (studentIds, subjectIds, studentNames,
 *        subjectNames) si absentes.
 *
 * SÛR à relancer : chaque étape teste l'état courant avant d'agir.
 *
 * Usage :
 *   node scripts/migrate-unlock-requests-granular.mjs
 * (la chaîne de connexion est lue dans la variable d'environnement
 *  MIGRATION_DATABASE_URL si définie, sinon dans le premier script
 *  existant du dossier — jamais affichée).
 * ============================================================================
 */
import pg from 'pg';
import fs from 'node:fs';
import path from 'node:path';
import url from 'node:url';

const __dirname = path.dirname(url.fileURLToPath(import.meta.url));

function resolveConnectionString() {
  if (process.env.MIGRATION_DATABASE_URL) return process.env.MIGRATION_DATABASE_URL;
  // Reprise de la chaîne déjà utilisée par les scripts du dépôt (Neon).
  const sources = ['t59-tables.mjs', 'create_unlock_requests_table.mjs'];
  for (const f of sources) {
    try {
      const src = fs.readFileSync(path.join(__dirname, f), 'utf8');
      const m = src.match(/'(postgresql:\/\/[^']+)'/);
      if (m) return m[1];
    } catch { /* ignore */ }
  }
  throw new Error('Chaîne de connexion introuvable — définissez MIGRATION_DATABASE_URL');
}

const connectionString = resolveConnectionString();
const pool = new pg.Pool({ connectionString, ssl: { rejectUnauthorized: false }, max: 1 });

async function main() {
  const c = await pool.connect();
  try {
    console.log('── 1. Colonnes granulaires (studentIds/subjectIds/studentNames/subjectNames) ──');
    await c.query(`
      ALTER TABLE evaluation_unlock_requests
        ADD COLUMN IF NOT EXISTS "studentIds"   jsonb,
        ADD COLUMN IF NOT EXISTS "subjectIds"   jsonb,
        ADD COLUMN IF NOT EXISTS "studentNames" text,
        ADD COLUMN IF NOT EXISTS "subjectNames" text
    `);
    console.log('   ✓ colonnes garanties (ADD COLUMN IF NOT EXISTS)');

    console.log('── 2. Backfill schoolLevelId depuis la classe rattachée ──');
    const r = await c.query(`
      UPDATE evaluation_unlock_requests ur
      SET "schoolLevelId" = cl."schoolLevelId"
      FROM classes cl
      WHERE ur."classId" = cl.id
        AND cl."schoolLevelId" IS NOT NULL
        AND ur."schoolLevelId" IS NULL
      RETURNING ur.id
    `);
    console.log(`   ✓ ${r.rowCount} demande(s) mise(s) à jour (schoolLevelId résolu depuis la classe)`);

    console.log('── 3. Contrôle final ──');
    const cols = await c.query(`
      SELECT column_name FROM information_schema.columns
      WHERE table_name = 'evaluation_unlock_requests'
        AND column_name IN ('schoolLevelId','studentIds','subjectIds','studentNames','subjectNames')
      ORDER BY column_name
    `);
    console.log('   colonnes présentes :', cols.rows.map((x) => x.column_name).join(', '));
    const stats = await c.query(`
      SELECT status, COUNT(*)::int AS n,
             COUNT(*) FILTER (WHERE "schoolLevelId" IS NOT NULL)::int AS avec_niveau
      FROM evaluation_unlock_requests GROUP BY status
    `);
    console.log('   demandes par statut :', stats.rows);
    console.log('\n✅ Migration terminée (idempotente — relançable sans risque).');
  } finally {
    c.release();
    await pool.end();
  }
}

main().catch((e) => {
  console.error('❌ Migration échouée :', e.message);
  process.exit(1);
});
