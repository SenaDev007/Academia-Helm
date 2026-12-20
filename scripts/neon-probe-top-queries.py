#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
neon-probe-top-queries.py — Sond GÉNÉRIQUE des réveils de la base AcademiaHelm.

Contrairement à neon-verify-sleep.py (qui ne traque que 3 pollers historiques),
ce sond liste les N requêtes dont le compteur d'appels a le plus progressé
pendant la fenêtre de surveillance — il attrape N'IMPORTE QUELLE boucle,
cron ou worker ajouté par une implémentation future (ex. worker WhatsApp 2 s
découvert le 20/12/2026, cf. docs/NEON-COST-AUDIT.md §7).

Usage :
    export NEON_PWD='...'        # mot de passe neondb_owner (JAMAIS committé)
    python3 scripts/neon-probe-top-queries.py [duree_minutes] [top_n]

Verdict AUTOMATIQUE :
    OK   -> aucune requête ne progresse plus vite que 1 appel / 15 min :
            le compute Neon peut se suspendre (autosuspend 5 min).
    FAIL -> au moins une requête récurrente < 15 min : la base ne dort pas.

Dépendance : pip install psycopg2-binary
"""
import os
import sys
import time

try:
    import psycopg2
except ImportError:
    sys.exit("psycopg2 manquant : pip install psycopg2-binary")

HOST = os.environ.get("NEON_HOST", "ep-winter-firefly-b9dujjz5-pooler.c-7.eu-central-1.aws.neon.tech")
DB = os.environ.get("NEON_DB", "academia helm")
USER = os.environ.get("NEON_USER", "neondb_owner")
PWD = os.environ.get("NEON_PWD") or input("Mot de passe Neon (neondb_owner) : ")

DURATION_S = int(float(sys.argv[1]) * 60) if len(sys.argv) > 1 else 300
TOP_N = int(sys.argv[2]) if len(sys.argv) > 2 else 12
FREQ_S = 2

# Seuil du verdict : une requête est « réveillante » si elle progresse plus
# vite que 1 appel / 15 min (l'autosuspend Neon est à 5 min — à ce rythme la
# base ne dort jamais plus de 10 min d'affilée).
FAIL_CALLS_PER_MIN = 1 / 15


def snap(cur):
    """Snapshot {queryid: (calls, query_preview)}."""
    cur.execute(
        "SELECT queryid, calls, left(regexp_replace(query, E'[\\n\\r\\t ]+', ' ', 'gi'), 90) "
        "FROM pg_stat_statements WHERE calls > 0"
    )
    return {r[0]: (r[1], r[2]) for r in cur.fetchall()}


def main():
    conn = psycopg2.connect(host=HOST, dbname=DB, user=USER, password=PWD,
                            sslmode="require", connect_timeout=15,
                            application_name="neon-probe-top-queries")
    conn.autocommit = True
    cur = conn.cursor()
    print(f"[probe] surveillance {DURATION_S}s (echantillon {FREQ_S}s) — {time.strftime('%H:%M:%S')}")
    print("[probe] Ctrl+C pour arreter plus tot\n")

    base = snap(cur)
    t0 = time.time()
    deltas = {}  # queryid -> (delta_calls, preview, first_seen_ts, last_seen_ts)

    while time.time() - t0 < DURATION_S:
        time.sleep(FREQ_S)
        try:
            now = snap(cur)
        except Exception as e:
            print(f"[probe] err: {e}")
            time.sleep(3)
            continue
        ts = time.time()
        for qid, (calls, preview) in now.items():
            prev_calls = base.get(qid, (0, ""))[0]
            d = calls - prev_calls
            if d > 0:
                if qid in deltas:
                    deltas[qid][0] += d
                    deltas[qid][3] = ts
                else:
                    deltas[qid] = [d, preview, ts, ts]

    window_m = (time.time() - t0) / 60
    print(f"\n===== TOP {TOP_N} des requêtes ayant progressé ({window_m:.0f} min) =====")
    ranked = sorted(deltas.values(), key=lambda x: -x[0])[:TOP_N]
    failure = False
    for d, preview, first, last in ranked:
        rate = d / window_m
        flag = ""
        if rate > FAIL_CALLS_PER_MIN:
            flag = "  << RÉVEILLANT (cadence < 15 min)"
            failure = True
        print(f"  +{d:>6} appels (~{rate:.1f}/min)  {preview}{flag}")

    print("\n===== VERDICT =====")
    if not ranked:
        print("  AUCUNE requête applicative vue pendant la fenêtre — trafic de fond nul.")
        print("  OK : le compute Neon doit être « Suspended » (console Neon) <= 5 min après la dernière requête.")
    elif failure:
        print("  FAIL : au moins une requête récurrente < 15 min — la base NE DORT PAS.")
        print("  Cf. docs/NEON-COST-AUDIT.md §7 (worker WhatsApp, crons horaires, healthchecks).")
    else:
        print("  OK : aucune requête récurrente < 15 min — le sommeil est possible.")
        print("  Confirmer dans la console Neon : compute « Suspended » entre les rafales.")


if __name__ == "__main__":
    main()
