import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/auth/auth_controller.dart';
import 'core/auth/role_portal_map.dart';
import 'core/theme/helm_theme.dart';
import 'features/auth/forgot_password_screen.dart';
import 'features/auth/login_screen.dart';
import 'features/auth/two_factor_screen.dart';
import 'features/parent/parent_shell.dart';
import 'features/platform/platform_shell.dart';
import 'features/portal/portal_screen.dart';
import 'features/promoteur/promoteur_screen.dart';
import 'features/public/pre_inscription_screen.dart';
import 'features/school/school_shell.dart';
import 'features/splash/splash_screen.dart';
import 'features/teacher/teacher_shell.dart';

/// Pont entre l'état Riverpod et le routeur (refreshListenable).
class _AuthListenable extends ChangeNotifier {
  _AuthListenable(Ref ref) {
    ref.listen<AuthState>(authControllerProvider, (_, __) => notifyListeners());
  }
}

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
        '/portal',
        '/login',
        '/two-factor',
        '/forgot-password',
        '/pre-inscription',
      };

      if (auth.status == AuthStatus.unknown) {
        return loc == '/' ? null : '/';
      }
      if (auth.status == AuthStatus.unauthenticated) {
        return publicRoutes.contains(loc) ? null : '/portal';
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
        builder: (_, __) => const SplashScreen(),
      ),
      GoRoute(
        path: '/portal',
        name: 'portal',
        builder: (_, __) => const PortalEntry(),
      ),
      GoRoute(
        path: '/login',
        name: 'login',
        builder: (_, __) => const LoginScreen(),
      ),
      GoRoute(
        path: '/two-factor',
        name: 'two-factor',
        builder: (_, __) => const TwoFactorScreen(),
      ),
      GoRoute(
        path: '/forgot-password',
        name: 'forgot-password',
        builder: (_, __) => const ForgotPasswordScreen(),
      ),
      GoRoute(
        path: '/pre-inscription',
        name: 'pre-inscription',
        builder: (_, __) => const PreInscriptionScreen(),
      ),
      GoRoute(
        path: '/promoteur',
        name: 'promoteur',
        builder: (_, __) => const PromoteurScreen(),
      ),
      GoRoute(
        path: '/school',
        name: 'school',
        builder: (_, __) => const SchoolShell(),
      ),
      GoRoute(
        path: '/teacher',
        name: 'teacher',
        builder: (_, __) => const TeacherShell(),
      ),
      GoRoute(
        path: '/parent',
        name: 'parent',
        builder: (_, __) => const ParentShell(),
      ),
      GoRoute(
        path: '/platform',
        name: 'platform',
        builder: (_, __) => const PlatformShell(),
      ),
    ],
  );
});

/// Racine de l'application — Material 3, thème adapté au tenant.
class AcademiaHelmApp extends ConsumerWidget {
  const AcademiaHelmApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
