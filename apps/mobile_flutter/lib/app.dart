import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/auth/auth_controller.dart';
import 'core/auth/deep_link_service.dart';
import 'core/auth/role_portal_map.dart';
import 'core/offline/offline_controller.dart';
import 'core/theme/helm_motion.dart';
import 'core/theme/helm_theme.dart';
import 'core/updates/app_update_service.dart';
import 'features/auth/forgot_password_screen.dart';
import 'features/auth/google_otp_screen.dart';
import 'features/auth/login_screen.dart';
import 'features/auth/two_factor_screen.dart';
import 'features/home/home_screen.dart';
import 'features/parent/parent_shell.dart';
import 'features/platform/platform_shell.dart';
import 'features/portal/portal_screen.dart';
import 'features/portal/school_selection_screen.dart';
import 'features/promoteur/promoteur_screen.dart';
import 'features/public/pre_inscription_screen.dart';
import 'features/school/school_shell.dart';
import 'features/splash/splash_screen.dart';
import 'features/teacher/teacher_shell.dart';
import 'shared/widgets/screen_zoom.dart';

/// Pont entre l'état Riverpod et le routeur (refreshListenable).
class _AuthListenable extends ChangeNotifier {
  _AuthListenable(Ref ref) {
    ref.listen<AuthState>(authControllerProvider, (_, __) => notifyListeners());
    // ⭐ 2026-12-10 — DURÉE MINIMALE DU SPLASH (retour direction : « passer à
    //    6-8 secondes avant que la page école ne s'affiche »). Pendant ce
    //    délai, le routeur maintient l'utilisateur sur '/' (écran stylé :
    //    logo, wordmark, particules éducatives, spinner) — même si la session
    //    est déjà résolue depuis le cache local. C'est PENDANT ces 7 s que la
    //    liste des écoles est préchauffée (BFF web) → la page école apparaît
    //    prête. À l'expiration, la notification déclenche la redirection
    //    normale (sélection école / shell du rôle).
    Timer(kMinSplashDuration, () {
      _splashMinElapsed = true;
      notifyListeners();
    });
  }

  bool _splashMinElapsed = false;

  /// Vrai dès que le splash a tenu sa durée minimale (7 s).
  bool get splashMinElapsed => _splashMinElapsed;
}

/// ⭐ Durée d'affichage minimale du splash : 7 s (consigne direction :
/// « que ça puisse passer à 6, 8 secondes avant que la page école ne
/// s'affiche » — 7 s = milieu de la fourchette demandée).
const Duration kMinSplashDuration = Duration(milliseconds: 7000);

