-- ============================================================================
-- ⭐ 2026-12-22 — CITATION DU MESSAGE SORTANT DANS LE FIL DE DISCUSSION
-- ============================================================================
-- Quand un parent répond à un message envoyé par l'API WhatsApp (bulletin,
-- reçu, notification…), le webhook Meta livre `context.id` = wamid du message
-- auquel il a répondu. Helm Connect doit afficher CE message sortant dans le
-- fil de discussion (comme WhatsApp natif : bulle citée au-dessus de la
-- réponse du parent) pour que le secrétariat voie immédiatement de quoi le
-- parent parle.
--
-- Colonnes ajoutées à whatsapp_inbox_messages :
--   quoted_wamid   : wamid du message sortant cité (msg.context.id)
--   quoted_body    : contenu du message cité résolu à l'ingestion
--                    (corps du template rendu pour les envois API)
--   quoted_sent_at : date d'envoi du message cité
--
-- Résolution de la citation (whatsapp-inbox.service.ts) :
--   1. whatsapp_inbox_messages (direction OUT, providerId = wamid) —
--      réponses de l'école et auto-réponses déjà dans le fil ;
--   2. sinon whatsapp_logs (providerId = wamid) — TOUS les envois API
--      passent par un WhatsAppLog dont `message` = corps du template rendu.
--
-- La même ingestion « backfill » matérialise aussi dans le fil les envois
-- API récents (7 jours) adressés à ce numéro (bulletins envoyés en groupe
-- compris), dédoublonnés par provider_id unique.
-- ============================================================================

ALTER TABLE "whatsapp_inbox_messages"
  ADD COLUMN IF NOT EXISTS "quoted_wamid" TEXT;

ALTER TABLE "whatsapp_inbox_messages"
  ADD COLUMN IF NOT EXISTS "quoted_body" TEXT;

ALTER TABLE "whatsapp_inbox_messages"
  ADD COLUMN IF NOT EXISTS "quoted_sent_at" TIMESTAMPTZ(3);
