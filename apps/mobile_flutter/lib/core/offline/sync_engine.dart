import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../api/api_exception.dart' show QueuedOfflineException;
import '../storage/session_store.dart';
import 'local_db.dart';
import 'outbox_service.dart';

// Compat : l'exception « écriture mise en file hors ligne » vit désormais
// dans api_exception.dart (pour être interceptée par tous les écrans) —
// ré-exportée ici pour tout import historique.
export '../api/api_exception.dart' show QueuedOfflineException;

// ═══════════════════════════════════════════════════════════════════════════
// SYNC ENGINE — miroir Flutter de `sync-engine.service.ts` (web).
//
//   • PUSH  : envoi des opérations pending vers POST /sync/push
//             (batch max 100, priorité décroissante, idempotence local_id)
//             + REPLAY HTTP EXACT des mutations queued par l'intercepteur
//             offline de l'ApiClient (metadata.request) — l'endpoint réel
//             applique sa validation DTO et ses effets de bord (notifications,
//             numérotation, PDF, quotas…) exactement comme le web V18.
//   • PULL  : récupération des entités modifiées depuis POST /sync/pull
//             (delta `lastSyncAt`) → stockées dans data_cache.
//   • BOOTSTRAP : premier téléchargement complet (tables essentielles).
//
// PostgreSQL = source de vérité, SQLite locale = cache temporaire.
// Contrat backend (sync.controller.ts) :
//   POST /sync/pull  { tables?, lastSyncAt?, limit? }
//     → { success, entities: {table: records[]}, tables: rétro-compat }
//   POST /sync/push  { operations: [{id/local_id, table_name, record_id,
//                     operation_type, payload, client_timestamp, device_id}] }
//     → { success, successful_operations, conflicted_operations,
//         failed_operations, results: [{operation_id, status, error}] }
// ═══════════════════════════════════════════════════════════════════════════

class SyncResult {
  SyncResult({
    required this.success,
    required this.pushed,
    required this.conflicts,
    required this.errors,
    required this.pending,
    required this.pulledByTable,
    this.error,
  });

  final bool success;
  final int pushed;
  final int conflicts;
  final int errors;

  /// Événements restés en file (échec transitoire — ni succès ni échec
  /// définitif, nouvelle tentative au prochain cycle).
  final int pending;
  final Map<String, int> pulledByTable;
  final String? error;

  int get pulledTotal =>
      pulledByTable.values.fold<int>(0, (int a, int b) => a + b);
}

/// Tables essentielles du bootstrap initial — même whitelist que le web
/// (`ESSENTIAL_BOOTSTRAP_TABLES`) : dashboard pilotage, finances, pédagogie,
/// RH, élèves/parents, communication, paramètres, modules complémentaires.
const List<String> kEssentialBootstrapTables = <String>[
  // Dashboard pilotage
  'students', 'student_enrollments', 'classes', 'academic_classes',
  'school_levels', 'academic_years',
  // Finances
  'student_accounts', 'finance_transactions', 'fee_structures',
  'fee_overrides', 'fee_regimes', 'payments', 'invoices',
  // Pédagogie
  'subjects', 'attendance_records', 'class_subjects',
  'teacher_class_assignments', 'exam_scores', 'exams', 'evaluations',
  'grades', 'bulletins',
  // RH
  'staff', 'teachers', 'contracts',
  // Élèves : parents / tuteurs
  'guardians',
  // Communication
  'announcements', 'messages',
  // Paramètres
  'school_settings', 'settings_bilingual', 'settings_communication',
  'tenant_features', 'offline_sync_settings',
  // Academia Shop
  'shop_products', 'shop_categories', 'shop_sales', 'shop_orders',
  // Helm Connect / communauté
  'community_channels', 'community_messages', 'community_members',
];

/// Table pour chaque type d'entité — miroir `ENTITY_TO_TABLE` du web
/// (fallback : entityType.toLowerCase() + 's').
String tableForEntityType(String entityType) {
  const Map<String, String> map = <String, String>{
    SyncEntityType.student: 'students',
    SyncEntityType.studentEnrollment: 'student_enrollments',
    SyncEntityType.guardian: 'guardians',
    SyncEntityType.klass: 'classes',
    SyncEntityType.financeTransaction: 'finance_transactions',
    SyncEntityType.studentAccount: 'student_accounts',
    SyncEntityType.feeStructure: 'fee_structures',
    SyncEntityType.feeOverride: 'fee_overrides',
    SyncEntityType.payment: 'payments',
    SyncEntityType.expense: 'expenses',
    SyncEntityType.examScore: 'exam_scores',
    SyncEntityType.evaluation: 'evaluations',
    SyncEntityType.grade: 'grades',
    SyncEntityType.bulletin: 'bulletins',
    SyncEntityType.attendanceRecord: 'attendance_records',
    SyncEntityType.disciplineSanction: 'discipline_sanctions',
    SyncEntityType.staff: 'staff',
    SyncEntityType.payrollItem: 'payroll_items',
    SyncEntityType.leave: 'leaves',
    SyncEntityType.announcement: 'announcements',
    SyncEntityType.message: 'messages',
    SyncEntityType.document: 'documents',
  };
  return map[entityType] ?? '${entityType.toLowerCase()}s';
}

