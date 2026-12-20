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

  /**
   * ⭐ LOT 225 — préférences d'envoi de l'école (section « Mode d'envoi ») :
   *   - cloudPreferred   : envoi via l'API WhatsApp Cloud PRIORITAIRE sur le lien wa.me ;
   *   - autoSendReceipts : envoi automatique du reçu à chaque encaissement.
   */
  @Get('preferences')
  @RequirePermission('PARAMETRES', 'read')
  async getPreferences(
    @TenantId() tenantId: string | undefined,
    @CurrentUser() user: any,
    @Req() req: Request,
    @Query('tenant_id') tenantQuery?: string,
  ) {
    const tid = this.resolveTid(tenantId, user, req, tenantQuery);
    const snap = await this.service.getPreferences(tid);
    return snap;
  }

  @Post('preferences')
  @RequirePermission('PARAMETRES', 'write')
  async setPreferences(
    @TenantId() tenantId: string | undefined,
    @CurrentUser() user: any,
    @Req() req: Request,
    @Query('tenant_id') tenantQuery?: string,
    @Body() body?: { cloudPreferred?: boolean; autoSendReceipts?: boolean },
  ) {
    const tid = this.resolveTid(tenantId, user, req, tenantQuery);
    return this.service.setPreferences(tid, {
      cloudPreferred: body?.cloudPreferred,
      autoSendReceipts: body?.autoSendReceipts,
    });
  }

  /**
   * ⭐ 2026-12-07 — abonnement / recharge payés EN LIGNE (même passerelle
   * FedaPay que le sign-up) : crée le paiement PENDING + la session FedaPay
   * et renvoie l'URL de checkout. L'activation suit la confirmation webhook /
   * vérification de statut — JAMAIS le retour du navigateur. L'option
   * espèces + code reste disponible (manual-payment/request-otp).
   */
  @Post('online-payment')
  @RequirePermission('PARAMETRES', 'write')
  async createOnlinePayment(
    @TenantId() tenantId: string | undefined,
    @CurrentUser() user: any,
    @Req() req: Request,
    @Query('tenant_id') tenantQuery?: string,
    @Body() body?: { type: 'PLAN' | 'TOPUP'; planId?: string; billingCycle?: 'MONTHLY' | 'ANNUAL' },
  ) {
    const tid = this.resolveTid(tenantId, user, req, tenantQuery);
    return this.service.createOnlinePayment(tid, {
      type: body?.type === 'TOPUP' ? 'TOPUP' : 'PLAN',
      planId: body?.planId,
      billingCycle: body?.billingCycle === 'ANNUAL' ? 'ANNUAL' : 'MONTHLY',
    }, user?.id ?? user?.sub);
  }

  /**
   * ⭐ LOT 225 — abonnement / réabonnement MANUEL : paiement en ESPÈCES
   * (aucun webhook) → code OTP envoyé sur le COMPTE ACADEMIA HELM
   * (email YEHI OR Tech, pattern de l'onglet Bilingue des Paramètres).
   */
  @Post('manual-payment/request-otp')
  @RequirePermission('PARAMETRES', 'write')
  async requestManualPaymentOtp(
    @TenantId() tenantId: string | undefined,
    @CurrentUser() user: any,
    @Req() req: Request,
    @Query('tenant_id') tenantQuery?: string,
    @Body() body?: { type: 'PLAN' | 'TOPUP'; planId?: string; billingCycle?: 'MONTHLY' | 'ANNUAL' },
  ) {
    const tid = this.resolveTid(tenantId, user, req, tenantQuery);
    return this.service.requestManualPaymentOtp(tid, {
      type: body?.type === 'TOPUP' ? 'TOPUP' : 'PLAN',
      planId: body?.planId,
      billingCycle: body?.billingCycle === 'ANNUAL' ? 'ANNUAL' : 'MONTHLY',
    }, user?.id ?? user?.sub);
  }

  /** Vérification du code OTP → activation / renouvellement de l'abonnement. */
  @Post('manual-payment/verify-otp')
  @RequirePermission('PARAMETRES', 'write')
  async verifyManualPaymentOtp(
    @TenantId() tenantId: string | undefined,
    @CurrentUser() user: any,
    @Req() req: Request,
    @Query('tenant_id') tenantQuery?: string,
    @Body() body?: { reference?: string; code?: string },
  ) {
    const tid = this.resolveTid(tenantId, user, req, tenantQuery);
    if (!body?.reference || !body?.code) {
      throw new BadRequestException('Référence et code requis');
    }
    return this.service.verifyManualPaymentOtp(tid, {
      reference: body.reference,
      code: body.code,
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

  /**
   * ⭐ 2026-12-20 — Sous-onglet « Numéros non WhatsApp » (avis Meta AI) :
   * numéros consignés hors WhatsApp (filtre contacts préventif + webhook 131026
   * réactif) — aucun crédit n'est dépensé pour eux, aucune nouvelle tentative
   * automatique n'est faite.
   */
  @Get('invalid-numbers')
  @RequirePermission('PARAMETRES', 'read')
  async getInvalidNumbers(
    @TenantId() tenantId: string | undefined,
    @CurrentUser() user: any,
    @Req() req: Request,
  ) {
    const tid = this.resolveTid(tenantId, user, req);
    return this.service.getInvalidNumbers(tid);
  }

  /** Déblocage MANUEL d'un numéro consigné (parent a installé WhatsApp / numéro corrigé). */
  @Post('invalid-numbers/:id/unlock')
  @RequirePermission('PARAMETRES', 'write')
  async unlockInvalidNumber(
    @TenantId() tenantId: string | undefined,
    @CurrentUser() user: any,
    @Req() req: Request,
    @Param('id') id: string,
  ) {
    const tid = this.resolveTid(tenantId, user, req);
    return this.service.unlockInvalidNumber(tid, id);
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

  /**
   * ⭐ DIAGNOSTIC (2026-12-19) — POST /settings/whatsapp/meta-templates
   * Liste brute des modèles RÉELS d'un WABA Meta (tous, y compris hors registre
   * Cloud) avec statut réel, corps, en-tête, pied de page et boutons.
   * body optionnel : { wabaId? } — WABA alternatif (diagnostic multi-WABA).
   */
  @Post('meta-templates')
  @RequirePermission('PARAMETRES', 'read')
  async listMetaTemplates(@Body() body?: { wabaId?: string }) {
    return this.service.listMetaTemplates(body?.wabaId);
  }

  /**
   * ⭐ DIAGNOSTIC (2026-12-19) — POST /settings/whatsapp/meta-accounts
   * Découverte complète de l'espace Meta au jeton : entreprises, WABA détenus,
   * numéros et modèles par WABA + comparaison avec la config applicative.
   * Démêle le cas « WHATSAPP_WABA_ID pointe un WABA sans les modèles approuvés ».
   */
  @Post('meta-accounts')
  @RequirePermission('PARAMETRES', 'read')
  async listMetaAccounts(
    @TenantId() tenantId: string | undefined,
    @CurrentUser() user: any,
    @Req() req: Request,
  ) {
    const tid = this.resolveTid(tenantId, user, req);
    return this.service.listMetaAccounts(tid);
  }

  /**
   * ⭐ DIAGNOSTIC (2026-12-19) — POST /settings/whatsapp/test-template
   * Envoi de test RÉEL d'un modèle approuvé par Meta, construit depuis la
   * définition TELLE QU'APPROUVÉE (corps/variables/boutons réels de Meta).
   * body : { templateName, to, values?, namedValues?, buttonValues?, preview? }
   * preview=true → payload construit et renvoyé SANS appel Meta.
   */
  @Post('test-template')
  @RequirePermission('PARAMETRES', 'write')
  async testTemplate(
    @TenantId() tenantId: string | undefined,
    @CurrentUser() user: any,
    @Req() req: Request,
    @Body() body?: { templateName: string; to: string; values?: string[]; namedValues?: Record<string, string>; buttonValues?: string[]; preview?: boolean; wabaId?: string; phoneNumberId?: string; headerDocumentLink?: string; headerDocumentId?: string },
  ) {
    const tid = this.resolveTid(tenantId, user, req);
    return this.service.testMetaTemplate(tid, body || { templateName: '', to: '' }, user?.id ?? user?.sub);
  }

  /**
   * ⭐ DIAGNOSTIC (2026-12-19) — POST /settings/whatsapp/create-template
   * CRÉATION d'un modèle sur le WABA via l'API Graph (contourne l'erreur UI
   * de création). body : { name, language?, category?, bodyText, bodyExample?,
   * headerText?, headerExample?, footerText?, buttons?, deleteFirst?, wabaId? }
   */
  @Post('create-template')
  @RequirePermission('PARAMETRES', 'write')
  async createTemplate(
    @Body() body?: {
      wabaId?: string; name: string; language?: string; category?: string;
      bodyText: string; bodyExample?: string[];
      headerText?: string; headerExample?: string[];
      headerDocumentBase64?: string; headerDocumentFilename?: string; headerDocumentMime?: string;
      footerText?: string;
      buttons?: Array<{ type: string; text: string; url: string; example?: string }>;
      deleteFirst?: boolean;
    },
  ) {
    return this.service.createMetaTemplate(body || { name: '', bodyText: '' });
  }

  /**
   * ⭐ 2026-12-20 — POST /settings/whatsapp/edit-template — édition d'un modèle
   * existant (catalogue v2.1 : bulletin_published, annonce_ecole…). body :
   * { templateName, language?, category?, bodyText, bodyExample?, headerText?,
   *   headerDocumentBase64?, footerText?, buttons?, wabaId? }
   */
  @Post('edit-template')
  @RequirePermission('PARAMETRES', 'write')
  async editTemplate(
    @Body() body?: {
      wabaId?: string; templateName: string; language?: string; category?: string;
      bodyText: string; bodyExample?: string[];
      headerText?: string; headerExample?: string[];
      headerDocumentBase64?: string; headerDocumentFilename?: string; headerDocumentMime?: string;
      footerText?: string;
      buttons?: Array<{ type: string; text: string; url: string; example?: string }>;
    },
  ) {
    return this.service.editMetaTemplate(body || { templateName: '', bodyText: '' });
  }

  /**
   * ⭐ 2026-12-20 — POST /settings/whatsapp/contacts-probe — diagnostic du
   * filtre contacts (variantes de POST /{phone_number_id}/contacts, réponses
   * brutes Meta). Lecture seule — aucun envoi.
   */
  @Post('contacts-probe')
  @RequirePermission('PARAMETRES', 'write')
  async contactsProbe(
    @TenantId() tenantId: string,
    @Body() body?: { to: string; wabaId?: string; phoneNumberId?: string },
  ) {
    return this.service.probeContacts(tenantId, body || { to: '' });
  }

  /**
   * ⭐ 2026-12-20 — POST /settings/whatsapp/delete-template — suppression d'un
   * modèle du WABA (nettoyage des modèles hors catalogue v2.1). body : { name, wabaId? }
   */
  @Post('delete-template')
  @RequirePermission('PARAMETRES', 'write')
  async deleteTemplate(
    @Body() body?: { wabaId?: string; name?: string },
  ) {
    if (!body?.name) throw new BadRequestException('name requis');
    return this.service.deleteMetaTemplate({ wabaId: body.wabaId, name: body.name });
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
