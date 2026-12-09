import 'package:dio/dio.dart';

import '../constants/api_constants.dart';
import '../storage/session_store.dart';

/// Client HTTP central — équivalent de l'intercepteur axios de la web-app :
///  • en-tête `Authorization: Bearer <accessToken>` sur chaque requête ;
///  • en-tête `X-AH-Native-App: 1` → refresh token valable 90 jours ;
///  • `X-Tenant-ID` informatif (la source de vérité reste le JWT) ;
///  • sur 401 : refresh en single-flight puis relance de la requête.
class ApiClient {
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
      onError: _onError,
    ));
  }

  final SessionStore _store;
  late final Dio _dio;
  Future<String?>? _refreshInFlight;

  /// Appelé quand la session est définitivement expirée (refresh impossible).
  void Function()? onSessionExpired;

  Dio get dio => _dio;

  void dispose() {
    _dio.close();
  }

  Future<void> _onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    final String? token = await _store.readAccessToken();
    if (token != null && token.isNotEmpty) {
      options.headers['Authorization'] = 'Bearer $token';
    }
    final String? tenantId = await _currentTenantId();
    if (tenantId != null && tenantId.isNotEmpty) {
      options.headers['X-Tenant-ID'] = tenantId;
    }
    handler.next(options);
  }

  Future<String?> _currentTenantId() => _store.readTenant().then((t) => t?.id);

  Future<void> _onError(DioException err, ErrorInterceptorHandler handler) async {
    final int? status = err.response?.statusCode;
    final String path = err.requestOptions.path;
    final bool isAuthCall =
        path.contains(ApiConstants.refresh) || path.contains(ApiConstants.login);

    if (status == 401 && !isAuthCall) {
      try {
        final String? newAccess = await _ensureRefreshed();
        if (newAccess != null && newAccess.isNotEmpty) {
          final RequestOptions opts = err.requestOptions;
          opts.headers['Authorization'] = 'Bearer $newAccess';
          final Response<dynamic> response = await _dio.fetch<dynamic>(opts);
          return handler.resolve(response);
        }
      } catch (_) {
        // Refresh impossible → session expirée.
        await _store.clearSession();
        onSessionExpired?.call();
      }
    }
    handler.next(err);
  }

  /// Refresh single-flight : plusieurs 401 simultanés ne déclenchent
  /// qu'un seul appel de rotation (le backend fait tourner le refresh
  /// token à chaque usage — cf. JwtAuthGuard).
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
  /// Retourne true si la session reste valide.
  Future<bool> resumeSession() async {
    final String? refresh = await _store.readRefreshToken();
    if (refresh == null || refresh.isEmpty) return false;
    try {
      final String? access = await _ensureRefreshed();
      return access != null && access.isNotEmpty;
    } catch (_) {
      await _store.clearSession();
      return false;
    }
  }
}
