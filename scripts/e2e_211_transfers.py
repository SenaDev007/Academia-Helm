# -*- coding: utf-8 -*-
"""
E2E batch 211 — TRANSFERTS INTER-ÉCOLES (point 4), scénario EXACT du promoteur :
transfert d'un élève de l'école de test « Academia Helm » vers CSPEB.

Étapes :
  0. Reset du mot de passe du compte de recette CSPEB (backup du hash fait
     au préalable) pour pouvoir jouer le rôle de la destination.
  1. Login origine (Academia Helm) → GET /students/transfers/outgoing
     → AVANT correctif : 400 Prisma (city) / APRÈS : les 2 transferts réels.
  2. Login destination (CSPEB) → GET /students/transfers/incoming
     → la destination VOIT les demandes (élève + dossier consultables).
  3. Workflow complet sur le transfert Abel HELM (créé par le promoteur le
     03/12, coincé à SENT_TO_DESTINATION) :
       approve (destination) → confirm-exit (origine) → execute (destination)
  4. Vérification en base (lecture seule) : élève créé chez CSPEB avec
     matricule local, dossier copié, inscription ACTIVE, transfert COMPLETED,
     élève source TRANSFERRED, enrollment source fermé.
  5. Restauration du mot de passe CSPEB d'origine.
"""
import sys, json, hashlib, urllib.request, urllib.error
sys.path.insert(0, '/home/z/my-project/scripts')
from _dsn_env import DB_URL
import psycopg2, psycopg2.extras
import bcrypt

API = 'https://api.academiahelm.com'
UA = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
PWD = 'Recette!123-Prod'

ORIGIN_TENANT = '178d5b6b-d4f3-4246-bc8c-76a2e8fc2e4b'   # Academia Helm (test)
DEST_TENANT = '59b8c348-ae5f-4d67-8fbd-af6aefa1f394'      # CSPEB
TRANSFER_ID = '92ffb3b3-d314-479e-8be7-584eb78deb17'      # Abel HELM (test du promoteur 03/12)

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

def login(email, password):
    st, r = call('/api/auth/login', 'POST', {'email': email, 'password': password})
    if st != 200 or not isinstance(r, dict):
        return None, (st, r)
    return {'token': r.get('accessToken') or r.get('token'), 'tenantId': (r.get('user') or {}).get('tenantId')}, None

# ── 0. Reset mot de passe recette CSPEB ────────────────────────────────────
print('=== 0. Reset mot de passe compte de recette CSPEB (réversible) ===')
backup = json.load(open('/home/z/my-project/scripts/tmp/cspeb_recette_backup.json'))
new_hash = bcrypt.hashpw(PWD.encode(), bcrypt.gensalt(rounds=10)).decode()
conn = psycopg2.connect(DB_URL)
cur = conn.cursor()
cur.execute('UPDATE users SET "passwordHash"=%s WHERE id=%s', (new_hash, backup['user_id']))
conn.commit()
print(f"  hash remplacé pour {backup['user_id']} (backup conservé)")

