import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'local_db.dart';

// ═══════════════════════════════════════════════════════════════════════════
// OUTBOX SERVICE — miroir Flutter de `outbox.service.ts` (web).
//
// PRINCIPE : toute écriture utilisateur génère un événement dans l'outbox.
// Le replay vers le serveur est effectué par le SyncEngine (replay HTTP
// exact des requêtes d'origine, ou batch générique /sync/push).
//
// Conformité web :
//   • statuts PENDING → SENT → ACKNOWLEDGED (+ FAILED / CONFLICT) ;
//   • entités CRITIQUES (finance, notes, présences) → stratégie MERGE_FIELDS
//     au lieu de LAST_WRITE_WINS ;
//   • échecs TRANSITOires (réseau/5xx) re-filés en PENDING (≤ 7 jours) ;
//   • purge des événements obsolètes (clearStaleEvents).
// ═══════════════════════════════════════════════════════════════════════════

/// Types d'entités synchronisées — même vocabulaire que le web
/// (`SyncEntityType` de src/types/index.ts).
class SyncEntityType {
  SyncEntityType._();
  static const String student = 'STUDENT';
  static const String studentEnrollment = 'STUDENT_ENROLLMENT';
  static const String guardian = 'GUARDIAN';
  static const String klass = 'CLASS';
  static const String financeTransaction = 'FINANCE_TRANSACTION';
  static const String studentAccount = 'STUDENT_ACCOUNT';
  static const String feeStructure = 'FEE_STRUCTURE';
  static const String feeOverride = 'FEE_OVERRIDE';
  static const String payment = 'PAYMENT';
  static const String expense = 'EXPENSE';
  static const String examScore = 'EXAM_SCORE';
  static const String evaluation = 'EVALUATION';
  static const String grade = 'GRADE';
  static const String bulletin = 'BULLETIN';
  static const String attendanceRecord = 'ATTENDANCE_RECORD';
  static const String disciplineSanction = 'DISCIPLINE_SANCTION';
  static const String staff = 'STAFF';
  static const String payrollItem = 'PAYROLL_ITEM';
  static const String leave = 'LEAVE';
  static const String announcement = 'ANNOUNCEMENT';
  static const String message = 'MESSAGE';
  static const String document = 'DOCUMENT';
  static const String generic = 'GENERIC';
}

/// Priorités d'envoi — même ordre que `ENTITY_PRIORITY` du sync-engine web :
/// finances et notes d'abord, référentiel ensuite, communication à la fin.
const Map<String, int> kEntityPriority = <String, int>{
  SyncEntityType.financeTransaction: 10,
  SyncEntityType.payment: 10,
  SyncEntityType.studentAccount: 9,
  SyncEntityType.feeOverride: 9,
  SyncEntityType.feeStructure: 9,
  SyncEntityType.examScore: 10,
  SyncEntityType.grade: 9,
  SyncEntityType.bulletin: 8,
  SyncEntityType.evaluation: 8,
  SyncEntityType.attendanceRecord: 8,
  SyncEntityType.disciplineSanction: 6,
  SyncEntityType.payrollItem: 7,
  SyncEntityType.student: 5,
  SyncEntityType.studentEnrollment: 5,
  SyncEntityType.guardian: 5,
  SyncEntityType.klass: 4,
  SyncEntityType.staff: 5,
  SyncEntityType.leave: 5,
  SyncEntityType.expense: 7,
  SyncEntityType.document: 3,
  SyncEntityType.announcement: 2,
  SyncEntityType.message: 2,
  SyncEntityType.generic: 1,
};

/// ⭐ Entités critiques nécessitant MERGE_FIELDS au lieu de LAST_WRITE_WINS
/// (ensemble identique au web — OutboxService.CRITICAL_ENTITIES).
const Set<String> kCriticalEntities = <String>{
  SyncEntityType.financeTransaction,
  SyncEntityType.studentAccount,
  SyncEntityType.feeOverride,
  SyncEntityType.feeStructure,
  SyncEntityType.payment,
  SyncEntityType.examScore,
  SyncEntityType.grade,
  SyncEntityType.bulletin,
  SyncEntityType.attendanceRecord,
};

class OutboxEvent {
  OutboxEvent({
    required this.id,
    required this.tenantId,
    required this.entityType,
    required this.entityId,
    required this.operation,
    required this.payload,
    this.metadata,
    this.status = 'PENDING',
    this.priority = 0,
    this.conflictStrategy = 'LAST_WRITE_WINS',
    this.retryCount = 0,
    this.maxRetries = 10,
    this.attemptCount = 0,
    this.errorMessage,
    required this.localVersion,
    required this.createdAt,
    required this.updatedAt,
    this.syncedAt,
    this.lastAttemptAt,
  });

