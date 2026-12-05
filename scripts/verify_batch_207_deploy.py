# -*- coding: utf-8 -*-
"""
Vérification post-déploiement batch 207 (lecture seule) :
  1. Plan Mon Avenir Plus = NETWORK 150 000/an ACTIF, zéro pendingUpgrade
  2. Index unique teacher_class_assignments = 4 colonnes (avec classId),
     ancien index 3 colonnes disparu
  3. Distribution des souscriptions écoles (contrôle)
"""
import sys
sys.path.insert(0, '/home/z/my-project/scripts')
from _dsn_env import DB_URL
import psycopg2, psycopg2.extras, json

MAP = 'e0aaa032-bf95-494a-8dfb-7ea62d9fcdeb'
conn = psycopg2.connect(DB_URL)
cur = conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor)

print("=== 1. Plan CSP Mon Avenir Plus N'Dali ===")
cur.execute('SELECT plan, "billingCycle", "annualAmount", "monthlyAmount", "setupFee", status, '
            '"pendingUpgradePlan", "upgradeGraceEnd" FROM "HelmSubscription" WHERE "tenantId"=%s', (MAP,))
sub = dict(cur.fetchone())
print("  HelmSubscription:", json.dumps(sub, default=str, ensure_ascii=False))
cur.execute('SELECT "subscriptionPlan", "subscriptionStatus", "studentEnrollmentBlocked" FROM tenants WHERE id=%s', (MAP,))
ten = dict(cur.fetchone())
print("  Tenant:", json.dumps(ten, ensure_ascii=False))
ok1 = (sub['plan'] == 'NETWORK' and int(sub['annualAmount']) == 150000
       and sub['pendingUpgradePlan'] is None and sub['upgradeGraceEnd'] is None
       and ten['subscriptionStatus'] == 'ACTIVE' and ten['subscriptionPlan'] == 'NETWORK')
print("  →", "OK" if ok1 else "ERREUR !")

print("\n=== 2. Index teacher_class_assignments ===")
cur.execute("SELECT indexname FROM pg_indexes WHERE tablename='teacher_class_assignments' AND indexname LIKE '%teacherId_classSubjectId%'")
idx = [r['indexname'] for r in cur.fetchall()]
for i in idx:
    print("  ", i)
ok2 = (len(idx) == 1 and 'classId' in idx[0])
print("  →", "OK (unicité par section)" if ok2 else "ERREUR !")

print("\n=== 3. Distribution souscriptions écoles (contrôle) ===")
cur.execute("""
  SELECT t.name, s.plan, s."annualAmount", s."setupFee", s.status
  FROM "HelmSubscription" s JOIN tenants t ON t.id = s."tenantId"
  WHERE t.type = 'SCHOOL' ORDER BY t.name
""")
for r in cur.fetchall():
    print(f"  {r['name'][:45]:45} | {r['plan']:8} | {r['annualAmount']:>7}/an | activation {r['setupFee']:>7} | {r['status']}")

conn.close()
print("\nVérification terminée — aucune écriture effectuée.")
