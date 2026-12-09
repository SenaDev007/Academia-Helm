# -*- coding: utf-8 -*-
"""Vérification post-déploiement batch 208 (lecture seule).
1. /health → 1.0.70 / 97e4dfd
2. /api/public/pricing/plans → catalogue officiel
3. GET /api/billing/subscription-status/:tenantId (public) pour chaque école → plan/montant officiels
4. Tables legacy : subscription_plans + subscriptions toujours au catalogue officiel
5. pricing_plans intouché
"""
import sys, json, urllib.request
sys.path.insert(0, '/home/z/my-project/scripts')
from _dsn_env import DB_URL
import psycopg2, psycopg2.extras

def get(url):
    req = urllib.request.Request(url, headers={'User-Agent': 'verify-208'})
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.loads(r.read().decode())

ok_all = True

print("=== 1. /health ===")
h = get('https://api.academiahelm.com/health')
print(f"  version={h.get('version')} commit={h.get('commit')}")
ok_all &= (h.get('version') == '1.0.71' and h.get('commit') == 'c024603')

print("=== 2. /api/platform/public/pricing-plans (pricing_plans — page /tarification) ===")
plans = get('https://api.academiahelm.com/api/platform/public/pricing-plans')
expected = {'SEED': 50000, 'GROW': 75000, 'LEAD': 100000, 'NETWORK': 150000}
for p in plans:
    if p.get('code') in expected:
        good = p.get('yearlyAmount') == expected[p['code']] and p.get('initialFee') == 500000 and not p.get('monthlyAmount')
        print(f"  {p['code']:8s} {p['name']:22s} annuel={p.get('yearlyAmount')} activation={p.get('initialFee')} → {'OK' if good else 'ERREUR'}")
        ok_all &= good
    elif p.get('code') == 'BILINGUAL':
        good = p.get('yearlyAmount') == 100000
        print(f"  BILINGUAL {p['name']} annuel={p.get('yearlyAmount')} → {'OK' if good else 'ERREUR'}")
        ok_all &= good

print("=== 2bis. /api/public/pricing (legacy réécrite — doit être au nouveau tarif) ===")
legacy = get('https://api.academiahelm.com/api/public/pricing')
for p in legacy:
    code = p.get('code')
    yearly = p.get('pricing', {}).get('yearly', {}).get('base')
    monthly = p.get('pricing', {}).get('monthly', {}).get('base')
    exp_yearly = expected.get(code, 100000 if code == 'BILINGUAL' else None)
    good = (exp_yearly == yearly and monthly == 0) if exp_yearly is not None else True
    print(f"  {code:9s} annuel={yearly} mensuel={monthly} → {'OK' if good else 'ERREUR'}")
    if code in expected:
        ok_all &= good

print("=== 3. subscription-status LIVE par école (HelmSubscription) ===")
TENANTS = {
    "CSP Mon Avenir Plus N'Dali": 'e0aaa032-bf95-494a-8dfb-7ea62d9fcdeb',
    'Le Palmares Plus': '92d65007-9df3-4a40-ba63-82ba86fe90ad',
    'EPP Sainte Thérèse': 'bf1eaeb2-a493-47f0-8729-d363a7a418f6',
    'La Gaité': '9fe9df22-26a4-4c76-bec2-1270defcf5e3',
    'Imperial Cité': 'd3ec0d6f-55e3-4e8b-bc2a-bb549b837cfe',
    'Academia Helm': '178d5b6b-d4f3-4246-bc8c-76a2e8fc2e4b',
}
EXPECT_SUB = {
    "CSP Mon Avenir Plus N'Dali": ('NETWORK', 150000),
    'Le Palmares Plus': ('LEAD', 100000),
    'EPP Sainte Thérèse': ('LEAD', 100000),
    'La Gaité': ('LEAD', 100000),
    'Imperial Cité': ('LEAD', 100000),
    'Academia Helm': ('SEED', 50000),
}
for name, tid in TENANTS.items():
    try:
        s = get(f'https://api.academiahelm.com/api/billing/subscription-status/{tid}')
        plan, amt = s.get('plan'), s.get('annualAmount')
        exp_plan, exp_amt = EXPECT_SUB[name]
        good = plan == exp_plan and int(amt or 0) == exp_amt and s.get('status') == 'ACTIVE'
        print(f"  {name[:28]:30s} plan={plan} annuel={amt} statut={s.get('status')} → {'OK' if good else 'ERREUR (attendu %s %s)' % (exp_plan, exp_amt)}")
        ok_all &= good
    except Exception as e:
        print(f"  {name}: erreur {e}")
        ok_all = False

print("=== 4. Tables legacy (après déploiement — le boot n'a rien réécrit) ===")
conn = psycopg2.connect(DB_URL)
cur = conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor)
cur.execute("SELECT code, name, monthly_price, yearly_price FROM subscription_plans ORDER BY code")
for r in cur.fetchall():
    print(f"  plan legacy: {r['code']:9s} {r['name']:22s} mensuel={r['monthly_price']} annuel={r['yearly_price']}")
cur.execute('SELECT count(*) c FROM subscription_plans WHERE code LIKE %s OR code LIKE %s OR monthly_price <> 0', ('BASIC%', 'GROUP_%'))
bad = cur.fetchone()['c']
print(f"  anciens codes legacy restants: {bad} → {'OK' if bad == 0 else 'ERREUR'}")
ok_all &= (bad == 0)
cur.execute('SELECT count(*) c FROM subscriptions WHERE amount NOT IN (50000,75000,100000,150000)')
bad2 = cur.fetchone()['c']
print(f"  montants legacy hors grille: {bad2} → {'OK' if bad2 == 0 else 'ERREUR'}")
ok_all &= (bad2 == 0)
conn.close()

print("\nVERDICT:", "✅ TOUT OK" if ok_all else "❌ DES ERREURS")
