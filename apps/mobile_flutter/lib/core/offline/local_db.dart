import 'dart:async';
import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

// ═══════════════════════════════════════════════════════════════════════════
// LOCAL DB — équivalent natif Flutter de `local-db.service.ts` (web).
//
// PRINCIPE NON NÉGOCIABLE (cf. OFFLINE-FIRST-STATUS.md) :
//   « Le client peut TOUT faire offline.
//     Le serveur consolide et valide.
//     PostgreSQL est la source de vérité finale. »
//
// La base SQLite porte 5 familles de stores :
//   • outbox_events     → file des écritures locales (Outbox Pattern, miroir
//                         outbox.service.ts) ;
//   • sync_state        → état de synchronisation par tenant (dernière sync,
//                         pending count, conflits) ;
//   • data_cache        → données pullées depuis /sync/pull (une ligne par
//                         enregistrement, payload JSON, méta _version /
//                         _last_sync / _is_dirty / _deleted comme le web) ;
//   • response_cache    → cache des réponses GET (miroir offline-fetch :
//                         à une URL donnée on associe le dernier JSON reçu,
//                         servi en lecture hors ligne) ;
//   • local_tenant_context → MARQUEUR de l'école à laquelle appartient le
//                         contenu de la base (miroir du store IndexedDB
//                         homonyme côté web) : à l'ouverture d'une session,
//                         si le marqueur désigne une AUTRE école que celle
//                         connectée, la base est purgée INTÉGRALEMENT pour
//                         ne jamais mélanger les données de deux écoles.
// ═══════════════════════════════════════════════════════════════════════════

class LocalDb {
  const LocalDb._();

  /// Singleton accessible via le constructeur par défaut (`LocalDb()`) —
  /// toutes les méthodes utiles sont statiques ; l'instance n'est qu'une
  /// façade pour les call sites existants (api_client, outbox, sync).
  static const LocalDb _instance = LocalDb._();
  factory LocalDb() => _instance;

  static Database? _db;
  static Future<Database>? _opening;

  /// Ouvre (ou crée) la base locale — singleton asynchrone thread-safe.
  static Future<Database> get database {
    final Database? existing = _db;
    if (existing != null && existing.isOpen) return Future<Database>.value(existing);
    _opening ??= _open().then((Database db) {
      _db = db;
      return db;
    });
    return _opening!;
  }

  static Future<Database> _open() async {
    final String dir = await getDatabasesPath();
    return openDatabase(
      p.join(dir, 'academia_helm_offline.db'),
      // ⭐ v2 (2026-12-13) : + table local_tenant_context (garde-fou changement
      //    d'école — purge de la base quand le marqueur désigne une autre
      //    école que celle connectée). Migration onUpgrade pour les bases v1.
      version: 2,
      onConfigure: (Database db) async {
        await db.execute('PRAGMA journal_mode=WAL');
        await db.execute('PRAGMA synchronous=NORMAL');
      },
      onCreate: (Database db, int version) async {
        await _createTables(db);
      },
      onUpgrade: (Database db, int oldVersion, int newVersion) async {
        // Migrations incrémentales — v1 → v2 : création du marqueur tenant.
        if (oldVersion < 2) {
          await _createTenantContextTable(db);
        }
      },
    );
  }