/// Normalise un nom d'entité/table retourné par le backend vers un nom de
/// store SQLite stable — miroir `normalizeToIdbStoreName` / store-names.ts :
/// lowercase, sans séparateurs, singulier (pas de « s » final sauf si le
/// nom singulier finit par « s »).
String storeForTable(String type) {
  String t = type.trim().toLowerCase().replaceAll('_', '').replaceAll('-', '');
  // Singuliarisation simple (students → student, class_diaries → classdiary).
  if (t.length > 3 && t.endsWith('ies')) {
    t = '${t.substring(0, t.length - 3)}y';
  } else if (t.length > 1 && t.endsWith('s') && !t.endsWith('ss')) {
    t = t.substring(0, t.length - 1);
  }
  return t;
}

/// Réponse de mutation mise en file hors ligne — voir `QueuedOfflineException`
/// dans `api_exception.dart` (ré-exportée ci-dessus).

class SyncEngine {
  SyncEngine(this._dio, this._store, this._outbox, this._db);

  final Dio _dio;
  final SessionStore _store;
  final OutboxService _outbox;
  final LocalDb _db;

  static const int _batchSize = 100;
  static const int _maxNetRetries = 2;
  static const Duration _retryBase = Duration(milliseconds: 800);

  /// Progression du pull : (courant, total, table en cours, records cumulés).
  void Function(int current, int total, String currentTable, int pulledSoFar)?
      onProgress;

  String? _deviceId;
  Future<String?> get _device async {
    _deviceId ??= await _store.readDeviceId();
    return _deviceId;
  }

  // ─────────────────────────────────────────────────────────────────────────
  // PUSH
  // ─────────────────────────────────────────────────────────────────────────
  Future<SyncResult> pushOutbox(String tenantId) async {
    final List<OutboxEvent> pending = await _outbox.pendingEvents(tenantId, limit: _batchSize);
    if (pending.isEmpty) {
      return SyncResult(
        success: true, pushed: 0, conflicts: 0, errors: 0,
        pending: 0, pulledByTable: const <String, int>{},
      );
    }

    final String? deviceId = await _device;
    int pushed = 0, conflicts = 0, errors = 0, transient = 0;

    // ⭐ SPLIT (miroir V4.0 web) : les événements portant metadata.request
    //    sont REJOUS vers leurs endpoints d'origine ; les autres passent
    //    par le batch générique /sync/push.
    final List<OutboxEvent> replayable =
        pending.where((OutboxEvent e) => e.isReplayable).toList();
    final List<OutboxEvent> tableOps =
        pending.where((OutboxEvent e) => !e.isReplayable).toList();

    // 1) Replay HTTP exact — validation DTO + effets de bord complets.
    for (final OutboxEvent event in replayable) {
      final Map<String, dynamic>? request = event.requestMeta();
      if (request == null) continue;
      await _outbox.markAsSyncing(event.id);
      final _ReplayOutcome outcome = await _replayRequest(request, tenantId);
      switch (outcome.kind) {
        case _ReplayKind.ok:
          await _outbox.markAsSynced(event.id);
          await _db.invalidateResponseFamily(request['url'] as String);
          pushed++;
        case _ReplayKind.conflict:
          await _outbox.markAsConflict(event.id, outcome.message);
          conflicts++;
        case _ReplayKind.rejected:
          await _outbox.markAsFailed(event.id, outcome.message ?? 'Refus du serveur');
          errors++;
        case _ReplayKind.transient:
          // Reste PENDING (markAsSyncing l'avait passé en SENT → re-file).
          await _outbox.markAsFailed(event.id, outcome.message ?? 'network');
          await _outbox.requeueTransientlyFailedEvents(tenantId);
          transient++;
      }
    }

    // 2) Batch générique /sync/push pour le reste (desktop-like).
    if (tableOps.isNotEmpty) {
      final List<Map<String, dynamic>> operations = tableOps
          .map((OutboxEvent e) => <String, dynamic>{
                'id': e.id,
                'local_id': e.id, // ⭐ idempotence backend (_sync_outbox)
                'table_name': tableForEntityType(e.entityType),
                'record_id': e.entityId,
                'operation_type': _opMap(e.operation),
                'payload': <String, dynamic>{
                  ...e.payloadMap(),
                  'tenantId': e.tenantId,
                  'version': e.localVersion,
                },
                'client_timestamp': e.createdAt,
                'device_id': deviceId,
                'priority': kEntityPriority[e.entityType] ?? 0,
              })
          .toList();

      final Map<String, dynamic>? res = await _postWithRetry(
        '/sync/push',
        <String, dynamic>{'operations': operations, 'device_id': deviceId},
      );
      if (res == null) {
        // Réseau/5xx : tout le lot reste en file (transitoire).
        transient += tableOps.length;
        await _outbox.requeueTransientlyFailedEvents(tenantId);
      } else {
        final List<dynamic> results = res['results'] is List ? res['results'] as List<dynamic> : const <dynamic>[];
        final Map<String, dynamic> byId = <String, dynamic>{
          for (final dynamic r in results)
            if (r is Map<String, dynamic>)
              (r['operation_id'] ?? r['local_id'] ?? r['id'])?.toString() ?? '': r,
        };
        for (final OutboxEvent e in tableOps) {
          final Map<String, dynamic>? r = byId[e.id];
          final String status = (r?['status'] ?? 'ERROR').toString().toUpperCase();
          if (status == 'SUCCESS') {
            await _outbox.markAsSynced(e.id);
            pushed++;
          } else if (status == 'CONFLICT') {
            await _outbox.markAsConflict(e.id, r?['error']?.toString());
            conflicts++;
          } else {
            await _outbox.markAsFailed(e.id, r?['error']?.toString() ?? 'Erreur serveur');
            errors++;
          }
        }
      }
    }

    return SyncResult(
      success: errors == 0,
      pushed: pushed,
      conflicts: conflicts,
      errors: errors,
      pending: transient,
      pulledByTable: const <String, int>{},
    );
  }

