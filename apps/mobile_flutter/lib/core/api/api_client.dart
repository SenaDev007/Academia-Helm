import 'dart:convert';

import 'package:dio/dio.dart';

import '../api/api_exception.dart';
import '../constants/api_constants.dart';
import '../offline/local_db.dart';
import '../offline/outbox_service.dart';
import '../storage/session_store.dart';

/// Client HTTP central — équivalent de l'intercepteur axios de la web-app :
///  • en-tête `Authorization: Bearer <accessToken>` sur chaque requête ;
///  • en-tête `X-AH-Native-App: 1` → refresh token valable 90 jours ;
///  • `X-Tenant-ID` informatif (la source de vérité reste le JWT) ;
///  • sur 401 : refresh en single-flight puis relance de la requête ;
///  • ⭐ OFFLINE-FIRST (miroir offline-fetch.ts + outbox.service.ts web) :
///      – GET  : chaque réponse JSON est mise en cache (SQLite response_cache)
///        et resservie automatiquement si le réseau tombe (données en cache) ;
///      – écritures (POST/PUT/PATCH/DELETE) : si le serveur est injoignable,
///        la requête est mise en file OUTBOX (replay HTTP exact à la
///        reconnexion, géré par le SyncEngine) et l'écran reçoit une
///        QueuedOfflineException avec un message clair ;
///      – une mutation réussie invalide le cache GET de la ressource ;
///      – une panne réseau pendant le refresh ne déconnecte PLUS la session.
class ApiClient {
  /// ⭐ Année scolaire + niveau scolaire résolus au niveau GLOBAL — injectés
  ///    dans CHAQUE requête par _onRequest, exactement comme l'intercepteur
  ///    axios de la web-app (src/lib/api/client.ts l.95-125 : localStorage
  ///    'academicYear' → header `x-academic-year-id` ; 'schoolLevel' →
  ///    `x-school-level-id`). Alimentés par AcademicYearController et
  ///    UserScopeNotifier. Le backend (AcademicYearEnforcementInterceptor)
  ///    s'en sert pour tracer l'année dans query/body quand le DTO l'accepte.
  static String? academicYearHeaderId;
  static String? schoolLevelHeaderId;

  /// ⭐ 2026-12-12 (retour promoteur — « les données prennent quelques
  ///    secondes pour charger ») — à mettre à `true` le temps d'un
  ///    rechargement EXPLICITE (pull-to-refresh) pour forcer le réseau et
  ///    ignorer le cache GET local.
  static bool bypassCache = false;

  /// ⭐ Parité WEB — miroir du `staleTime: 5 * 60 * 1000` du QueryClient
  ///    web (src/lib/query/query-client.ts) : une réponse GET reste
  ///    « fraîche » 5 minutes — toute re-navigation sur la même ressource
  ///    est servie INSTANTANÉMENT depuis le cache local (SQLite), comme le
  ///    refetchOnMount:false + staleTime du web. Invalidation par écriture
  ///    (invalidateResponseFamily) déjà en place ci-dessous.
  static const int kGetCacheTtlSeconds = 300;

  ApiClient(this._store) {
    _dio = Dio(BaseOptions(
      baseUrl: ApiConstants.baseUrl,
      connectTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(seconds: 30),
      sendTimeout: const Duration(seconds: 30),
      headers: <String, dynamic>{
        ApiConstants.nativeHeader: ApiConstants.nativeHeaderValue,
      },
      validateStatus: (int? status) => status != null && status >= 200 && status < 300,
    ));

    _dio.interceptors.add(InterceptorsWrapper(
      onRequest: _onRequest,
      onResponse: _onResponse,
      onError: _onError,
    ));
    _outbox = OutboxService(_localDb);
  }

  final SessionStore _store;
  final LocalDb _localDb = LocalDb();
  late final OutboxService _outbox;
  late final Dio _dio;
  Future<String?>? _refreshInFlight;

  /// Appelé quand la session est définitivement expirée (refresh impossible).
  void Function()? onSessionExpired;

