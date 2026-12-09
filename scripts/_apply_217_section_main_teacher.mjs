/**
 * ⭐ LOT 217 — Applique la migration 20261205150000_class_section_main_teacher
 *    sur Neon prod : classes.mainTeacherId (professeur principal PAR SECTION
 *    physique — 6ème A ≠ 6ème B). Idempotent (IF NOT EXISTS + DO block FK).
 */
import { createRequire } from 'module';
import fs from 'fs';
import path from 'path';
import { fileURLToPath } from 'url';

// pg est installé dans apps/api-server/node_modules — résolution via createRequire
const require = createRequire('/home/z/my-project/academia-helm/apps/api-server/package.json');
const pg = require('pg');

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const migrationFile = path.join(__dirname, '..', 'apps', 'api-server', 'prisma', 'migrations', '20261205150000_class_section_main_teacher', 'migration.sql');

const client = new pg.Client({
  connectionString: 'postgresql://neondb_owner:npg_Nio3WadxL0qb@ep-curly-frost-agx7owra-pooler.c-2.eu-central-1.aws.neon.tech/AcademiaHelm?sslmode=require',
  ssl: { rejectUnauthorized: false },
});

await client.connect();

const sql = fs.readFileSync(migrationFile, 'utf8');
console.log('=== Applying migration 20261205150000_class_section_main_teacher ===\n');

try {
  await client.query(sql);
  console.log('✅ Migration applied successfully!\n');
} catch (e) {
  console.error('❌ Migration failed:', e.message);
  process.exit(1);
}

// Vérifications
try {
  const cols = await client.query(`
    SELECT column_name, data_type, is_nullable
    FROM information_schema.columns
    WHERE table_name = 'classes' AND column_name = 'mainTeacherId';
  `);
  console.log('Colonne classes.mainTeacherId :', cols.rows);

  const fks = await client.query(`
    SELECT conname FROM pg_constraint WHERE conname = 'classes_mainTeacherId_fkey';
  `);
  console.log('FK :', fks.rows.map(r => r.conname));

  const count = await client.query(`SELECT COUNT(*)::int AS n FROM "classes" WHERE "mainTeacherId" IS NOT NULL;`);
  console.log('Sections avec prof principal spécifique (doit être 0 au départ) :', count.rows[0]);
} catch (e) {
  console.warn('⚠ Vérification impossible :', e.message);
} finally {
  await client.end();
}
