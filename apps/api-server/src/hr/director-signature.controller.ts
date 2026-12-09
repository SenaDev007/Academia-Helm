/**
 * ============================================================================
 * DIRECTOR SIGNATURE CONTROLLER — « Ma signature » du directeur (self-service)
 * ============================================================================
 *
 * Endpoints (JWT + tenant, AUCUNE permission RH requise — c'est un
 * self-service, exactement comme /pedagogy-space/teacher-signature) :
 *
 *   GET    /hr/director-signature          → état de la signature du directeur
 *                                            connecté (ses niveaux + sa signature)
 *   POST   /hr/director-signature          → enregistrer / remplacer sa signature
 *                                            (appliquée à TOUS les bulletins de
 *                                            SES niveaux via la chaîne
 *                                            getDirectorSeals → school_directors)
 *   DELETE /hr/director-signature          → supprimer sa signature
 * ============================================================================
 */

import { Controller, Get, Post, Delete, Body, UseGuards, BadRequestException } from '@nestjs/common';
import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { TenantGuard } from '../common/guards/tenant.guard';
import { TenantId } from '../common/decorators/tenant-id.decorator';
import { CurrentUser } from '../common/decorators/current-user.decorator';
import { DirectorSignatureService } from './director-signature.service';

@Controller('hr/director-signature')
@UseGuards(JwtAuthGuard, TenantGuard)
export class DirectorSignatureController {
  constructor(private readonly service: DirectorSignatureService) {}

  @Get()
  async getMySignature(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
  ) {
    const uid = user?.id || user?.userId;
    if (!uid) throw new BadRequestException('Utilisateur non identifié');
    const resolvedTenantId = tenantId || user?.tenantId;
    if (!resolvedTenantId) throw new BadRequestException('Tenant non identifié');
    return this.service.getMySignature(resolvedTenantId, uid, user?.role, user?.email, [user?.firstName, user?.lastName].filter(Boolean).join(' ') || null);
  }

  @Post()
  async saveMySignature(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
    @Body() body: { signatureDataUrl?: string },
  ) {
    const uid = user?.id || user?.userId;
    if (!uid) throw new BadRequestException('Utilisateur non identifié');
    const resolvedTenantId = tenantId || user?.tenantId;
    if (!resolvedTenantId) throw new BadRequestException('Tenant non identifié');
    if (!body?.signatureDataUrl) throw new BadRequestException('signatureDataUrl est requis');
    return this.service.saveMySignature(resolvedTenantId, uid, body.signatureDataUrl, user?.role, user?.email, [user?.firstName, user?.lastName].filter(Boolean).join(' ') || null);
  }

  @Delete()
  async deleteMySignature(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
  ) {
    const uid = user?.id || user?.userId;
    if (!uid) throw new BadRequestException('Utilisateur non identifié');
    const resolvedTenantId = tenantId || user?.tenantId;
    if (!resolvedTenantId) throw new BadRequestException('Tenant non identifié');
    return this.service.deleteMySignature(resolvedTenantId, uid, user?.email);
  }
}