  factory OutboxEvent.fromMap(Map<String, dynamic> m) => OutboxEvent(
        id: m['id'] as String,
        tenantId: m['tenantId'] as String,
        entityType: m['entityType'] as String,
        entityId: m['entityId'] as String,
        operation: m['operation'] as String,
        payload: m['payload'] as String,
        metadata: m['metadata'] as String?,
        status: (m['status'] ?? 'PENDING') as String,
        priority: (m['priority'] ?? 0) as int,
        conflictStrategy: (m['conflictStrategy'] ?? 'LAST_WRITE_WINS') as String,
        retryCount: (m['retryCount'] ?? 0) as int,
        maxRetries: (m['maxRetries'] ?? 10) as int,
        attemptCount: (m['attemptCount'] ?? 0) as int,
        errorMessage: m['errorMessage'] as String?,
        localVersion: (m['localVersion'] ?? 0) as int,
        createdAt: m['createdAt'] as String,
        updatedAt: m['updatedAt'] as String,
        syncedAt: m['syncedAt'] as String?,
        lastAttemptAt: m['lastAttemptAt'] as String?,
      );

  final String id;
  final String tenantId;
  final String entityType;
  final String entityId;
  final String operation; // CREATE | UPDATE | DELETE
  final String payload; // JSON
  final String? metadata; // JSON — {request:{url,method,body}}
  final String status;
  final int priority;
  final String conflictStrategy;
  final int retryCount;
  final int maxRetries;
  final int attemptCount;
  final String? errorMessage;
  final int localVersion;
  final String createdAt;
  final String updatedAt;
  final String? syncedAt;
  final String? lastAttemptAt;

