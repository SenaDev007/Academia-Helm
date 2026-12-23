import { prismaCreateDefaults, prismaUpdateDefaults } from '../../common/utils/prisma-helpers';
import { Injectable, BadRequestException, NotFoundException, Optional } from '@nestjs/common';
import { PrismaService } from '../../database/prisma.service';
import { SettingsHistoryService } from './settings-history.service';
import { CacheService } from '../../common/services/cache.service';
// ⭐ 2026-11-23 — Palette du site institutionnel dérivée du logo (auto)
import { LogoPaletteService } from './logo-palette.service';

/**
 * ============================================================================
 * SERVICE IDENTITÉ ÉTABLISSEMENT — SOURCE LÉGALE DE VÉRITÉ
 * ============================================================================
 *
 * Ce service gère l'identité institutionnelle versionnée de chaque tenant.
 * Cachets et signatures : gérés par niveau dans StampsSignaturesService (tenant_stamps / tenant_signatures).
 * Pour les documents, utiliser le niveau sélectionné (maternelle, primaire, secondaire) pour récupérer cachets/signatures du niveau.
 *
 * RÈGLES MÉTIER :
 * - Chaque modification crée une NOUVELLE VERSION (pas de mise à jour en place)
 * - Un seul profil actif par tenant à tout moment
 * - Les anciennes versions sont conservées pour validité légale des documents
 * - Aucune suppression physique (soft delete uniquement)
 * - Audit log obligatoire sur toutes les opérations
 */
