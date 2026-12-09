#!/usr/bin/env node
/* Sonde API prod — signature directeur : ce que renvoie GET /hr/director-signature */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
const __dirname = path.dirname(fileURLToPath(import.meta.url));
const src = fs.readFileSync(path.join(__dirname, 't57-real-national.mjs'), 'utf8');
const API = (src.match(/const API = '([^']+)'/) || [])[1] || 'https://api.academiahelm.com/api';
const EMAIL = (src.match(/const EMAIL = '([^']+)'/) || [])[1];
const PASS = (src.match(/const PASS = '([^']+)'/) || [])[1];

async function jsonFetch(url, opts = {}) {
  const res = await fetch(url, opts);
  const body = await res.json().catch(() => null);
  return { status: res.status, body };
}

(async () => {
  const login = await jsonFetch(`${API}/auth/login`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ email: EMAIL, password: PASS }),
  });
  if (login.status !== 200) {
    console.log('login KO', login.status, JSON.stringify(login.body).slice(0, 200));
    return;
  }
  const token = login.body?.accessToken;
  const user = login.body?.user || {};
  const tenant = login.body?.tenant || {};
  console.log('login OK — user:', user.email, '| rôle:', user.role, '| tenant:', tenant.name || tenant.id);
  console.log('user.schoolLevelId:', user.schoolLevelId || '(aucun)', '| scope:', JSON.stringify(user.scope || null).slice(0, 120));

  const H = { Authorization: `Bearer ${token}` };
  const sig = await jsonFetch(`${API}/hr/director-signature`, { headers: H });
  console.log('\nGET /hr/director-signature →', sig.status);
  console.log(JSON.stringify(sig.body, null, 1).slice(0, 1500));

  // Ce que voit le serveur côté affectations RH (endpoints lecture RH admin)
  const me = await jsonFetch(`${API}/auth/me`, { headers: H });
  if (me.status === 200) {
    const u = me.body?.user || me.body || {};
    console.log('\n/auth/me → rôle:', u.role, '| staffId:', u.staffId || '(aucun)');
  }
  // affectations du staff (via HR staff list filtrée par email)
  const staffList = await jsonFetch(`${API}/hr/staff?search=${encodeURIComponent(EMAIL)}`, { headers: H });
  if (staffList.status === 200) {
    const items = staffList.body?.items || staffList.body?.data || staffList.body || [];
    const arr = Array.isArray(items) ? items : [];
    console.log('\nHR staff matches:', arr.length);
    for (const s of arr.slice(0, 3)) {
      console.log(' -', s.firstName, s.lastName, '| id:', String(s.id).slice(0, 8), '| email:', s.email || '(vide)', '| schoolLevelId:', s.schoolLevelId || '(aucun)');
    }
  } else {
    console.log('\nHR staff list →', staffList.status, JSON.stringify(staffList.body).slice(0, 120));
  }
})().catch((e) => console.log('ERREUR:', e.message));
