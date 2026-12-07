import { Module } from '@nestjs/common';
import { SettingsController } from './settings.controller';
import { GeneralSettingsService } from './services/general-settings.service';
import { FeatureFlagsService } from './services/feature-flags.service';
import { SecuritySettingsService } from './services/security-settings.service';
import { OrionSettingsService } from './services/orion-settings.service';
import { AtlasSettingsService } from './services/atlas-settings.service';
import { OfflineSyncSettingsService } from './services/offline-sync-settings.service';
import { SettingsHistoryService } from './services/settings-history.service';
import { AdministrativeSealsService } from './services/administrative-seals.service';
import { ElectronicSignaturesService } from './services/electronic-signatures.service';
import { SealGenerationService } from './services/seal-generation.service';
import { PedagogicalStructureService } from './services/pedagogical-structure.service';
import { BilingualSettingsService } from './services/bilingual-settings.service';
import { CommunicationSettingsService } from './services/communication-settings.service';
import { AcademicYearSettingsService } from './services/academic-year-settings.service';
import { AcademicPeriodSettingsService } from './services/academic-period-settings.service';
import { AcademicPeriodRolloverService } from './services/academic-period-rollover.service';
import { SchoolCalendarConfigService } from './services/school-calendar-config.service';
import { EducationStructureService } from './services/education-structure.service';
import { RolesPermissionsService } from './services/roles-permissions.service';
import { RolesPermissionsBootstrapService } from './services/roles-permissions-bootstrap.service';
import { BillingSettingsService } from './services/billing-settings.service';
import { IdentityProfileService } from './services/identity-profile.service';
// ⭐ 2026-11-13 — Identité du niveau secondaire (écoles combinées)
import { LevelIdentityService } from './services/level-identity.service';
// ⭐ 2026-11-23 — Palette du site institutionnel dérivée automatiquement du logo
import { LogoPaletteService } from './services/logo-palette.service';
import { StampsSignaturesService } from './services/stamps-signatures.service';
// ⭐ 2026-09-16 — Cachets/signatures automatiques sur les documents (bulletins,
//    cahiers journaux, reçus) — même moteur de génération que RH > Administration
import { DocumentSealsService } from './services/document-seals.service';
import { SignatureTokenService } from './services/signature-token.service';
import { GeolocationService } from '../hr/geolocation.service';
import { DatabaseModule } from '../database/database.module';
import { OrionModule } from '../orion/orion.module';
import { TenantFeaturesModule } from '../tenant-features/tenant-features.module';
import { PermissionGuard } from '../common/guards/permission.guard';
import { CommunicationModule } from '../communication/communication.module';
import { BilingualStructureService } from '../bilingual-structure/bilingual-structure.service';
// ⭐ WhatsApp Cloud — onglet Paramètres → WhatsApp (CDC YEHI OR Tech §4)
import { WhatsappSettingsService } from './services/whatsapp-settings.service';
import { WhatsappSettingsController, PublicWhatsappPlansController } from './whatsapp-settings.controller';
import { FeexPayService } from '../billing/services/feexpay.service';
// ⭐ 2026-12-07 — paiement EN LIGNE FedaPay de l'abonnement WhatsApp (même
// passerelle que le sign-up) : FedaPayService est exporté par BillingModule
// (aucun cycle : aucun module importé par BillingModule n'importe SettingsModule).
import { BillingModule } from '../billing/billing.module';
import { CredentialEncryptionService } from '../common/services/credential-encryption.service';
import { ConfigService } from '@nestjs/config';
import { PrismaService } from '../database/prisma.service';

/**
 * Module Paramètres — Centre de contrôle stratégique d'Academia Helm
 * 
 * Ce module centralise toutes les configurations de l'application :
 * - Paramètres généraux & identité
 * - Structure pédagogique (niveaux, cycles, séries)
 * - Option bilingue
 * - Feature flags (modules & fonctionnalités)
 * - Communication (SMS, Email, WhatsApp)
 * - Années scolaires
 * - Rôles & permissions
 * - Paramètres de sécurité & conformité
 * - Paramètres ORION (IA de pilotage)
 * - Paramètres ATLAS (Chatbot IA)
 * - Paramètres de synchronisation offline
 * - Cachets administratifs & signatures électroniques
 * - Historique & audit
 */
@Module({
  imports: [DatabaseModule, OrionModule, TenantFeaturesModule, CommunicationModule, BillingModule],
  controllers: [SettingsController, WhatsappSettingsController, PublicWhatsappPlansController],
  providers: [
    PermissionGuard,
    GeneralSettingsService,
    PedagogicalStructureService,
    BilingualSettingsService,
    BilingualStructureService,
    FeatureFlagsService,
    CommunicationSettingsService,
    AcademicYearSettingsService,
    AcademicPeriodSettingsService,
    // Cron job d'auto-bascule des trimestres (tourne chaque jour à 2h05)
    AcademicPeriodRolloverService,
    // Configuration du calendrier scolaire par tenant (règles paramétrables)
    SchoolCalendarConfigService,
    EducationStructureService,
    RolesPermissionsService,
    RolesPermissionsBootstrapService,
    BillingSettingsService,
    IdentityProfileService,
    LevelIdentityService,
    LogoPaletteService,
    StampsSignaturesService,
    SignatureTokenService,
    GeolocationService,
    SecuritySettingsService,
    OrionSettingsService,
    AtlasSettingsService,
    OfflineSyncSettingsService,
    SettingsHistoryService,
    AdministrativeSealsService,
    ElectronicSignaturesService,
    SealGenerationService,
    DocumentSealsService,
    // ⭐ WhatsApp Cloud (CDC §4) + paiement FeexPay des plans (factory : non exporté par BillingModule)
    WhatsappSettingsService,
    {
      provide: FeexPayService,
      inject: [ConfigService, PrismaService, CredentialEncryptionService],
      useFactory: (config: ConfigService, prisma: PrismaService, enc: CredentialEncryptionService) =>
        new FeexPayService(config, prisma, enc),
    },
  ],
  exports: [
    RolesPermissionsBootstrapService,
    GeneralSettingsService,
    PedagogicalStructureService,
    BilingualSettingsService,
    FeatureFlagsService,
    CommunicationSettingsService,
    AcademicYearSettingsService,
    AcademicPeriodSettingsService,
    AcademicPeriodRolloverService,
    SchoolCalendarConfigService,
    EducationStructureService,
    RolesPermissionsService,
    BillingSettingsService,
    IdentityProfileService,
    LevelIdentityService,
    StampsSignaturesService,
    SignatureTokenService,
    GeolocationService,
    SecuritySettingsService,
    OrionSettingsService,
    AtlasSettingsService,
    OfflineSyncSettingsService,
    SettingsHistoryService,
    AdministrativeSealsService,
    ElectronicSignaturesService,
    SealGenerationService,
    DocumentSealsService,
    // ⭐ WhatsApp Cloud (CDC §4) — service exposé pour d'éventuels modules internes
    WhatsappSettingsService,
  ],
})
export class SettingsModule {}

