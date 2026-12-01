/**
 * ============================================================================
 * TENANT WEBSITE SERVICE — CMS pour le site institutionnel des écoles
 * ============================================================================
 *
 * Gère toute la configuration du site institutionnel d'un tenant :
 *   - Configuration globale (hero, chiffres clés, mots, présentation, footer, SEO)
 *   - Actualités (CRUD)
 *   - Événements / Agenda (CRUD)
 *   - Galerie photos (CRUD)
 *   - Témoignages (CRUD)
 *   - FAQ (CRUD)
 *   - Messages de contact (CRUD)
 *
 * Toutes les méthodes sont scoped par tenantId (isolation multi-tenant).
 * ============================================================================
 */

import { Injectable, Logger, NotFoundException, BadRequestException } from '@nestjs/common';
import { PrismaService } from '../database/prisma.service';
import { prismaCreateDefaults, prismaUpdateDefaults } from '../common/utils/prisma-helpers';

@Injectable()
export class TenantWebsiteService {
  private readonly logger = new Logger(TenantWebsiteService.name);

  constructor(private readonly prisma: PrismaService) {}

  // ═══════════════════════════════════════════════════════════════════════
  //  CONFIGURATION GLOBALE (TenantWebsite)
  // ═══════════════════════════════════════════════════════════════════════

  /**
   * Récupère la configuration du site d'un tenant.
   * Crée une config par défaut si elle n'existe pas encore.
   */
  async getWebsiteConfig(tenantId: string) {
    let website = await this.prisma.tenantWebsite.findUnique({
      where: { tenantId },
    });

    if (!website) {
      // Créer une config par défaut
      website = await this.prisma.tenantWebsite.create({
        data: {
          ...prismaCreateDefaults(),
          tenantId,
        },
      });
      this.logger.log(`Created default TenantWebsite config for tenant ${tenantId}`);
    }

    return website;
  }

