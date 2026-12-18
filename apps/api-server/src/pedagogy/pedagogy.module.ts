/**
 * ============================================================================
 * PEDAGOGY MODULE - MODULE 2
 * ============================================================================
 */

import { Module } from '@nestjs/common';
import { DatabaseModule } from '../database/database.module';
import { CommunicationModule } from '../communication/communication.module';
import { PuppeteerPoolService } from '../common/services/puppeteer-pool.service';
import { SubjectsPrismaService } from './subjects-prisma.service';
import { SubjectsPrismaController } from './subjects-prisma.controller';
import { TeachersPrismaService } from './teachers-prisma.service';
import { TeachersPrismaController } from './teachers-prisma.controller';
import { PedagogyPrismaService } from './pedagogy-prisma.service';
import { PedagogyPrismaController } from './pedagogy-prisma.controller';
import { TimetablesPrismaService } from './timetables-prisma.service';
import { TimetablesPrismaController } from './timetables-prisma.controller';
import { AnnualPlanService } from './annual-plan.service';
import { AnnualPlanController } from './annual-plan.controller';
import { MonthlyPlanService } from './monthly-plan.service';
import { MonthlyPlanController } from './monthly-plan.controller';
import { LessonPlansPrismaService } from './lesson-plans-prisma.service';
import { LessonPlansPrismaController } from './lesson-plans-prisma.controller';
import { DailyLogsPrismaService } from './daily-logs-prisma.service';
import { DailyLogsPrismaController } from './daily-logs-prisma.controller';
import { ClassDiariesPrismaService } from './class-diaries-prisma.service';
import { ClassDiariesPrismaController } from './class-diaries-prisma.controller';
import { RoomsPrismaService } from './rooms-prisma.service';
import { RoomsPrismaController } from './rooms-prisma.controller';
import { AcademicStructurePrismaService } from './academic-structure-prisma.service';
import { AcademicStructurePrismaController } from './academic-structure-prisma.controller';
import { AcademicSeriesPrismaService } from './academic-series-prisma.service';
import { AcademicSeriesPrismaController } from './academic-series-prisma.controller';
import { TeacherAcademicProfilePrismaService } from './teacher-academic-profile-prisma.service';
import { TeacherAcademicProfilePrismaController } from './teacher-academic-profile-prisma.controller';
import { TeachingAssignmentPrismaService } from './teaching-assignment-prisma.service';
import { TeachingAssignmentPrismaController } from './teaching-assignment-prisma.controller';
// Module 2 - Matériel & Fournitures Pédagogiques
import { PedagogicalMaterialsPrismaService } from './pedagogical-materials-prisma.service';
import { PedagogicalMaterialsPrismaController } from './pedagogical-materials-prisma.controller';
import { MaterialMovementsPrismaService } from './material-movements-prisma.service';
import { MaterialMovementsPrismaController } from './material-movements-prisma.controller';
import { TeacherMaterialAssignmentsPrismaService } from './teacher-material-assignments-prisma.service';
import { TeacherMaterialAssignmentsPrismaController } from './teacher-material-assignments-prisma.controller';
import { MaterialStocksPrismaService } from './material-stocks-prisma.service';
import { MaterialStocksPrismaController } from './material-stocks-prisma.controller';
import { AnnualTeacherSuppliesPrismaService } from './annual-teacher-supplies-prisma.service';
import { AnnualTeacherSuppliesPrismaController } from './annual-teacher-supplies-prisma.controller';
// Module 2 - Système de Workflow Pédagogique
import { PedagogicalDocumentService } from './services/pedagogical-document.service';
import { PedagogicalWorkflowService } from './services/pedagogical-workflow.service';
import { PedagogicalNotificationService } from './services/pedagogical-notification.service';
import { WeeklySemainierService } from './services/weekly-semainier.service';
import { PedagogyOrionService } from './services/pedagogy-orion.service';
import { PedagogicalTeacherController } from './controllers/pedagogical-teacher.controller';
import { PedagogicalDirectorController } from './controllers/pedagogical-director.controller';
import { PedagogyOrionController } from './controllers/pedagogy-orion.controller';
import { PedagogyKpiService } from './pedagogy-kpi.service';
import { PedagogyControlController } from './pedagogy-control.controller';
// ⭐ 2026-12-18 — Insertions enrichies partagées web↔mobile (parité rigoureuse)
import { PedagogyInsertionsController } from './pedagogy-insertions.controller';
import { OrionPedagogyAdvancedService } from './orion-pedagogy-advanced.service';
import { OrionPedagogyAdvancedController } from './orion-pedagogy-advanced.controller';
import { PedagogyOrionEngineService } from './services/pedagogy-orion-engine.service';
import { PedagogicalAuditService } from './services/pedagogical-audit.service';
import { PedagogicalSignatureService } from './services/pedagogical-signature.service';
import { GlobalLibraryPrismaService } from './global-library-prisma.service';
import { GlobalLibraryPrismaController } from './global-library-prisma.controller';
// Module 2 - IA Pédagogique (Sara Compose Engine)
import { IaPrismaService } from './ia-prisma.service';
import { IaPrismaController } from './ia-prisma.controller';

