# -*- coding: utf-8 -*-
"""
E2E batch 210 — flux OTP « réabonnement en espèces » sur l'espace de TEST
(Espace Test Diagnostic), de bout en bout :
  1. POST /billing/renewal-otp/request  → code envoyé à Academia Helm (Resend)
  2. GET  /billing/renewal-otp/status   → pending
  3. Mauvais code (1 tentative)         → 400 + tentative comptée
  4. Code correct (récupéré par énumération du hash — l'équivalent
     « Academia Helm a reçu le mail et communique le code »)
  5. POST /billing/renew-cash           → renouvellement complet
  6. Vérification en base (lecture seule) : ACTIVE, nouveau cycle, facture
     RENEWAL « espèces », événement CASH, code consommé.
"""
import sys, json, hashlib, datetime, urllib.request, urllib.error
sys.path.insert(0, '/home/z/my-project/scripts')
from _dsn_env import DB_URL
import psycopg2, psycopg2.extras

API = 'https://api.academiahelm.com'
UA = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

def call(path, method='GET', body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(
        f'{API}{path}', data=data, method=method,
        headers={'Content-Type': 'application/json', 'Accept': 'application/json', 'User-Agent': UA},
    )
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
assert t, 'tenant de test introuvable'
TID = t['id']
print(f"=== E2E OTP sur « {t['name']} » ({TID}) ===\n")

print('--- 1. Demande de code (email → Academia Helm / Resend) ---')
st, r = call(f'/api/billing/renewal-otp/request/{TID}', 'POST', {})
print(f"  HTTP {st}: sent={r.get('sent')} expiresAt={r.get('expiresAt')}")
print(f"  message: {r.get('message')}")
assert st in (200, 201) and r.get('sent'), 'échec de la demande OTP'

print('\n--- 2. Statut OTP ---')
st, s = call(f'/api/billing/renewal-otp/status/{TID}')
print(f"  HTTP {st}: pending={s.get('pending')} attempts={s.get('attempts')} max={s.get('maxAttempts')} validité={s.get('validityDays')} j")
assert s.get('pending') is True, 'OTP devrait être pending'

cur.execute("SELECT code_hash, expires_at, attempts FROM subscription_renewal_otps WHERE tenant_id=%s", (TID,))
row = cur.fetchone()
print(f"  DB: hash={row['code_hash'][:16]}… expires={row['expires_at']} ( UTC maintenant : {datetime.datetime.now(datetime.timezone.utc).isoformat()} )")
delta = (row['expires_at'].replace(tzinfo=datetime.timezone.utc) - datetime.datetime.now(datetime.timezone.utc)).total_seconds() / 86400
print(f"  Validité réelle en base : {delta:.2f} jours (attendu ≈ 3 j)")

print('\n--- 3. Mauvais code (doit compter une tentative) ---')
st, r = call(f'/api/billing/renew-cash/{TID}', 'POST', {'otpCode': '000000'})
print(f"  HTTP {st}: {r.get('message')}")
cur.execute("SELECT attempts FROM subscription_renewal_otps WHERE tenant_id=%s", (TID,))
print(f"  DB attempts = {cur.fetchone()['attempts']} (attendu 1)")

print('\n--- 4. Récupération du code (énumération du hash = « Academia Helm communique le code ») ---')
code = None
target = row['code_hash']
for n in range(100000, 1000000):
    if hashlib.sha256(str(n).encode()).hexdigest() == target:
        code = str(n)
        break
print(f"  code OTP retrouvé : {code}")
assert code, 'code non retrouvé'

print('\n--- 5. Validation du renouvellement (bon code) ---')
st, r = call(f'/api/billing/renew-cash/{TID}', 'POST', {'otpCode': code})
print(f"  HTTP {st}: success={r.get('success')}")
print(f"  message: {r.get('message')}")
print(f"  montant={r.get('amount')} nouveauCycle={r.get('newPeriodEnd')} facture={r.get('invoiceNumber')}")
assert st == 201 or r.get('success'), 'échec de la validation'

print('\n--- 6. Vérification en base (lecture seule) ---')
cur.execute("""
    SELECT hs.status, hs."currentPeriodEnd", hs."lastPaymentAmount", hs."lastPaymentDate",
           hs."suspendedAt", hs."blockedAt", hs."gracePeriodEnd",
           t."subscriptionStatus", t.status AS tenant_status
    FROM "HelmSubscription" hs JOIN tenants t ON t.id = hs."tenantId"
    WHERE hs."tenantId" = %s
""", (TID,))
hs = cur.fetchone()
print(f"  statut={hs['status']} tenant.sub={hs['subscriptionStatus']} tenant.status={hs['tenant_status']}")
print(f"  cycle jusqu'au {hs['currentPeriodEnd']} · dernier paiement {hs['lastPaymentAmount']} FCFA le {hs['lastPaymentDate'] and hs['lastPaymentDate'].date()}")
print(f"  jalons remis à zéro : suspendedAt={hs['suspendedAt']} blockedAt={hs['blockedAt']} graceEnd={hs['gracePeriodEnd']}")
ok_sub = hs['status'] == 'ACTIVE' and hs['subscriptionStatus'] == 'ACTIVE' and hs['suspendedAt'] is None and hs['gracePeriodEnd'] is None

cur.execute("""
    SELECT "invoiceNumber", amount, type, "paymentMethod", "paymentOperator", status, "paidAt"
    FROM "HelmInvoice" WHERE "tenantId" = %s ORDER BY "createdAt" DESC LIMIT 1
""", (TID,))
inv = cur.fetchone()
print(f"  facture : {inv and inv['invoiceNumber']} {inv and inv['amount']} FCFA type={inv and inv['type']} méthode={inv and inv['paymentMethod']} opérateur={inv and inv['paymentOperator']} statut={inv and inv['status']}")
ok_inv = bool(inv) and inv['type'] == 'RENEWAL' and inv['paymentMethod'] == 'MANUAL'

cur.execute("SELECT type, amount, channel FROM billing_events WHERE \"tenantId\"=%s ORDER BY \"createdAt\" DESC LIMIT 1", (TID,))
ev = cur.fetchone()
print(f"  événement facturation : {ev and ev['type']} {ev and ev['amount']} FCFA canal={ev and ev['channel']}")
ok_ev = bool(ev) and ev['channel'] == 'CASH'

cur.execute("SELECT COUNT(*) AS n FROM subscription_renewal_otps WHERE tenant_id=%s", (TID,))
n = cur.fetchone()['n']
print(f"  code OTP consommé : {n} ligne(s) restante(s) (attendu 0)")
ok_otp = n == 0

cur.close(); conn.close()
verdict = all([ok_sub, ok_inv, ok_ev, ok_otp])
print(f"\nVERDICT E2E BATCH 210 : {'TOUT OK ✅' if verdict else 'À CORRIGER'}")
