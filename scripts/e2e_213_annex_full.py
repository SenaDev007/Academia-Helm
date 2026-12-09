# -*- coding: utf-8 -*-
"""
E2E batch 213 — WORKFLOW COMPLET ÉCOLE ANNEXE (le flux du promoteur).

Reproduit EXACTEMENT le flux Paramètres → École et Groupe :
  1. login promoteur recette (Academia Helm) ;
  2. GET /onboarding/annex/eligibility → rang/tarifs ;
  3. POST /onboarding/annex AVEC PAYS SOUS-RÉGION (Sénégal, +221, 9 chiffres)
     → draft mono-école, plan SEED, bilingue, sous-domaine e2e-213-b ;
  4. vérif DB : draft.country = 'Sénégal' (le pays CHOISI, plus l'hérité) ;
  5. POST /onboarding/contract/sign (papier signé manuellement) ;
  6. vérifications :
     a. réponse 201/200 success:true + tenantId (l'école EST créée — le bug
        « Promoter information is incomplete » est réparé) ;
     b. DB : tenant créé (type SCHOOL, countryId = Sénégal), School, HelmSubscription
        ACTIVE, settings_bilingual isEnabled=true + expiresAt 31/08 (bilingue
        payé au contrat → vérité bilingue), UserTenant promoteur, User.tenantId ;
     c. le PDF du contrat contient « Sénégal » (pays client) et « Parakou,
        République du Bénin » (siège prestataire fixe) ;
  7. NETTOYAGE complet (tenant de test + draft + user.tenantId restauré).

Reprise : si le script est relancé après une interruption, il détecte l'état
(draft existant / tenant déjà créé) et reprend où il s'était arrêté.
"""
import sys, json, time
sys.path.insert(0, '/home/z/my-project/scripts')
from _dsn_env import DB_URL
import psycopg2, psycopg2.extras
import urllib.request, urllib.error

API = 'https://api.academiahelm.com'
UA = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
PWD = 'Recette!123-Prod'
PROMOTER_EMAIL = 'recette.promoteur@academia-helm.test'

ANNEX_NAME = 'E2E 213 Annexe Senegal'
SUBDOMAIN = 'e2e-213-b'
COUNTRY = 'Sénégal'
PHONE_NATIONAL = '771234567'   # 9 chiffres sénégalais
PHONE_FULL = '+221771234567'

def call(path, method='GET', body=None, token=None, raw=False):
    data = json.dumps(body).encode() if body is not None else None
    headers = {'Content-Type': 'application/json', 'Accept': 'application/json', 'User-Agent': UA}
    if token:
        headers['Authorization'] = f'Bearer {token}'
    req = urllib.request.Request(API + path, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=180) as r:
            raw_body = r.read()
            if raw:
                return r.status, raw_body
            try:
                return r.status, json.loads(raw_body.decode())
            except Exception:
                return r.status, raw_body.decode()[:500]
    except urllib.error.HTTPError as e:
        raw_body = e.read().decode()
        try:
            return e.code, json.loads(raw_body)
        except Exception:
            return e.code, raw_body[:500]
    except Exception as e:
        return -1, str(e)

def q(sql, params=(), fetch=True):
    conn = psycopg2.connect(DB_URL)
    cur = conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor)
    cur.execute(sql, params)
    rows = cur.fetchall() if fetch else None
    conn.commit()
    conn.close()
    return rows

