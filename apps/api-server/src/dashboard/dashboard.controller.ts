/**
 * ============================================================================
 * DASHBOARD CONTROLLER - ENDPOINTS POUR LES DASHBOARDS
 * ============================================================================
 */

import { Controller, Get, Query, UseGuards } from '@nestjs/common';
import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { TenantGuard } from '../common/guards/tenant.guard';
import { GetTenant } from '../common/decorators/tenant.decorator';
import { CurrentUser } from '../common/decorators/current-user.decorator';
import { DashboardService } from './dashboard.service';
import { MobileBffService } from '../mobile-bff/mobile-bff.service';

@Controller('dashboard')
@UseGuards(JwtAuthGuard, TenantGuard)
export class DashboardController {
  constructor(
    private readonly dashboardService: DashboardService,
    private readonly mobileBffService: MobileBffService,
  ) {}

  /**
   * KPIs pour le dashboard Promoteur
   */
  @Get('promoter/kpis')
  async getPromoterKpis(
    @GetTenant() tenant: any,
    @Query('academicYearId') academicYearId?: string,
  ) {
    return this.dashboardService.getPromoterKpis(tenant.id, academicYearId);
  }

  /**
   * KPIs pour le dashboard Directeur
   * ⭐ 2026-12-17 (retour promoteur « les stats du directeur prennent en
   *    compte tout le système jusqu'au secondaire ») — le scope de
   *    l'utilisateur est désormais PASSÉ au service : un directeur
   *    maternel+primaire n'agrège que SES niveaux (effectifs, absences,
   *    recouvrement) ; le promoteur / transverse garde tout.
   */
  @Get('director/kpis')
  async getDirectorKpis(
    @GetTenant() tenant: any,
    @CurrentUser() user: any,
    @Query('academicYearId') academicYearId?: string,
  ) {
    return this.dashboardService.getDirectorKpis(tenant.id, academicYearId, user?.scope ?? null);
  }

  /**
   * KPIs pour le dashboard Comptable
   */
  @Get('accountant/kpis')
  async getAccountantKpis(
    @GetTenant() tenant: any,
    @CurrentUser() user: any,
    @Query('academicYearId') academicYearId?: string,
  ) {
    return this.dashboardService.getAccountantKpis(tenant.id, academicYearId, user?.scope ?? null);
  }

  /**
   * GET /api/dashboard/grade-analytics — Analytics des notes par niveau scolaire.
   * ⭐ 2026-12-17 (retour promoteur) — la carte affichait « Aucune donnée »
   * alors que des évaluations avaient des notes : la route Vercel dépendait de
   * /students/period-averages (INEXISTANT côté NestJS) puis d'un repli
   * /exams/averages exigeant classId+periodId (jamais fournis → vide).
   * Le web interroge désormais CETTE route NestJS qui calcule les moyennes en
   * direct depuis les notes des évaluations, avec scoping par rôle :
   * promoteur → tous les niveaux ; directeur mat/primaire → maternelle+
   * primaire ; directeur secondaire → secondaire ; secrétaire / secrétaire
   * comptable → mêmes règles que le directeur de leur niveau.
   */
  @Get('grade-analytics')
  async getGradeAnalytics(
    @GetTenant() tenant: any,
    @CurrentUser() user: any,
    @Query('academicYearId') academicYearId?: string,
  ) {
    return this.mobileBffService.gradeAnalytics(tenant.id, academicYearId, user?.scope ?? null);
  }
}