final Provider<GoRouter> routerProvider = Provider<GoRouter>((Ref ref) {
  final _AuthListenable listenable = _AuthListenable(ref);
  final GoRouter router = GoRouter(
    initialLocation: '/',
    refreshListenable: listenable,
    redirect: (BuildContext context, GoRouterState state) {
      final AuthState auth = ref.read(authControllerProvider);
      final String loc = state.matchedLocation;

      const Set<String> publicRoutes = <String>{
        '/',
        '/home',
        '/schools',
        '/portal',
        '/login',
        '/two-factor',
        '/forgot-password',
        '/google-otp',
        '/pre-inscription',
      };

      if (auth.status == AuthStatus.unknown) {
        return loc == '/' ? null : '/';
      }
      // ⭐ 2026-12-10 — SPLASH 3,5 s : tant que la durée minimale n'est pas
      //    écoulée, on reste sur le splash ('/') quelle que soit la session.
      if (!listenable.splashMinElapsed) {
        return loc == '/' ? null : '/';
      }
      if (auth.status == AuthStatus.unauthenticated) {
        // ⭐ Flow « Continuer avec Google » : le deep link
        //    academiahelm://google-callback a alimenté l'état (pending token
        //    OU erreur du callback) → l'écran OTP Google est PRIORITAIRE,
        //    quelle que soit la route demandée (y compris cold start où le
        //    deep link a lancé l'app pendant le splash).
        final bool googlePending = auth.googlePendingToken != null ||
            ((auth.googlePendingError ?? '').isNotEmpty);
        if (googlePending) {
          return loc == '/google-otp' ? null : '/google-otp';
        }
        // ⭐ FIX « spinner infini » : le splash (/) n'est qu'un écran
        //    transitoire. Dès que la session est résolue (absente ou expirée),
        //    on laisse la place à la PAGE D'ACCUEIL PRINCIPALE (vitrine
        //    Academia Helm, consigne direction 2026-12-11) : accueil →
        //    sélection de l'école → choix du portail (école / enseignant /
        //    parent / public) → page de login. Avant le 11/12, la redirection
        //    allait directement à la sélection d'école ; désormais l'app
        //    présente d'abord sa vitrine professionnelle.
        if (loc == '/') return '/home';
        return publicRoutes.contains(loc) ? null : '/home';
      }
      // Authentifié : les routes de session publique renvoient au shell du rôle.
      // ⭐ 2026-12-12 — EXCEPTION « /home » (retour direction) : un utilisateur
      //    CONNECTÉ doit pouvoir revenir à la page d'accueil (vitrine
      //    Academia Helm) pour la montrer / la consulter, puis REVENIR dans
      //    l'application sans se déconnecter. Le bouton « Revenir dans mon
      //    espace » de la page d'accueil referme la boucle (aller-retour
      //    accueil ↔ application, session conservée).
      // ⭐ DOUBLE CASQUETTE (parité web getEffectivePortal) : le PORTAIL
      //    de la session prévaut sur le rôle de la base — un secrétaire
      //    basculé en UI enseignant arrive sur /teacher (et inversement).
      final String home = homeRouteForPortal(
        auth.portalType,
        auth.user?.role ?? '',
        tenantCount: auth.availableTenants.length > 1 ? auth.availableTenants.length : 1,
      );
      if (loc == '/home') return null;
      if (publicRoutes.contains(loc)) return home;
      return null;
    },
    routes: <RouteBase>[
      GoRoute(
        path: '/',
        name: 'splash',
        pageBuilder: (_, GoRouterState state) =>
            HelmMotion.fadeSlidePage(const SplashScreen()),
      ),
      GoRoute(
        path: '/home',
        name: 'home',
        pageBuilder: (_, GoRouterState state) =>
            HelmMotion.fadeSlidePage(const HomeScreen()),
      ),
      GoRoute(
        path: '/schools',
        name: 'schools',
        pageBuilder: (_, GoRouterState state) =>
            HelmMotion.fadeSlidePage(const SchoolSelectionScreen()),
      ),
      GoRoute(
        path: '/portal',
        name: 'portal',
        pageBuilder: (_, GoRouterState state) =>
            HelmMotion.fadeSlidePage(const PortalEntry()),
      ),
      GoRoute(
        path: '/login',
        name: 'login',
        pageBuilder: (_, GoRouterState state) {
          // ⭐ 2026-12-16 — FIX (retour direction) : le portail choisi sur la
          //    page « Accéder à votre portail » (?portal=teacher|parent|school)
          //    présélectionne l'onglet correspondant de la page de login —
          //    plus d'arrivée systématique sur l'onglet École.
          final PortalType? initial =
              portalTypeFromName(state.uri.queryParameters['portal']);
          return HelmMotion.fadeSlidePage(
              LoginScreen(initialPortal: initial));
        },
      ),
      GoRoute(
        path: '/two-factor',
        name: 'two-factor',
        pageBuilder: (_, GoRouterState state) =>
            HelmMotion.fadeSlidePage(const TwoFactorScreen()),
      ),
      GoRoute(
        path: '/forgot-password',
        name: 'forgot-password',
        pageBuilder: (_, GoRouterState state) =>
            HelmMotion.fadeSlidePage(const ForgotPasswordScreen()),
      ),
      GoRoute(
        path: '/google-otp',
        name: 'google-otp',
        pageBuilder: (_, GoRouterState state) =>
            HelmMotion.fadeSlidePage(const GoogleOtpScreen()),
      ),
      GoRoute(
        path: '/pre-inscription',
        name: 'pre-inscription',
        pageBuilder: (_, GoRouterState state) =>
            HelmMotion.fadeSlidePage(const PreInscriptionScreen()),
      ),
      GoRoute(
        path: '/promoteur',
        name: 'promoteur',
        pageBuilder: (_, GoRouterState state) =>
            HelmMotion.fadeSlidePage(const PromoteurScreen()),
      ),
      GoRoute(
        path: '/school',
        name: 'school',
        pageBuilder: (_, GoRouterState state) =>
            HelmMotion.fadeSlidePage(const SchoolShell()),
      ),
      GoRoute(
        path: '/teacher',
        name: 'teacher',
        pageBuilder: (_, GoRouterState state) =>
            HelmMotion.fadeSlidePage(const TeacherShell()),
      ),
      GoRoute(
        path: '/parent',
        name: 'parent',
        pageBuilder: (_, GoRouterState state) =>
            HelmMotion.fadeSlidePage(const ParentShell()),
      ),
      GoRoute(
        path: '/platform',
        name: 'platform',
        pageBuilder: (_, GoRouterState state) =>
            HelmMotion.fadeSlidePage(const PlatformShell()),
      ),
    ],
  );

  // ⭐ 2026-12-10 — DEEP LINK « Continuer avec Google » (portail École) :
  //    le navigateur système rend la main à l'app via
  //    academiahelm://google-callback?otp_pending=1&email&token&tenant&cv.
  //    On parse l'URL dans l'état d'authentification ; la NAVIGATION vers
  //    /google-otp est assurée par la redirection du routeur (branche
  //    googlePending) — elle fonctionne donc aussi en cold start, quand le
  //    deep link a lancé l'app pendant le splash.
  DeepLinkService.instance.start();
  DeepLinkService.instance.stream.listen((String url) {
    ref.read(authControllerProvider.notifier).handleGoogleDeepLink(url);
  });

  return router;
});

