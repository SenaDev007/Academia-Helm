import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../api/api_exception.dart';
import '../constants/api_constants.dart';
import '../models/models.dart';
import '../storage/session_store.dart';
import 'academic_year_controller.dart';
import 'user_scope.dart'
    show
        SchoolIdentityNotifier,
        UserScopeNotifier,
        schoolIdentityProvider,
        userScopeProvider;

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

  // ── Flow « Continuer avec Google » (portail École — même workflow que le
  //    web : consentement Google dans le navigateur + code OTP par email).
  //    Ces champs transitent par le deep link academiahelm://google-callback
  //    posé par le callback web après consentement + envoi de l'OTP.
  final String? googlePendingToken;
  final String? googlePendingEmail;
  final String? googlePendingCv;
  final String? googlePendingError;

  const AuthState({
    required this.status,
    this.user,
    this.tenant,
    this.portalType,
    this.availableTenants = const <TenantModel>[],
    this.twoFactorTempToken,
    this.lastError,
    this.googlePendingToken,
    this.googlePendingEmail,
    this.googlePendingCv,
    this.googlePendingError,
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
    String? googlePendingToken,
    String? googlePendingEmail,
    String? googlePendingCv,
    String? googlePendingError,
    bool clearGooglePending = false,
  }) {
    return AuthState(
      status: status ?? this.status,
      user: user ?? this.user,
      tenant: tenant ?? this.tenant,
      portalType: portalType ?? this.portalType,
      availableTenants: availableTenants ?? this.availableTenants,
      twoFactorTempToken: twoFactorTempToken ?? this.twoFactorTempToken,
      lastError: clearError ? null : (lastError ?? this.lastError),
      googlePendingToken:
          clearGooglePending ? null : (googlePendingToken ?? this.googlePendingToken),
      googlePendingEmail:
          clearGooglePending ? null : (googlePendingEmail ?? this.googlePendingEmail),
      googlePendingCv:
          clearGooglePending ? null : (googlePendingCv ?? this.googlePendingCv),
      googlePendingError:
          clearGooglePending ? null : (googlePendingError ?? this.googlePendingError),
    );
  }
}

/// Contrôleur d'authentification — reprend exactement le flux de la
/// web-app : login `{email, password, tenant_id, portal_type}` + en-tête
/// natif, 2FA TOTP éventuel, promoteur multi-écoles via
/// `/auth/available-tenants` + `/auth/select-tenant`.
class AuthController extends StateNotifier<AuthState> {
  AuthController(this._api, this._store, this._year,
      {UserScopeNotifier? scopeNotifier, SchoolIdentityNotifier? identityNotifier})
      : _scopeNotifier = scopeNotifier,
        _identityNotifier = identityNotifier,
        super(const AuthState.unknown()) {
    _api.onSessionExpired = () {
      // ⭐ Purge du contexte « année scolaire » (header global) — jamais de
      //    fuite de contexte d'une session à l'autre.
      ApiClient.academicYearHeaderId = null;
      ApiClient.schoolLevelHeaderId = null;
      // ⭐ 2026-12-13 — purge du périmètre et de l'identité résolue par
      //    niveau (jamais de fuite d'une session à l'autre).
      _scopeNotifier?.clear();
      _identityNotifier?.clear();
      if (mounted && state.status == AuthStatus.authenticated) {
        state = const AuthState.unauthenticated();
      }
    };
    resume();
  }

