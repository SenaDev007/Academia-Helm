import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../auth/auth_controller.dart';
import '../storage/session_store.dart';
import 'local_db.dart';
import 'network_service.dart';
import 'outbox_service.dart';
import 'sync_engine.dart';

// ═══════════════════════════════════════════════════════════════════════════
// OFFLINE CONTROLLER — orchestrateur offline-first de l'app mobile,
// miroir Flutter du couple `sync-worker` + `sync-ui-context` du web :
//
//   • démarre le NetworkService (connectivity + ping serveur) ;
//   • synchronise AUTOMATIQUEMENT au retour du réseau (listener) ;
//   • cycle périodique (4 min) tant qu'il reste des écritures en attente ;
//   • bootstrap initial (pull des tables essentielles) à la connexion ;
//   • purge locale complète à la déconnexion (comme le web).
//
// Le badge/pastille de l'UI (OfflineBanner) lit l'état exposé ici.
// ═══════════════════════════════════════════════════════════════════════════

class OfflineState {
  const OfflineState({
    this.status = NetworkStatus.checking,
    this.pendingCount = 0,
    this.syncing = false,
    this.lastSyncAt,
    this.lastError,
    this.bootstrapped = false,
  });

  final NetworkStatus status;
  final int pendingCount;
  final bool syncing;
  final DateTime? lastSyncAt;
  final String? lastError;
  final bool bootstrapped;

  bool get isOnline => status == NetworkStatus.online;

  OfflineState copyWith({
    NetworkStatus? status,
    int? pendingCount,
    bool? syncing,
    DateTime? lastSyncAt,
    String? lastError,
    bool clearError = false,
    bool? bootstrapped,
  }) {
    return OfflineState(
      status: status ?? this.status,
      pendingCount: pendingCount ?? this.pendingCount,
      syncing: syncing ?? this.syncing,
      lastSyncAt: lastSyncAt ?? this.lastSyncAt,
      lastError: clearError ? null : (lastError ?? this.lastError),
      bootstrapped: bootstrapped ?? this.bootstrapped,
    );
  }
}

class OfflineController extends StateNotifier<OfflineState> {
  OfflineController(this._store) : super(const OfflineState()) {
    _init();
  }

  final SessionStore _store;

  NetworkService? _network;
  SyncEngine? _engine;
  OutboxService? _outbox;
  Dio? _dio;
  StreamSubscription<NetworkStatus>? _netSub;
  Timer? _periodicTimer;
  bool _wasOnline = false;

  static const Duration _periodicInterval = Duration(minutes: 4);

  /// Injecté par le provider : le Dio central de l'ApiClient (avec son
  /// intercepteur auth/offline) sert au replay exact des mutations.
  void attachDio(Dio dio) => _dio = dio;

  void _init() {
    _network ??= NetworkService();
    _outbox ??= OutboxService(LocalDb());

    // Réseau : démarrage + réaction aux transitions offline → online.
    _network!.start();
    _netSub?.cancel();
    _netSub = _network!.stream.listen((NetworkStatus status) {
      final bool online = status == NetworkStatus.online;
      state = state.copyWith(status: status);
      if (online && !_wasOnline) {
        // Retour de connexion → flush immédiat de l'outbox (miroir web).
        syncNow();
      }
      _wasOnline = online;
    });
    _wasOnline = _network!.status == NetworkStatus.online;
    state = state.copyWith(status: _network!.status);

    _refreshPending();
  }

  // ─────────────────────────────────────────────────────────────────────────
  // API publique
  // ─────────────────────────────────────────────────────────────────────────

  /// Session prête (login / resume / select-tenant) : GARDE-FOU de cohérence
  /// d'école, puis compte les écritures en attente et lance le bootstrap si
  /// première visite du tenant.
  Future<void> onSessionReady() async {
    await _ensureTenantCoherence();
    await _refreshPending();
    final String? tenantId = (await _store.readTenant())?.id;
    if (tenantId == null || tenantId.isEmpty) return;
    final Map<String, dynamic>? syncState = await LocalDb().getSyncState(tenantId);
    final bool bootstrapped = syncState?['bootstrapDone'] == true;
    state = state.copyWith(bootstrapped: bootstrapped);
    if (!bootstrapped && (_network?.isOnline ?? false)) {
      await bootstrap(tenantId);
    }
    _maybeStartPeriodic();
  }

