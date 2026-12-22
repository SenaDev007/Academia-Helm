/**
 * ============================================================================
 * WHATSAPP INBOX SERVICE — Boîte de réception des réponses parents
 * ============================================================================
 *
 * ⭐ 2026-12-21 — Réception des réponses des parents dans Helm Connect.
 *
 * Les parents répondent aux messages envoyés par l'école (reçus, bulletins,
 * notifications…) sur le numéro WhatsApp Business de l'école. Meta renvoie
 * ces réponses au webhook POST /api/whatsapp/webhook (CDC YEHI OR Tech §2.5),
 * qui délègue au présent service :
 *
 *   1. INGESTION — le webhook appelle ingestIncoming() :
 *      • conversation retrouvée/créée par numéro (unique tenantId+phone) ;
 *      • parent résolu depuis le module RH (guardians.phone, normalisation
 *        E.164 via WhatsappPhoneService — jamais d'indicatif figé, CDC §17) ;
 *      • élèves liés affichés (StudentGuardian) pour identifier le parent ;
 *      • message idempotent (wamid unique — Meta rejoue ses webhooks) ;
 *      • compteurs de non-lus + aperçu mis à jour sur la conversation ;
 *      • notification temps réel du staff via Socket.io (ChatGateway).
 *
 *   2. CONSULTATION — endpoints du WhatsappInboxController :
 *      liste des conversations, fil d'une conversation, marquer lu, stats.
 *
 *   3. RÉPONSE — reply() : message libre de l'école, autorisé par Meta
 *      UNIQUEMENT dans la fenêtre de service de 24 h après le dernier
 *      message du parent (CDC §2.3). Hors fenêtre → erreur explicite
 *      EXPIRED_WINDOW (l'école doit renvoyer un template via le flux
 *      d'envoi normal, jamais de contournement — CDC §12.10).
 *
 *   4. RÉPONSE AUTOMATIQUE — le webhook conserve sa réponse automatique
 *      1×/24 h (CDC §12.10) via sendAutoReply() : elle apparaît aussi dans
 *      le fil (isAutoReply=true) pour que le secrétariat voie l'accusé.
 *
 *   5. CITATION DU MESSAGE SORTANT (⭐ 2026-12-22, demande promoteur) —
 *      quand un parent répond à un message envoyé par l'API (bulletin, reçu,
 *      notification…), Meta livre `context.id` = wamid du message auquel il
 *      a répondu. Le message sortant CITÉ est résolu (inbox puis whatsapp_logs)
 *      et affiché dans le fil de discussion comme WhatsApp natif (bulle citée).
 *      De plus, les envois API récents (7 jours) adressés à ce numéro sont
 *      matérialisés dans le fil (backfill OUT dédoublonné par providerId) :
 *      le secrétariat voit immédiatement le bulletin envoyé et la réponse du
 *      parent, sans aller fouiller l'historique des envois.
 *
 * Tous les textes affichés à l'utilisateur sont en français.
 * ============================================================================
 */

import { Injectable, Logger, BadRequestException, OnModuleInit } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { PrismaService } from '../database/prisma.service';
import { WhatsAppCloudService } from './services/whatsapp-cloud.service';
import { WhatsappPhoneService } from './services/whatsapp-phone.service';
import { ChatGateway } from './chat.gateway';
import { Prisma } from '@prisma/client';

/** Durée de la fenêtre de service Meta (réponse libre) : 24 heures. */
const SERVICE_WINDOW_MS = 24 * 3600 * 1000;

/** Durée du cache mémoire parents↔téléphone (limitation des scans par école). */
const GUARDIAN_CACHE_TTL_MS = 5 * 60 * 1000;

export interface IngestResult {
  conversationId: string;
  messageId: string | null; // null = doublon (wamid déjà traité)
  isNewConversation: boolean;
  guardianName: string | null;
  studentsLabel: string | null;
  preview: string;
}

/** Message sortant cité résolu (affiché dans la bulle de réponse du parent). */
export interface QuotedMessage {
  wamid: string;
  body: string;
  sentAt: Date | null;
}

@Injectable()
export class WhatsappInboxService implements OnModuleInit {
  private readonly logger = new Logger(WhatsappInboxService.name);

  /** Cache tenantId → { list, loadedAt } pour la résolution parent par numéro. */
  private guardianCache = new Map<string, { list: GuardianRow[]; loadedAt: number }>();

  constructor(
    private readonly prisma: PrismaService,
    private readonly config: ConfigService,
    private readonly cloud: WhatsAppCloudService,
    private readonly phoneService: WhatsappPhoneService,
    private readonly gateway: ChatGateway,
  ) {}

