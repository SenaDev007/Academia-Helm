# -*- coding: utf-8 -*-
"""Préparation E2E batch 211 : infos élève Abel HELM + backup hash recette CSPEB."""
import sys, json
sys.path.insert(0, '/home/z/my-project/scripts')
from _dsn_env import DB_URL
import psycopg2, psycopg2.extras

conn = psycopg2.connect(DB_URL)
conn.set_session(readonly=True, autocommit=True)
cur = conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor)

cur.execute('''SELECT s.id, s."firstName", s."lastName", s.matricule, s."globalStudentId", s."isActive", s.status,
str.id AS transfer_id, str.status AS t_status, str."targetSchoolId"
FROM students s LEFT JOIN student_transfer_requests str ON str."studentId"=s.id
WHERE s."firstName"='Abel' AND s."lastName"='HELM' ''')
for r in cur.fetchall():
    print(dict(r))

cur.execute('''SELECT id, email, "passwordHash" FROM users WHERE email='recette.promoteur@cspeb.test' ''')
row = cur.fetchone()
print('\ncspeb recette user id:', row['id'])
json.dump({'user_id': row['id'], 'passwordHash': row['passwordHash']},
          open('/home/z/my-project/scripts/tmp/cspeb_recette_backup.json', 'w'))
print('hash sauvegardé (backup avant reset mot de passe E2E)')

# Utilisateurs de recette Academia Helm (origine)
cur.execute('''SELECT id, email FROM users WHERE "tenantId"='178d5b6b-d4f3-4246-bc8c-76a2e8fc2e4b' AND email LIKE 'recette.promoteur@%' ''')
for r in cur.fetchall():
    print('origine:', dict(r))
conn.close()