  /// ⭐ GARDE-FOU CHANGEMENT D'ÉCOLE (retour promoteur 2026-12-13 — miroir
  /// web `ensureTenantCacheCoherence` / `purgeIfTenantChanged`) : si la base
  /// locale appartient encore à une AUTRE école que celle de la session
  /// courante, elle est purgée INTÉGRALEMENT (data_cache, response_cache,
  /// outbox, sync_state). Sans ce garde-fou, les données des deux écoles se
  /// mélangent dans SQLite (les réponses GET cachées ne sont PAS scopées par
  /// tenant) et, à la synchronisation, dans la base distante : le replay des
  /// écritures de l'ancienne école partirait avec le JWT du nouveau tenant.
  ///
  /// Le marqueur `local_tenant_context` est ensuite posé pour l'école
  /// courante (idempotent) ; pour les bases créées avant ce garde-fou (mise
  /// à jour d'app), le tenant déduit de la ligne sync_state la plus récente
  /// sert de repli.
  Future<void> _ensureTenantCoherence() async {
    final String? tenantId = (await _store.readTenant())?.id;
    if (tenantId == null || tenantId.isEmpty) return;
    final LocalDb db = LocalDb();
    try {
      final String? lastTenant =
          await db.getTenantContext() ?? await db.getFallbackLastTenant();
      if (lastTenant != null && lastTenant != tenantId) {
        await db.wipeAll(); // purge TOTALE des données de l'ancienne école
        state = state.copyWith(pendingCount: 0, bootstrapped: false);
      }
      final String? marker = await db.getTenantContext();
      if (marker != tenantId) {
        await db.saveTenantContext(tenantId);
      }
    } catch (_) {
      // Le garde-fou ne doit JAMAIS bloquer l'ouverture de session.
    }
  }

  /// ⭐ ANTI-PERTE au changement d'identité (sélection d'une autre école ou
  /// déconnexion — hook `ApiClient.beforeIdentityChange`) : tant que la
  /// session appartient ENCORE à l'école courante, pousser les écritures
  /// PENDING de sa file outbox. Après le changement, le JWT portera
  /// l'AUTRE école (ou plus aucune) : rejouer ces événements alors les
  /// écrirait dans la mauvaise école, et la purge locale du changement
  /// (wipeAll) les supprimerait définitivement. Best-effort : le changement
  /// d'identité ne doit JAMAIS être bloqué ni échouer pour cela.
  Future<void> flushBeforeIdentityChange() async {
    try {
      if (!(_network?.isOnline ?? false)) return;
      final String? tenantId = (await _store.readTenant())?.id;
      if (tenantId == null || tenantId.isEmpty) return;
      if (_dio == null) return;
      _engine ??= SyncEngine(_dio!, _store, _outbox!, LocalDb());
      await _outbox!.requeueTransientlyFailedEvents(tenantId);
      await _engine!.pushOutbox(tenantId);
      await _outbox!.clearStaleEvents(tenantId);
      await _refreshPending();
    } catch (_) {
      // Best-effort — jamais bloquant.
    }
  }

  /// Déconnexion : purge complète du cache local (source de vérité = serveur).
  Future<void> onSessionClosed() async {
    _periodicTimer?.cancel();
    _periodicTimer = null;
    try {
      await LocalDb().wipeAll();
    } catch (_) {/* purger n'est jamais bloquant */}
    state = OfflineState(status: state.status, pendingCount: 0);
  }

  /// Une écriture a été mise en file hors ligne (appelé par l'ApiClient).
  Future<void> notifyQueuedWrite() async {
    await _refreshPending();
    _maybeStartPeriodic();
  }

  /// Synchronisation manuelle ou automatique : push de l'outbox (+ pull).
  Future<bool> syncNow({bool withPull = false}) async {
    if (state.syncing) return false;
    if (!(_network?.isOnline ?? false)) return false;
    final String? tenantId = (await _store.readTenant())?.id;
    if (tenantId == null || tenantId.isEmpty) return false;
    if (_dio == null) return false;

    _engine ??= SyncEngine(_dio!, _store, _outbox!, LocalDb());

    state = state.copyWith(syncing: true, clearError: true);
    try {
      await _outbox!.requeueTransientlyFailedEvents(tenantId);
      final SyncResult push = await _engine!.pushOutbox(tenantId);
      // Hygiène (miroir web clearStaleEvents appelé APRÈS le push) :
      // purge des ACKNOWLEDGED / SENT orphelins / FAILED épuisés / CONFLICT
      // > 48 h. Les PENDING ne sont JAMAIS purgés (école coupée > 24 h =
      // cas normal — voir outbox_service.clearStaleEvents).
      await _outbox!.clearStaleEvents(tenantId);
      final int pending = await _outbox!.pendingCount(tenantId);
      DateTime? lastSync = state.lastSyncAt;

      if (withPull || push.success) {
        final SyncResult pull = await _engine!.pull(tenantId);
        if (pull.success) lastSync = DateTime.now();
      }

      await LocalDb().saveSyncState(<String, dynamic>{
        'tenantId': tenantId,
        'lastSyncAt': DateTime.now().toUtc().toIso8601String(),
        'lastPullAt': DateTime.now().toUtc().toIso8601String(),
        'lastSyncSuccess': push.success,
        'pendingEventsCount': pending,
        'conflictCount': await _outbox!.conflictCount(tenantId),
        'bootstrapDone': true,
      });

      // Hygiène : prune des copies GET de plus de 7 jours (le web laisse le
      // Service Worker évincer — ici un prune léger borne la base).
      await LocalDb().pruneResponseCache();

      state = state.copyWith(
        syncing: false,
        pendingCount: pending,
        lastSyncAt: lastSync,
        bootstrapped: true,
        clearError: push.success,
        lastError:
            push.success ? null : 'Synchronisation partielle — réessai automatique prévu',
      );
      _maybeStartPeriodic();
      return push.success;
    } catch (_) {
      final int pending = await _outbox!.pendingCount(tenantId);
      state = state.copyWith(
        syncing: false,
        pendingCount: pending,
        lastError: 'Synchronisation impossible — réessai automatique prévu',
      );
      return false;
    }
  }

