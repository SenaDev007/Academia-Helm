/**
 * ============================================================================
 * WHATSAPP SETTINGS CONTROLLER — Routes de l'onglet WhatsApp (CDC §4, §16.4)
 * ============================================================================
 *
 * Toutes les routes vérifient la permission côté serveur (CDC §11.4) :
 * JWT + @RequirePermission('PARAMETRES', …) — erreur 403 sinon.
 *
 * Route publique en lecture seule pour le site vitrine (CDC §16.4.5) :
 *   GET /api/public/whatsapp-plans — nom, crédits, prix, avantages UNIQUEMENT
 *   (aucun champ de coût ou de marge — test automatique anti-fuite).
 * ============================================================================
 */

import {
  Body, Controller, Get, Param, Post, Query, Req, UseGuards, BadRequestException,
} from '@nestjs/common';
import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { PermissionGuard } from '../common/guards/permission.guard';
import { RequirePermission } from '../common/decorators/require-permission.decorator';
import { TenantId } from '../common/decorators/tenant-id.decorator';
import { CurrentUser } from '../common/decorators/current-user.decorator';
import { Public } from '../auth/decorators/public.decorator';
import { Request } from 'express';
import { WhatsappSettingsService } from './services/whatsapp-settings.service';

@Controller('settings/whatsapp')
@UseGuards(JwtAuthGuard, PermissionGuard)
export class WhatsappSettingsController {
  constructor(private readonly service: WhatsappSettingsService) {}

  /** Bandeau, jauge, alertes, stats consentement, mode (CDC §4.1, §4.2). */
  @Get()
  @RequirePermission('PARAMETRES', 'read')
  async getOverview(
    @TenantId() tenantId: string | undefined,
    @CurrentUser() user: any,
    @Req() req: Request,
    @Query('tenant_id') tenantQuery?: string,
  ) {
    const tid = this.resolveTid(tenantId, user, req, tenantQuery);
    return this.service.getOverview(tid);
  }

  /** Catalogue des plans (sans coûts/marges, CDC §16). */
  @Get('plans')
  @RequirePermission('PARAMETRES', 'read')
  async getPlans(
    @TenantId() tenantId: string | undefined,
    @CurrentUser() user: any,
    @Req() req: Request,
    @Query('tenant_id') tenantQuery?: string,
  ) {
    const tid = this.resolveTid(tenantId, user, req, tenantQuery);
    return this.service.getPlans(tid);
  }

  /** Initie un paiement FeexPay (plan ou recharge, CDC §4.4, §4.5). */
  @Post('checkout')
  @RequirePermission('PARAMETRES', 'write')
  async checkout(
    @TenantId() tenantId: string | undefined,
    @CurrentUser() user: any,
    @Req() req: Request,
    @Query('tenant_id') tenantQuery?: string,
    @Body() body?: { type: 'PLAN' | 'TOPUP'; planId?: string; billingCycle?: 'MONTHLY' | 'ANNUAL'; operator?: string; phone?: string; email?: string },
  ) {
    const tid = this.resolveTid(tenantId, user, req, tenantQuery);
    return this.service.checkout(tid, {
      type: body?.type === 'TOPUP' ? 'TOPUP' : 'PLAN',
      planId: body?.planId,
      billingCycle: body?.billingCycle === 'ANNUAL' ? 'ANNUAL' : 'MONTHLY',
      operator: body?.operator || 'MTN',
      phone: body?.phone || '',
      email: body?.email,
    }, user?.id ?? user?.sub);
  }

  /** Statut d'un paiement (poll FeexPay, repli du webhook, CDC §4.4). */
  @Get('payments/:reference/status')
  @RequirePermission('PARAMETRES', 'read')
  async pollPayment(
    @TenantId() tenantId: string | undefined,
    @CurrentUser() user: any,
    @Req() req: Request,
    @Param('reference') reference: string,
  ) {
    const tid = this.resolveTid(tenantId, user, req);
    return this.service.pollPayment(tid, reference);
  }

