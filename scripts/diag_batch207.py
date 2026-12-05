# -*- coding: utf-8 -*-
"""Diagnostic batch 207 — 3 points du retour promoteur (lecture seule)."""
import sys
sys.path.insert(0, '/home/z/my-project/scripts')
from _dsn_env import DB_URL
import psycopg2, psycopg2.extras, json

MAP = 'e0aaa032-bf95-494a-8dfb-7ea62d9fcdeb'
conn = psycopg2.connect(DB_URL)
cur = conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor)

print("=== 1. Plan actuel de Mon Avenir Plus ===")
cur.execute('SELECT code, name, "yearlyAmount", "initialFee", "isActive" FROM pricing_plans ORDER BY "sortOrder"')
for r in cur.fetchall():
    print(f"  {r['code']:10} | {str(r['name'])[:28]:28} | {r['yearlyAmount']:>7} /an | activation {r['initialFee']:>7} | actif={r['isActive']}")
cur.execute('SELECT s.plan, s."billingCycle", s."annualAmount", s."monthlyAmount", s."setupFee", s.status, '
            's."pendingUpgradePlan", s."upgradeGraceEnd" FROM "HelmSubscription" s WHERE s."tenantId"=%s', (MAP,))
print("  HelmSubscription MAP:", json.dumps(dict(cur.fetchone()), default=str, ensure_ascii=False))
cur.execute('SELECT "subscriptionPlan", "subscriptionStatus" FROM tenants WHERE id=%s', (MAP,))
print("  Tenant MAP:", json.dumps(dict(cur.fetchone()), ensure_ascii=False))

print("\n=== 2. Mail d'upgrade — écoles avec SMTP/config Gmail propre ===")
cur.execute("SELECT table_name FROM information_schema.tables WHERE table_name ILIKE '%mail%' OR table_name ILIKE '%email%' ORDER BY 1")
for r in cur.fetchall():
    print("  table:", r['table_name'])

print("\n=== 3. teacher_class_assignments — index et contraintes ===")
cur.execute("SELECT indexname, indexdef FROM pg_indexes WHERE tablename='teacher_class_assignments'")
for r in cur.fetchall():
    print(" ", r['indexname'], '::', r['indexdef'])
cur.execute("SELECT conname, pg_get_constraintdef(oid) FROM pg_constraint WHERE conrelid='teacher_class_assignments'::regclass")
for r in cur.fetchall():
    print(" ", r['conname'], '::', r['conname'] and r['pg_get_constraintdef'])

conn.close()
print("\n[LECTURE SEULE]")
