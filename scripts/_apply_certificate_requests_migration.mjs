/**
 * ⭐ Applique la migration 20261214120000_create_certificate_requests sur
 *    Neon prod DB — DEMANDE DE CERTIFICAT DE SCOLARITÉ (parent → école).
 *    Crée la table `certificate_requests` (+ index + FKs tenant/année/élève).
 *
 * Usage : node scripts/_apply_certificate_requests_migration.mjs
 * (même convention que _apply_step_migration.mjs — DATABASE_URL via env ou
 *  constante locale).
 */
import pg from 'pg';
import fs from 'fs';
import path from 'path';
import { fileURLToPath } from 'url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const migrationFile = path.join(
  __dirname,
  '..',
  'apps',
  'api-server',
  'prisma',
  'migrations',
  '20261214120000_create_certificate_requests',
  'migration.sql',
);

const client = new pg.Client({
  connectionString:
    process.env.DATABASE_URL ||
    (() => {
      // ⚠️ Ne JAMAIS committer un mot de passe ici : la chaîne de connexion
      //    vient de l'environnement (DATABASE_URL) — comme les autres
      //    scripts d'application de migration du dépôt.
      console.error('DATABASE_URL requis (neon prod / staging).');
      process.exit(1);
    })(),
  ssl: { rejectUnauthorized: false },
});

await client.connect();

const sql = fs.readFileSync(migrationFile, 'utf8');
console.log('=== Applying migration 20261214120000_create_certificate_requests ===');
console.log(sql);
console.log('');

try {
  await client.query(sql);
  console.log('✅ Migration applied successfully!\n');
} catch (e) {
  console.error('❌ Migration failed:', e.message);
  process.exitCode = 1;
} finally {
  await client.end();
}
