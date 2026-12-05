# -*- coding: utf-8 -*-
"""
Vérification post-déploiement batch 210 (build 1.0.73 / 8f0ab03) :
  1. /health → 1.0.73 / 8f0ab03
  2. Table subscription_renewal_otps créée par le ensure (boot API)
  3. Rattrapage du cycle de vie DÉCLENCHÉ via GET /billing/subscription-status
     (lecture publique) pour chaque école — doit matérialiser les transitions
     en retard SANS dépendre du cron externe
  4. État final en base (lecture seule) : suspension effective pour les
     abonnements dont la grâce était dépassée depuis longtemps
"""
import sys, json, datetime, urllib.request
sys.path.insert(0, '/home/z/my-project/scripts')
from _dsn_env import DB_URL
import psycopg2, psycopg2.extras

API = 'https://api.academiahelm.com'

def get(path):
    req = urllib.request.Request(
        f'{API}{path}',
        headers={
            'Accept': 'application/json',
            'User-Agent': 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
        },
    )
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.loads(r.read().decode())

def post(path, body=None):
    data = json.dumps(body or {}).encode()
    req = urllib.request.Request(
        f'{API}{path}',
        data=data,
        method='POST',
        headers={
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            'User-Agent': 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.loads(r.read().decode())
    except urllib.error.HTTPError as e:
        try:
            return json.loads(e.read().decode())
        except Exception:
            return {'http_error': e.code}

conn = psycopg2.connect(DB_URL)
conn.set_session(readonly=True, autocommit=True)
cur = conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor)

print('=== 1. /health ===')
h = get('/health')
ok1 = h.get('version') == '1.0.73' and h.get('commit') == '8f0ab03'
print(f"  version={h.get('version')} commit={h.get('commit')} → {'OK' if ok1 else 'ERREUR'}")

print('\n=== 2. Table subscription_renewal_otps (ensure boot) ===')
cur.execute("SELECT to_regclass('subscription_renewal_otps') AS t")
reg = cur.fetchone()['t']
print(f"  table: {reg} → {'OK' if reg else 'ERREUR (absente)'}")
if reg:
    cur.execute("SELECT column_name FROM information_schema.columns WHERE table_name='subscription_renewal_otps' ORDER BY ordinal_position")
    print('  colonnes:', ', '.join(r['column_name'] for r in cur.fetchall()))

print('\n=== 3. Rattrapage via GET /billing/subscription-status (le vrai test du batch) ===')
cur.execute("""
    SELECT t.id, t.name, t.type, hs.status, hs."currentPeriodEnd", hs."gracePeriodEnd"
    FROM "HelmSubscription" hs JOIN tenants t ON t.id = hs."tenantId"
    ORDER BY t.name
""")
tenants = cur.fetchall()
after = {}
for t in tenants:
    before = t['status']
    try:
        s = get(f"/api/billing/subscription-status/{t['id']}")
        after_status = s.get('status')
    except Exception as e:
        after_status = f'ERREUR:{e}'
    after[t['name']] = after_status
    mark = '🔄 TRANSITION' if before != after_status else ''
    print(f"  {t['name'][:34]:36} {before:13} → {after_status:13} {mark}")

print('\n=== 4. État final en base (lecture seule) ===')
cur.execute("""
    SELECT t.name, hs.status, hs."gracePeriodEnd", hs."suspendedAt", hs."expiredAt",
           t."subscriptionStatus", t.status AS tenant_status
    FROM "HelmSubscription" hs JOIN tenants t ON t.id = hs."tenantId"
    ORDER BY t.name
""")
all_ok = True
for r in cur.fetchall():
    expect_susp = r['gracePeriodEnd'] and r['gracePeriodEnd'].replace(tzinfo=datetime.timezone.utc) < datetime.datetime.now(datetime.timezone.utc) and r['status'] != 'ACTIVE'
    ok = (not expect_susp) or r['status'] == 'SUSPENDED'
    if not ok:
        all_ok = False
    print(f"  {r['name'][:34]:36} hs={r['status']:13} tenant.sub={str(r['subscriptionStatus']):13} "
          f"graceEnd={r['gracePeriodEnd'] and r['gracePeriodEnd'].date()} susp={r['suspendedAt'] and r['suspendedAt'].date()} "
          f"{'OK' if ok else 'ERREUR : devrait être SUSPENDED'}")

cur.close(); conn.close()
print(f"\nVERDICT BATCH 210 (transitions): {'TOUT OK' if all_ok and ok1 else 'À CORRIGER'}")
