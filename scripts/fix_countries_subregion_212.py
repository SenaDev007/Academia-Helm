# -*- coding: utf-8 -*-
"""
Batch 212 — sous-région : ajoute NIGER à la table countries + complète les
indicatifs téléphoniques (phonePrefix) des 6 autres pays + metadata drapeau.

  BJ Bénin +229 (10)   TG Togo +228 (8)    CI Côte d'Ivoire +225 (10)
  SN Sénégal +221 (9)  ML Mali +223 (8)    NE Niger +227 (8)   BF Burkina +226 (8)

Usage : python3 fix_countries_subregion_212.py [--apply]
"""
import sys, json, datetime
sys.path.insert(0, '/home/z/my-project/scripts')
from _dsn_env import DB_URL
import psycopg2, psycopg2.extras

DRY_RUN = '--apply' not in sys.argv
BACKUP = '/home/z/my-project/download/backup_countries_subregion_212.json'

DATA = [
    # (code, name, phonePrefix, nationalLength, isDefault)
    ('BJ', 'Bénin', '+229', 10, True),
    ('TG', 'Togo', '+228', 8, False),
    ('CI', "Côte d'Ivoire", '+225', 10, False),
    ('SN', 'Sénégal', '+221', 9, False),
    ('ML', 'Mali', '+223', 8, False),
    ('NE', 'Niger', '+227', 8, False),
    ('BF', 'Burkina Faso', '+226', 8, False),
]

conn = psycopg2.connect(DB_URL)
cur = conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor)

# Backup
cur.execute('SELECT * FROM countries ORDER BY code')
rows = [dict(r) for r in cur.fetchall()]
json.dump({'backup_at': str(datetime.datetime.now()), 'rows': rows},
          open(BACKUP, 'w'), default=str, ensure_ascii=False, indent=1)
print(f'backup: {BACKUP} ({len(rows)} lignes)')

print('\n=== État avant ===')
for r in rows:
    print(f"  {r['code']:3s} {r['name']:18s} prefix={r['phonePrefix']}")

print('\n=== Opérations ===' + (' (DRY RUN — passez --apply)' if DRY_RUN else ''))
ops = []
for code, name, prefix, nlen, is_default in DATA:
    cur.execute('SELECT id, name, "phonePrefix" FROM countries WHERE code=%s', (code,))
    existing = cur.fetchone()
    if existing:
        if existing['phonePrefix'] != prefix or existing['name'] != name:
            ops.append(('UPDATE', code, f"prefix {existing['phonePrefix']} → {prefix}, name → {name}"))
            if not DRY_RUN:
                cur.execute(
                    'UPDATE countries SET "phonePrefix"=%s, name=%s, "updatedAt"=now() WHERE code=%s',
                    (prefix, name, code),
                )
        else:
            print(f'  {code}: déjà à jour')
    else:
        ops.append(('INSERT', code, f'{name} {prefix} (national {nlen} chiffres)'))
        if not DRY_RUN:
            cur.execute(
                '''INSERT INTO countries (id, code, name, "code3", "numericCode", "currencyCode",
                    "currencySymbol", "phonePrefix", "flagEmoji", "isDefault", "isActive", metadata, "createdAt", "updatedAt")
                   VALUES (gen_random_uuid()::text, %s, %s, %s, %s, 'XOF', 'F', %s, %s, %s, true,
                   %s::jsonb, now(), now())''',
                (code, name, {'BJ': 'BEN', 'CI': 'CIV', 'TG': 'TGO', 'SN': 'SEN',
                              'ML': 'MLI', 'NE': 'NER', 'BF': 'BFA'}[code],
                 {'BJ': '204', 'CI': '384', 'TG': '768', 'SN': '686',
                  'ML': '466', 'NE': '562', 'BF': '854'}[code],
                 prefix, {'BJ': '🇧🇯', 'CI': '🇨🇮', 'TG': '🇹🇬', 'SN': '🇸🇳',
                          'ML': '🇲🇱', 'NE': '🇳🇪', 'BF': '🇧🇫'}[code],
                 is_default, json.dumps({'nationalPhoneLength': nlen})),
            )

for op in ops:
    print(f'  {op[0]} {op[1]}: {op[2]}')

if DRY_RUN:
    print('\nDRY RUN — aucun changement appliqué. Relancez avec --apply.')
    conn.rollback()
else:
    conn.commit()
    cur.execute('SELECT code, name, "phonePrefix", "isDefault" FROM countries ORDER BY code')
    print('\n=== État après ===')
    for r in cur.fetchall():
        print(f"  {r['code']:3s} {r['name']:18s} prefix={r['phonePrefix']} defaut={r['isDefault']}")
    print('\n✅ sous-région opérationnelle')
conn.close()
