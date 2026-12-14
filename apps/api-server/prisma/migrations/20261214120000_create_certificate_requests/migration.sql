-- ⭐ 2026-12-14 — DEMANDE DE CERTIFICAT DE SCOLARITÉ (parent → école)
-- Le parent demande un certificat de scolarité depuis son module Documents
-- (web + mobile). L'école traite la demande depuis le module élèves →
-- onglet « Certificats de Scolarité » → sous-onglet « Demandes de certificat »
-- (notification + sonnerie via le mécanisme existant in_app_notifications).
-- Flux : PENDING → APPROVED (école accepte) → COMPLETED (PDF livré, cf.
-- documentId = student_documents.id) ou REJECTED (rejectionReason).

CREATE TABLE IF NOT EXISTS "certificate_requests" (
    "id" TEXT NOT NULL,
    "tenantId" TEXT NOT NULL,
    "academicYearId" TEXT NOT NULL,
    "studentId" TEXT NOT NULL,
    "requestedByUserId" TEXT NOT NULL,
    "guardianId" TEXT,
    "status" TEXT NOT NULL DEFAULT 'PENDING',
    "note" TEXT,
    "processedBy" TEXT,
    "processedAt" TIMESTAMP(3),
    "rejectionReason" TEXT,
    "documentId" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "certificate_requests_pkey" PRIMARY KEY ("id")
);

CREATE INDEX IF NOT EXISTS "certificate_requests_tenantId_academicYearId_status_idx"
    ON "certificate_requests"("tenantId", "academicYearId", "status");
CREATE INDEX IF NOT EXISTS "certificate_requests_studentId_idx"
    ON "certificate_requests"("studentId");
CREATE INDEX IF NOT EXISTS "certificate_requests_requestedByUserId_idx"
    ON "certificate_requests"("requestedByUserId");

-- Clé étrangère : l'école (tenant)
ALTER TABLE "certificate_requests"
    ADD CONSTRAINT "certificate_requests_tenantId_fkey"
    FOREIGN KEY ("tenantId") REFERENCES "tenants"("id") ON DELETE CASCADE;

-- Clé étrangère : l'année scolaire
ALTER TABLE "certificate_requests"
    ADD CONSTRAINT "certificate_requests_academicYearId_fkey"
    FOREIGN KEY ("academicYearId") REFERENCES "academic_years"("id") ON DELETE CASCADE;

-- Clé étrangère : l'élève concerné
ALTER TABLE "certificate_requests"
    ADD CONSTRAINT "certificate_requests_studentId_fkey"
    FOREIGN KEY ("studentId") REFERENCES "students"("id") ON DELETE CASCADE;