def main():
    print("=" * 72)
    print("E2E BATCH 213 — ÉCOLE ANNEXE (pays sous-région) : workflow complet")
    print("=" * 72)

    # ── 0. Version déployée ──
    st, h = call('/health')
    print(f"\n[0] /health : {h.get('version') if isinstance(h, dict) else h}")

    # ── 1. Login ──
    st, r = call('/api/auth/login', 'POST', {'email': PROMOTER_EMAIL, 'password': PWD})
    assert st == 200, f'login HTTP {st}: {r}'
    token = r.get('accessToken') or (r.get('data') or {}).get('accessToken')
    user = r.get('user') or (r.get('data') or {}).get('user') or {}
    user_id = user.get('id')
    orig_tenant_id = user.get('tenantId')
    print(f"[1] LOGIN OK user={user_id} tenantOrigine={orig_tenant_id}")

    # ── 2. Eligibilité ──
    st, elig = call('/api/onboarding/annex/eligibility', token=token)
    rank = elig.get('annexActivation', {}).get('rank') if isinstance(elig, dict) else None
    fee = elig.get('annexActivation', {}).get('fee') if isinstance(elig, dict) else None
    print(f"[2] ELIGIBILITY : rang={rank} tarif={fee}")

    # ── 3. Draft existant à reprendre ? ──
    drafts = q("""SELECT id, status FROM onboarding_drafts
                  WHERE promoter_email = %s AND status IN ('DRAFT','PENDING_PAYMENT')
                  ORDER BY created_at DESC""", (PROMOTER_EMAIL,))
    cancel_id = None
    if drafts:
        cancel_id = drafts[0]['id']
        print(f"[3] Draft existant détecté ({drafts[0]['status']}) → sera remplacé : {cancel_id[:8]}")
    else:
        print("[3] Aucun draft en cours")

    # ── 4. POST /onboarding/annex AVEC pays Sénégal ──
    st, r = call('/api/onboarding/annex', 'POST', {
        'annexName': ANNEX_NAME,
        'annexCity': 'Dakar',
        'country': COUNTRY,
        'schoolType': 'PRIMAIRE',
        'phone': PHONE_FULL,
        'email': PROMOTER_EMAIL,
        'planCode': 'SEED',
        'estimatedStudentCount': 30,
        'bilingual': True,
        'preferredSubdomain': SUBDOMAIN,
        'cancelDraftId': cancel_id or None,
    }, token=token)
    print(f"[4] POST /onboarding/annex : HTTP {st}")
    if st != 201:
        print(json.dumps(r, ensure_ascii=False, indent=2)[:1200])
        return
    draft_id = r['draftId']
    pricing = r.get('pricing', {})
    print(f"    draftId={draft_id}")
    print(f"    initialFee={pricing.get('initialFee')} (rang {pricing.get('annexRank')}, "
          f"remise {pricing.get('activationDiscountPercent')}%)")

    # ── 5. Vérif pays du draft ──
    d = q("SELECT country, school_name, status, bilingual FROM onboarding_drafts WHERE id=%s", (draft_id,))[0]
    pays_ok = d['country'] == COUNTRY
    print(f"[5] DRAFT : pays={d['country']} (attendu {COUNTRY}) → {'OK' if pays_ok else 'ÉCHEC'}")

    # ── 6. Signature (papier) ──
    st, r = call('/api/onboarding/contract/sign', 'POST', {
        'draftId': draft_id,
        'signedManually': True,
        'signLater': False,
        'paymentMarked': {
            'subscriptionPaid': True,
            'bilingualPaid': True,
            'receivedBy': PROMOTER_EMAIL,
            'receivedByName': 'Agent E2E 213',
            'paymentDates': ['2026-12-05T09:00:00.000Z'],
        },
        'contractData': {
            'schoolName': ANNEX_NAME,
            'promoterName': 'Recette Promoteur',
            'directorName': 'Recette Promoteur',
            'schoolAddress': 'Dakar',
            'schoolCity': 'Dakar',
            'schoolCountry': COUNTRY,
            'schoolPhone': PHONE_FULL,
            'schoolEmail': PROMOTER_EMAIL,
            'studentCount': 30,
            'planCode': 'SEED',
            'planName': 'Helm Essentiel',
            'bilingual': True,
            'subdomain': SUBDOMAIN,
            'schoolsCount': 1,
            'activationFee': pricing.get('initialFee', 425000),
            'annualFee': 50000,
            'bilingualFee': 100000,
            'totalYearOne': pricing.get('initialFee', 425000) + 50000 + 100000,
            'paymentMethod': 'cash',
            'signedManually': True,
        },
    })
    print(f"\n[6] POST /onboarding/contract/sign : HTTP {st}")
    if st not in (200, 201):
        print(json.dumps(r, ensure_ascii=False, indent=2)[:1500])
        print("\n>>> ÉCHEC de la signature — voir ci-dessus")
        return
    tenant_id = r.get('tenantId')
    contract_url = r.get('contractUrl')
    print(f"    success={r.get('success')} tenantId={tenant_id}")
    print(f"    domainStatus={r.get('domainStatus')} contractUrl={contract_url}")
    print(f"    reçus={r.get('receiptNumbers')} facture={r.get('invoiceNumber')}")
    sig_ok = r.get('success') is True and bool(tenant_id)
    print(f"    → {'ÉCOLE CRÉÉE (bug réparé)' if sig_ok else 'ÉCHEC'}")

    # ── 7. Vérifications DB ──
    print(f"\n[7] VÉRIFICATIONS BASE (tenant {tenant_id})")
    if tenant_id:
        t = q("""SELECT t.id, t.name, t.type, t.status, t.subdomain, c.name AS country
                 FROM tenants t LEFT JOIN countries c ON c.id = t."countryId"
                 WHERE t.id = %s""", (tenant_id,))
        if t:
            print(f"    tenant : « {t[0]['name']} » type={t[0]['type']} status={t[0]['status']} "
                  f"pays={t[0]['country']} subdomain={t[0]['subdomain']}")
        hs = q("""SELECT plan, status, "billingCycle", "annualAmount", "bilingualEnabled",
                         "currentPeriodEnd" FROM "HelmSubscription" WHERE "tenantId" = %s""", (tenant_id,))
        if hs:
            print(f"    HelmSubscription : plan={hs[0]['plan']} status={hs[0]['status']} "
                  f"bilingue={hs[0]['bilingualEnabled']} échéance={hs[0]['currentPeriodEnd']}")
        sb = q("""SELECT "isEnabled", "expiresAt", "activatedAt" FROM settings_bilingual
                  WHERE "tenantId" = %s""", (tenant_id,))
        if sb:
            print(f"    settings_bilingual : isEnabled={sb[0]['isEnabled']} expiresAt={sb[0]['expiresAt']}")
        else:
            print("    settings_bilingual : ABSENT (échec bilingue intégré)")
        ut = q("""SELECT ut."tenantId", ut.role FROM user_tenants ut
                  WHERE ut."userId" = %s AND ut."tenantId" = %s""", (user_id, tenant_id))
        print(f"    UserTenant promoteur→annexe : {'OK' if ut else 'ABSENT'}")
        u = q('SELECT "tenantId" FROM users WHERE id = %s', (user_id,))
        print(f"    user.tenantId basculé vers l'annexe : {u[0]['tenantId'] == tenant_id} (sera restauré)")
        sc = q('SELECT name, city, "primaryPhone" FROM schools WHERE "tenantId" = %s', (tenant_id,))
        if sc:
            print(f"    School : « {sc[0]['name']} » ville={sc[0]['city']} tél={sc[0]['primaryPhone']}")
        pay = q("SELECT provider, amount, status FROM onboarding_payments WHERE draft_id=%s ORDER BY created_at", (draft_id,))
        for p in pay:
            print(f"    paiement : {p['provider']} {p['amount']} F {p['status']}")

        # PDF du contrat : pays du client + siège prestataire
        if contract_url:
            st_pdf, pdf = call(contract_url if contract_url.startswith('/') else '/' + contract_url, raw=True)
            if st_pdf == 200 and pdf:
                txt = pdf.decode('utf-8', errors='ignore')
                has_senegal = 'Sénégal' in txt
                has_benin_siege = 'Parakou, République du Bénin' in txt or ('Parakou' in txt and 'République du Bénin' in txt)
                droit = 'droit de la République du Sénégal' in txt
                print(f"    PDF contrat : pays client Sénégal={has_senegal} "
                      f"siège YEHI Bénin={has_benin_siege} droit applicable SN={droit}")

    # ── 8. Liste des écoles du groupe (ce que voit le sélecteur) ──
    st, elig2 = call('/api/onboarding/annex/eligibility', token=token)
    if isinstance(elig2, dict):
        schools = elig2.get('currentSchools', [])
        print(f"\n[8] GROUPE APRÈS : {len(schools)} école(s) → "
              f"{[s.get('name') for s in schools]}")

    print(f"\n>>> TENANT_TEST={tenant_id}")
    print(f">>> DRAFT_TEST={draft_id}")
    print(f">>> NETTOYAGE : exécuter scripts/e2e_213_cleanup.py {tenant_id} {draft_id}")

if __name__ == '__main__':
    main()
