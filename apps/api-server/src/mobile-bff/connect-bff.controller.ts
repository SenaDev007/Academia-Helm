/**
 * ============================================================================
 * CONNECT BFF CONTROLLER — agrégations HELM CONNECT dédiées à l'app mobile
 * ============================================================================
 *
 * ⭐ 2026-12-11 (audit parité 100 % Helm Connect) : le module mobile Flutter
 *    ne doit PAS dépendre du BFF Vercel du web. Ces routes d'agrégation sont
 *    servies par la MÊME API NestJS (api.academiahelm.com/api/mobile-bff/…),
 *    avec la même authentification Bearer que le reste de l'application.
 *
 *    Bootstrap en UN SEUL appel : conversations + non-lus + invitations en
 *    attente — ce que le mobile interrogeait en 3 requêtes au démarrage de
 *    l'écran Helm Connect (parité de données, latence réduite : la liste est
 *    rendue immédiatement avec ses badges).
 *
 *    Le détail fonctionnel (messages, annonces, canaux, fichiers, recherche…)
 *    continue de passer par les contrôleurs /chat/* de l'API — EXACTEMENT les
 *    mêmes endpoints que le BFF Vercel du web proxifie, donc les mêmes
 *    données et le même rendu.
 */

import { Controller, Get, Query, UseGuards, BadRequestException } from '@nestjs/common';
import { JwtAuthGuard } from '../auth/guards/jwt-auth.guard';
import { TenantGuard } from '../common/guards/tenant.guard';
import { TenantId } from '../common/decorators/tenant-id.decorator';
import { ChatService } from '../communication/services/chat.service';
import { CommunicationModule } from '../communication/communication.module';

@Controller('mobile-bff/connect')
@UseGuards(JwtAuthGuard, TenantGuard)
export class ConnectBffController {
  constructor(private readonly chatService: ChatService) {}

  /**
   * GET /api/mobile-bff/connect/bootstrap?userId=…
   * Agrégat de démarrage de l'écran Helm Connect mobile :
   *  - conversations (avec compteurs de non-lus par conversation),
   *  - total de non-lus (badge global),
   *  - invitations en attente (bandeau « Accepter / Refuser »),
   *  - horodatage de génération (diagnostic).
   */
  @Get('bootstrap')
  async bootstrap(
    @TenantId() tenantId: string,
    @Query('userId') userId: string,
  ) {
    if (!userId) throw new BadRequestException('userId is required');

    // Les trois lectures se font en parallèle — aucune n'est bloquante pour
    // les autres (un échec partiel renvoie les données disponibles).
    const [conversations, unreadTotal, pendingInvitations] = await Promise.all([
      this.chatService.listConversations(tenantId, userId),
      this.chatService.getUnreadCount(tenantId, userId).catch(() => ({ count: 0 })),
      this.chatService.listPendingInvitations(userId).catch(() => []),
    ]);

    return {
      conversations: conversations ?? [],
      unreadTotal,
      pendingInvitations: pendingInvitations ?? [],
      generatedAt: new Date().toISOString(),
    };
  }
}
