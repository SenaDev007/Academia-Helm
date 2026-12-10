import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/constants/api_constants.dart';
import '../../core/models/models.dart';

/// ============================================================================
/// PUBLIC SCHOOLS REPOSITORY — liste publique des écoles, API DIRECTE
/// D'ABORD (indépendance Vercel, consigne promoteur 2026-12-11).
/// ============================================================================
///
/// PROBLÈME RÉSOLU :
/// Le mobile interrogeait l'API NestJS DIRECTEMENT (api.academiahelm.com,
/// Railway) avec UNE seule tentative : sur un réseau mobile, un cold start
/// Railway/Neon ou un chemin réseau lent donnait un spinner quasi infini.
/// Le web, lui, est instantané car il passe par son BFF Next.js sur Vercel :
///   • route `/api/public/schools/list` servie par le CDN avec
///     Cache-Control: s-maxage=60, stale-while-revalidate=300 ;
///   • timeout 15 s par appel + 3 retries exponentiels côté React Query.
///
/// SOLUTION (indépendance Vercel, consigne promoteur 2026-12-11) :
///   1. API DIRECTE (api.academiahelm.com — Railway) : chemin PRIORITAIRE —
///      le mobile ne dépend JAMAIS de Vercel (testé live : ~0,5 s de réponse) ;
///   2. BFF web (academiahelm.com) : repli de RÉSILIENCE si l'API est en cold
///      start (le CDN Vercel peut encore servir sa copie cache s-maxage=60) —
///      un simple filet, PAS une dépendance : si Vercel est mort, la tentative
///      échoue silencieusement et l'API directe est re-testée ;
///   3. nouvelle tentative API directe : dernier essai avant l'écran d'erreur.
/// Chaque tentative est bornée (timeout 15 s) et l'ENSEMBLE respecte une
/// DATE LIMITE GLOBALE (45 s) : le spinner ne peut JAMAIS tourner à l'infini —
/// au pire l'écran affiche le panneau « Réessayer ».
///
/// CACHES (deux niveaux, même idée que le web) :
///   • mémoire 5 min (même staleTime que React Query côté web) → retour
///     immédiat sans réseau pendant les navigations école → portail → login ;
///   • SQLite response_cache via l'intercepteur ApiClient (GET mis en cache,
///     resservi automatiquement si le réseau tombe).
/// ============================================================================
class PublicSchoolsRepository {
  PublicSchoolsRepository(this._dio);

  final Dio _dio;

  static List<PublicSchool>? _memoryCache;
  static DateTime? _memoryCacheAt;

  /// Péréemption mémoire — identique au staleTime web (5 minutes).
  static const Duration _staleAfter = Duration(minutes: 5);

  /// Timeout PAR TENTATIVE (le web utilise 15 s sur son BFF — même valeur).
  static const Duration _attemptTimeout = Duration(seconds: 15);

  /// Timeout de CONNEXION TCP par tentative — indispensable : Dio n'hérite
  /// pas ce champ de send/receiveTimeout, une connexion pendante bloquait
  /// au-delà de la date limite globale (spinner « infini » observé).
  static const Duration _connectTimeout = Duration(seconds: 12);

  /// Date limite globale : au-delà, on abandonne et l'écran d'erreur prend
  /// le relais (jamais de spinner infini).
  static const Duration _hardDeadline = Duration(seconds: 45);

  /// Cache mémoire accessible en synchrone — permet d'afficher la liste
  /// instantanément pendant qu'un rafraîchissement tourne en arrière-plan.
  static List<PublicSchool>? get cacheNow => _memoryCache;

  /// Vrai si le cache mémoire est encore frais (5 min).
  static bool get hasFreshCache =>
      _memoryCache != null &&
      _memoryCache!.isNotEmpty &&
      _memoryCacheAt != null &&
      DateTime.now().difference(_memoryCacheAt!) < _staleAfter;

  /// ⭐ Préchauffage : lance le fetch SANS attendre, dès le splash. Pendant
  ///    les 7 s d'affichage du launcher, la liste est récupérée et mise en
  ///    cache → quand la page « Sélectionnez votre école » apparaît, elle
  ///    s'affiche INSTANTANÉMENT (parité avec le web).
  static Future<void> warmUp(Dio dio) async {
    try {
      await PublicSchoolsRepository(dio).fetch();
    } catch (_) {
      // Silencieux : l'école relancera un fetch visible (bouton Réessayer).
    }
  }