  /* ═══════════════════ 0. COLONNES DE CITATION (boot idempotent) ═══════════════════ */

  /**
   * ⭐ 2026-12-22 — Garantit la présence des colonnes de citation au boot.
   *
   * La sandbox de développement ne joignant plus Neon (port 5432 filtré), la
   * migration SQL 20261222090000_add_whatsapp_inbox_quote ne peut pas être
   * appliquée « à la main » comme celle de l'inbox. On la rejoue donc au boot
   * de l'API (Railway a l'accès DB) : ALTER TABLE IF NOT EXISTS = idempotent,
   * sans effet si la migration a déjà été appliquée par `prisma migrate deploy`.
   */
  onModuleInit(): void {
    void this.ensureQuoteColumns();
  }

  private async ensureQuoteColumns(retries = 4): Promise<void> {
    const stmts = [
      'ALTER TABLE "whatsapp_inbox_messages" ADD COLUMN IF NOT EXISTS "quoted_wamid" TEXT',
      'ALTER TABLE "whatsapp_inbox_messages" ADD COLUMN IF NOT EXISTS "quoted_body" TEXT',
      'ALTER TABLE "whatsapp_inbox_messages" ADD COLUMN IF NOT EXISTS "quoted_sent_at" TIMESTAMPTZ(3)',
    ];
    for (let attempt = 1; attempt <= retries; attempt++) {
      try {
        for (const s of stmts) await this.prisma.$executeRawUnsafe(s);
        this.logger.log('[WHATSAPP INBOX] colonnes de citation garanties (quoted_wamid / quoted_body / quoted_sent_at)');
        return;
      } catch (e: any) {
        this.logger.warn(`ensureQuoteColumns tent. ${attempt}/${retries} : ${e?.message}`);
        if (attempt < retries) await new Promise((r) => setTimeout(r, 4000 * attempt));
      }
    }
    this.logger.error('ensureQuoteColumns : colonnes de citation NON garanties après tous les essais');
  }
  /* ═══════════════════ 1. INGESTION (depuis le webhook Meta) ═══════════════════ */

