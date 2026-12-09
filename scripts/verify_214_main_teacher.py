# -*- coding: utf-8 -*-
"""
E2E lot 214 — professeur principal (affectation par classe, secondaire).
Vérifie sur la PRODUCTION (api.academiahelm.com, build 1.0.77) :
  1. PUT  /api/pedagogy/academic-structure/classes/:id  { mainTeacherId } → 200
     (le verbe utilisé par le front après correctif) ;
  2. PATCH /api/pedagogy/academic-structure/classes/:id → 200
     (la nouvelle route @Patch exposée pour complétude) ;
  3. persistance réelle en base + retour de la relation mainTeacher ;
  4. restauration de la valeur d'origine de mainTeacherId ;
  5. mot de passe du compte de recette CSPEB restauré (backup).
Compte utilisé : recette CSPEB (souscription ACTIVE), inscription non destructrice.
"""
import sys, json, time, bcrypt, psycopg2, psycopg2.extras
import urllib.request, urllib.error

sys.path.insert(0, '/home/z/my-project/scripts')
from _dsn_env import DB_URL

API = 'https://api.academiahelm.com'
UA = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
EMAIL = 'recette.promoteur@cspeb.test'
PWD = 'Recette!123-Prod'
BACKUP = '/home/z/my-project/scripts/tmp/cspeb_recette_backup.json'
SECONDARY_RE = ('6', '5', '4', '3', '2', '1', 'tle', 'terminale', 'seconde', 'seconddaire', 'secondaire', 'college', 'collège', 'lycee', 'lycée')


def call(path, method='GET', body=None, token=None, timeout=120, raw=False):
    data = json.dumps(body).encode() if body is not None else None
    headers = {'Content-Type': 'application/json', 'Accept': 'application/json', 'User-Agent': UA}
    if token:
        headers['Authorization'] = f'Bearer {token}'
    req = urllib.request.Request(API + path, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            raw_body = r.read()
            if raw:
                return r.status, raw_body, dict(r.headers)
            try:
                return r.status, json.loads(raw_body.decode()), {}
            except Exception:
                return r.status, raw_body.decode()[:300], {}
    except urllib.error.HTTPError as e:
        raw_body = e.read().decode()
        try:
            return e.code, json.loads(raw_body), {}
        except Exception:
            return e.code, raw_body[:300], {}
    except Exception as e:
        return -1, str(e), {}


def q(sql, params=()):
    conn = psycopg2.connect(DB_URL)
    cur = conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor)
    cur.execute(sql, params)
    rows = cur.fetchall()
    conn.close()
    return rows


def q_exec(sql, params=()):
    conn = psycopg2.connect(DB_URL)
    cur = conn.cursor()
    cur.execute(sql, params)
    conn.commit()
    conn.close()


def set_cspeb_password():
    """Réinitialise le mdp de recette (motif batch 211/213), en sauvegardant le hash."""
    rows = q('SELECT id, "passwordHash" FROM users WHERE email = %s', (EMAIL,))
    if not rows:
        print('!! Compte recette CSPEB introuvable')
        sys.exit(2)
    new_hash = bcrypt.hashpw(PWD.encode(), bcrypt.gensalt()).decode()
    q_exec('UPDATE users SET "passwordHash" = %s WHERE id = %s', (new_hash, rows[0]['id']))
    return rows[0]['id'], rows[0]['passwordHash']


def restore_password():
    with open(BACKUP) as f:
        b = json.load(f)
    hash_ = b.get('passwordHash') or b.get('hash')
    if hash_:
        q_exec('UPDATE users SET "passwordHash" = %s WHERE email = %s', (hash_, EMAIL))
        return True
    return False


