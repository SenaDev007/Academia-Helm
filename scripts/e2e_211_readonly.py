# -*- coding: utf-8 -*-
"""
E2E batch 211 — LECTURE SEULE STRICTE (point 1 du promoteur) :
« il faut vraiment empêcher le CRUD dans TOUS les modules et sous-modules »

Protocole :
  1. Backup de l'état abonnement de l'école de TEST « Academia Helm ».
  2. Suspension temporaire (HelmSubscription + tenant SUSPENDED, grâce passée).
  3. Login d'un utilisateur de l'école (PROMOTER d'école — pas plateforme,
     donc la garde s'applique — la garde ne bypass que PLATFORM_OWNER/
     SUPER_ADMIN/PLATFORM_ADMIN).
  4. Lectures sur plusieurs modules → doivent PASSER (200/2xx).
  5. Écritures (body {}) sur 1 route réelle par MODULE (échantillon de
     l'audit statique : 1392 routes couvertes) → attendu 403
     TENANT_SUSPENDED_READ_ONLY. La garde s'exécute AVANT la validation :
     403 = garde OK · 400/422 = TROU · 404 = route inexistante (ignorée).
  6. Restauration de l'état initial + vérification (plus de 403).
"""
import sys, json, urllib.request, urllib.error
sys.path.insert(0, '/home/z/my-project/scripts')
from _dsn_env import DB_URL
import psycopg2, psycopg2.extras

API = 'https://api.academiahelm.com'
UA = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
TEST_TENANT = '178d5b6b-d4f3-4246-bc8c-76a2e8fc2e4b'  # Academia Helm (école de TEST)
PWD = 'Recette!123-Prod'

BACKUP_FILE = '/home/z/my-project/scripts/tmp/e2e_readonly_backup.json'
AUDIT_FILE = '/home/z/my-project/scripts/tmp/audit_readonly_routes.json'

def call(path, method='GET', body=None, token=None, tenant_id=None):
    data = json.dumps(body).encode() if body is not None else None
    headers = {'Content-Type': 'application/json', 'Accept': 'application/json', 'User-Agent': UA}
    if token:
        headers['Authorization'] = f'Bearer {token}'
    if tenant_id:
        headers['x-tenant-id'] = tenant_id
    req = urllib.request.Request(API + path, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read().decode()
            try:
                return r.status, json.loads(raw)
            except Exception:
                return r.status, {}
    except urllib.error.HTTPError as e:
        raw = e.read().decode()
        try:
            return e.code, json.loads(raw)
        except Exception:
            return e.code, {}
    except Exception as e:
        return -1, {'exception': str(e)[:150]}

def login(email, password):
    st, r = call('/api/auth/login', 'POST', {'email': email, 'password': password})
    if st != 200 or not isinstance(r, dict):
        return None, (st, r)
    return {'token': r.get('accessToken') or r.get('token'), 'tenantId': (r.get('user') or {}).get('tenantId'), 'role': (r.get('user') or {}).get('role')}, None

def pick_write_routes():
    """Une route d'écriture réelle par préfixe de module (depuis l'audit statique)."""
    audit = json.load(open(AUDIT_FILE))
    covered = [r for r in audit if r['verdict'] == 'COVERED_IF_TENANT_RESOLVED']
    by_prefix = {}
    for r in covered:
        prefix = '/' + r['path'].split('/')[1] if len(r['path'].split('/')) > 1 else r['path']
        # routes simples (sans :id/param) pour un POST propre
        if ':' in r['path'] or '{' in r['path']:
            continue
        by_prefix.setdefault(prefix, []).append(r['path'])
    # un path par préfixe, en évitant les gros payloads complexes : le body {}
    # suffit (la garde doit répondre 403 AVANT toute validation)
    return {p: paths[0] for p, paths in sorted(by_prefix.items())}

conn = psycopg2.connect(DB_URL)
cur = conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor)

# ── 1. Backup ──────────────────────────────────────────────────────────────
print('=== 1. Backup état abonnement (Academia Helm) ===')
cur.execute('''SELECT "status", "currentPeriodStart", "currentPeriodEnd", "expiredAt", "gracePeriodEnd",
                      "suspendedAt", "blockedAt" FROM "HelmSubscription" WHERE "tenantId"=%s''', (TEST_TENANT,))
sub_backup = dict(cur.fetchone())
cur.execute('SELECT status, "subscriptionStatus" FROM tenants WHERE id=%s', (TEST_TENANT,))
tenant_backup = dict(cur.fetchone())
json.dump({'sub': sub_backup, 'tenant': tenant_backup}, open(BACKUP_FILE, 'w'), default=str, indent=1)
print('  sub :', sub_backup)
print('  tenant :', tenant_backup)

