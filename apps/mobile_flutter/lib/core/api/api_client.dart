import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';

import '../api/api_exception.dart';
import '../constants/api_constants.dart';
import '../offline/local_db.dart';
import '../offline/network_service.dart';
import '../offline/offline_url.dart';
import '../offline/outbox_service.dart';
import '../storage/session_store.dart';

/// Message affiché à l'utilisateur quand une écriture est mise en file hors
/// ligne (miroir web : réponse { success:true, offline:true } → l'action est
/// un SUCCÈS local, pas une erreur ; elle partira au retour du réseau).
const String kQueuedWriteMessage =
    'Action enregistrée hors ligne — elle sera synchronisée automatiquement '
    'dès le retour de la connexion.';

/// Client HTTP central — équivalent de l'intercepteur axios de la web-app :
///  • en-tête `Authorization: Bearer <accessToken>` sur chaque requête ;
///  • en-tête `X-AH-Native-App: 1` → refresh token valable 90 jours ;
///  • `X-Tenant-ID` informatif (la source de vérité reste le JWT) ;
///  • sur 401 : refresh en single-flight puis relance de la requête ;
///  • ⭐ OFFLINE-FIRST (miroir offline-fetch.ts + outbox.service.ts +
///    offline-business.service.ts web, V17/V18) :
///      – HORS LIGNE : court-circuit INSTANTANÉ (aucune attente de timeout) —
///        GET servi du cache local (response_cache, y compris PÉRIMÉ — le web
///        sert la copie périmée « mieux que rien ») puis, à défaut de copie
///        URL, du CASCADE des stores d'entités (data_cache posé par le
///        bootstrap/pull — miroir readLocalData web étapes 1+2+3) ; écriture
///        mise en file OUTBOX + copie locale _isDirty (write-through) → visible
///        immédiatement dans les listes, replay exact à la reconnexion ;
///      – EN LIGNE : chaque réponse GET est mise en cache (staleTime 5 min,
///        miroir QueryClient web) ; les écritures locales en attente (_isDirty)
///        fusionnent dans les réponses de liste (data / items / liste brute)
///        — V18 write-through — et les _deleted en sont retirées ;
///      – une mutation réussie (en ligne OU au replay) invalide le cache GET
///        de la FAMILLE d'URL (chemin amputé de ses segments UUID/action) ;
///      – une écriture hors ligne reçoit une QueuedOfflineException — message
///        positif « enregistrée hors ligne » — et NON une erreur réseau ;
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

  /// ⭐ ANTI-PERTE / GARDE-FOU CHANGEMENT D'ÉCOLE (retour promoteur
  /// 2026-12-13) : hook exécuté AVANT que l'identité de la session change
  /// (sélection d'une autre école — selectTenant — ou déconnexion). Injecté
  /// par l'OfflineController : il pousse en best-effort les écritures
  /// PENDING de l'école courante TANT QUE son JWT est encore porté par les
  /// requêtes. Après le changement d'identité, le replay de ces événements
  /// écrirait dans la mauvaise école (le serveur n'applique que le tenant
  /// du JWT) et la purge locale du changement les supprimerait.
  Future<void> Function()? beforeIdentityChange;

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

    // ⭐ COURT-CIRCUIT HORS LIGNE (miroir offlineFetch / offlineMutation web
    //    qui testent networkDetectionService.isConnected() AVANT tout appel) :
    //    quand le ping serveur sait le réseau coupé, ne pas brûler un timeout
    //    de 30 s par requête — servir le cache (GET) ou créer la requête
    //    offline (écriture) immédiatement.
    final String method = options.method.toUpperCase();
    final bool offlineNow =
        NetworkService.lastKnownStatus == NetworkStatus.offline;
    if (offlineNow && !_isAuthPath(options.path)) {
      if (method == 'GET' && options.responseType == ResponseType.json) {
        try {
          // Cache servi y compris PÉRIMÉ (miroir readResponseCache web :
          // « on la sert quand même hors ligne — mieux que rien »). Le merge
          // des écritures locales s'applique aussi (V18).
          final Map<String, dynamic>? cached =
              await _localDb.getResponse(_cacheKey(options), allowStale: true);
          if (cached != null) {
            final dynamic merged =
                await _mergePendingForUrl(options.uri, cached['body']);
            return handler.resolve(Response<dynamic>(
              requestOptions: options,
              data: merged,
              statusCode: (cached['status'] as int?) ?? 200,
            ));
          }
          // ⭐ CASCADE STORES ENTITÉS (fix 2026-12-15 « les données ne
          //    chargent pas hors ligne ») : aucune copie response_cache pour
          //    cette URL (jamais visitée en ligne sous CETTE forme de query)
          //    → servir les enregistrements bruts du data_cache posés par le
          //    bootstrap / le pull — miroir readLocalData web étape 3, déjà
          //    présent dans _onError mais ABSENT ici : hors ligne, une URL
          //    inconnue du cache URL tombait en erreur SÈCHE avant même la
          //    cascade. Le merge des écritures locales s'applique aussi.
          final List<Map<String, dynamic>>? cascade =
              await _entityCascade(options.uri);
          if (cascade != null && cascade.isNotEmpty) {
            final dynamic merged = await _mergePendingForUrl(options.uri, cascade);
            return handler.resolve(Response<dynamic>(
              requestOptions: options,
              data: merged,
              statusCode: 200,
            ));
          }
        } catch (_) {
          // Le cache ne doit JAMAIS bloquer le flux offline.
        }
        // ⭐ FIX 2026-12-20 — « périmètre de signature indisponible (réseau) »
        //    persistant (directeur + promoteur) : sur un réseau où le PING
        //    échoue alors que la radio fonctionne (wifi capricieux, HEAD
        //    bloqué, DNS lent…), l'ancien code rejetait INSTANTANÉMENT tout
        //    GET sans copie locale (ni response_cache ni cascade d'entités)
        //    avec connectionError 'offline'. Les écrans adossés au sync
        //    (listes RH, élèves…) continuaient de s'afficher via la cascade
        //    d'entités — l'app PARAISSAIT en ligne — mais les lectures sans
        //    entité (ex. GET /hr/director-signature) échouaient à coup sûr,
        //    à chaque ouverture, sans jamais tenter le réseau. Parité web
        //    (offlineFetch teste navigator.onLine = la RADIO) : quand la
        //    radio est active, on TENTE le réseau — le pire cas est le
        //    timeout de 30 s, le cas nominal est que la requête réussit.
        //    Radio coupée (mode avion, sans SIM) → rejet instantané conservé.
        if (!NetworkService.radioOn) {
          return handler.reject(DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
            error: 'offline',
          ));
        }
        handler.next(options);
        return;
      }
      final bool isMutationNow = method == 'POST' ||
          method == 'PUT' ||
          method == 'PATCH' ||
          method == 'DELETE';
      if (isMutationNow &&
          options.extra['noOutbox'] != true &&
          !(options.data is FormData)) {
        // Écriture hors ligne → _onError la met en file (même chemin qu'une
        // panne réseau réelle) — rejet immédiat, zéro attente.
        return handler.reject(DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
          error: 'offline',
        ));
      }
    }

    // ⭐ CACHE-FIRST GET (miroir staleTime 5 min du web) — re-navigation
    //    sur une ressource fraîche = rendu INSTANTANÉ, plus d'attente
    //    réseau visible quand on revient sur un onglet déjà visité.
    //    ⭐ extra['noCache'] = true → contournement PER-REQUÊTE (polling de
    //       statut de paiement FedaPay : une réponse « pending » mise en
    //       cache serait resservie pendant 5 min et bloquerait le suivi).
    //    ⭐ extra['ahRevalidate'] = true → requête de RÉVALIDATION en
    //       arrière-plan (voir _revalidateInBackground) : elle doit TOUJOURS
    //       aller au réseau, jamais être resservie du cache.
    if (!ApiClient.bypassCache &&
        options.extra['noCache'] != true &&
        options.extra['ahRevalidate'] != true &&
        method == 'GET' &&
        !_isAuthPath(options.path) &&
        options.responseType == ResponseType.json) {
      try {
        final Map<String, dynamic>? cached =
            await _localDb.getResponse(_cacheKey(options));
        if (cached != null) {
          final dynamic merged =
              await _mergePendingForUrl(options.uri, cached['body']);
          // ⭐ STALE-WHILE-REVALIDATE pendant l'INDÉTERMINATION réseau (fix
          //    2026-12-15 « les données ne chargent pas hors ligne ») : au
          //    démarrage à froid ou sur un wifi sans internet réel, le statut
          //    reste « checking » pendant que le ping décide (jusqu'à ~8 s).
          //    Avant, une copie PÉRIMÉE laissait la requête partir sur le
          //    réseau → jusqu'à 30 s de squelette PAR écran, l'utilisateur
          //    voyait « rien ne charge ». Désormais la copie locale s'affiche
          //    INSTANTANÉMENT et une révalidation silencieuse rafraîchit le
          //    cache pour l'écran suivant (miroir SW stale-while-revalidate
          //    web v5.0.0). Statut ONLINE inchangé : le réseau prime pour la
          //    fraîcheur (la cascade de _onError sert le cache en cas de
          //    panne réelle).
          if (cached['stale'] == true &&
              NetworkService.lastKnownStatus == NetworkStatus.checking) {
            _revalidateInBackground(options);
          }
          return handler.resolve(Response<dynamic>(
            requestOptions: options,
            data: merged,
            statusCode: (cached['status'] as int?) ?? 200,
          ));
        }
      } catch (_) {
        // Le cache ne doit JAMAIS bloquer la requête réseau.
      }
    }

    handler.next(options);
  }

  /// ⭐ RÉVALIDATION SILENCIEUSE (stale-while-revalidate) : rejoue la requête
  ///    en arrière-plan pour rafraîchir response_cache pendant que l'écran
  ///    affiche déjà sa copie locale. Ne JAMAIS faire échouer l'appelant :
  ///    tout est best-effort, l'échec réseau est ignoré (le cache reste
  ///    servi). Le garde `ahRevalidate` dans _onRequest garantit que la
  ///    requête de révalidation part au réseau et ne re-boucle pas sur le
  ///    cache.
  void _revalidateInBackground(RequestOptions original) {
    final RequestOptions opts = RequestOptions(
      path: original.path,
      method: original.method,
      baseUrl: original.baseUrl,
      queryParameters: Map<String, dynamic>.from(original.queryParameters),
      data: original.data,
      headers: Map<String, dynamic>.from(original.headers),
      extra: <String, dynamic>{
        ...original.extra,
        'ahRevalidate': true,
      },
      responseType: original.responseType,
      validateStatus: original.validateStatus,
    );
    Future<void>.microtask(() async {
      try {
        // Passe par les intercepteurs : _onResponse mettra le cache à jour.
        await _dio.fetch<dynamic>(opts);
      } catch (_) {
        // Réseau toujours absent → la copie locale reste la vérité d'affichage.
      }
    });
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
        // La ressource vient de changer → cache GET de la FAMILLE périmé
        // (miroir invalidateResponseCacheFamily web V18 : chemin amputé des
        // segments UUID/verbes d'action — la LISTE de la ressource est aussi
        // invalidée, sinon elle resservait l'ancienne copie ≤ 5 min).
        await _localDb
            .invalidateResponseFamily(responseFamilyPath(_cacheKey(opts)));
      } else if (method == 'GET' &&
          opts.extra['noCache'] != true &&
          !_isAuthPath(opts.path) &&
          opts.responseType == ResponseType.json &&
          response.statusCode == 200 &&
          _isCacheableData(response.data)) {
        // ⭐ TTL 5 min (staleTime web) — au-delà, getResponse() renvoie
        //    null → la requête repart sur le réseau (fraîcheur garantie).
        await _localDb.putResponse(_cacheKey(opts), 200, response.data,
            ttlSeconds: ApiClient.kGetCacheTtlSeconds);
      }
      // ⭐ V18 WRITE-THROUGH — les écritures locales en attente (_isDirty)
      //    fusionnent dans la réponse de liste AVANT qu'elle atteigne
      //    l'écran (la mutation hors ligne n'est pas encore sur le serveur,
      //    mais l'utilisateur doit la voir dans la liste).
      if (method == 'GET' &&
          !_isAuthPath(opts.path) &&
          opts.responseType == ResponseType.json) {
        response.data = await _mergePendingForUrl(opts.uri, response.data);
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
      // ⭐ précis : uniquement les endpoints DE SYNC (/sync/pull, /sync/push…)
      //    — `contains('/sync')` capturait aussi des routes métier contenant
      //    « sync » (ex. /settings/whatsapp/sync-templates) qui n'étaient
      //    JAMAIS mises en cache → indisponibles hors ligne.
      path.startsWith('/sync') ||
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
      // a. Lecture : cascade locale (miroir offline-fetch web V17 —
      //    spec §2.3 : 1. response_cache URL exacte Y COMPRIS PÉRIMÉE →
      //    2. stores entités du data_cache → 3. rien : erreur d'origine).
      if (method == 'GET' && !_isAuthPath(opts.path)) {
        try {
          final Map<String, dynamic>? cached =
              await _localDb.getResponse(_cacheKey(opts), allowStale: true);
          if (cached != null) {
            final dynamic merged =
                await _mergePendingForUrl(opts.uri, cached['body']);
            return handler.resolve(Response<dynamic>(
              requestOptions: opts,
              data: merged,
              statusCode: 200,
            ));
          }
          // Cascade stores entités : le pull (bootstrap / sync) a posé les
          // enregistrements bruts dans data_cache — servis si aucune copie
          // response_cache n'existe (URL jamais visitée en ligne).
          final List<Map<String, dynamic>>? cascade = await _entityCascade(opts.uri);
          if (cascade != null && cascade.isNotEmpty) {
            return handler.resolve(Response<dynamic>(
              requestOptions: opts,
              data: cascade,
              statusCode: 200,
            ));
          }
        } catch (_) {/* pas de copie locale → erreur réseau classique */}
      }

      // b. Écriture : mise en file OUTBOX (replay HTTP exact à la
      //    reconnexion) — sauf auth/sync/uploads multipart ET requêtes
      //    marquées `extra: {'noOutbox': true}` (ex. parse/fill EduMaster :
      //    payloads volumineux + corrections de base → un replay différée
      //    n'aurait aucun sens et risquerait de doubler les corrections).
      //    ⭐ PARITÉ WEB : l'écran reçoit une QueuedOfflineException —
      //    message POSITIF « enregistrée hors ligne » (le web renvoie
      //    {success:true, offline:true}) — l'action est un succès local,
      //    pas une erreur.
      bool queued = false;
      if (isMutation &&
          opts.extra['noOutbox'] != true &&
          !_isAuthPath(opts.path) &&
          !(opts.data is FormData)) {
        try {
          queued = await _queueMutation(opts);
        } catch (_) {
          // La file ne doit jamais masquer l'erreur réseau d'origine.
        }
      }
      if (queued) {
        return handler.next(DioException(
          requestOptions: opts,
          type: err.type,
          error: QueuedOfflineException(kQueuedWriteMessage),
        ));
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
  /// outbox.service.ts + offline-business.service.ts web) :
  ///  1. WRITE-THROUGH : copie locale de l'entité dans data_cache avec
  ///     _isDirty=true → la création/modification/suppression hors ligne est
  ///     VISIBLE immédiatement dans les listes (mergePendingEntities V18) ;
  ///  2. événement OUTBOX avec metadata.request (url COMPLÈTE avec query,
  ///     body JSON) pour un replay HTTP EXACT + metadata.writeThrough pour la
  ///     réconciliation locale après confirmation serveur.
  /// Retourne true si un événement a été créé (déclenche le message
  /// QueuedOfflineException côté écran).
  Future<bool> _queueMutation(RequestOptions opts) async {
    final String method = opts.method.toUpperCase();
    final Uri uri = opts.uri;
    // ⭐ URL RELATIVE COMPLÈTE (chemin + query) — le replay Dio la résout
    //    contre baseUrl : requête identique à l'originale (filtres,
    //    pagination préservés — miroir web metadata.request.url).
    final String url =
        uri.query.isEmpty ? opts.path : '${opts.path}?${uri.query}';
    final String bodyJson = _encodeBody(opts.data);

    // Dédoublonnage : une écriture identique déjà en file n'est pas dupliquée
    // (l'utilisateur qui réessaie hors ligne ne crée pas deux enregistrements).
    final String? existingId =
        await _outbox.findIdenticalPending(url: url, method: method, payloadJson: bodyJson);
    if (existingId != null) {
      onMutationQueued?.call();
      return false;
    }

    final String? tenantId = await _currentTenantId();
    final String operation = method == 'POST'
        ? 'CREATE'
        : method == 'DELETE'
            ? 'DELETE'
            : 'UPDATE';

    // ── WRITE-THROUGH local (miroir createEntityOffline / updateEntityOffline
    //    / deleteEntityOffline web) — uniquement sur un store d'entité connu.
    String? writeThroughStore;
    String? localId;
    final String family = responseFamilyPath(_cacheKey(opts));
    final String? store = storeForFamilyPath(family);
    // ⭐ 2026-12-16 — les endpoints /bulk portent un corps de LOT
    //    ({classIds:…}, [notes…]) et non une entité unique : avec « bulk »
    //    devenu un verbe d'action (invalidation de famille), il FAUT sauter
    //    le write-through pour ces URLs sinon le corps du lot serait écrit
    //    comme une entité `evaluation` polluée dans le store local. Le web
    //    n'upsert jamais d'entité depuis un bulk non plus.
    final bool isBulkEndpoint = opts.path.toLowerCase().endsWith('/bulk');
    if (store != null && tenantId != null && tenantId.isNotEmpty && !isBulkEndpoint) {
      try {
        final String? pathRecordId = recordIdFromPath(opts.path);
        if (operation == 'DELETE') {
          // Suppression locale d'abord : masquée des listes servies.
          if (pathRecordId != null) {
            await _localDb.markRecordDeleted(store, pathRecordId);
            writeThroughStore = store;
            localId = pathRecordId;
          }
        } else {
          final dynamic decoded = bodyJson.isEmpty ? null : jsonDecode(bodyJson);
          if (decoded is Map<String, dynamic>) {
            final Map<String, dynamic> entity = Map<String, dynamic>.from(decoded);
            if (operation == 'CREATE') {
              // ID local généré si le serveur affecte les ids (miroir web
              // generateUUID) — remplacé par la vérité serveur au pull.
              localId = entity['id']?.toString() ?? _generateLocalId();
              if (entity['id'] == null) entity['id'] = localId;
            } else {
              localId = pathRecordId;
            }
            if (localId != null && localId.isNotEmpty) {
              // Miroir V18 web (updateEntityOffline : « base = entity ??
              // {id, ...updates} ») — un PUT/PATCH ne porte que les champs
              // modifiés : fusion avec la copie locale existante pour que la
              // liste affiche l'entité COMPLÈTE (champs non modifiés inclus).
              Map<String, dynamic> payload = entity;
              if (operation != 'CREATE') {
                final Map<String, dynamic>? existing =
                    await _localDb.getRecord(store, localId);
                if (existing != null) {
                  payload = <String, dynamic>{
                    for (final MapEntry<String, dynamic> e in existing.entries)
                      if (!e.key.startsWith('_')) e.key: e.value,
                    ...entity,
                  };
                }
              }
              // Miroir V18 web : si l'entité n'est pas encore dans le store
              // (liste jamais cachée), on CRÉE l'enregistrement local à partir
              // du corps — l'écriture n'est jamais perdue.
              await _localDb.putDirtyRecord(store, tenantId, localId, payload);
              writeThroughStore = store;
            }
          }
        }
      } catch (_) {
        // Write-through non bloquant : la file outbox reste la vérité.
        writeThroughStore = null;
        localId = null;
      }
    }

    await _outbox.createEvent(
      tenantId: tenantId ?? '',
      operation: operation,
      entityType: SyncEntityType.generic,
      entityId: localId ?? recordIdFromPath(opts.path) ?? 'batch',
      payload: <String, dynamic>{'body': bodyJson},
      metadata: <String, dynamic>{
        'request': <String, dynamic>{
          'url': url,
          'method': method,
          'body': bodyJson,
        },
        if (writeThroughStore != null && localId != null)
          'writeThrough': <String, dynamic>{
            'store': writeThroughStore,
            'localId': localId,
            'operation': operation,
          },
      },
    );
    onMutationQueued?.call();
    return true;
  }

  /// ID local UUID v4 (miroir generateUUID web) pour les créations hors ligne
  /// dont le serveur affecte l'id final.
  String _generateLocalId() {
    final Random rnd = Random.secure();
    const String hex = '0123456789abcdef';
    final List<String> c = <String>[
      for (int i = 0; i < 32; i++) hex[rnd.nextInt(16)],
    ];
    return '${c.sublist(0, 8).join()}-'
        '${c.sublist(8, 12).join()}-'
        '4${c.sublist(13, 16).join()}-'
        '8${c.sublist(17, 20).join()}-'
        '${c.sublist(20, 32).join()}';
  }

  // ─────────────────────────────────────────────────────────────────────────
  // V18 WRITE-THROUGH — fusion des entités locales en attente (miroir
  // mergePendingEntities web) : les _isDirty du store correspondant à la
  // famille d'URL remplacent / complètent la liste servie ; les _deleted en
  // sont retirées. Recalage approximatif de `total` pour les réponses paginées.
  // ─────────────────────────────────────────────────────────────────────────
  Future<dynamic> _mergePendingForUrl(Uri uri, dynamic data) async {
    try {
      if (data == null) return data;
      final String family = responseFamilyPath(uri.toString());
      final String? store = storeForFamilyPath(family);
      if (store == null) return data;
      final String? tenantId = await _currentTenantId();
      if (tenantId == null || tenantId.isEmpty) return data;

      final List<Map<String, dynamic>> entities =
          await _localDb.queryRecordsForTenant(store, tenantId, includeDeleted: true);
      if (entities.isEmpty) return data;

      // Localiser le tableau cible (réponse liste directe OU paginée).
      List<dynamic> arr;
      String? containerKey;
      if (data is List<dynamic>) {
        arr = data;
      } else if (data is Map<String, dynamic> && data['data'] is List<dynamic>) {
        arr = data['data'] as List<dynamic>;
        containerKey = 'data';
      } else if (data is Map<String, dynamic> && data['items'] is List<dynamic>) {
        arr = data['items'] as List<dynamic>;
        containerKey = 'items';
      } else {
        return data; // détail / stats / réponse non-liste : rien à fusionner
      }

      final Set<String> deletedIds = <String>{
        for (final Map<String, dynamic> e in entities)
          if (e['_deleted'] == true && e['id'] != null) e['id'].toString(),
      };
      final List<Map<String, dynamic>> dirty = <Map<String, dynamic>>[
        for (final Map<String, dynamic> e in entities)
          if (e['_isDirty'] == true && e['_deleted'] != true && e['id'] != null) e,
      ];
      if (deletedIds.isEmpty && dirty.isEmpty) return data;

      final List<dynamic> merged = List<dynamic>.from(arr)
        ..removeWhere((dynamic item) =>
            item is Map && item['id'] != null && deletedIds.contains(item['id'].toString()));
      for (final Map<String, dynamic> dirtyEntity in dirty) {
        // Copie publique (sans les champs internes _) — miroir web.
        final Map<String, dynamic> publicCopy = <String, dynamic>{
          for (final MapEntry<String, dynamic> e in dirtyEntity.entries)
            if (!e.key.startsWith('_')) e.key: e.value,
        };
        final String id = dirtyEntity['id'].toString();
        final int idx = merged.indexWhere((dynamic item) =>
            item is Map && item['id'] != null && item['id'].toString() == id);
        if (idx >= 0) {
          merged[idx] = publicCopy; // modification → version locale prioritaire
        } else {
          merged.add(publicCopy); // création → visible immédiatement
        }
      }

      if (containerKey != null) {
        final Map<String, dynamic> out = Map<String, dynamic>.from(data);
        out[containerKey] = merged;
        if (out['total'] is num) {
          out['total'] = (out['total'] as num).toInt() + merged.length - arr.length;
        }
        return out;
      }
      return merged;
    } catch (_) {
      return data; // fusion jamais bloquante
    }
  }

  /// Cascade stores entités (miroir readLocalData web, étape 3) : aucune
  /// copie response_cache pour cette URL → sert les enregistrements bruts du
  /// data_cache posés par le bootstrap / le pull. Null si la famille ne
  /// correspond à aucun store connu (→ erreur d'origine propagée).
  Future<List<Map<String, dynamic>>?> _entityCascade(Uri uri) async {
    try {
      final String family = responseFamilyPath(uri.toString());
      final String? store = storeForFamilyPath(family);
      if (store == null) return null;
      final String? tenantId = await _currentTenantId();
      if (tenantId == null || tenantId.isEmpty) return null;
      final List<Map<String, dynamic>> records =
          await _localDb.queryRecordsForTenant(store, tenantId);
      return records;
    } catch (_) {
      return null;
    }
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