/// Racine de l'application — Material 3, thème adapté au tenant.
class AcademiaHelmApp extends ConsumerWidget {
  const AcademiaHelmApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // ⭐ Offline-first : instancie le contrôleur (NetworkService + SyncEngine
    //    + listeners auth) dès le démarrage — miroir SyncUiProvider web.
    ref.watch(offlineControllerProvider);
    final ThemeData theme = buildHelmTheme(
      primary: ref.watch(tenantBrandingProvider)?.primary,
      accent: ref.watch(tenantBrandingProvider)?.secondary,
    );
    final GoRouter router = ref.watch(routerProvider);
    // ⭐ 2026-12 — mises à jour SILENCIEUSES (Play Store In-App Updates,
    //    mode flexible) : vérification au démarrage + à chaque retour au
    //    premier plan, téléchargement en arrière-plan, installation à la
    //    prochaine pause — jamais pendant le travail de l'utilisateur.
    //    Équivalent mobile de l'auto-refresh silencieux du web.
    return AppUpdateLifecycleObserver(
      child: MaterialApp.router(
        title: 'Academia Helm',
        debugShowCheckedModeBanner: false,
        theme: theme,
        routerConfig: router,
        // ⭐ 2026-12-14 — bandeau de mise à jour WINDOWS (canal flutter) :
        //    le host vit SOUS MaterialApp pour disposer d'un contexte de
        //    navigation (MaterialBanner / dialogues).
        // ⭐ 2026-12-15 — ZOOM ÉCRAN GLOBAL (demande promoteur : « le zoom
        //    d'écran doit fonctionner à tous les niveaux de l'application ») :
        //    pincement pour agrandir n'importe quel écran, module, tableau ou
        //    document — ScreenZoom enveloppe le Navigateur ENTIER (y compris
        //    les dialogues/documents plein écran), sous le bandeau de mise à
        //    jour qui reste à taille fixe.
        builder: (BuildContext context, Widget? child) => AppUpdateBannerHost(
          child: ScreenZoom(child: child ?? const SizedBox.shrink()),
        ),
      ),
    );
  }
}
