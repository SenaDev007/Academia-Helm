# -*- coding: utf-8 -*-
"""
E2E batch 213 — ÉTAPE 1 : reproduire le bug « école annexe ne se crée pas ».

Flux EXACT de l'UI Paramètres → École et Groupe :
  1. login promoteur recette ;
  2. POST /api/onboarding/annex (création du draft d'annexe) ;
  3. POST /api/onboarding/contract/sign (signature immédiate, mode papier
     signedManually — le même flux que la signature numérique) ;
  4. observation du résultat : succès réel ou erreur « Promoter information
     is incomplete » (hypothèse : draft d'annexe sans promoterPasswordHash
     bloqué par le check ligne 1036 d'activateTenantAfterPayment).

AUCUN nettoyage ici : le draft reste annulable (POST cancel) — voir
e2e_213_annex_full.py pour le flux complet avec nettoyage.
"""
import sys, json
sys.path.insert(0, '/home/z/my-project/scripts')
import urllib.request, urllib.error

API = 'https://api.academiahelm.com'
UA = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
PWD = 'Recette!123-Prod'
PROMOTER_EMAIL = 'recette.promoteur@academia-helm.test'

ANNEX_NAME = 'E2E 213 Annexe Sous-Region'
SUBDOMAIN = 'e2e-213'

def call(path, method='GET', body=None, token=None, tenant_id=None):
    data = json.dumps(body).encode() if body is not None else None
    headers = {'Content-Type': 'application/json', 'Accept': 'application/json', 'User-Agent': UA}
    if token:
        headers['Authorization'] = f'Bearer {token}'
    if tenant_id:
        headers['x-tenant-id'] = tenant_id
    req = urllib.request.Request(API + path, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=120) as r:
            raw = r.read().decode()
            try:
                return r.status, json.loads(raw)
            except Exception:
                return r.status, raw[:500]
    except urllib.error.HTTPError as e:
        raw = e.read().decode()
        try:
            return e.code, json.loads(raw)
        except Exception:
            return e.code, raw[:500]
    except Exception as e:
        return -1, str(e)

def main():
    # 1. Login
    st, r = call('/api/auth/login', 'POST', {'email': PROMOTER_EMAIL, 'password': PWD})
    assert st == 200, f'login HTTP {st}: {r}'
    token = r.get('accessToken') or (r.get('data') or {}).get('accessToken')
    print(f"[1] LOGIN OK (token {'oui' if token else 'NON'})")

    # 2. Création du draft d'annexe (flux exact de l'UI)
    st, r = call('/api/onboarding/annex', 'POST', {
        'annexName': ANNEX_NAME,
        'annexCity': 'Parakou',
        'schoolType': 'PRIMAIRE',
        'phone': '+22997000000',
        'email': PROMOTER_EMAIL,
        'planCode': 'SEED',
        'estimatedStudentCount': 25,
        'bilingual': True,
        'preferredSubdomain': SUBDOMAIN,
    }, token=token)
    print(f"\n[2] POST /onboarding/annex: HTTP {st}")
    if st != 201:
        print(json.dumps(r, ensure_ascii=False, indent=2)[:1200])
        return
    draft_id = r.get('draftId')
    print(f"    draftId={draft_id}")
    print(f"    pricing.initialFee={r.get('pricing', {}).get('initialFee')} "
          f"activationBaseFee={r.get('pricing', {}).get('activationBaseFee')} "
          f"annexRank={r.get('pricing', {}).get('annexRank')}")
    # Pays du draft (hérité actuellement)
    st2, d = call(f'/api/onboarding/draft?draftId={draft_id}')
    print(f"    [GET draft] HTTP {st2} pays={d.get('country') if isinstance(d, dict) else '?'} "
          f"schoolName={d.get('schoolName') if isinstance(d, dict) else '?'}")

    # 3. Signature immédiate (mode papier — same activation path)
    st, r = call('/api/onboarding/contract/sign', 'POST', {
        'draftId': draft_id,
        'signedManually': True,
        'signLater': False,
        'paymentMarked': {
            'subscriptionPaid': True,
            'bilingualPaid': True,
            'receivedBy': PROMOTER_EMAIL,
            'receivedByName': 'Agent E2E 213',
            'paymentDates': ['2026-12-05T08:00:00.000Z'],
        },
        'contractData': {
            'schoolName': ANNEX_NAME,
            'promoterName': 'Recette Promoteur',
            'directorName': 'Recette Promoteur',
            'schoolAddress': 'Parakou',
            'schoolCity': 'Parakou',
            'schoolPhone': '+22997000000',
            'schoolEmail': PROMOTER_EMAIL,
            'studentCount': 25,
            'planCode': 'SEED',
            'planName': 'Helm Essentiel',
            'bilingual': True,
            'subdomain': SUBDOMAIN,
            'schoolsCount': 1,
            'activationFee': 425000,
            'annualFee': 50000,
            'bilingualFee': 100000,
            'totalYearOne': 575000,
            'paymentMethod': 'cash',
            'signedManually': True,
        },
    })
    print(f"\n[3] POST /onboarding/contract/sign: HTTP {st}")
    print(json.dumps(r, ensure_ascii=False, indent=2)[:2000])

    print(f"\n>>> DRAFT_ID={draft_id}")

if __name__ == '__main__':
    main()
