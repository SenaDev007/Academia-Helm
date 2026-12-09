# -*- coding: utf-8 -*-
"""Diagnostic batch 211 — CSPEB + bilingue + tenants complets (lecture seule)."""
import sys
sys.path.insert(0, '/home/z/my-project/scripts')
from _dsn_env import DB_URL
import psycopg2, psycopg2.extras

conn = psycopg2.connect(DB_URL)
conn.set_session(readonly=True, autocommit=True)
cur = conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor)

print('=== Tenants (id complet + nom complet) ===')
cur.execute('SELECT id, name, status, "subscriptionStatus", type FROM tenants ORDER BY name')
for r in cur.fetchall():
    print(f"- {r['name']}\n    id={r['id']} status={r['status']} sub={r['subscriptionStatus']} type={r['type']}")

print('\n=== Tables bilingue ===')
cur.execute("SELECT table_name FROM information_schema.tables WHERE table_schema='public' AND (table_name ILIKE '%bilingual%' OR table_name ILIKE '%bilingue%')")
for r in cur.fetchall():
    print(r['table_name'])

print('\n=== Colonnes subscriptions utiles ===')
cur.execute("SELECT column_name FROM information_schema.columns WHERE table_name='subscriptions' AND column_name ILIKE '%biling%'")
print([r['column_name'] for r in cur.fetchall()])

print('\n=== billing_events récents (tous tenants) ===')
cur.execute("""
SELECT be."tenantId", t.name, be.type, be."createdAt", LEFT(be.description, 80) AS descr
FROM billing_events be LEFT JOIN tenants t ON t.id = be."tenantId"
ORDER BY be."createdAt" DESC LIMIT 25
""")
for r in cur.fetchall():
    print(f"- {str(r['createdAt'])[:19]} {str(r['name'])[:30]:32s} {str(r['type']):20s} {r['descr']}")

print('\n=== subscription_plans (grille officielle) ===')
cur.execute('SELECT * FROM subscription_plans ORDER BY 1')
for r in cur.fetchall():
    print(dict(r))
conn.close()
