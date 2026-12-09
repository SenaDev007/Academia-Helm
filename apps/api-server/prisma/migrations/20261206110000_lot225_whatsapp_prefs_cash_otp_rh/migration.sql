-- ============================================================================
-- LOT 225 — WhatsApp Cloud : préférences d'envoi + abonnement manuel (espèces
-- + OTP vers le compte Academia Helm) + RH « Directeur des Études » → « Directeur »
-- Idempotent (ré-exécutable sans effet de bord).
-- ============================================================================

-- Préférences d'envoi de l'école (Paramètres → WhatsApp) :
--   cloud_preferred   = envoi via l'API Cloud PRIORITAIRE sur le lien wa.me ;
--   auto_send_receipts= envoi AUTOMATIQUE du reçu à chaque encaissement
--                       (si et seulement si le quota reste).
ALTER TABLE "school_whatsapp_subscriptions" ADD COLUMN IF NOT EXISTS "cloud_preferred" BOOLEAN NOT NULL DEFAULT true;
ALTER TABLE "school_whatsapp_subscriptions" ADD COLUMN IF NOT EXISTS "auto_send_receipts" BOOLEAN NOT NULL DEFAULT false;

-- Abonnement / réabonnement MANUEL (paiement en espèces) :
--   payment_mode       = 'feexpay' (historique) | 'cash' (espèces + OTP) ;
--   pending_otp_code   = code OTP HASHÉ SHA-256 (jamais en clair en base) ;
--   pending_otp_expires_at = validité 30 minutes ;
--   pending_otp_attempts   = 5 tentatives maximum (anti-force-brutale).
ALTER TABLE "whatsapp_plan_payments" ADD COLUMN IF NOT EXISTS "payment_mode" TEXT NOT NULL DEFAULT 'feexpay';
ALTER TABLE "whatsapp_plan_payments" ADD COLUMN IF NOT EXISTS "pending_otp_code" TEXT;
ALTER TABLE "whatsapp_plan_payments" ADD COLUMN IF NOT EXISTS "pending_otp_expires_at" TIMESTAMP(3);
ALTER TABLE "whatsapp_plan_payments" ADD COLUMN IF NOT EXISTS "pending_otp_attempts" INTEGER NOT NULL DEFAULT 0;

-- RH (demande promoteur) : « remplacer le poste directeur des études par
-- directeur simplement ». Les affectations existantes sont remappées ; les
-- libellés des autres postes retirés de la liste (Proviseur, Intendant,
-- Conseiller Pédagogique, Responsable Scolarité, Responsable Orientations)
-- restent affichés pour les affectations héritées (aucune perte de données).
UPDATE "staff_admin_assignments" SET "adminRole" = 'DIRECTEUR' WHERE "adminRole" = 'DIRECTEUR_DES_ETUDES';
