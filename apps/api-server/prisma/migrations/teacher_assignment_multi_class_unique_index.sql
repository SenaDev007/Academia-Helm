-- ═══════════════════════════════════════════════════════════════════════════
-- BATCH 207 (2026-12-02) — Affectation enseignant : FIN de la restriction
-- « un enseignant ne peut pas garder deux classes » (module Pédagogie →
-- Teachers & Assignments, niveau secondaire).
--
-- Retour promoteur : « Un enseignant d'une matière au secondaire peut garder
-- plusieurs classes. Un enseignant qui enseigne par exemple le français peut
-- à la fois enseigner la 6e et la 5e et plus. »
--
-- AVANT : index unique (teacherId, classSubjectId, academicYearId) — SANS la
--   section physique (classId). Conséquence : dès qu'un enseignant était
--   affecté à une matière d'une classe officielle (ex : Anglais de la 6e),
--   TOUTE nouvelle affectation du même enseignant à la même matière pour une
--   AUTRE section de la même classe (6e A → 6e B) était refusée
--   (« Teacher class assignment already exists », HTTP 400).
--
-- APRÈS : index unique (teacherId, classSubjectId, classId, academicYearId) —
--   la section physique fait partie de la clé. Un enseignant peut être
--   affecté à la même matière dans autant de classes/sections que nécessaire
--   (6e A, 6e B, 5e A…). Seul le doublon EXACT (même enseignant + même
--   matière + même section + même année) reste refusé.
--
-- SÛRETÉ : l'index à 4 colonnes est MOINS contraint que l'ancien index à
--   3 colonnes — toutes les lignes existantes respectent déjà la nouvelle
--   unicité, aucun conflit possible au CREATE. Les lignes legacy avec
--   classId NULL restent distinctes entre elles (NULL ≠ NULL en PostgreSQL) ;
--   le doublon exact NULL est bloqué par le service
--   (PedagogyPrismaService.createTeacherClassAssignment).
--
-- Appliqué aussi de façon idempotente au démarrage API (src/main.ts,
-- bloc « teacher_class_assignments multi-classes index ensured ») et en
-- direct en production (scripts/fix_affectation_index_207.py).
-- ═══════════════════════════════════════════════════════════════════════════

-- 1. Retirer l'ancien index 3 colonnes (sans la section)
DROP INDEX IF EXISTS "teacher_class_assignments_teacherId_classSubjectId_academic_key";

-- 2. Poser le nouvel index 4 colonnes (avec la section physique)
CREATE UNIQUE INDEX IF NOT EXISTS "teacher_class_assignments_teacherId_classSubjectId_classId_academicYearId_key"
    ON "teacher_class_assignments" ("teacherId", "classSubjectId", "classId", "academicYearId");
