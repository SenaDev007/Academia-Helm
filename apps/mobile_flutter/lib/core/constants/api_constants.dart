/// Endpoints et constantes réseau de l'API Academia Helm.
///
/// Les chemins sont identiques à ceux consommés par la version web
/// (préfixe global NestJS `/api` sur api.academiahelm.com).
class ApiConstants {
  ApiConstants._();

  static const String prodApiBase = 'https://api.academiahelm.com';
  static const String apiPrefix = '/api';
  static const String baseUrl = '$prodApiBase$apiPrefix';

  // ── Authentification (auth principale /auth/* — refresh token inclus) ──
  static const String login = '/auth/login';
  static const String refresh = '/auth/refresh';
  static const String logout = '/auth/logout';
  static const String verify2fa = '/auth/2fa/verify-login';
  static const String availableTenants = '/auth/available-tenants';
  static const String selectTenant = '/auth/select-tenant';
  static const String forgotPassword = '/auth/forgot-password';
  static const String verifyResetOtp = '/auth/verify-reset-otp';
  static const String resetPassword = '/auth/reset-password';

  // ── Public (sans authentification) ──
  static const String publicSchoolsList = '/public/schools/list';
  static const String schoolBySubdomain = '/public/schools/by-subdomain';
  static const String govData = '/public/gov-data';

  // ── Analytique ──
  static const String consolidatedKpi = '/analytics/consolidated';

  /// En-tête natif : donne droit au refresh token 90 jours (au lieu de 7).
  static const String nativeHeader = 'X-AH-Native-App';
  static const String nativeHeaderValue = '1';
}