  /// Récupère la liste des écoles (API directe → BFF web → API directe, avec
  /// date limite globale). Lève [ApiException] avec un message français prêt à
  /// afficher si tout échoue.
  Future<List<PublicSchool>> fetch() async {
    // 1. Cache mémoire frais → retour immédiat (0 réseau), comme le cache
    //    React Query du web lors d'une navigation interne.
    if (hasFreshCache) return _memoryCache!;

    final DateTime deadline = DateTime.now().add(_hardDeadline);
    // Ordre des tentatives : API DIRECTE (Railway — source de vérité, le
    // mobile ne doit pas dépendre de Vercel) → BFF web en repli de résilience
    // (cache CDN utile si cold start Railway) → API directe à nouveau.
    final List<String> urls = <String>[
      ApiConstants.publicSchoolsListAbsolute,
      ApiConstants.webPublicSchoolsList,
      ApiConstants.publicSchoolsListAbsolute,
    ];

    Object? lastError;
    bool gotEmptyResponse = false;

    for (int i = 0; i < urls.length; i++) {
      if (DateTime.now().isAfter(deadline)) break;
      if (i > 0) {
        // Backoff court entre tentatives (miroir retryDelay web : 1 s / 2 s).
        await Future<void>.delayed(Duration(milliseconds: 800 * i));
        if (DateTime.now().isAfter(deadline)) break;
      }
      try {
        final Response<dynamic> res = await _dio.get<dynamic>(
          urls[i],
          options: Options(
            // ⭐ connectTimeout PAR TENTATIVE : Dio n'hérite PAS ce champ de
            //    send/receiveTimeout. Sans lui, une connexion TCP pendante
            //    (réseau mobile dégradé) bloque bien au-delà de la date
            //    limite globale → c'est LA cause réelle des « écoles qui ne
            //    chargent jamais » : chaque tentative mangait le budget.
            connectTimeout: _connectTimeout,
            sendTimeout: _attemptTimeout,
            receiveTimeout: _attemptTimeout,
          ),
        );
        final List<PublicSchool> schools =
            PublicSchool.listFromResponse(res.data);
        if (schools.isNotEmpty) {
          _memoryCache = schools;
          _memoryCacheAt = DateTime.now();
          return schools;
        }
        // 2xx mais liste vide : le BFF renvoie {error:'timeout'} avec une
        // liste vide quand le backend dépasse 15 s (miroir de la gestion
        // `data?.error === 'timeout'` côté web). On retente la source
        // suivante ; si TOUTES renvoient vide, on lève l'erreur « serveur
        // trop lent » (une base de production n'est JAMAIS vide — afficher
        // « Aucun établissement disponible » serait un mensonge à l'écran).
        gotEmptyResponse = true;
      } catch (err) {
        lastError = err;
      }
    }

    // 2. Dernier recours : cache mémoire même périmé (mode hors ligne —
    //    l'utilisateur voit toujours les écoles connues plutôt qu'une erreur).
    if (_memoryCache != null && _memoryCache!.isNotEmpty) {
      return _memoryCache!;
    }

    // Toutes les sources ont répondu 2xx avec une liste vide (= miroir d'un
    // timeout backend) → erreur explicite, l'écran affichera « Réessayer ».
    if (gotEmptyResponse) {
      throw const ApiException(
        message:
            'Le serveur met trop de temps à répondre (démarrage à froid). Cliquez sur Réessayer.',
        isNetworkError: true,
      );
    }

    throw _toFriendlyError(lastError);
  }

  /// Normalise l'erreur finale en message français clair (même ton que les
  /// messages du web : cause probable = démarrage à froid / réseau).
  ApiException _toFriendlyError(Object? err) {
    if (err is ApiException) return err;
    if (err is DioException) return ApiException.fromDio(err);
    return const ApiException(
      message:
          'Impossible de récupérer la liste des établissements. Vérifiez votre connexion puis cliquez sur Réessayer.',
      isNetworkError: true,
    );
  }
}

/// Provider Riverpod — réutilise le Dio de l'ApiClient (en-têtes natifs +
/// cache SQLite hors ligne gratuits).
final Provider<PublicSchoolsRepository> publicSchoolsRepositoryProvider =
    Provider<PublicSchoolsRepository>((Ref ref) {
  return PublicSchoolsRepository(ref.watch(apiClientProvider).dio);
});