// Module 2 - Notifications email aux enseignants (PEDAGOGIE)
import { PedagogyNotificationService } from './pedagogy-notification.service';
import { PedagogyNotificationController } from './pedagogy-notification.controller';
import { PedagogyPdfDocumentService } from './pedagogy-pdf-document';


import { StorageService } from '../common/services/storage.service';

// Module 2 - Espace Pédagogique Enseignant + Contrôle Direction
import { PedagogicalSpaceService } from './pedagogical-space.service';
import { PedagogicalSpaceController } from './pedagogical-space.controller';
import { FicheVisionExtractionService } from './fiche-vision-extraction.service';

// Module 2 - Suivi des retours de matériel pédagogique (refonte 2026-08-20)
import { MaterialReturnsService } from './material-returns.service';
import { MaterialReturnsController } from './material-returns.controller';

// Module 2 - SaisieMaster Evaluations (notes/évaluations)
import { SaisieMasterService } from './saisiemaster.service';
import { SaisieMasterController } from './saisiemaster.controller';

// ⭐ Bilingual structure service — auto-création de la structure EN (Nursery/Primary)
import { BilingualStructureService } from '../bilingual-structure/bilingual-structure.service';
// ⭐ 2026-09-16 — Cachets/signatures automatiques sur les cahiers journaux
import { SettingsModule } from '../settings/settings.module';

