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

  /// ⭐ DOUBLE CASQUETTE (parité web `PortalSwitchButton` / BFF
  ///    `/api/portal/auth/switch`) — personnel administratif qui enseigne
  ///    aussi : bascule de portail SCHOOL ↔ TEACHER SANS déconnexion ni
  ///    ressaisie d'identifiants. `switch-options` sert à n'afficher le
  ///    bouton « Basculer » QUE pour les doubles casquettes éligibles.
  static const String portalSwitchOptions = '/portal/auth/switch-options';
  static const String portalSwitch = '/portal/auth/switch-portal';

  // ── Public (sans authentification) ──
  static const String publicSchoolsList = '/public/schools/list';
  static const String publicSchoolsListAbsolute = '$prodApiBase$apiPrefix$publicSchoolsList';

  /// ⭐ 2026-12-11 — LOGO D'ÉCOLE (retour direction : « à gauche du nom de
  ///    l'école, il faut que le logo de l'école soit récupéré »). La liste
  ///    publique renvoie logoUrl=null ; le logo réel est servi par
  ///    GET /api/tenants/:tenantId/logo (endpoint PUBLIC — image binaire ou
  ///    redirection 302 vers l'URL externe, source tenantIdentityProfile).
  ///    Utilisé par l'avatar des écrans sélection/portail/login.
  static const String tenantLogoPath = '/tenants';
  static String tenantLogoUrl(String tenantId) =>
      '$prodApiBase$apiPrefix$tenantLogoPath/$tenantId/logo';

  static const String schoolBySubdomain = '/public/schools/by-subdomain';
  static const String govData = '/public/gov-data';

  /// ⭐ BFF MOBILE (module NestJS `mobile-bff`, servi par la MÊME API Railway) —
  ///    agrégations du Tableau de pilotage calculées en accès base direct.
  ///    Le mobile appelle ces routes avec son Bearer habituel : AUCUNE
  ///    dépendance à Vercel — si la version web/Vercel tombe, le mobile
  ///    continue de fonctionner intégralement.
  static const String mobileBffPrefix = '/mobile-bff';

  /// ⭐ BFF web (Next.js sur Vercel) — repli de RESILIENCE uniquement pour la
  ///    liste publique des écoles : si l'API directe (Railway) est en cold
  ///    start, le CDN Vercel peut encore servir sa copie cache (s-maxage=60).
  ///    PRIORITÉ INVERSÉE 2026-12-11 : l'API directe est PRIMARY, ce chemin
  ///    n'est qu'un filet de sécurité — le mobile ne DÉPEND plus de Vercel.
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

  /// Application web LIVE (Vercel) — RESTE utilisé UNIQUEMENT pour :
  ///    1. les PDF/exports ouverts dans un navigateur connecté à la session web
  ///       (PDF abandons, fiches de paie, réception examens — les ~12 exports
  ///       PDF pédagogiques, eux, passent par l'API DIRECTE via pedaPdfShare,
  ///       ZÉRO repli sur ce domaine) ;
  ///    2. le flux Google OAuth portail École (redirect URI enregistré chez
  ///       Google = domaine web — broker d'authentification, pas du chargement
  ///       de données ; le login email/mot de passe, lui, va direct à l'API).
  ///    AUCUN chargement de données applicative ne passe plus par Vercel.
  static const String webAppBase = 'https://academiahelm.com';
  static const String webApiPrefix = '/api';

  /// En-tête natif : donne droit au refresh token 90 jours (au lieu de 7).
  static const String nativeHeader = 'X-AH-Native-App';
  static const String nativeHeaderValue = '1';
}
