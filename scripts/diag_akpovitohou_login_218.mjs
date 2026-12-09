/**
 * DIAG 218 — read-only : pourquoi « mot de passe incorrect » pour
 * s.akpovitohou@gmail.com / matricule CSPMON-P-26-00002 (CSP Mon Avenir Plus).
 * Aucune écriture : SELECT uniquement.
 */
import pg from 'pg';
import bcrypt from 'bcryptjs';
import { readFileSync } from 'fs';

// DSN courant : /home/z/my-project/scripts/_dsn_env.py (DB_URL)
const _dsn = readFileSync('/home/z/my-project/scripts/_dsn_env.py', 'utf8')
  .split('\n').find(l => l.startsWith('DB_URL'));
const DATABASE_URL = _dsn ? _dsn.split('=', 2)[1].trim().replace(/^'|'$/g, '')
  : 'postgresql://neondb_owner:npg_Nio3WadxL0qb@ep-curly-frost-agx7owra-pooler.c-2.eu-central-1.aws.neon.tech/AcademiaHelm?sslmode=require';
const EMAIL = 's.akpovitohou@gmail.com';
const MATRICULE = 'CSPMON-P-26-00002';
// mot de passe passé via variable d'environnement DIAG_PWD (jamais en clair dans git)
const PASSWORD = process.env.DIAG_PWD || '';

const client = new pg.Client({ connectionString: DATABASE_URL, ssl: { rejectUnauthorized: false } });
await client.connect();

const q = async (label, sql, params = []) => {
  try {
    const r = await client.query(sql, params);
    console.log(`\n=== ${label} (${r.rows.length} rows) ===`);
    for (const row of r.rows) console.log(JSON.stringify(row));
    return r.rows;
  } catch (e) {
    console.log(`\n=== ${label} — ERROR: ${e.message} ===`);
    return [];
  }
};

// 1. Tenant CSP Mon Avenir Plus
const tenants = await q('1. TENANTS « mon avenir »', `
  SELECT id, name, slug, status, "subdomain" FROM tenants
  WHERE lower(name) LIKE '%avenir%' OR lower(slug) LIKE '%mon%' OR "subdomain" ILIKE '%mon%'
  LIMIT 10`);

// Toutes les écoles CSP (au cas où)
await q('1b. TENANTS « CSP »', `
  SELECT id, name, slug, status FROM tenants WHERE name ILIKE '%csp%' LIMIT 20`);

for (const t of tenants) {
  console.log(`\n########## TENANT ${t.name} (${t.slug}) ##########`);

  // 2. Staff par matricule
  const staffRows = await q(`2. STAFF matricule ${MATRICULE}`, `
    SELECT id, "firstName", "lastName", email, "tenantMatricule", "globalMatricule", "employeeNumber", status, "userId"
    FROM staffs WHERE "tenantId" = $1 AND (
      lower("tenantMatricule") = lower($2) OR lower("globalMatricule") = lower($2) OR lower("employeeNumber") = lower($2))
  `, [t.id, MATRICULE]).catch(() => q('2bis. STAFF (table staff)', `
    SELECT id, "firstName", "lastName", email, "tenantMatricule", "globalMatricule", "employeeNumber", status
    FROM staff WHERE "tenantId" = $1 AND (
      lower("tenantMatricule") = lower($2) OR lower("globalMatricule") = lower($2) OR lower("employeeNumber") = lower($2))
  `, [t.id, MATRICULE]));

  // 3. Teacher par matricule
  const teacherRows = await q('3. TEACHER matricule', `
    SELECT id, "firstName", "lastName", email, matricule, status FROM teachers
    WHERE "tenantId" = $1 AND lower(matricule) = lower($2)
  `, [t.id, MATRICULE]);

  // 4. Users par email — TOUS tenants (pour voir si le hash est ailleurs)
  const users = await q('4. USERS par email (tous tenants)', `
    SELECT u.id, u."tenantId", u.email, u.role, u.status,
           left(u."passwordHash", 12) AS hash_prefix, u."tempPassword",
           u."lastLogin", u."createdAt", t.slug AS tenant_slug
    FROM users u LEFT JOIN tenants t ON t.id = u."tenantId"
    WHERE lower(u.email) = lower($1)
  `, [EMAIL]);

  // 5. Users par email DANS ce tenant + test bcrypt
  for (const u of users.filter(x => x.tenantId === t.id)) {
    const full = await client.query('SELECT "passwordHash", "tempPassword" FROM users WHERE id = $1', [u.id]);
    const h = full.rows[0]?.passwordHash;
    const ok = h ? await bcrypt.compare(PASSWORD, h) : false;
    console.log(`>>> BCRYPT user ${u.id} (${u.role}, ${u.status}) password OK=${ok} hashPrefix=${h ? h.slice(0, 12) : 'NULL'} tempPassword=${full.rows[0]?.tempPassword || 'NULL'}`);
  }

  // 6. Double casquette : staff_admin_assignments
  if (staffRows.length) {
    await q('6. STAFF_ADMIN_ASSIGNMENTS (double casquette)', `
      SELECT id, "staffId", "adminRole", "isActive", "tenantId"
      FROM staff_admin_assignments WHERE "staffId" = ANY($1)
    `, [staffRows.map(s => s.id)]);
  }

  // 7. Users liés par email du staff/teacher (casse différente ?)
  const emails = [...new Set([].concat(
    staffRows.map(s => (s.email || '').trim().toLowerCase()).filter(Boolean),
    teacherRows.map(s => (s.email || '').trim().toLowerCase()).filter(Boolean),
  ))];
  if (emails.length) {
    await q('7. USERS liés aux emails staff/teacher (tous tenants)', `
      SELECT u.id, u."tenantId", u.email, u.role, u.status, left(u."passwordHash", 12) AS hash_prefix, u."tempPassword", t.slug
      FROM users u LEFT JOIN tenants t ON t.id = u."tenantId"
      WHERE lower(u.email) = ANY($1)
    `, [emails]);
  }
}

await client.end();
console.log('\n=== DIAG FINI (read-only) ===');
