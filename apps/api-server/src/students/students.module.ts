import { Module } from '@nestjs/common';
import { StudentsController } from './students.controller';
import { StudentsService } from './students.service';
import { StudentsRepository } from './students.repository';
import { DatabaseModule } from '../database/database.module';
import { TenantsModule } from '../tenants/tenants.module'; // ✅ Import pour TenantValidationGuard
import { AuditLogsModule } from '../audit-logs/audit-logs.module'; // ✅ Import pour AuditLogInterceptor
import { UsersModule } from '../users/users.module'; // ✅ Import pour PermissionsGuard
import { ModulesModule } from '../modules/modules.module'; // ✅ Import pour ModuleAccessGuard
import { OrionModule } from '../orion/orion.module';
import { BillingModule } from '../billing/billing.module'; // ✅ Pour StudentCountVerifierService
import { StudentsPrismaService } from './students-prisma.service';
// ⭐ 2026-12-12 — Certificat de scolarité (fiche dynamique web+mobile)
import { CertificateDataService } from './services/certificate-data.service';
import { StudentsPrismaController } from './students-prisma.controller';
import { GuardiansPrismaService } from './guardians-prisma.service';
import { GuardiansPrismaController, ParentAccountsBulkController } from './guardians-prisma.controller';
import { AttendancePrismaService } from './attendance-prisma.service';
import { AttendancePrismaController } from './attendance-prisma.controller';
import { DisciplinePrismaService } from './discipline-prisma.service';
import { DisciplinePrismaController } from './discipline-prisma.controller';
import { DocumentsPrismaService } from './documents-prisma.service';
import { DocumentsPrismaController, GeneratedDocumentsController } from './documents-prisma.controller';
import { TransfersPrismaService } from './transfers-prisma.service';
import { TransfersPrismaController } from './transfers-prisma.controller';
// Module 1 - Matricule Global & Cartes Scolaires
import { StudentIdentifierService } from './services/student-identifier.service';
import { StudentIdCardService } from './services/student-id-card.service';
import { StudentsOrionService } from './services/students-orion.service';
import { StudentIdentifierController } from './controllers/student-identifier.controller';
import { BulkSetupController } from './controllers/bulk-setup.controller';
import { StudentIdCardController } from './controllers/student-id-card.controller';
import { StudentsOrionController } from './controllers/students-orion.controller';
// Module 1 - Vérification Publique & Dossier Scolaire
import { PublicVerificationService } from './services/public-verification.service';
import { StudentDossierService } from './services/student-dossier.service';
import { PublicVerificationController } from './controllers/public-verification.controller';
import { StudentCertificatesController } from './controllers/student-certificates.controller';
import { CertificateRequestsController } from './controllers/certificate-requests.controller';
import { StudentDossierController } from './controllers/student-dossier.controller';
import { AdmissionController } from './controllers/admission.controller';
import { PublicAdmissionController } from './controllers/public-admission.controller';
import { PublicSchoolInfoController } from './controllers/public-school-info.controller';
// Module 1 - Cycle de vie (pre-register, admit, re-enroll, transfer, change-class, history, export EDUCMASTER)
import { StudentsLifecycleService } from './services/students-lifecycle.service';
import { AdmissionService } from './services/admission.service';
import { AdmissionNotificationService } from './services/admission-notification.service';
import { StudentsLifecycleController } from './controllers/students-lifecycle.controller';
import { EducmasterExcelExportService } from './services/educmaster-excel-export.service';
import { ClassListPdfService } from './services/class-list-pdf.service';
import { MatriculeService } from './services/matricule.service';
import { StudentsImportService } from './services/students-import.service';
// ⭐ nov. 2026 (demande promoteur) — envoi des identifiants de connexion du
//    compte parent (pattern « modal d'encaissement » du module Finance).
import { ParentAccountNotificationService } from './services/parent-account-notification.service';
// ⭐ ParentUserProvisioningService is now in ParentProvisioningModule (separate
//    module) to avoid circular dependency: CommunicationModule ↔ StudentsModule.
//    Import ParentProvisioningModule directly where you need the service.
import { ParentProvisioningModule } from './parent-provisioning.module';
import { StudentsImportController } from './controllers/students-import.controller';
import { StudentTransferController } from './student-transfer.controller';
import { StudentTransferService } from './student-transfer.service';
import { FinanceModule } from '../finance/finance.module';
import { StorageService } from '../common/services/storage.service';
import { CommunicationModule } from '../communication/communication.module';
// ⭐ 2026-11-27 — DocumentSealsService (signature + cachet directeur cartes)
import { SettingsModule } from '../settings/settings.module';
// ⭐ PERF 2026-12 — compression serveur des photos (voir students-prisma.service)
import { ImageOptimizationService } from '../media/image-optimization.service';

