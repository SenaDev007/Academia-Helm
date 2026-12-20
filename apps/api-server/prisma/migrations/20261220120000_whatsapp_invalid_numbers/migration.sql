-- ⭐ 2026-12-20 — FILTRE CONTACTS META (avis Meta AI du 20/12)
-- Registre des numéros détectés HORS WhatsApp par la pré-validation
-- POST /{phone_number_id}/contacts (blocking=wait, force_check=true).
-- Alimente le sous-onglet Paramètres → WhatsApp → Numéros non WhatsApp.
CREATE TABLE IF NOT EXISTS "whatsapp_invalid_numbers" (
    "id" TEXT NOT NULL,
    "tenant_id" TEXT NOT NULL,
    "phone" TEXT NOT NULL,
    "student_name" TEXT,
    "class_name" TEXT,
    "template_key" TEXT,
    "meta_name" TEXT,
    "reason" TEXT NOT NULL DEFAULT 'not_whatsapp',
    "meta_status" TEXT,
    "attempts" INTEGER NOT NULL DEFAULT 1,
    "detected_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "last_attempt_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "whatsapp_invalid_numbers_pkey" PRIMARY KEY ("id")
);

-- CreateIndexUnique
CREATE UNIQUE INDEX IF NOT EXISTS "whatsapp_invalid_numbers_tenant_id_phone_key" ON "whatsapp_invalid_numbers"("tenant_id", "phone");
