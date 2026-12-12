/**
 * ============================================================================
 * HR MODULE - MODULE 5 (SCHEMA-ALIGNED)
 * ============================================================================
 */

import { Module } from '@nestjs/common';
import { PrismaModule } from '../database/prisma.module';
import { StaffPrismaService } from './staff-prisma.service';
import { StaffMatriculeService } from './staff-matricule.service';
import { StorageService } from '../common/services/storage.service';
import { ContractsPrismaService } from './contracts-prisma.service';
import { AttendancePrismaService } from './attendance-prisma.service';
import { GeolocationService } from './geolocation.service';
import { LeavesPrismaService } from './leaves-prisma.service';
import { AllowancesPrismaService } from './allowances-prisma.service';
import { EvaluationsPrismaService } from './evaluations-prisma.service';
import { PayrollPrismaService } from './payroll-prisma.service';
import { CNSSPrismaService } from './cnss-prisma.service';
import { TaxService } from './services/tax.service';
import { PayrollTaxService } from './services/payroll-tax.service';
import { PayrollPdfService } from './services/payroll-pdf.service';
import { PayrollEngineService } from './services/payroll-engine.service';
import { PayrollDocumentsService } from './services/payroll-documents.service';
import { PayrollDocumentsController } from './payroll-documents.controller';
import { HROrionService } from './services/hr-orion.service';
import { ContractPdfService } from './services/contract-pdf.service';
import { ContractSignTokenService } from './services/contract-sign-token.service';
import { TerminationPdfService } from './services/termination-pdf.service';
import { HrKpiService } from './hr-kpi.service';
import { StaffPrismaController } from './staff-prisma.controller';
import { ContractsPrismaController } from './contracts-prisma.controller';
import { ContractPublicSignController } from './contract-public-sign.controller';
import { CleanupController } from './cleanup/cleanup.controller';
import { AttendancePrismaController } from './attendance-prisma.controller';
import { LeavesPrismaController } from './leaves-prisma.controller';
import { AllowancesPrismaController } from './allowances-prisma.controller';
import { EvaluationsPrismaController } from './evaluations-prisma.controller';
import { PayrollPrismaController } from './payroll-prisma.controller';
import { CNSSPrismaController } from './cnss-prisma.controller';
import { HrOverviewController } from './hr-overview.controller';
import { RecruitmentPrismaService } from './recruitment.service';
import { RecruitmentPrismaController } from './recruitment.controller';
import { RecruitmentNotificationService } from './recruitment-notification.service';
import { SchedulesPrismaService } from './schedules-prisma.service';
import { SchedulesPrismaController } from './schedules-prisma.controller';
import { IaPrismaService } from './ia-prisma.service';
import { IaPrismaController } from './ia-prisma.controller';
import { OrganigramPrismaService } from './organigram-prisma.service';
import { OrganigramPrismaController } from './organigram-prisma.controller';
import { OrionModule } from '../orion/orion.module';
import { CommunicationModule } from '../communication/communication.module';
import { StaffCredentialService } from './services/staff-credential.service';
import { RecruitmentDailySummaryService } from './services/recruitment-daily-summary.service';
import { TestQuestionnaireService } from './services/test-questionnaire.service';
import { TestQuestionnaireController, TestPublicController } from './test-questionnaire.controller';
import { DocumentUploadService } from './services/document-upload.service';
import { DocumentUploadController, DocumentPublicController } from './document-upload.controller';
import { StaffCardService } from './services/staff-card.service';
import { StaffCardController, StaffCardPublicController } from './staff-card.controller';
import { SchoolDirectorsController } from './school-directors.controller';
import { SchoolDirectorsService } from './school-directors.service';
import { DirectorSignatureController } from './director-signature.controller';
import { DirectorSignatureService } from './director-signature.service';
// ⭐ 2026-12-08 — « Ma signature » self-service pour TOUS les métiers
// (secrétaire, comptable, secrétaire-comptable, censeur, surveillant…)
import { StaffSignatureController } from './staff-signature.controller';
import { StaffSignatureService } from './staff-signature.service';
import { TaxesModule } from './taxes/taxes.module';
import { BillingModule } from '../billing/billing.module';
import { ContractSettingsService } from './services/contract-settings.service';
import { InternshipsService } from './internships.service';
import { InternshipsController } from './internships.controller';
// ⭐ PERF 2026-12 — compression serveur des photos du personnel (upload-photo)
import { ImageOptimizationService } from '../media/image-optimization.service';

@Module({
  imports: [PrismaModule, OrionModule, CommunicationModule, TaxesModule, BillingModule],
  providers: [
    // ⭐ PERF 2026-12 — compression serveur des photos du personnel
    ImageOptimizationService,
    StaffPrismaService,
    StaffMatriculeService,
    // StorageService fourni par CommonModule (singleton global)
    ContractSettingsService,
    ContractsPrismaService,
    InternshipsService,
    AttendancePrismaService,
    GeolocationService,
    LeavesPrismaService,
    AllowancesPrismaService,
    EvaluationsPrismaService,
    PayrollPrismaService,
    CNSSPrismaService,
    TaxService,
    PayrollTaxService,
    PayrollPdfService,
    PayrollEngineService,
    PayrollDocumentsService,
    HROrionService,
    ContractPdfService,
    ContractSignTokenService,
    TerminationPdfService,
    HrKpiService,
    RecruitmentPrismaService,
    RecruitmentNotificationService,
    SchedulesPrismaService,
    IaPrismaService,
    OrganigramPrismaService,
    StaffCredentialService,
    RecruitmentDailySummaryService,
    TestQuestionnaireService,
    DocumentUploadService,
    StaffCardService,
    SchoolDirectorsService,
    DirectorSignatureService,
    StaffSignatureService,
  ],
  controllers: [
    StaffPrismaController,
    ContractsPrismaController,
    InternshipsController,
    ContractPublicSignController,
    CleanupController,
    AttendancePrismaController,
    LeavesPrismaController,
    AllowancesPrismaController,
    EvaluationsPrismaController,
    PayrollPrismaController,
    PayrollDocumentsController,
    CNSSPrismaController,
    HrOverviewController,
    RecruitmentPrismaController,
    SchedulesPrismaController,
    IaPrismaController,
    OrganigramPrismaController,
    TestQuestionnaireController,
    TestPublicController,
    DocumentUploadController,
    DocumentPublicController,
    StaffCardController,
    StaffCardPublicController,
    SchoolDirectorsController,
    DirectorSignatureController,
    StaffSignatureController,
  ],
  exports: [
    StaffPrismaService,
    StaffMatriculeService,
    // StorageService fourni par CommonModule (singleton global)
    ContractsPrismaService,
    AttendancePrismaService,
    LeavesPrismaService,
    AllowancesPrismaService,
    EvaluationsPrismaService,
    PayrollPrismaService,
    CNSSPrismaService,
    TaxService,
    PayrollTaxService,
    PayrollPdfService,
    PayrollEngineService,
    PayrollDocumentsService,
    HROrionService,
    ContractPdfService,
    ContractSignTokenService,
    TerminationPdfService,
    HrKpiService,
    RecruitmentPrismaService,
    RecruitmentNotificationService,
    SchedulesPrismaService,
    IaPrismaService,
    OrganigramPrismaService,
    StaffCredentialService,
    RecruitmentDailySummaryService,
    TestQuestionnaireService,
    DocumentUploadService,
    StaffCardService,
  ],
})
export class HRModule {}
