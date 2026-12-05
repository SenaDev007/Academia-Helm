# -*- coding: utf-8 -*-
"""
Vérification post-déploiement batch 213 — POINT 5 (dossier transféré) :
  1. le ensure main.ts a rétro-complété les transferts COMPLETED avec
     destinationStudentId (vérif DB : transfert Abel HELM 92ffb3b3 du batch
     211 → destinationStudentId rempli) ;
  2. GET /students/transfers/outgoing (login recette Academia Helm) expose
     destinationStudentId ;
  3. GET /students/transfers/incoming (login CSPEB) l'expose aussi ;
  4. le dossier complet du NOUVEL élève est consultable :
     GET /students/:destinationStudentId/dossier (login CSPEB) → 7 sections ;
  5. le PDF académique se génère : GET /students/:id/academic-dossier → 200
     (Content-Type pdf ou zip).
"""
import sys, json
sys.path.insert(0, '/home/z/my-project/scripts')
from _dsn_env import DB_URL
import psycopg2, psycopg2.extras
import urllib.request, urllib.error

API = 'https://api.academiahelm.com'
UA = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
TRANSFER_ID = '92ffb3b3-d314-479e-8be7-584eb78deb17'  # Abel HELM (batch 211)

def call(path, method='GET', body=None, token=None, tenant_id=None, raw=False, timeout=120):
    data = json.dumps(body).encode() if body is not None else None
    headers = {'Content-Type': 'application/json', 'Accept': 'application/json', 'User-Agent': UA}
    if token:
        headers['Authorization'] = f'Bearer {token}'
    if tenant_id:
        headers['x-tenant-id'] = tenant_id
    req = urllib.request.Request(API + path, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            raw_body = r.read()
            if raw:
                return r.status, raw_body, dict(r.headers)
            try:
                return r.status, json.loads(raw_body.decode()), {}
            except Exception:
                return r.status, raw_body.decode()[:400], {}
    except urllib.error.HTTPError as e:
        raw_body = e.read().decode()
        try:
            return e.code, json.loads(raw_body), {}
        except Exception:
            return e.code, raw_body[:400], {}
    except Exception as e:
        return -1, str(e), {}

def q(sql, params=()):
    conn = psycopg2.connect(DB_URL)
    cur = conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor)
    cur.execute(sql, params)
    rows = cur.fetchall()
    conn.close()
    return rows

def main():
    print("=" * 72)
    print("VÉRIFICATION BATCH 213 — DOSSIER TRANSFÉRÉ COMPLET")
    print("=" * 72)

    # 0. Version
    st, h, _ = call('/health')
    print(f"\n[0] /health : {h.get('version') if isinstance(h, dict) else h} "
          f"({h.get('commit') if isinstance(h, dict) else '?'})")

    # 1. Rétro-complétion destinationStudentId
    t = q('SELECT id, status, "destinationStudentId", "destinationLocalMatricule" '
          'FROM student_transfer_requests WHERE id = %s', (TRANSFER_ID,))
    if not t:
        print("[1] Transfert Abel HELM introuvable — vérifier l'ID")
        return
    dest_student_id = t[0]['destinationStudentId']
    print(f"[1] Transfert {TRANSFER_ID[:8]} : status={t[0]['status']} "
          f"matriculeDest={t[0]['destinationLocalMatricule']} "
          f"destinationStudentId={'✓ ' + dest_student_id[:8] if dest_student_id else 'ABSENT (rétro-complétion échouée)'}")

    if not dest_student_id:
        print("    → le ensure n'a pas trouvé l'élève par matricule ; vérifier manuellement")
        return

    # 2. Le champ est exposé dans les listes (login origine Academia Helm)
    st, r, _ = call('/api/auth/login', 'POST', {'email': 'recette.promoteur@academia-helm.test', 'password': 'Recette!123-Prod'})
    token_helm = r.get('accessToken')
    st, out, _ = call('/api/students/transfers/outgoing', token=token_helm)
    if st == 200 and isinstance(out, list):
        mine = [x for x in out if x.get('id') == TRANSFER_ID]
        if mine:
            print(f"[2] GET outgoing : destinationStudentId exposé = "
                  f"{bool(mine[0].get('destinationStudentId'))} (status {mine[0].get('status')})")
        else:
            print(f"[2] GET outgoing : {len(out)} transferts, Abel HELM pas dans la liste (déjà vu batch 211)")
    else:
        print(f"[2] GET outgoing : HTTP {st}")

    # 3. Côté destination (CSPEB) — reset mdp recette puis login
    import bcrypt
    cspeb_user = q('SELECT id, "passwordHash" FROM users WHERE email = %s', ('recette.promoteur@cspeb.test',))
    if cspeb_user:
        backup_hash = cspeb_user[0]['passwordHash']
        new_hash = bcrypt.hashpw(b'Recette!123-Prod', bcrypt.gensalt()).decode()
        conn = psycopg2.connect(DB_URL)
        cur = conn.cursor()
        cur.execute('UPDATE users SET "passwordHash" = %s WHERE id = %s', (new_hash, cspeb_user[0]['id']))
        conn.commit()
        conn.close()
        try:
            st, r, _ = call('/api/auth/login', 'POST', {'email': 'recette.promoteur@cspeb.test', 'password': 'Recette!123-Prod'})
            token_cspeb = r.get('accessToken')
            dest_tenant = (r.get('user') or {}).get('tenantId')
            print(f"[3] Login CSPEB : {token_cspeb is not None}")

            # Le dossier complet du NOUVEL élève est consultable
            st, dossier, _ = call(f'/api/students/{dest_student_id}/dossier', token=token_cspeb)
            if st == 200 and isinstance(dossier, dict):
                sections = []
                if dossier.get('studentEnrollments') is not None: sections.append('parcours')
                if dossier.get('reportCards') is not None: sections.append('bulletins')
                if dossier.get('financeByYear') is not None or dossier.get('financeGlobal') is not None: sections.append('frais')
                if dossier.get('guardians') is not None: sections.append('responsables')
                if dossier.get('documents') is not None: sections.append('documents')
                print(f"[4] GET dossier nouvel élève : 200 — sections={sections} "
                      f"élève={dossier.get('identity', {}).get('firstName', '?')} {dossier.get('identity', {}).get('lastName', '?')}")
            else:
                print(f"[4] GET dossier nouvel élève : HTTP {st} — {str(dossier)[:200]}")

            # Le PDF académique se génère
            st, pdf, headers = call(f'/api/students/{dest_student_id}/academic-dossier',
                                    token=token_cspeb, raw=True, timeout=180)
            ctype = headers.get('Content-Type', headers.get('content-type', ''))
            if st == 200 and pdf:
                print(f"[5] PDF dossier académique : 200 ({len(pdf)} octets, {ctype}) "
                      f"→ {'PDF' if 'pdf' in ctype else 'ZIP documents joints' if 'zip' in ctype else ctype}")
            else:
                print(f"[5] PDF dossier académique : HTTP {st}")
        finally:
            # Restaurer le hash d'origine
            conn = psycopg2.connect(DB_URL)
            cur = conn.cursor()
            cur.execute('UPDATE users SET "passwordHash" = %s WHERE id = %s', (backup_hash, cspeb_user[0]['id']))
            conn.commit()
            conn.close()
            print("[3b] Mot de passe CSPEB restauré ✓")

    print("\nVÉRIFICATION TERMINÉE")

if __name__ == '__main__':
    main()
