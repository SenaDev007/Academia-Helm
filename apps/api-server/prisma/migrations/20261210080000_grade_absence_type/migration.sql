-- ⭐ 2026-12-10 — Cas de maladie (demande promoteur)
-- Distingue l'absence simple d'une absence pour raison de santé dans la saisie des notes.
-- Valeurs : NULL = présent · 'ABSENT' = absent · 'SICK' = malade (M).
ALTER TABLE "grades" ADD COLUMN "absenceType" TEXT;
UPDATE "grades" SET "absenceType" = 'ABSENT' WHERE "isAbsent" = true AND "absenceType" IS NULL;