  /// Corps JSON du payload (reconstruit à chaque lecture).
  Map<String, dynamic> payloadMap() {
    try {
      final dynamic v = jsonDecode(payload);
      return v is Map<String, dynamic> ? v : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  /// Requête HTTP d'origine (replay exact) si présente dans metadata.
  Map<String, dynamic>? requestMeta() {
    if (metadata == null || metadata!.isEmpty) return null;
    try {
      final dynamic v = jsonDecode(metadata!);
      if (v is Map<String, dynamic>) {
        final dynamic req = v['request'];
        return req is Map<String, dynamic> ? req : null;
      }
    } catch (_) {}
    return null;
  }

  bool get isReplayable {
    final Map<String, dynamic>? req = requestMeta();
    return req != null &&
        req['url'] is String &&
        (req['url'] as String).isNotEmpty &&
        req['method'] is String &&
        (req['method'] as String).isNotEmpty;
  }
}

class OutboxService {
  OutboxService(this._db);

  final LocalDb _db;

  static const int _maxRetries = 10;

  /// Crée un événement dans l'outbox.
  ///
  /// [metadata] porte la requête HTTP d'origine `{request: {url, method,
  /// body}}` pour le REPLAY HTTP EXACT à la reconnexion (miroir V18 web) —
  /// l'endpoint réel applique sa validation DTO et ses effets de bord
  /// (notifications WhatsApp/email, numérotation, PDF, quotas…).
  Future<String> createEvent({
    required String tenantId,
    required String operation, // CREATE | UPDATE | DELETE
    required String entityType,
    required String entityId,
    required Map<String, dynamic> payload,
    Map<String, dynamic>? metadata,
  }) async {
    final String eventId = _generateUUID();
    final String now = DateTime.now().toUtc().toIso8601String();
    final OutboxEvent event = OutboxEvent(
      id: eventId,
      tenantId: tenantId,
      entityType: entityType,
      entityId: entityId,
      operation: operation,
      payload: jsonEncode(payload),
      metadata: metadata == null ? null : jsonEncode(metadata),
      status: 'PENDING',
      priority: kEntityPriority[entityType] ?? 0,
      conflictStrategy: kCriticalEntities.contains(entityType)
          ? 'MERGE_FIELDS'
          : 'LAST_WRITE_WINS',
      retryCount: 0,
      maxRetries: _maxRetries,
      attemptCount: 0,
      localVersion: DateTime.now().millisecondsSinceEpoch,
      createdAt: now,
      updatedAt: now,
    );
    await _db.putOutboxEvent(_eventToMap(event));
    return eventId;
  }

  /// Événements PENDING d'un tenant, les plus anciens d'abord (miroir
  /// getPendingEvents web) triés ensuite par priorité décroissante.
  Future<List<OutboxEvent>> pendingEvents(String tenantId, {int limit = 100}) async {
    final List<Map<String, dynamic>> all = await _db.queryOutbox(tenantId);
    final List<OutboxEvent> pending = all
        .map(OutboxEvent.fromMap)
        .where((OutboxEvent e) => e.status == 'PENDING')
        .toList()
      ..sort((OutboxEvent a, OutboxEvent b) {
        // Priorité décroissante, puis ancienneté croissante.
        final int byPrio = (kEntityPriority[b.entityType] ?? 0)
            .compareTo(kEntityPriority[a.entityType] ?? 0);
        if (byPrio != 0) return byPrio;
        return a.createdAt.compareTo(b.createdAt);
      });
    return pending.length > limit ? pending.sublist(0, limit) : pending;
  }

  /// Nombre d'événements PENDING (badge de la pastille de sync).
  Future<int> pendingCount(String tenantId) async {
    final List<Map<String, dynamic>> all = await _db.queryOutbox(tenantId);
    return all
        .where((Map<String, dynamic> e) => e['status'] == 'PENDING')
        .length;
  }

  /// Dédoublonnage : cherche un événement PENDING identique (même URL,
  /// même méthode, même corps) — l'utilisateur qui réessaie une action hors
  /// ligne ne doit pas créer de doublon dans la file (replay = 1 seule fois).
  Future<String?> findIdenticalPending({
    required String url,
    required String method,
    required String payloadJson,
  }) async {
    final List<Map<String, dynamic>> all = await _db.queryOutbox('', allTenants: true);
    for (final Map<String, dynamic> m in all) {
      if (m['status'] != 'PENDING') continue;
      final OutboxEvent e = OutboxEvent.fromMap(m);
      if (!e.isReplayable) continue;
      final Map<String, dynamic>? req = e.requestMeta();
      if (req == null) continue;
      if (req['url'] == url &&
          (req['method'] as String?)?.toUpperCase() == method.toUpperCase() &&
          e.payload == payloadJson) {
        return e.id;
      }
    }
    return null;
  }

  /// Nombre de conflits non résolus.
  Future<int> conflictCount(String tenantId) async {
    final List<Map<String, dynamic>> all = await _db.queryOutbox(tenantId);
    return all
        .where((Map<String, dynamic> e) => e['status'] == 'CONFLICT')
        .length;
  }

  Future<void> markAsSynced(String eventId) async => _update(eventId, (
    Map<String, dynamic> e,
  ) {
    e['status'] = 'ACKNOWLEDGED';
    e['syncedAt'] = DateTime.now().toUtc().toIso8601String();
    e['errorMessage'] = null;
    return e;
  });

  Future<void> markAsFailed(String eventId, String error) async => _update(eventId, (
    Map<String, dynamic> e,
  ) {
    e['status'] = 'FAILED';
    e['errorMessage'] = error;
    e['retryCount'] = ((e['retryCount'] ?? 0) as int) + 1;
    e['attemptCount'] = ((e['attemptCount'] ?? 0) as int) + 1;
    e['lastAttemptAt'] = DateTime.now().toUtc().toIso8601String();
    return e;
  });

  Future<void> markAsConflict(String eventId, String? reason) async => _update(eventId, (
    Map<String, dynamic> e,
  ) {
    e['status'] = 'CONFLICT';
    e['errorMessage'] = reason;
    e['attemptCount'] = ((e['attemptCount'] ?? 0) as int) + 1;
    e['lastAttemptAt'] = DateTime.now().toUtc().toIso8601String();
    return e;
  });

  Future<void> markAsSyncing(String eventId) async => _update(eventId, (
    Map<String, dynamic> e,
  ) {
    e['status'] = 'SENT';
    e['lastAttemptAt'] = DateTime.now().toUtc().toIso8601String();
    e['attemptCount'] = ((e['attemptCount'] ?? 0) as int) + 1;
    return e;
  });

  /// Re-file en PENDING les FAILED d'origine TRANSITOIRE (réseau / 5xx) —
  /// miroir `requeueTransientlyFailedEvents` du web : un échec
  /// infrastructurel n'est pas un refus métier, il sera rejoué.
  Future<int> requeueTransientlyFailedEvents(String tenantId) async {
    final List<Map<String, dynamic>> all = await _db.queryOutbox(tenantId);
    final RegExp transientFailureRe = RegExp(
      r'max retries exceeded|sync service unavailable|502|503|504|failed to fetch|'
      r'load failed|network|push failed|sync request failed|timeout|connection|'
      r'socket|connectionerror|délai',
      caseSensitive: false,
    );
    final DateTime now = DateTime.now().toUtc();
    final Duration maxAge = const Duration(days: 7);
    int requeued = 0;
    for (final Map<String, dynamic> m in all) {
      if (m['status'] != 'FAILED') continue;
      final String? error = m['errorMessage'] as String?;
      if (error == null || !transientFailureRe.hasMatch(error)) continue;
      final DateTime created =
          DateTime.tryParse(m['createdAt'] as String? ?? '')?.toUtc() ?? now;
      if (now.difference(created) > maxAge) continue;
      m['status'] = 'PENDING';
      m['errorMessage'] = null;
      m['retryCount'] = 0; // ⭐ reset : l'échec n'était pas de son fait
      m['lastAttemptAt'] = now.toIso8601String();
      await _db.putOutboxEvent(m);
      requeued++;
    }
    return requeued;
  }

  /// Purge des événements obsolètes (miroir clearStaleEvents web) :
  /// ACKNOWLEDGED / SENT orphelins / FAILED épuisés / CONFLICT > 48 h.
  ///
  /// ⭐ ÉCART VOLONTAIRE PAR RAPPORT AU WEB — les PENDING ne sont JAMAIS
  ///    purgés, quel que soit leur âge. Le web supprime les PENDING > 24 h,
  ///    mais son propre auto-sync-trigger documente déjà ce risque
  ///    (« PERTE DE DONNÉES ») ; sur mobile, une école coupée du réseau un
  ///    week-end entier est le CAS NORMAL (adoption) : ses écritures de
  ///    samedi doivent partir lundi. Un PENDING porte metadata.request →
  ///    replay HTTP exact idempotent (local_id côté backend) : le garder
  ///    ne coûte rien et ne crée jamais de doublon. La taille de la file
  ///    reste bornée car les ACKNOWLEDGED sont purgés à chaque cycle.
  Future<int> clearStaleEvents(String tenantId) async {
    final List<Map<String, dynamic>> all = await _db.queryOutbox(tenantId);
    final DateTime now = DateTime.now().toUtc();
    int cleaned = 0;
    for (final Map<String, dynamic> m in all) {
      final DateTime created =
          DateTime.tryParse(m['createdAt'] as String? ?? '')?.toUtc() ?? now;
      final Duration age = now.difference(created);
      final String status = m['status'] as String;
      final bool shouldRemove =
          status == 'ACKNOWLEDGED' ||
              status == 'SENT' ||
              (status == 'FAILED' &&
                  ((m['retryCount'] ?? 0) as int) >= ((m['maxRetries'] ?? 10) as int)) ||
              (status == 'CONFLICT' && age > const Duration(hours: 48));
      if (shouldRemove) {
        await _db.deleteOutboxEvent(m['id'] as String);
        cleaned++;
      }
    }
    return cleaned;
  }

  /// Reset complet de la file (action « Nettoyer la file » de la feuille de
  /// synchronisation — miroir clearAllEvents web).
  Future<int> clearAllEvents(String tenantId) => _db.clearOutbox(tenantId);

  // ── Internes ─────────────────────────────────────────────────────────────
  Future<void> _update(
    String eventId,
    Map<String, dynamic> Function(Map<String, dynamic>) updater,
  ) async {
    // Scan global (tous tenants) : l'outbox local reste de taille réduite
    // (purge automatique) et la recherche par ID ne dépend d'aucun contexte.
    final List<Map<String, dynamic>> all = await _db.queryOutbox('', allTenants: true);
    for (final Map<String, dynamic> m in all) {
      if (m['id'] != eventId) continue;
      final Map<String, dynamic> updated = updater(Map<String, dynamic>.from(m));
      updated['updatedAt'] = DateTime.now().toUtc().toIso8601String();
      await _db.putOutboxEvent(updated);
      return;
    }
  }

  Map<String, dynamic> _eventToMap(OutboxEvent e) => <String, dynamic>{
        'id': e.id,
        'tenantId': e.tenantId,
        'entityType': e.entityType,
        'entityId': e.entityId,
        'operation': e.operation,
        'payload': e.payload,
        'metadata': e.metadata,
        'status': e.status,
        'priority': e.priority,
        'conflictStrategy': e.conflictStrategy,
        'retryCount': e.retryCount,
        'maxRetries': e.maxRetries,
        'attemptCount': e.attemptCount,
        'errorMessage': e.errorMessage,
        'localVersion': e.localVersion,
        'createdAt': e.createdAt,
        'updatedAt': e.updatedAt,
        'syncedAt': e.syncedAt,
        'lastAttemptAt': e.lastAttemptAt,
      };

  String _generateUUID() {
    final Random rnd = Random.secure();
    const String hex = '0123456789abcdef';
    final List<String> chars = <String>[];
    for (int i = 0; i < 32; i++) {
      chars.add(hex[rnd.nextInt(16)]);
    }
    // Format 8-4-4-4-12 avec version 4.
    return '${chars.sublist(0, 8).join()}-'
        '${chars.sublist(8, 12).join()}-'
        '4${chars.sublist(13, 16).join()}-'
        '8${chars.sublist(17, 20).join()}-'
        '${chars.sublist(20, 32).join()}';
  }
}

final Provider<OutboxService> outboxServiceProvider = Provider<OutboxService>((Ref ref) {
  return OutboxService(LocalDb());
});