  static Future<void> _createTables(Database db) async {
    await db.execute(<String>[
          'CREATE TABLE outbox_events (',
          '  id TEXT PRIMARY KEY,',
          '  tenant_id TEXT NOT NULL,',
          '  entity_type TEXT NOT NULL,',
          '  entity_id TEXT NOT NULL,',
          '  operation TEXT NOT NULL,', // CREATE | UPDATE | DELETE
          '  payload TEXT NOT NULL,', // JSON
          '  metadata TEXT,', // JSON — {request:{url,method,body}} pour le replay HTTP
          '  status TEXT NOT NULL DEFAULT \'PENDING\',', // PENDING|SENT|ACKNOWLEDGED|FAILED|CONFLICT
          '  priority INTEGER NOT NULL DEFAULT 0,',
          '  conflict_strategy TEXT NOT NULL DEFAULT \'LAST_WRITE_WINS\',',
          '  retry_count INTEGER NOT NULL DEFAULT 0,',
          '  max_retries INTEGER NOT NULL DEFAULT 10,',
          '  attempt_count INTEGER NOT NULL DEFAULT 0,',
          '  error_message TEXT,',
          '  local_version INTEGER NOT NULL,',
          '  created_at TEXT NOT NULL,',
          '  updated_at TEXT NOT NULL,',
          '  synced_at TEXT,',
          '  last_attempt_at TEXT',
          ')',
        ].join(' '));
        await db.execute('CREATE INDEX idx_outbox_pending '
            'ON outbox_events (tenant_id, status, created_at)');
        await db.execute(<String>[
          'CREATE TABLE sync_state (',
          '  tenant_id TEXT PRIMARY KEY,',
          '  last_sync_at TEXT,',
          '  last_pull_at TEXT,',
          '  last_sync_success INTEGER NOT NULL DEFAULT 0,',
          '  pending_events_count INTEGER NOT NULL DEFAULT 0,',
          '  conflict_count INTEGER NOT NULL DEFAULT 0,',
          '  bootstrap_done INTEGER NOT NULL DEFAULT 0,',
          '  updated_at TEXT NOT NULL',
          ')',
        ].join(' '));
        await db.execute(<String>[
          'CREATE TABLE data_cache (',
          '  store_name TEXT NOT NULL,', // nom de store normalisé (idbStoreForEntityType)
          '  record_id TEXT NOT NULL,',
          '  tenant_id TEXT NOT NULL,',
          '  payload TEXT NOT NULL,', // JSON de l'enregistrement
          '  version INTEGER NOT NULL DEFAULT 1,',
          '  is_dirty INTEGER NOT NULL DEFAULT 0,',
          '  deleted INTEGER NOT NULL DEFAULT 0,',
          '  last_sync TEXT NOT NULL,',
          '  PRIMARY KEY (store_name, record_id)',
          ')',
        ].join(' '));
        await db.execute(<String>[
          'CREATE TABLE response_cache (',
          '  url TEXT PRIMARY KEY,',
          '  method TEXT NOT NULL DEFAULT \'GET\',',
          '  status INTEGER NOT NULL DEFAULT 200,',
          '  body TEXT NOT NULL,', // JSON
          '  cached_at TEXT NOT NULL,',
          '  ttl_seconds INTEGER NOT NULL DEFAULT 0', // 0 = cache tant que rien ne l'invalide
          ')',
        ].join(' '));
        await _createTenantContextTable(db);
  }

