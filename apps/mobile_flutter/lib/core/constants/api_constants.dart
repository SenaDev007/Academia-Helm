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
  static const String publicSchoolsListAbsolute = '$prodApiBase$apiPrefix$publicSchoolsList';
  static const String schoolBySubdomain = '/public/schools/by-subdomain';
  static const String govData = '/public/gov-data';

  /// ⭐ BFF web (Next.js sur Vercel) — MÊME SOURCE QUE LE WEB pour la liste
  ///    publique des écoles : la route est servie par le CDN Vercel avec
  ///    Cache-Control s-maxage=60 + stale-while-revalidate=300 → c'est ce
  ///    chemin qui rend le web « instantané ». Le mobile l'utilise en
  ///    priorité, avec repli sur l'API directe (Railway).
  static const String webPublicSchoolsList =
      '$webAppBase$webApiPrefix/public/schools/list';

  // ── Analytique ──
  static const String consolidatedKpi = '/analytics/consolidated';

  // ── Tableau de pilotage (NestJS direct — mêmes routes que les proxys web) ──
  static const String consolidatedReport = '/general/consolidated-report';
  static const String weightedAverage = '/general/weighted-average';
  static const String studentsStatistics = '/students/statistics';
  static const String financeKpis = '/finance/reports/kpi';
  static const String financeToday = '/finance/reports/today';
  static const String orionAlerts = '/orion/alerts';
  static const String academicYears = '/academic-years';
  static const String academicYearsCurrent = '/academic-years/current';

  /// Application web LIVE (Vercel) — héberge les routes BFF d'agrégation
  /// `/api/dashboard/*` que le Flutter appelle avec le même Bearer token
  /// (le BFF donne la priorité au header `Authorization`, cf. proxy-auth.ts).
  static const String webAppBase = 'https://academiahelm.com';
  static const String webApiPrefix = '/api';

  /// En-tête natif : donne droit au refresh token 90 jours (au lieu de 7).
  static const String nativeHeader = 'X-AH-Native-App';
  static const String nativeHeaderValue = '1';
}
