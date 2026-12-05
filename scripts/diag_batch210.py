# -*- coding: utf-8 -*-
"""
Diagnostic batch 210 (LECTURE SEULE) — blocage lecture seule après grâce :
  1. État réel des HelmSubscriptions (statut, dates de cycle, grâce, suspension, blocage)
     + flag « transition en retard » : statut non avancé alors qu'une échéance est passée
     → prouve si le cron quotidien applique les transitions (blocage réel ou non).
  2. Tenants : subscriptionStatus vs status (cohérence lue par TenantSuspensionGuard).
"""
import sys
sys.path.insert(0, '/home/z/my-project/scripts')
from _dsn_env import DB_URL
import psycopg2, psycopg2.extras

conn = psycopg2.connect(DB_URL)
conn.set_session(readonly=True, autocommit=True)
cur = conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor)

print("=== 1. HelmSubscriptions — état + retards de transition ===")
cur.execute("""
    SELECT t.name AS ecole, t.type, hs.status, hs.plan, hs."billingCycle",
           hs."annualAmount", hs."monthlyAmount",
           hs."currentPeriodEnd", hs."expiredAt", hs."gracePeriodEnd",
           hs."suspendedAt", hs."blockedAt", hs."notifiedBlockWarning",
           hs."reactivationFee"
    FROM helm_subscriptions hs
    JOIN tenants t ON t.id = hs."tenantId"
    ORDER BY t.name
""")
rows = cur.fetchall()
now = __import__('datetime').datetime.now(__import__('datetime').timezone.utc)

def dt(v):
    return v.replace(tzinfo=__import__('datetime').timezone.utc) if v and v.tzinfo is None else v

for r in rows:
    late = []
    cpe = dt(r['currentPeriodEnd']); gpe = dt(r['gracePeriodEnd']); sa = dt(r['suspendedAt'])
    if r['status'] in ('ACTIVE', 'TRIALING') and cpe and now > cpe:
        late.append('EXPIRÉ non transitionné (dépasse currentPeriodEnd)')
    if r['status'] == 'GRACE_PERIOD' and gpe and now > gpe:
        late.append(f'GRÂCE DÉPASSÉE depuis {(now - gpe).days} j — devrait être SUSPENDED')
    if r['status'] == 'SUSPENDED' and sa and (now - sa).days > 30:
        late.append(f'SUSPENDU depuis {(now - sa).days} j — devrait être BLOCKED (J+37)')
    flag = ' ⚠️ ' + ' ; '.join(late) if late else ''
    print(f"  {r['ecole'][:34]:36} {r['type'] or '':8} {r['status']:13} plan={r['plan']} {r['billingCycle']} "
          f"{r['annualAmount']}/an — periodEnd={r['currentPeriodEnd']}, graceEnd={r['gracePeriodEnd']}, "
          f"susp={r['suspendedAt']}, blocked={r['blockedAt']}{flag}")

print("\n=== 2. Tenants — cohérence subscriptionStatus / status (lus par TenantSuspensionGuard) ===")
cur.execute("""
    SELECT name, type, status, "subscriptionStatus"
    FROM tenants ORDER BY name
""")
for r in cur.fetchall():
    print(f"  {r['name'][:34]:36} type={r['type']:8} status={r['status']:10} subscriptionStatus={r['subscriptionStatus']}")

print("\n=== 3. Légende du diagnostic ===")
print("  - « GRÂCE DÉPASSÉE ... devrait être SUSPENDED » = le blocage lecture seule N'A PAS eu lieu")
print("    (transition non appliquée → TenantSuspensionGuard ne voit jamais SUSPENDED → écritures permises).")

cur.close()
conn.close()
print("\nOK — lecture seule, aucune écriture.")