  /**
   * Ingeste un message ENTRANT du parent (payload `value.messages[i]` du webhook).
   * Idempotent : un wamid déjà traité renvoie messageId=null sans effet.
   */
  async ingestIncoming(params: {
    tenantId: string;
    fromDigits: string; // msg.from (sans « + »)
    profileName?: string | null; // value.contacts[0].profile.name (WA_NAME)
    msg: any;
  }): Promise<IngestResult | null> {
    const { tenantId, fromDigits, profileName, msg } = params;
    const e164 = `+${fromDigits.replace(/\+/g, '')}`;

    // ── Extraction du contenu selon le type Meta ──
    const { type, body, buttonTitle } = this.extractContent(msg);

    // ── Conversation (unique tenantId+phone) ──
    const conversation = await this.findOrCreateConversation(tenantId, e164, profileName);
    if (!conversation) return null;

    // ── Message entrant idempotent (wamid unique) ──
    // ⭐ 2026-12-22 — CITATION : si le parent a répondu à un message précis
    //    (swipe-to-reply WhatsApp), Meta livre msg.context.id = wamid du
    //    message sortant cité. On le résout AVANT la création (inbox puis
    //    whatsapp_logs) et on le stocke sur le message entrant → le fil
    //    affiche la bulle citée (comme WhatsApp natif), sans lookup à la
    //    lecture (pas de N+1 dans listMessages).
    const quoted = await this.resolveQuoted(tenantId, msg?.context?.id).catch(() => null);
    let created;
    try {
      created = await this.prisma.whatsappInboxMessage.create({
        data: {
          tenantId,
          conversationId: conversation.id,
          direction: 'IN',
          type,
          body: body.slice(0, 4000),
          providerId: msg.id ?? null,
          buttonTitle: buttonTitle ?? null,
          status: null,
          ...(quoted
            ? { quotedWamid: quoted.wamid, quotedBody: quoted.body.slice(0, 4000), quotedSentAt: quoted.sentAt }
            : {}),
        },
      });
    } catch (e: any) {
      // P2002 = violation unique → wamid déjà traité (webhook rejoué, CDC §2.5.3)
      if (e?.code === 'P2002') {
        this.logger.warn(`Message WhatsApp entrant déjà traité (${msg.id}) — ignoré`);
        return {
          conversationId: conversation.id,
          messageId: null,
          isNewConversation: false,
          guardianName: conversation.guardianName,
          studentsLabel: conversation.studentsLabel,
          preview: body,
        };
      }
      throw e;
    }

    // ── Mise à jour de la conversation (aperçu + non-lus) ──
    await this.prisma.whatsappConversation.update({
      where: { id: conversation.id },
      data: {
        lastMessageAt: new Date(),
        lastMessagePreview: body.slice(0, 160),
        lastMessageDirection: 'IN',
        unreadCount: { increment: 1 },
        status: 'OPEN',
      },
    });

    // ── ⭐ 2026-12-22 — Backfill des envois API récents de ce numéro ──
    //    Les messages sortants envoyés par l'API (bulletins, reçus,
    //    notifications — envois groupés compris) ne passaient PAS par la
    //    boîte de réception : le fil ne montrait que les réponses du parent,
    //    sans le message auquel il répondait. On matérialise ici les envois
    //    récents (7 jours, dédoublonnés par providerId) DANS le fil, à leur
    //    place chronologique, AVANT la notification temps réel — le
    //    secrétariat ouvre la conversation et voit d'un coup d'œil le
    //    bulletin envoyé puis la réponse du parent (demande promoteur).
    await this.backfillOutbound({
      tenantId,
      conversationId: conversation.id,
      phoneE164: e164,
    }).catch((e) => this.logger.warn(`backfillOutbound(${e164}) : ${e?.message}`));

    // ── Résolution du parent (module RH) — enrichit la conversation si inconnue ──
    const guardian = await this.resolveGuardian(tenantId, e164);
    if (guardian && (!conversation.guardianId || !conversation.studentsLabel)) {
      await this.prisma.whatsappConversation.update({
        where: { id: conversation.id },
        data: {
          guardianId: guardian.guardianId,
          guardianName: guardian.name,
          studentsLabel: guardian.studentsLabel,
        },
      });
    }

    const guardianName = guardian?.name || conversation.guardianName || null;
    const studentsLabel = guardian?.studentsLabel || conversation.studentsLabel || null;

    // ── Notification temps réel du staff connecté de l'école ──
    this.gateway.broadcastWhatsAppInbox(tenantId, 'new', {
      conversationId: conversation.id,
      phone: e164,
      contactName: profileName || conversation.contactName || null,
      guardianName,
      studentsLabel,
      preview: body.slice(0, 160),
      type,
      unreadCount: conversation.unreadCount + 1,
      at: created.createdAt,
    });

    this.logger.log(
      `[WHATSAPP INBOX] Réponse parent reçue : ${e164} → conversation ${conversation.id} (${type})`,
    );

    return {
      conversationId: conversation.id,
      messageId: created.id,
      isNewConversation: false,
      guardianName,
      studentsLabel,
      preview: body,
    };
  }

  /** Extrait type + texte affiché + titre de bouton du payload Meta. */
  private extractContent(msg: any): { type: string; body: string; buttonTitle: string | null } {
    const t: string = msg?.type || 'unknown';
    switch (t) {
      case 'text':
        return { type: 'text', body: String(msg?.text?.body ?? ''), buttonTitle: null };
      case 'button': // bouton rapide d'un template (p. ex. « Confirmer réception »)
        return {
          type: 'button',
          body: String(msg?.button?.text ?? msg?.button?.payload ?? '[bouton]'),
          buttonTitle: String(msg?.button?.text ?? '') || null,
        };
      case 'interactive':
        // Réponse à une liste ou un bouton interactif
        return {
          type: 'interactive',
          body: String(
            msg?.interactive?.button_reply?.title
            ?? msg?.interactive?.list_reply?.title
            ?? '[réponse interactive]',
          ),
          buttonTitle: String(msg?.interactive?.button_reply?.title ?? '') || null,
        };
      case 'image':
      case 'video':
      case 'document':
      case 'audio':
      case 'sticker': {
        const media = msg?.image ?? msg?.video ?? msg?.document ?? msg?.audio ?? msg?.sticker ?? {};
        const caption = media?.caption ? ` ${media.caption}` : '';
        return { type: t, body: `[média ${t}]${caption}`, buttonTitle: null };
      }
      case 'location':
        return {
          type: 'location',
          body: `[position] lat ${msg?.location?.latitude ?? '?'}, lng ${msg?.location?.longitude ?? '?'}`,
          buttonTitle: null,
        };
      case 'contacts':
        return { type: 'contacts', body: '[contact partagé]', buttonTitle: null };
      case 'reaction':
        return { type: 'reaction', body: `[réaction : ${msg?.reaction?.emoji ?? ''}]`, buttonTitle: null };
      case 'template':
        return { type: 'template', body: String(msg?.template?.name ?? '[template]'), buttonTitle: null };
      default:
        return { type: 'unknown', body: `[message ${t}]`, buttonTitle: null };
    }
  }