@Injectable()
export class IdentityProfileService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly historyService: SettingsHistoryService,
    private readonly cacheService: CacheService,
    // ⭐ 2026-11-23 — Palette du site dérivée du logo : @Optional car ce service
    //    est aussi instancié dans des contextes de test sans LogoPaletteService.
    @Optional() private readonly logoPaletteService?: LogoPaletteService,
  ) {}

  /**
   * ⭐ FIX CAPACITÉ — invalide le cache du profil actif (appelé par TOUTES les
   * mutations : createNewVersion, activateVersion, updateVisuals y passent).
   */
  private async invalidateIdentityCache(tenantId: string): Promise<void> {
    try {
      await this.cacheService.invalidate(`settings:identity:${tenantId}`);
    } catch {
      // non critique
    }
  }

  /**
   * Récupère le profil d'identité actif du tenant
   *
   * ⭐ FIX CAPACITÉ (estimation 20/50/100 écoles) — cache 45 s par tenant :
   * appelé par CHAQUE utilisateur au chargement (dashboard + documents).
   * Quand une école entière se connecte, seul le PREMIER paie la requête DB —
   * les 19 autres servent le cache. Invalidé sur toute mutation (cf. ci-dessous).
   */
  async getActiveProfile(tenantId: string) {
    const cacheKey = `settings:identity:${tenantId}`;
    try {
      const cached = await this.cacheService.get<any>(cacheKey);
      if (cached) {
        return cached;
      }
    } catch {
      // Cache indisponible → comportement précédent
    }

    const profile = await this.prisma.tenantIdentityProfile.findFirst({
      where: { tenantId, isActive: true },
      // ⭐ 2026-12-23 — résolution DÉTERMINISTE : si plusieurs profils sont
      //    actifs (dérive historique), la version la plus HAUTE gagne — fin
      //    du retour arbitraire (pratique : première version uploadée =
      //    ancien logo affiché dans le guide des parents et les documents).
      orderBy: { version: 'desc' },
    });

    if (!profile) {
      return null;
    }

    const formatted = this.formatProfile(profile);
    try {
      await this.cacheService.set(cacheKey, formatted, 45 * 1000);
    } catch {
      // non critique
    }
    return formatted;
  }

  /**
   * Récupère un profil par son ID
   */
  async getProfileById(tenantId: string, profileId: string) {
    const profile = await this.prisma.tenantIdentityProfile.findFirst({
      where: { id: profileId, tenantId },
    });

    if (!profile) {
      throw new NotFoundException('Profil d\'identité non trouvé');
    }

    return this.formatProfile(profile);
  }

  /**
   * Récupère l'historique complet des versions
   */
  async getVersionHistory(tenantId: string, options?: { limit?: number; offset?: number }) {
    const limit = options?.limit || 50;
    const offset = options?.offset || 0;

    const [profiles, total] = await Promise.all([
      this.prisma.tenantIdentityProfile.findMany({
        where: { tenantId },
        orderBy: { version: 'desc' },
        take: limit,
        skip: offset,
      }),
      this.prisma.tenantIdentityProfile.count({ where: { tenantId } }),
    ]);

    return {
      versions: profiles.map(p => this.formatProfile(p)),
      total,
      limit,
      offset,
    };
  }

  /**
   * Crée une nouvelle version du profil d'identité
   * Ceci désactive automatiquement la version précédente
   */
  async createNewVersion(
    tenantId: string,
    data: CreateIdentityProfileDto,
    userId: string,
    changeReason?: string,
    ipAddress?: string,
    userAgent?: string,
  ) {
    if (!tenantId || typeof tenantId !== 'string') {
      throw new BadRequestException('Contexte tenant manquant (tenant_id requis).');
    }
    const now = new Date();

    // Récupérer la version actuelle pour incrémenter
    const currentVersion = await this.prisma.tenantIdentityProfile.findFirst({
      where: { tenantId },
      orderBy: { version: 'desc' },
    });

    const nextVersion = (currentVersion?.version || 0) + 1;

    // Transaction : désactiver l'ancienne, créer la nouvelle
    // logoUrl en base64 peut être lourd → dépasse souvent le timeout Prisma par défaut (5 s).
    const newProfile = await this.prisma.$transaction(
      async (tx) => {
        // Désactiver l'ancienne version active
        if (currentVersion?.isActive) {
          await tx.tenantIdentityProfile.update({
            where: { id: currentVersion.id },
            data: {
        ...prismaUpdateDefaults(),
              isActive: false,
              deactivatedAt: now,
              deactivatedBy: userId,
            },
          });
        }
        // ⭐ 2026-12-23 — ACTIVER = UN SEUL profil actif : les anciennes
        //    versions encore isActive (dérive historique — la désactivation
        //    ne visait que la DERNIÈRE version) sont toutes désactivées ici,
        //    sinon findFirst(isActive) restait ambigu (ancien logo servi).
        await tx.tenantIdentityProfile.updateMany({
          where: { tenantId, isActive: true, version: { lt: nextVersion } },
          data: {
            isActive: false,
            deactivatedAt: now,
            deactivatedBy: userId,
          },
        });

        // Tous les champs du formulaire sont persistés en base (schéma TenantIdentityProfile)
        const foundationDate =
          data.foundationDate != null && String(data.foundationDate).trim() !== ''
            ? new Date(data.foundationDate)
            : null;
        const opt = (v: string | null | undefined) => (v != null && String(v).trim() !== '' ? String(v).trim() : null);
        const reqStr = (v: string | null | undefined, def: string) =>
          (v != null && String(v).trim() !== '' ? String(v).trim() : null) ?? def;

        const createData = {
          tenant: { connect: { id: tenantId } },
          version: nextVersion,
          isActive: true,
          // Identité juridique
          schoolName: reqStr(data.schoolName, currentVersion?.schoolName ?? 'Établissement'),
          schoolAcronym: opt(data.schoolAcronym),
          schoolType: reqStr(data.schoolType, 'PRIVEE'),
          authorizationNumber: opt(data.authorizationNumber),
          foundationDate,
          slogan: opt(data.slogan),
          // Localisation
          address: opt(data.address),
          city: opt(data.city),
          department: opt(data.department),
          country: reqStr(data.country, 'BJ'),
          postalCode: opt(data.postalCode),
          // Contacts
          phonePrimary: opt(data.phonePrimary),
          phoneSecondary: opt(data.phoneSecondary),
          whatsapp: opt(data.whatsapp),
          email: opt(data.email),
          website: opt(data.website),
          // Paramètres régionaux
          currency: reqStr(data.currency, 'XOF'),
          timezone: reqStr(data.timezone, 'Africa/Porto-Novo'),
          // Visuels officiels
          logoUrl: opt(data.logoUrl),
          stampUrl: null,
          directorSignatureUrl: null,
          // Métadonnées
          createdBy: userId,
          activatedAt: now,
          activatedBy: userId,
          changeReason: (changeReason && String(changeReason).trim()) || 'Nouvelle version créée',
        };

        const created = await tx.tenantIdentityProfile.create({
          data: { ...prismaCreateDefaults(), ...createData },
        });

        return created;
      },
      {
        maxWait: 15_000,
        timeout: 60_000,
      },
    );

    // Audit log : tous les champs identité enregistrés en historique (newProfile = ligne créée en base)
    const oldP = currentVersion ?? null;
    const toChange = (getOld: (p: NonNullable<typeof oldP>) => unknown, getNew: (p: typeof newProfile) => unknown) => ({
      old: oldP ? getOld(oldP) : null,
      new: getNew(newProfile) ?? null,
    });
    // settingId = null : l'identité est en TenantIdentityProfile, pas dans TenantSetting (FK settingId → TenantSetting)
    await this.historyService.logSettingChange(
      tenantId,
      null,
      'identity.profile',
      'identity',
      {
        version: toChange((p) => p.version, (p) => p.version),
        schoolName: toChange((p) => p.schoolName, (p) => p.schoolName),
        schoolAcronym: toChange((p) => p.schoolAcronym, (p) => p.schoolAcronym),
        schoolType: toChange((p) => p.schoolType, (p) => p.schoolType),
        authorizationNumber: toChange((p) => p.authorizationNumber, (p) => p.authorizationNumber),
        foundationDate: toChange((p) => p.foundationDate, (p) => p.foundationDate),
        slogan: toChange((p) => p.slogan, (p) => p.slogan),
        address: toChange((p) => p.address, (p) => p.address),
        city: toChange((p) => p.city, (p) => p.city),
        department: toChange((p) => p.department, (p) => p.department),
        country: toChange((p) => p.country, (p) => p.country),
        postalCode: toChange((p) => p.postalCode, (p) => p.postalCode),
        phonePrimary: toChange((p) => p.phonePrimary, (p) => p.phonePrimary),
        phoneSecondary: toChange((p) => p.phoneSecondary, (p) => p.phoneSecondary),
        whatsapp: toChange((p) => (p as any).whatsapp, (p) => (p as any).whatsapp),
        email: toChange((p) => p.email, (p) => p.email),
        website: toChange((p) => p.website, (p) => p.website),
        currency: toChange((p) => p.currency, (p) => p.currency),
        timezone: toChange((p) => p.timezone, (p) => p.timezone),
        logoUrl: toChange((p) => p.logoUrl, (p) => p.logoUrl),
        stampUrl: toChange((p) => p.stampUrl, (p) => p.stampUrl),
        directorSignatureUrl: toChange((p) => p.directorSignatureUrl, (p) => p.directorSignatureUrl),
        changeReason: toChange((p) => p.changeReason, (p) => p.changeReason),
      },
      userId,
      ipAddress,
      userAgent,
    );

    // Synchroniser avec SchoolSettings pour rétrocompatibilité
    await this.syncToSchoolSettings(tenantId, newProfile);

    // ⭐ FIX CAPACITÉ — le profil actif vient de changer → purge immédiate du cache
    await this.invalidateIdentityCache(tenantId);

    // ⭐ 2026-11-23 — PALETTE DU SITE INSTITUTIONNEL DÉRIVÉE DU LOGO (demande
    //    promoteur) : chaque enregistrement du logo (formulaire Identité ou
    //    updateVisuals) recalcule automatiquement les couleurs du site du
    //    sous-domaine (tenant_websites.logoPalette — fallback du CMS, la
    //    palette Helm par défaut restant le plancher). Fire-and-forget :
    //    l'enregistrement de l'identité ne doit JAMAIS échouer pour un souci
    //    de palette (logo illisible, sharp indisponible…).
    if (this.logoPaletteService && newProfile.logoUrl) {
      this.logoPaletteService.extractAndApplyLogoPalette(tenantId).catch((paletteErr: any) => {
        // silencieux — Log côté service
        void paletteErr;
      });
    } else if (this.logoPaletteService && !newProfile.logoUrl) {
      // Logo retiré → palette auto remise à null (retour palette Helm par défaut)
      this.logoPaletteService.extractAndApplyLogoPalette(tenantId).catch(() => { /* silencieux */ });
    }

    return this.formatProfile(newProfile);
  }

  /**
   * Active une version précédente (restauration)
   * Ceci crée une COPIE de l'ancienne version comme nouvelle version active
   */
  async activateVersion(
    tenantId: string,
    profileId: string,
    userId: string,
    reason?: string,
    ipAddress?: string,
    userAgent?: string,
  ) {
    const profileToActivate = await this.prisma.tenantIdentityProfile.findFirst({
      where: { id: profileId, tenantId },
    });

    if (!profileToActivate) {
      throw new NotFoundException('Version non trouvée');
    }

    if (profileToActivate.isActive) {
      throw new BadRequestException('Cette version est déjà active');
    }

    // Créer une nouvelle version basée sur l'ancienne (restauration)
    const restoredProfile = await this.createNewVersion(
      tenantId,
      {
        schoolName: profileToActivate.schoolName,
        schoolAcronym: profileToActivate.schoolAcronym,
        schoolType: profileToActivate.schoolType,
        authorizationNumber: profileToActivate.authorizationNumber,
        foundationDate: profileToActivate.foundationDate?.toISOString(),
        slogan: profileToActivate.slogan,
        address: profileToActivate.address,
        city: profileToActivate.city,
        department: profileToActivate.department,
        country: profileToActivate.country,
        postalCode: profileToActivate.postalCode,
        phonePrimary: profileToActivate.phonePrimary,
        phoneSecondary: profileToActivate.phoneSecondary,
        whatsapp: (profileToActivate as any).whatsapp,
        email: profileToActivate.email,
        website: profileToActivate.website,
        currency: profileToActivate.currency,
        timezone: profileToActivate.timezone,
        logoUrl: profileToActivate.logoUrl,
        stampUrl: profileToActivate.stampUrl,
        directorSignatureUrl: profileToActivate.directorSignatureUrl,
      },
      userId,
      reason || `Restauration de la version ${profileToActivate.version}`,
      ipAddress,
      userAgent,
    );

    return restoredProfile;
  }

  /**
   * Met à jour les URLs des fichiers uploadés
   * Ceci crée une nouvelle version
   */
  async updateVisuals(
    tenantId: string,
    data: { logoUrl?: string; stampUrl?: string; directorSignatureUrl?: string },
    userId: string,
    ipAddress?: string,
    userAgent?: string,
  ) {
    const current = await this.getActiveProfile(tenantId);

    if (!current) {
      throw new NotFoundException('Aucun profil d\'identité actif');
    }

    // Créer une nouvelle version avec les visuels mis à jour
    return this.createNewVersion(
      tenantId,
      {
        ...current,
        logoUrl: data.logoUrl !== undefined ? data.logoUrl : current.logoUrl,
        stampUrl: null,
        directorSignatureUrl: null,
      },
      userId,
      'Mise à jour des visuels officiels',
      ipAddress,
      userAgent,
    );
  }

  /**
   * Compare deux versions
   */
  async compareVersions(tenantId: string, versionA: number, versionB: number) {
    const [profileA, profileB] = await Promise.all([
      this.prisma.tenantIdentityProfile.findFirst({
        where: { tenantId, version: versionA },
      }),
      this.prisma.tenantIdentityProfile.findFirst({
        where: { tenantId, version: versionB },
      }),
    ]);

    if (!profileA || !profileB) {
      throw new NotFoundException('Une ou plusieurs versions non trouvées');
    }

    const fieldsToCompare = [
      'schoolName', 'schoolAcronym', 'schoolType', 'authorizationNumber',
      'foundationDate', 'slogan', 'address', 'city', 'department', 'country',
      'postalCode', 'phonePrimary', 'phoneSecondary', 'whatsapp', 'email', 'website',
      'currency', 'timezone', 'logoUrl', 'stampUrl', 'directorSignatureUrl',
    ];

    const differences: Array<{ field: string; versionA: any; versionB: any }> = [];

    for (const field of fieldsToCompare) {
      const valueA = profileA[field];
      const valueB = profileB[field];
      if (JSON.stringify(valueA) !== JSON.stringify(valueB)) {
        differences.push({ field, versionA: valueA, versionB: valueB });
      }
    }

    return {
      versionA: this.formatProfile(profileA),
      versionB: this.formatProfile(profileB),
      differences,
      totalDifferences: differences.length,
    };
  }

  /**
   * Récupère le profil valide à une date donnée
   * Utile pour les documents historiques
   */
  async getProfileAtDate(tenantId: string, date: Date) {
    const profile = await this.prisma.tenantIdentityProfile.findFirst({
      where: {
        tenantId,
        createdAt: { lte: date },
        OR: [
          { isActive: true },
          { deactivatedAt: { gte: date } },
        ],
      },
      orderBy: { version: 'desc' },
    });

    if (!profile) {
      return null;
    }

    return this.formatProfile(profile);
  }

  /**
   * Génère un aperçu document officiel avec les données d'identité
   */
  async generateDocumentPreview(tenantId: string) {
    const profile = await this.getActiveProfile(tenantId);

    if (!profile) {
      throw new NotFoundException('Aucun profil d\'identité configuré');
    }

    return {
      header: {
        logo: profile.logoUrl,
        schoolName: profile.schoolName,
        acronym: profile.schoolAcronym,
        type: profile.schoolType,
        slogan: profile.slogan,
      },
      contact: {
        address: profile.address,
        city: profile.city,
        department: profile.department,
        country: profile.country,
        phone: profile.phonePrimary,
        email: profile.email,
        website: profile.website,
      },
      legal: {
        authorizationNumber: profile.authorizationNumber,
        foundationDate: profile.foundationDate,
      },
      footer: {
        stamp: null,
        signature: null,
        currency: profile.currency,
        timezone: profile.timezone,
      },
      metadata: {
        version: profile.version,
        generatedAt: new Date(),
      },
    };
  }

  /**
   * Synchronise les données vers SchoolSettings pour rétrocompatibilité
   */
  private async syncToSchoolSettings(tenantId: string, profile: any) {
    await this.prisma.schoolSettings.upsert({
      where: { tenantId },
      create: {
        ...prismaCreateDefaults(),
        tenantId,
        schoolName: profile.schoolName,
        abbreviation: profile.schoolAcronym,
        establishmentType: profile.schoolType,
        authorizationNumber: profile.authorizationNumber,
        foundingDate: profile.foundationDate,
        slogan: profile.slogan,
        address: profile.address,
        city: profile.city,
        department: profile.department,
        country: profile.country,
        postalCode: profile.postalCode,
        phone: profile.phonePrimary,
        secondaryPhone: profile.phoneSecondary,
        whatsapp: (profile as any).whatsapp,
        email: profile.email,
        website: profile.website,
        currency: profile.currency,
        timezone: profile.timezone,
        logoUrl: profile.logoUrl,
        sealUrl: null,
        signatureUrl: null,
        version: profile.version,
      },
      update: {
        ...prismaUpdateDefaults(),
        schoolName: profile.schoolName,
        abbreviation: profile.schoolAcronym,
        establishmentType: profile.schoolType,
        authorizationNumber: profile.authorizationNumber,
        foundingDate: profile.foundationDate,
        slogan: profile.slogan,
        address: profile.address,
        city: profile.city,
        department: profile.department,
        country: profile.country,
        postalCode: profile.postalCode,
        phone: profile.phonePrimary,
        secondaryPhone: profile.phoneSecondary,
        whatsapp: (profile as any).whatsapp,
        email: profile.email,
        website: profile.website,
        currency: profile.currency,
        timezone: profile.timezone,
        logoUrl: profile.logoUrl,
        sealUrl: null,
        signatureUrl: null,
        version: profile.version,
      },
    });
  }

  /**
   * Formate un profil pour l'API
   *
   * ⭐ P1.2 — Inclut tous les champs card* et maternelle* pour que les modals
   *    (CardDesignTab, StudentIdCardsSection) puissent précharger les valeurs
   *    existantes. Avant, ces champs étaient stripés → l'UI affichait toujours
   *    les valeurs par défaut même après sauvegarde.
   */
  private formatProfile(profile: any) {
    return {
      id: profile.id,
      tenantId: profile.tenantId,
      version: profile.version,
      isActive: profile.isActive,
      schoolName: profile.schoolName,
      schoolAcronym: profile.schoolAcronym,
      schoolType: profile.schoolType,
      authorizationNumber: profile.authorizationNumber,
      foundationDate: profile.foundationDate,
      slogan: profile.slogan,
      address: profile.address,
      city: profile.city,
      department: profile.department,
      country: profile.country,
      postalCode: profile.postalCode,
      phonePrimary: profile.phonePrimary,
      phoneSecondary: profile.phoneSecondary,
      whatsapp: (profile as any).whatsapp,
      email: profile.email,
      website: profile.website,
      currency: profile.currency,
      timezone: profile.timezone,
      logoUrl: profile.logoUrl,
      // ⭐ 2026-11-27 — vraies valeurs (étaient codées null) : cachet +
      //    signature du directeur du profil d'identité (fallbacks des
      //    cachets/signatures par niveau de RH > Administration).
      stampUrl: (profile as any).stampUrl ?? null,
      directorSignatureUrl: (profile as any).directorSignatureUrl ?? null,
      // ⭐ Champs Maternelle (heures de sortie)
      maternellePickupMorning: profile.maternellePickupMorning ?? null,
      maternellePickupAfternoon: profile.maternellePickupAfternoon ?? null,
      maternelleSingleExit: profile.maternelleSingleExit ?? false,
      maternelleSingleExitTime: profile.maternelleSingleExitTime ?? null,
      // ⭐ Champs Carte scolaire — Phase 1 (11 champs)
      cardPrimaryColor: profile.cardPrimaryColor ?? '#0A2A5E',
      // ⭐ 2026-11-27 — palette de marque automatique (logo/CMS) : true par
      //    défaut ; false → couleurs manuelles cardPrimaryColor/Secondary.
      cardUseBrandPalette: (profile as any).cardUseBrandPalette ?? true,
      cardSecondaryColor: profile.cardSecondaryColor ?? '#1E40AF',
      cardShowQRCode: profile.cardShowQRCode ?? true,
      cardShowPhoto: profile.cardShowPhoto ?? true,
      cardShowGuardian: profile.cardShowGuardian ?? true,
      cardShowEmergencyCall: profile.cardShowEmergencyCall ?? false,
      cardShowSchoolAddress: profile.cardShowSchoolAddress ?? true,
      cardConditionsText: profile.cardConditionsText ?? null,
      // ⭐ Champs Carte scolaire — Phase 5 (19 champs qui étaient stripés avant)
      cardSecondaryColor: profile.cardSecondaryColor ?? '#1E40AF',
      cardShowBarcode: profile.cardShowBarcode ?? false,
      cardFooterText: profile.cardFooterText ?? null,
      cardFontFamily: profile.cardFontFamily ?? 'Inter',
      cardFontSizeScale: profile.cardFontSizeScale ?? 'M',
      cardStudentNameStyle: profile.cardStudentNameStyle ?? 'NORMAL',
      cardPhotoPosition: profile.cardPhotoPosition ?? 'LEFT',
      cardPhotoSize: profile.cardPhotoSize ?? 'M',
      cardPhotoShape: profile.cardPhotoShape ?? 'CIRCLE',
      cardHeaderStyle: profile.cardHeaderStyle ?? 'CLASSIC',
      cardLogoPosition: profile.cardLogoPosition ?? 'LEFT',
      cardLogoSize: profile.cardLogoSize ?? 'M',
      cardShowMatricule: profile.cardShowMatricule ?? true,
      cardShowBirthInfo: profile.cardShowBirthInfo ?? false,
      cardShowGender: profile.cardShowGender ?? false,
      cardShowLevel: profile.cardShowLevel ?? true,
      cardQrPosition: profile.cardQrPosition ?? 'BOTTOM_RIGHT',
      cardQrSize: profile.cardQrSize ?? 'M',
      cardQrWithLogo: profile.cardQrWithLogo ?? false,
      // Audit
      createdBy: profile.createdBy,
      createdAt: profile.createdAt,
      activatedAt: profile.activatedAt,
      activatedBy: profile.activatedBy,
      deactivatedAt: profile.deactivatedAt,
      changeReason: profile.changeReason,
    };
  }
}

// DTO pour la création d'un profil
interface CreateIdentityProfileDto {
  schoolName: string;
  schoolAcronym?: string;
  schoolType?: string;
  authorizationNumber?: string;
  foundationDate?: string;
  slogan?: string;
  address?: string;
  city?: string;
  department?: string;
  country?: string;
  postalCode?: string;
  phonePrimary?: string;
  phoneSecondary?: string;
  whatsapp?: string;
  email?: string;
  website?: string;
  currency?: string;
  timezone?: string;
  logoUrl?: string;
  stampUrl?: string;
  directorSignatureUrl?: string;
}
