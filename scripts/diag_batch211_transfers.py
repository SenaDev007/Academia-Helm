# -*- coding: utf-8 -*-
"""
Diagnostic batch 211 — transferts inter-écoles (point 4).
Teste en direct les endpoints sortants/entrants avec les comptes de recette
des deux écoles (Academia Helm = origine, CSPEB = destination).
"""
import json, urllib.request, urllib.error

API = 'https://api.academiahelm.com'
UA = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

def call(path, method='GET', body=None, token=None, tenant_id=None):
    data = json.dumps(body).encode() if body is not None else None
    headers = {'Content-Type': 'application/json', 'Accept': 'application/json', 'User-Agent': UA}
    if token:
        headers['Authorization'] = f'Bearer {token}'
    if tenant_id:
        headers['x-tenant-id'] = tenant_id
    req = urllib.request.Request(API + path, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=40) as r:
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
        return -1, str(e)[:200]

def login(email, password):
    st, r = call('/api/auth/login', 'POST', {'email': email, 'password': password})
    if st != 200 or not isinstance(r, dict):
        return None, (st, r)
    token = r.get('accessToken') or r.get('token') or r.get('access_token')
    user = r.get('user') or {}
    tid = user.get('tenantId') or r.get('tenantId')
    return {'token': token, 'tenantId': tid, 'resp': r}, (st, None)

PWD = 'Recette!123-Prod'

print('=== 1. Login origine (Academia Helm) ===')
origin, err = login('recette.promoteur@academia-helm.test', PWD)
if not origin:
    print('  ÉCHEC login:', err)
else:
    print(f"  OK — tenantId={origin['tenantId']}")

print('\n=== 2. Login destination (CSPEB) ===')
dest, err = login('recette.promoteur@cspeb.test', PWD)
if not dest:
    print('  ÉCHEC login:', err)
else:
    print(f"  OK — tenantId={dest['tenantId']}")

if origin:
    print('\n=== 3. GET /students/transfers/outgoing (origine = Academia Helm) ===')
    st, r = call('/api/students/transfers/outgoing', token=origin['token'], tenant_id=origin['tenantId'])
    print(f'  HTTP {st}')
    if isinstance(r, list):
        print(f'  → {len(r)} transfert(s) sortant(s)')
        for t in r[:5]:
            s = t.get('student') or {}
            print(f"    · {s.get('firstName')} {s.get('lastName')} → {((t.get('targetSchool') or {}).get('name'))} | {t.get('status')}")
    else:
        print('  → PAS une liste :', json.dumps(r, ensure_ascii=False)[:500])

if dest:
    print('\n=== 4. GET /students/transfers/incoming (destination = CSPEB) ===')
    st, r = call('/api/students/transfers/incoming', token=dest['token'], tenant_id=dest['tenantId'])
    print(f'  HTTP {st}')
    if isinstance(r, list):
        print(f'  → {len(r)} transfert(s) entrant(s)')
        for t in r[:5]:
            s = t.get('student') or {}
            print(f"    · {s.get('firstName')} {s.get('lastName')} ← {((t.get('sourceSchool') or {}).get('name'))} | {t.get('status')}")
    else:
        print('  → PAS une liste :', json.dumps(r, ensure_ascii=False)[:500])

# 5. Le dossier du transfert (compileFullDossier) — test rapide
if dest:
    print('\n=== 5. GET dossier du transfert Abel HELM (destination, MASKED) ===')
    st, r = call('/api/students/transfers/92ffb3b3-d314-479e-8be7-584eb78deb17/dossier?level=MASKED',
                 token=dest['token'], tenant_id=dest['tenantId'])
    print(f'  HTTP {st} →', json.dumps(r, ensure_ascii=False)[:300] if isinstance(r, dict) else str(r)[:300])
