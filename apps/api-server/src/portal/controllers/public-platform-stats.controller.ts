/**
 * ============================================================================
 * PUBLIC PLATFORM STATS CONTROLLER — STATISTIQUES PUBLIQUES DE LA PLATEFORME
 * ============================================================================
 *
 * Endpoint public (sans authentification) qui expose les statistiques
 * temps réel de la plateforme pour la landing page publique :
 *
 *   GET /api/public/stats
 *     → { studentsImpacted, schoolsCount, yearsOfExperience, computedAt }
 *
 * Les chiffres sont comptés directement dans la base de données
 * (PublicPlatformStatsService) — dynamiques et automatiques, aucune valeur
 * codée en dur côté frontend.
 * ============================================================================
 */

import { Controller, Get } from '@nestjs/common';
import { SkipThrottle } from '@nestjs/throttler';
import { Public } from '../../auth/decorators/public.decorator';
import { PublicPlatformStatsService } from '../services/public-platform-stats.service';

@Controller('public/stats')
@Public()
export class PublicPlatformStatsController {
  constructor(private readonly statsService: PublicPlatformStatsService) {}

  /**
   * GET /api/public/stats — bande de statistiques du hero (section zéro de
   * la landing) : élèves impactés, écoles partenaires, années d'expérience.
   * SkipThrottle : appelée par chaque visite de la landing via le BFF Next,
   * déjà amortie par le cache Redis 5 min côté service.
   */
  @Public() // ✅ Décorateur au niveau méthode pour garantir la détection
  @Get()
  @SkipThrottle()
  async getPublicPlatformStats() {
    return this.statsService.getPublicPlatformStats();
  }
}