  /* ═══════════════════ 1-bis. CITATION + BACKFILL ENVOIS API ═══════════════════ */

  /**
   * ⭐ 2026-12-22 — Résout le message sortant cité par le parent.
   *
   * Meta livre `msg.context.id` = wamid du message auquel le parent a répondu.
   * Sources (dans l'ordre) :
   *   1. whatsapp_inbox_messages (direction OUT, providerId = wamid) — les
   *      réponses de l'école et auto-réponses déjà dans le fil ;
   *   2. whatsapp_logs (providerId = wamid) — TOUS les envois de l'API Cloud
   *      passent par un WhatsAppLog dont `message` = corps du template RENDU
   *      (le texte exact reçu par le parent). Couvre aussi les envois antérieurs
   *      à l'existence de la boîte de réception (bulletins envoyés hier, etc.).
   */
  private async resolveQuoted(tenantId: string, quotedWamid?: string | null): Promise<QuotedMessage | null> {
    const wamid = String(quotedWamid ?? '').trim();
    if (!wamid) return null;

    // 1. Message OUT déjà dans le fil (réponse école / auto-réponse)
    const inInbox = await this.prisma.whatsappInboxMessage.findFirst({
      where: { tenantId, providerId: wamid, direction: 'OUT' },
      select: { body: true, createdAt: true },
    });
    if (inInbox) {
      return { wamid, body: inInbox.body, sentAt: inInbox.createdAt };
    }

    // 2. Envoi API (template rendu) retrouvé par son wamid dans les logs
    const log = await this.prisma.whatsappLog.findFirst({
      where: { tenantId, providerId: wamid, provider: 'meta-cloud' },
      select: { message: true, sentAt: true, createdAt: true, templateId: true },
    });
    if (log) {
      const body = log.message?.replace(/^\[réponse automatique\]\s*/, '') || `[message WhatsApp ${wamid}]`;
      return { wamid, body: body.slice(0, 4000), sentAt: log.sentAt ?? log.createdAt };
    }

    // wamid inconnu (envoi très ancien, purge…) — pas de citation affichée
    this.logger.warn(`Citation ${wamid} introuvable (inbox + logs) pour le tenant ${tenantId}`);
    return null;
  }

  /**
   * ⭐ 2026-12-22 — Backfill : matérialise dans le fil les envois API récents.
   *
   * Recherche les logs meta-cloud du tenant adressés à ce numéro (suffixe des
   * 8 derniers chiffres — Meta livre parfois le numéro sans le « 01 » mobile
   * local, cf. webhook §resolveTenantForPhone), sur 7 jours, avec un wamid
   * réel (providerId non null : l'envoi est parti) et un statut non échoué.
   * Chacun devient un message OUT de la conversation, à sa date d'envoi
   * (sentAt), dédoublonné par la contrainte UNIQUE provider_id
   * (createMany skipDuplicates) : réponses école et auto-réponses déjà
   * présentes ne sont jamais dupliquées.
   */
  private async backfillOutbound(params: {
    tenantId: string;
    conversationId: string;
    phoneE164: string;
  }): Promise<void> {
    const { tenantId, conversationId, phoneE164 } = params;
    const suffix = phoneE164.replace(/\D+/g, '').slice(-8);
    if (!suffix) return;

    const since = new Date(Date.now() - 7 * 24 * 3600 * 1000);
    const logs = await this.prisma.whatsappLog.findMany({
      where: {
        tenantId,
        provider: 'meta-cloud',
        providerId: { not: null },
        recipient: { endsWith: suffix, not: 'incoming' },
        status: { in: ['ACCEPTED', 'SENT', 'DELIVERED', 'READ'] },
        createdAt: { gte: since },
      },
      select: {
        providerId: true,
        message: true,
        templateId: true,
        status: true,
        sentAt: true,
        createdAt: true,
        recipientName: true,
      },
      orderBy: { createdAt: 'asc' },
      take: 50,
    });
    if (logs.length === 0) return;

    // Dédoublonnage mémoire + filtrage des auto-réponses déjà dans le fil :
    // un log sans templateId est une réponse libre (reply/auto) → déjà
    // insérée par reply()/sendAutoReply() au même wamid → skipDuplicates
    // protège, mais on évite de compter sur le moteur pour les évidents.
    const rows = logs
      .filter((l) => l.providerId && (l.templateId || l.message?.startsWith('[réponse automatique]')))
      .map((l) => ({
        tenantId,
        conversationId,
        direction: 'OUT' as const,
        type: l.templateId ? 'template' : 'text',
        body: (l.message || '[message WhatsApp]').slice(0, 4000),
        providerId: l.providerId!,
        status: l.status,
        logId: null as string | null,
        isAutoReply: false,
        createdAt: l.sentAt ?? l.createdAt,
      }));

    if (rows.length > 0) {
      const res = await this.prisma.whatsappInboxMessage.createMany({
        data: rows,
        skipDuplicates: true,
      });
      if (res.count > 0) {
        this.logger.log(
          `[WHATSAPP INBOX] backfill : ${res.count} envoi(s) API ajouté(s) au fil de ${phoneE164} (conversation ${conversationId})`,
        );
      }
    }
  }


