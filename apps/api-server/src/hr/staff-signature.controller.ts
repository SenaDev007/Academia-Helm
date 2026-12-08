/**
 * ============================================================================
 * STAFF SIGNATURE CONTROLLER — « Ma signature » self-service (tous métiers)
 * ============================================================================
 *
 * Endpoints (JWT + tenant, AUCUNE permission RH requise — self-service,
 * exactement comme /pedagogy-space/teacher-signature et
 * /hr/director-signature) :
 *
 *   GET    /hr/my-signature   → état de la signature du staff connecté
 *   POST   /hr/my-signature   → enregistrer / remplacer sa signature
 *   DELETE /hr/my-signature   → supprimer sa signature
 *
 * Disponible pour TOUS les métiers reliés à un dossier staff : secrétaire,
 * comptable, secrétaire-comptable (signature injectée automatiquement sur les
 * reçus de paiement Finance et les reçus d'achat Academia Shop), censeur,
 * surveillant, économome, intendant, enseignant, directeur, etc.
 * ============================================================================
 */

import { Controller, Get, Post, Delete, Body, UseGuards, BadRequestException } from '@nestjs/common';
import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { TenantGuard } from '../common/guards/tenant.guard';
import { TenantId } from '../common/decorators/tenant-id.decorator';
import { CurrentUser } from '../common/decorators/current-user.decorator';
import { StaffSignatureService } from './staff-signature.service';

@Controller('hr/my-signature')
@UseGuards(JwtAuthGuard, TenantGuard)
export class StaffSignatureController {
  constructor(private readonly service: StaffSignatureService) {}

  @Get()
  async getMySignature(
    @TenantId() tenantId: string,
    @CurrentUser() user: any,
  ) {
    const uid = user?.id || user?.userId;
    if (!uid) throw new BadRequestException('Utilisateur non identifié');
    const resolvedTenantId = tenantId || user?.tenantId;
    if (!resolvedTenantId) throw new BadRequestException('Tenant non identifié');
    return this.service.getMySignature(resolvedTenantId, uid);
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
    return this.service.saveMySignature(resolvedTenantId, uid, body.signatureDataUrl);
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
    return this.service.deleteMySignature(resolvedTenantId, uid);
  }
}