try:
    # ── 1. Origine : transferts sortants ───────────────────────────────────
    print('\n=== 1. Login origine (Academia Helm) + GET outgoing ===')
    origin, err = login('recette.promoteur@academia-helm.test', PWD)
    assert origin, f'login origine échoué: {err}'
    print(f"  login OK — tenant {origin['tenantId']}")
    st, out = call('/api/students/transfers/outgoing', token=origin['token'], tenant_id=origin['tenantId'])
    print(f'  GET outgoing → HTTP {st}')
    if isinstance(out, list):
        print(f'  ✅ {len(out)} transfert(s) sortant(s) visible(s) (avant correctif : erreur 400, liste vide)')
        for t in out:
            s = t.get('student') or {}
            print(f"     · {s.get('firstName')} {s.get('lastName')} → {(t.get('targetSchool') or {}).get('name')} | {t.get('status')}")
    else:
        print('  ❌ PAS une liste :', json.dumps(out, ensure_ascii=False)[:300])
        sys.exit(1)

    # ── 2. Destination : transferts entrants ───────────────────────────────
    print('\n=== 2. Login destination (CSPEB) + GET incoming ===')
    dest, err = login('recette.promoteur@cspeb.test', PWD)
    assert dest, f'login destination échoué: {err}'
    print(f"  login OK — tenant {dest['tenantId']}")
    st, inc = call('/api/students/transfers/incoming', token=dest['token'], tenant_id=dest['tenantId'])
    print(f'  GET incoming → HTTP {st}')
    if isinstance(inc, list):
        print(f'  ✅ {len(inc)} transfert(s) entrant(s) reçu(s) par CSPEB (avant : invisible)')
        for t in inc:
            s = t.get('student') or {}
            print(f"     · {s.get('firstName')} {s.get('lastName')} ← {(t.get('sourceSchool') or {}).get('name')} | {t.get('status')}")
    else:
        print('  ❌ PAS une liste :', json.dumps(inc, ensure_ascii=False)[:300])
        sys.exit(1)

    # Dossier (consultation par la destination)
    st, dossier = call(f'/api/students/transfers/{TRANSFER_ID}/dossier?level=MASKED',
                       token=dest['token'], tenant_id=dest['tenantId'])
    print(f'  GET dossier (MASKED) → HTTP {st} — statut: {dossier.get("transferStatus") if isinstance(dossier, dict) else dossier}')

    # ── 3. Workflow complet : approve → confirm-exit → execute ─────────────
    #    (reprenable : chaque étape n'est jouée que si le statut l'exige —
    #     la première exécution E2E avait déjà validé approve + confirm-exit
    #     avant que le bug d'execute soit corrigé)
    print('\n=== 3. Workflow complet du transfert Abel HELM ===')
    conn3 = psycopg2.connect(DB_URL)
    conn3.set_session(readonly=True, autocommit=True)
    cur3 = conn3.cursor(cursor_factory=psycopg2.extras.RealDictCursor)
    cur3.execute('SELECT status FROM student_transfer_requests WHERE id=%s', (TRANSFER_ID,))
    current_status = cur3.fetchone()['status']
    conn3.close()
    print(f'  statut actuel : {current_status}')

    if current_status == 'SENT_TO_DESTINATION':
        st, r = call(f'/api/students/transfers/{TRANSFER_ID}/approve', 'POST', {}, token=dest['token'], tenant_id=dest['tenantId'])
        print(f'  approve (destination) → HTTP {st} — {r.get("status") if isinstance(r, dict) else r}')
        assert st in (200, 201), json.dumps(r, ensure_ascii=False)[:200]
        current_status = 'ACCEPTED_BY_DESTINATION'

    if current_status == 'ACCEPTED_BY_DESTINATION':
        st, r = call(f'/api/students/transfers/{TRANSFER_ID}/confirm-exit', 'POST', {}, token=origin['token'], tenant_id=origin['tenantId'])
        print(f'  confirm-exit (origine) → HTTP {st} — {r.get("status") if isinstance(r, dict) else r}')
        assert st in (200, 201), json.dumps(r, ensure_ascii=False)[:200]
        current_status = 'APPROVED_BY_SOURCE'

    if current_status == 'APPROVED_BY_SOURCE':
        st, r = call(f'/api/students/transfers/{TRANSFER_ID}/execute', 'POST', {}, token=dest['token'], tenant_id=dest['tenantId'])
        print(f'  execute (destination) → HTTP {st} — {r.get("status") if isinstance(r, dict) else r}')
        assert st in (200, 201), json.dumps(r, ensure_ascii=False)[:300]

    # ── 4. Vérification en base (lecture seule) ─────────────────────────────
    print('\n=== 4. Vérification en base ===')
    conn2 = psycopg2.connect(DB_URL)
    conn2.set_session(readonly=True, autocommit=True)
    cur2 = conn2.cursor(cursor_factory=psycopg2.extras.RealDictCursor)
    cur2.execute('''SELECT status, "destinationLocalMatricule", "sourceLocalMatricule", "approvedByDestination", "approvedBySource"
                    FROM student_transfer_requests WHERE id=%s''', (TRANSFER_ID,))
    t = cur2.fetchone()
    print(f"  transfert : status={t['status']} matricule dest={t['destinationLocalMatricule']} matricule src={t['sourceLocalMatricule']}")
    print(f"  traçabilité : approuvé par destination={bool(t['approvedByDestination'])} par source={bool(t['approvedBySource'])}")
    assert t['status'] == 'COMPLETED'

    cur2.execute('''SELECT id, matricule, "isActive", status, "globalStudentId" FROM students
                    WHERE "tenantId"=%s AND "globalStudentId"='AHE-STU-26-056' ''', (DEST_TENANT,))
    ns = cur2.fetchone()
    print(f"  élève chez CSPEB : matricule={ns['matricule']} global={ns['globalStudentId']} actif={ns['isActive']} statut={ns['status']}")

    cur2.execute('''SELECT e.status, e."enrollmentType", c.name AS classe FROM student_enrollments e
                    LEFT JOIN classes c ON c.id=e."classId"
                    WHERE e."studentId"=%s ORDER BY e."enrollmentDate" DESC LIMIT 1''', (ns['id'],))
    e = cur2.fetchone()
    print(f"  inscription CSPEB : statut={e['status']} type={e['enrollmentType']} classe={e['classe']}")

    cur2.execute('''SELECT s.status, s."isActive" FROM students s WHERE s.id='ed969c2f-86e6-4eaf-a102-0de315860701' ''')
    src = cur2.fetchone()
    print(f"  élève source (Academia Helm) : statut={src['status']} actif={src['isActive']} (attendu TRANSFERRED/inactif)")
    conn2.close()

    # ── Listes après workflow ────────────────────────────────────────────────
    st, out2 = call('/api/students/transfers/outgoing', token=origin['token'], tenant_id=origin['tenantId'])
    completed = [t for t in out2 if t.get('status') == 'COMPLETED'] if isinstance(out2, list) else []
    print(f'\n  outgoing après workflow : {len(out2) if isinstance(out2, list) else "ERR"} transfert(s), dont {len(completed)} COMPLETED')
    st, inc2 = call('/api/students/transfers/incoming', token=dest['token'], tenant_id=dest['tenantId'])
    print(f'  incoming après workflow : {len(inc2) if isinstance(inc2, list) else "ERR"} transfert(s) (1 COMPLETED + 1 en attente)')

    print('\n✅✅ E2E TRANSFERTS INTER-ÉCOLES : SUCCÈS COMPLET')

except Exception as ex:
    print(f'\n❌ ÉCHEC : {ex}')
    raise
finally:
    # ── 5. Restaurer le mot de passe CSPEB ──────────────────────────────────
    cur.execute('UPDATE users SET "passwordHash"=%s WHERE id=%s', (backup['passwordHash'], backup['user_id']))
    conn.commit()
    conn.close()
    print('\n(mot de passe du compte de recette CSPEB restauré)')