  /* ═══════════════════ 2. RÉSOLUTION DU PARENT (module RH) ═══════════════════ */

  /**
   * Retrouve le parent (guardian) d'une école à partir de son numéro WhatsApp.
   * Stratégie (numéros saisis de façons variées dans les écoles) :
   *   1. correspondance exacte E.164 (+229…) ;
   *   2. correspondance exacte en chiffres purs (2290161231487 / 0161231487) ;
   *   3. suffixe : les 8 derniers chiffres du numéro Meta correspondent à la
   *      fin du numéro saisi (formats locaux 01 61 23 14 87).
   * Cache mémoire 5 min par école pour limiter les scans.
   */
  async resolveGuardian(
    tenantId: string,
    phoneE164: string,
  ): Promise<{ guardianId: string; name: string; studentsLabel: string | null } | null> {
    const metaDigits = phoneE164.replace(/\D+/g, ''); // 2290161231487
    const last8 = metaDigits.slice(-8);

    const list = await this.loadTenantGuardians(tenantId);
    if (list.length === 0) return null;

    // 1 + 2 : exact E.164 / chiffres purs
    let hit = list.find((g) => g.digits === metaDigits || g.e164 === phoneE164);
    // 3 : suffixe de 8 chiffres (numéros locaux saisis sans indicatif)
    if (!hit && last8.length >= 7) {
      hit = list.find((g) => g.digits.endsWith(last8));
    }
    if (!hit) return null;

    const name = [hit.firstName, hit.lastName].filter(Boolean).join(' ').trim() || hit.phone;
    const studentsLabel = hit.studentNames.length > 0 ? hit.studentNames.join(', ') : null;
    return { guardianId: hit.id, name, studentsLabel };
  }

  /** Charge (et met en cache) les parents + leurs élèves pour une école. */
  private async loadTenantGuardians(tenantId: string): Promise<GuardianRow[]> {
    const cached = this.guardianCache.get(tenantId);
    if (cached && Date.now() - cached.loadedAt < GUARDIAN_CACHE_TTL_MS) {
      return cached.list;
    }
    let rows: GuardianRow[] = [];
    try {
      const guardians = await this.prisma.guardian.findMany({
        where: { tenantId },
        select: {
          id: true,
          firstName: true,
          lastName: true,
          phone: true,
          studentGuardians: {
            select: {
              isPrimary: true,
              student: { select: { firstName: true, lastName: true } },
            },
          },
        },
      });
      rows = guardians.map((g) => ({
        id: g.id,
        firstName: g.firstName,
        lastName: g.lastName,
        phone: g.phone ?? '',
        e164: (g.phone ?? '').replace(/\s+/g, ''),
        digits: (g.phone ?? '').replace(/\D+/g, ''),
        studentNames: g.studentGuardians
          .sort((a, b) => Number(b.isPrimary) - Number(a.isPrimary))
          .map((sg) => [sg.student?.firstName, sg.student?.lastName].filter(Boolean).join(' '))
          .filter(Boolean),
      }));
    } catch (e: any) {
      this.logger.warn(`loadTenantGuardians(${tenantId}) : ${e?.message}`);
    }
    this.guardianCache.set(tenantId, { list: rows, loadedAt: Date.now() });
    return rows;
  }

  /** Retrouve ou crée la conversation d'un numéro (unique tenantId+phone). */
  private async findOrCreateConversation(tenantId: string, phone: string, profileName?: string | null) {
    try {
      return await this.prisma.whatsappConversation.upsert({
        where: { tenantId_phone: { tenantId, phone } },
        create: {
          tenantId,
          phone,
          contactName: profileName || null,
        },
        update: { contactName: profileName || undefined },
      });
    } catch (e: any) {
      // Course concurrente (2 webhooks simultanés) → relecture
      if (e?.code === 'P2002') {
        return this.prisma.whatsappConversation.findUnique({
          where: { tenantId_phone: { tenantId, phone } },
        });
      }
      throw e;
    }
  }

