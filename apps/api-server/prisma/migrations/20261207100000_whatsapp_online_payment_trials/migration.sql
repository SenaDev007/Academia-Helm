-- ============================================================================
-- 2026-12-07 — WhatsApp Cloud : paiement EN LIGNE FedaPay (même passerelle que
-- le sign-up, argent versé sur le compte YEHI OR Tech) + 2 essais gratuits
-- d'envoi API Cloud à chaque abonnement.
-- Idempotent (ré-exécutable sans effet de bord).
-- ============================================================================

-- Paiement en ligne FedaPay : transaction FedaPay + URL de checkout stockées
-- à la création (le paiement part sur la page FedaPay ; la confirmation
-- arrive par webhook / vérification de statut). payment_mode accepte
-- désormais 'fedapay' en plus de 'feexpay' (historique) et 'cash' (espèces).
ALTER TABLE "whatsapp_plan_payments" ADD COLUMN IF NOT EXISTS "transaction_id" TEXT;
ALTER TABLE "whatsapp_plan_payments" ADD COLUMN IF NOT EXISTS "payment_url" TEXT;

-- 2 essais gratuits d'envoi par API Cloud À CHAQUE activation / renouvellement
-- d'abonnement : remis à 2 par activatePlan, décrémentés à chaque essai
-- consommé (1 essai = 1 message Cloud sans consommation de crédits).
ALTER TABLE "school_whatsapp_subscriptions" ADD COLUMN IF NOT EXISTS "trial_sends_remaining" INTEGER NOT NULL DEFAULT 0;