  /**
   * Met à jour la configuration du site.
   *
   * ⚠️ Si la migration 20260920120000_extend_tenant_website_cms n'a pas encore
   * été appliquée à la DB, l'update échouera sur les nouveaux champs JSON
   * (programs, faculty, etc.). On log en warning et on continue — l'admin
   * peut réessayer après avoir exécuté `node scripts/apply-tenant-website-cms-migration.js`.
   */
  async updateWebsiteConfig(tenantId: string, data: any) {
    // S'assurer que la config existe
    await this.getWebsiteConfig(tenantId);

    // Filtrer les champs autorisés
    const allowedFields = [
      // ─── Champs historiques ───
      'heroTitle', 'heroSubtitle', 'heroImageUrl', 'heroCtaText', 'heroCtaUrl', 'heroIsActive',
      'keyFigures',
      'promoterWord', 'promoterName', 'promoterPhotoUrl', 'promoterIsActive',
      'directorWord', 'directorName', 'directorPhotoUrl', 'directorIsActive',
      'presentationTitle', 'presentationContent', 'presentationImageUrl', 'presentationIsActive',
      'admissionsTitle', 'admissionsContent', 'admissionsIsActive',
      'schoolLifeTitle', 'schoolLifeContent', 'schoolLifeIsActive',
      'footerAboutText', 'footerCopyrightText', 'footerIsActive',
      'socialLinks',
      'seoMetaTitle', 'seoMetaDescription', 'seoKeywords', 'seoOgImageUrl',
      'contactEmail', 'contactPhone', 'contactAddress', 'contactMapUrl',
      'customColors',
      'isActive', 'aiEnabled', 'aiWelcomeMessage',
      // ─── Nouveaux champs CMS (2026-09-20) ───
      // Programmes
      'programs', 'programsTitle', 'programsSubtitle', 'programsIsActive',
      // Différenciateurs
      'differentiators', 'differentiatorsIsActive',
      // Corps enseignant
      'faculty', 'facultyTitle', 'facultySubtitle', 'facultyIsActive', 'facultyRatio',
      // Étapes d'admission + Documents
      'admissionSteps', 'admissionTitle', 'admissionSubtitle', 'admissionDocuments',
      // Partenaires
      'partnerLogos', 'partnerLogosIsActive',
      // Navigation
      'navLinks',
      // Horaires
      'schoolHoursWeekdays', 'schoolHoursSaturday', 'schoolHoursIsActive',
      // Témoignages (titres)
      'testimonialsTitle', 'testimonialsSubtitle', 'testimonialsIsActive',
      // Contact (titres)
      'contactTitle', 'contactSubtitle', 'contactIsActive',
      // Actualités (titres)
      'newsTitle', 'newsSubtitle', 'newsIsActive',
      // Galerie (titres)
      'galleryTitle', 'gallerySubtitle', 'galleryIsActive',
      // Présentation (sous-titre)
      'presentationSubtitle',
      // Stats dynamiques
      'statsMode', 'dynamicStatsConfig',
    ];

    const updateData: any = { ...prismaUpdateDefaults() };
    for (const field of allowedFields) {
      if (data[field] !== undefined) {
        updateData[field] = data[field];
      }
    }

    try {
      return await this.prisma.tenantWebsite.update({
        where: { tenantId },
        data: updateData,
      });
    } catch (err: any) {
      // Si la migration CMS n'est pas encore appliquée, certains champs
      // déclencheront l'erreur "column does not exist". On retente en
      // supprimant les nouveaux champs et on log un warning.
      const newFields = [
        'programs', 'programsTitle', 'programsSubtitle', 'programsIsActive',
        'differentiators', 'differentiatorsIsActive',
        'faculty', 'facultyTitle', 'facultySubtitle', 'facultyIsActive', 'facultyRatio',
        'admissionSteps', 'admissionTitle', 'admissionSubtitle', 'admissionDocuments',
        'partnerLogos', 'partnerLogosIsActive',
        'navLinks',
        'schoolHoursWeekdays', 'schoolHoursSaturday', 'schoolHoursIsActive',
        'testimonialsTitle', 'testimonialsSubtitle', 'testimonialsIsActive',
        'contactTitle', 'contactSubtitle', 'contactIsActive',
        'newsTitle', 'newsSubtitle', 'newsIsActive',
        'galleryTitle', 'gallerySubtitle', 'galleryIsActive',
        'presentationSubtitle',
        'statsMode', 'dynamicStatsConfig',
      ];
      if (err?.message?.includes('column') && err?.message?.includes('does not exist')) {
        this.logger.warn(
          `⚠️ Migration CMS 20260920120000 non appliquée — retry sans nouveaux champs. ` +
          `Exécutez: node scripts/apply-tenant-website-cms-migration.js`,
        );
        const safeData: any = { ...prismaUpdateDefaults() };
        for (const field of allowedFields) {
          if (!newFields.includes(field) && data[field] !== undefined) {
            safeData[field] = data[field];
          }
        }
        return this.prisma.tenantWebsite.update({
          where: { tenantId },
          data: safeData,
        });
      }
      throw err;
    }
  }