  /// Appelé quand une écriture vient d'être mise en file hors ligne
  /// (mise à jour de la pastille de synchronisation — OfflineController).
  void Function()? onMutationQueued;

  Dio get dio => _dio;

  void dispose() {
    _dio.close();
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Requête — en-têtes d'authentification et de contexte
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> _onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    final String? token = await _store.readAccessToken();
    if (token != null && token.isNotEmpty) {
      options.headers['Authorization'] = 'Bearer $token';
    }
    final String? tenantId = await _currentTenantId();
    if (tenantId != null && tenantId.isNotEmpty) {
      options.headers['X-Tenant-ID'] = tenantId;
    }
    // ⭐ PARITÉ WEB — headers de contexte académique (client.ts l.95-125).
    //    Règle identique au web (year-header.ts) : on n'injecte PAS si la
    //    requête précise déjà l'identifiant en query/body — l'intercepteur
    //    backend rejette tout conflit header ≠ query/body (règles 2/3).
    final String? yearId = academicYearHeaderId;
    if (yearId != null && yearId.isNotEmpty && !_explicitlyScoped(options, 'academicYearId')) {
      options.headers['x-academic-year-id'] = yearId;
    }
    final String? levelId = schoolLevelHeaderId;
    if (levelId != null && levelId.isNotEmpty && !_explicitlyScoped(options, 'schoolLevelId')) {
      options.headers['x-school-level-id'] = levelId;
    }

    // ⭐ CACHE-FIRST GET (miroir staleTime 5 min du web) — re-navigation
    //    sur une ressource fraîche = rendu INSTANTANÉ, plus d'attente
    //    réseau visible quand on revient sur un onglet déjà visité.
    final String method = options.method.toUpperCase();
    if (!ApiClient.bypassCache &&
        method == 'GET' &&
        !_isAuthPath(options.path) &&
        options.responseType == ResponseType.json) {
      try {
        final Map<String, dynamic>? cached =
            await _localDb.getResponse(_cacheKey(options));
        if (cached != null) {
          return handler.resolve(Response<dynamic>(
            requestOptions: options,
            data: cached['body'],
            statusCode: (cached['status'] as int?) ?? 200,
          ));
        }
      } catch (_) {
        // Le cache ne doit JAMAIS bloquer la requête réseau.
      }
    }

    handler.next(options);
  }

  /// La requête précise-t-elle déjà cet identifiant en query ou en body ?
  /// (miroir exact de la garde `academicYearId=` déjà présent du web).
  bool _explicitlyScoped(RequestOptions options, String key) {
    final dynamic q = options.queryParameters[key];
    if (q != null && q.toString().isNotEmpty) return true;
    final dynamic body = options.data;
    if (body is Map && body[key] != null && body[key].toString().isNotEmpty) return true;
    return false;
  }

  Future<String?> _currentTenantId() => _store.readTenant().then((t) => t?.id);

