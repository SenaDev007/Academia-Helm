import 'package:dio/dio.dart';

import '../../../core/constants/api_constants.dart';
import 'connect_rich_text.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository HELM CONNECT — parité 100 % avec `WhatsAppChat.tsx` (web).
//
// Chaque méthode consomme EXACTEMENT le même endpoint NestJS que le BFF web
// (apps/web-app/src/app/api/chat/[[...path]]/route.ts ne fait que proxifier
// /chat/*) → mêmes données, même rendu. Les agrégats de démarrage passent par
// le BFF MOBILE (GET /mobile-bff/connect/bootstrap) — zéro dépendance Vercel.
//
// Référence backend : apps/api-server/src/communication/chat.controller.ts,
// helm-connect-v2.controller.ts, poll.controller.ts, announcement.controller.ts,
// call-signal.controller.ts (signatures vérifiées le 2026-12-11).
// ═══════════════════════════════════════════════════════════════════════════

// ─── Helpers de parsing tolérants (snake_case ET camelCase) ─────────────────

String? _s(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

int _i(dynamic v) => v is int ? v : (v is num ? v.toInt() : 0);

bool _b(dynamic v) => v == true || v == 'true' || v == 1 || v == '1';

List<Map<String, dynamic>> _asMapList(dynamic data,
    {List<String> keys = const <String>[]}) {
  final List<dynamic> list = data is List
      ? data
      : (data is Map
          ? () {
              for (final String k in keys) {
                final dynamic v = data[k];
                if (v is List) return v;
              }
              return data['data'] as List<dynamic>? ??
                  data['items'] as List<dynamic>? ??
                  const [];
            }()
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

/// Résout l'URL absolue d'un média/pièce jointe : l'URL stockée est soit une
/// URL publique complète (R2/S3/Vercel Blob), soit un chemin relatif servi
/// publiquement par GET /chat/files/... — dans ce cas on préfixe l'origine
/// de l'API (même logique que le web : même domaine d'images).
String? resolveMediaUrl(dynamic raw) {
  final String? url = _s(raw);
  if (url == null || url.isEmpty) return null;
  if (url.startsWith('http://') || url.startsWith('https://')) return url;
  if (url.startsWith('/')) return '${ApiConstants.prodApiBase}$url';
  return url;
}

// ─── Réaction emoji d'un message ─────────────────────────────────────────────

class ConnectReaction {
  final String emoji;
  final List<String> userIds;
  const ConnectReaction({required this.emoji, required this.userIds});

  bool contains(String userId) => userIds.contains(userId);

  factory ConnectReaction.fromJson(Map<String, dynamic> json) {
    final dynamic raw = json['userIds'] ?? json['users'] ?? const [];
    return ConnectReaction(
      emoji: _s(json['emoji']) ?? '',
      userIds: raw is List
          ? raw.map((dynamic e) => e.toString()).toList()
          : const <String>[],
    );
  }
}

// ─── Option de sondage ───────────────────────────────────────────────────────

class ConnectPollOption {
  final String id;
  final String label;
  final List<String> voterIds;
  const ConnectPollOption({required this.id, required this.label, required this.voterIds});

  int get votes => voterIds.length;

  factory ConnectPollOption.fromJson(Map<String, dynamic> json) {
    final dynamic raw = json['voterIds'] ?? json['votes'] ?? json['voters'] ?? const [];
    return ConnectPollOption(
      id: _s(json['id']) ?? _s(json['optionId']) ?? '',
      label: _s(json['label']) ?? _s(json['text']) ?? '',
      voterIds: raw is List
          ? raw.map((dynamic e) => e is Map ? _s(e['userId']) ?? '' : e.toString()).toList()
          : const <String>[],
    );
  }
}

class ConnectPoll {
  final String id;
  final String question;
  final List<ConnectPollOption> options;
  final bool multipleChoice;
  final bool anonymous;
  final bool closed;
  const ConnectPoll({
    required this.id,
    required this.question,
    required this.options,
    required this.multipleChoice,
    required this.anonymous,
    required this.closed,
  });

  int get totalVotes => options.fold<int>(0, (int s, ConnectPollOption o) => s + o.votes);

  factory ConnectPoll.fromJson(Map<String, dynamic> json) {
    final dynamic opts = json['options'] ?? const [];
    return ConnectPoll(
      id: _s(json['id']) ?? '',
      question: _s(json['question']) ?? '',
      options: opts is List
          ? opts
              .whereType<Map<String, dynamic>>()
              .map(ConnectPollOption.fromJson)
              .toList()
          : const <ConnectPollOption>[],
      multipleChoice: _b(json['multipleChoice'] ?? json['multiple_choice']),
      anonymous: _b(json['anonymous']),
      closed: _b(json['closed'] ?? json['isClosed']),
    );
  }
}

// ─── Participant d'une conversation ──────────────────────────────────────────

class ConnectParticipant {
  final String userId;
  final String? firstName;
  final String? lastName;
  final String? roleLabel;
  final String? role; // rôle DANS la conversation : ADMIN/MODERATOR/MEMBER
  final bool muted;
  final String? avatarUrl;
  final bool isOnline;

  const ConnectParticipant({
    required this.userId,
    this.firstName,
    this.lastName,
    this.roleLabel,
    this.role,
    required this.muted,
    this.avatarUrl,
    this.isOnline = false,
  });

  String get fullName => '${lastName ?? ''} ${firstName ?? ''}'.trim();

  factory ConnectParticipant.fromJson(Map<String, dynamic> json) =>
      ConnectParticipant(
        userId: _s(json['userId'] ?? json['user_id'] ?? json['id']) ?? '',
        firstName: _s(json['firstName'] ?? json['first_name']),
        lastName: _s(json['lastName'] ?? json['last_name']),
        roleLabel: _s(json['role_label'] ?? json['roleLabel']),
        role: _s(json['role']),
        muted: _b(json['muted']),
        avatarUrl: resolveMediaUrl(json['avatarUrl'] ?? json['avatar_url']),
        isOnline: _b(json['isOnline'] ?? json['online']),
      );
}

// ─── Conversation ────────────────────────────────────────────────────────────

class ConnectConversation {
  final String id;
  final String type; // DIRECT | GROUP | CHANNEL
  final String? name;
  final String? description;
  final String? category; // Communautés : CLASS/PARENTS/TEACHERS/STAFF/ADMIN/OTHER
  final String? lastMessagePreview;
  final String? lastMessageSenderId;
  final String? lastMessageAt;
  final int unreadCount;
  final List<ConnectParticipant> participants;
  final int slowModeSeconds;
  final bool archived;

  const ConnectConversation({
    required this.id,
    required this.type,
    this.name,
    this.description,
    this.category,
    this.lastMessagePreview,
    this.lastMessageSenderId,
    this.lastMessageAt,
    required this.unreadCount,
    required this.participants,
    this.slowModeSeconds = 0,
    this.archived = false,
  });

  bool get isGroup => type != 'DIRECT';

  /// Aperçu du dernier message MASQUÉ (chiffré E2E → « 🔒 Message chiffré »,
  /// HTML retiré) — miroir exact de la liste de conversations web.
  String get maskedPreview => connectMaskPreview(lastMessagePreview);

  /// Rôle du membre courant (parmi les participants parsés) — null si absent.
  String? roleFor(String myId) {
    for (final ConnectParticipant p in participants) {
      if (p.userId == myId) return p.role;
    }
    return null;
  }

  /// Titre affiché : nom du groupe, sinon l'autre participant (1-to-1).
  String titleFor(String myId) {
    if (isGroup) {
      return (name != null && name!.isNotEmpty) ? name! : 'Groupe';
    }
    for (final ConnectParticipant p in participants) {
      if (p.userId != myId && p.fullName.isNotEmpty) return p.fullName;
    }
    return name ?? 'Conversation';
  }

  /// Sous-titre direct (web : sous-titre du groupe = nom des membres).
  String subtitleFor(String myId) {
    if (!isGroup) return 'Conversation directe';
    final List<String> names = participants
        .where((ConnectParticipant p) => p.userId != myId && p.fullName.isNotEmpty)
        .map((ConnectParticipant p) => p.fullName)
        .toList();
    if (names.isEmpty) return '${participants.length} participant(s)';
    return names.length <= 3
        ? names.join(', ')
        : '${names.take(3).join(', ')} +${names.length - 3}';
  }

  factory ConnectConversation.fromJson(Map<String, dynamic> json) {
    final List<Map<String, dynamic>> parts = json['participants'] is List
        ? (json['participants'] as List)
            .whereType<Map<String, dynamic>>()
            .toList()
        : const <Map<String, dynamic>>[];
    return ConnectConversation(
      id: _s(json['id']) ?? '',
      type: _s(json['type']) ?? 'DIRECT',
      name: _s(json['name']),
      description: _s(json['description']),
      category: _s(json['category'] ?? json['metadata']?['category']),
      lastMessagePreview: _s(json['lastMessagePreview'] ?? json['lastMessage']?['content']),
      lastMessageSenderId: _s(json['lastMessageSenderId'] ?? json['lastMessage']?['senderId']),
      lastMessageAt: _s(json['lastMessageAt'] ?? json['updatedAt']),
      unreadCount: _i(json['unreadCount'] ?? json['unread_count']),
      participants: parts.map(ConnectParticipant.fromJson).toList(),
      slowModeSeconds: _i(json['slowModeSeconds'] ?? json['slow_mode_seconds']),
      archived: _b(json['archived']),
    );
  }
}

// ─── Message ─────────────────────────────────────────────────────────────────

class ConnectMessage {
  final String id;
  final String conversationId;
  final String senderId;
  final String type; // TEXT | IMAGE | DOCUMENT | AUDIO | POLL | STICKER | GIF
  final String? content;
  final String? attachmentUrl;
  final String? attachmentName;
  final int? attachmentSize;
  final String? attachmentMime;
  final int? duration; // message vocal (secondes)
  final String? createdAt;
  final String? editedAt;
  final String? deletedAt;
  final String? deliveredAt; // accusé de livraison (✓✓ gris)
  final String? readAt; // accusé de lecture (✓✓ bleu)
  final bool isImportant;
  final bool isPinned;
  final String? replyToId;
  final String? replyToContent;
  final String? replyToSenderName;
  final List<ConnectReaction> reactions;
  final ConnectPoll? poll;
  final String? senderFirstName;
  final String? senderLastName;
  final String? senderAvatarUrl;

  const ConnectMessage({
    required this.id,
    this.conversationId = '',
    required this.senderId,
    required this.type,
    this.content,
    this.attachmentUrl,
    this.attachmentName,
    this.attachmentSize,
    this.attachmentMime,
    this.duration,
    this.createdAt,
    this.editedAt,
    this.deletedAt,
    this.deliveredAt,
    this.readAt,
    this.isImportant = false,
    this.isPinned = false,
    this.replyToId,
    this.replyToContent,
    this.replyToSenderName,
    this.reactions = const <ConnectReaction>[],
    this.poll,
    this.senderFirstName,
    this.senderLastName,
    this.senderAvatarUrl,
  });

  bool get isDeleted => deletedAt != null;
  bool get isEdited => editedAt != null;
  bool get isLocal => id.startsWith('local-');
  bool get isMedia =>
      type == 'IMAGE' || type == 'DOCUMENT' || type == 'AUDIO' || type == 'GIF' || type == 'STICKER';

  /// Message chiffré E2E (« E2E:… », miroir de isEncrypted du web).
  bool get isE2EE => content != null && content!.startsWith('E2E:');

  String get senderName =>
      '${senderLastName ?? ''} ${senderFirstName ?? ''}'.trim();

  /// Aperçu 1-ligne (liste de conversations, notifications) — le chiffré
  /// E2E est masqué « 🔒 Message chiffré » et le HTML retiré, exactement
  /// comme la ligne liste du web (isEncrypted ? '🔒 …' : stripHtml(…)).
  String previewText() {
    if (isDeleted) return 'Message supprimé';
    switch (type) {
      case 'IMAGE':
        return content?.isNotEmpty == true
            ? connectMaskPreview(content)
            : '📷 Photo';
      case 'DOCUMENT':
        return '📄 ${attachmentName ?? 'Document'}';
      case 'AUDIO':
        return '🎤 Message vocal';
      case 'GIF':
        return 'GIF';
      case 'STICKER':
        return 'Sticker';
      case 'POLL':
        return '📊 Sondage : ${poll?.question ?? content ?? ''}';
      default:
        return connectMaskPreview(content);
    }
  }

  factory ConnectMessage.fromJson(Map<String, dynamic> json) {
    final dynamic reactionsRaw = json['reactions'];
    final dynamic pollRaw = json['poll'] ?? json['pollData'];
    final dynamic reply = json['replyTo'] is Map<String, dynamic>
        ? json['replyTo'] as Map<String, dynamic>
        : null;
    return ConnectMessage(
      id: _s(json['id']) ?? '',
      conversationId: _s(json['conversationId'] ?? json['conversation_id']) ?? '',
      senderId: _s(json['senderId'] ?? json['sender_id']) ?? '',
      type: (_s(json['type']) ?? 'TEXT').toUpperCase(),
      content: _s(json['content']),
      attachmentUrl: resolveMediaUrl(json['attachmentUrl'] ?? json['attachment_url']),
      attachmentName: _s(json['attachmentName'] ?? json['attachment_name']),
      attachmentSize: json['attachmentSize'] != null ? _i(json['attachmentSize']) : null,
      attachmentMime: _s(json['attachmentMime'] ?? json['mimeType'] ?? json['mime_type']),
      duration: json['duration'] != null ? _i(json['duration']) : null,
      createdAt: _s(json['createdAt'] ?? json['created_at']),
      editedAt: _s(json['editedAt'] ?? json['edited_at']),
      deletedAt: _s(json['deletedAt'] ?? json['deleted_at']),
      deliveredAt: _s(json['deliveredAt'] ?? json['delivered_at']),
      readAt: _s(json['readAt'] ?? json['read_at']),
      isImportant: _b(json['isImportant'] ?? json['is_important']),
      isPinned: _b(json['isPinned'] ?? json['pinned'] ?? json['is_pinned']),
      replyToId: _s(json['replyToId'] ?? json['reply_to_id']),
      replyToContent: reply != null ? _s(reply['content']) : _s(json['replyToContent']),
      replyToSenderName: reply != null
          ? '${_s(reply['senderLastName']) ?? ''} ${_s(reply['senderFirstName']) ?? ''}'.trim()
          : _s(json['replyToSenderName']),
      reactions: reactionsRaw is List
          ? reactionsRaw
              .whereType<Map<String, dynamic>>()
              .map(ConnectReaction.fromJson)
              .toList()
          : const <ConnectReaction>[],
      poll: pollRaw is Map<String, dynamic> ? ConnectPoll.fromJson(pollRaw) : null,
      senderFirstName: _s(json['senderFirstName'] ?? json['sender']?['firstName']),
      senderLastName: _s(json['senderLastName'] ?? json['sender']?['lastName']),
      senderAvatarUrl:
          resolveMediaUrl(json['senderAvatarUrl'] ?? json['sender']?['avatarUrl']),
    );
  }
}

// ─── Utilisateur (résultats de recherche, membres invitable) ─────────────────

class ConnectUser {
  final String id;
  final String? firstName;
  final String? lastName;
  final String? email;
  final String? phone;
  final String? role;
  final String? roleLabel;
  final String? avatarUrl;
  final bool isOnline;

  const ConnectUser({
    required this.id,
    this.firstName,
    this.lastName,
    this.email,
    this.phone,
    this.role,
    this.roleLabel,
    this.avatarUrl,
    this.isOnline = false,
  });

  String get fullName => '${lastName ?? ''} ${firstName ?? ''}'.trim();

  factory ConnectUser.fromJson(Map<String, dynamic> json) => ConnectUser(
        id: _s(json['id'] ?? json['userId']) ?? '',
        firstName: _s(json['firstName']),
        lastName: _s(json['lastName']),
        email: _s(json['email']),
        phone: _s(json['phone'] ?? json['phoneNumber']),
        role: _s(json['role']),
        roleLabel: _s(json['roleLabel'] ?? json['role_label']),
        avatarUrl: resolveMediaUrl(json['avatarUrl']),
        isOnline: _b(json['isOnline'] ?? json['online']),
      );
}

// ─── Invitation ──────────────────────────────────────────────────────────────

class ConnectInvitation {
  final String id;
  final String? senderName;
  final String? recipientName;
  final String? recipientEmail;
  final String? message;
  final String? createdAt;
  const ConnectInvitation({
    required this.id,
    this.senderName,
    this.recipientName,
    this.recipientEmail,
    this.message,
    this.createdAt,
  });

  factory ConnectInvitation.fromJson(Map<String, dynamic> json) =>
      ConnectInvitation(
        id: _s(json['id']) ?? '',
        senderName: _s(json['senderName'] ??
            '${json['sender']?['lastName'] ?? ''} ${json['sender']?['firstName'] ?? ''}'.trim()),
        recipientName: _s(json['recipientName'] ?? json['recipient_name']),
        recipientEmail: _s(json['recipientEmail'] ?? json['recipient_email']),
        message: _s(json['message']),
        createdAt: _s(json['createdAt']),
      );
}

// ─── Canal broadcast ─────────────────────────────────────────────────────────

class ConnectChannel {
  final String id;
  final String name;
  final String? description;
  final int subscriberCount;
  final bool isSubscribed;
  final String? createdAt;
  const ConnectChannel({
    required this.id,
    required this.name,
    this.description,
    required this.subscriberCount,
    required this.isSubscribed,
    this.createdAt,
  });

  factory ConnectChannel.fromJson(Map<String, dynamic> json) => ConnectChannel(
        id: _s(json['id']) ?? '',
        name: _s(json['name']) ?? 'Canal',
        description: _s(json['description']),
        subscriberCount: _i(json['subscriberCount'] ?? json['subscribers']?['length']),
        isSubscribed: _b(json['isSubscribed'] ?? json['subscribed']),
        createdAt: _s(json['createdAt']),
      );
}

// ─── Annonce officielle ──────────────────────────────────────────────────────

class ConnectAnnouncement {
  final String id;
  final String title;
  final String body;
  final String priority; // INFO | ANNOUNCEMENT | IMPORTANT | URGENT
  final String targetType;
  final String? authorName;
  final bool requiresConfirmation;
  final bool hasConfirmed;
  final bool hasRead;
  final String? publishedAt;
  final String? scheduledAt;
  final String? expiresAt;
  final int readCount;
  final int targetCount;
  final List<String> attachmentUrls;

  const ConnectAnnouncement({
    required this.id,
    required this.title,
    required this.body,
    required this.priority,
    required this.targetType,
    this.authorName,
    required this.requiresConfirmation,
    this.hasConfirmed = false,
    this.hasRead = false,
    this.publishedAt,
    this.scheduledAt,
    this.expiresAt,
    this.readCount = 0,
    this.targetCount = 0,
    this.attachmentUrls = const <String>[],
  });

  factory ConnectAnnouncement.fromJson(Map<String, dynamic> json) {
    final dynamic atts = json['attachments'];
    return ConnectAnnouncement(
      id: _s(json['id']) ?? '',
      title: _s(json['title']) ?? '',
      body: _s(json['body'] ?? json['content']) ?? '',
      priority: (_s(json['priority']) ?? 'INFO').toUpperCase(),
      targetType: _s(json['targetType'] ?? json['target_type']) ?? 'ALL',
      authorName: _s(json['authorName'] ??
          '${json['author']?['lastName'] ?? ''} ${json['author']?['firstName'] ?? ''}'.trim()),
      requiresConfirmation: _b(json['requiresConfirmation'] ?? json['requires_confirmation']),
      hasConfirmed: _b(json['hasConfirmed'] ?? json['confirmedAt'] != null),
      hasRead: _b(json['hasRead'] ?? json['readAt'] != null),
      publishedAt: _s(json['publishedAt']),
      scheduledAt: _s(json['scheduledAt']),
      expiresAt: _s(json['expiresAt']),
      readCount: _i(json['readCount'] ?? json['reads']?['length'] ?? json['_count']?['reads']),
      targetCount: _i(json['targetCount']),
      attachmentUrls: atts is List
          ? atts
              .map((dynamic a) =>
                  resolveMediaUrl(a is Map ? a['url'] : a) ?? '')
              .where((String u) => u.isNotEmpty)
              .toList()
          : const <String>[],
    );
  }
}

// ─── Fichier / lien / épinglé transverses (centre documentaire) ───────────────

class ConnectFileItem {
  final String id;
  final String conversationId;
  final String? conversationName;
  final String type; // media | document | audio
  final String url;
  final String? name;
  final int? size;
  final String? mime;
  final String? createdAt;
  const ConnectFileItem({
    required this.id,
    required this.conversationId,
    this.conversationName,
    required this.type,
    required this.url,
    this.name,
    this.size,
    this.mime,
    this.createdAt,
  });

  factory ConnectFileItem.fromJson(Map<String, dynamic> json) => ConnectFileItem(
        id: _s(json['id'] ?? json['messageId']) ?? '',
        conversationId: _s(json['conversationId']) ?? '',
        conversationName: _s(json['conversationName'] ?? json['conversation']?['name']),
        type: (_s(json['type']) ?? 'document').toLowerCase(),
        url: resolveMediaUrl(json['url'] ?? json['attachmentUrl']) ?? '',
        name: _s(json['name'] ?? json['attachmentName']),
        size: json['size'] != null ? _i(json['size']) : null,
        mime: _s(json['mime'] ?? json['mimeType']),
        createdAt: _s(json['createdAt']),
      );
}

class ConnectLinkItem {
  final String id;
  final String url;
  final String? title;
  final String? conversationName;
  final String? createdAt;
  const ConnectLinkItem({
    required this.id,
    required this.url,
    this.title,
    this.conversationName,
    this.createdAt,
  });

  factory ConnectLinkItem.fromJson(Map<String, dynamic> json) => ConnectLinkItem(
        id: _s(json['id'] ?? json['messageId']) ?? '',
        url: _s(json['url']) ?? '',
        title: _s(json['title'] ?? json['content']),
        conversationName: _s(json['conversationName']),
        createdAt: _s(json['createdAt']),
      );
}

class ConnectPinnedItem {
  final String messageId;
  final String conversationId;
  final String? conversationName;
  final String? content;
  final String? senderName;
  final String? createdAt;
  const ConnectPinnedItem({
    required this.messageId,
    required this.conversationId,
    this.conversationName,
    this.content,
    this.senderName,
    this.createdAt,
  });

  factory ConnectPinnedItem.fromJson(Map<String, dynamic> json) => ConnectPinnedItem(
        messageId: _s(json['messageId'] ?? json['id']) ?? '',
        conversationId: _s(json['conversationId']) ?? '',
        conversationName: _s(json['conversationName']),
        content: _s(json['content']),
        senderName: _s(json['senderName'] ??
            '${json['sender']?['lastName'] ?? ''} ${json['sender']?['firstName'] ?? ''}'.trim()),
        createdAt: _s(json['createdAt']),
      );
}

// ─── Appel ───────────────────────────────────────────────────────────────────

class ConnectCall {
  final String id;
  final String conversationId;
  final String callType; // AUDIO | VIDEO
  final String status; // MISSED | REJECTED | CANCELLED | COMPLETED
  final String? callerName;
  final String? calleeName;
  final String? startedAt;
  final String? endedAt;
  final int? durationSec;
  final bool isOutgoing;

  const ConnectCall({
    required this.id,
    required this.conversationId,
    required this.callType,
    required this.status,
    this.callerName,
    this.calleeName,
    this.startedAt,
    this.endedAt,
    this.durationSec,
    this.isOutgoing = false,
  });

  String get statusLabel {
    switch (status) {
      case 'MISSED':
        return 'Appel manqué';
      case 'REJECTED':
        return 'Appel refusé';
      case 'CANCELLED':
        return 'Appel annulé';
      default:
        return 'Appel terminé';
    }
  }

  factory ConnectCall.fromJson(Map<String, dynamic> json, {String? myId}) {
    final String? callerId = _s(json['callerId'] ?? json['caller']?['id']);
    return ConnectCall(
      id: _s(json['id'] ?? json['callId']) ?? '',
      conversationId: _s(json['conversationId']) ?? '',
      callType: (_s(json['callType'] ?? json['type']) ?? 'AUDIO').toUpperCase(),
      status: (_s(json['status']) ?? 'COMPLETED').toUpperCase(),
      callerName: _s(json['callerName'] ??
          '${json['caller']?['lastName'] ?? ''} ${json['caller']?['firstName'] ?? ''}'.trim()),
      calleeName: _s(json['calleeName'] ??
          '${json['callee']?['lastName'] ?? ''} ${json['callee']?['firstName'] ?? ''}'.trim()),
      startedAt: _s(json['startedAt'] ?? json['createdAt']),
      endedAt: _s(json['endedAt']),
      durationSec: json['duration'] != null || json['durationSec'] != null
          ? _i(json['duration'] ?? json['durationSec'])
          : null,
      isOutgoing: myId != null && callerId == myId,
    );
  }
}

// ─── Analytics (8 KPIs du tableau de bord communication) ─────────────────────

class ConnectAnalytics {
  final int conversations;
  final int messages;
  final int groups;
  final int unread;
  final int announcements;
  final int files;
  final int activeUsers;
  final int calls;

  const ConnectAnalytics({
    required this.conversations,
    required this.messages,
    required this.groups,
    required this.unread,
    required this.announcements,
    required this.files,
    required this.activeUsers,
    required this.calls,
  });

  factory ConnectAnalytics.fromJson(Map<String, dynamic> json) => ConnectAnalytics(
        conversations: _i(json['conversations'] ?? json['totalConversations']),
        messages: _i(json['messages'] ?? json['totalMessages']),
        groups: _i(json['groups'] ?? json['totalGroups']),
        unread: _i(json['unread'] ?? json['unreadMessages']),
        announcements: _i(json['announcements'] ?? json['totalAnnouncements']),
        files: _i(json['files'] ?? json['totalFiles']),
        activeUsers: _i(json['activeUsers'] ?? json['totalActiveUsers']),
        calls: _i(json['calls'] ?? json['totalCalls']),
      );
}

// ─── Signalement (modération) ────────────────────────────────────────────────

class ConnectReport {
  final String id;
  final String? reporterName;
  final String? reason;
  final String? preview;
  final bool resolved;
  final String? createdAt;
  const ConnectReport({
    required this.id,
    this.reporterName,
    this.reason,
    this.preview,
    required this.resolved,
    this.createdAt,
  });

  factory ConnectReport.fromJson(Map<String, dynamic> json) => ConnectReport(
        id: _s(json['id']) ?? '',
        reporterName: _s(json['reporterName'] ??
            '${json['reporter']?['lastName'] ?? ''} ${json['reporter']?['firstName'] ?? ''}'.trim()),
        reason: _s(json['reason']),
        preview: connectMaskPreview(
            _s(json['preview'] ?? json['message']?['content'])),
        resolved: _b(json['resolved'] ?? json['resolvedAt'] != null),
        createdAt: _s(json['createdAt']),
      );
}

// ─── Membre de conversation (panneau membres + gestion) ──────────────────────

class ConnectMember {
  final String userId;
  final String? firstName;
  final String? lastName;
  final String? role; // ADMIN | MODERATOR | MEMBER
  final bool muted;
  final bool banned;
  final bool pendingApproval;
  final bool isOnline;
  final String? avatarUrl;

  const ConnectMember({
    required this.userId,
    this.firstName,
    this.lastName,
    this.role,
    required this.muted,
    required this.banned,
    required this.pendingApproval,
    this.isOnline = false,
    this.avatarUrl,
  });

  String get fullName => '${lastName ?? ''} ${firstName ?? ''}'.trim();

  String get roleLabel {
    switch (role) {
      case 'ADMIN':
        return 'Administrateur';
      case 'MODERATOR':
        return 'Modérateur';
      default:
        return 'Membre';
    }
  }

  factory ConnectMember.fromJson(Map<String, dynamic> json) => ConnectMember(
        userId: _s(json['userId'] ?? json['id']) ?? '',
        firstName: _s(json['firstName']),
        lastName: _s(json['lastName']),
        role: _s(json['role']),
        muted: _b(json['muted']),
        banned: _b(json['banned'] ?? json['ban']?['active']),
        pendingApproval: _b(json['pendingApproval'] ?? json['pending']),
        isOnline: _b(json['isOnline'] ?? json['online']),
        avatarUrl: resolveMediaUrl(json['avatarUrl']),
      );
}

// ─── Journal d'audit ─────────────────────────────────────────────────────────

class ConnectAuditLog {
  final String id;
  final String action;
  final String? actorName;
  final String? targetName;
  final String? createdAt;
  const ConnectAuditLog({
    required this.id,
    required this.action,
    this.actorName,
    this.targetName,
    this.createdAt,
  });

  factory ConnectAuditLog.fromJson(Map<String, dynamic> json) => ConnectAuditLog(
        id: _s(json['id']) ?? '',
        action: _s(json['action']) ?? '',
        actorName: _s(json['actorName'] ?? json['actor']?['lastName']),
        targetName: _s(json['targetName'] ?? json['target']?['lastName']),
        createdAt: _s(json['createdAt']),
      );
}

// ─── Préférences de notification ─────────────────────────────────────────────

class ConnectPreferences {
  final bool dndEnabled;
  final String? dndUntil;
  final bool enableMessages;
  final bool enableGroupMessages;
  final bool enableAnnouncements;
  final bool enableMentions;
  final bool enableFiles;
  final bool enableInvitations;
  final String? quietHoursStart;
  final String? quietHoursEnd;
  final List<String> mutedConversationIds;

  const ConnectPreferences({
    required this.dndEnabled,
    this.dndUntil,
    required this.enableMessages,
    required this.enableGroupMessages,
    required this.enableAnnouncements,
    required this.enableMentions,
    required this.enableFiles,
    required this.enableInvitations,
    this.quietHoursStart,
    this.quietHoursEnd,
    this.mutedConversationIds = const <String>[],
  });

  factory ConnectPreferences.fromJson(Map<String, dynamic> json,
      {List<String> muted = const <String>[]}) {
    return ConnectPreferences(
      dndEnabled: _b(json['dndEnabled'] ?? json['dnd_enabled']),
      dndUntil: _s(json['dndUntil']),
      enableMessages: json['enableMessages'] == null || _b(json['enableMessages']),
      enableGroupMessages:
          json['enableGroupMessages'] == null || _b(json['enableGroupMessages']),
      enableAnnouncements:
          json['enableAnnouncements'] == null || _b(json['enableAnnouncements']),
      enableMentions: json['enableMentions'] == null || _b(json['enableMentions']),
      enableFiles: json['enableFiles'] == null || _b(json['enableFiles']),
      enableInvitations:
          json['enableInvitations'] == null || _b(json['enableInvitations']),
      quietHoursStart: _s(json['quietHoursStart']),
      quietHoursEnd: _s(json['quietHoursEnd']),
      mutedConversationIds: muted,
    );
  }
}

// ─── Créneau de disponibilité ────────────────────────────────────────────────

class ConnectAvailabilitySlot {
  final String id;
  final int dayOfWeek; // 1 = Lundi … 7 = Dimanche
  final String startTime;
  final String endTime;
  final String? label;
  const ConnectAvailabilitySlot({
    required this.id,
    required this.dayOfWeek,
    required this.startTime,
    required this.endTime,
    this.label,
  });

  static const List<String> dayNames = <String>[
    'Lundi', 'Mardi', 'Mercredi', 'Jeudi', 'Vendredi', 'Samedi', 'Dimanche',
  ];

  String get dayName =>
      (dayOfWeek >= 1 && dayOfWeek <= 7) ? dayNames[dayOfWeek - 1] : '—';

  factory ConnectAvailabilitySlot.fromJson(Map<String, dynamic> json) =>
      ConnectAvailabilitySlot(
        id: _s(json['id']) ?? '',
        dayOfWeek: _i(json['dayOfWeek'] ?? json['day_of_week']),
        startTime: _s(json['startTime'] ?? json['start_time']) ?? '',
        endTime: _s(json['endTime'] ?? json['end_time']) ?? '',
        label: _s(json['label']),
      );
}

// ─── Message programmé ───────────────────────────────────────────────────────

class ConnectScheduledMessage {
  final String id;
  final String? content;
  final String? scheduledFor;
  const ConnectScheduledMessage({
    required this.id,
    this.content,
    this.scheduledFor,
  });

  factory ConnectScheduledMessage.fromJson(Map<String, dynamic> json) =>
      ConnectScheduledMessage(
        id: _s(json['id']) ?? '',
        content: _s(json['content']),
        scheduledFor: _s(json['scheduledFor'] ?? json['scheduled_at']),
      );
}

// ─── Canal vocal ─────────────────────────────────────────────────────────────

class ConnectVoiceUser {
  final String userId;
  final String? name;
  final bool muted;
  final bool speaking;
  const ConnectVoiceUser({
    required this.userId,
    this.name,
    required this.muted,
    required this.speaking,
  });

  factory ConnectVoiceUser.fromJson(Map<String, dynamic> json) =>
      ConnectVoiceUser(
        userId: _s(json['userId'] ?? json['id']) ?? '',
        name: _s(json['name'] ??
            '${json['user']?['lastName'] ?? ''} ${json['user']?['firstName'] ?? ''}'.trim()),
        muted: _b(json['muted']),
        speaking: _b(json['speaking']),
      );
}

class ConnectVoiceChannel {
  final String id;
  final String name;
  final String? description;
  final String type; // VOICE | STAGE | GO_LIVE
  final bool videoMode;
  final List<ConnectVoiceUser> users;
  const ConnectVoiceChannel({
    required this.id,
    required this.name,
    this.description,
    required this.type,
    required this.videoMode,
    required this.users,
  });

  factory ConnectVoiceChannel.fromJson(Map<String, dynamic> json) {
    final dynamic raw = json['users'] ?? json['participants'] ?? const [];
    return ConnectVoiceChannel(
      id: _s(json['id']) ?? '',
      name: _s(json['name']) ?? 'Canal vocal',
      description: _s(json['description']),
      type: (_s(json['type']) ?? 'VOICE').toUpperCase(),
      videoMode: _b(json['videoMode']),
      users: raw is List
          ? raw
              .map((dynamic u) => u is Map<String, dynamic>
                  ? ConnectVoiceUser.fromJson(u)
                  : ConnectVoiceUser(userId: u.toString(), muted: false, speaking: false))
              .toList()
          : const <ConnectVoiceUser>[],
    );
  }
}

// ─── Facturation (statut abonnement + plans officiels) ───────────────────────

class ConnectBillingStatus {
  final String status; // ACTIVE | TRIAL | GRACE | SUSPENDED | BLOCKED | NONE
  final String? plan;
  final String? billingCycle;
  final String? currentPeriodEnd;
  final String? gracePeriodEnd;
  final bool bilingualEnabled;
  final num? monthlyAmount;
  final num? annualAmount;
  final num? setupFee;
  final num? reactivationFee;

  const ConnectBillingStatus({
    required this.status,
    this.plan,
    this.billingCycle,
    this.currentPeriodEnd,
    this.gracePeriodEnd,
    required this.bilingualEnabled,
    this.monthlyAmount,
    this.annualAmount,
    this.setupFee,
    this.reactivationFee,
  });

  String get statusLabel {
    switch (status.toUpperCase()) {
      case 'ACTIVE':
        return 'Abonnement actif';
      case 'TRIAL':
        return 'Essai gratuit';
      case 'GRACE':
        return 'Période de grâce';
      case 'SUSPENDED':
        return 'Suspendu — lecture seule';
      case 'BLOCKED':
        return 'Bloqué';
      default:
        return 'Aucun abonnement';
    }
  }

  factory ConnectBillingStatus.fromJson(Map<String, dynamic> json) {
    final dynamic sub = json['subscription'] is Map<String, dynamic>
        ? json['subscription']
        : json;
    return ConnectBillingStatus(
      status: (_s(sub['status']) ?? 'NONE').toUpperCase(),
      plan: _s(sub['plan'] ?? json['plan']),
      billingCycle: _s(sub['billingCycle']),
      currentPeriodEnd: _s(sub['currentPeriodEnd']),
      gracePeriodEnd: _s(sub['gracePeriodEnd']),
      bilingualEnabled: _b(sub['bilingualEnabled']),
      monthlyAmount: sub['monthlyAmount'] as num?,
      annualAmount: sub['annualAmount'] as num?,
      setupFee: sub['setupFee'] as num?,
      reactivationFee: sub['reactivationFee'] as num?,
    );
  }
}

class ConnectPlan {
  final String id;
  final String name;
  final String? description;
  final num? monthlyPrice;
  final num? annualPrice;
  final bool popular;
  final bool current;
  const ConnectPlan({
    required this.id,
    required this.name,
    this.description,
    this.monthlyPrice,
    this.annualPrice,
    required this.popular,
    required this.current,
  });

  factory ConnectPlan.fromJson(Map<String, dynamic> json, {String? currentPlan}) {
    final dynamic prices = json['prices'] ?? json['price'];
    return ConnectPlan(
      id: _s(json['id'] ?? json['code']) ?? '',
      name: _s(json['name']) ?? '',
      description: _s(json['description']),
      monthlyPrice: (prices is Map ? prices['monthly'] : null) as num? ??
          json['monthlyPrice'] as num?,
      annualPrice: (prices is Map ? prices['annual'] : null) as num? ??
          json['annualPrice'] as num?,
      popular: _b(json['popular'] ?? json['highlighted']),
      current: currentPlan != null &&
          (_s(json['id']) == currentPlan || _s(json['code']) == currentPlan),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
//  REPOSITORY — un méthode ↔ un endpoint backend, mêmes signatures que le web
// ═════════════════════════════════════════════════════════════════════════════

class ConnectRepository {
  ConnectRepository(this._dio);

  final Dio _dio;

  // ── Bootstrap BFF mobile ────────────────────────────────────────────────

  /// GET /mobile-bff/connect/bootstrap — conversations + non-lus + invitations
  /// en UN appel (agrégat BFF mobile, parité de données avec le web).
  Future<Map<String, dynamic>?> bootstrap(String userId) async {
    try {
      final Response<dynamic> res = await _dio
          .get<dynamic>('/mobile-bff/connect/bootstrap',
              queryParameters: <String, dynamic>{'userId': userId});
      return res.data is Map<String, dynamic>
          ? res.data as Map<String, dynamic>
          : null;
    } catch (_) {
      return null;
    }
  }

  // ── Conversations & messages ────────────────────────────────────────────

  Future<List<ConnectConversation>> conversations(String userId) async {
    final List<Map<String, dynamic>> rows = _asMapList(
        await _getRaw('/chat/conversations',
            query: <String, dynamic>{'userId': userId}),
        keys: const <String>['conversations']);
    return rows.map(ConnectConversation.fromJson).toList();
  }

  Future<ConnectConversation?> conversation(String id, String userId) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(
          '/chat/conversations/$id',
          queryParameters: <String, dynamic>{'userId': userId});
      return res.data is Map<String, dynamic>
          ? ConnectConversation.fromJson(res.data as Map<String, dynamic>)
          : null;
    } catch (_) {
      return null;
    }
  }

  /// Fenêtre de messages (pagination `before` comme le web).
  Future<List<ConnectMessage>> messages(String conversationId, String userId,
      {int limit = 100, String? before}) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/chat/conversations/$conversationId/messages',
        query: <String, dynamic>{
          'userId': userId,
          'limit': limit,
          if (before != null && before.isNotEmpty) 'before': before,
        }),
        keys: const <String>['messages']);
    return rows.map(ConnectMessage.fromJson).toList();
  }

  /// Envoi texte — repli clair comme le web quand les clés E2EE manquent.
  Future<ConnectMessage?> sendText(
      String conversationId, String senderId, String content,
      {String? replyToId, List<String> mentionedUserIds = const <String>[]}) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
        '/chat/conversations/$conversationId/messages/text',
        data: <String, dynamic>{
          'senderId': senderId,
          'content': content,
          if (replyToId != null && replyToId.isNotEmpty) 'replyToId': replyToId,
          if (mentionedUserIds.isNotEmpty) 'mentionedUserIds': mentionedUserIds,
        },
      );
      return _messageFromResponse(res);
    } catch (_) {
      return null;
    }
  }

  /// Envoi d'une pièce jointe (multipart `file` — IMAGE/DOCUMENT/AUDIO).
  Future<ConnectMessage?> sendAttachment(
    String conversationId,
    String senderId,
    String type, {
    required List<int> bytes,
    required String filename,
    required String mimeType,
    String? content,
    String? replyToId,
  }) async {
    try {
      final FormData form = FormData.fromMap(<String, dynamic>{
        'senderId': senderId,
        'type': type,
        if (content != null && content.isNotEmpty) 'content': content,
        if (replyToId != null && replyToId.isNotEmpty) 'replyToId': replyToId,
        'file': MultipartFile.fromBytes(bytes,
            filename: filename, contentType: DioMediaType.parse(mimeType)),
      });
      final Response<dynamic> res = await _dio.post<dynamic>(
          '/chat/conversations/$conversationId/messages/attachment',
          data: form);
      return _messageFromResponse(res);
    } catch (_) {
      return null;
    }
  }

  Future<void> markRead(String conversationId, String userId) async {
    try {
      await _dio.post<dynamic>('/chat/conversations/$conversationId/mark-read',
          data: <String, dynamic>{'userId': userId});
    } catch (_) {
      // Non bloquant : le badge reste tel quel si l'appel échoue.
    }
  }

  // ── Clés E2EE (miroir POST/GET /chat/keys du web — chat.controller.ts:791) ──

  /// Publie la clé publique de l'utilisateur (appelée à la génération d'une
  /// NOUVELLE paire, exactement comme le web au montage du composant).
  Future<void> publishPublicKey(String userId, String publicKey) async {
    try {
      await _dio.post<dynamic>('/chat/keys',
          data: <String, dynamic>{'userId': userId, 'publicKey': publicKey});
    } catch (_) {
      // Non bloquant : retenté à la prochaine génération/ouverture.
    }
  }

  /// Clés publiques des utilisateurs (GET /chat/keys?userIds=a,b).
  Future<Map<String, String>> publicKeys(List<String> userIds) async {
    if (userIds.isEmpty) return const <String, String>{};
    try {
      final Response<dynamic> res = await _dio.get<dynamic>('/chat/keys',
          queryParameters: <String, dynamic>{'userIds': userIds.join(',')});
      final List<Map<String, dynamic>> rows = _asMapList(res.data);
      final Map<String, String> out = <String, String>{};
      for (final Map<String, dynamic> r in rows) {
        final String? id = _s(r['userId'] ?? r['user_id'] ?? r['id']);
        final String? key =
            _s(r['publicKey'] ?? r['public_key'] ?? r['key']);
        if (id != null && id.isNotEmpty && key != null && key.isNotEmpty) {
          out[id] = key;
        }
      }
      return out;
    } catch (_) {
      return const <String, String>{};
    }
  }

  /// Total de non-lus (badge global — GET /chat/unread-count).
  Future<int> unreadCount(String userId) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>('/chat/unread-count',
          queryParameters: <String, dynamic>{'userId': userId});
      final dynamic d = res.data;
      if (d is num) return d.toInt();
      if (d is Map<String, dynamic>) {
        return _i(d['count'] ?? d['total'] ?? d['unreadCount']);
      }
      return 0;
    } catch (_) {
      return 0;
    }
  }

  Future<void> deleteForMe(String convId, String msgId, String userId) async {
    try {
      await _dio.post<dynamic>(
          '/chat/conversations/$convId/messages/$msgId/delete-for-me',
          data: <String, dynamic>{'userId': userId});
    } catch (_) {}
  }

  Future<void> deleteForEveryone(String convId, String msgId, String userId) async {
    try {
      await _dio.post<dynamic>(
          '/chat/conversations/$convId/messages/$msgId/delete-for-everyone',
          data: <String, dynamic>{'userId': userId});
    } catch (_) {}
  }

  // ── Actions message (réactions, édition, transfert, épinglage…) ─────────

  Future<void> react(String msgId, String userId, String emoji) async {
    try {
      await _dio.post<dynamic>('/chat/messages/$msgId/react',
          data: <String, dynamic>{'userId': userId, 'emoji': emoji});
    } catch (_) {}
  }

  Future<void> editMessage(String msgId, String userId, String content) async {
    try {
      await _dio.put<dynamic>('/chat/messages/$msgId',
          data: <String, dynamic>{'userId': userId, 'content': content});
    } catch (_) {}
  }

  Future<void> forward(
      String msgId, String userId, String targetConversationId) async {
    try {
      await _dio.post<dynamic>('/chat/messages/$msgId/forward',
          data: <String, dynamic>{
            'userId': userId,
            'targetConversationId': targetConversationId,
          });
    } catch (_) {}
  }

  Future<void> forwardMany(String msgId, String userId,
      List<String> targetConversationIds) async {
    try {
      await _dio.post<dynamic>('/chat/messages/$msgId/forward-many',
          data: <String, dynamic>{
            'userId': userId,
            'targetConversationIds': targetConversationIds,
          });
    } catch (_) {}
  }

  Future<void> toggleImportant(
      String msgId, String userId, bool isImportant) async {
    try {
      await _dio.post<dynamic>('/chat/messages/$msgId/important',
          data: <String, dynamic>{'userId': userId, 'isImportant': isImportant});
    } catch (_) {}
  }

  Future<void> pin(String convId, String msgId, String userId) async {
    try {
      await _dio.post<dynamic>(
          '/chat/conversations/$convId/messages/$msgId/pin',
          data: <String, dynamic>{'userId': userId});
    } catch (_) {}
  }

  Future<void> unpin(String convId, String msgId, String userId) async {
    try {
      await _dio.post<dynamic>(
          '/chat/conversations/$convId/messages/$msgId/unpin',
          data: <String, dynamic>{'userId': userId});
    } catch (_) {}
  }

  Future<void> reportMessage(String msgId, String reporterId, String reason) async {
    try {
      await _dio.post<dynamic>('/chat/messages/$msgId/report',
          data: <String, dynamic>{'reporterId': reporterId, 'reason': reason});
    } catch (_) {}
  }

  Future<void> deliver(String msgId) async {
    try {
      await _dio.post<dynamic>('/chat/messages/$msgId/deliver');
    } catch (_) {}
  }

  Future<String?> summarize(String convId, String userId) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
          '/chat/conversations/$convId/summarize',
          data: <String, dynamic>{'userId': userId});
      final dynamic d = res.data;
      if (d is Map<String, dynamic>) {
        return _s(d['summary'] ?? d['content'] ?? d['text']);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<String?> transcribe(String msgId) async {
    try {
      final Response<dynamic> res =
          await _dio.post<dynamic>('/chat/messages/$msgId/transcribe');
      final dynamic d = res.data;
      if (d is Map<String, dynamic>) {
        return _s(d['transcript'] ?? d['text'] ?? d['content']);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  // ── Recherche & création ────────────────────────────────────────────────

  Future<List<ConnectUser>> searchUsers(String userId, String q,
      {int limit = 20}) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/chat/search-users',
        query: <String, dynamic>{'userId': userId, 'q': q, 'limit': limit}),
        keys: const <String>['users', 'results']);
    return rows.map(ConnectUser.fromJson).toList();
  }

  Future<List<ConnectMessage>> searchInConversation(
      String convId, String userId, String q) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/chat/conversations/$convId/search',
        query: <String, dynamic>{'userId': userId, 'q': q}),
        keys: const <String>['messages', 'results']);
    return rows.map(ConnectMessage.fromJson).toList();
  }

  Future<ConnectConversation?> createDirect(
      String currentUserId, String otherUserId) async {
    try {
      final Response<dynamic> res = await _dio
          .post<dynamic>('/chat/conversations/direct', data: <String, dynamic>{
        'currentUserId': currentUserId,
        'otherUserId': otherUserId,
      });
      return _conversationFromResponse(res);
    } catch (_) {
      return null;
    }
  }

  Future<ConnectConversation?> createGuardianDirect(
      String currentUserId, String guardianId) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
          '/chat/conversations/guardian-direct',
          data: <String, dynamic>{
            'currentUserId': currentUserId,
            'guardianId': guardianId,
          });
      return _conversationFromResponse(res);
    } catch (_) {
      return null;
    }
  }

  Future<ConnectConversation?> createGroup(
      String creatorId, String name,
      {String? description,
      List<String> participantIds = const <String>[],
      String? category,
      String? audienceType,
      String? classId,
      String? levelId,
      String? levelCategory}) async {
    try {
      final Response<dynamic> res = await _dio
          .post<dynamic>('/chat/conversations/group', data: <String, dynamic>{
        'creatorId': creatorId,
        'name': name,
        if (description != null && description.isNotEmpty)
          'description': description,
        'participantIds': participantIds,
        if (category != null || audienceType != null)
          'metadata': <String, dynamic>{
            if (category != null) 'category': category,
            if (audienceType != null) 'audienceType': audienceType,
            if (classId != null) 'classId': classId,
            if (levelId != null) 'levelId': levelId,
            if (levelCategory != null) 'levelCategory': levelCategory,
          },
      });
      return _conversationFromResponse(res);
    } catch (_) {
      return null;
    }
  }

  /// Catalogue d'audiences (Sélection rapide : Tous les parents, par niveau,
  /// par classe, enseignants, personnel, administration…).
  Future<dynamic> audiences() async => _getRaw('/chat/audiences');

  Future<List<String>> resolveAudience(String type,
      {String? classId, String? levelId, String? levelCategory}) async {
    try {
      final Response<dynamic> res = await _dio
          .post<dynamic>('/chat/audiences/resolve', data: <String, dynamic>{
        'type': type,
        if (classId != null) 'classId': classId,
        if (levelId != null) 'levelId': levelId,
        if (levelCategory != null) 'levelCategory': levelCategory,
      });
      final dynamic d = res.data;
      if (d is Map<String, dynamic>) {
        final dynamic ids = d['userIds'] ?? d['users'];
        if (ids is List) {
          return ids
              .map((dynamic e) =>
                  e is Map ? _s(e['id'] ?? e['userId']) ?? '' : e.toString())
              .where((String id) => id.isNotEmpty)
              .toList();
        }
      }
      return const <String>[];
    } catch (_) {
      return const <String>[];
    }
  }

  // ── Invitations ─────────────────────────────────────────────────────────

  Future<List<ConnectInvitation>> pendingInvitations(String userId) async {
    final List<Map<String, dynamic>> rows = _asMapList(
        await _getRaw('/chat/invitations/pending',
            query: <String, dynamic>{'userId': userId}),
        keys: const <String>['invitations']);
    return rows.map(ConnectInvitation.fromJson).toList();
  }

  Future<void> sendInvitation(String senderId,
      {String? recipientId, String? recipientEmail, String? recipientName, String? message}) async {
    try {
      await _dio.post<dynamic>('/chat/invitations', data: <String, dynamic>{
        'senderId': senderId,
        if (recipientId != null) 'recipientId': recipientId,
        if (recipientEmail != null) 'recipientEmail': recipientEmail,
        if (recipientName != null) 'recipientName': recipientName,
        if (message != null) 'message': message,
      });
    } catch (_) {}
  }

  Future<void> acceptInvitation(String id, String currentUserId) async {
    try {
      await _dio.post<dynamic>('/chat/invitations/$id/accept',
          data: <String, dynamic>{'currentUserId': currentUserId});
    } catch (_) {}
  }

  Future<void> declineInvitation(String id, String currentUserId) async {
    try {
      await _dio.post<dynamic>('/chat/invitations/$id/decline',
          data: <String, dynamic>{'currentUserId': currentUserId});
    } catch (_) {}
  }

  // ── Présence & frappe (polling — équivalent mobile du WebSocket web) ────

  Future<void> updatePresence(String userId) async {
    try {
      await _dio.post<dynamic>('/chat/presence',
          data: <String, dynamic>{'userId': userId});
    } catch (_) {}
  }

  /// Retourne les userIds actuellement en ligne.
  Future<List<String>> presence(List<String> userIds) async {
    if (userIds.isEmpty) return const <String>[];
    try {
      final Response<dynamic> res = await _dio.get<dynamic>('/chat/presence',
          queryParameters: <String, dynamic>{'userIds': userIds.join(',')});
      final dynamic d = res.data;
      if (d is List) {
        return d
            .map((dynamic e) =>
                e is Map ? _s(e['userId'] ?? e['id']) ?? '' : e.toString())
            .toList();
      }
      return const <String>[];
    } catch (_) {
      return const <String>[];
    }
  }

  Future<void> setTyping(
      String conversationId, String userId, bool isTyping) async {
    try {
      await _dio.post<dynamic>('/chat/typing', data: <String, dynamic>{
        'conversationId': conversationId,
        'userId': userId,
        'isTyping': isTyping,
      });
    } catch (_) {}
  }

  /// userIds en train d'écrire dans la conversation.
  Future<List<String>> typingUsers(String conversationId) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>('/chat/typing',
          queryParameters: <String, dynamic>{'conversationId': conversationId});
      final dynamic d = res.data;
      if (d is List) {
        return d
            .map((dynamic e) =>
                e is Map ? _s(e['userId'] ?? e['id']) ?? '' : e.toString())
            .toList();
      }
      return const <String>[];
    } catch (_) {
      return const <String>[];
    }
  }

  // ── Canaux broadcast ────────────────────────────────────────────────────

  Future<List<ConnectChannel>> channels(String userId) async {
    final List<Map<String, dynamic>> rows = _asMapList(
        await _getRaw('/chat/channels',
            query: <String, dynamic>{'userId': userId}),
        keys: const <String>['channels']);
    return rows.map(ConnectChannel.fromJson).toList();
  }

  Future<ConnectChannel?> createChannel(String creatorId, String name,
      {String? description, List<String> subscriberIds = const <String>[]}) async {
    try {
      final Response<dynamic> res =
          await _dio.post<dynamic>('/chat/channels', data: <String, dynamic>{
        'creatorId': creatorId,
        'name': name,
        if (description != null && description.isNotEmpty)
          'description': description,
        if (subscriberIds.isNotEmpty) 'subscriberIds': subscriberIds,
      });
      final dynamic d = res.data;
      final dynamic channel = d is Map<String, dynamic>
          ? (d['channel'] ?? d['conversation'] ?? d)
          : null;
      if (channel is Map<String, dynamic>) {
        return ConnectChannel.fromJson(channel);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> subscribeChannel(String id, String userId,
      {bool notify = false}) async {
    try {
      await _dio.post<dynamic>('/chat/channels/$id/subscribe',
          data: <String, dynamic>{'userId': userId, 'notify': notify});
    } catch (_) {}
  }

  Future<void> unsubscribeChannel(String id, String userId) async {
    try {
      await _dio.post<dynamic>('/chat/channels/$id/unsubscribe',
          data: <String, dynamic>{'userId': userId});
    } catch (_) {}
  }

  Future<void> broadcast(String channelId, String senderId, String content) async {
    try {
      await _dio.post<dynamic>('/chat/channels/$channelId/broadcast',
          data: <String, dynamic>{'senderId': senderId, 'content': content});
    } catch (_) {}
  }

  Future<List<ConnectMessage>> channelMessages(String channelId,
      {int limit = 50}) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/chat/channels/$channelId/messages',
        query: <String, dynamic>{'limit': limit}),
        keys: const <String>['messages']);
    return rows.map(ConnectMessage.fromJson).toList();
  }

  // ── Membres, permissions, modération de groupe ──────────────────────────

  Future<List<ConnectMember>> members(String convId, String userId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/chat/conversations/$convId/members',
        query: <String, dynamic>{'userId': userId}),
        keys: const <String>['members']);
    return rows.map(ConnectMember.fromJson).toList();
  }

  Future<List<ConnectUser>> invitable(String convId, String userId,
      {String? q}) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/chat/conversations/$convId/invitable',
        query: <String, dynamic>{'userId': userId, if (q != null) 'q': q}),
        keys: const <String>['members', 'users']);
    return rows.map(ConnectUser.fromJson).toList();
  }

  Future<void> addMembers(
      String convId, String userId, List<String> userIds) async {
    try {
      await _dio.post<dynamic>('/chat/conversations/$convId/add-members',
          data: <String, dynamic>{'userId': userId, 'userIds': userIds});
    } catch (_) {}
  }

  Future<void> setMemberRole(
      String convId, String targetUserId, String userId, String role) async {
    try {
      await _dio.put<dynamic>(
          '/chat/conversations/$convId/members/$targetUserId/role',
          data: <String, dynamic>{'userId': userId, 'role': role});
    } catch (_) {}
  }

  Future<void> approveMember(String convId, String targetUserId, String userId) async {
    try {
      await _dio.post<dynamic>(
          '/chat/conversations/$convId/members/$targetUserId/approve',
          data: <String, dynamic>{'userId': userId});
    } catch (_) {}
  }

  Future<void> rejectMember(String convId, String targetUserId, String userId) async {
    try {
      await _dio.post<dynamic>(
          '/chat/conversations/$convId/members/$targetUserId/reject',
          data: <String, dynamic>{'userId': userId});
    } catch (_) {}
  }

  Future<void> muteMember(String convId, String targetUserId, String adminId) async {
    try {
      await _dio.post<dynamic>(
          '/chat/conversations/$convId/mute/$targetUserId',
          data: <String, dynamic>{'adminId': adminId});
    } catch (_) {}
  }

  Future<void> unmuteMember(String convId, String targetUserId, String adminId) async {
    try {
      await _dio.delete<dynamic>(
          '/chat/conversations/$convId/mute/$targetUserId',
          data: <String, dynamic>{'adminId': adminId});
    } catch (_) {}
  }

  Future<void> banMember(String convId, String targetUserId, String adminId) async {
    try {
      await _dio.post<dynamic>(
          '/chat/conversations/$convId/ban/$targetUserId',
          data: <String, dynamic>{'adminId': adminId});
    } catch (_) {}
  }

  Future<void> unbanMember(String convId, String targetUserId, String adminId) async {
    try {
      await _dio.delete<dynamic>(
          '/chat/conversations/$convId/ban/$targetUserId',
          data: <String, dynamic>{'adminId': adminId});
    } catch (_) {}
  }

  Future<void> kickMember(String convId, String targetUserId, String adminId) async {
    try {
      await _dio.post<dynamic>(
          '/chat/conversations/$convId/kick/$targetUserId',
          data: <String, dynamic>{'adminId': adminId});
    } catch (_) {}
  }

  Future<void> leave(String convId, String userId) async {
    try {
      await _dio.post<dynamic>('/chat/conversations/$convId/leave',
          data: <String, dynamic>{'userId': userId});
    } catch (_) {}
  }

  Future<void> setSlowMode(String convId, String userId, int seconds) async {
    try {
      await _dio.put<dynamic>('/chat/conversations/$convId/slow-mode',
          data: <String, dynamic>{'userId': userId, 'seconds': seconds});
    } catch (_) {}
  }

  Future<List<ConnectAuditLog>> auditLogs(String convId, String userId,
      {int limit = 50}) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/chat/conversations/$convId/audit-logs',
        query: <String, dynamic>{'userId': userId, 'limit': limit}),
        keys: const <String>['logs']);
    return rows.map(ConnectAuditLog.fromJson).toList();
  }

  /// Droits effectifs dans la conversation (canPin, canModerate…).
  Future<Map<String, dynamic>?> myPermissions(String convId, String userId) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(
          '/chat/conversations/$convId/my-permissions',
          queryParameters: <String, dynamic>{'userId': userId});
      return res.data is Map<String, dynamic>
          ? res.data as Map<String, dynamic>
          : null;
    } catch (_) {
      return null;
    }
  }

  /// Lien d'invitation du groupe (copier/partager).
  Future<String?> inviteLink(String convId, String userId) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
          '/chat/conversations/$convId/invite-link',
          data: <String, dynamic>{'userId': userId});
      final dynamic d = res.data;
      if (d is Map<String, dynamic>) {
        return _s(d['url'] ?? d['link'] ?? d['inviteLink']);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  // ── Messages programmés ─────────────────────────────────────────────────

  Future<void> scheduleMessage(
      String convId, String senderId, String content, String scheduledFor) async {
    try {
      await _dio.post<dynamic>('/chat/conversations/$convId/schedule',
          data: <String, dynamic>{
            'senderId': senderId,
            'content': content,
            'scheduledFor': scheduledFor,
          });
    } catch (_) {}
  }

  Future<List<ConnectScheduledMessage>> scheduledMessages(
      String convId, String userId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/chat/conversations/$convId/scheduled',
        query: <String, dynamic>{'userId': userId}),
        keys: const <String>['scheduled', 'messages']);
    return rows.map(ConnectScheduledMessage.fromJson).toList();
  }

  Future<void> cancelScheduled(String schedId, String userId) async {
    try {
      await _dio.delete<dynamic>('/chat/scheduled/$schedId',
          data: <String, dynamic>{'userId': userId});
    } catch (_) {}
  }

  // ── Appels ──────────────────────────────────────────────────────────────

  Future<ConnectCall?> startCall(
      String convId, String callerId, String callType) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
          '/chat/conversations/$convId/call',
          data: <String, dynamic>{'callerId': callerId, 'callType': callType});
      final dynamic d = res.data;
      final dynamic call = d is Map<String, dynamic> ? (d['call'] ?? d) : null;
      if (call is Map<String, dynamic>) {
        return ConnectCall.fromJson(call);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> endCall(String callId, String status) async {
    try {
      await _dio.put<dynamic>('/chat/calls/$callId',
          data: <String, dynamic>{'status': status});
    } catch (_) {}
  }

  /// Historique global (section Appels — même source que le web).
  Future<List<ConnectCall>> callHistory(String userId, {int limit = 50}) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/chat/v2/call-history',
        query: <String, dynamic>{'userId': userId, 'limit': limit}),
        keys: const <String>['calls', 'history']);
    return rows.map((Map<String, dynamic> j) => ConnectCall.fromJson(j)).toList();
  }

  // ── Sondages ────────────────────────────────────────────────────────────

  Future<ConnectPoll?> createPoll(
      String authorId, String conversationId, String question, List<String> options,
      {bool multipleChoice = false, bool anonymous = false, String expiry = 'NEVER'}) async {
    try {
      final Response<dynamic> res =
          await _dio.post<dynamic>('/chat/v2/polls', data: <String, dynamic>{
        'authorId': authorId,
        'conversationId': conversationId,
        'question': question,
        'options': options,
        'multipleChoice': multipleChoice,
        'anonymous': anonymous,
        'expiry': expiry,
      });
      final dynamic d = res.data;
      final dynamic poll = d is Map<String, dynamic> ? (d['poll'] ?? d) : null;
      if (poll is Map<String, dynamic>) return ConnectPoll.fromJson(poll);
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> votePoll(String pollId, String userId, List<String> optionIds) async {
    try {
      await _dio.post<dynamic>('/chat/v2/polls/$pollId/vote',
          data: <String, dynamic>{'userId': userId, 'optionIds': optionIds});
    } catch (_) {}
  }

  Future<void> closePoll(String pollId, String userId) async {
    try {
      await _dio.post<dynamic>('/chat/v2/polls/$pollId/close',
          data: <String, dynamic>{'userId': userId});
    } catch (_) {}
  }

  // ── Annonces officielles ────────────────────────────────────────────────

  Future<List<ConnectAnnouncement>> announcements(String userId,
      {int limit = 50}) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/chat/announcements',
        query: <String, dynamic>{'userId': userId, 'limit': limit}),
        keys: const <String>['announcements']);
    return rows.map(ConnectAnnouncement.fromJson).toList();
  }

  Future<void> createAnnouncement({
    required String authorId,
    required String title,
    required String body,
    required String targetType,
    String priority = 'INFO',
    String? targetClassId,
    String? targetLevel,
    bool requiresConfirmation = false,
    bool publishNow = true,
    String? scheduledAt,
    String? expiresAt,
    List<Map<String, String>> attachments = const <Map<String, String>>[],
  }) async {
    try {
      await _dio.post<dynamic>('/chat/announcements', data: <String, dynamic>{
        'authorId': authorId,
        'title': title,
        'body': body,
        'priority': priority,
        'targetType': targetType,
        if (targetClassId != null) 'targetClassId': targetClassId,
        if (targetLevel != null) 'targetLevel': targetLevel,
        'requiresConfirmation': requiresConfirmation,
        'publishNow': publishNow,
        if (scheduledAt != null) 'scheduledAt': scheduledAt,
        if (expiresAt != null) 'expiresAt': expiresAt,
        if (attachments.isNotEmpty) 'attachments': attachments,
      });
    } catch (_) {}
  }

  Future<void> markAnnouncementRead(String id, String userId) async {
    try {
      await _dio.post<dynamic>('/chat/announcements/$id/read',
          data: <String, dynamic>{'userId': userId});
    } catch (_) {}
  }

  Future<void> confirmAnnouncement(String id, String userId) async {
    try {
      await _dio.post<dynamic>('/chat/announcements/$id/confirm',
          data: <String, dynamic>{'userId': userId});
    } catch (_) {}
  }

  Future<void> deleteAnnouncement(String id, String userId) async {
    try {
      await _dio.delete<dynamic>('/chat/announcements/$id',
          queryParameters: <String, dynamic>{'userId': userId});
    } catch (_) {}
  }

  // ── Fichiers, liens, épinglés (transverse + par conversation) ───────────

  Future<List<ConnectFileItem>> files(String userId,
      {String type = 'all', int limit = 100}) async {
    final dynamic raw = await _getRaw('/chat/v2/files',
        query: <String, dynamic>{'userId': userId, 'type': type, 'limit': limit});
    final List<Map<String, dynamic>> rows = _asMapList(raw,
        keys: const <String>['files']);
    return rows.map(ConnectFileItem.fromJson).toList();
  }

  Future<List<ConnectLinkItem>> links(String userId, {int limit = 100}) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/chat/v2/links',
        query: <String, dynamic>{'userId': userId, 'limit': limit}),
        keys: const <String>['links']);
    return rows.map(ConnectLinkItem.fromJson).toList();
  }

  Future<List<ConnectPinnedItem>> pinned(String userId, {int limit = 100}) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/chat/v2/pinned',
        query: <String, dynamic>{'userId': userId, 'limit': limit}),
        keys: const <String>['pinned', 'messages']);
    return rows.map(ConnectPinnedItem.fromJson).toList();
  }

  /// Messages épinglés D'UNE conversation (bandeau du chat — même endpoint
  /// que le web : GET /chat/v2/conversations/:id/pinned).
  Future<List<ConnectPinnedItem>> conversationPinned(
      String convId, String userId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/chat/v2/conversations/$convId/pinned',
        query: <String, dynamic>{'userId': userId}),
        keys: const <String>['pinned', 'messages']);
    return rows.map(ConnectPinnedItem.fromJson).toList();
  }

  Future<List<ConnectFileItem>> conversationMedia(String convId, String userId,
      {int limit = 50}) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/chat/v2/conversations/$convId/media',
        query: <String, dynamic>{'userId': userId, 'limit': limit}),
        keys: const <String>['media', 'files', 'messages']);
    return rows.map(ConnectFileItem.fromJson).toList();
  }

  Future<List<ConnectFileItem>> conversationDocuments(
      String convId, String userId,
      {int limit = 50}) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/chat/v2/conversations/$convId/documents',
        query: <String, dynamic>{'userId': userId, 'limit': limit}),
        keys: const <String>['documents', 'files', 'messages']);
    return rows.map(ConnectFileItem.fromJson).toList();
  }

  // ── Recherche globale ───────────────────────────────────────────────────

  /// GET /chat/v2/search — { messages, people, groups, files, announcements }.
  Future<Map<String, dynamic>?> globalSearch(String userId, String q,
      {String? types, int limit = 10}) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>('/chat/v2/search',
          queryParameters: <String, dynamic>{
            'userId': userId,
            'q': q,
            'limit': limit,
            if (types != null) 'types': types,
          });
      return res.data is Map<String, dynamic>
          ? res.data as Map<String, dynamic>
          : null;
    } catch (_) {
      return null;
    }
  }

  // ── Modération transverse ───────────────────────────────────────────────

  Future<List<ConnectReport>> reports() async {
    final List<Map<String, dynamic>> rows = _asMapList(
        await _getRaw('/chat/reports'), keys: const <String>['reports']);
    return rows.map(ConnectReport.fromJson).toList();
  }

  Future<void> resolveReport(String reportId, String resolvedBy,
      {String resolution = 'Résolu'}) async {
    try {
      await _dio.post<dynamic>('/chat/reports/$reportId/resolve',
          data: <String, dynamic>{'resolvedBy': resolvedBy, 'resolution': resolution});
    } catch (_) {}
  }

  // ── Analytics (8 KPIs) ──────────────────────────────────────────────────

  Future<ConnectAnalytics?> analytics() async {
    try {
      final Response<dynamic> res =
          await _dio.get<dynamic>('/chat/v2/analytics');
      return res.data is Map<String, dynamic>
          ? ConnectAnalytics.fromJson(res.data as Map<String, dynamic>)
          : null;
    } catch (_) {
      return null;
    }
  }

  // ── Profil, disponibilité, 2FA ──────────────────────────────────────────

  Future<Map<String, dynamic>?> profile(String userId) async {
    try {
      final Response<dynamic> res = await _dio
          .get<dynamic>('/chat/profile/$userId');
      return res.data is Map<String, dynamic>
          ? res.data as Map<String, dynamic>
          : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> updateProfile(String userId,
      {String? bio, String? availabilityStatus}) async {
    try {
      await _dio.put<dynamic>('/chat/profile', data: <String, dynamic>{
        'userId': userId,
        if (bio != null) 'bio': bio,
        if (availabilityStatus != null) 'availabilityStatus': availabilityStatus,
      });
    } catch (_) {}
  }

  Future<void> updateCustomStatus(String userId, String? status) async {
    try {
      await _dio.put<dynamic>('/chat/profile/custom-status',
          data: <String, dynamic>{'userId': userId, 'status': status});
    } catch (_) {}
  }

  /// Upload de l'avatar (multipart `file` — POST /chat/avatar).
  Future<void> uploadAvatar(
      String userId, List<int> bytes, String filename, String mimeType) async {
    try {
      final FormData form = FormData.fromMap(<String, dynamic>{
        'userId': userId,
        'file': MultipartFile.fromBytes(bytes,
            filename: filename, contentType: DioMediaType.parse(mimeType)),
      });
      await _dio.post<dynamic>('/chat/avatar', data: form);
    } catch (_) {}
  }

  Future<List<ConnectAvailabilitySlot>> availability(String userId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/chat/availability',
        query: <String, dynamic>{'userId': userId}),
        keys: const <String>['slots', 'availability']);
    return rows.map(ConnectAvailabilitySlot.fromJson).toList();
  }

  Future<void> createAvailability(String userId, int dayOfWeek,
      String startTime, String endTime, {String? label}) async {
    try {
      await _dio.post<dynamic>('/chat/availability', data: <String, dynamic>{
        'userId': userId,
        'dayOfWeek': dayOfWeek,
        'startTime': startTime,
        'endTime': endTime,
        if (label != null && label.isNotEmpty) 'label': label,
      });
    } catch (_) {}
  }

  Future<void> deleteAvailability(String slotId, String userId) async {
    try {
      await _dio.delete<dynamic>('/chat/availability/$slotId',
          queryParameters: <String, dynamic>{'userId': userId});
    } catch (_) {}
  }

  /// Statut 2FA (GET /auth/2fa/status — utilisateur issu du JWT).
  Future<Map<String, dynamic>?> twoFactorStatus() async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>('/auth/2fa/status');
      return res.data is Map<String, dynamic>
          ? res.data as Map<String, dynamic>
          : null;
    } catch (_) {
      return null;
    }
  }

  // ── Notifications (préférences + muet + DND) ────────────────────────────

  Future<ConnectPreferences?> preferences(String userId) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(
          '/chat/v2/notifications/preferences',
          queryParameters: <String, dynamic>{'userId': userId});
      final List<String> muted = await mutedConversations(userId);
      return res.data is Map<String, dynamic>
          ? ConnectPreferences.fromJson(res.data as Map<String, dynamic>, muted: muted)
          : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> updatePreferences(String userId, Map<String, dynamic> updates) async {
    try {
      await _dio.put<dynamic>('/chat/v2/notifications/preferences',
          data: <String, dynamic>{'userId': userId, ...updates});
    } catch (_) {}
  }

  /// duration : '1H' | '8H' | '24H' | 'FOREVER'.
  Future<void> dndEnable(String userId, String duration) async {
    try {
      await _dio.post<dynamic>('/chat/v2/notifications/dnd/enable',
          data: <String, dynamic>{'userId': userId, 'duration': duration});
    } catch (_) {}
  }

  Future<void> dndDisable(String userId) async {
    try {
      await _dio.post<dynamic>('/chat/v2/notifications/dnd/disable',
          data: <String, dynamic>{'userId': userId});
    } catch (_) {}
  }

  Future<void> muteConversation(
      String userId, String conversationId, String duration) async {
    try {
      await _dio.post<dynamic>(
          '/chat/v2/notifications/conversations/$conversationId/mute',
          data: <String, dynamic>{'userId': userId, 'duration': duration});
    } catch (_) {}
  }

  Future<void> unmuteConversation(String userId, String conversationId) async {
    try {
      await _dio.post<dynamic>(
          '/chat/v2/notifications/conversations/$conversationId/unmute',
          data: <String, dynamic>{'userId': userId});
    } catch (_) {}
  }

  Future<List<String>> mutedConversations(String userId) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(
          '/chat/v2/notifications/muted-conversations',
          queryParameters: <String, dynamic>{'userId': userId});
      final dynamic d = res.data;
      if (d is List) {
        return d
            .map((dynamic e) =>
                e is Map ? _s(e['conversationId'] ?? e['id']) ?? '' : e.toString())
            .where((String s) => s.isNotEmpty)
            .toList();
      }
      if (d is Map<String, dynamic> && d['conversations'] is List) {
        return (d['conversations'] as List)
            .map((dynamic e) =>
                e is Map ? _s(e['conversationId'] ?? e['id']) ?? '' : e.toString())
            .toList();
      }
      return const <String>[];
    } catch (_) {
      return const <String>[];
    }
  }

  // ── Canaux vocaux (Discord parity) ──────────────────────────────────────

  Future<List<ConnectVoiceChannel>> voiceChannels() async {
    final List<Map<String, dynamic>> rows = _asMapList(
        await _getRaw('/chat/voice-channels'),
        keys: const <String>['channels', 'voiceChannels']);
    return rows.map(ConnectVoiceChannel.fromJson).toList();
  }

  Future<void> joinVoiceChannel(String channelId, String userId) async {
    try {
      await _dio.post<dynamic>('/chat/voice-channels/$channelId/join',
          data: <String, dynamic>{'userId': userId});
    } catch (_) {}
  }

  Future<void> leaveVoiceChannel(String channelId, String userId) async {
    try {
      await _dio.post<dynamic>('/chat/voice-channels/$channelId/leave',
          data: <String, dynamic>{'userId': userId});
    } catch (_) {}
  }

  Future<void> createVoiceChannel(String userId, String name,
      {String? description, String type = 'VOICE'}) async {
    try {
      await _dio.post<dynamic>('/chat/voice-channels', data: <String, dynamic>{
        'userId': userId,
        'name': name,
        if (description != null) 'description': description,
        'type': type,
      });
    } catch (_) {}
  }

  // ── Communautés auto (classes/matieres/roles) ───────────────────────────

  /// POST /chat/auto-groups/sync — dédoublonné, appelé à l'ouverture de la
  /// section Communautés (comme le web).
  Future<void> autoGroupsSync() async {
    try {
      await _dio.post<dynamic>('/chat/auto-groups/sync');
    } catch (_) {}
  }

  // ── Facturation ─────────────────────────────────────────────────────────

  Future<ConnectBillingStatus?> billingStatus(String tenantId) async {
    try {
      final Response<dynamic> res = await _dio
          .get<dynamic>('/billing/subscription-status/$tenantId');
      return res.data is Map<String, dynamic>
          ? ConnectBillingStatus.fromJson(res.data as Map<String, dynamic>)
          : null;
    } catch (_) {
      return null;
    }
  }

  Future<List<ConnectPlan>> pricing({String? currentPlan}) async {
    final List<Map<String, dynamic>> rows = _asMapList(
        await _getRaw('/public/pricing'), keys: const <String>['plans']);
    return rows
        .map((Map<String, dynamic> j) =>
            ConnectPlan.fromJson(j, currentPlan: currentPlan))
        .toList();
  }

  // ── Stickers & GIFs (composer riche) ────────────────────────────────────

  /// Liste des packs de stickers (GET /chat/stickers/packs).
  Future<List<dynamic>> stickerPacks() async {
    try {
      final Response<dynamic> res =
          await _dio.get<dynamic>('/chat/stickers/packs');
      final dynamic d = res.data;
      if (d is List) return d;
      if (d is Map<String, dynamic> && d['packs'] is List) return d['packs'] as List;
      return const <dynamic>[];
    } catch (_) {
      return const <dynamic>[];
    }
  }

  Future<List<dynamic>> stickersOfPack(String packId) async {
    try {
      final Response<dynamic> res =
          await _dio.get<dynamic>('/chat/stickers/$packId');
      final dynamic d = res.data;
      if (d is List) return d;
      if (d is Map<String, dynamic> && d['stickers'] is List) {
        return d['stickers'] as List;
      }
      return const <dynamic>[];
    } catch (_) {
      return const <dynamic>[];
    }
  }

  Future<void> sendSticker(String convId, String senderId, String stickerUrl) async {
    try {
      await _dio.post<dynamic>('/chat/conversations/$convId/sticker',
          data: <String, dynamic>{'senderId': senderId, 'url': stickerUrl});
    } catch (_) {}
  }

  /// Recherche GIF Tenor (GET /chat/gifs/search?q=…).
  Future<List<String>> searchGifs(String q) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>('/chat/gifs/search',
          queryParameters: <String, dynamic>{'q': q});
      final dynamic d = res.data;
      if (d is List) {
        return d
            .map((dynamic g) =>
                resolveMediaUrl(g is Map ? (g['url'] ?? g['gifUrl']) : g) ?? '')
            .where((String u) => u.isNotEmpty)
            .toList();
      }
      if (d is Map<String, dynamic> && d['gifs'] is List) {
        return (d['gifs'] as List)
            .map((dynamic g) =>
                resolveMediaUrl(g is Map ? (g['url'] ?? g['gifUrl']) : g) ?? '')
            .where((String u) => u.isNotEmpty)
            .toList();
      }
      return const <String>[];
    } catch (_) {
      return const <String>[];
    }
  }

  // ── Bas niveau ──────────────────────────────────────────────────────────

  Future<dynamic> _getRaw(String path,
      {Map<String, dynamic> query = const <String, dynamic>{}}) async {
    try {
      final Response<dynamic> res =
          await _dio.get<dynamic>(path, queryParameters: query);
      return res.data;
    } catch (_) {
      return null;
    }
  }

  ConnectMessage? _messageFromResponse(Response<dynamic> res) {
    final dynamic data = res.data;
    if (data is Map<String, dynamic>) {
      final dynamic msg = data['message'] ?? data;
      if (msg is Map<String, dynamic>) return ConnectMessage.fromJson(msg);
    }
    return null;
  }

  ConnectConversation? _conversationFromResponse(Response<dynamic> res) {
    final dynamic data = res.data;
    if (data is Map<String, dynamic>) {
      final dynamic conv = data['conversation'] ?? data;
      if (conv is Map<String, dynamic>) {
        return ConnectConversation.fromJson(conv);
      }
    }
    return null;
  }
}


