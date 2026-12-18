/**
 * ============================================================================
 * MOBILE BFF CONTROLLER — endpoints d'agrégation DÉDIÉS À L'APPLICATION MOBILE
 * ============================================================================
 *
 * ⭐ 2026-12-11 (demande promoteur) : le mobile ne doit PAS dépendre du BFF
 *    Vercel (academiahelm.com). Ces routes sont servies par la MÊME API NestJS
 *    que le reste de l'application mobile (api.academiahelm.com/api/mobile-bff/)
 *    — authentification Bearer identique, rafraîchissement de token identique,
 *    cache SQLite hors ligne identique côté mobile.
 *
 * Le WEB continue d'utiliser ses routes Vercel (apps/web-app/src/app/api/
 * dashboard/*) — aucune régression possible côté navigateur.
 */

import { Controller, Get, Query, UseGuards, BadRequestException } from '@nestjs/common';
import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { TenantGuard } from '../common/guards/tenant.guard';
import { TenantId } from '../common/decorators/tenant-id.decorator';
import { CurrentUser } from '../common/decorators/current-user.decorator';
import { MobileBffService } from './mobile-bff.service';

@Controller('mobile-bff')
@UseGuards(JwtAuthGuard, TenantGuard)
export class MobileBffController {
  constructor(private readonly mobileBffService: MobileBffService) {}

  /** GET /api/mobile-bff/dashboard/overview — effectifs + abandons par niveau. */
  @Get('dashboard/overview')
  async overview(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Query('academicYearId') academicYearId?: string,
    @Query('schoolLevelId') schoolLevelId?: string,
  ) {
    if (!academicYearId) {
      throw new BadRequestException('academicYearId is required');
    }
    return this.mobileBffService.overview(
      tenantId,
      academicYearId,
      schoolLevelId,
      user?.scope ?? null,
    );
  }

  /** GET /api/mobile-bff/dashboard/hr-overview — personnel par niveau. */
  @Get('dashboard/hr-overview')
  async hrOverview(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Query('tenantId') _tenantIdQuery?: string,
    @Query('academicYearId') _academicYearId?: string,
  ) {
    // tenantIdQuery accepté pour parité d'appel avec la route Vercel (ignoré :
    // le tenant du JWT/TenantGuard est la seule source de vérité).
    // ⭐ 2026-12-18 — scoping par rôle : le directeur MAT+PRI ne voit plus le
    //    personnel du secondaire dans « Personnel de l'établissement ».
    return this.mobileBffService.hrOverview(tenantId, user?.scope ?? null);
  }

  /** GET /api/mobile-bff/dashboard/age-distribution — tranches d'âge. */
  @Get('dashboard/age-distribution')
  async ageDistribution(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Query('tenantId') _tenantIdQuery?: string,
    @Query('academicYearId') academicYearId?: string,
    @Query('schoolLevelId') schoolLevelId?: string,
  ) {
    // ⭐ 2026-12-18 — périmètre serveur (directeur MAT+PRI → jamais le
    //    secondaire) + intersection avec le filtre client éventuel.
    return this.mobileBffService.ageDistribution(
      tenantId,
      academicYearId,
      user?.scope ?? null,
      schoolLevelId,
    );
  }

  /** GET /api/mobile-bff/dashboard/grade-analytics — moyennes par niveau. */
  @Get('dashboard/grade-analytics')
  async gradeAnalytics(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Query('tenantId') _tenantIdQuery?: string,
    @Query('academicYearId') academicYearId?: string,
  ) {
    // ⭐ 2026-12-17 — scoping par rôle : promoteur → tous les niveaux ;
    // directeur / secrétaire / secrétaire comptable → niveaux de leur
    // périmètre (AccessScope résolu par le guard global).
    return this.mobileBffService.gradeAnalytics(tenantId, academicYearId, user?.scope ?? null);
  }

  /** GET /api/mobile-bff/dashboard/tuition-personalizations — frais personnalisés. */
  @Get('dashboard/tuition-personalizations')
  async tuitionPersonalizations(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Query('academicYearId') academicYearId?: string,
    @Query('schoolLevelId') schoolLevelId?: string,
  ) {
    if (!academicYearId) {
      throw new BadRequestException('academicYearId is required');
    }
    // ⭐ 2026-12-18 — périmètre serveur + intersection filtre client.
    return this.mobileBffService.tuitionPersonalizations(
      tenantId,
      academicYearId,
      user?.scope ?? null,
      schoolLevelId,
    );
  }
}