  /* ═══════════════════ 3. CONSULTATION (API Helm Connect) ═══════════════════ */

  /** Liste paginée des conversations d'une école (tri : dernier message). */
  async listConversations(params: {
    tenantId: string;
    search?: string;
    status?: string;
    page: number;
    pageSize: number;
  }) {
    const page = Math.max(1, params.page);
    const pageSize = Math.min(100, Math.max(5, params.pageSize));
    const where: Prisma.WhatsappConversationWhereInput = {
      tenantId: params.tenantId,
      ...(params.status ? { status: params.status } : {}),
      ...(params.search
        ? {
            OR: [
              { phone: { contains: params.search } },
              { contactName: { contains: params.search, mode: 'insensitive' } },
              { guardianName: { contains: params.search, mode: 'insensitive' } },
              { studentsLabel: { contains: params.search, mode: 'insensitive' } },
              { lastMessagePreview: { contains: params.search, mode: 'insensitive' } },
            ],
          }
        : {}),
    };

    const [data, total, unreadAgg] = await this.prisma.$transaction([
      this.prisma.whatsappConversation.findMany({
        where,
        orderBy: { lastMessageAt: 'desc' },
        skip: (page - 1) * pageSize,
        take: pageSize,
      }),
      this.prisma.whatsappConversation.count({ where }),
      this.prisma.whatsappConversation.aggregate({
        where: { tenantId: params.tenantId, status: 'OPEN' },
        _sum: { unreadCount: true },
      }),
    ]);

    return {
      data,
      total,
      page,
      pageSize,
      totalPages: Math.ceil(total / pageSize),
      unreadTotal: unreadAgg._sum.unreadCount ?? 0,
    };
  }

  /** Fil d'une conversation (chronologique) + état de la fenêtre de réponse 24 h. */
  async listMessages(conversationId: string, tenantId: string, page = 1, pageSize = 50) {
    const conversation = await this.prisma.whatsappConversation.findFirst({
      where: { id: conversationId, tenantId },
    });
    if (!conversation) {
      throw new BadRequestException('Conversation introuvable pour cette école');
    }
    const pageSizeSafe = Math.min(200, Math.max(10, pageSize));
    // ⭐ 2026-12-22 — Backfill aussi À L'OUVERTURE du fil (idempotent) :
    //    les conversations créées AVANT le déploiement de la citation ne
    //    montraient leurs envois API qu'à la PROCHAINE réponse du parent.
    //    En exécutant le backfill ici aussi (createMany skipDuplicates →
    //    jamais de doublon, coût borné : 1 recherche de logs par ouverture),
    //    le fil affiche déjà ses bulletins/messages API à la première
    //    ouverture — exactement l'attente promoteur (« avoir rapidement une
    //    idée du message qui a été envoyé »).
    await this.backfillOutbound({
      tenantId,
      conversationId,
      phoneE164: conversation.phone,
    }).catch((e) => this.logger.warn(`backfillOutbound(lecture ${conversationId}) : ${e?.message}`));
    const [data, total] = await this.prisma.$transaction([
      this.prisma.whatsappInboxMessage.findMany({
        where: { conversationId, tenantId },
        orderBy: { createdAt: 'asc' },
        skip: Math.max(0, (page - 1)) * pageSizeSafe,
        take: pageSizeSafe,
      }),
      this.prisma.whatsappInboxMessage.count({ where: { conversationId, tenantId } }),
    ]);
    return {
      conversation,
      data,
      total,
      page,
      pageSize: pageSizeSafe,
      totalPages: Math.ceil(total / pageSizeSafe),
      window: this.computeWindow(data),
    };
  }

  /** État de la fenêtre de service 24 h à partir des messages du fil. */
  private computeWindow(messages: Array<{ direction: string; createdAt: Date }>): {
    open: boolean;
    expiresAt: string | null;
    remainingMs: number;
  } {
    const lastIn = [...messages].reverse().find((m) => m.direction === 'IN');
    if (!lastIn) return { open: false, expiresAt: null, remainingMs: 0 };
    const expires = lastIn.createdAt.getTime() + SERVICE_WINDOW_MS;
    const remaining = expires - Date.now();
    return {
      open: remaining > 0,
      expiresAt: new Date(expires).toISOString(),
      remainingMs: Math.max(0, remaining),
    };
  }

  /** Marque la conversation comme lue (reset du compteur de non-lus). */
  async markRead(conversationId: string, tenantId: string): Promise<{ ok: true }> {
    const res = await this.prisma.whatsappConversation.updateMany({
      where: { id: conversationId, tenantId },
      data: { unreadCount: 0 },
    });
    if (res.count === 0) {
      throw new BadRequestException('Conversation introuvable pour cette école');
    }
    return { ok: true };
  }