  final ApiClient _api;
  final SessionStore _store;
  // ⭐ CONTEXTE GLOBAL « ANNÉE SCOLAIRE » (miroir AcademicYearContext web) —
  //    résolu dès l'établissement de la session, purgé à la déconnexion et
  //    ré-amorcé à chaque changement d'établissement.
  final AcademicYearController _year;
  // ⭐ 2026-12-13 — purge du périmètre (Rôles × Pistes × Niveaux) et de
  //    l'identité résolue par niveau au logout / 401 — aucune fuite d'une
  //    session à l'autre.
  final UserScopeNotifier? _scopeNotifier;
  final SchoolIdentityNotifier? _identityNotifier;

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
    // ⭐ Année scolaire — résolution immédiate (persistée → instantanée ;
    //    sinon l'appel réseau part en arrière-plan, les écrans attendent
    //    `ensureResolved()` avant de charger leurs données).
    _year.resolve();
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
    // ⭐ déc. 2026 (fix audit parité) — PORTAIL PARENT : le backend ne
    //    résout PAS les parents par téléphone via /auth/login (lookup email/
    //    matricule staff seulement) → « Identifiant introuvable » pour la
    //    majorité des parents (provisionnés par téléphone). Miroir EXACT du
    //    web (LoginPage.handleParentLogin) : POST /portal/auth/parent avec
    //    identifierType PHONE|EMAIL + mot de passe (PARENT_OTP_ENABLED off
    //    par défaut — mot de passe reçu à la création du compte).
    if (portalType.toUpperCase() == 'PARENT') {
      return _loginParentPortal(
        identifier: identifier,
        password: password,
        tenantId: tenantId,
      );
    }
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
          // ⭐ L'écran 2FA affiche lastError — on nettoie une éventuelle
          //    erreur d'une tentative de login précédente pour ne pas
          //    l'afficher au-dessus du formulaire de code.
          clearError: true,
        );
        return LoginOutcome.twoFactorRequired;
      }
      await _applyLoginResponse(data, portalType: portalType);
      return LoginOutcome.success;
    } on ApiException catch (e) {
      state = state.copyWith(lastError: e.message, clearError: false);
      return LoginOutcome.failure;
    } on DioException catch (e) {
      // ⭐ FIX « Une erreur est survenue. Veuillez réessayer. » malgré un
      //    identifiant correct (2026-12-11) : l'intercepteur Dio laisse
      //    passer la DioException BRUTE (handler.next(err)) — elle échappait
      //    au `on ApiException` et tombait dans le catch générique qui
      //    masquait la vraie cause (401 identifiants, 403 portail/tenant,
      //    réseau…). Conversion en ApiException → le message PRÉCIS du
      //    serveur s'affiche, exactement comme sur la version web.
      final ApiException api = ApiException.fromDio(e);
      state = state.copyWith(lastError: api.message, clearError: false);
      return LoginOutcome.failure;
    } catch (_) {
      state = state.copyWith(
        lastError: 'Une erreur est survenue. Veuillez réessayer.',
      );
      return LoginOutcome.failure;
    }
  }

  /// ⭐ déc. 2026 — Connexion PARENT via /portal/auth/parent (même flux que
  ///   le web LoginPage.handleParentLogin) : téléphone OU email + mot de
  ///   passe. Réponse backend brute : `{ user, guardian, token, sessionId,
  ///   portalType }` (token portal 24 h, SANS refresh token). Si
  ///   `requiresOtp` (PARENT_OTP_ENABLED côté école) : message clair — le
  ///   flux OTP à 2 étapes reste web-only.
  Future<LoginOutcome> _loginParentPortal({
    required String identifier,
    required String password,
    required String tenantId,
  }) async {
    try {
      if (password.trim().isEmpty) {
        state = state.copyWith(
          lastError:
              'Mot de passe requis — utilisez celui reçu lors de la création de votre compte.',
          clearError: false,
        );
        return LoginOutcome.failure;
      }
      final String id = identifier.trim();
      final bool isEmail = id.contains('@');
      final Response<dynamic> res = await _api.dio.post<dynamic>(
        '/portal/auth/parent',
        data: <String, dynamic>{
          'tenantId': tenantId,
          'identifierType': isEmail ? 'EMAIL' : 'PHONE',
          'portal_type': 'PARENT',
          'password': password,
          if (isEmail) 'email': id else 'phone': id,
        },
      );
      final Map<String, dynamic> data =
          res.data is Map<String, dynamic> ? res.data as Map<String, dynamic> : const {};
      if (data['requiresOtp'] == true) {
        state = state.copyWith(
          lastError:
              'Un code de vérification (OTP) supplémentaire est exigé pour cet établissement — connectez-vous une première fois depuis la version web.',
          clearError: false,
        );
        return LoginOutcome.failure;
      }
      final String? token = data['token']?.toString();
      if (token == null || token.isEmpty) {
        throw const ApiException(
          message: 'Réponse de connexion parent incomplète du serveur.',
        );
      }
      // Adapter à la forme attendue par _applyLoginResponse — portail parent :
      // access token 24 h SANS refresh (la reprise à froid revalide l'access).
      await _applyLoginResponse(
        <String, dynamic>{
          'accessToken': token,
          'user': data['user'] is Map<String, dynamic>
              ? data['user'] as Map<String, dynamic>
              : const <String, dynamic>{},
          'serverSessionId': data['sessionId']?.toString(),
        },
        portalType: 'PARENT',
        allowMissingRefresh: true,
      );
      return LoginOutcome.success;
    } on ApiException catch (e) {
      state = state.copyWith(lastError: e.message, clearError: false);
      return LoginOutcome.failure;
    } on DioException catch (e) {
      final ApiException api = ApiException.fromDio(e);
      state = state.copyWith(lastError: api.message, clearError: false);
      return LoginOutcome.failure;
    } catch (_) {
      state = state.copyWith(
        lastError: 'Une erreur est survenue. Veuillez réessayer.',
        clearError: false,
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
    } on DioException catch (e) {
      // Même fix que login() : la DioException brute masquait la cause réelle.
      final ApiException api = ApiException.fromDio(e);
      state = state.copyWith(lastError: api.message);
      return LoginOutcome.failure;
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // ─── Connexion Google (portail ÉCOLE — exactement le workflow web) ────
  //   1. startGoogleLogin → POST /api/school-auth/google/init (web BFF,
  //      state signé pour le flow mobile) → ouverture du navigateur système
  //      sur l'URL Google OAuth ;
  //   2. l'utilisateur consent ; le callback web envoie le code OTP par
  //      email puis redirige (302) vers academiahelm://google-callback
  //      (deep link intercepté par MainActivity → DeepLinkService) ;
  //   3. handleGoogleDeepLink parse l'URL et alimente l'état (token + email
  //      + pending session complète) → écran de saisie OTP ;
  //   4. verifyGoogleOtp → POST /api/school-auth/verify-otp (pending session
  //      dans le BODY — pas de cookie navigateur côté app) → le BFF appelle
  //      /auth/google-login (NestJS) → session SCHOOL complète.

  /// Étape 1 : initialise le flow Google et renvoie l'URL OAuth à ouvrir
  /// dans le navigateur système (null + lastError en cas d'échec).
  Future<String?> startGoogleLogin({
    required String tenantSlug,
    required String schoolName,
  }) async {
    state = state.copyWith(clearError: true, clearGooglePending: true);
    try {
      final Response<dynamic> res = await _api.dio.post<dynamic>(
        '${ApiConstants.webAppBase}${ApiConstants.webApiPrefix}'
        '/school-auth/google/init',
        data: <String, dynamic>{
          'tenantSlug': tenantSlug,
          'schoolName': schoolName,
          'platform': 'mobile',
        },
      );
      final Map<String, dynamic> data =
          res.data is Map<String, dynamic> ? res.data as Map<String, dynamic> : const {};
      final String? authUrl = data['authUrl']?.toString();
      if (authUrl == null || authUrl.isEmpty) {
        state = state.copyWith(
          lastError:
              "Impossible d'initialiser la connexion Google. Veuillez réessayer.",
        );
        return null;
      }
      return authUrl;
    } on ApiException catch (e) {
      state = state.copyWith(lastError: e.message);
      return null;
    } catch (_) {
      state = state.copyWith(
        lastError:
            'Connexion Google indisponible. Vérifiez votre réseau et réessayez.',
      );
      return null;
    }
  }

  /// Étape 3 : traite le deep link `academiahelm://google-callback?...`
  /// renvoyé par le callback web après consentement + envoi de l'OTP.
  /// Renvoie true si l'écran OTP Google doit être affiché (otp_pending=1
  /// ou google_error à montrer).
  bool handleGoogleDeepLink(String url) {
    final Uri? uri = Uri.tryParse(url);
    if (uri == null || uri.host != 'google-callback') return false;

    final String? token = uri.queryParameters['token'];
    final String? email = uri.queryParameters['email'];
    final String? cv = uri.queryParameters['cv'];
    final String? error = uri.queryParameters['google_error'];

    if (error != null && error.isNotEmpty) {
      state = state.copyWith(googlePendingError: error);
      return true;
    }
    if (uri.queryParameters['otp_pending'] == '1' &&
        token != null &&
        token.isNotEmpty &&
        email != null &&
        email.isNotEmpty) {
      state = state.copyWith(
        googlePendingToken: token,
        googlePendingEmail: email,
        googlePendingCv: cv,
        googlePendingError: null,
        clearError: true,
      );
      return true;
    }
    return false;
  }

  /// Étape 4 : vérifie le code OTP Google et ouvre la session SCHOOL.
  Future<LoginOutcome> verifyGoogleOtp(String code) async {
    final String? pendingToken = state.googlePendingToken;
    final String? cv = state.googlePendingCv;
    if (pendingToken == null || pendingToken.isEmpty) {
      return LoginOutcome.failure;
    }
    try {
      final Response<dynamic> res = await _api.dio.post<dynamic>(
        '${ApiConstants.webAppBase}${ApiConstants.webApiPrefix}'
        '/school-auth/verify-otp',
        data: <String, dynamic>{
          'pendingToken': pendingToken,
          'otp': code.trim(),
          if (cv != null && cv.isNotEmpty) 'cookieValue': cv,
        },
      );
      final Map<String, dynamic> data =
          res.data is Map<String, dynamic> ? res.data as Map<String, dynamic> : const {};
      await _applyLoginResponse(data, portalType: 'SCHOOL');
      state = state.copyWith(clearGooglePending: true);
      return LoginOutcome.success;
    } on ApiException catch (e) {
      state = state.copyWith(lastError: e.message);
      return LoginOutcome.failure;
    } catch (_) {
      state = state.copyWith(
        lastError: 'Connexion au serveur impossible. Réessayez.',
      );
      return LoginOutcome.failure;
    }
  }

  /// Annule le flow Google en cours (retour au formulaire classique).
  void cancelGoogleFlow() {
    state = state.copyWith(clearGooglePending: true, clearError: true);
  }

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

  // ─────────────────────────────────────────────────────────────────────────
  // ⭐ DOUBLE CASQUETTE — bascule de portail SANS déconnexion (miroir
  //    web `PortalSwitchButton` + BFF `/api/portal/auth/switch`) : un
  //    personnel à double casquette (secrétaire, comptable, secrétaire
  //    comptable… qui est AUSSI enseignant) possède UN SEUL compte ; la
  //    séparation ÉCOLE ↔ ENSEIGNANT est purement sessionnaire. Le backend
  //    ré-émet un JWT 24 h avec le nouveau `portalType` — l'ancienne
  //    session reste valide (bascule réversible à volonté).
  // ─────────────────────────────────────────────────────────────────────────

  /// Portails vers lesquels le compte peut basculer (liste vide si aucune
  /// double casquette — le bouton « Basculer » est alors masqué, comme le
  /// web qui ne rend le bouton QUE si le portail cible est éligible).
  Future<List<String>> fetchSwitchOptions() async {
    try {
      final Response<dynamic> res =
          await _api.dio.get<dynamic>(ApiConstants.portalSwitchOptions);
      final Map<String, dynamic> data =
          res.data is Map<String, dynamic> ? res.data as Map<String, dynamic> : const {};
      final List<dynamic> list = data['available'] is List
          ? data['available'] as List<dynamic>
          : const <dynamic>[];
      return list.map((dynamic e) => e.toString().trim().toUpperCase()).toList();
    } catch (_) {
      // Non éligible ou réseau indisponible → pas de bouton (comportement web).
      return const <String>[];
    }
  }

  /// Bascule la session vers le portail cible (`'TEACHER'` ou `'SCHOOL'`).
  /// Le refresh token actuel reste valable (compte inchangé — miroir web
  /// qui conserve le refresh du localStorage après bascule).
  Future<bool> switchPortal(String targetPortal) async {
    try {
      final Response<dynamic> res = await _api.dio.post<dynamic>(
        ApiConstants.portalSwitch,
        data: <String, dynamic>{'targetPortal': targetPortal},
      );
      final Map<String, dynamic> data =
          res.data is Map<String, dynamic> ? res.data as Map<String, dynamic> : const {};

      // Backend : `{ user, teacher?, token, sessionId, portalType }` — même
      // format que loginSchool/loginTeacher (payload de re-connexion).
      final String access =
          (data['token'] ?? data['accessToken'])?.toString() ?? '';
      if (access.isEmpty) {
        state = state.copyWith(
          lastError: 'Réponse de bascule incomplète du serveur.',
        );
        return false;
      }
      final String? currentRefresh = await _store.readRefreshToken();
      await _store.saveTokens(
        accessToken: access,
        refreshToken: currentRefresh ?? '',
      );
      if (data['sessionId'] != null) {
        await _store.saveServerSessionId(data['sessionId'].toString());
      }

      // Utilisateur enrichi : `teacher` (id + matricule) est renvoyé à part
      // par le backend pour la casquette enseignant — on le fusionne dans
      // l'utilisateur (même contrat que le BFF web, ligne 146-149).
      final Map<String, dynamic> userJson =
          (data['user'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
      if (data['teacher'] is Map<String, dynamic>) {
        final Map<String, dynamic> teacher =
            data['teacher'] as Map<String, dynamic>;
        userJson['teacherId'] = teacher['id'];
        userJson['teacherMatricule'] = teacher['matricule'];
      }
      final UserModel user = UserModel.fromJson(userJson);

      // Même établissement → le tenant existant est conservé tel quel.
      final TenantModel? tenant = state.tenant ?? await _store.readTenant();
      if (tenant != null) await _store.saveTenant(tenant);

      final String portalType =
          (data['portalType']?.toString() ?? targetPortal).toUpperCase();
      await _store.saveUser(user);
      await _store.savePortalType(portalType);

      state = AuthState(
        status: AuthStatus.authenticated,
        user: user,
        tenant: tenant,
        portalType: portalType,
        availableTenants: state.availableTenants,
      );

      // ⭐ La bascule ne renvoie pas d'année → ré-amorce du contexte global
      //    (résolution persistée → instantanée, sinon réseau en arrière-plan).
      await _year.resetForTenantChange(
        yearId: tenant?.academicYearId,
        yearName: tenant?.academicYearName,
      );
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(lastError: e.message);
      return false;
    } on DioException catch (e) {
      final ApiException api = ApiException.fromDio(e);
      state = state.copyWith(lastError: api.message);
      return false;
    } catch (_) {
      state = state.copyWith(
        lastError: 'Bascule impossible pour le moment. Veuillez réessayer.',
      );
      return false;
    }
  }

  /// « Entrer dans l'établissement » — enrichit le JWT avec le tenant
  /// sélectionné (contextLocked) et renvoie l'année académique.
  Future<bool> selectTenant(String tenantId) async {
    // ⭐ GARDE-FOU ANTI-PERTE (retour promoteur 2026-12-13) : tant que la
    //    session appartient ENCORE à l'école courante, pousser ses écritures
    //    hors ligne en attente (hook OfflineController). Après le
    //    select-tenant, le JWT portera la NOUVELLE école : rejouer ces
    //    écritures alors les écrirait dans la mauvaise école (le serveur
    //    n'applique que le tenant du JWT) et la purge locale du changement
    //    d'école les supprimerait définitivement. Best-effort : ne bloque
    //    jamais le changement d'établissement.
    try {
      await _api.beforeIdentityChange?.call();
    } catch (_) {
      // Best-effort — le changement d'école continue quoi qu'il arrive.
    }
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
        _mergeRootAcademicYear(
          (data['tenant'] as Map<String, dynamic>?) ?? <String, dynamic>{'id': tenantId},
          data,
        ),
      );
      await _store.saveTenant(tenant);
      if (data['user'] is Map<String, dynamic>) {
        final UserModel user = UserModel.fromJson(data['user'] as Map<String, dynamic>);
        await _store.saveUser(user);
        state = state.copyWith(user: user);
      }
      state = state.copyWith(tenant: tenant);
      // ⭐ Changement d'établissement → ré-amorce du contexte global avec
      //    l'année renvoyée À LA RACINE de /auth/select-tenant (le mobile
      //    l'ignorait avant : « année scolaire non sélectionnée » partout).
      await _year.resetForTenantChange(
        yearId: tenant.academicYearId,
        yearName: tenant.academicYearName,
      );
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
    bool allowMissingRefresh = false,
  }) async {
    final String? access = data['accessToken'] as String?;
    final String? refresh = data['refreshToken'] as String?;
    if (access == null || access.isEmpty) {
      throw const ApiException(
        message: 'Réponse de connexion incomplète du serveur.',
      );
    }
    if ((refresh == null || refresh.isEmpty) && !allowMissingRefresh) {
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
    // ⭐ FIX « année scolaire non sélectionnée » (retour promoteur) — le
    //    backend ne renvoie PAS d'objet `tenant` pour les logins SCHOOL /
    //    TEACHER / PARENT (seul PATRONAT l'inclut) : state.tenant valait
    //    null → le tableau de pilotage affichait immédiatement « Année
    //    scolaire non sélectionnée » et les modules ne chargeaient RIEN.
    //    Le tenant est reconstruit depuis user.tenantId (renvoyé par le
    //    login) enrichi du nom de l'école choisie sur le portail.
    final TenantModel tenant = data['tenant'] is Map<String, dynamic>
        ? TenantModel.fromJson(_mergeRootAcademicYear(
            data['tenant'] as Map<String, dynamic>, data))
        : await _tenantFromUser(user, data);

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

    // ⭐ Année scolaire — ré-amorce du contexte global (l'année racine du
    //    login est adoptée si présente ; sinon résolution réseau). Le
    //    tenant est déjà persisté : la résolution part sur la bonne école.
    await _year.resetForTenantChange(
      yearId: tenant.academicYearId,
      yearName: tenant.academicYearName,
    );

    // Promoteur : compte tenu de l'écran de sélection multi-écoles,
    // on précharge la liste des établissements dès maintenant.
    final String role = user.role.toUpperCase();
    if (role.startsWith('PROMOTEUR') || role.startsWith('PROMOTER')) {
      await loadAvailableTenants();
    }
  }

  /// Fusionne l'année académique renvoyée À LA RACINE de la réponse
  /// (/auth/select-tenant, Google OTP) dans l'objet tenant — le modèle
  /// mobile la lisait uniquement à l'intérieur du tenant (null avant).
  Map<String, dynamic> _mergeRootAcademicYear(
    Map<String, dynamic> tenantJson,
    Map<String, dynamic> data,
  ) {
    if (data['academicYear'] is Map<String, dynamic>) {
      return <String, dynamic>{
        ...tenantJson,
        'academicYear': data['academicYear'],
      };
    }
    return tenantJson;
  }

  /// Reconstruit un tenant minimal quand la réponse de login ne le
  /// contient pas (SCHOOL / TEACHER / PARENT) : user.tenantId + nom de
  /// l'école choisie sur le portail (SessionStore) + année racine du login
  /// si le backend l'expose.
  Future<TenantModel> _tenantFromUser(UserModel user, Map<String, dynamic> data) async {
    final String tenantId = user.tenantId ?? '';
    if (tenantId.isEmpty) return const TenantModel(id: '', name: '', slug: '');
    final PublicSchool? school = await _store.readSelectedSchool();
    final Map<String, dynamic>? rootYear =
        data['academicYear'] is Map<String, dynamic>
            ? data['academicYear'] as Map<String, dynamic>
            : null;
    return TenantModel(
      id: tenantId,
      name: (school?.name.isNotEmpty ?? false) ? school!.name : '',
      slug: school?.effectiveSlug ?? '',
      subdomain: school?.subdomain,
      academicYearId: rootYear == null ? null : rootYear['id']?.toString(),
      academicYearName: rootYear == null ? null : rootYear['name']?.toString(),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Déconnexion
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> logout() async {
    // ⭐ ANTI-PERTE (retour promoteur 2026-12-13) : tant que la session est
    //    encore valide, pousser les écritures hors ligne en attente de
    //    l'école connectée (hook OfflineController). La déconnexion purge
    //    ensuite la base locale (wipeAll) : sans ce flush, ces écritures
    //    seraient DÉFINITIVEMENT perdues. Best-effort — ne bloque jamais la
    //    déconnexion, même hors ligne.
    try {
      await _api.beforeIdentityChange?.call();
    } catch (_) {
      // Best-effort — la déconnexion continue quoi qu'il arrive.
    }
    try {
      await _api.dio.post<dynamic>(ApiConstants.logout);
    } catch (_) {
      // Le serveur peut déjà avoir invalidé la session — on purge localement.
    }
    // ⭐ Purge du contexte global « année scolaire » (session + header).
    await _year.clear();
    // ⭐ 2026-12-13 — purge du périmètre (Rôles × Pistes × Niveaux) et de
    //    l'identité résolue par niveau — aucune fuite d'une session à l'autre.
    try {
      _scopeNotifier?.clear();
      _identityNotifier?.clear();
    } catch (_) {
      // purge best-effort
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
    ref.watch(academicYearProvider.notifier),
    scopeNotifier: ref.watch(userScopeProvider.notifier),
    identityNotifier: ref.watch(schoolIdentityProvider.notifier),
  );
});

/// Branding de l'école sélectionnée (couleurs par tenant) — Provider global.
final StateProvider<TenantBranding?> tenantBrandingProvider =
    StateProvider<TenantBranding?>((Ref ref) => null);