  /// Table marqueur « à quelle école appartiennent les données locales »
  /// (miroir du store `local_tenant_context` du web — écrit à chaque
  /// bootstrap réussi, lu à chaque ouverture de session).
  static Future<void> _createTenantContextTable(Database db) async {
    await db.execute(<String>[
      'CREATE TABLE IF NOT EXISTS local_tenant_context (',
      '  id TEXT PRIMARY KEY,',
      '  updated_at TEXT NOT NULL',
      ')',
    ].join(' '));
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Outbox
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> putOutboxEvent(Map<String, dynamic> event) async {
    final Database db = await database;
    await db.insert(
      'outbox_events',
      <String, dynamic>{
        'id': event['id'] as String,
        'tenant_id': event['tenantId'] as String,
        'entity_type': event['entityType'] as String,
        'entity_id': event['entityId'] as String,
        'operation': event['operation'] as String,
        'payload': event['payload'] as String,
        'metadata': event['metadata'] as String?,
        'status': (event['status'] ?? 'PENDING') as String,
        'priority': (event['priority'] ?? 0) as int,
        'conflict_strategy': (event['conflictStrategy'] ?? 'LAST_WRITE_WINS') as String,
        'retry_count': (event['retryCount'] ?? 0) as int,
        'max_retries': (event['maxRetries'] ?? 10) as int,
        'attempt_count': (event['attemptCount'] ?? 0) as int,
        'error_message': event['errorMessage'] as String?,
        'local_version': (event['localVersion'] ?? 0) as int,
        'created_at': event['createdAt'] as String,
        'updated_at': event['updatedAt'] as String,
        'synced_at': event['syncedAt'] as String?,
        'last_attempt_at': event['lastAttemptAt'] as String?,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, dynamic>>> queryOutbox(String tenantId, {bool allTenants = false}) async {
    final Database db = await database;
    final List<Map<String, Object?>> rows = allTenants
        ? await db.query('outbox_events', orderBy: 'created_at ASC')
        : await db.query(
            'outbox_events',
            where: 'tenant_id = ?',
            whereArgs: <String>[tenantId],
            orderBy: 'created_at ASC',
          );
    return rows.map(_outboxRowToEvent).toList();
  }

  Future<void> deleteOutboxEvent(String id) async {
    final Database db = await database;
    await db.delete('outbox_events', where: 'id = ?', whereArgs: <String>[id]);
  }

  /// Supprime tous les événements d'un tenant (reset complet).
  Future<int> clearOutbox(String tenantId) async {
    final Database db = await database;
    return db.delete('outbox_events', where: 'tenant_id = ?', whereArgs: <String>[tenantId]);
  }

  static Map<String, dynamic> _outboxRowToEvent(Map<String, Object?> row) {
    return <String, dynamic>{
      'id': row['id'] as String,
      'tenantId': row['tenant_id'] as String,
      'entityType': row['entity_type'] as String,
      'entityId': row['entity_id'] as String,
      'operation': row['operation'] as String,
      'payload': row['payload'] as String,
      'metadata': row['metadata'] as String?,
      'status': row['status'] as String,
      'priority': (row['priority'] as int?) ?? 0,
      'conflictStrategy': row['conflict_strategy'] as String,
      'retryCount': (row['retry_count'] as int?) ?? 0,
      'maxRetries': (row['max_retries'] as int?) ?? 10,
      'attemptCount': (row['attempt_count'] as int?) ?? 0,
      'errorMessage': row['error_message'] as String?,
      'localVersion': (row['local_version'] as int?) ?? 0,
      'createdAt': row['created_at'] as String,
      'updatedAt': row['updated_at'] as String,
      'syncedAt': row['synced_at'] as String?,
      'lastAttemptAt': row['last_attempt_at'] as String?,
    };
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Sync state
  // ─────────────────────────────────────────────────────────────────────────
  Future<Map<String, dynamic>?> getSyncState(String tenantId) async {
    final Database db = await database;
    final List<Map<String, Object?>> rows = await db.query(
      'sync_state', where: 'tenant_id = ?', whereArgs: <String>[tenantId], limit: 1,
    );
    if (rows.isEmpty) return null;
    final Map<String, Object?> r = rows.first;
    return <String, dynamic>{
      'tenantId': r['tenant_id'] as String,
      'lastSyncAt': r['last_sync_at'] as String?,
      'lastPullAt': r['last_pull_at'] as String?,
      'lastSyncSuccess': (r['last_sync_success'] as int?) == 1,
      'pendingEventsCount': (r['pending_events_count'] as int?) ?? 0,
      'conflictCount': (r['conflict_count'] as int?) ?? 0,
      'bootstrapDone': (r['bootstrap_done'] as int?) == 1,
      'updatedAt': r['updated_at'] as String?,
    };
  }

  Future<void> saveSyncState(Map<String, dynamic> state) async {
    final Database db = await database;
    await db.insert(
      'sync_state',
      <String, dynamic>{
        'tenant_id': state['tenantId'] as String,
        'last_sync_at': state['lastSyncAt'] as String?,
        'last_pull_at': state['lastPullAt'] as String?,
        'last_sync_success': (state['lastSyncSuccess'] ?? false) ? 1 : 0,
        'pending_events_count': (state['pendingEventsCount'] ?? 0) as int,
        'conflict_count': (state['conflictCount'] ?? 0) as int,
        'bootstrap_done': (state['bootstrapDone'] ?? false) ? 1 : 0,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Data cache (données pullées — source de lecture hors ligne)
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> upsertRecords(
    String storeName,
    String tenantId,
    List<Map<String, dynamic>> records,
  ) async {
    if (records.isEmpty) return;
    final Database db = await database;
    final String now = DateTime.now().toUtc().toIso8601String();
    final Batch batch = db.batch();
    for (final Map<String, dynamic> record in records) {
      final String id = record['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      batch.insert(
        'data_cache',
        <String, dynamic>{
          'store_name': storeName,
          'record_id': id,
          'tenant_id': tenantId,
          'payload': jsonEncode(record),
          'version': 1,
          'is_dirty': 0,
          'deleted': 0,
          'last_sync': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  /// Toutes les lignes d'un store (hors enregistrements supprimés).
  Future<List<Map<String, dynamic>>> queryRecords(String storeName) async {
    final Database db = await database;
    final List<Map<String, Object?>> rows = await db.query(
      'data_cache',
      where: 'store_name = ? AND deleted = 0',
      whereArgs: <String>[storeName],
    );
    return _decodeRows(rows);
  }

  /// ⭐ Lecture pour la fusion write-through (miroir mergePendingEntities
  ///    web) : lignes d'un store POUR UN TENANT, avec ou sans les
  ///    suppressions locales en attente (les _deleted doivent être connus
  ///    pour être retirés des listes servies).
  Future<List<Map<String, dynamic>>> queryRecordsForTenant(
    String storeName,
    String tenantId, {
    bool includeDeleted = false,
  }) async {
    final Database db = await database;
    final List<Map<String, Object?>> rows = await db.query(
      'data_cache',
      where: includeDeleted
          ? 'store_name = ? AND tenant_id = ?'
          : 'store_name = ? AND tenant_id = ? AND deleted = 0',
      whereArgs: <String>[storeName, tenantId],
    );
    return _decodeRows(rows);
  }

  /// Ligne unique d'un store.
  Future<Map<String, dynamic>?> getRecord(String storeName, String recordId) async {
    final Database db = await database;
    final List<Map<String, Object?>> rows = await db.query(
      'data_cache',
      where: 'store_name = ? AND record_id = ?',
      whereArgs: <String>[storeName, recordId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final List<Map<String, dynamic>> decoded = _decodeRows(rows);
    return decoded.isEmpty ? null : decoded.first;
  }

  /// Écriture locale d'abord (offline-business.service.ts) : l'entité créée ou
  /// modifiée hors ligne est posée dans le cache avec _isDirty=true ; la
  /// lecture de l'UI reflète immédiatement l'écriture.
  Future<void> putDirtyRecord(
    String storeName,
    String tenantId,
    String recordId,
    Map<String, dynamic> payload,
  ) async {
    final Database db = await database;
    final Map<String, dynamic>? existing = await getRecord(storeName, recordId);
    await db.insert(
      'data_cache',
      <String, dynamic>{
        'store_name': storeName,
        'record_id': recordId,
        'tenant_id': tenantId,
        'payload': jsonEncode(payload),
        'version': ((existing?['_version'] as int?) ?? 0) + 1,
        'is_dirty': 1,
        'deleted': 0,
        'last_sync': existing?['_lastSync']?.toString() ??
            DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Suppression locale d'abord : l'enregistrement est masqué (deleted=1)
  /// jusqu'à confirmation serveur (pull suivant / purge).
  Future<void> markRecordDeleted(String storeName, String recordId) async {
    final Database db = await database;
    await db.update(
      'data_cache',
      <String, dynamic>{'deleted': 1, 'is_dirty': 1},
      where: 'store_name = ? AND record_id = ?',
      whereArgs: <String>[storeName, recordId],
    );
  }

  /// Suppression DÉFINITIVE d'une ligne locale — utilisée à la
  /// réconciliation après replay réussi : l'enregistrement créé hors ligne
  /// sous un ID local disparaît dès que le serveur confirme (la vérité
  /// arrive ensuite via pull / refetch sous l'ID serveur).
  Future<void> deleteRecord(String storeName, String recordId) async {
    final Database db = await database;
    await db.delete(
      'data_cache',
      where: 'store_name = ? AND record_id = ?',
      whereArgs: <String>[storeName, recordId],
    );
  }

  /// Le serveur a confirmé l'écriture → le flag _isDirty retombe (miroir
  /// sync-engine web : « Clear the _isDirty flag on the synced entity »).
  Future<void> markRecordSynced(String storeName, String recordId) async {
    final Database db = await database;
    await db.update(
      'data_cache',
      <String, dynamic>{
        'is_dirty': 0,
        'last_sync': DateTime.now().toUtc().toIso8601String(),
      },
      where: 'store_name = ? AND record_id = ?',
      whereArgs: <String>[storeName, recordId],
    );
  }

  /// Purge complète du cache de données d'un tenant (déconnexion).
  Future<int> clearDataCache(String tenantId) async {
    final Database db = await database;
    return db.delete('data_cache', where: 'tenant_id = ?', whereArgs: <String>[tenantId]);
  }

  static List<Map<String, dynamic>> _decodeRows(List<Map<String, Object?>> rows) {
    final List<Map<String, dynamic>> out = <Map<String, dynamic>>[];
    for (final Map<String, Object?> row in rows) {
      try {
        final Map<String, dynamic> payload =
            jsonDecode(row['payload'] as String) as Map<String, dynamic>;
        payload['_isDirty'] = (row['is_dirty'] as int?) == 1;
        payload['_deleted'] = (row['deleted'] as int?) == 1;
        payload['_lastSync'] = row['last_sync'];
        payload['_version'] = (row['version'] as int?) ?? 1;
        out.add(payload);
      } catch (_) {
        // Enregistrement illisible → ignoré (jamais bloquant).
      }
    }
    return out;
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Response cache (cache des réponses GET — miroir offline-fetch web)
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> putResponse(
    String url,
    int status,
    dynamic body, {
    int ttlSeconds = 0,
  }) async {
    final Database db = await database;
    await db.insert(
      'response_cache',
      <String, dynamic>{
        'url': url,
        'method': 'GET',
        'status': status,
        'body': body is String ? body : jsonEncode(body),
        'cached_at': DateTime.now().toUtc().toIso8601String(),
        'ttl_seconds': ttlSeconds,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Cache des réponses GET — miroir offline-fetch web V17.
  ///
  /// ⭐ PARITÉ WEB (readResponseCache) : une entrée PÉRIMÉE n'est JAMAIS
  ///    supprimée à la lecture — hors ligne elle est servie quand même
  ///    (« mieux que rien », spec §2.3) ; en ligne le défaut [allowStale=false]
  ///    ne sert que les entrées fraîches (staleTime 5 min) et laisse le réseau
  ///    rafraîchir. La suppression n'a lieu que via [invalidateResponseFamily]
  ///    / [clearResponseCache] / [pruneResponseCache].
  Future<Map<String, dynamic>?> getResponse(String url, {bool allowStale = false}) async {
    final Database db = await database;
    final List<Map<String, Object?>> rows = await db.query(
      'response_cache', where: 'url = ?', whereArgs: <String>[url], limit: 1,
    );
    if (rows.isEmpty) return null;
    final Map<String, Object?> r = rows.first;
    final int ttl = (r['ttl_seconds'] as int?) ?? 0;
    final DateTime cachedAt =
        DateTime.tryParse(r['cached_at'] as String? ?? '') ?? DateTime.now();
    final bool stale =
        ttl > 0 && DateTime.now().toUtc().difference(cachedAt.toUtc()).inSeconds > ttl;
    if (stale && !allowStale) return null;
    return <String, dynamic>{
      'url': r['url'] as String,
      'status': (r['status'] as int?) ?? 200,
      'body': jsonDecode(r['body'] as String),
      'cachedAt': r['cached_at'] as String,
      'stale': stale,
    };
  }

  /// Invalide les entrées d'une FAMILLE d'URL (miroir
  /// invalidateResponseCacheFamily web V18) : la [familyPath] est le chemin de
  /// la mutation amputé de ses segments UUID/verbes d'action (ex.
  /// `/api/students`). Toute entrée GET dont le chemin vaut exactement la
  /// famille ou descend d'elle (sous-ressource) est supprimée — les clés
  /// étant des URI complètes (avec query), le tri se fait côté Dart.
  Future<int> invalidateResponseFamily(String familyPath) async {
    final Database db = await database;
    final List<Map<String, Object?>> rows =
        await db.query('response_cache', columns: <String>['url']);
    int deleted = 0;
    for (final Map<String, Object?> row in rows) {
      final String url = row['url'] as String;
      String path = url.split('?').first;
      final Uri? uri = Uri.tryParse(path);
      if (uri != null && uri.scheme.isNotEmpty) path = uri.path;
      final bool match = path == familyPath || path.startsWith('$familyPath/');
      if (match) {
        await db.delete('response_cache', where: 'url = ?', whereArgs: <String>[url]);
        deleted++;
      }
    }
    return deleted;
  }

  Future<void> clearResponseCache() async {
    final Database db = await database;
    await db.delete('response_cache');
  }

  /// Hygiène : supprime les entrées GET plus vieilles que [maxAgeDays]
  /// (le web laisse le Service Worker évincer ; ici un prune léger appelé
  /// pendant la synchronisation borne la taille du cache).
  Future<int> pruneResponseCache({int maxAgeDays = 7}) async {
    final Database db = await database;
    final DateTime limit =
        DateTime.now().toUtc().subtract(Duration(days: maxAgeDays));
    return db.delete(
      'response_cache',
      where: 'cached_at < ?',
      whereArgs: <String>[limit.toIso8601String()],
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Contexte tenant (marqueur de cohérence — miroir local_tenant_context web)
  // ─────────────────────────────────────────────────────────────────────────

  /// École à laquelle appartient le contenu actuel de la base locale
  /// (null si la base est vierge / vient d'être purgée).
  Future<String?> getTenantContext() async {
    final Database db = await database;
    final List<Map<String, Object?>> rows =
        await db.query('local_tenant_context', limit: 1);
    if (rows.isEmpty) return null;
    return rows.first['id'] as String?;
  }

  /// Marque la base comme appartenant à [tenantId] (écrit après chaque
  /// bootstrap réussi et après chaque purge de cohérence).
  Future<void> saveTenantContext(String tenantId) async {
    final Database db = await database;
    await db.insert(
      'local_tenant_context',
      <String, dynamic>{
        'id': tenantId,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Fallback de cohérence pour les bases créées AVANT l'introduction du
  /// marqueur (mise à jour d'app : la base v1 n'a pas de
  /// local_tenant_context) : on déduit l'école de la ligne sync_state la
  /// plus récente. Null si la base est vierge.
  Future<String?> getFallbackLastTenant() async {
    final Database db = await database;
    final List<Map<String, Object?>> rows = await db.query(
      'sync_state',
      columns: <String>['tenant_id'],
      orderBy: 'updated_at DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['tenant_id'] as String?;
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Purge totale (déconnexion) — comme le web (clearSession → wipe local),
  // la déconnexion purge tout ; le serveur est la source de vérité.
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> wipeAll() async {
    final Database db = await database;
    final Batch batch = db.batch();
    batch.delete('outbox_events');
    batch.delete('sync_state');
    batch.delete('data_cache');
    batch.delete('response_cache');
    batch.delete('local_tenant_context');
    await batch.commit(noResult: true);
  }
}