  /** Statistiques d'en-tête de la boîte de réception (bandeau Helm Connect). */
  async getStats(tenantId: string) {
    const since24h = new Date(Date.now() - SERVICE_WINDOW_MS);
    const [total, unreadAgg, open, answered24h, in24h] = await this.prisma.$transaction([
      this.prisma.whatsappConversation.count({ where: { tenantId } }),
      this.prisma.whatsappConversation.aggregate({
        where: { tenantId, status: 'OPEN' },
        _sum: { unreadCount: true },
      }),
      this.prisma.whatsappConversation.count({ where: { tenantId, status: 'OPEN' } }),
      this.prisma.whatsappInboxMessage.count({
        where: { tenantId, direction: 'OUT', isAutoReply: false, createdAt: { gte: since24h } },
      }),
      this.prisma.whatsappInboxMessage.count({
        where: { tenantId, direction: 'IN', createdAt: { gte: since24h } },
      }),
    ]);
    return {
      totalConversations: total,
      openConversations: open,
      unreadTotal: unreadAgg._sum.unreadCount ?? 0,
      incomingLast24h: in24h,
      repliesLast24h: answered24h,
    };
  }

  /* ═══════════════════ 4. RÉPONSE DE L'ÉCOLE ═══════════════════ */

  /**
   * Réponse manuelle du staff dans une conversation.
   * Contrat Meta (CDC §2.3) : message libre autorisé seulement si le dernier
   * message du parent date de moins de 24 h — sinon EXPIRED_WINDOW.
   */
  async reply(conversationId: string, tenantId: string, text: string, senderName?: string) {
    const trimmed = (text ?? '').trim();
    if (!trimmed) {
      throw new BadRequestException('Le message de réponse est vide');
    }

    const conversation = await this.prisma.whatsappConversation.findFirst({
      where: { id: conversationId, tenantId },
    });
    if (!conversation) {
      throw new BadRequestException('Conversation introuvable pour cette école');
    }

    // ── Fenêtre de service 24 h (dernier message IN du parent) ──
    const lastIn = await this.prisma.whatsappInboxMessage.findFirst({
      where: { conversationId, direction: 'IN' },
      orderBy: { createdAt: 'desc' },
      select: { createdAt: true },
    });
    if (!lastIn || Date.now() - lastIn.createdAt.getTime() > SERVICE_WINDOW_MS) {
      throw new BadRequestException(
        JSON.stringify({
          code: 'EXPIRED_WINDOW',
          message:
            "La fenêtre de réponse de 24 heures est expirée : le dernier message de ce parent date de plus de 24 h. Renvoyez un modèle WhatsApp approuvé depuis le flux d'envoi normal.",
        }),
      );
    }

    // ── Envoi réel via l'API Cloud Meta ──
    const sent = await this.sendSchoolText(tenantId, conversation.phone, trimmed);
    if (!sent.ok) {
      throw new BadRequestException(
        JSON.stringify({ code: 'META_ERROR', message: sent.error || 'Échec de l’envoi Meta' }),
      );
    }

    // ── Journal de traçabilité (whatsapp_logs, hors crédits : service 24 h gratuit) ──
    let logId: string | null = null;
    try {
      const log = await this.prisma.whatsappLog.create({
        data: {
          tenantId,
          category: 'COMMUNICATION',
          module: 'communication',
          recipient: conversation.phone,
          recipientType: 'PARENT',
          message: trimmed.slice(0, 4000),
          status: 'SENT',
          provider: 'meta-cloud',
          providerId: sent.wamid ?? null,
          sentAt: new Date(),
          triggeredBy: 'STAFF',
        },
      });
      logId = log.id;
    } catch {
      /* journalisation best-effort */
    }

    // ── Message OUT dans le fil ──
    const message = await this.prisma.whatsappInboxMessage.create({
      data: {
        tenantId,
        conversationId,
        direction: 'OUT',
        type: 'text',
        body: trimmed.slice(0, 4000),
        providerId: sent.wamid ?? null,
        status: 'SENT',
        logId,
        sentByName: senderName || null,
      },
    });

    // ── Aperçu de la conversation ──
    await this.prisma.whatsappConversation.update({
      where: { id: conversationId },
      data: {
        lastMessageAt: new Date(),
        lastMessagePreview: trimmed.slice(0, 160),
        lastMessageDirection: 'OUT',
      },
    });

    // ── Temps réel : le fil s'ouvre sur la réponse dans les autres onglets ──
    this.gateway.broadcastWhatsAppInbox(tenantId, 'message', {
      conversationId,
      message,
      window: { open: false, expiresAt: null, remainingMs: 0 },
    });

    return message;
  }