# ── 2. Suspension temporaire ───────────────────────────────────────────────
print('\n=== 2. Suspension temporaire ===')
cur.execute('''UPDATE "HelmSubscription" SET "status"='SUSPENDED', "suspendedAt"=now(),
               "gracePeriodEnd"=now() - interval '5 days', "expiredAt"=now() - interval '12 days'
               WHERE "tenantId"=%s''', (TEST_TENANT,))
cur.execute("""UPDATE tenants SET "subscriptionStatus"='SUSPENDED' WHERE id=%s""", (TEST_TENANT,))
conn.commit()
print('  école test suspendue (SUSPENDED, grâce dépassée)')

try:
    # ── 3. Login école ─────────────────────────────────────────────────────
    print('\n=== 3. Login école test ===')
    school, err = login('recette.promoteur@academia-helm.test', PWD)
    assert school, f'login échoué: {err}'
    print(f"  OK — rôle={school['role']} tenant={school['tenantId']}")

    # ── 4. Lectures doivent passer ─────────────────────────────────────────
    print('\n=== 4. Lectures (doivent passer) ===')
    reads = [
        '/api/students?limit=1',
        '/api/classes',
        '/api/students/transfers/outgoing',
        '/api/academic-years',
    ]
    ok_reads = 0
    for p in reads:
        st, r = call(p, token=school['token'], tenant_id=school['tenantId'])
        ok = st in (200, 201)
        print(f'  GET {p:45s} HTTP {st} {"✅" if ok else "⚠️"}')
        if ok:
            ok_reads += 1
    print(f'  → {ok_reads}/{len(reads)} lectures OK (en lecture seule on peut tout lire)')

    # ── 5. Écritures doivent être bloquées (403 TENANT_SUSPENDED_READ_ONLY) ──
    print('\n=== 5. Écritures (1 route réelle par module — audit statique) ===')
    write_routes = pick_write_routes()
    print(f'  {len(write_routes)} modules testés')
    blocked = 0
    leaks = []
    missing = 0
    for prefix, path in write_routes.items():
        st, r = call('/api' + path, 'POST', {}, token=school['token'], tenant_id=school['tenantId'])
        code = (r or {}).get('code')
        if st == 403 and code == 'TENANT_SUSPENDED_READ_ONLY':
            blocked += 1
            print(f'  POST {path:52s} 403 ✅')
        elif st == 404:
            missing += 1  # route inexistante en prod — ignorée
        else:
            leaks.append((path, st, code or (r or {}).get('message', '')[:70]))
            print(f'  POST {path:52s} {st} {code or ""} ⚠️ NON BLOQUÉ')
    print(f'\n  → RÉSULTAT : {blocked} bloquées · {missing} inexistantes · {len(leaks)} NON couvertes')
    if leaks:
        print('  ⚠️ ROUTES À CORRIGER :')
        for p, st, m in leaks:
            print(f'     {p} → {st} {m}')

    # ── 6. Restauration ─────────────────────────────────────────────────────
finally:
    print("\n=== 6. Restauration de l'état initial ===")
    cur.execute('''UPDATE "HelmSubscription" SET "status"=%s,
                   "currentPeriodStart"=%s, "currentPeriodEnd"=%s,
                   "expiredAt"=%s, "gracePeriodEnd"=%s, "suspendedAt"=%s, "blockedAt"=%s
                   WHERE "tenantId"=%s''', (
        sub_backup['status'], sub_backup['currentPeriodStart'], sub_backup['currentPeriodEnd'],
        sub_backup['expiredAt'], sub_backup['gracePeriodEnd'], sub_backup['suspendedAt'],
        sub_backup['blockedAt'], TEST_TENANT,
    ))
    cur.execute('UPDATE tenants SET "subscriptionStatus"=%s, status=%s WHERE id=%s', (
        tenant_backup['subscriptionStatus'], tenant_backup['status'], TEST_TENANT,
    ))
    conn.commit()
    print(f"  restauré : sub={sub_backup['status']} / tenant={tenant_backup['subscriptionStatus']}")

    # ── 7. Vérification post-restauration ────────────────────────────────────
    st, r = call('/api/auth/login', 'POST', {'email': 'recette.promoteur@academia-helm.test', 'password': PWD})
    tok = (r or {}).get('accessToken') or (r or {}).get('token')
    st, r = call('/api/students', 'POST', {}, token=tok, tenant_id=TEST_TENANT)
    blocked_now = st == 403 and (r or {}).get('code') == 'TENANT_SUSPENDED_READ_ONLY'
    print(f'  écriture post-restauration → HTTP {st} ({(r or {}).get("code") or (r or {}).get("message","")[:60]})')
    print('  ✅ la lecture seule est bien LEVÉE après restauration' if not blocked_now else '  ❌ encore bloquée !')
    conn.close()