  /** Historique des paiements / reçus (CDC §4.10). */
  @Get('payments')
  @RequirePermission('PARAMETRES', 'read')
  async getPayments(
    @TenantId() tenantId: string | undefined,
    @CurrentUser() user: any,
    @Req() req: Request,
  ) {
    const tid = this.resolveTid(tenantId, user, req);
    return this.service.getPayments(tid);
  }

  /** Historique de consommation par date, module, modèle et statut (CDC §4.6). */
  @Get('history')
  @RequirePermission('PARAMETRES', 'read')
  async getHistory(
    @TenantId() tenantId: string | undefined,
    @CurrentUser() user: any,
    @Req() req: Request,
    @Query('page') page?: string,
    @Query('pageSize') pageSize?: string,
    @Query('tenant_id') tenantQuery?: string,
  ) {
    const tid = this.resolveTid(tenantId, user, req, tenantQuery);
    return this.service.getHistory(tid, Math.max(1, parseInt(page || '1', 10)), Math.min(100, parseInt(pageSize || '20', 10)));
  }

  /** Messages bloqués (CDC §4.7). */
  @Get('blocked')
  @RequirePermission('PARAMETRES', 'read')
  async getBlocked(
    @TenantId() tenantId: string | undefined,
    @CurrentUser() user: any,
    @Req() req: Request,
  ) {
    const tid = this.resolveTid(tenantId, user, req);
    return this.service.getBlocked(tid);
  }

  /** Renvoi MANUEL d'un message bloqué — jamais automatique (CDC §4.7). */
  @Post('blocked/:id/resend')
  @RequirePermission('PARAMETRES', 'write')
  async resendBlocked(
    @TenantId() tenantId: string | undefined,
    @CurrentUser() user: any,
    @Req() req: Request,
    @Param('id') id: string,
  ) {
    const tid = this.resolveTid(tenantId, user, req);
    return this.service.resendBlocked(tid, id, user?.id ?? user?.sub);
  }

  /** Option Repli par e-mail (CDC §4.9). */
  @Post('email-fallback')
  @RequirePermission('PARAMETRES', 'write')
  async setEmailFallback(
    @TenantId() tenantId: string | undefined,
    @CurrentUser() user: any,
    @Req() req: Request,
    @Body() body?: { enabled?: boolean },
  ) {
    const tid = this.resolveTid(tenantId, user, req);
    return this.service.setEmailFallback(tid, !!body?.enabled);
  }

  /** Synchronisation du statut d'approbation des modèles Meta. */
  @Post('sync-templates')
  @RequirePermission('PARAMETRES', 'write')
  async syncTemplates() {
    return this.service.syncTemplates();
  }

  private resolveTid(tenantId: string | undefined, user: any, req: Request, tenantQuery?: string): string {
    const fromQuery = tenantQuery || (req.query?.['tenant_id'] as string);
    const tid = tenantId || user?.tenantId || fromQuery || (req.headers['x-tenant-id'] as string);
    if (!tid) {
      throw new BadRequestException('Établissement non résolu pour la route WhatsApp');
    }
    return tid;
  }
}

/* ═════════════════ ROUTE PUBLIQUE (site vitrine, CDC §16.4.5) ═════════════════ */

@Controller('public')
export class PublicWhatsappPlansController {
  constructor(private readonly service: WhatsappSettingsService) {}

  /**
   * GET /api/public/whatsapp-plans — plans affichables sur le site public :
   * nom, crédits, prix, avantages. AUCUN champ de coût ou de marge (CDC §16.4).
   */
  @Public()
  @Get('whatsapp-plans')
  async publicPlans() {
    const plans = await this.service.getPlans(null as any);
    return {
      plans: plans.plans.map((p) => ({
        name: p.name,
        targetAudience: p.targetAudience,
        monthlyCredits: p.monthlyCredits,
        priceMonthlyXof: p.priceMonthlyXof,
        priceAnnualXof: p.priceAnnualXof,
        benefits: p.benefits,
      })),
    };
  }
}
