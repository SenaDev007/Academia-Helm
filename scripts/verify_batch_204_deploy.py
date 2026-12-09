# -*- coding: utf-8 -*-
"""
Vérification post-déploiement batch 204 (lecture seule) :
  1. Distribution des types de tenants (attendu : SCHOOL x7 / TEACHER x2 / PATRONAT x2,
     zéro variante historique mixte/MATERNELLE/PRIMAIRE/SECONDAIRE)
  2. Plus aucun email accentué chez le tenant Mon Avenir Plus (staff + teachers)
  3. Effectif RH MAP secondaire 2026-2027 : 23 professeurs actifs
"""
import sys
sys.path.insert(0, '/home/z/my-project/scripts')
from _dsn_env import DB_URL
import psycopg2, psycopg2.extras

conn = psycopg2.connect(DB_URL)
cur = conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor)

print("=== 1. Distribution des types de tenants ===")
cur.execute("SELECT type, COUNT(*) AS n FROM tenants GROUP BY type ORDER BY type")
for r in cur.fetchall():
    print(f"  {r['type']}: {r['n']}")

cur.execute(
    "SELECT id, name, type FROM tenants WHERE type = ANY(%s)",
    (['mixte', 'MIXTE', 'MATERNELLE', 'PRIMAIRE', 'SECONDAIRE'],),
)
leftover = cur.fetchall()
print(f"  Variantes historiques restantes : {len(leftover)} {'(OK)' if not leftover else '(ERREUR !)'}")

MAP_TENANT = 'e0aaa032-bf95-494a-8dfb-7ea62d9fcdeb'

print("\n=== 2. Emails accentués (tenant Mon Avenir Plus) ===")
cur.execute(
    """
    SELECT 'staff' AS src, email FROM staff
    WHERE "tenantId" = %s
      AND email ~ '[àâäéèêëîïôöùûüçñ]'
    UNION ALL
    SELECT 'teacher', email FROM teachers
    WHERE "tenantId" = %s
      AND email ~ '[àâäéèêëîïôöùûüçñ]'
    """,
    (MAP_TENANT, MAP_TENANT),
)
accented = cur.fetchall()
print(f"  Emails accentués restants : {len(accented)} {'(OK)' if not accented else '(ERREUR !)'}")
for r in accented:
    print(f"    {r['src']}: {r['email']}")

print("\n=== 3. Effectif RH MAP secondaire 2026-2027 ===")
cur.execute(
    """
    SELECT COUNT(*) AS n
    FROM staff s
    WHERE s."tenantId" = %s
      AND s.status = 'ACTIVE'
      AND s.position = 'Professeur'
      AND s."tenantMatricule" LIKE 'CSPMON-P-26-%%'
    """,
    (MAP_TENANT,),
)
r = cur.fetchone()
print(f"  Professeurs MAP actifs (contrat CDI actif) : {r['n']} (attendu 23)")

conn.close()
print("\nVérification terminée — aucune écriture effectuée.")
