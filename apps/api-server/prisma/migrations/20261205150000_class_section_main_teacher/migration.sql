-- ============================================================================
-- LOT 217 — classes.mainTeacherId : professeur principal PAR SECTION physique
-- ============================================================================
-- Problème : le professeur principal est stocké sur AcademicClass (classe
-- officielle « 6ème »). Les sections physiques « 6ème A » et « 6ème B »
-- partagent cette même classe officielle → désigner un professeur principal
-- pour 6ème A l'attribue AUTOMATIQUEMENT à 6ème B (retour promoteur :
-- « l'école décide de qui est le professeur principal — ça peut être la même
-- personne, mais c'est l'école qui choisit »).
--
-- Solution : colonne nullable `mainTeacherId` sur la table `classes`
-- (section physique). null = la section hérite du professeur principal de
-- sa classe officielle (AcademicClass.mainTeacherId) — rétro-compatibilité
-- totale, aucun changement de comportement pour les sections non configurées.
--
-- Colonne additionnelle nullable — aucun impact sur les lignes existantes.
-- À appliquer AVANT le déploiement du code 1.0.81.
-- ============================================================================

ALTER TABLE "classes" ADD COLUMN IF NOT EXISTS "mainTeacherId" TEXT;

CREATE INDEX IF NOT EXISTS "classes_main_teacher_id_idx" ON "classes"("mainTeacherId");

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'classes_mainTeacherId_fkey') THEN
    ALTER TABLE "classes" ADD CONSTRAINT "classes_mainTeacherId_fkey"
      FOREIGN KEY ("mainTeacherId") REFERENCES "teachers"("id")
      ON DELETE SET NULL ON UPDATE CASCADE;
  END IF;
END $$;