@Module({
  imports: [DatabaseModule, CommunicationModule, SettingsModule],
  controllers: [
    PedagogyInsertionsController,
    SubjectsPrismaController,
    TeachersPrismaController,
    PedagogyPrismaController,
    TimetablesPrismaController,
    LessonPlansPrismaController,
    DailyLogsPrismaController,
    ClassDiariesPrismaController,
    RoomsPrismaController,
    AcademicStructurePrismaController,
    AcademicSeriesPrismaController,
    TeacherAcademicProfilePrismaController,
    TeachingAssignmentPrismaController,
    // Module 2 - Matériel & Fournitures Pédagogiques
    PedagogicalMaterialsPrismaController,
    MaterialMovementsPrismaController,
    TeacherMaterialAssignmentsPrismaController,
    MaterialStocksPrismaController,
    AnnualTeacherSuppliesPrismaController,
    // Module 2 - Workflow Pédagogique
    PedagogicalTeacherController,
    PedagogicalDirectorController,
    PedagogyOrionController,
    PedagogyControlController,
    OrionPedagogyAdvancedController,
    GlobalLibraryPrismaController,
    // Module 2 - IA Pédagogique (Sara Compose Engine)
    IaPrismaController,
    // Module 2 - Notifications email aux enseignants
    PedagogyNotificationController,
    // Module 2 - Espace Pédagogique Enseignant + Contrôle Direction
    PedagogicalSpaceController,
    // Module 2 - Suivi des retours de matériel pédagogique
    MaterialReturnsController,
    // Module 2 - SaisieMaster Evaluations
    SaisieMasterController,
    // ⭐ Planification pédagogique annuelle
    AnnualPlanController,
    // ⭐ Planification pédagogique mensuelle (auto-proposition + édition enseignant)
    MonthlyPlanController,
  ],
  providers: [
    // StorageService fourni par CommonModule (singleton global)
    // Module 2 - Espace Pédagogique Enseignant + Contrôle Direction
    PedagogicalSpaceService,
    // ⭐ 2026-10-16 — Extraction IA des fiches pédagogiques depuis des captures
    //    (modèles vision NVIDIA — build.nvidia.com)
    FicheVisionExtractionService,
    SubjectsPrismaService,
    TeachersPrismaService,
    PedagogyPrismaService,
    TimetablesPrismaService,
    LessonPlansPrismaService,
    DailyLogsPrismaService,
    ClassDiariesPrismaService,
    RoomsPrismaService,
    AcademicStructurePrismaService,
    AcademicSeriesPrismaService,
    TeacherAcademicProfilePrismaService,
    TeachingAssignmentPrismaService,
    // Module 2 - Matériel & Fournitures Pédagogiques
    PedagogicalMaterialsPrismaService,
    MaterialMovementsPrismaService,
    TeacherMaterialAssignmentsPrismaService,
    MaterialStocksPrismaService,
    AnnualTeacherSuppliesPrismaService,
    // Module 2 - Workflow Pédagogique
    PedagogicalDocumentService,
    PedagogicalWorkflowService,
    PedagogicalNotificationService,
    WeeklySemainierService,
    PedagogyOrionService,
    PedagogyKpiService,
    OrionPedagogyAdvancedService,
    PedagogyOrionEngineService,
    PedagogicalAuditService,
    PedagogicalSignatureService,
    GlobalLibraryPrismaService,
    // Module 2 - IA Pédagogique (Sara Compose Engine)
    IaPrismaService,
    // Module 2 - Notifications email aux enseignants
    PedagogyNotificationService,
    PedagogyPdfDocumentService,
    // Module 2 - SaisieMaster Evaluations
    SaisieMasterService,
    // Module 2 - Suivi des retours de matériel pédagogique
    MaterialReturnsService,
    // ⭐ PuppeteerPoolService pour les exports PDF (registre d'appel, cahier journal)
    PuppeteerPoolService,
    // ⭐ Planification pédagogique annuelle
    AnnualPlanService,
    // ⭐ Planification pédagogique mensuelle
    MonthlyPlanService,
    // ⭐ Bilingual structure service — auto-création de la structure EN
    BilingualStructureService,
  ],
  exports: [
    // StorageService fourni par CommonModule
    SubjectsPrismaService,
    TeachersPrismaService,
    PedagogyPrismaService,
    TimetablesPrismaService,
    LessonPlansPrismaService,
    DailyLogsPrismaService,
    ClassDiariesPrismaService,
    RoomsPrismaService,
    AcademicStructurePrismaService,
    AcademicSeriesPrismaService,
    TeacherAcademicProfilePrismaService,
    TeachingAssignmentPrismaService,
    // Module 2 - Matériel & Fournitures Pédagogiques
    PedagogicalMaterialsPrismaService,
    MaterialMovementsPrismaService,
    TeacherMaterialAssignmentsPrismaService,
    MaterialStocksPrismaService,
    AnnualTeacherSuppliesPrismaService,
    // Module 2 - Workflow Pédagogique
    PedagogicalDocumentService,
    PedagogicalWorkflowService,
    PedagogicalNotificationService,
    WeeklySemainierService,
    PedagogyOrionService,
    PedagogyKpiService,
    OrionPedagogyAdvancedService,
    PedagogyOrionEngineService,
    PedagogicalAuditService,
    PedagogicalSignatureService,
    GlobalLibraryPrismaService,
    // Module 2 - IA Pédagogique (Sara Compose Engine)
    IaPrismaService,
    // Module 2 - Notifications email aux enseignants
    PedagogyNotificationService,
  ],
})

export class PedagogyModule {}
