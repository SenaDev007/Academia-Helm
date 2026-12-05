-- Batch 213 (2026-12-05) — Dossier transféré = DOSSIER ÉLÈVE COMPLET
--
-- Demande promoteur : « le dossier transféré doit être exactement ce qui est
-- au niveau de l'onglet dossier élève... en plus des informations
-- complémentaires comme matricule et autres, et carte de demande. Il faut
-- qu'on puisse le voir et pouvoir générer le PDF. »
--
-- L'élève créé dans l'école destination à l'exécution du transfert est
-- désormais référencé directement sur le transfert (destinationStudentId),
-- pour que le sous-onglet « Dossiers transférés » (module élève → Transfert
-- et mobilité) ouvre son dossier complet (7 sections — même rendu que
-- l'onglet Dossier élève) + les compléments du transfert.
--
-- Appliqué automatiquement au boot par main.ts (idempotent) :
--   ALTER TABLE ... ADD COLUMN IF NOT EXISTS
--   + rétro-complétion des COMPLETED antérieurs par matricule local.

ALTER TABLE "student_transfer_requests"
  ADD COLUMN IF NOT EXISTS "destinationStudentId" TEXT;

-- Rétro-complétion (exécutée au boot — reprise idempotente) :
UPDATE "student_transfer_requests" str
SET "destinationStudentId" = s."id"
FROM "students" s
WHERE str."status" = 'COMPLETED'
  AND str."destinationStudentId" IS NULL
  AND str."destinationLocalMatricule" IS NOT NULL
  AND s."tenantId" = str."targetSchoolId"
  AND s."matricule" = str."destinationLocalMatricule";
