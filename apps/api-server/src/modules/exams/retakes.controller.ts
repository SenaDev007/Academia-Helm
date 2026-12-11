/**
 * ============================================================================
 * RETAKES CONTROLLER — Rattrapage absence/maladie (demande promoteur)
 * ============================================================================
 * Routes du NOUVEL onglet « Rattrapage » (module Examens, juste après
 * Déverrouillage, web + mobile) :
 *
 *   GET    /institutional-exams/retakes/eligible-counts?ids=…   (exams.read)
 *          → compte d'élèves ABSENT/SICK par évaluation (badges cartes)
 *   GET    /institutional-exams/retakes/evaluations?ids=…       (exams.read)
 *          → fiches de rattrapage (seuls les élèves éligibles)
 *   POST   /institutional-exams/retakes/evaluation/:id/bulk     (exams.manage)
 *          → saisie enseignant DRAFT (refusée si déjà VALIDATED)
 *   PATCH  /institutional-exams/retakes/evaluation/:id/validate (exams.manage)
 *          → validation ENSEIGNANTE directe (sans demande de déverrouillage)
 *            + report automatique au Grade original (registre/bulletins)
 *   PATCH  /institutional-exams/retakes/evaluation/:id/admin-update (exams.validate)
 *          → modification APRÈS validation : ADMINISTRATION SEULE
 * ============================================================================
 */

import { Body, Controller, Get, Param, Patch, Post, Query, UseGuards } from '@nestjs/common';
import { RetakesService } from './services/retakes.service';
import { JwtAuthGuard } from '../../auth/guards/jwt-auth.guard';
import { RolesGuard } from '../../auth/guards/roles.guard';
import { TenantId } from '../../common/decorators/tenant-id.decorator';
import { UserId } from '../../auth/decorators/user-id.decorator';
import { Permissions } from '../../auth/decorators/permissions.decorator';
import { PermissionsGuard } from '../../auth/guards/permissions.guard';

@Controller('institutional-exams/retakes')
@UseGuards(JwtAuthGuard, RolesGuard, PermissionsGuard)
export class RetakesController {
  constructor(private readonly retakesService: RetakesService) {}

  /** Comptes d'élèves éligibles (ABSENT/SICK) par évaluation — badges cartes. */
  @Get('eligible-counts')
  @Permissions('exams.read')
  async eligibleCounts(@Query('ids') ids: string, @TenantId() tenantId: string) {
    const list = String(ids || '')
      .split(',')
      .map((s) => s.trim())
      .filter(Boolean)
      .slice(0, 200);
    return this.retakesService.eligibleCounts(list, tenantId);
  }

  /** Fiches de rattrapage par évaluation (seuls les élèves ABSENT/SICK). */
  @Get('evaluations')
  @Permissions('exams.read')
  async getRetakeSheetsBatch(@Query('ids') ids: string, @TenantId() tenantId: string) {
    const list = String(ids || '')
      .split(',')
      .map((s) => s.trim())
      .filter(Boolean)
      .slice(0, 100);
    return this.retakesService.getRetakeSheetsBatch(list, tenantId);
  }

  /** Saisie enseignant (DRAFT) — refusée si le rattrapage est déjà validé. */
  @Post('evaluation/:id/bulk')
  @Permissions('exams.manage')
  async bulkSave(
    @Param('id') id: string,
    @TenantId() tenantId: string,
    @Body() body: any[],
  ) {
    return this.retakesService.bulkSave(tenantId, id, Array.isArray(body) ? body : []);
  }

  /**
   * ⭐ Validation ENSEIGNANTE directe — AUCUNE demande de déverrouillage :
   *    la séance de rattrapage est finie, l'enseignant valide, tout se
   *    verrouille et la note se reporte automatiquement dans le registre
   *    des notes / bulletins.
   */
  @Patch('evaluation/:id/validate')
  @Permissions('exams.manage')
  async validate(
    @Param('id') id: string,
    @TenantId() tenantId: string,
    @UserId() userId: string,
  ) {
    return this.retakesService.validate(tenantId, id, userId);
  }

  /** ⭐ Modification APRÈS validation : ADMINISTRATION SEULE (exams.validate). */
  @Patch('evaluation/:id/admin-update')
  @Permissions('exams.validate')
  async adminUpdate(
    @Param('id') id: string,
    @TenantId() tenantId: string,
    @UserId() userId: string,
    @Body() body: any[],
  ) {
    return this.retakesService.adminUpdate(tenantId, id, Array.isArray(body) ? body : [], userId);
  }
}
