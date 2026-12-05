# -*- coding: utf-8 -*-
"""Diagnostic batch 211 — HelmSubscription (VRAIE table opérationnelle) lecture seule."""
import sys
sys.path.insert(0, '/home/z/my-project/scripts')
from _dsn_env import DB_URL
import psycopg2, psycopg2.extras

conn = psycopg2.connect(DB_URL)
conn.set_session(readonly=True, autocommit=True)
cur = conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor)

print('=== HelmSubscription (tous) ===')
cur.execute('''
SELECT hs."tenantId", t.name, t."subscriptionStatus" AS tsub, hs.plan, hs."billingCycle", hs.status,
       hs."currentPeriodEnd" AS fin, hs."gracePeriodEnd" AS grace, hs."expiredAt" AS exp,
       hs."suspendedAt" AS susp, hs."blockedAt" AS blocked, hs."bilingualEnabled" AS bil,
       hs."annualAmount", hs."monthlyAmount", hs."lastPaymentDate", hs."lastPaymentAmount"
FROM "HelmSubscription" hs LEFT JOIN tenants t ON t.id = hs."tenantId"
ORDER BY t.name''')
for r in cur.fetchall():
    print(f"- {str(r['name'])[:38]:40s} plan={str(r['plan']):8s} cycle={str(r['billingCycle']):8s} status={str(r['status']):10s} fin={str(r['fin'])[:10]} grâce={str(r['grace'])[:10]} bil={r['bil']} annuel={r['annualAmount']} t.sub={r['tsub']}")

print('\n=== Tenants SANS HelmSubscription ===')
cur.execute('''
SELECT t.id, t.name, t."subscriptionStatus", t.status FROM tenants t
WHERE NOT EXISTS (SELECT 1 FROM "HelmSubscription" hs WHERE hs."tenantId" = t.id)
ORDER BY t.name''')
for r in cur.fetchall():
    print(f"- {r['name'][:50]:52s} t.sub={r['subscriptionStatus']} t.status={r['status']}")

print('\n=== subscription_renewal_otps (vraie table) ===')
try:
    cur.execute('SELECT * FROM subscription_renewal_otps ORDER BY created_at DESC LIMIT 5')
    rows = cur.fetchall()
    print(f'{len(rows)} ligne(s)')
    for r in rows: print(dict(r))
except Exception as e:
    print('erreur:', e)
conn.close()
