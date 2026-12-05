# -*- coding: utf-8 -*-
"""
Diagnostic batch 213 — workflow ÉCOLES ANNEXES (module Paramètres → École et Groupe).

Le promoteur signale : « arrivé à la génération du contrat d'abonnement et
autres, l'école ne se crée pas normalement ».

Étape 1 (ce script, LECTURE SEULE) :
  - login compte recette promoteur (Academia Helm) ;
  - GET /onboarding/annex/eligibility → écoles gérées, rang d'annexe, tarifs ;
  - lecture DB : drafts d'onboarding du promoteur (statuts, pays, plans),
    UserTenant du promoteur, tenants existants de son groupe ;
  - état de la table countries (7 pays de la sous-région).
"""
import sys, json
sys.path.insert(0, '/home/z/my-project/scripts')
from _dsn_env import DB_URL
import psycopg2, psycopg2.extras
import urllib.request, urllib.error

API = 'https://api.academiahelm.com'
UA = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
PWD = 'Recette!123-Prod'
PROMOTER_EMAIL = 'recette.promoteur@academia-helm.test'

def call(path, method='GET', body=None, token=None, tenant_id=None):
    data = json.dumps(body).encode() if body is not None else None
    headers = {'Content-Type': 'application/json', 'Accept': 'application/json', 'User-Agent': UA}
    if token:
        headers['Authorization'] = f'Bearer {token}'
    if tenant_id:
        headers['x-tenant-id'] = tenant_id
    req = urllib.request.Request(API + path, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=90) as r:
            raw = r.read().decode()
            try:
                return r.status, json.loads(raw)
            except Exception:
                return r.status, raw[:400]
    except urllib.error.HTTPError as e:
        raw = e.read().decode()
        try:
            return e.code, json.loads(raw)
        except Exception:
            return e.code, raw[:400]
    except Exception as e:
        return -1, str(e)

def main():
    # ── 1. Login promoteur recette ──
    st, r = call('/api/auth/login', 'POST', {'email': PROMOTER_EMAIL, 'password': PWD})
    print(f"[1] LOGIN {PROMOTER_EMAIL}: HTTP {st}")
    if st != 200 or not isinstance(r, dict):
        print('    ->', json.dumps(r, ensure_ascii=False)[:600]); return
    token = r.get('accessToken') or (r.get('data') or {}).get('accessToken')
    user = r.get('user') or (r.get('data') or {}).get('user') or {}
    user_id = user.get('id')
    print(f"    user_id={user_id} role={user.get('role')} tenantId={user.get('tenantId')}")

    # ── 2. Eligibilité annexe (ce que voit l'onglet École et Groupe) ──
    st, elig = call('/api/onboarding/annex/eligibility', token=token)
    print(f"\n[2] GET /onboarding/annex/eligibility: HTTP {st}")
    print(json.dumps(elig, ensure_ascii=False, indent=2, default=str)[:2500])

    # ── 3. Lecture DB ──
    conn = psycopg2.connect(DB_URL)
    cur = conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor)

    print("\n[3] DB — drafts d'onboarding du promoteur :")
    cur.execute("""
        SELECT id, school_name, city, country, school_type, phone, email, bilingual,
               status, selected_plan_id, schools_count, preferred_subdomain,
               promoter_email, otp_verified, created_at, updated_at
        FROM onboarding_drafts
        WHERE promoter_email = %s
        ORDER BY created_at DESC LIMIT 10
    """, (PROMOTER_EMAIL,))
    for d in cur.fetchall():
        print(f"    - {d['id'][:8]} « {d['school_name']} » pays={d['country']} status={d['status']} "
              f"plan={d['selected_plan_id']} bilingual={d['bilingual']} subdomain={d['preferred_subdomain']} "
              f"créé={d['created_at']}")
        # priceSnapshot (remise barème annexe)
        cur.execute("SELECT price_snapshot FROM onboarding_drafts WHERE id=%s", (d['id'],))
        row = cur.fetchone()
        try:
            snap = json.loads(row['price_snapshot']) if row and row['price_snapshot'] else {}
            print(f"      snapshot: initialFee={snap.get('initialFee')} activationBaseFee={snap.get('activationBaseFee')} "
                  f"annexRank={snap.get('annexRank')} planCode={snap.get('planCode')} marked={bool(snap.get('paymentMarked'))}")
        except Exception as e:
            print(f"      snapshot: illisible ({e})")

    if not user_id:
        print("\n[!] user_id absent du login — suite DB générique")
    else:
        print(f"\n[4] DB — UserTenant du promoteur {user_id} :")
        cur.execute("""
            SELECT ut."tenantId", t.name, t.status, t.type, t.subdomain, ut.role, ut."isActive",
                   c.name AS country
            FROM user_tenants ut
            JOIN tenants t ON t.id = ut."tenantId"
            LEFT JOIN countries c ON c.id = t."countryId"
            WHERE ut."userId" = %s
            ORDER BY ut."createdAt"
        """, (user_id,))
        for ut in cur.fetchall():
            print(f"    - {ut['tenantId'][:8]} « {ut['name']} » status={ut['status']} type={ut['type']} "
                  f"pays={ut['country']} subdomain={ut['subdomain']} role={ut['role']} actif={ut['isActive']}")

    print("\n[5] DB — pays disponibles (table countries) :")
    cur.execute('SELECT code, name, "phonePrefix" FROM countries ORDER BY name')
    for c in cur.fetchall():
        print(f"    - {c['code']} {c['name']} ({c['phonePrefix']})")

    print("\n[6] DB — tenants écoles du groupe (nom proche recette/test) :")
    cur.execute("""
        SELECT id, name, status, type, subdomain, "createdAt"
        FROM tenants
        WHERE name ILIKE '%academia helm%' OR name ILIKE '%annexe%'
        ORDER BY "createdAt" DESC LIMIT 8
    """)
    for t in cur.fetchall():
        print(f"    - {t['id'][:8]} « {t['name']} » status={t['status']} subdomain={t['subdomain']} créé={t['createdAt']}")

    conn.close()

if __name__ == '__main__':
    main()
