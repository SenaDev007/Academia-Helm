import 'package:flutter/material.dart';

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
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.02),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
    );
  }
}
