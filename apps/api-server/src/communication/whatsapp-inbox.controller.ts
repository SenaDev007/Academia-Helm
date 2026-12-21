/**
 * ============================================================================
 * WHATSAPP INBOX CONTROLLER — Boîte de réception des réponses parents
 * ============================================================================
 *
 * ⭐ 2026-12-21 — Réception des réponses des parents dans Helm Connect.
 *
 * Endpoints consommés par le sous-onglet « Boîte de réception WhatsApp »
 * du module Helm Connect (web-app) via le BFF Next.js :
 *
 *   GET  /api/whatsapp/inbox/conversations              → liste paginée
 *   GET  /api/whatsapp/inbox/conversations/:id          → détail
 *   GET  /api/whatsapp/inbox/conversations/:id/messages → fil chronologique
 *   POST /api/whatsapp/inbox/conversations/:id/read     → marquer lu
 *   POST /api/whatsapp/inbox/conversations/:id/reply    → réponse école (24 h)
 *   GET  /api/whatsapp/inbox/stats                      → bandeau d'en-tête
 *
 * Pattern identique au WhatsAppLogController (module communication) :
 * tous les endpoints @Public, tenantId en query — conformément au pattern
 * existant du module WhatsApp Cloud (CDC YEHI OR Tech §2.5, §12.10).
 * ============================================================================
 */

import {
  Body,
  Controller,
  Get,
  HttpCode,
  Logger,
  Param,
  Post,
  Query,
  Req,
  BadRequestException,
} from '@nestjs/common';
import { Request } from 'express';
import { Public } from '../auth/decorators/public.decorator';
import { WhatsappInboxService } from './whatsapp-inbox.service';

@Controller('whatsapp/inbox')
export class WhatsappInboxController {
  private readonly logger = new Logger(WhatsappInboxController.name);

  constructor(private readonly inbox: WhatsappInboxService) {}

  /** tenantId depuis le JWT sinon query (pattern du module WhatsApp). */
  private tenantOr(req: Request, tenantId?: string): string {
    const tid = (req as any).user?.tenantId || tenantId;
    if (!tid) {
      throw new BadRequestException('tenantId is required');
    }
    return tid;
  }

  /**
   * Liste des conversations (triées par dernier message).
   * Query : tenantId (requis), search, status (OPEN/ARCHIVED), page, pageSize.
   */
  @Public()
  @Get('conversations')
  async listConversations(
    @Req() req: Request,
    @Query('tenantId') tenantId?: string,
    @Query('search') search?: string,
    @Query('status') status?: string,
    @Query('page') page?: string,
    @Query('pageSize') pageSize?: string,
  ) {
    const tid = this.tenantOr(req, tenantId);
    return this.inbox.listConversations({
      tenantId: tid,
      search: search?.trim() || undefined,
      status: status?.trim() || undefined,
      page: page ? parseInt(page, 10) : 1,
      pageSize: pageSize ? parseInt(pageSize, 10) : 20,
    });
  }

  /** Détail d'une conversation (aperçu du fil + parent + fenêtre 24 h). */
  @Public()
  @Get('conversations/:id')
  async getConversation(
    @Param('id') id: string,
    @Req() req: Request,
    @Query('tenantId') tenantId?: string,
  ) {
    const tid = this.tenantOr(req, tenantId);
    return this.inbox.listMessages(id, tid, 1, 10);
  }

  /**
   * Fil chronologique d'une conversation + état de la fenêtre de réponse 24 h.
   * Query : tenantId (requis), page, pageSize (défaut 50).
   */
  @Public()
  @Get('conversations/:id/messages')
  async listMessages(
    @Param('id') id: string,
    @Req() req: Request,
    @Query('tenantId') tenantId?: string,
    @Query('page') page?: string,
    @Query('pageSize') pageSize?: string,
  ) {
    const tid = this.tenantOr(req, tenantId);
    return this.inbox.listMessages(
      id,
      tid,
      page ? parseInt(page, 10) : 1,
      pageSize ? parseInt(pageSize, 10) : 50,
    );
  }

  /** Marque la conversation comme lue. */
  @Public()
  @Post('conversations/:id/read')
  @HttpCode(200)
  async markRead(
    @Param('id') id: string,
    @Req() req: Request,
    @Query('tenantId') tenantId?: string,
  ) {
    const tid = this.tenantOr(req, tenantId);
    return this.inbox.markRead(id, tid);
  }

  /**
   * Réponse de l'école (message libre, fenêtre 24 h Meta).
   * Body : { text: string, senderName?: string }.
   */
  @Public()
  @Post('conversations/:id/reply')
  @HttpCode(201)
  async reply(
    @Param('id') id: string,
    @Req() req: Request,
    @Body() body: { text?: string; senderName?: string },
    @Query('tenantId') tenantId?: string,
  ) {
    const tid = this.tenantOr(req, tenantId);
    return this.inbox.reply(id, tid, body?.text ?? '', body?.senderName);
  }

  /** Statistiques d'en-tête (total, non-lus, entrants/réponses 24 h). */
  @Public()
  @Get('stats')
  async getStats(
    @Req() req: Request,
    @Query('tenantId') tenantId?: string,
  ) {
    const tid = this.tenantOr(req, tenantId);
    return this.inbox.getStats(tid);
  }
}