  /// Bootstrap initial : téléchargement complet des tables essentielles
  /// (arrière-plan — ne bloque jamais l'UI).
  Future<void> bootstrap(String tenantId) async {
    if (!(_network?.isOnline ?? false)) return;
    if (_dio == null) return;
    _engine ??= SyncEngine(_dio!, _store, _outbox!, LocalDb());
    try {
      final SyncResult result = await _engine!.bootstrap(tenantId);
      state = state.copyWith(bootstrapped: result.success);
      if (result.success) {
        // ⭐ La base locale appartient désormais officiellement à cette école
        //    (miroir web : local_tenant_context écrit à chaque bootstrap) —
        //    le garde-fou de changement d'école s'appuie sur ce marqueur.
        await LocalDb().saveTenantContext(tenantId);
      }
    } catch (_) {
      // Réseau perdu en cours de route → le prochain syncNow complétera.
    }
  }

  /// Purge manuelle de la file (feuille de synchronisation).
  Future<void> clearQueue() async {
    final String? tenantId = (await _store.readTenant())?.id;
    if (tenantId != null && tenantId.isNotEmpty) {
      await _outbox?.clearAllEvents(tenantId);
      await _refreshPending();
    }
  }

  Future<void> refreshPending() => _refreshPending();

  // ─────────────────────────────────────────────────────────────────────────
  // Internes
  // ─────────────────────────────────────────────────────────────────────────

  Future<void> _refreshPending() async {
    final String? tenantId = (await _store.readTenant())?.id;
    if (tenantId == null || tenantId.isEmpty) return;
    final int pending = await _outbox!.pendingCount(tenantId);
    if (pending != state.pendingCount) {
      state = state.copyWith(pendingCount: pending);
    }
  }

  void _maybeStartPeriodic() {
    if (_periodicTimer != null) return;
    if (state.pendingCount == 0) {
      // Rien à envoyer : pas besoin de cycle (le retour réseau déclenchera).
      return;
    }
    _periodicTimer = Timer.periodic(_periodicInterval, (_) async {
      final String? tenantId = (await _store.readTenant())?.id;
      if (tenantId == null || tenantId.isEmpty) {
        _periodicTimer?.cancel();
        _periodicTimer = null;
        return;
      }
      final int pending = await _outbox!.pendingCount(tenantId);
      if (pending == 0) {
        _periodicTimer?.cancel();
        _periodicTimer = null;
        state = state.copyWith(pendingCount: 0);
        return;
      }
      await syncNow();
    });
  }

  @override
  void dispose() {
    _netSub?.cancel();
    _periodicTimer?.cancel();
    super.dispose();
  }
}

final StateNotifierProvider<OfflineController, OfflineState> offlineControllerProvider =
    StateNotifierProvider<OfflineController, OfflineState>((Ref ref) {
  final ApiClient api = ref.watch(apiClientProvider);
  final OfflineController controller = OfflineController(ref.watch(sessionStoreProvider));
  controller.attachDio(api.dio);

  // Pont vers l'ApiClient : chaque mutation mise en file hors ligne met à
  // jour le compteur de la pastille de synchronisation.
  api.onMutationQueued = () => controller.notifyQueuedWrite();

  // ⭐ Pont ANTI-PERTE : avant chaque changement d'identité (sélection d'une
  //    autre école, déconnexion), l'AuthController fait pousser par le
  //    contrôleur offline les écritures PENDING de l'école encore connectée.
  api.beforeIdentityChange = controller.flushBeforeIdentityChange;

  // Cycle de vie d'authentification : bootstrap à la connexion, purge à la
  // déconnexion (miroir clearSession web). Un changement de tenant
  // (promoteur « Entrer dans l'établissement ») relance aussi le bootstrap.
  ref.listen<AuthState>(authControllerProvider, (AuthState? prev, AuthState next) {
    final bool becameAuth = next.status == AuthStatus.authenticated &&
        (prev?.status != AuthStatus.authenticated);
    final bool becameUnauth = next.status == AuthStatus.unauthenticated &&
        (prev?.status != AuthStatus.unauthenticated);
    final bool tenantChanged = next.status == AuthStatus.authenticated &&
        prev != null &&
        (next.tenant?.id ?? '') != '' &&
        (next.tenant?.id ?? '') != (prev.tenant?.id ?? '');
    if (becameAuth || tenantChanged) {
      controller.onSessionReady();
    } else if (becameUnauth) {
      controller.onSessionClosed();
    }
  });

  ref.onDispose(controller.dispose);
  return controller;
});
