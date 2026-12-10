import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/auth/auth_controller.dart';
import 'core/auth/role_portal_map.dart';
import 'core/offline/offline_controller.dart';
import 'core/theme/helm_motion.dart';
import 'core/theme/helm_theme.dart';
import 'features/auth/forgot_password_screen.dart';
import 'features/auth/login_screen.dart';
import 'features/auth/two_factor_screen.dart';
import 'features/parent/parent_shell.dart';
import 'features/platform/platform_shell.dart';
import 'features/portal/portal_screen.dart';
import 'features/portal/school_selection_screen.dart';
import 'features/promoteur/promoteur_screen.dart';
import 'features/public/pre_inscription_screen.dart';
import 'features/school/school_shell.dart';
import 'features/splash/splash_screen.dart';
import 'features/teacher/teacher_shell.dart';

/// Pont entre l'état Riverpod et le routeur (refreshListenable).
class _AuthListenable extends ChangeNotifier {
  _AuthListenable(Ref ref) {
    ref.listen<AuthState>(authControllerProvider, (_, __) => notifyListeners());
    // ⭐ 2026-12-10 — DURÉE MINIMALE DU SPLASH (retour direction : « le splash
    //    doit rester 3 à 4 secondes pour le stylisme, il disparaît trop vite »).
    //    Pendant ce délai, le routeur maintient l'utilisateur sur '/' (écran
    //    stylé : logo, wordmark, tagline, spinner) — même si la session est
    //    déjà résolue depuis le cache local. À l'expiration, la notification
    //    déclenche la redirection normale (sélection école / shell du rôle).
    Timer(kMinSplashDuration, () {
      _splashMinElapsed = true;
      notifyListeners();
    });
  }

  bool _splashMinElapsed = false;

  /// Vrai dès que le splash a tenu sa durée minimale (3,5 s).
  bool get splashMinElapsed => _splashMinElapsed;
}

/// ⭐ Durée d'affichage minimale du splash : 3,5 s (consigne direction :
/// « environ 3 secondes ou 4 secondes »).
const Duration kMinSplashDuration = Duration(milliseconds: 3500);

final Provider<GoRouter> routerProvider = Provider<GoRouter>((Ref ref) {
  final _AuthListenable listenable = _AuthListenable(ref);
  return GoRouter(
    initialLocation: '/',
    refreshListenable: listenable,
    redirect: (BuildContext context, GoRouterState state) {
      final AuthState auth = ref.read(authControllerProvider);
      final String loc = state.matchedLocation;

      const Set<String> publicRoutes = <String>{
        '/',
        '/schools',
        '/portal',
        '/login',
        '/two-factor',
        '/forgot-password',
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
        // ⭐ FIX « spinner infini » : le splash (/) n'est qu'un écran
        //    transitoire. Dès que la session est résolue (absente ou expirée),
        //    on laisse la place à la SÉLECTION DE L'ÉCOLE (étape 1 du flux
        //    public, comme le web) : sélection de l'école → choix du portail
        //    (école / enseignant / parent / public) → page de login. Avant,
        //    « / » étant public, la redirection laissait l'utilisateur BLOQUÉ
        //    sur le splash avec le spinner qui tournait sans fin.
        if (loc == '/') return '/schools';
        return publicRoutes.contains(loc) ? null : '/schools';
      }
      // Authentifié : les routes de session publique renvoient au shell du rôle.
      final String home = homeRouteForRole(
        auth.user?.role ?? '',
        tenantCount: auth.availableTenants.length > 1 ? auth.availableTenants.length : 1,
      );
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
        pageBuilder: (_, GoRouterState state) =>
            HelmMotion.fadeSlidePage(const LoginScreen()),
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
    return MaterialApp.router(
      title: 'Academia Helm',
      debugShowCheckedModeBanner: false,
      theme: theme,
      routerConfig: router,
    );
  }
}
