/**
 * DIAG 219 — read-only : bug F (bulletins secondaire CSP Mon Avenir Plus)
 *  F1 : cachet/nom du directeur du PRIMAIRE récupéré pour le SECONDAIRE
 *  F2 : mentions (tableau d'honneur etc.) absentes du bloc conseil de classe
 */
import pg from 'pg';
import { readFileSync } from 'fs';

const _dsn = readFileSync('/home/z/my-project/scripts/_dsn_env.py', 'utf8')
  .split('\n').find(l => l.startsWith('DB_URL'));
const DATABASE_URL = _dsn.split('=', 2)[1].trim().replace(/^'|'$/g, '');

const client = new pg.Client({ connectionString: DATABASE_URL, ssl: { rejectUnauthorized: false } });
await client.connect();

const TENANT = 'e0aaa032-bf95-494a-8dfb-7ea62d9fcdeb';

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

// 1. Niveaux du tenant (maternelle/primaire/secondaire)
await q('1. SCHOOL LEVELS du tenant', `
  SELECT id, code, name FROM school_levels WHERE "tenantId" = $1 ORDER BY code`, [TENANT]);

// 2. Directeurs par niveau (school_directors)
await q('2. SCHOOL_DIRECTORS (par niveau)', `
  SELECT sd.id, sd."fullName", sd."schoolLevelId", sl.code AS level_code, sl.name AS level_name,
         sd.language, sd."isActive", (sd."signatureDataUrl" IS NOT NULL) AS has_sig
  FROM school_directors sd LEFT JOIN school_levels sl ON sl.id = sd."schoolLevelId"
  WHERE sd."tenantId" = $1
  ORDER BY sl.code, sd.language`, [TENANT]);

// 3. Paramètres académiques (distinctions définies)
await q('3. SCHOOL_ACADEMIC_SETTINGS (tous levelCode)', `
  SELECT id, "levelCode", "isActive", status, "createdAt",
         substring(config::text, 1, 400) AS config_head
  FROM school_academic_settings WHERE "tenantId" = $1
  ORDER BY "levelCode", "createdAt" DESC`, [TENANT]);

// 4. Config complète de la ligne SECONDAIRE (distinctions)
const secRows = await q('4. CONFIG SECONDAIRE (distinctions complètes)', `
  SELECT config FROM school_academic_settings
  WHERE "tenantId" = $1 AND "levelCode" = 'SECONDAIRE'
  ORDER BY "createdAt" DESC LIMIT 1`, [TENANT]);
if (secRows.length) {
  const cfg = typeof secRows[0].config === 'string' ? JSON.parse(secRows[0].config) : secRows[0].config;
  console.log('\n>>> distinctions SECONDAIRE:', JSON.stringify(cfg.distinctions, null, 1));
  console.log('>>> clés config:', Object.keys(cfg));
}

// 5. Tableaux d'honneur générés (honor_rolls) pour ce tenant
await q('5. HONOR_ROLS', `
  SELECT hr.id, hr.mention, hr.category, hr.average, hr.rank, sl.code AS level,
         s."firstName", s."lastName", q.number AS quarter
  FROM honor_rolls hr
  LEFT JOIN school_levels sl ON sl.id = hr."schoolLevelId"
  LEFT JOIN students s ON s.id = hr."studentId"
  LEFT JOIN quarters q ON q.id = hr."quarterId"
  WHERE hr."tenantId" = $1
  ORDER BY hr."createdAt" DESC LIMIT 15`, [TENANT]);

// 6. Décisions de conseil (council_decisions)
await q('6. COUNCIL_DECISIONS', `
  SELECT cd.id, cd.decision, cd.description, sl.code AS level, s."lastName"
  FROM council_decisions cd
  LEFT JOIN school_levels sl ON sl.id = cd."schoolLevelId"
  LEFT JOIN students s ON s.id = cd."studentId"
  WHERE cd."tenantId" = $1
  ORDER BY cd."createdAt" DESC LIMIT 10`, [TENANT]);

// 6b. Staff admin assignments (source directeur)
await q('6b. STAFF_ADMIN_ASSIGNMENTS (rôles direction)', `
  SELECT a.id, a."adminRole", a."isActive", a."schoolLevelCode", s."firstName", s."lastName", s.email
  FROM staff_admin_assignments a JOIN staff s ON s.id = a."staffId"
  WHERE a."tenantId" = $1
  ORDER BY a."adminRole"`, [TENANT]);

// 6c. Colonnes de staff_admin_assignments
await q('6c. COLONNES staff_admin_assignments', `
  SELECT column_name FROM information_schema.columns
  WHERE table_name = 'staff_admin_assignments' ORDER BY ordinal_position`);

// 7. Classes secondaire + mainTeacherId (contexte bug C déjà corrigé)
await q('7. CLASSES SECONDAIRE', `
  SELECT c.id, c.name, c."mainTeacherId" FROM classes c
  WHERE c."tenantId" = $1 AND (c.name ILIKE '%6%' OR c.name ILIKE '%5%' OR c.name ILIKE '%4%' OR c.name ILIKE '%3%')
  ORDER BY c.name LIMIT 15`, [TENANT]);


// 8. Distribution schoolLevelCode des directeurs actifs (tous tenants)
await q('8. DISTRIBUTION schoolLevelCode (directeurs actifs, tous tenants)', `
  SELECT a."schoolLevelCode", a."adminRole", count(*) AS n
  FROM staff_admin_assignments a
  WHERE a."isActive" = true AND a."adminRole" = ANY(ARRAY['DIRECTEUR','DIRECTEUR_ADJOINT','DIRECTEUR_GENERAL','PROVISEUR'])
  GROUP BY 1, 2 ORDER BY 1, 2`);

await client.end();
console.log('\n=== DIAG 219 FINI (read-only) ===');
