#!/usr/bin/env python3
"""
LOT 225 — Réalignement du teacherId des évaluations (fin du croisement CP A → CP C).

Cause : createBulk stampait « le premier trouvé » d'un ClassSubject PARTAGÉ entre
sections (CP A/B/C) → le titulaire de CP C se retrouvait sur les évaluations de
CP A. Le correctif code (evaluations.service.ts) vaut pour les futures créations ;
ce script réaligne les évaluations EXISTANTES selon les affectations réelles
(teacher_class_assignments), même règle pour TOUTES les écoles (aucune
exception par tenant), toutes années confondues (année de l'évaluation).

Priorité de résolution par évaluation :
  a. affectation section exacte + même matière
  b. affectation section exacte (n'importe quelle matière) — uniquement si la
     classe est MATERNELLE/PRIMAIRE (titulaire de toutes les matières)
  c. affectation itinérante (classId NULL) de la classe officielle + même matière
  d. affectation itinérante de la classe officielle — uniquement MAT/PRIM
  e. sinon teacherId = NULL (la visibilité passe par les affectations classe×matière)

Usage : python3 fix_eval_teacher_stamp_225.py [--apply]
Sans --apply : dry-run (aucune écriture). Backup JSON avant application.
"""
import sys, json, datetime
sys.path.insert(0, '/home/z/my-project/scripts')
from _dsn_env import DB_URL
import psycopg2

APPLY = '--apply' in sys.argv
conn = psycopg2.connect(DB_URL)
cur = conn.cursor()

# ─── 1. Toutes les évaluations avec leur classe/niveau/année ──────────────────
cur.execute("""
SELECT e."id", e."classId", e."subjectId", e."academicYearId", e."teacherId",
       sl.code AS niveau
FROM evaluations e
JOIN classes c ON c."id" = e."classId"
LEFT JOIN school_levels sl ON sl."id" = c."schoolLevelId"
""")
evaluations = cur.fetchall()
print(f"Évaluations à examiner : {len(evaluations)}")

# ─── 2. Index des affectations par (tenant implicite via classId/classSubject) ─
# teacher_class_assignments porte tenantId + academicYearId — on indexe par
# (academicYearId, classSubjectId, classId) pour la résolution rapide.
cur.execute("""
SELECT tca."academicYearId", tca."classSubjectId", tca."classId", tca."teacherId",
       cs."subjectId", cs."academicClassId", ac."id" IS NOT NULL AS has_ac
FROM teacher_class_assignments tca
JOIN class_subjects cs ON cs."id" = tca."classSubjectId"
LEFT JOIN pedagogy_academic_classes ac ON ac."id" = cs."academicClassId"
""")
assignments = cur.fetchall()
print(f"Affectations : {len(assignments)}")

# Index :
#  section_by_year_class_subject : (year, classId, subjectId) → [teacherId]
#  section_by_year_class        : (year, classId) → [teacherId]
#  itin_subject_by_year_ac      : (year, academicClassId, subjectId) → [teacherId]
#  itin_by_year_ac              : (year, academicClassId) → [teacherId]
idx_a, idx_b, idx_c, idx_d = {}, {}, {}, {}
for (yr, csid, cid, tid, subid, acid, _) in assignments:
    if cid:
        idx_a.setdefault((yr, cid, subid), []).append(tid)
        idx_b.setdefault((yr, cid), []).append(tid)
    else:
        if acid:
            idx_c.setdefault((yr, acid, subid), []).append(tid)
            idx_d.setdefault((yr, acid), []).append(tid)

# Classes → officialClassId (pour les itinérants)
cur.execute('SELECT "id", "officialClassId" FROM classes WHERE "officialClassId" IS NOT NULL')
class_to_official = dict(cur.fetchall())

changes = []
for (eid, cid, subid, yr, current_tid, niveau) in evaluations:
    lv = (niveau or '').upper()
    is_mat_prim = ('MATERN' in lv) or ('PRIM' in lv)
    official = class_to_official.get(cid)
    new_tid = None
    # a. section exacte + matière
    cands = idx_a.get((yr, cid, subid)) or []
    if cands:
        new_tid = sorted(cands)[0]  # déterministe (lexicographique)
    # b. section exacte, n'importe quelle matière (titulaire MAT/PRIM)
    if not new_tid and is_mat_prim:
        cands = idx_b.get((yr, cid)) or []
        if cands:
            new_tid = sorted(cands)[0]
    # c. itinérant de la classe officielle + matière
    if not new_tid and official:
        cands = idx_c.get((yr, official, subid)) or []
        if cands:
            new_tid = sorted(cands)[0]
    # d. itinérant de la classe officielle (titulaire MAT/PRIM)
    if not new_tid and is_mat_prim and official:
        cands = idx_d.get((yr, official)) or []
        if cands:
            new_tid = sorted(cands)[0]
    # e. sinon NULL (visibilité par affectations)
    if new_tid != current_tid:
        changes.append((eid, current_tid, new_tid))

print(f"\nÉvaluations à réaligner : {len(changes)}")
if changes:
    # Backup
    backup_path = '/home/z/my-project/download/backup_eval_teacher_stamp_225.json'
    with open(backup_path, 'w') as f:
        json.dump({
            'generated_at': datetime.datetime.now().isoformat(),
            'count': len(changes),
            'changes': [{'evaluationId': c[0], 'oldTeacherId': c[1], 'newTeacherId': c[2]} for c in changes],
        }, f, indent=1)
    print(f"Backup écrit : {backup_path}")

    # Échantillon
    for c in changes[:12]:
        print(' ', c[0][:8], ':', (c[1] or 'NULL')[:8], '->', (c[2] or 'NULL')[:8])
    if len(changes) > 12:
        print(f'  … et {len(changes) - 12} autres')

    if APPLY:
        # ⭐ UPDATE par lots (execute_values — un round-trip / 500 lignes, Neon distant)
        from psycopg2.extras import execute_values
        try:
            total = 0
            for i in range(0, len(changes), 500):
                batch = changes[i:i + 500]
                execute_values(cur, """
                    UPDATE evaluations e SET "teacherId" = v.new_tid, "updatedAt" = NOW()
                    FROM (VALUES %s) AS v(eid, old_tid, new_tid)
                    WHERE e."id" = v.eid
                      AND (v.old_tid IS NOT DISTINCT FROM e."teacherId")
                """, batch, page_size=500)
                total += len(batch)
                print(f"  lot appliqué ({total}/{len(changes)})", flush=True)
            conn.commit()
            print(f"\n✅ APPLIQUÉ : {total} évaluations réalignées (transaction commitée).", flush=True)
        except Exception as ex:
            conn.rollback()
            print(f"\n❌ ROLLBACK : {ex}", flush=True)
            sys.exit(1)
    else:
        print("\nDRY-RUN — relancer avec --apply pour appliquer.")
else:
    print("Aucune correction nécessaire.")