  // ─────────────────────────────────────────────────────────────────────────
  // Réponse 2xx — cache GET + invalidation famille après mutation
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> _onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) async {
    try {
      final RequestOptions opts = response.requestOptions;
      final String method = opts.method.toUpperCase();
      final bool isMutation =
          method == 'POST' || method == 'PUT' || method == 'PATCH' || method == 'DELETE';
      if (isMutation) {
        // La ressource vient de changer → cache GET de la famille périmé
        // (miroir invalidateResponseCacheFamily web).
        await _localDb.invalidateResponseFamily(_cacheKey(opts));
      } else if (method == 'GET' &&
          !_isAuthPath(opts.path) &&
          opts.responseType == ResponseType.json &&
          response.statusCode == 200 &&
          _isCacheableData(response.data)) {
        // ⭐ TTL 5 min (staleTime web) — au-delà, getResponse() renvoie
        //    null → la requête repart sur le réseau (fraîcheur garantie).
        await _localDb.putResponse(_cacheKey(opts), 200, response.data,
            ttlSeconds: ApiClient.kGetCacheTtlSeconds);
      }
    } catch (_) {
      // Le cache ne doit JAMAIS bloquer la réponse réseau.
    }
    handler.next(response);
  }

  bool _isCacheableData(dynamic data) {
    if (data == null) return false;
    if (data is Map<String, dynamic> || data is List<dynamic>) return true;
    return false; // chaînes brutes / binaires → pas de cache
  }

  /// Clé de cache stable : chemin + requête (indépendant du host).
  String _cacheKey(RequestOptions opts) {
    final Uri uri = opts.uri;
    return uri.toString();
  }

  bool _isAuthPath(String path) =>
      path.contains('/auth/') ||
      path.contains('/sync') ||
      path.contains('/health');

  // ─────────────────────────────────────────────────────────────────────────
  // Erreurs — offline-first, refresh 401, session
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> _onError(DioException err, ErrorInterceptorHandler handler) async {
    // 0) Une mutation déjà mise en file repart en l'état (pas de re-queue).
    if (err.error is QueuedOfflineException) {
      return handler.reject(err);
    }

    final RequestOptions opts = err.requestOptions;
    final String method = opts.method.toUpperCase();
    final bool isMutation =
        method == 'POST' || method == 'PUT' || method == 'PATCH' || method == 'DELETE';
    final bool noResponse = err.response == null;
    final bool isNetworkError = noResponse ||
        err.type == DioExceptionType.connectionTimeout ||
        err.type == DioExceptionType.sendTimeout ||
        err.type == DioExceptionType.receiveTimeout ||
        err.type == DioExceptionType.connectionError;

    // 1) PANNE RÉSEAU (le serveur n'a pas répondu).
    if (isNetworkError && noResponse) {
      // a. Lecture : servir le cache local (miroir offline-fetch web).
      if (method == 'GET' && !_isAuthPath(opts.path)) {
        try {
          final Map<String, dynamic>? cached =
              await _localDb.getResponse(_cacheKey(opts));
          if (cached != null) {
            final Response<dynamic> cachedResponse = Response<dynamic>(
              requestOptions: opts,
              data: cached['body'],
              statusCode: 200,
            );
            return handler.resolve(cachedResponse);
          }
        } catch (_) {/* pas de cache → erreur réseau classique */}
      }

      // b. Écriture : mise en file OUTBOX (replay HTTP exact à la
      //    reconnexion) — sauf auth/sync/uploads multipart ET requêtes
      //    marquées `extra: {'noOutbox': true}` (ex. parse/fill EduMaster :
      //    payloads volumineux + corrections de base → un replay différée
      //    n'aurait aucun sens et risquerait de doubler les corrections).
      if (isMutation &&
          opts.extra['noOutbox'] != true &&
          !_isAuthPath(opts.path) &&
          !(opts.data is FormData)) {
        try {
          await _queueMutation(opts);
        } catch (_) {
          // La file ne doit jamais masquer l'erreur réseau d'origine.
        }
      }
      return handler.next(err);
    }

    // 2) 401 → refresh single-flight puis relance.
    //    ⭐ 2026-12-10 — SESSION TOUJOURS OUVERTE (consigne direction : la
    //    déconnexion doit être un geste VOLONTAIRE, jamais automatique) :
    //    – garde anti-boucle : chaque requête ne peut être relancée après
    //      refresh qu'UNE seule fois (extra.ahRetried) — avant, un 401
    //      persistant déclenchait refresh → relance → 401 → refresh… sans fin ;
    //    – purge locale UNIQUEMENT sur un refus d'authentification explicite
    //      du serveur (401/403 du refresh, ou absence de refresh token). Une
    //      erreur 5xx/429 (déploiement Railway en cours, rate limit) ou une
    //      panne réseau PENDANT le refresh conserve la session locale : le
    //      prochain appel re-tentera le refresh et l'utilisateur reste
    //      connecté — comme WhatsApp.
    final int? status = err.response?.statusCode;
    final String path = opts.path;
    final bool isAuthCall =
        path.contains(ApiConstants.refresh) || path.contains(ApiConstants.login);
    final bool alreadyRetried = opts.extra['ahRetried'] == true;

    if (status == 401 && !isAuthCall && !alreadyRetried) {
      try {
        final String? newAccess = await _ensureRefreshed();
        if (newAccess != null && newAccess.isNotEmpty) {
          opts.headers['Authorization'] = 'Bearer $newAccess';
          opts.extra['ahRetried'] = true;
          final Response<dynamic> response = await _dio.fetch<dynamic>(opts);
          return handler.resolve(response);
        }
        // Aucun refresh token stocké → il n'y a plus de session du tout.
        await _store.clearSession();
        onSessionExpired?.call();
      } on DioException catch (refreshErr) {
        final int? refreshStatus = refreshErr.response?.statusCode;
        if (refreshStatus == 401 || refreshStatus == 403) {
          // Refus explicite du serveur (refresh expiré/révoqué) → session
          // réellement terminée.
          await _store.clearSession();
          onSessionExpired?.call();
        }
        // Sinon (réseau, 5xx, 429…) : la session locale est CONSERVÉE —
        // aucune déconnexion automatique. L'erreur d'origine continue
        // (l'écran affiche son message, le mode hors ligne prend le relais).
      } catch (_) {
        // Incident local inattendu pendant le refresh : on ne purge PAS —
        // la déconnexion reste un geste volontaire.
      }
    }
    handler.next(err);
  }

  /// Mise en file d'une écriture échouée pour cause de réseau (miroir
  /// outbox.service.ts web) : replay HTTP exact via metadata.request.
  Future<void> _queueMutation(RequestOptions opts) async {
    final String method = opts.method.toUpperCase();
    final String url = opts.path;
    final dynamic data = opts.data;
    final String bodyJson = _encodeBody(data);

    // Dédoublonnage : une écriture identique déjà en file n'est pas dupliquée
    // (l'utilisateur qui réessaie hors ligne ne crée pas deux enregistrements).
    final String? existingId =
        await _outbox.findIdenticalPending(url: url, method: method, payloadJson: bodyJson);
    if (existingId != null) {
      onMutationQueued?.call();
      return;
    }

    final String? tenantId = await _currentTenantId();
    final String entityId = _entityIdFromPath(url);
    await _outbox.createEvent(
      tenantId: tenantId ?? '',
      operation: method == 'POST'
          ? 'CREATE'
          : method == 'DELETE'
              ? 'DELETE'
              : 'UPDATE',
      entityType: SyncEntityType.generic,
      entityId: entityId,
      payload: <String, dynamic>{'body': bodyJson},
      metadata: <String, dynamic>{
        'request': <String, dynamic>{
          'url': url,
          'method': method,
          'body': bodyJson,
        },
      },
    );
    onMutationQueued?.call();
  }

  String _encodeBody(dynamic data) {
    try {
      if (data == null) return '';
      if (data is Map<String, dynamic> || data is List<dynamic>) {
        return _safeEncode(data);
      }
      return data.toString();
    } catch (_) {
      return '';
    }
  }

  String _safeEncode(dynamic value) {
    try {
      return jsonEncode(value);
    } catch (_) {
      if (value is Map) {
        final Map<String, dynamic> clean = <String, dynamic>{};
        value.forEach((dynamic k, dynamic v) {
          clean[k.toString()] = v is String || v is num || v is bool || v == null
              ? v
              : v.toString();
        });
        return jsonEncode(clean);
      }
      return '';
    }
  }

  String _entityIdFromPath(String path) {
    final String clean = path.split('?').first;
    final List<String> parts =
        clean.split('/').where((String s) => s.isNotEmpty).toList();
    return parts.isEmpty ? 'batch' : parts.last;
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Refresh single-flight : plusieurs 401 simultanés ne déclenchent
  // qu'un seul appel de rotation (le backend fait tourner le refresh
  // token à chaque usage — cf. JwtAuthGuard).
  // ─────────────────────────────────────────────────────────────────────────
  Future<String?> _ensureRefreshed() {
    _refreshInFlight ??= _doRefresh().whenComplete(() => _refreshInFlight = null);
    return _refreshInFlight!;
  }

  Future<String?> _doRefresh() async {
    final String? refresh = await _store.readRefreshToken();
    if (refresh == null || refresh.isEmpty) return null;

    final Dio bare = Dio(BaseOptions(
      baseUrl: ApiConstants.baseUrl,
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(seconds: 20),
      headers: <String, dynamic>{
        ApiConstants.nativeHeader: ApiConstants.nativeHeaderValue,
      },
    ));

    final Response<dynamic> res = await bare.post<dynamic>(
      ApiConstants.refresh,
      data: <String, dynamic>{'refreshToken': refresh},
    );
    final Map<String, dynamic> data =
        res.data is Map<String, dynamic> ? res.data as Map<String, dynamic> : const {};
    final String? access = data['accessToken'] as String?;
    final String? newRefresh = data['refreshToken'] as String?;
    if (access == null || access.isEmpty) return null;

    await _store.saveTokens(
      accessToken: access,
      refreshToken: (newRefresh != null && newRefresh.isNotEmpty) ? newRefresh : refresh,
    );
    return access;
  }

  /// Reprise de session à froid : tente un refresh immédiat.
  ///  • `valid`        → session rafraîchie avec succès ;
  ///  • `offline-kept` → réseau indisponible OU panne serveur temporaire :
  ///    la session locale est CONSERVÉE (lecture depuis le cache, écritures
  ///    en outbox, refresh re-tenté au prochain appel) ;
  ///  • `invalid`      → refus explicite du serveur (401/403) : session
  ///    définitivement terminée — déconnexion volontaire ou révocation.
  ///
  /// ⭐ 2026-12-10 — JAMAIS de déconnexion automatique (consigne direction :
  /// « comme WhatsApp, l'utilisateur retrouve son espace à chaque retour »).
  /// Avant, TOUTE erreur du refresh (502/503 pendant un déploiement, 429 rate
  /// limit, timeout DNS…) purgeait la session → l'utilisateur devait
  /// repasser par sélection école → portail → login à chaque démarrage.
  Future<String> resumeSession() async {
    final String? refresh = await _store.readRefreshToken();
    if (refresh == null || refresh.isEmpty) {
      // ⭐ déc. 2026 — Portail PARENT : token portal 24 h SANS refresh token
      //    (miroir web portalSessionId). Avant : « invalid » systématique →
      //    le parent était déconnecté À CHAQUE démarrage froid. Maintenant :
      //    revalidation de l'access token par un appel léger authentifié
      //    (/notifications/unread-count — tous portails). 401 → purge
      //    (token expiré, reconnexion) ; réseau absent → session conservée.
      final String? access = await _store.readAccessToken();
      if (access == null || access.isEmpty) return 'invalid';
      try {
        final Response<dynamic> res = await _dio.get<dynamic>(
          '/notifications/unread-count',
        );
        return res.statusCode == 200 ? 'valid' : 'invalid';
      } on DioException catch (e) {
        final int? status = e.response?.statusCode;
        if (status == 401 || status == 403) {
          await _store.clearSession();
          return 'invalid';
        }
        return 'offline-kept';
      } catch (_) {
        return 'offline-kept';
      }
    }
    try {
      final String? access = await _ensureRefreshed();
      return (access != null && access.isNotEmpty) ? 'valid' : 'invalid';
    } on DioException catch (e) {
      final int? status = e.response?.statusCode;
      if (status == 401 || status == 403) {
        // Refus explicite du serveur → purge définitive.
        await _store.clearSession();
        return 'invalid';
      }
      // Réseau absent, 5xx (déploiement en cours), 429… → session gardée.
      return 'offline-kept';
    } catch (_) {
      // Incident local (parse, storage…) : on ne purge PAS — le prochain
      // appel re-tentera le refresh.
      return 'offline-kept';
    }
  }
}