  /**
   * Récupère toutes les données publiques du site (pour affichage public).
   * Inclut : config, actualités publiées, événements à venir, galerie active,
   * témoignages actifs, FAQ active.
   */
  async getPublicWebsiteData(tenantId: string) {
    // ⚠️ Ne PAS appeler getWebsiteConfig() ici : cette méthode est appelée
    // par l'endpoint public GET /public/:slug (sans auth). Si on appelait
    // getWebsiteConfig(), qui crée une ligne si elle n'existe pas, un simple
    // visiteur non authentifié déclencherait un INSERT en base à chaque
    // requête sur un slug inconnu → vecteur d'abus + charge DB.
    // On lit sans créer, et on retourne null si la config n'existe pas.
    const website = await this.prisma.tenantWebsite.findUnique({
      where: { tenantId },
    });

    // Si le site n'est pas configuré ou désactivé, on retourne null
    // (le frontend affichera un état "site non configuré")
    if (!website || !website.isActive) {
      return null;
    }

    const [newsArticles, events, galleryItems, testimonials, faqItems] = await Promise.all([
      // Actualités publiées, triées par date de publication décroissante
      this.prisma.tenantNewsArticle.findMany({
        where: { tenantId, status: 'PUBLISHED' },
        orderBy: { publishedAt: 'desc' },
        take: 6,
      }),
      // Événements à venir ou en cours
      this.prisma.tenantEvent.findMany({
        where: {
          tenantId,
          status: { in: ['UPCOMING', 'ONGOING'] },
          startDate: { gte: new Date(Date.now() - 24 * 60 * 60 * 1000) }, // depuis hier
        },
        orderBy: { startDate: 'asc' },
        take: 6,
      }),
      // Galerie active
      this.prisma.tenantGalleryItem.findMany({
        where: { tenantId, isActive: true },
        orderBy: { displayOrder: 'asc' },
        take: 12,
      }),
      // Témoignages actifs
      this.prisma.tenantTestimonial.findMany({
        where: { tenantId, isActive: true },
        orderBy: { displayOrder: 'asc' },
        take: 10,
      }),
      // FAQ active
      this.prisma.tenantFaqItem.findMany({
        where: { tenantId, isActive: true },
        orderBy: { displayOrder: 'asc' },
      }),
    ]);

    // Récupérer aussi les sections par niveau scolaire (multi-niveaux)
    let levelSections: any[] = [];
    try {
      levelSections = await this.prisma.tenantWebsiteLevelSection.findMany({
        where: { tenantId },
        include: {
          schoolLevel: { select: { id: true, code: true, name: true, label: true } },
        },
      });
    } catch {
      // Table peut ne pas exister encore — on ignore
    }

    // ⭐ 2026-12-02 — Sections par pôle (complexe maternelle-primaire /
    // secondaire). Le site public ne les active que si le niveau SECONDAIRE
    // est actif pour ce tenant (décision prise côté front depuis /school-levels).
    let sections: any[] = [];
    try {
      sections = await this.prisma.tenantWebsiteSection.findMany({
        where: { tenantId },
      });
    } catch {
      // Table pas encore créée (premier démarrage) — on ignore
    }

    return {
      website,
      newsArticles,
      events,
      galleryItems,
      testimonials,
      faqItems,
      levelSections,
      sections,
    };
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  IDENTITÉ / COORDONNÉES PUBLIQUES (module Paramètres → Identité)
  // ═══════════════════════════════════════════════════════════════════════

  /**
   * Coordonnées publiques de l'établissement — lues depuis le profil
   * d'identité ACTIF (module Paramètres → Identité établissement, versionné).
   *
   * Utilisé par la section Contact + la carte de localisation du site
   * institutionnel public : contacts (téléphone, WhatsApp, email, site web),
   * adresse postale et position GPS exacte (latitude/longitude configurées
   * via Paramètres → Identité → Géolocalisation).
   *
   * ⚠️ PUBLIC (sans auth) : ne sélectionner QUE des champs publics — jamais
   * d'UUID interne, d'email d'admin ou de métadonnées d'audit.
   */
  async getPublicIdentityInfo(tenantId: string) {
    try {
      const profile = await this.prisma.tenantIdentityProfile.findFirst({
        where: { tenantId, isActive: true },
        select: {
          schoolName: true,
          schoolAcronym: true,
          slogan: true,
          address: true,
          city: true,
          department: true,
          country: true,
          postalCode: true,
          phonePrimary: true,
          phoneSecondary: true,
          whatsapp: true,
          email: true,
          website: true,
          latitude: true,
          longitude: true,
        },
      });

      if (!profile) {
        return { configured: false };
      }

      // Ne renvoyer lat/lng que si les deux sont définies (sinon la carte
      // du site retombera sur le géocodage par ville — pas de pin faux)
      const hasGps =
        profile.latitude != null && profile.longitude != null &&
        !Number.isNaN(Number(profile.latitude)) && !Number.isNaN(Number(profile.longitude));

      return {
        configured: true,
        ...profile,
        latitude: hasGps ? Number(profile.latitude) : null,
        longitude: hasGps ? Number(profile.longitude) : null,
      };
    } catch (error: any) {
      this.logger.warn(
        `getPublicIdentityInfo failed for tenant ${tenantId}: ${error?.message}`,
      );
      return { configured: false };
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  ACTUALITÉS
  // ═══════════════════════════════════════════════════════════════════════

  async getNewsArticles(tenantId: string, filters?: { status?: string; category?: string; limit?: number }) {
    const where: any = { tenantId };
    if (filters?.status) where.status = filters.status;
    if (filters?.category) where.category = filters.category;

    return this.prisma.tenantNewsArticle.findMany({
      where,
      orderBy: { publishedAt: 'desc' },
      take: filters?.limit || 50,
    });
  }

  async getNewsArticle(tenantId: string, id: string) {
    const article = await this.prisma.tenantNewsArticle.findFirst({
      where: { id, tenantId },
    });
    if (!article) throw new NotFoundException('Article introuvable');
    return article;
  }

  async getNewsArticleBySlug(tenantId: string, slug: string) {
    const article = await this.prisma.tenantNewsArticle.findFirst({
      where: { tenantId, slug, status: 'PUBLISHED' },
    });
    if (!article) throw new NotFoundException('Article introuvable');

    // Incrémenter le compteur de vues
    await this.prisma.tenantNewsArticle.update({
      where: { id: article.id },
      data: { viewCount: { increment: 1 } },
    }).catch(() => {});

    return article;
  }

  async createNewsArticle(tenantId: string, data: any) {
    const website = await this.getWebsiteConfig(tenantId);

    // Générer un slug unique si non fourni
    let slug = data.slug || this.slugify(data.title);
    const existing = await this.prisma.tenantNewsArticle.findFirst({
      where: { tenantId, slug },
    });
    if (existing) {
      slug = `${slug}-${Date.now().toString(36)}`;
    }

    return this.prisma.tenantNewsArticle.create({
      data: {
        ...prismaCreateDefaults(),
        tenantId,
        websiteId: website.id,
        title: data.title,
        slug,
        excerpt: data.excerpt || null,
        content: data.content,
        coverImageUrl: data.coverImageUrl || null,
        category: data.category || null,
        tags: data.tags || [],
        status: data.status || 'DRAFT',
        publishedAt: data.status === 'PUBLISHED' ? new Date() : null,
        isFeatured: data.isFeatured || false,
        seoTitle: data.seoTitle || null,
        seoDescription: data.seoDescription || null,
      },
    });
  }

  async updateNewsArticle(tenantId: string, id: string, data: any) {
    const article = await this.getNewsArticle(tenantId, id);

    const updateData: any = { ...prismaUpdateDefaults() };
    const allowedFields = ['title', 'slug', 'excerpt', 'content', 'coverImageUrl', 'category', 'tags', 'status', 'isFeatured', 'seoTitle', 'seoDescription'];
    for (const field of allowedFields) {
      if (data[field] !== undefined) updateData[field] = data[field];
    }

    // Si on publie pour la première fois
    if (data.status === 'PUBLISHED' && !article.publishedAt) {
      updateData.publishedAt = new Date();
    }

    return this.prisma.tenantNewsArticle.update({
      where: { id },
      data: updateData,
    });
  }

  async deleteNewsArticle(tenantId: string, id: string) {
    await this.getNewsArticle(tenantId, id);
    await this.prisma.tenantNewsArticle.delete({ where: { id } });
    return { success: true };
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  ÉVÉNEMENTS / AGENDA
  // ═══════════════════════════════════════════════════════════════════════

  async getEvents(tenantId: string, filters?: { status?: string; limit?: number }) {
    const where: any = { tenantId };
    if (filters?.status) where.status = filters.status;

    return this.prisma.tenantEvent.findMany({
      where,
      orderBy: { startDate: 'asc' },
      take: filters?.limit || 50,
    });
  }

  async createEvent(tenantId: string, data: any) {
    const website = await this.getWebsiteConfig(tenantId);

    return this.prisma.tenantEvent.create({
      data: {
        ...prismaCreateDefaults(),
        tenantId,
        websiteId: website.id,
        title: data.title,
        description: data.description || null,
        startDate: new Date(data.startDate),
        endDate: data.endDate ? new Date(data.endDate) : null,
        location: data.location || null,
        imageUrl: data.imageUrl || null,
        category: data.category || null,
        status: data.status || 'UPCOMING',
        isFeatured: data.isFeatured || false,
      },
    });
  }

  async updateEvent(tenantId: string, id: string, data: any) {
    const event = await this.prisma.tenantEvent.findFirst({ where: { id, tenantId } });
    if (!event) throw new NotFoundException('Événement introuvable');

    const updateData: any = { ...prismaUpdateDefaults() };
    const allowedFields = ['title', 'description', 'location', 'imageUrl', 'category', 'status', 'isFeatured'];
    for (const field of allowedFields) {
      if (data[field] !== undefined) updateData[field] = data[field];
    }
    if (data.startDate) updateData.startDate = new Date(data.startDate);
    if (data.endDate !== undefined) updateData.endDate = data.endDate ? new Date(data.endDate) : null;

    return this.prisma.tenantEvent.update({
      where: { id },
      data: updateData,
    });
  }

  async deleteEvent(tenantId: string, id: string) {
    const event = await this.prisma.tenantEvent.findFirst({ where: { id, tenantId } });
    if (!event) throw new NotFoundException('Événement introuvable');
    await this.prisma.tenantEvent.delete({ where: { id } });
    return { success: true };
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  GALERIE
  // ═══════════════════════════════════════════════════════════════════════

  async getGalleryItems(tenantId: string) {
    return this.prisma.tenantGalleryItem.findMany({
      where: { tenantId },
      orderBy: { displayOrder: 'asc' },
    });
  }

  async createGalleryItem(tenantId: string, data: any) {
    const website = await this.getWebsiteConfig(tenantId);

    return this.prisma.tenantGalleryItem.create({
      data: {
        ...prismaCreateDefaults(),
        tenantId,
        websiteId: website.id,
        imageUrl: data.imageUrl,
        thumbnailUrl: data.thumbnailUrl || null,
        caption: data.caption || null,
        category: data.category || null,
        displayOrder: data.displayOrder || 0,
        isActive: data.isActive !== false,
      },
    });
  }

  async updateGalleryItem(tenantId: string, id: string, data: any) {
    const item = await this.prisma.tenantGalleryItem.findFirst({ where: { id, tenantId } });
    if (!item) throw new NotFoundException('Élément de galerie introuvable');

    const updateData: any = { ...prismaUpdateDefaults() };
    const allowedFields = ['imageUrl', 'thumbnailUrl', 'caption', 'category', 'displayOrder', 'isActive'];
    for (const field of allowedFields) {
      if (data[field] !== undefined) updateData[field] = data[field];
    }

    return this.prisma.tenantGalleryItem.update({
      where: { id },
      data: updateData,
    });
  }

  async deleteGalleryItem(tenantId: string, id: string) {
    const item = await this.prisma.tenantGalleryItem.findFirst({ where: { id, tenantId } });
    if (!item) throw new NotFoundException('Élément de galerie introuvable');
    await this.prisma.tenantGalleryItem.delete({ where: { id } });
    return { success: true };
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  TÉMOIGNAGES
  // ═══════════════════════════════════════════════════════════════════════

  async getTestimonials(tenantId: string) {
    return this.prisma.tenantTestimonial.findMany({
      where: { tenantId },
      orderBy: { displayOrder: 'asc' },
    });
  }

  async createTestimonial(tenantId: string, data: any) {
    const website = await this.getWebsiteConfig(tenantId);

    return this.prisma.tenantTestimonial.create({
      data: {
        ...prismaCreateDefaults(),
        tenantId,
        websiteId: website.id,
        authorName: data.authorName,
        authorRole: data.authorRole || null,
        authorPhotoUrl: data.authorPhotoUrl || null,
        content: data.content,
        rating: data.rating || null,
        isFeatured: data.isFeatured || false,
        isActive: data.isActive !== false,
        displayOrder: data.displayOrder || 0,
      },
    });
  }

  async updateTestimonial(tenantId: string, id: string, data: any) {
    const item = await this.prisma.tenantTestimonial.findFirst({ where: { id, tenantId } });
    if (!item) throw new NotFoundException('Témoignage introuvable');

    const updateData: any = { ...prismaUpdateDefaults() };
    const allowedFields = ['authorName', 'authorRole', 'authorPhotoUrl', 'content', 'rating', 'isFeatured', 'isActive', 'displayOrder'];
    for (const field of allowedFields) {
      if (data[field] !== undefined) updateData[field] = data[field];
    }

    return this.prisma.tenantTestimonial.update({
      where: { id },
      data: updateData,
    });
  }

  async deleteTestimonial(tenantId: string, id: string) {
    const item = await this.prisma.tenantTestimonial.findFirst({ where: { id, tenantId } });
    if (!item) throw new NotFoundException('Témoignage introuvable');
    await this.prisma.tenantTestimonial.delete({ where: { id } });
    return { success: true };
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  FAQ
  // ═══════════════════════════════════════════════════════════════════════

  async getFaqItems(tenantId: string) {
    return this.prisma.tenantFaqItem.findMany({
      where: { tenantId },
      orderBy: { displayOrder: 'asc' },
    });
  }

  async createFaqItem(tenantId: string, data: any) {
    const website = await this.getWebsiteConfig(tenantId);

    return this.prisma.tenantFaqItem.create({
      data: {
        ...prismaCreateDefaults(),
        tenantId,
        websiteId: website.id,
        question: data.question,
        answer: data.answer,
        category: data.category || null,
        displayOrder: data.displayOrder || 0,
        isActive: data.isActive !== false,
      },
    });
  }

  async updateFaqItem(tenantId: string, id: string, data: any) {
    const item = await this.prisma.tenantFaqItem.findFirst({ where: { id, tenantId } });
    if (!item) throw new NotFoundException('Question FAQ introuvable');

    const updateData: any = { ...prismaUpdateDefaults() };
    const allowedFields = ['question', 'answer', 'category', 'displayOrder', 'isActive'];
    for (const field of allowedFields) {
      if (data[field] !== undefined) updateData[field] = data[field];
    }

    return this.prisma.tenantFaqItem.update({
      where: { id },
      data: updateData,
    });
  }

  async deleteFaqItem(tenantId: string, id: string) {
    const item = await this.prisma.tenantFaqItem.findFirst({ where: { id, tenantId } });
    if (!item) throw new NotFoundException('Question FAQ introuvable');
    await this.prisma.tenantFaqItem.delete({ where: { id } });
    return { success: true };
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  MESSAGES DE CONTACT
  // ═══════════════════════════════════════════════════════════════════════

  async getContactMessages(tenantId: string, filters?: { status?: string }) {
    const where: any = { tenantId };
    if (filters?.status) where.status = filters.status;

    return this.prisma.tenantContactMessage.findMany({
      where,
      orderBy: { createdAt: 'desc' },
    });
  }

  async createContactMessage(tenantId: string, data: any) {
    const website = await this.getWebsiteConfig(tenantId);

    return this.prisma.tenantContactMessage.create({
      data: {
        ...prismaCreateDefaults(),
        tenantId,
        websiteId: website.id,
        name: data.name,
        email: data.email,
        phone: data.phone || null,
        subject: data.subject || null,
        message: data.message,
      },
    });
  }

  async updateContactMessageStatus(tenantId: string, id: string, status: string) {
    const msg = await this.prisma.tenantContactMessage.findFirst({ where: { id, tenantId } });
    if (!msg) throw new NotFoundException('Message introuvable');

    return this.prisma.tenantContactMessage.update({
      where: { id },
      data: { ...prismaUpdateDefaults(), status },
    });
  }

  async deleteContactMessage(tenantId: string, id: string) {
    const msg = await this.prisma.tenantContactMessage.findFirst({ where: { id, tenantId } });
    if (!msg) throw new NotFoundException('Message introuvable');
    await this.prisma.tenantContactMessage.delete({ where: { id } });
    return { success: true };
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  SECTIONS PAR PÔLE (complexe scolaire : Maternelle & Primaire / Secondaire)
  //  ⭐ 2026-12-02
  // ═══════════════════════════════════════════════════════════════════════

  /** Champs éditables d'une section de pôle (whitelist stricte). */
  private static readonly POLE_SECTION_FIELDS = [
    'directorTitle', 'directorWord', 'directorName', 'directorPhotoUrl', 'directorIsActive',
    'facultyTitle', 'facultySubtitle', 'faculty', 'facultyRatio',
    'programs', 'programsTitle', 'programsSubtitle', 'differentiators',
    'keyFigures',
    'presentationTitle', 'presentationContent', 'presentationImageUrl', 'presentationSubtitle',
    'admissionTitle', 'admissionSubtitle', 'admissionSteps', 'admissionDocuments',
    'schoolHoursWeekdays', 'schoolHoursSaturday',
  ];

  /** Catégories de pôle valides (même convention que SchoolEmailSetting). */
  private static readonly POLE_CATEGORIES = ['MATERNAL_PRIMARY', 'SECONDARY'];

  /**
   * Sections par pôle du complexe + état d'activation (pour le CMS).
   *
   * `multiPole` = true SI ET SEULEMENT SI le niveau SECONDAIRE est actif
   * pour ce tenant ET qu'au moins un niveau maternelle/primaire l'est aussi
   * (source : school_levels.isActive, synchronisé par le module Paramètres
   * → Structure de l'école). Uniquement dans ce cas le site public propose
   * les deux vitrines séparées et le CMS affiche le sélecteur de contexte.
   */
  async getPoleSectionsInfo(tenantId: string) {
    // S'assurer que la config website existe (cohérence avec le reste du CMS)
    await this.getWebsiteConfig(tenantId);

    let sections: any[] = [];
    try {
      sections = await this.prisma.tenantWebsiteSection.findMany({
        where: { tenantId },
        orderBy: { levelCategory: 'asc' },
      });
    } catch {
      // Table pas encore créée (premier démarrage) — aucune section
    }

    let multiPole = false;
    let hasSecondary = false;
    try {
      const levels = await this.prisma.schoolLevel.findMany({
        where: { tenantId, isActive: true },
        select: { code: true, name: true },
      });
      const codes = levels.map((l: any) => String(l.code || l.name || '').toUpperCase());
      hasSecondary = codes.some((c: string) => c.includes('SECOND'));
      const hasMaternalPrimary = codes.some(
        (c: string) => c.includes('MATERNEL') || c.includes('PRIMAIRE') || c.includes('PRIMARY'),
      );
      multiPole = hasSecondary && hasMaternalPrimary;
    } catch {
      // school_levels indisponible — on reste mono-site (comportement actuel)
    }

    return { sections, multiPole, hasSecondary };
  }

  /**
   * Upsert d'une section de pôle (MATERNAL_PRIMARY ou SECONDARY).
   * Champs non fournis = inchangés ; champs vides/null = héritage du site
   * global (tenant_websites) au rendu public — aucun mélange entre pôles.
   */
  async upsertPoleSection(tenantId: string, levelCategory: string, data: any) {
    if (!TenantWebsiteService.POLE_CATEGORIES.includes(levelCategory)) {
      throw new BadRequestException('Pôle invalide — MATERNAL_PRIMARY ou SECONDARY attendu');
    }
    const website = await this.getWebsiteConfig(tenantId);

    const payload: any = {};
    for (const f of TenantWebsiteService.POLE_SECTION_FIELDS) {
      if (data?.[f] !== undefined) payload[f] = data[f];
    }

    return this.prisma.tenantWebsiteSection.upsert({
      where: { tenantId_levelCategory: { tenantId, levelCategory } },
      create: { tenantId, websiteId: website.id, levelCategory, ...payload },
      update: payload,
    });
  }

  //  HELPERS
  // ═══════════════════════════════════════════════════════════════════════

  private slugify(text: string): string {
    return text
      .toString()
      // 1. Normaliser les accents (NFD) puis supprimer les diacritiques
      //    "École Catholique" → "Ecole Catholique" (pas "cole catholique")
      .normalize('NFD')
      .replace(/[\u0300-\u036f]/g, '')
      .toLowerCase()
      .trim()
      // 2. Remplacer les cédilles et autres caractères spéciaux connus
      .replace(/œ/g, 'oe')
      .replace(/æ/g, 'ae')
      // 3. Supprimer les caractères non alphanumériques restants (sauf espaces et tirets)
      .replace(/[^a-z0-9\s-]/g, '')
      // 4. Coller les espaces et underscores en tirets
      .replace(/[\s_-]+/g, '-')
      // 5. Supprimer les tirets en début/fin
      .replace(/^-+|-+$/g, '');
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  RÉINITIALISATION COMPLÈTE
  // ═══════════════════════════════════════════════════════════════════════

  /**
   * ⭐ 2026-11-27 — Supprime TOUT le paramétrage du site institutionnel du
   * tenant : collections (sections par niveau, actualités, agenda, galerie,
   * témoignages, FAQ, messages reçus), ligne CMS (tenant_websites) et thème
   * choisi (table tenant_theme_settings). Le site public repart sur les
   * valeurs par défaut Helm — comme une école qui n'a encore rien paramétré.
   *
   * Isolation multi-tenant : tout est scoped par tenantId, les autres écoles
   * ne sont jamais touchées.
   */
  async resetWebsiteData(tenantId: string) {
    const deleted = {
      levelSections: 0,
      poleSections: 0,
      news: 0,
      events: 0,
      gallery: 0,
      testimonials: 0,
      faq: 0,
      contactMessages: 0,
      websiteConfig: 0,
      theme: 0,
    };

    // 1. Collections liées au site (l'ordre respecte les FK éventuelles)
    deleted.levelSections = await this.prisma.tenantWebsiteLevelSection.deleteMany({ where: { tenantId } });
    // ⭐ 2026-12-02 — Sections par pôle (complexe maternelle-primaire / secondaire)
    try {
      deleted.poleSections = await this.prisma.tenantWebsiteSection.deleteMany({ where: { tenantId } });
    } catch {
      // Table absente (premier démarrage) — rien à supprimer
    }
    deleted.news = await this.prisma.tenantNewsArticle.deleteMany({ where: { tenantId } });
    deleted.events = await this.prisma.tenantEvent.deleteMany({ where: { tenantId } });
    deleted.gallery = await this.prisma.tenantGalleryItem.deleteMany({ where: { tenantId } });
    deleted.testimonials = await this.prisma.tenantTestimonial.deleteMany({ where: { tenantId } });
    deleted.faq = await this.prisma.tenantFaqItem.deleteMany({ where: { tenantId } });
    deleted.contactMessages = await this.prisma.tenantContactMessage.deleteMany({ where: { tenantId } });

    // 2. Paramétrage principal (hero, mots, couleurs custom, SEO, footer…)
    deleted.websiteConfig = await this.prisma.tenantWebsite.deleteMany({ where: { tenantId } });

    // 3. Thème choisi (table SQL brute gérée par TenantThemeService)
    try {
      const res = await this.prisma.$executeRawUnsafe(
        `DELETE FROM "tenant_theme_settings" WHERE "tenant_id" = $1`,
        tenantId,
      );
      deleted.theme = res;
    } catch (err: any) {
      // La table peut ne pas exister (avant tout usage de l'onglet Thèmes) —
      // ce n'est pas bloquant, on log simplement.
      this.logger.warn(`resetWebsiteData: table tenant_theme_settings ignorée (${err?.message})`);
    }

    const total =
      deleted.levelSections + deleted.poleSections + deleted.news + deleted.events + deleted.gallery +
      deleted.testimonials + deleted.faq + deleted.contactMessages +
      deleted.websiteConfig + deleted.theme;

    this.logger.log(
      `Site institutionnel réinitialisé pour le tenant ${tenantId} : ${total} ligne(s) supprimée(s)`,
    );

    return {
      success: true,
      deleted,
      total,
      message: 'Site institutionnel réinitialisé — le site public affiche désormais les valeurs par défaut.',
    };
  }
}
