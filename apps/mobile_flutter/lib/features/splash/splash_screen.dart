import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';

/// Écran de lancement — fond navy profond, logo à halo doré pulsant
/// (même ambiance que le loader de marque web). La reprise de session
/// est gérée par le contrôleur ; le routeur redirige automatiquement
/// dès que l'état est connu.
class SplashScreen extends ConsumerWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[
              HelmPalette.navyLegacy,
              HelmPalette.navySite,
              HelmPalette.navyDeep,
            ],
          ),
        ),
        child: Stack(
          children: <Widget>[
            // Blobs décoratifs (or / bleu) — très discrets.
            Positioned(
              top: -60,
              right: -40,
              child: _Blob(size: 220, color: HelmPalette.goldSite.withValues(alpha: 0.10)),
            ),
            Positioned(
              bottom: -40,
              left: -50,
              child: _Blob(size: 260, color: HelmPalette.blueSite.withValues(alpha: 0.14)),
            ),
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const FadeSlideIn(
                    horizontalOffset: Offset(0, -10),
                    child: HelmLogo(size: 72),
                  ),
                  const SizedBox(height: 22),
                  const FadeSlideIn(
                    delay: Duration(milliseconds: 150),
                    child: HelmWordmark(fontScale: 1.4),
                  ),
                  const SizedBox(height: 10),
                  FadeSlideIn(
                    delay: const Duration(milliseconds: 300),
                    child: Text(
                      'Plateforme de pilotage éducatif',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.65),
                        fontSize: 12.5,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ),
                  const SizedBox(height: 42),
                  const FadeSlideIn(
                    delay: Duration(milliseconds: 450),
                    child: SizedBox(
                      width: 26,
                      height: 26,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        valueColor: AlwaysStoppedAnimation<Color>(HelmPalette.goldSite),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              bottom: 28,
              left: 0,
              right: 0,
              child: Center(
                child: Text(
                  'Portail officiel sécurisé',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.35),
                    fontSize: 11,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

class _Blob extends StatelessWidget {
  const _Blob({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
    );
  }
}
