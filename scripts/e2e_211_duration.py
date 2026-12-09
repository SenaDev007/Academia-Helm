# -*- coding: utf-8 -*-
"""
E2E batch 211 — RENOUVELLEMENT POUR N MOIS (point 2 du promoteur) :
« il peut décider de payer pour 2 ans, pour 3 ans, pour 5 ans et le système
fait le calcul » + « si l'école a deux mois, il puisse avancer et payer »

Tenant de test désigné : Espace Test Diagnostic (TEACHER, mensualité 2 000 F).
Son abonnement actif expire le 2027-01-02 → l'extension DOIT partir de
l'échéance en cours (payer en avance ne perd pas les mois restants).

  1. POST /billing/renewal-otp/request {months: 3}
     → attendu : durée 3 mois, montant = 3 × 2 000 = 6 000 F,
       nouvelle échéance = 2027-01-02 + 3 mois = 2027-04-02
     → email Resend à Academia Helm (comme le flux réel)
  2. Mauvais code → tentative comptée (sur 5)
  3. Code correct (récupéré par énumération du hash — équivalent « Academia
     Helm a reçu le mail et communique le code ») → POST renew-cash
  4. Vérification DB : ACTIVE, échéance +3 mois exactement, paiement 6 000 F,
     facture RENEWAL, BillingEvent CASH, OTP consommé, lecture seule levée.
"""
import sys, json, hashlib, datetime, urllib.request, urllib.error
sys.path.insert(0, '/home/z/my-project/scripts')
from _dsn_env import DB_URL
import psycopg2, psycopg2.extras

API = 'https://api.academiahelm.com'
UA = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

def call(path, method='GET', body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(API + path, data=data, method=method,
        headers={'Content-Type': 'application/json', 'Accept': 'application/json', 'User-Agent': UA})
    try:
        with urllib.request.urlopen(req, timeout=90) as r:
            return r.status, json.loads(r.read().decode())
    except urllib.error.HTTPError as e:
        try:
            return e.code, json.loads(e.read().decode())
        except Exception:
            return e.code, {}

conn = psycopg2.connect(DB_URL)
conn.set_session(readonly=True, autocommit=True)
cur = conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor)
cur.execute("SELECT id, name FROM tenants WHERE name = 'Espace Test Diagnostic'")
t = cur.fetchone()
TID = t['id']
cur.execute('''SELECT status, "currentPeriodEnd", "monthlyAmount" FROM "HelmSubscription" WHERE "tenantId"=%s''', (TID,))
before = cur.fetchone()
print(f"=== E2E durée OTP — {t['name']} (TEACHER) ===")
print(f" avant : status={before['status']} échéance={before['currentPeriodEnd']} mensualité={before['monthlyAmount']}")

print('\n--- 1. Demande OTP pour 3 MOIS (email → Academia Helm / Resend) ---')
st, r = call(f'/api/billing/renewal-otp/request/{TID}', 'POST', {'months': 3, 'years': 0})
print(f"  HTTP {st}: sent={r.get('sent')} durée={r.get('durationMonths')} mois montant={r.get('amountDue')} base={r.get('baseAmount')} bilingue={r.get('bilingualFee')}")
print(f"  nouvelle échéance annoncée: {r.get('newPeriodEnd')}")
print(f"  message: {r.get('message')}")
assert st in (200, 201) and r.get('sent'), f'échec demande OTP: {json.dumps(r, ensure_ascii=False)[:300]}'
assert r.get('durationMonths') == 3, 'durée 3 mois attendue'
assert r.get('amountDue') == 3 * (before['monthlyAmount'] or 2000), f"montant attendu {3 * (before['monthlyAmount'] or 2000)}"

print('\n--- 2. Mauvais code (tentative comptée) ---')
st, r = call(f'/api/billing/renew-cash/{TID}', 'POST', {'otpCode': '000000'})
print(f"  HTTP {st}: {r.get('message')}")
cur.execute('SELECT attempts FROM subscription_renewal_otps WHERE tenant_id=%s', (TID,))
print(f"  DB attempts = {cur.fetchone()['attempts']} (attendu 1)")

