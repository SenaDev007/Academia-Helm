/**
 * DIAG 218-b — read-only : chronologie du compte akpovitohou (quand le pwd
 * a-t-il été écrit ? traces de tentatives échouées ? déploiements ?)
 */
import pg from 'pg';
import { readFileSync } from 'fs';

const _dsn = readFileSync('/home/z/my-project/scripts/_dsn_env.py', 'utf8')
  .split('\n').find(l => l.startsWith('DB_URL'));
const DATABASE_URL = _dsn.split('=', 2)[1].trim().replace(/^'|'$/g, '');

const client = new pg.Client({ connectionString: DATABASE_URL, ssl: { rejectUnauthorized: false } });
await client.connect();

const USER_ID = '6ebd7fde-c153-48a8-94fe-f9d9c75ce458';
const EMAIL = 's.akpovitohou@gmail.com';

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

// 1. Chronologie users : updatedAt = dernière écriture (pwd/tempPassword/lastLogin)
await q('1. USER updatedAt / lastLogin / createdAt', `
  SELECT id, "createdAt", "updatedAt", "lastLogin",
         ("updatedAt" = "lastLogin") AS updated_by_lastlogin,
         length(coalesce("tempPassword",'')) AS tplen
  FROM users WHERE id = $1`, [USER_ID]);

// 2. Audit logs récents pour ce user / email
await q('2. AUDIT LOGS (user/email, 7 derniers jours)', `
  SELECT "createdAt", action, details
  FROM audit_logs
  WHERE "createdAt" > now() - interval '7 days'
    AND (details::text ILIKE '%akpovitohou%' OR details::text ILIKE '%6ebd7fde%' OR "userId" = $1)
  ORDER BY "createdAt" DESC LIMIT 30`, [USER_ID]);

// 3. Sessions portail récentes de ce user
await q('3. PORTAL SESSIONS (ce user)', `
  SELECT "createdAt", "portalType", "ipAddress"
  FROM portal_sessions WHERE "userId" = $1
  ORDER BY "createdAt" DESC LIMIT 15`, [USER_ID]);

// 4. Emails RH « identifiants » envoyés récemment (outbox / email_logs ?)
await q('4. EMAILS contenant le matricule (7 j)', `
  SELECT "createdAt", subject, status, recipient
  FROM email_logs
  WHERE "createdAt" > now() - interval '7 days'
    AND (subject ILIKE '%identifiant%' OR recipient ILIKE '%akpovitohou%')
  ORDER BY "createdAt" DESC LIMIT 20`);

// 5. Même recherche dans une table outbox générique si elle existe
await q('5. OUTBOX emails (7 j)', `
  SELECT "createdAt", subject, status, to_email
  FROM email_outbox
  WHERE "createdAt" > now() - interval '7 days'
    AND (to_email ILIKE '%akpovitohou%' OR subject ILIKE '%identifiant%')
  ORDER BY "createdAt" DESC LIMIT 20`);

await client.end();
console.log('\n=== DIAG 218-b FINI ===');
