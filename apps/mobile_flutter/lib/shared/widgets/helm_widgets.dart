import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/helm_motion.dart';
import '../../core/theme/helm_palette.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Bibliothèque de composants « Academia Helm » — élégance mobile :
// dégradés 135° navy→blue, accents or rares, radius doux, motion fluide.
// ═══════════════════════════════════════════════════════════════════════════

/// Logo de marque — cercle dégradé + halo doré pulsant (comme le
/// `LogoCircle` web : halo or 2 s + anneau conique rotatif 3 s).
class HelmLogo extends StatefulWidget {
  const HelmLogo({super.key, this.size = 38, this.animated = true});

  final double size;
  final bool animated;

  @override
  State<HelmLogo> createState() => _HelmLogoState();
}

class _HelmLogoState extends State<HelmLogo> with TickerProviderStateMixin {
  late final AnimationController _halo = AnimationController(
    vsync: this,
    duration: HelmMotion.pulseLoop,
  );
  late final AnimationController _ring = AnimationController(
    vsync: this,
    duration: HelmMotion.haloLoop,
  );

  @override
  void initState() {
    super.initState();
    if (widget.animated) {
      _halo.repeat(reverse: true);
      _ring.repeat();
    }
  }

  @override
  void dispose() {
    _halo.dispose();
    _ring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double s = widget.size;
    return AnimatedBuilder(
      animation: Listenable.merge(<Animation<double>>[_halo, _ring]),
      builder: (BuildContext context, _) {
        return Container(
          width: s,
          height: s,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: HelmPalette.goldSite.withValues(alpha: 0.35 + 0.25 * _halo.value),
                blurRadius: 10 + 6 * _halo.value,
                spreadRadius: 1,
              ),
            ],
          ),
          child: Stack(
            alignment: Alignment.center,
            children: <Widget>[
              // Anneau conique rotatif (halo doré « limelight »).
              Transform.rotate(
                angle: _ring.value * 2 * 3.14159,
                child: SizedBox(
                  width: s,
                  height: s,
                  child: const DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: SweepGradient(
                        colors: <Color>[
                          Colors.transparent,
                          Colors.transparent,
                          HelmPalette.blueSite,
                          HelmPalette.goldSite,
                          Colors.transparent,
                        ],
                        stops: <double>[0.0, 0.33, 0.5, 0.62, 0.85],
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.all(s * 0.07),
                child: Container(
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: HelmPalette.brandGradient,
                  ),
                  alignment: Alignment.center,
                  child: RichText(
                    textScaler: TextScaler.linear(s / 38),
                    text: const TextSpan(
                      children: <InlineSpan>[
                        TextSpan(
                          text: 'A',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                          ),
                        ),
                        TextSpan(
                          text: 'H',
                          style: TextStyle(
                            color: HelmPalette.goldSite,
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Wordmark « Academia Helm » (Academia blanc + Helm or, comme le header web).
class HelmWordmark extends StatelessWidget {
  const HelmWordmark({super.key, this.fontScale = 1.0});

  final double fontScale;

  @override
  Widget build(BuildContext context) {
    return RichText(
      textScaler: TextScaler.linear(fontScale),
      text: const TextSpan(
        children: <InlineSpan>[
          TextSpan(
            text: 'Academia ',
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontSize: 17,
              letterSpacing: 0.2,
            ),
          ),
          TextSpan(
            text: 'Helm',
            style: TextStyle(
              color: HelmPalette.goldSite,
              fontWeight: FontWeight.w700,
              fontSize: 17,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }
}

/// Carte de base — blanc, radius 16, bordure navy 10 %, ombre douce.
class HelmCard extends StatelessWidget {
  const HelmCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.borderColor,
    this.radius = 16,
    this.onTap,
    this.margin,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? borderColor;
  final double radius;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    final Widget card = Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor ?? HelmPalette.navySite.withValues(alpha: 0.10)),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: child,
    );
    if (onTap == null) return card;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(radius),
        child: card,
      ),
    );
  }
}

/// Bouton principal — dégradé 135° navy→blue (CTA officiel du web),
/// hauteur tactile ≥ 48 px, léger enfoncement au tap.
class GradientButton extends StatelessWidget {
  const GradientButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.loading = false,
    this.icon,
    this.gradient,
    this.foregroundColor = Colors.white,
    this.height = 48,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool loading;
  final IconData? icon;
  final LinearGradient? gradient;
  final Color foregroundColor;
  final double height;

  @override
  Widget build(BuildContext context) {
    final bool disabled = onPressed == null || loading;
    return AnimatedOpacity(
      duration: HelmMotion.fast,
      opacity: disabled ? 0.7 : 1,
      child: Material(
        color: Colors.transparent,
        child: Ink(
          height: height,
          decoration: BoxDecoration(
            gradient: gradient ?? HelmPalette.brandGradient,
            borderRadius: BorderRadius.circular(12),
            boxShadow: disabled
                ? null
                : <BoxShadow>[
                    BoxShadow(
                      color: HelmPalette.navySite.withValues(alpha: 0.25),
                      blurRadius: 14,
                      offset: const Offset(0, 6),
                    ),
                  ],
          ),
          child: InkWell(
            onTap: disabled ? null : onPressed,
            borderRadius: BorderRadius.circular(12),
            child: Center(
              child: loading
                  ? SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        valueColor: AlwaysStoppedAnimation<Color>(foregroundColor),
                      ),
                    )
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        if (icon != null) ...<Widget>[
                          Icon(icon, size: 18, color: foregroundColor),
                          const SizedBox(width: 8),
                        ],
                        Text(
                          label,
                          style: TextStyle(
                            color: foregroundColor,
                            fontWeight: FontWeight.w700,
                            fontSize: 14.5,
                            letterSpacing: 0.1,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Entrée animée — fondu + glissement 12 px (équivalent des entrées
/// framer-motion web, stagger géré par [delay]).
class FadeSlideIn extends StatelessWidget {
  const FadeSlideIn({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.offset = const Offset(0, 12),
    this.horizontalOffset = Offset.zero,
  });

  final Widget child;
  final Duration delay;
  final Offset offset;
  final Offset horizontalOffset;

  @override
  Widget build(BuildContext context) {
    final Offset begin = Offset(
      horizontalOffset.dx + offset.dx,
      horizontalOffset.dy + offset.dy,
    );
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: HelmMotion.slow + delay,
      curve: Interval(
        delay.inMilliseconds / (HelmMotion.slow.inMilliseconds + delay.inMilliseconds),
        1,
        curve: HelmMotion.entrance,
      ),
      builder: (BuildContext context, double t, Widget? c) {
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(begin.dx * (1 - t), begin.dy * (1 - t)),
            child: c,
          ),
        );
      },
      child: child,
    );
  }
}

/// Squelette de chargement (shimmer or/bleu discret).
class ShimmerBox extends StatefulWidget {
  const ShimmerBox({super.key, this.width, this.height = 14, this.radius = 8});

  final double? width;
  final double height;
  final double radius;

  @override
  State<ShimmerBox> createState() => _ShimmerBoxState();
}

class _ShimmerBoxState extends State<ShimmerBox> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (BuildContext context, _) {
        final double t = _c.value;
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.radius),
            gradient: LinearGradient(
              begin: Alignment(-1 - 2 * t, 0),
              end: Alignment(1 + 2 * t, 0),
              colors: const <Color>[
                Color(0xFFEEF2F8),
                Color(0xFFF8FAFD),
                Color(0xFFEEF2F8),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Avatar d'école — logo distant, sinon pastille dégradée + icône
/// Building (comme la liste d'écoles du portail web).
class SchoolLogoAvatar extends StatelessWidget {
  const SchoolLogoAvatar({super.key, this.logoUrl, this.size = 40, this.radius = 12});

  final String? logoUrl;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    if (logoUrl != null && logoUrl!.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Image.network(
          logoUrl!,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _placeholder(),
          loadingBuilder: (BuildContext c, Widget child, ImageChunkEvent? p) =>
              p == null ? child : _placeholder(),
        ),
      );
    }
    return _placeholder();
  }

  Widget _placeholder() => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[Color(0x1A0B2F73), Color(0x141D4FA5)],
          ),
        ),
        child: const Icon(Icons.location_city, color: HelmPalette.navySite, size: 20),
      );
}

/// Bandeau d'erreur élégant avec bouton réessayer.
class ErrorPanel extends StatelessWidget {
  const ErrorPanel({super.key, required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return HelmCard(
      borderColor: HelmPalette.crimson500.withValues(alpha: 0.25),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(Icons.cloud_off, color: HelmPalette.crimson500, size: 28),
          const SizedBox(height: 10),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: HelmPalette.graphite700,
              fontSize: 13.5,
              height: 1.4,
            ),
          ),
          if (onRetry != null) ...<Widget>[
            const SizedBox(height: 14),
            GradientButton(
              label: 'Réessayer',
              icon: Icons.refresh,
              onPressed: onRetry,
              height: 42,
            ),
          ],
        ],
      ),
    );
  }
}

/// Écran de chargement de marque — miroir du `AcademiaLoader` plein écran
/// web (fond navy, halo or pulsant, anneau rotatif). Utilisé lors de la
/// connexion à un établissement et des rechargements de session.
class HelmLoaderScreen extends StatefulWidget {
  const HelmLoaderScreen({
    super.key,
    this.message = 'Connexion à votre établissement…',
    this.detail,
  });

  final String message;

  /// Ligne secondaire (nom de l'école, étape en cours…).
  final String? detail;

  @override
  State<HelmLoaderScreen> createState() => _HelmLoaderScreenState();
}

class _HelmLoaderScreenState extends State<HelmLoaderScreen>
    with TickerProviderStateMixin {
  late final AnimationController _halo = AnimationController(
    vsync: this,
    duration: HelmMotion.pulseLoop,
  )..repeat(reverse: true);
  late final AnimationController _ring = AnimationController(
    vsync: this,
    duration: HelmMotion.haloLoop,
  )..repeat();
  late final AnimationController _dots = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _halo.dispose();
    _ring.dispose();
    _dots.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Container(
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
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              AnimatedBuilder(
                animation: Listenable.merge(<Animation<double>>[_halo, _ring]),
                builder: (BuildContext context, _) {
                  return Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: HelmPalette.goldSite
                              .withValues(alpha: 0.35 + 0.25 * _halo.value),
                          blurRadius: 12 + 8 * _halo.value,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                    child: const HelmLogo(size: 64, animated: false),
                  );
                },
              ),
              const SizedBox(height: 24),
              Text(
                widget.message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.2,
                ),
              ),
              if (widget.detail != null && widget.detail!.isNotEmpty) ...<Widget>[
                const SizedBox(height: 6),
                Text(
                  widget.detail!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.6),
                    fontSize: 12,
                  ),
                ),
              ],
              const SizedBox(height: 20),
              AnimatedBuilder(
                animation: _dots,
                builder: (BuildContext context, _) {
                  final double t = _dots.value;
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: List<Widget>.generate(3, (int i) {
                      final double phase = (t * 3 - i).clamp(0.0, 1.0);
                      final double opacity = 0.35 + 0.65 * (1 - (2 * phase - 1).abs());
                      return Container(
                        width: 7,
                        height: 7,
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: HelmPalette.goldSite.withValues(alpha: opacity),
                        ),
                      );
                    }),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