  String _opMap(String operation) {
    switch (operation) {
      case 'CREATE':
        return 'INSERT';
      case 'DELETE':
        return 'DELETE';
      default:
        return 'UPDATE';
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // PULL
  // ─────────────────────────────────────────────────────────────────────────
  Future<SyncResult> pull(
    String tenantId, {
    List<String>? tables,
    String? lastSyncAt,
  }) async {
    final Map<String, dynamic> body = <String, dynamic>{
      if (tables != null && tables.isNotEmpty) 'tables': tables,
      if (lastSyncAt != null && lastSyncAt.isNotEmpty) 'lastSyncAt': lastSyncAt,
      'limit': 5000,
    };
    final Map<String, dynamic>? res = await _postWithRetry('/sync/pull', body);
    if (res == null) {
      return SyncResult(
        success: false, pushed: 0, conflicts: 0, errors: 0, pending: 0,
        pulledByTable: const <String, int>{}, error: 'network',
      );
    }

    final Map<String, dynamic> entities =
        (res['entities'] is Map<String, dynamic>)
            ? res['entities'] as Map<String, dynamic>
            : (res['tables'] is Map<String, dynamic>
                ? res['tables'] as Map<String, dynamic>
                : <String, dynamic>{});

    final Map<String, int> pulledByTable = <String, int>{};
    final List<dynamic> keys = entities.keys.toList();
    int pulledSoFar = 0;
    int idx = 0;
    for (final dynamic key in keys) {
      final String tableName = key.toString();
      final dynamic rows = entities[key];
      final List<Map<String, dynamic>> records = rows is List
          ? rows
              .whereType<Map<String, dynamic>>()
              .map(Map<String, dynamic>.from)
              .toList()
          : const <Map<String, dynamic>>[];
      if (records.isNotEmpty) {
        await _db.upsertRecords(storeForTable(tableName), tenantId, records);
      }
      pulledByTable[tableName] = records.length;
      pulledSoFar += records.length;
      idx++;
      onProgress?.call(idx, keys.length, tableName, pulledSoFar);
    }

    return SyncResult(
      success: true,
      pushed: 0, conflicts: 0, errors: 0, pending: 0,
      pulledByTable: pulledByTable,
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // BOOTSTRAP (premier téléchargement — miroir offlineSyncService.bootstrap)
  // ─────────────────────────────────────────────────────────────────────────
  Future<SyncResult> bootstrap(String tenantId) async {
    // Le pull sans lastSyncAt = téléchargement COMPLET des tables
    // essentielles (whitelist kEssentialBootstrapTables, comme le web).
    final SyncResult result = await pull(
      tenantId,
      tables: kEssentialBootstrapTables,
    );
    if (result.success) {
      final Map<String, dynamic>? state = await _db.getSyncState(tenantId);
      await _db.saveSyncState(<String, dynamic>{
        'tenantId': tenantId,
        'lastSyncAt': DateTime.now().toUtc().toIso8601String(),
        'lastPullAt': DateTime.now().toUtc().toIso8601String(),
        'lastSyncSuccess': true,
        'pendingEventsCount':
            await _outbox.pendingCount(tenantId),
        'conflictCount': state?['conflictCount'] ?? 0,
        'bootstrapDone': true,
      });
    }
    return result;
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Replay HTTP exact d'une mutation queued (miroir replayOfflineRequest)
  // ─────────────────────────────────────────────────────────────────────────
  Future<_ReplayOutcome> _replayRequest(
    Map<String, dynamic> request,
    String tenantId,
  ) async {
    final String url = request['url'] as String;
    final String method = (request['method'] as String).toUpperCase();
    final dynamic body = request['body'];

    // L'URL mise en file est le chemin Dio d'origine (relatif au baseUrl,
    // ex. `/students`) — on rejoue exactement la même requête : l'endpoint
    // réel applique sa validation DTO et ses effets de bord.
    try {
      final Response<dynamic> res = await _dio.request<dynamic>(
        url,
        options: Options(method: method),
        data: body,
      );
      // 2xx → succès (intercepteur 401 déjà géré par l'ApiClient).
      final Map<String, dynamic>? serverData = res.data is Map<String, dynamic>
          ? res.data as Map<String, dynamic>
          : null;
      return _ReplayOutcome.ok(serverData);
    } on DioException catch (e) {
      final int? status = e.response?.statusCode;
      final String message = _serverMessage(e) ?? 'HTTP ${status ?? '—'}';
      if (status != null && status >= 400 && status < 500) {
        // Refus MÉTIER → FAILED définitif (ne sera pas rejoué).
        return _ReplayOutcome.rejected(message);
      }
      // 5xx / réseau → transitoire (rejoué au prochain cycle).
      return _ReplayOutcome.transient(message);
    } catch (_) {
      return _ReplayOutcome.transient('network');
    }
  }

  String? _serverMessage(DioException e) {
    final dynamic data = e.response?.data;
    if (data is Map<String, dynamic>) {
      final dynamic message = data['message'] ?? data['error'];
      if (message != null) return message.toString();
    }
    if (data is String && data.isNotEmpty && data.length < 300) return data;
    return null;
  }

  // ─────────────────────────────────────────────────────────────────────────
  // POST avec retry exponentiel (miroir fetchWithAuth web) — 5xx et réseau
  // retentés, 4xx immédiat.
  // ─────────────────────────────────────────────────────────────────────────
  Future<Map<String, dynamic>?> _postWithRetry(
    String path,
    Map<String, dynamic> body,
  ) async {
    for (int attempt = 0; attempt <= _maxNetRetries; attempt++) {
      try {
        final Response<dynamic> res = await _dio.post<dynamic>(path, data: body);
        return res.data is Map<String, dynamic>
            ? res.data as Map<String, dynamic>
            : <String, dynamic>{};
      } on DioException catch (e) {
        final int? status = e.response?.statusCode;
        if (status != null && status < 500) return null; // refus métier : stop
      } catch (_) {
        // réseau / timeout → retry
      }
      if (attempt < _maxNetRetries) {
        await Future<void>.delayed(_retryBase * (1 << attempt));
      }
    }
    return null;
  }
}

enum _ReplayKind { ok, conflict, rejected, transient }

class _ReplayOutcome {
  const _ReplayOutcome._(this.kind, this.message, this.serverData);
  factory _ReplayOutcome.ok(Map<String, dynamic>? serverData) =>
      _ReplayOutcome._(_ReplayKind.ok, null, serverData);
  factory _ReplayOutcome.conflict(String? message) =>
      _ReplayOutcome._(_ReplayKind.conflict, message, null);
  factory _ReplayOutcome.rejected(String? message) =>
      _ReplayOutcome._(_ReplayKind.rejected, message, null);
  factory _ReplayOutcome.transient(String? message) =>
      _ReplayOutcome._(_ReplayKind.transient, message, null);

  final _ReplayKind kind;
  final String? message;
  final Map<String, dynamic>? serverData;
}
