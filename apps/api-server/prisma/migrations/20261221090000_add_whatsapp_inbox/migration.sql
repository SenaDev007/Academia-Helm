-- ⭐ 2026-12-21 — Boîte de réception WhatsApp (réponses parents dans Helm Connect)
-- Les réponses des parents captées par le webhook Meta Cloud (POST /api/whatsapp/webhook)
-- sont désormais stockées dans des conversations consultables depuis le module
-- « Helm Connect → Boîte de réception WhatsApp » de l'école.
-- Une conversation par numéro de parent (E.164), unique par établissement.

-- ─── Conversations (parent ↔ école) ────────────────────────────────────────
CREATE TABLE "whatsapp_conversations" (
    "id" TEXT NOT NULL,
    "tenant_id" TEXT NOT NULL,
    "phone" TEXT NOT NULL,
    "contact_name" TEXT,
    "guardian_id" TEXT,
    "guardian_name" TEXT,
    "students_label" TEXT,
    "last_message_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "last_message_preview" TEXT,
    "last_message_direction" TEXT NOT NULL DEFAULT 'IN',
    "unread_count" INTEGER NOT NULL DEFAULT 0,
    "status" TEXT NOT NULL DEFAULT 'OPEN',
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "whatsapp_conversations_pkey" PRIMARY KEY ("id")
);

-- ─── Messages de la conversation ───────────────────────────────────────────
CREATE TABLE "whatsapp_inbox_messages" (
    "id" TEXT NOT NULL,
    "tenant_id" TEXT NOT NULL,
    "conversation_id" TEXT NOT NULL,
    "direction" TEXT NOT NULL,
    "type" TEXT NOT NULL DEFAULT 'text',
    "body" TEXT NOT NULL,
    "provider_id" TEXT,
    "template_name" TEXT,
    "button_title" TEXT,
    "status" TEXT,
    "error_message" TEXT,
    "log_id" TEXT,
    "is_auto_reply" BOOLEAN NOT NULL DEFAULT false,
    "sent_by_name" TEXT,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "whatsapp_inbox_messages_pkey" PRIMARY KEY ("id")
);

-- ─── Clés étrangères ────────────────────────────────────────────────────────
ALTER TABLE "whatsapp_conversations"
  ADD CONSTRAINT "whatsapp_conversations_tenant_id_fkey"
  FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE CASCADE ON UPDATE CASCADE;

ALTER TABLE "whatsapp_inbox_messages"
  ADD CONSTRAINT "whatsapp_inbox_messages_conversation_id_fkey"
  FOREIGN KEY ("conversation_id") REFERENCES "whatsapp_conversations"("id") ON DELETE CASCADE ON UPDATE CASCADE;

ALTER TABLE "whatsapp_inbox_messages"
  ADD CONSTRAINT "whatsapp_inbox_messages_tenant_id_fkey"
  FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- ─── Unicité + index ────────────────────────────────────────────────────────
-- Une conversation par numéro de parent et par école
CREATE UNIQUE INDEX "whatsapp_conversations_tenant_id_phone_key"
  ON "whatsapp_conversations"("tenant_id", "phone");

-- Liste triée par dernier message (page d'inbox)
CREATE INDEX "whatsapp_conversations_tenant_id_last_message_at_idx"
  ON "whatsapp_conversations"("tenant_id", "last_message_at");
CREATE INDEX "whatsapp_conversations_tenant_id_status_idx"
  ON "whatsapp_conversations"("tenant_id", "status");

-- Idempotence : un wamid Meta entrant ne doit jamais créer 2 messages
CREATE UNIQUE INDEX "whatsapp_inbox_messages_provider_id_key"
  ON "whatsapp_inbox_messages"("provider_id");

-- Fil d'une conversation (chronologique)
CREATE INDEX "whatsapp_inbox_messages_tenant_id_conversation_id_created_at_idx"
  ON "whatsapp_inbox_messages"("tenant_id", "conversation_id", "created_at");
CREATE INDEX "whatsapp_inbox_messages_tenant_id_created_at_idx"
  ON "whatsapp_inbox_messages"("tenant_id", "created_at");
