import { Controller, Get, Post, Body, Param, UseGuards, Req, Patch, Query } from '@nestjs/common';
import { StudentTransferService } from './student-transfer.service';
import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { TenantGuard } from '../common/guards/tenant.guard';
import { RolesGuard } from '../auth/guards/roles.guard';
import { Roles } from '../auth/decorators/roles.decorator';

/**
 * ⭐ P2.5 — RBAC renforcé sur StudentTransferController.
 *    Avant : `JwtAuthGuard` uniquement → tout user authentifié pouvait approve/execute.
 *    Maintenant : `TenantGuard` + `RolesGuard` + `@Roles` par endpoint.
 *
 * ⭐ P1.7 — Tenant scoping : tous les endpoints d'action (approve/reject/execute/confirm-exit)
 *    passent désormais le tenantId au service qui vérifie que l'utilisateur
 *    appartient bien au tenant cible (targetSchoolId pour approve/reject/execute,
 *    sourceSchoolId pour confirm-exit). Évite le risque IDOR où un user du tenant A
 *    pourrait approver un transfert destiné au tenant B en devinant l'UUID.
 */
const MANAGEMENT_ROLES = [
  'ADMIN', 'DIRECTOR', 'SCHOOL_ADMIN', 'DIRECTEUR',
  'DIRECTEUR_GENERAL', 'DIRECTEUR_ETABLISSEMENT', 'SUPER_DIRECTOR',
  'PROMOTER', 'SCHOOL_OWNER', 'BOARD_PRESIDENT',
  // ⭐ 1.0.14 (demande promoteur) — la secrétaire et la secrétaire comptable
  //    ont tous les droits sur le module Élèves & Scolarité : l'onglet
  //    « Transferts & Mobilité » leur était inaccessible (403).
  'SECRETAIRE', 'SECRETAIRE_COMPTABLE', 'SECRETARY', 'COMPTABLE', 'ACCOUNTANT',
];

/**
 * ⭐ 2026-12-04 (batch 211) — le JWT attache l'utilisateur sous `id`
 *    (jwt.strategy validate → { id, email, tenantId, … }) : `req.user.userId`
 *    était TOUJOURS undefined → decidedBy/approvedBy/requestedBy jamais
 *    tracés. Ce helper résout les deux formes.
 */
function reqUserId(req: any): string | undefined {
  return req?.user?.userId || req?.user?.id || undefined;
}

@Controller('students/transfers')
@UseGuards(JwtAuthGuard, TenantGuard, RolesGuard)
export class StudentTransferController {
  constructor(private readonly transferService: StudentTransferService) {}

  @Post()
  @Roles(...MANAGEMENT_ROLES)
  async createRequest(@Req() req: any, @Body() data: any) {
    return this.transferService.createTransferRequest(reqUserId(req), req.user.tenantId, data);
  }

  @Get('outgoing')
  @Roles(...MANAGEMENT_ROLES)
  async getOutgoing(@Req() req: any) {
    return this.transferService.getOutgoingTransfers(req.user.tenantId);
  }

  @Get('incoming')
  @Roles(...MANAGEMENT_ROLES)
  async getIncoming(@Req() req: any) {
    return this.transferService.getIncomingTransfers(req.user.tenantId);
  }

  @Get('search-schools')
  async searchSchools(@Query('q') q: string) {
    return this.transferService.searchSchools(q);
  }

  /**
   * ⭐ 2026-11-27 — Catalogue d'accueil d'une école destination (wizard
   * d'initiation) : niveaux actifs + classes OFFICIELLES de l'année active
   * de l'école ciblée. Permet de choisir le niveau et la classe souhaités
   * (même classe ou classe supérieure) PENDANT l'initiation du transfert.
   */
  @Get('destination-classes/:schoolId')
  @Roles(...MANAGEMENT_ROLES)
  async getDestinationClasses(@Param('schoolId') schoolId: string) {
    return this.transferService.getDestinationSchoolCatalog(schoolId);
  }

  @Post(':id/approve')
  @Roles(...MANAGEMENT_ROLES)
  async approve(@Param('id') id: string, @Req() req: any) {
    // ⭐ P1.7 — Passer tenantId pour vérifier que l'utilisateur est bien du tenant destination
    return this.transferService.approveTransfer(id, reqUserId(req), req.user.tenantId);
  }

  @Post(':id/reject')
  @Roles(...MANAGEMENT_ROLES)
  async reject(@Param('id') id: string, @Req() req: any, @Body('reason') reason: string) {
    return this.transferService.rejectTransfer(id, reqUserId(req), reason, req.user.tenantId);
  }

  @Post(':id/request-complement')
  @Roles(...MANAGEMENT_ROLES)
  async requestComplement(@Param('id') id: string, @Req() req: any, @Body('message') message: string) {
    return this.transferService.requestComplement(id, reqUserId(req), message, req.user.tenantId);
  }

  @Post(':id/confirm-exit')
  @Roles(...MANAGEMENT_ROLES)
  async confirmExit(@Param('id') id: string, @Req() req: any) {
    // ⭐ P1.7 — Passer tenantId pour vérifier que l'utilisateur est bien du tenant source
    return this.transferService.confirmSourceExit(id, reqUserId(req), req.user.tenantId);
  }

  @Post(':id/execute')
  @Roles(...MANAGEMENT_ROLES)
  async execute(@Param('id') id: string, @Req() req: any, @Body() body?: { physicalClassId?: string | null }) {
    // ⭐ 2026-11-27 — physicalClassId optionnel : classe PHYSIQUE choisie par
    // la direction de la destination au moment de finaliser (comme le flux
    // d'inscription). Si absent : auto-affectation si section unique, sinon
    // affectation ultérieure via l'onglet Affectations & Mouvements.
    return this.transferService.executeTransfer(id, reqUserId(req), req.user.tenantId, {
      physicalClassId: body?.physicalClassId || null,
    });
  }

  @Get(':id/dossier')
  @Roles(...MANAGEMENT_ROLES)
  async getDossier(@Param('id') id: string, @Query('level') level: 'FULL' | 'MASKED' = 'MASKED') {
    return this.transferService.compileFullDossier(id, level);
  }
}
