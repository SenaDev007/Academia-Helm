-- ⭐ 2026-12-12 — Rattrapage absence/maladie (demande promoteur)
-- Notes de rattrapage par (évaluation originale × élève) pour les élèves
-- marqués ABSENT/SICK en session normale. À la validation, la note est
-- reportée dans le Grade original (registre/bulletins auto). Après
-- validation : modification réservée à l'administration.
CREATE TABLE IF NOT EXISTS "evaluation_retakes" (
    "id" TEXT NOT NULL,
    "tenantId" TEXT NOT NULL,
    "academicYearId" TEXT NOT NULL,
    "evaluationId" TEXT NOT NULL,
    "studentId" TEXT NOT NULL,
    "classId" TEXT,
    "subjectId" TEXT,
    "score" DOUBLE PRECISION,
    "maxScore" DOUBLE PRECISION NOT NULL DEFAULT 20.0,
    "cm" DOUBLE PRECISION,
    "cp" DOUBLE PRECISION,
    "qualitativeCode" TEXT,
    "isAbsent" BOOLEAN NOT NULL DEFAULT false,
    "absenceType" TEXT,
    "originalAbsenceType" TEXT,
    "comment" TEXT,
    "status" TEXT NOT NULL DEFAULT 'DRAFT',
    "validatedById" TEXT,
    "validatedAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "evaluation_retakes_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX IF NOT EXISTS "evaluation_retakes_tenantId_evaluationId_studentId_key"
    ON "evaluation_retakes"("tenantId", "evaluationId", "studentId");
CREATE INDEX IF NOT EXISTS "evaluation_retakes_tenantId_academicYearId_idx"
    ON "evaluation_retakes"("tenantId", "academicYearId");
CREATE INDEX IF NOT EXISTS "evaluation_retakes_evaluationId_idx"
    ON "evaluation_retakes"("evaluationId");
CREATE INDEX IF NOT EXISTS "evaluation_retakes_studentId_idx"
    ON "evaluation_retakes"("studentId");

-- Clés étrangères (idempotent : un bloc DO par contrainte)
DO $$ BEGIN
    ALTER TABLE "evaluation_retakes"
        ADD CONSTRAINT "evaluation_retakes_evaluationId_fkey"
        FOREIGN KEY ("evaluationId") REFERENCES "evaluations"("id") ON DELETE CASCADE;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

DO $$ BEGIN
    ALTER TABLE "evaluation_retakes"
        ADD CONSTRAINT "evaluation_retakes_studentId_fkey"
        FOREIGN KEY ("studentId") REFERENCES "students"("id") ON DELETE CASCADE;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

DO $$ BEGIN
    ALTER TABLE "evaluation_retakes"
        ADD CONSTRAINT "evaluation_retakes_tenantId_fkey"
        FOREIGN KEY ("tenantId") REFERENCES "tenants"("id") ON DELETE CASCADE;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