def main():
    print('=' * 72)
    print('E2E LOT 214 — PROFESSEUR PRINCIPAL (PUT + PATCH classes/:id)')
    print('=' * 72)

    # 0. Version déployée
    st, h, _ = call('/health')
    print(f"[0] /health : v{h.get('version')} / {h.get('commit')} (HTTP {st})")
    if h.get('version') not in ('1.0.78', '1.0.77'):
        print('    !! build 1.0.77 pas encore déployé — attendre Railway')
        sys.exit(3)

    # 1. Login CSPEB (mdp recette réinitialisé comme aux lots 211/213)
    uid, orig_hash = set_cspeb_password()
    st, r, _ = call('/api/auth/login', 'POST', {'email': EMAIL, 'password': PWD})
    token = (r or {}).get('accessToken')
    tenant_id = ((r or {}).get('user') or {}).get('tenantId')
    print(f"[1] Login CSPEB : token={'OK' if token else 'ÉCHEC'} tenant={tenant_id} (HTTP {st})")
    if not token:
        restore_password()
        sys.exit(2)

    try:
        # 2. Année courante + classes du tenant (DB) — classe secondaire en priorité
        ay = q('SELECT id, name FROM academic_years WHERE "tenantId" = %s '
               'ORDER BY "startDate" DESC LIMIT 1', (tenant_id,))
        if not ay:
            print('[2] Aucune année académique CSPEB')
            sys.exit(2)
        ay_id = ay[0]['id']
        print(f"[2] Année courante : {ay[0]['name']} ({ay_id[:8]})")

        classes = q(
            'SELECT ac.id, ac.name, ac.code, ac."isActive", ac."mainTeacherId", al.name AS level '
            'FROM pedagogy_academic_classes ac LEFT JOIN pedagogy_academic_levels al ON al.id = ac."levelId" '
            'WHERE ac."tenantId" = %s AND ac."academicYearId" = %s ORDER BY ac.name', (tenant_id, ay_id))
        print(f"    {len(classes)} classe(s) : " + ', '.join(f"{c['name']}({c['level'] or '?'})" for c in classes[:12]))

        def is_secondary(c):
            # Niveau « Secondaire » uniquement (les noms CE1/CE2 contiennent
            # des chiffres — ne jamais s'y fier)
            lv = (c['level'] or '').lower()
            return 'secondaire' in lv or 'college' in lv or 'collège' in lv or 'lycee' in lv or 'lycée' in lv

        target = next((c for c in classes if c['isActive'] and is_secondary(c)), None)
        if target is None:
            target = next((c for c in classes if c['isActive']), None)
        if target is None:
            print('    !! Aucune classe active')
            sys.exit(2)
        secondaire = is_secondary(target)
        print(f"[2] Classe cible : {target['name']} (niveau {target['level'] or '?'}) "
              f"secondaire={secondaire} — mainTeacherId actuel = {target['mainTeacherId']}")

        # 3. Enseignant via l'API (même source que le modal)
        st, profs, _ = call(f'/api/pedagogy/teacher-profiles?academicYearId={ay_id}', token=token)
        teachers = [p for p in (profs or []) if isinstance(p, dict) and p.get('teacherId')]
        print(f"[3] teacher-profiles : HTTP {st}, {len(teachers)} profil(s)")
        if not teachers:
            print('    !! Aucun enseignant disponible')
            sys.exit(2)
        t1 = teachers[0]['teacherId']
        t1_name = f"{teachers[0]['teacher'].get('lastName', '')} {teachers[0]['teacher'].get('firstName', '')}"
        t2 = next((p['teacherId'] for p in teachers if p['teacherId'] != t1), None)
        print(f"    candidat PUT : {t1_name} ({t1[:8]}), candidat PATCH : {(t2 or 'n/a')[:8]}")

        original = target['mainTeacherId']

        # 4. PUT (le verbe du front corrigé)
        st, upd, _ = call(f'/api/pedagogy/academic-structure/classes/{target["id"]}', 'PUT',
                          {'mainTeacherId': t1}, token=token)
        ok_put = st == 200
        mt = (upd or {}).get('mainTeacher') if isinstance(upd, dict) else None
        print(f"[4] PUT mainTeacherId → HTTP {st} | mainTeacher renvoyé = "
              f"{(mt or {}).get('lastName', '?') if mt else 'ABSENT'} | id = {(upd or {}).get('mainTeacherId')}")
        if not ok_put:
            print(f"    body : {str(upd)[:300]}")

        # 5. PATCH (la route @Patch ajoutée côté API)
        st2, upd2, _ = call(f'/api/pedagogy/academic-structure/classes/{target["id"]}', 'PATCH',
                            {'mainTeacherId': t2} if t2 else {'mainTeacherId': t1}, token=token)
        print(f"[5] PATCH mainTeacherId → HTTP {st2} | id = {(upd2 or {}).get('mainTeacherId')}")
        if st2 not in (200,):
            print(f"    body : {str(upd2)[:300]}")

        # 6. Persistance en base
        db = q('SELECT "mainTeacherId" FROM pedagogy_academic_classes WHERE id = %s', (target['id'],))
        print(f"[6] DB après PUT+PATCH : mainTeacherId = {db[0]['mainTeacherId']}")

        # 7. GET classes — le front voit le professeur principal
        st3, lst, _ = call(f'/api/pedagogy/academic-structure/classes?academicYearId={ay_id}', token=token)
        mine = next((c for c in (lst or []) if c.get('id') == target['id']), None) if isinstance(lst, list) else None
        gt = (mine or {}).get('mainTeacher')
        print(f"[7] GET classes : mainTeacher exposé = "
              f"{(gt or {}).get('lastName', '?') + ' ' + (gt or {}).get('firstName', '?') if gt else 'ABSENT'}")

        # 8. Restauration de la valeur d'origine
        st4, _, _ = call(f'/api/pedagogy/academic-structure/classes/{target["id"]}', 'PUT',
                         {'mainTeacherId': original}, token=token)
        db2 = q('SELECT "mainTeacherId" FROM pedagogy_academic_classes WHERE id = %s', (target['id'],))
        print(f"[8] Restauration → HTTP {st4} | mainTeacherId = {db2[0]['mainTeacherId']} "
              f"(attendu {original})")

        verdict = ok_put and st2 == 200 and st4 == 200 and db2[0]['mainTeacherId'] == original
        print('=' * 72)
        print('VERDICT :', 'TOUT OK' if verdict else 'ÉCHECS À ANALYSER')
        print('=' * 72)
    finally:
        # 9. Mot de passe recette restauré (backup batch 211)
        if restore_password():
            print('[9] Mot de passe CSPEB restauré depuis le backup ✓')
        else:
            print('[9] !! Restauration mdp impossible — vérifier le backup')


if __name__ == '__main__':
    main()