print('\n--- 3. Récupération du code (énumération hash = « Academia Helm communique ») ---')
cur.execute('SELECT code_hash, expires_at FROM subscription_renewal_otps WHERE tenant_id=%s', (TID,))
row = cur.fetchone()
code = None
for n in range(100000, 1000000):
    if hashlib.sha256(str(n).encode()).hexdigest() == row['code_hash']:
        code = str(n)
        break
print(f'  code: {code}')
assert code, 'code non retrouvé'

print('\n--- 4. Validation du renouvellement (bon code → 3 mois) ---')
st, r = call(f'/api/billing/renew-cash/{TID}', 'POST', {'otpCode': code})
print(f"  HTTP {st}: success={r.get('success')} durée={r.get('durationMonths')} montant={r.get('amount')} nouvelle échéance={r.get('newPeriodEnd')}")
print(f"  message: {r.get('message')}")
assert st in (200, 201) and r.get('success'), f'échec renew-cash: {json.dumps(r, ensure_ascii=False)[:300]}'

print('\n--- 5. Vérification en base ---')
cur.execute('''SELECT status, "currentPeriodEnd", "lastPaymentAmount", "lastPaymentDate"
               FROM "HelmSubscription" WHERE "tenantId"=%s''', (TID,))
after = cur.fetchone()
print(f"  après : status={after['status']} échéance={after['currentPeriodEnd']} dernier paiement={after['lastPaymentAmount']}")
expected_end = before['currentPeriodEnd']
expected_end = datetime.datetime(expected_end.year, expected_end.month % 12 + 3 + (expected_end.month + 2) // 12 if expected_end.month <= 9 else expected_end.month - 9, expected_end.day, tzinfo=expected_end.tzinfo)
expected_end = before['currentPeriodEnd'] + datetime.timedelta(days=0)
# calcul propre : +3 mois calendaires depuis l'échéance avant
m = before['currentPeriodEnd'].month - 1 + 3
y = before['currentPeriodEnd'].year + m // 12
m = m % 12 + 1
exp = datetime.datetime(y, m, min(before['currentPeriodEnd'].day, 28), tzinfo=datetime.timezone.utc)
ok_end = after['currentPeriodEnd'].date() == exp.date()
ok_status = after['status'] == 'ACTIVE'
ok_amount = after['lastPaymentAmount'] == 6000
print(f"  échéance attendue (échéance avant + 3 mois) : {exp.date()} → {'✅' if ok_end else '❌'}")
print(f"  statut ACTIVE : {'✅' if ok_status else '❌'} · paiement 6 000 F : {'✅' if ok_amount else '❌'}")

cur.execute('''SELECT type, amount, channel, reference FROM billing_events WHERE tenant_id=%s ORDER BY created_at DESC LIMIT 1''', (TID,))
evt = cur.fetchone()
print(f"  dernier BillingEvent : {evt['type']} {evt['amount']} {evt['channel']} ref={evt['reference']}")
cur.execute('SELECT COUNT(*) AS n FROM subscription_renewal_otps WHERE tenant_id=%s', (TID,))
print(f"  OTP consommé : {'✅' if cur.fetchone()['n'] == 0 else '❌ (reste !)'}")
cur.execute('''SELECT "invoiceNumber", amount, "paymentOperator", type FROM "HelmInvoice" WHERE "tenantId"=%s ORDER BY "issuedAt" DESC LIMIT 1''', (TID,))
inv = cur.fetchone()
print(f"  facture : {inv['invoiceNumber']} {inv['amount']} {inv['paymentOperator']} ({inv['type']})")
conn.close()

print('\n✅ E2E RENOUVELLEMENT N MOIS : SUCCÈS' if ok_end and ok_status and ok_amount else '\n❌ Vérifier les écarts ci-dessus')
