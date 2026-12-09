# -*- coding: utf-8 -*-
"""Diagnostic batch 211 : état des tenants + abonnements (lecture seule)."""
import sys
sys.path.insert(0, '/home/z/my-project/scripts')
from _dsn_env import DB_URL
import psycopg2, psycopg2.extras

conn = psycopg2.connect(DB_URL)
conn.set_session(readonly=True, autocommit=True)
cur = conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor)

print('=== Tenants + abonnements ===')
cur.execute("""
SELECT t.id, t.name, t.status AS tenant_status, t.subscription_status,
       t.type AS tenant_type,
       hs.status AS sub_status, hs.plan, hs.current_period_end, hs.grace_period_end
FROM tenants t
LEFT JOIN helm_subscriptions hs ON hs.tenant_id = t.id
ORDER BY t.name
""")
for r in cur.fetchall():
    print(f"- {r['name'][:40]:42s} | tenant={str(r['tenant_status']):10s} substat={str(r['subscription_status']):10s} type={str(r['tenant_type']):10s} | helm={str(r['sub_status']):10s} plan={str(r['plan']):15s} fin={str(r['current_period_end'])[:10]} grâce={str(r['grace_period_end'])[:10]}")

print('\n=== Colonnes helm_subscriptions (bilingue?) ===')
cur.execute("""
SELECT column_name FROM information_schema.columns
WHERE table_name = 'helm_subscriptions' ORDER BY ordinal_position
""")
cols = [r['column_name'] for r in cur.fetchall()]
print(', '.join(cols))
conn.close()
