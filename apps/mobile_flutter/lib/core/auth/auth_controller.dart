import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../api/api_exception.dart';
import '../constants/api_constants.dart';
import '../models/models.dart';
import '../storage/session_store.dart';

/// État d'authentification global de l'application.
enum AuthStatus { unknown, authenticated, unauthenticated }

enum LoginOutcome { success, twoFactorRequired, failure }

class AuthState {
  final AuthStatus status;
  final UserModel? user;
  final TenantModel? tenant;
  final String? portalType;
  final List<TenantModel> availableTenants;
  final String? twoFactorTempToken;
  final String? lastError;

  const AuthState({
    required this.status,
    this.user,
    this.tenant,
    this.portalType,
    this.availableTenants = const <TenantModel>[],
    this.twoFactorTempToken,
    this.lastError,
  });

  const AuthState.unknown() : this(status: AuthStatus.unknown);
  const AuthState.unauthenticated({String? error})
      : this(status: AuthStatus.unauthenticated, lastError: error);

  AuthState copyWith({
    AuthStatus? status,
    UserModel? user,
    TenantModel? tenant,
    String? portalType,
    List<TenantModel>? availableTenants,
    String? twoFactorTempToken,
    String? lastError,
    bool clearError = false,
  }) {
    return AuthState(
      status: status ?? this.status,
      user: user ?? this.user,
      tenant: tenant ?? this.tenant,
      portalType: portalType ?? this.portalType,
      availableTenants: availableTenants ?? this.availableTenants,
      twoFactorTempToken: twoFactorTempToken ?? this.twoFactorTempToken,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}

/// Contrôleur d'authentification — reprend exactement le flux de la
/// web-app : login `{email, password, tenant_id, portal_type}` + en-tête
/// natif, 2FA TOTP éventuel, promoteur multi-écoles via
/// `/auth/available-tenants` + `/auth/select-tenant`.
class AuthController extends StateNotifier<AuthState> {
  AuthController(this._api, this._store) : super(const AuthState.unknown()) {
    _api.onSessionExpired = () {
      if (mounted && state.status == AuthStatus.authenticated) {
        state = const AuthState.unauthenticated();
      }
    };
    resume();
  }

  final ApiClient _api;
  final SessionStore _store;

  // ─────────────────────────────────────────────────────────────────────────
  // Reprise de session à froid (équivalent du « session resume » natif web)
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> resume() async {
    // `valid` → refresh réussi ; `offline-kept` → réseau absent, session
    // locale CONSERVÉE (mode hors ligne : lecture cache + écritures en
    // outbox) ; `invalid` → session définitivement expirée.
    //
    // ⭐ FIX « spinner infini » : garde-fou anti-blocage — si le refresh
    //    dépasse 12 s (DNS black hole, réseau pathologique au-delà des
    //    timeouts Dio), on considère le mode hors ligne : la session locale
    //    est conservée si elle existe, sinon on part sur le portail public.
    //    Le splash ne peut PLUS rester bloqué indéfiniment.
    final String resumed = await _api.resumeSession().timeout(
      const Duration(seconds: 12),
      onTimeout: () => 'offline-kept',
    );
    if (resumed == 'invalid') {
      state = const AuthState.unauthenticated();
      return;
    }
    final UserModel? user = await _store.readUser();
    final TenantModel? tenant = await _store.readTenant();
    final String? portalType = await _store.readPortalType();
    if (user == null) {
      state = const AuthState.unauthenticated();
      return;
    }
    state = AuthState(
      status: AuthStatus.authenticated,
      user: user,
      tenant: tenant,
      portalType: portalType,
    );
    if (user.role.toUpperCase().startsWith('PROMOTEUR') ||
        user.role.toUpperCase().startsWith('PROMOTER')) {
      await loadAvailableTenants();
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Connexion
  // ─────────────────────────────────────────────────────────────────────────
  Future<LoginOutcome> login({
    required String identifier,
    required String password,
    required String tenantId,
    required String portalType,
  }) async {
    try {
      final Response<dynamic> res = await _api.dio.post<dynamic>(
        ApiConstants.login,
        data: <String, dynamic>{
          'email': identifier.trim(),
          'password': password,
          if (tenantId.isNotEmpty) 'tenant_id': tenantId,
          'portal_type': portalType,
        },
      );
      final Map<String, dynamic> data =
          res.data is Map<String, dynamic> ? res.data as Map<String, dynamic> : const {};

      if (data['requires2fa'] == true) {
        state = state.copyWith(
          twoFactorTempToken: data['twoFactorTempToken']?.toString(),
        );
        return LoginOutcome.twoFactorRequired;
      }
      await _applyLoginResponse(data, portalType: portalType);
      return LoginOutcome.success;
    } on ApiException catch (e) {
      state = state.copyWith(lastError: e.message, clearError: false);
      return LoginOutcome.failure;
    } catch (_) {
      state = state.copyWith(
        lastError: 'Une erreur est survenue. Veuillez réessayer.',
      );
      return LoginOutcome.failure;
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Vérification 2FA (TOTP 6 chiffres)
  // ─────────────────────────────────────────────────────────────────────────
  Future<LoginOutcome> verifyTwoFactor(String code) async {
    final String? tempToken = state.twoFactorTempToken;
    if (tempToken == null) return LoginOutcome.failure;
    try {
      final Response<dynamic> res = await _api.dio.post<dynamic>(
        ApiConstants.verify2fa,
        data: <String, dynamic>{'twoFactorTempToken': tempToken, 'code': code},
      );
      final Map<String, dynamic> data =
          res.data is Map<String, dynamic> ? res.data as Map<String, dynamic> : const {};
      final String portalType = state.portalType ?? 'SCHOOL';
      await _applyLoginResponse(data, portalType: portalType);
      state = state.copyWith(twoFactorTempToken: null);
      return LoginOutcome.success;
    } on ApiException catch (e) {
      state = state.copyWith(lastError: e.message);
      return LoginOutcome.failure;
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Multi-écoles (promoteur)
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> loadAvailableTenants() async {
    try {
      final Response<dynamic> res = await _api.dio.get<dynamic>(ApiConstants.availableTenants);
      final List<dynamic> list =
          res.data is List ? res.data as List<dynamic> : const <dynamic>[];
      final List<TenantModel> tenants = list
          .whereType<Map<String, dynamic>>()
          .map(TenantModel.fromJson)
          .where((TenantModel t) => t.id.isNotEmpty)
          .toList();
      state = state.copyWith(availableTenants: tenants);
    } catch (_) {
      // Silencieux : la liste peut être vide pour un non-promoteur.
      state = state.copyWith(availableTenants: const <TenantModel>[]);
    }
  }

  /// « Entrer dans l'établissement » — enrichit le JWT avec le tenant
  /// sélectionné (contextLocked) et renvoie l'année académique.
  Future<bool> selectTenant(String tenantId) async {
    try {
      final Response<dynamic> res = await _api.dio.post<dynamic>(
        ApiConstants.selectTenant,
        data: <String, dynamic>{'tenant_id': tenantId},
      );
      final Map<String, dynamic> data =
          res.data is Map<String, dynamic> ? res.data as Map<String, dynamic> : const {};

      final String? access = data['accessToken'] as String?;
      final String? refresh = data['refreshToken'] as String?;
      if (access != null && refresh != null) {
        await _store.saveTokens(accessToken: access, refreshToken: refresh);
      }
      if (data['serverSessionId'] != null) {
        await _store.saveServerSessionId(data['serverSessionId'].toString());
      }
      final TenantModel tenant = TenantModel.fromJson(
        (data['tenant'] as Map<String, dynamic>?) ?? <String, dynamic>{'id': tenantId},
      );
      await _store.saveTenant(tenant);
      if (data['user'] is Map<String, dynamic>) {
        final UserModel user = UserModel.fromJson(data['user'] as Map<String, dynamic>);
        await _store.saveUser(user);
        state = state.copyWith(user: user);
      }
      state = state.copyWith(tenant: tenant);
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(lastError: e.message);
      return false;
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Persistance de la réponse de login
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> _applyLoginResponse(
    Map<String, dynamic> data, {
    required String portalType,
  }) async {
    final String? access = data['accessToken'] as String?;
    final String? refresh = data['refreshToken'] as String?;
    if (access == null || refresh == null) {
      throw const ApiException(
        message: 'Réponse de connexion incomplète du serveur.',
      );
    }
    await _store.saveTokens(accessToken: access, refreshToken: refresh);
    if (data['serverSessionId'] != null) {
      await _store.saveServerSessionId(data['serverSessionId'].toString());
    }

    final UserModel user = UserModel.fromJson(
      (data['user'] as Map<String, dynamic>?) ?? const <String, dynamic>{},
    );
    final TenantModel tenant = data['tenant'] is Map<String, dynamic>
        ? TenantModel.fromJson(data['tenant'] as Map<String, dynamic>)
        : const TenantModel(id: '', name: '', slug: '');

    await _store.saveUser(user);
    if (tenant.id.isNotEmpty) await _store.saveTenant(tenant);
    await _store.savePortalType(portalType);

    state = AuthState(
      status: AuthStatus.authenticated,
      user: user,
      tenant: tenant.id.isNotEmpty ? tenant : null,
      portalType: portalType,
      availableTenants: state.availableTenants,
    );

    // Promoteur : compte tenu de l'écran de sélection multi-écoles,
    // on précharge la liste des établissements dès maintenant.
    final String role = user.role.toUpperCase();
    if (role.startsWith('PROMOTEUR') || role.startsWith('PROMOTER')) {
      await loadAvailableTenants();
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Déconnexion
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> logout() async {
    try {
      await _api.dio.post<dynamic>(ApiConstants.logout);
    } catch (_) {
      // Le serveur peut déjà avoir invalidé la session — on purge localement.
    }
    await _store.clearSession();
    state = const AuthState.unauthenticated();
  }
}

final Provider<ApiClient> apiClientProvider = Provider<ApiClient>((Ref ref) {
  final ApiClient client = ApiClient(ref.watch(sessionStoreProvider));
  ref.onDispose(client.dispose);
  return client;
});

final StateNotifierProvider<AuthController, AuthState> authControllerProvider =
    StateNotifierProvider<AuthController, AuthState>((Ref ref) {
  return AuthController(
    ref.watch(apiClientProvider),
    ref.watch(sessionStoreProvider),
  );
});

/// Branding de l'école sélectionnée (couleurs par tenant) — Provider global.
final StateProvider<TenantBranding?> tenantBrandingProvider =
    StateProvider<TenantBranding?>((Ref ref) => null);