  /**
   * Réponse automatique du numéro de l'école (1×/24 h, appelée par le webhook).
   * Aucune exception : échec → log + retour neutre (le webhook ne doit pas casser).
   */
  async sendAutoReply(tenantId: string, phoneE164: string, text: string): Promise<void> {
    try {
      // ⭐ 2026-12-22 v3 — conversation retrouvée UNE seule fois : si elle
      //    n'existe pas et ne peut être créée, on trace et on sort (l'ancien
      //    code créait le message OUT avec conversationId '' → violation FK →
      //    catch global → auto-réponse perdue sans trace exploitable).
      const conv = await this.findOrCreateConversation(tenantId, phoneE164);
      if (!conv) {
        this.logger.warn(`sendAutoReply(${phoneE164}) : conversation introuvable (tenant ${tenantId})`);
        return;
      }
      const sent = await this.sendSchoolText(tenantId, phoneE164, text);
      await this.prisma.whatsappInboxMessage.create({
        data: {
          tenantId,
          conversationId: conv.id,
          direction: 'OUT',
          type: 'text',
          body: text.slice(0, 4000),
          providerId: sent.wamid ?? null,
          status: sent.ok ? 'SENT' : 'FAILED',
          errorMessage: sent.ok ? null : (sent.error ?? null),
          isAutoReply: true,
        },
      });
      if (sent.ok) {
        await this.prisma.whatsappConversation.update({
          where: { id: conv.id },
          data: {
            lastMessageAt: new Date(),
            lastMessagePreview: text.slice(0, 160),
            lastMessageDirection: 'OUT',
          },
        });
      } else {
        this.logger.warn(`sendAutoReply(${phoneE164}) : échec Meta — ${sent.error}`);
      }
    } catch (e: any) {
      this.logger.warn(`sendAutoReply(${phoneE164}) : ${e?.message}`);
    }
  }

  /* ═══════════════════ 5. ENVOI BAS NIVEAU (API Cloud Meta) ═══════════════════ */

  /**
   * Message libre texte via l'API Cloud (réponse dans la fenêtre 24 h — gratuit
   * chez Meta, donc AUCUN passage par la chaîne de crédits des templates).
   * Mode simulation : trace uniquement (aucun appel réseau).
   */
  private async sendSchoolText(
    tenantId: string,
    toE164: string,
    text: string,
  ): Promise<{ ok: boolean; wamid?: string; error?: string }> {
    if (this.cloud.mode === 'simulation') {
      this.logger.log(`[WHATSAPP][SIMULATION] réponse libre → ${toE164} : ${text}`);
      return { ok: true };
    }
    const token = this.config.get<string>('WHATSAPP_ACCESS_TOKEN', '');
    const sender = await this.cloud.resolveSender(tenantId);
    if (!token || !sender?.phoneNumberId) {
      return { ok: false, error: 'Numéro WhatsApp de l’école non configuré (WHATSAPP_ACCESS_TOKEN / phoneNumberId)' };
    }
    try {
      const controller = new AbortController();
      const timeout = setTimeout(() => controller.abort(), 15000);
      const res = await fetch(
        `https://graph.facebook.com/${this.cloud.apiVersion}/${sender.phoneNumberId}/messages`,
        {
          method: 'POST',
          headers: {
            Authorization: `Bearer ${token}`,
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({
            messaging_product: 'whatsapp',
            recipient_type: 'individual',
            to: toE164.replace(/\+/g, ''),
            type: 'text',
            text: { preview_url: false, body: text },
          }),
          signal: controller.signal,
        },
      );
      clearTimeout(timeout);
      const json: any = await res.json().catch(() => null);
      if (!res.ok) {
        const err = json?.error?.message || `HTTP ${res.status}`;
        this.logger.warn(`sendSchoolText(${toE164}) : ${err}`);
        return { ok: false, error: String(err).slice(0, 300) };
      }
      return { ok: true, wamid: json?.messages?.[0]?.id };
    } catch (e: any) {
      this.logger.warn(`sendSchoolText(${toE164}) : ${e?.message}`);
      return { ok: false, error: e?.message };
    }
  }
}

/** Ligne de cache parents (résolution par numéro). */
interface GuardianRow {
  id: string;
  firstName: string;
  lastName: string;
  phone: string;
  e164: string;
  digits: string;
  studentNames: string[];
}
