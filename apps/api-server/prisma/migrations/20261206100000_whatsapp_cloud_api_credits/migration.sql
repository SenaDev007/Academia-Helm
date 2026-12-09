-- ═══════════════════════════════════════════════════════════════════════════
-- WHATSAPP CLOUD API — plans d'abonnement, crédits et blocage par quota
-- (CDC « onglet WhatsApp, plans d'abonnement et blocage par quota » — YEHI OR Tech)
-- Migration idempotente (s'applique aussi via la garde de boot de main.ts).
-- ═══════════════════════════════════════════════════════════════════════════

-- ─── 1. Catalogue des plans (4 plans, prix/quotas en base) ───
CREATE TABLE IF NOT EXISTS "whatsapp_plans" (
    "id" TEXT NOT NULL,
    "code" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "target_audience" TEXT,
    "benefits" JSONB,
    "monthly_credits" INTEGER NOT NULL,
    "price_monthly_xof" INTEGER NOT NULL,
    "price_annual_xof" INTEGER NOT NULL,
    "sort_order" INTEGER NOT NULL DEFAULT 0,
    "is_active" BOOLEAN NOT NULL DEFAULT true,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "whatsapp_plans_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX IF NOT EXISTS "whatsapp_plans_code_key" ON "whatsapp_plans"("code");

-- ─── 2. Souscription WhatsApp de l'école (une ligne par école, CDC §6.2) ───
CREATE TABLE IF NOT EXISTS "school_whatsapp_subscriptions" (
    "id" TEXT NOT NULL,
    "tenant_id" TEXT NOT NULL,
    "plan_id" TEXT NOT NULL,
    "billing_cycle" TEXT NOT NULL DEFAULT 'MONTHLY',
    "status" TEXT NOT NULL DEFAULT 'ACTIVE',
    "period_start" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "period_end" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "credits_quota" INTEGER NOT NULL DEFAULT 0,
    "credits_used" INTEGER NOT NULL DEFAULT 0,
    "credits_reserved" INTEGER NOT NULL DEFAULT 0,
    "topup_credits" INTEGER NOT NULL DEFAULT 0,
    "topup_expires_at" TIMESTAMP(3),
    "auto_renew" BOOLEAN NOT NULL DEFAULT false,
    "welcome_credits_granted" BOOLEAN NOT NULL DEFAULT false,
    "email_fallback" BOOLEAN NOT NULL DEFAULT false,
    "blocked_at" TIMESTAMP(3),
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "school_whatsapp_subscriptions_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX IF NOT EXISTS "school_whatsapp_subscriptions_tenant_id_key" ON "school_whatsapp_subscriptions"("tenant_id");
CREATE INDEX IF NOT EXISTS "school_whatsapp_subscriptions_status_idx" ON "school_whatsapp_subscriptions"("status");

-- ─── 3. Journal de crédits — ajout seul, jamais modifié (CDC §6.3) ───
CREATE TABLE IF NOT EXISTS "whatsapp_credit_ledger" (
    "id" TEXT NOT NULL,
    "tenant_id" TEXT NOT NULL,
    "type" TEXT NOT NULL,
    "credits" INTEGER NOT NULL,
    "message_id" TEXT,
    "category" TEXT,
    "balance_after" INTEGER NOT NULL,
    "note" TEXT,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "whatsapp_credit_ledger_pkey" PRIMARY KEY ("id")
);
CREATE INDEX IF NOT EXISTS "whatsapp_credit_ledger_tenant_id_idx" ON "whatsapp_credit_ledger"("tenant_id");
CREATE INDEX IF NOT EXISTS "whatsapp_credit_ledger_tenant_id_created_at_idx" ON "whatsapp_credit_ledger"("tenant_id", "created_at");
CREATE INDEX IF NOT EXISTS "whatsapp_credit_ledger_tenant_id_type_idx" ON "whatsapp_credit_ledger"("tenant_id", "type");

-- ─── 4. Modèles Meta (statut d'approbation, coût en crédits) ───
CREATE TABLE IF NOT EXISTS "whatsapp_templates" (
    "template_key" TEXT NOT NULL,
    "meta_name" TEXT NOT NULL,
    "language" TEXT NOT NULL DEFAULT 'fr',
    "category" TEXT NOT NULL DEFAULT 'UTILITY',
    "credit_cost" INTEGER NOT NULL DEFAULT 1,
    "meta_status" TEXT NOT NULL DEFAULT 'PENDING',
    "body_preview" TEXT,
    "variables" JSONB,
    "updated_at" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "whatsapp_templates_pkey" PRIMARY KEY ("template_key")
);

-- ─── 5. Consentement des parents (CDC §6.6, §11.2) ───
CREATE TABLE IF NOT EXISTS "whatsapp_optins" (
    "id" TEXT NOT NULL,
    "tenant_id" TEXT NOT NULL,
    "parent_id" TEXT,
    "phone" TEXT NOT NULL,
    "source" TEXT NOT NULL DEFAULT 'inscription',
    "opted_in_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "opted_out_at" TIMESTAMP(3),
    "updated_at" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "whatsapp_optins_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX IF NOT EXISTS "whatsapp_optins_tenant_id_phone_key" ON "whatsapp_optins"("tenant_id", "phone");
CREATE INDEX IF NOT EXISTS "whatsapp_optins_phone_idx" ON "whatsapp_optins"("phone");

-- ─── 6. Événements webhook — idempotence (CDC §6.7) ───
CREATE TABLE IF NOT EXISTS "whatsapp_webhook_events" (
    "id" TEXT NOT NULL,
    "event_key" TEXT NOT NULL,
    "payload" JSONB NOT NULL,
    "processed_at" TIMESTAMP(3),
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "whatsapp_webhook_events_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX IF NOT EXISTS "whatsapp_webhook_events_event_key_key" ON "whatsapp_webhook_events"("event_key");

-- ─── 7. Tarifs Meta par catégorie et région — jamais codés en dur (CDC §6.8) ───
CREATE TABLE IF NOT EXISTS "whatsapp_rates" (
    "id" TEXT NOT NULL,
    "category" TEXT NOT NULL,
    "region" TEXT NOT NULL DEFAULT 'Rest of Africa',
    "usd_per_message" DOUBLE PRECISION NOT NULL,
    "effective_from" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "is_active" BOOLEAN NOT NULL DEFAULT true,
    CONSTRAINT "whatsapp_rates_pkey" PRIMARY KEY ("id")
);
CREATE INDEX IF NOT EXISTS "whatsapp_rates_category_region_idx" ON "whatsapp_rates"("category", "region");

-- ─── 8. Numéros émetteurs par pays (CDC §17.6) ───
CREATE TABLE IF NOT EXISTS "whatsapp_senders" (
    "id" TEXT NOT NULL,
    "country_iso" TEXT NOT NULL,
    "phone_number_id" TEXT NOT NULL,
    "waba_id" TEXT NOT NULL,
    "phone" TEXT,
    "status" TEXT NOT NULL DEFAULT 'ACTIVE',
    "is_default" BOOLEAN NOT NULL DEFAULT false,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "whatsapp_senders_pkey" PRIMARY KEY ("id")
);

-- ─── 9. Paiements FeexPay des plans et recharges (CDC §6.9) ───
CREATE TABLE IF NOT EXISTS "whatsapp_plan_payments" (
    "id" TEXT NOT NULL,
    "tenant_id" TEXT NOT NULL,
    "plan_id" TEXT,
    "type" TEXT NOT NULL DEFAULT 'PLAN',
    "billing_cycle" TEXT,
    "amount" INTEGER NOT NULL,
    "currency" TEXT NOT NULL DEFAULT 'XOF',
    "reference" TEXT NOT NULL,
    "status" TEXT NOT NULL DEFAULT 'PENDING',
    "operator" TEXT,
    "payer_phone" TEXT,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "confirmed_at" TIMESTAMP(3),
    CONSTRAINT "whatsapp_plan_payments_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX IF NOT EXISTS "whatsapp_plan_payments_reference_key" ON "whatsapp_plan_payments"("reference");
CREATE INDEX IF NOT EXISTS "whatsapp_plan_payments_tenant_id_idx" ON "whatsapp_plan_payments"("tenant_id");
CREATE INDEX IF NOT EXISTS "whatsapp_plan_payments_status_idx" ON "whatsapp_plan_payments"("status");

-- ─── 10. Config globale (coût réel par crédit en base, CDC §3, §8) ───
CREATE TABLE IF NOT EXISTS "whatsapp_config" (
    "id" TEXT NOT NULL,
    "credit_cost_xof" DOUBLE PRECISION NOT NULL DEFAULT 2.6,
    "usd_to_xof" DOUBLE PRECISION NOT NULL DEFAULT 600,
    "meta_daily_limit" INTEGER NOT NULL DEFAULT 250,
    "updated_at" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "whatsapp_config_pkey" PRIMARY KEY ("id")
);

-- ─── 11. Extension whatsapp_logs (statuts Cloud, crédits, erreurs Meta) ───
ALTER TABLE "whatsapp_logs" ADD COLUMN IF NOT EXISTS "template_key" TEXT;
ALTER TABLE "whatsapp_logs" ADD COLUMN IF NOT EXISTS "category_declared" TEXT;
ALTER TABLE "whatsapp_logs" ADD COLUMN IF NOT EXISTS "category_billed" TEXT;
ALTER TABLE "whatsapp_logs" ADD COLUMN IF NOT EXISTS "error_code" TEXT;
ALTER TABLE "whatsapp_logs" ADD COLUMN IF NOT EXISTS "credits_reserved" INTEGER;
ALTER TABLE "whatsapp_logs" ADD COLUMN IF NOT EXISTS "credits_billed" INTEGER;
ALTER TABLE "whatsapp_logs" ADD COLUMN IF NOT EXISTS "blocked_reason" TEXT;
ALTER TABLE "whatsapp_logs" ADD COLUMN IF NOT EXISTS "variables" JSONB;
ALTER TABLE "whatsapp_logs" ADD COLUMN IF NOT EXISTS "urgent" BOOLEAN NOT NULL DEFAULT false;
ALTER TABLE "whatsapp_logs" ADD COLUMN IF NOT EXISTS "retry_count" INTEGER NOT NULL DEFAULT 0;
CREATE INDEX IF NOT EXISTS "whatsapp_logs_status_createdAt_idx" ON "whatsapp_logs"("status", "createdAt");
CREATE INDEX IF NOT EXISTS "whatsapp_logs_providerId_idx" ON "whatsapp_logs"("providerId");

-- ─── 12. Countries : fuseau horaire + région tarifaire Meta (CDC §17.1) ───
ALTER TABLE "countries" ADD COLUMN IF NOT EXISTS "timezone" TEXT;
ALTER TABLE "countries" ADD COLUMN IF NOT EXISTS "meta_pricing_region" TEXT;

-- ─── 13. Clés étrangères idempotentes ───
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'school_whatsapp_subscriptions_plan_id_fkey') THEN
    ALTER TABLE "school_whatsapp_subscriptions" ADD CONSTRAINT "school_whatsapp_subscriptions_plan_id_fkey" FOREIGN KEY ("plan_id") REFERENCES "whatsapp_plans"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'school_whatsapp_subscriptions_tenant_id_fkey') THEN
    ALTER TABLE "school_whatsapp_subscriptions" ADD CONSTRAINT "school_whatsapp_subscriptions_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE CASCADE ON UPDATE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'whatsapp_credit_ledger_tenant_id_fkey') THEN
    ALTER TABLE "whatsapp_credit_ledger" ADD CONSTRAINT "whatsapp_credit_ledger_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE CASCADE ON UPDATE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'whatsapp_optins_tenant_id_fkey') THEN
    ALTER TABLE "whatsapp_optins" ADD CONSTRAINT "whatsapp_optins_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE CASCADE ON UPDATE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'whatsapp_plan_payments_tenant_id_fkey') THEN
    ALTER TABLE "whatsapp_plan_payments" ADD CONSTRAINT "whatsapp_plan_payments_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE CASCADE ON UPDATE CASCADE;
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'whatsapp_plan_payments_plan_id_fkey') THEN
    ALTER TABLE "whatsapp_plan_payments" ADD CONSTRAINT "whatsapp_plan_payments_plan_id_fkey" FOREIGN KEY ("plan_id") REFERENCES "whatsapp_plans"("id") ON DELETE SET NULL ON UPDATE CASCADE;
  END IF;
END $$;
