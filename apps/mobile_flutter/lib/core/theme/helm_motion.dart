import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../desktop/desktop_platform.dart';

/// Motion design Academia Helm — durées et courbes issues du design system
/// web (0.16 s / 0.22 s / 0.32 s, easeOut, springs doux).
class HelmMotion {
  HelmMotion._();

  static const Duration instant = Duration.zero;
  static const Duration fast = Duration(milliseconds: 160);
  static const Duration normal = Duration(milliseconds: 220);
  static const Duration slow = Duration(milliseconds: 320);

  static const Curve ease = Curves.easeOutCubic;
  static const Curve entrance = Curves.easeOut;
  static const Curve springOut = Curves.easeOutBack;

  /// Boucles décoratives (halo or du logo, blobs) — comme le web (2 s / 3 s).
  static const Duration haloLoop = Duration(seconds: 3);
  static const Duration pulseLoop = Duration(seconds: 2);

  // ⭐ 2026-12-13 — Motion desktop dédié (version Windows) : les
  //    transitions de pages/modules gagnent un léger zoom d'approche
  //    (0.985 → 1.0), signature des grandes applications desktop. Le
  //    mobile conserve son fondu-glissé vertical d'origine, inchangé.
  static Widget _desktopZoom(Widget child, Animation<double> animation) {
    if (!isDesktopPlatform) return child;
    final CurvedAnimation curved =
        CurvedAnimation(parent: animation, curve: Curves.easeOut);
    return ScaleTransition(
      scale: Tween<double>(begin: 0.985, end: 1).animate(curved),
      child: child,
    );
  }

  /// Page transition Flutter : fondu + glissement vertical léger
  /// (équivalent `.page-transition-in` web : 0.28 s ease-out, 10 px).
  static PageRouteBuilder<T> fadeSlide<T>(Widget page, RouteSettings? settings) {
    return PageRouteBuilder<T>(
      settings: settings,
      transitionDuration: const Duration(milliseconds: 280),
      reverseTransitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, __, ___) => page,
      transitionsBuilder: (_, animation, __, child) {
        final CurvedAnimation curved =
            CurvedAnimation(parent: animation, curve: Curves.easeOut);
        return FadeTransition(
          opacity: curved,
          child: _desktopZoom(
            SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.02),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
            animation,
          ),
        );
      },
    );
  }

  /// Page GoRouter avec la même transition que [fadeSlide] — à brancher
  /// dans `pageBuilder` de chaque route (`HelmMotion.fadeSlidePage(page)`).
  static CustomTransitionPage<T> fadeSlidePage<T>(Widget page) {
    return CustomTransitionPage<T>(
      child: page,
      transitionDuration: const Duration(milliseconds: 280),
      reverseTransitionDuration: const Duration(milliseconds: 220),
      transitionsBuilder: (_, animation, __, child) {
        final CurvedAnimation curved =
            CurvedAnimation(parent: animation, curve: Curves.easeOut);
        return FadeTransition(
          opacity: curved,
          child: _desktopZoom(
            SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.015),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
            animation,
          ),
        );
      },
    );
  }

  /// Builder standard d'un [AnimatedSwitcher] (bascule de module / d'onglet) :
  /// fondu + glissement vertical 10 px, durée [normal].
  static Widget switcherTransition(Widget child, Animation<double> animation) {
    final CurvedAnimation curved =
        CurvedAnimation(parent: animation, curve: Curves.easeOut);
    return FadeTransition(
      opacity: curved,
      child: _desktopZoom(
        SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.012),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
        animation,
      ),
    );
  }
}
