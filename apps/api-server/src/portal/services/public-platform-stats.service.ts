/**
 * ============================================================================
 * PUBLIC PLATFORM STATS SERVICE — STATISTIQUES PUBLIQUES DE LA PLATEFORME
 * ============================================================================
 *
 * Alimente la bande de statistiques du hero de la landing page publique
 * (section zéro). Les trois chiffres sont détectés DYNAMIQUEMENT depuis la
 * base de données — aucun chiffre codé en dur côté frontend :
 *
 *   1. studentsImpacted     — nombre d'élèves présents dans l'application
 *                             (toutes écoles confondues, hors pré-inscriptions
 *                             et hors élèves archivés, tenants écoles actifs)
 *   2. schoolsCount         — nombre d'écoles partenaires (tenants de type
 *                             école actifs — même filtre que la carte publique
 *                             MapStatsService, exclut les tenants TEACHER)
 *   3. yearsOfExperience    — nombre d'années d'expérience, calculé depuis la
 *                             date d'inscription de la plus ancienne école
 *                             partenaire encore active (plancher à 1)
 *
 * Performance / résilience (pattern SchoolSearchService) :
 *   - Cache Redis partagé entre instances, TTL 5 minutes (les chiffres
 *     évoluent lentement — inutile de recompter à chaque visite)
 *   - Si la DB est injoignable (Neon endormi), on sert le dernier cache
 *     connu plutôt qu'une erreur → la landing reste présentable.
 * ============================================================================
 */

import { Injectable, Logger } from '@nestjs/common';
import { PrismaService } from '../../database/prisma.service';
import { CacheService } from '../../common/services/cache.service';
// ⭐ Helm Enseignant : exclut les tenants type TEACHER (espaces enseignants
//    autonomes) du comptage des écoles partenaires — même convention que
//    SchoolSearchService et MapStatsService.
import { schoolTenantTypeFilter } from '../../common/constants/school-tenant-types';

/** TTL du cache Redis — 5 minutes (cf. SchoolSearchService : données qui changent lentement). */
const CACHE_TTL_MS = 300_000;

/** Clé de cache Redis. */
const CACHE_KEY_STATS = 'public:platform-stats';

/** Millisecondes dans une année moyenne (365.25 jours). */
const MS_PER_YEAR = 365.25 * 24 * 3600 * 1000;

/** Forme publique retournée par GET /api/public/stats. */
export interface PublicPlatformStats {
  /** Élèves impactés — élèves réellement présents dans l'application. */
  studentsImpacted: number;
  /** Écoles partenaires — tenants écoles actifs. */
  schoolsCount: number;
  /** Années d'expérience — depuis l'inscription de la plus ancienne école active. */
  yearsOfExperience: number;
  /** Horodatage du calcul (ISO) — informatif, pour le débogage. */
  computedAt: string;
}

@Injectable()
export class PublicPlatformStatsService {
  private readonly logger = new Logger(PublicPlatformStatsService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly cacheService: CacheService,
  ) {}

  /**
   * Statistiques publiques de la plateforme, recalculées depuis la base au
   * plus une fois toutes les 5 minutes (cache Redis).
   */
  async getPublicPlatformStats(): Promise<PublicPlatformStats> {
    // ── Cache chaud ──
    const cached = await this.cacheService
      .get<PublicPlatformStats>(CACHE_KEY_STATS)
      .catch(() => null);
    if (cached) {
      return cached;
    }

    try {
      // Même filtre « écoles réelles actives » que la carte publique
      // (MapStatsService) : tenants actifs de type école, hors TEACHER.
      const schoolTenantWhere = {
        status: 'active',
        type: schoolTenantTypeFilter(),
      };

      const [studentsImpacted, schoolsCount, oldestTenant] = await Promise.all([
        // Élèves impactés : élèves présents dans l'application sur les
        // écoles partenaires actives. On exclut les pré-inscriptions
        // (prospects du portail d'admission, pas encore des élèves) et les
        // dossiers archivés (isActive = false).
        this.prisma.student.count({
          where: {
            isActive: true,
            status: { not: 'PRE_REGISTERED' },
            tenant: schoolTenantWhere,
          },
        }),
        // Écoles partenaires : tenants écoles actifs.
        this.prisma.tenant.count({ where: schoolTenantWhere }),
        // Plus ancienne école partenaire encore active → années d'expérience.
        this.prisma.tenant.findFirst({
          where: schoolTenantWhere,
          orderBy: { createdAt: 'asc' },
          select: { createdAt: true },
        }),
      ]);

      const yearsOfExperience = oldestTenant
        ? Math.max(
            1,
            Math.floor((Date.now() - oldestTenant.createdAt.getTime()) / MS_PER_YEAR),
          )
        : 1;

      const stats: PublicPlatformStats = {
        studentsImpacted,
        schoolsCount,
        yearsOfExperience,
        computedAt: new Date().toISOString(),
      };

      // ── Mettre en cache Redis ──
      await this.cacheService
        .set(CACHE_KEY_STATS, stats, CACHE_TTL_MS)
        .catch(() => undefined);

      this.logger.log(
        `public stats: ${studentsImpacted} élèves, ${schoolsCount} écoles, ${yearsOfExperience} an(s) d'expérience`,
      );

      return stats;
    } catch (error: any) {
      // DB injoignable (ex. Neon endormi) → servir le dernier cache connu
      // plutôt qu'une 503 qui casserait le rendu de la landing.
      const stale = await this.cacheService
        .get<PublicPlatformStats>(CACHE_KEY_STATS)
        .catch(() => null);
      if (stale) {
        this.logger.warn(
          `public stats: DB injoignable (${error?.message}), retour du cache stale`,
        );
        return stale;
      }
      this.logger.error('public stats: calcul impossible', error?.message);
      throw error;
    }
  }
}
