import 'package:dio/dio.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository Helm Connect — réplique du cœur de `WhatsAppChat.tsx` (web).
// Endpoints identiques au web :
//   GET  /chat/conversations?userId=            → conversations
//   GET  /chat/conversations/:id/messages?userId=&limit=100 → messages
//   POST /chat/conversations/:id/messages/text  {senderId, content, replyToId?}
// Le temps réel (WebSocket web) est remplacé par un polling côté mobile.
// ═══════════════════════════════════════════════════════════════════════════

/// Participant d'une conversation — miroir ChatParticipant du web.
class ConnectParticipant {
  final String userId;
  final String? firstName;
  final String? lastName;
  final String? roleLabel;
  final bool muted;

  const ConnectParticipant({
    required this.userId,
    this.firstName,
    this.lastName,
    this.roleLabel,
    required this.muted,
  });

  String get fullName => '${lastName ?? ''} ${firstName ?? ''}'.trim();

  factory ConnectParticipant.fromJson(Map<String, dynamic> json) =>
      ConnectParticipant(
        userId: _s(json['userId']) ?? '',
        firstName: _s(json['firstName']),
        lastName: _s(json['lastName']),
        roleLabel: _s(json['role_label'] ?? json['roleLabel']),
        muted: json['muted'] == true,
      );
}

/// Conversation — miroir ChatConversation du web.
class ConnectConversation {
  final String id;
  final String type; // DIRECT | GROUP
  final String? name;
  final String? lastMessagePreview;
  final String? lastMessageSenderId;
  final String? lastMessageAt;
  final int unreadCount;
  final List<ConnectParticipant> participants;

  const ConnectConversation({
    required this.id,
    required this.type,
    this.name,
    this.lastMessagePreview,
    this.lastMessageSenderId,
    this.lastMessageAt,
    required this.unreadCount,
    required this.participants,
  });

  bool get isGroup => type == 'GROUP';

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
      lastMessagePreview: _s(json['lastMessagePreview']),
      lastMessageSenderId: _s(json['lastMessageSenderId']),
      lastMessageAt: _s(json['lastMessageAt'] ?? json['updatedAt']),
      unreadCount: _i(json['unreadCount']),
      participants: parts.map(ConnectParticipant.fromJson).toList(),
    );
  }
}

/// Message — miroir ChatMessage du web (types TEXT/IMAGE/DOCUMENT/…).
class ConnectMessage {
  final String id;
  final String senderId;
  final String type;
  final String? content;
  final String? attachmentUrl;
  final String? attachmentName;
  final String? createdAt;
  final String? deletedAt;
  final String? senderFirstName;
  final String? senderLastName;

  const ConnectMessage({
    required this.id,
    required this.senderId,
    required this.type,
    this.content,
    this.attachmentUrl,
    this.attachmentName,
    this.createdAt,
    this.deletedAt,
    this.senderFirstName,
    this.senderLastName,
  });

  bool get isDeleted => deletedAt != null;

  String get senderName =>
      '${senderLastName ?? ''} ${senderFirstName ?? ''}'.trim();

  factory ConnectMessage.fromJson(Map<String, dynamic> json) => ConnectMessage(
        id: _s(json['id']) ?? '',
        senderId: _s(json['senderId']) ?? '',
        type: _s(json['type']) ?? 'TEXT',
        content: _s(json['content']),
        attachmentUrl: _s(json['attachmentUrl']),
        attachmentName: _s(json['attachmentName']),
        createdAt: _s(json['createdAt']),
        deletedAt: _s(json['deletedAt']),
        senderFirstName: _s(json['senderFirstName'] ?? json['sender']?['firstName']),
        senderLastName: _s(json['senderLastName'] ?? json['sender']?['lastName']),
      );
}

// ─── Helpers ─────────────────────────────────────────────────────────────────

String? _s(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

int _i(dynamic v) => v is int ? v : (v is num ? v.toInt() : 0);

List<Map<String, dynamic>> _asMapList(dynamic data) {
  final List<dynamic> list = data is List
      ? data
      : (data is Map
          ? (data['data'] as List<dynamic>? ??
              data['items'] as List<dynamic>? ??
              data['conversations'] as List<dynamic>? ??
              data['messages'] as List<dynamic>? ??
              const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

// ─── Repository ──────────────────────────────────────────────────────────────

class ConnectRepository {
  ConnectRepository(this._dio);

  final Dio _dio;

  /// Conversations de l'utilisateur (les plus récentes d'abord côté backend).
  Future<List<ConnectConversation>> conversations(String userId) async {
    final List<Map<String, dynamic>> rows =
        _asMapList(await _getRaw('/chat/conversations', query: <String, dynamic>{'userId': userId}));
    return rows.map(ConnectConversation.fromJson).toList();
  }

  /// Fenêtre de messages d'une conversation (limit=100 comme le web).
  Future<List<ConnectMessage>> messages(String conversationId, String userId,
      {int limit = 100}) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/chat/conversations/$conversationId/messages',
        query: <String, dynamic>{'userId': userId, 'limit': limit}));
    return rows.map(ConnectMessage.fromJson).toList();
  }

  /// Envoi d'un message texte (comme handleSendText du web, sans E2EE —
  /// le web replie aussi en clair quand les clés sont indisponibles).
  Future<ConnectMessage?> sendText(
      String conversationId, String senderId, String content,
      {String? replyToId}) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
        '/chat/conversations/$conversationId/messages/text',
        data: <String, dynamic>{
          'senderId': senderId,
          'content': content,
          if (replyToId != null && replyToId.isNotEmpty) 'replyToId': replyToId,
        },
      );
      final dynamic data = res.data;
      if (data is Map<String, dynamic>) {
        final dynamic msg = data['message'] ?? data;
        if (msg is Map<String, dynamic>) return ConnectMessage.fromJson(msg);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Marque tous les messages de la conversation comme lus — même appel que
  /// le web à l'ouverture d'un fil (POST /chat/conversations/:id/mark-read).
  /// ⭐ FIX 2026-12-11 : sans cet appel, les badges de non-lus ne se
  ///    remettaient JAMAIS à zéro côté mobile.
  Future<void> markRead(String conversationId, String userId) async {
    try {
      await _dio.post<dynamic>(
        '/chat/conversations/$conversationId/mark-read',
        data: <String, dynamic>{'userId': userId},
      );
    } catch (_) {
      // Non bloquant : le badge reste tel quel si l'appel échoue.
    }
  }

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
}
