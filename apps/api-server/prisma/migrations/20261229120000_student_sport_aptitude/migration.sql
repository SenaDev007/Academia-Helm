-- ⭐ 2026-12-29 — Données médicales & aptitude sportive (demande promoteur)
-- Étape « Santé & Sport » dans l'inscription et l'admission : on renseigne les
-- données médicales de l'élève (serviront au futur module infirmerie) et son
-- aptitude pour les activités sportives.
-- Un élève INAPTE ne peut pas être noté en EPS : les cellules EPS affichent
-- « INAPTE » en rouge (saisie, validation, déverrouillage, rattrapage,
-- registre, bulletin) et l'EPS est exclue de ses moyennes générales.
-- SQL idempotent (convention du projet — réexécution sans erreur).

ALTER TABLE "students"   ADD COLUMN IF NOT EXISTS "sportAptitude"        TEXT;
ALTER TABLE "students"   ADD COLUMN IF NOT EXISTS "sportAptitudeComment" TEXT;
ALTER TABLE "students"   ADD COLUMN IF NOT EXISTS "sportAptitudeDate"    TIMESTAMP(3);

ALTER TABLE "admissions" ADD COLUMN IF NOT EXISTS "sportAptitude"        TEXT;
ALTER TABLE "admissions" ADD COLUMN IF NOT EXISTS "sportAptitudeComment" TEXT;