@Module({
  imports: [
    DatabaseModule, // Pour PrismaService
    TenantsModule, // ✅ Import pour que TenantValidationGuard puisse résoudre TenantRepository
    AuditLogsModule, // ✅ Import pour que AuditLogInterceptor puisse résoudre AuditLogRepository
    UsersModule, // ✅ Import pour que PermissionsGuard puisse résoudre UserRepository
    ModulesModule, // ✅ Import pour que ModuleAccessGuard puisse résoudre ModulesService
    OrionModule, // Pour intégration ORION sur le cycle de vie élèves
    FinanceModule, // Comptes élèves : création auto StudentAccount à l'admission/réinscription
    BillingModule, // ✅ Pour StudentCountVerifierService (vérification nb élèves vs plan)
    CommunicationModule, // ✅ Pour AdmissionNotificationService (envoi emails aux parents)
    // ⭐ 2026-11-27 — DocumentSealsService exporté par SettingsModule :
    //    signature manuscrite + cachet + nom du directeur sur les cartes.
    SettingsModule,
    // ⭐ 2026-09-19 (demande promoteur) : compte parent créé EN MÊME TEMPS que
    //    l'inscription de l'élève. ParentProvisioningModule ne dépend que de
    //    DatabaseModule → aucun cycle (cf. parent-provisioning.module.ts).
    ParentProvisioningModule,
  ],
  controllers: [
    // Specific route controllers MUST be registered BEFORE StudentsPrismaController
    // because NestJS matches routes in controller registration order.
    // StudentsPrismaController has @Get(':id') which would intercept
    // /students/admissions, /students/orion, etc. otherwise.
    StudentsController,
    // ⭐ 2026-12-14 — certificats de scolarité (école → parent) : upload PDF
    //    + notification parents. Enregistré TÔT (avant les routes :id).
    StudentCertificatesController,
    CertificateRequestsController,
    // ⭐ nov. 2026 — génération multiple des comptes parents (4 segments :
    // students/guardians/account/bulk — aucune collision avec les routes
    // paramétrées ; enregistré TÔT, avant les catch-all :id).
    ParentAccountsBulkController,
    StudentsLifecycleController,
    AdmissionController,
    PublicAdmissionController,
    PublicSchoolInfoController,
    StudentTransferController,
    StudentIdentifierController,
    StudentIdCardController,
    StudentsOrionController,
    PublicVerificationController,
    StudentDossierController,
    // StudentsPrismaController LAST — its :id catch-all must not shadow specific routes
    StudentsPrismaController,
    GuardiansPrismaController,
    AttendancePrismaController,
    DisciplinePrismaController,
    DocumentsPrismaController,
    GeneratedDocumentsController,
    TransfersPrismaController,
    StudentsImportController,
    BulkSetupController,
  ],
  providers: [
    // ⭐ PERF 2026-12 — compression serveur des photos élèves (upload-photo)
    ImageOptimizationService,
    StudentsService,
    StudentsRepository,
    StudentsPrismaService,
    // ⭐ 2026-12-12 — Certificat de scolarité : données dynamiques de la fiche
    CertificateDataService,
    GuardiansPrismaService,
    AttendancePrismaService,
    DisciplinePrismaService,
    DocumentsPrismaService,
    TransfersPrismaService,
    // StorageService fourni par CommonModule (singleton global)
    // Module 1 - Matricule Global & Cartes Scolaires
    StudentIdentifierService,
    StudentIdCardService,
    StudentsOrionService,
    // Module 1 - Vérification Publique & Dossier Scolaire
    PublicVerificationService,
    StudentDossierService,
    AdmissionService,
    AdmissionNotificationService,
    StudentsLifecycleService,
    EducmasterExcelExportService,
    ClassListPdfService,
    MatriculeService,
    StudentTransferService,
    StudentsImportService,
    // ⭐ nov. 2026 — identifiants du compte parent (email + Helm Connect + compat WhatsApp/SMS)
    ParentAccountNotificationService,
    // ⭐ ParentUserProvisioningService moved to ParentProvisioningModule
    //    (avoids circular dep — see parent-provisioning.module.ts)
  ],
  exports: [
    StudentsService,
    StudentsPrismaService,
    GuardiansPrismaService,
    AttendancePrismaService,
    DisciplinePrismaService,
    DocumentsPrismaService,
    TransfersPrismaService,
    // Module 1 - Matricule Global & Cartes Scolaires
    StudentIdentifierService,
    StudentIdCardService,
    StudentsOrionService,
    // Module 1 - Vérification Publique & Dossier Scolaire
    PublicVerificationService,
    StudentDossierService,
    AdmissionService,
    StudentsLifecycleService,
    EducmasterExcelExportService,
    ClassListPdfService,
    MatriculeService,
    StudentTransferService,
    // ⭐ ParentUserProvisioningService moved to ParentProvisioningModule.
    //    Import ParentProvisioningModule directly where needed.
  ],
})
export class StudentsModule {}
