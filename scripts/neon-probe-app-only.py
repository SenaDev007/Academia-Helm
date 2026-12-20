#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Sond ciblé : requêtes APPLICATIVES uniquement (Prisma / tables public.*) sur N minutes."""
import os, sys, time
try:
    import psycopg2
except ImportError:
    sys.exit("psycopg2 manquant")

HOST = os.environ.get("NEON_HOST", "ep-winter-firefly-b9dujjz5-pooler.c-7.eu-central-1.aws.neon.tech")
DB = os.environ.get("NEON_DB", "academia helm")
USER = os.environ.get("NEON_USER", "neondb_owner")
PWD = os.environ.get("NEON_PWD") or input("Mot de passe : ")

DURATION_S = int(float(sys.argv[1]) * 60) if len(sys.argv) > 1 else 180

def app_snap(cur):
    # Requêtes touchant les tables applicatives (Prisma préfixe "public". ) —
    # exclut moniteurs internes Neon (pg_catalog, neon.*) et probes (application_name).
    cur.execute("""
        SELECT queryid, calls, left(regexp_replace(query, E'[\\n\\r\\t ]+', ' ', 'gi'), 80)
        FROM pg_stat_statements
        WHERE calls > 0 AND query LIKE '%"public".%'
          AND query NOT LIKE '%pg_stat_statements%'
    """)
    return {r[0]: (r[1], r[2]) for r in cur.fetchall()}

conn = psycopg2.connect(host=HOST, dbname=DB, user=USER, password=PWD,
                        sslmode="require", connect_timeout=15,
                        application_name="neon-probe-app-only")
conn.autocommit = True
cur = conn.cursor()
print(f"[app-probe] surveillance {DURATION_S}s — {time.strftime('%H:%M:%S')}")
base = app_snap(cur)
t0 = time.time()
deltas = {}
while time.time() - t0 < DURATION_S:
    time.sleep(2)
    try:
        now = app_snap(cur)
    except Exception as e:
        print(f"[app-probe] err: {e}"); time.sleep(3); continue
    ts = time.time()
    for qid, (calls, preview) in now.items():
        d = calls - base.get(qid, (0, ""))[0]
        if d > 0:
            if qid in deltas: deltas[qid][0] += d; deltas[qid][3] = ts
            else: deltas[qid] = [d, preview, ts, ts]

window_m = (time.time() - t0) / 60
print(f"\n===== REQUÊTES APPLICATIVES progressées sur {window_m:.0f} min =====")
ranked = sorted(deltas.values(), key=lambda x: -x[0])[:15]
for d, preview, first, last in ranked:
    print(f"  +{d:>6} (~{d/window_m:.1f}/min)  {preview}")
if not ranked:
    print("  AUCUNE requête applicative — trafic utilisateur nul, l'application dort.")
print("\n[app-probe] NB : les moniteurs internes Neon (neon.*, pg_*) sont exclus —")
print("ils tournent DANS le compute et ne réarment pas l'autosuspend 5 min.")
