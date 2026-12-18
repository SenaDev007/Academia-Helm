-- ⭐ 2026-12-18 (I2 — retour promoteur) : FIN DU WORKFLOW MULTI-ÉTAPES des
-- bulletins. Suppression des colonnes « requireTeacherSignature » et
-- « autoSendAfterTeacherSign » de bulletin_sending_criteria : les étapes
-- « attribué enseignant → signé enseignant → renvoyé directeur » disparaissent ;
-- un seul bouton « Prêt à être envoyé aux parents » (director-sign) et les
-- signatures enseignant/directeur enregistrées sont appliquées automatiquement.
ALTER TABLE "bulletin_sending_criteria" DROP COLUMN IF EXISTS "requireTeacherSignature";
ALTER TABLE "bulletin_sending_criteria" DROP COLUMN IF EXISTS "autoSendAfterTeacherSign";
