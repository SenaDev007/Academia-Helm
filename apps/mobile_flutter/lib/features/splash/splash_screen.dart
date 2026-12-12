import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/theme/helm_palette.dart';
import '../portal/public_schools_repository.dart';
import '../../shared/widgets/helm_widgets.dart';

/// Écran de lancement (launcher) — fond navy profond, logo à halo doré
/// pulsant (même ambiance que le loader de marque web).
///
/// ⭐ 2026-12-10 — PARTICULES DU DOMAINE ÉDUCATIF (consigne direction) :
///    une vingtaine de particules (école, livre, crayon, calculatrice,
///    sciences, globe, Σ, π, A+, 123…) en DISPERSION FLUIDE : chacune
///    orbite doucement autour de sa position (trajectoire de Lissajous),
///    tourne lentement sur elle-même et « respire » en opacité. Palette
///    officielle uniquement (or / blanc / bleu, très discrètes).
///
/// ⭐ 2026-12-10 — PRÉCHAUFFAGE DES ÉCOLES : pendant l'affichage du launcher,
///    la liste publique des écoles est déjà récupérée (BFF web, même source
///    instantanée que le web) → la page « Sélectionnez votre école »
///    s'affiche PRÊTE dès son apparition (plus de chargement infini).
///
/// La reprise de session est gérée par le contrôleur ; le routeur redirige
/// automatiquement dès que l'état est connu (durée minimale 7 s — app.dart).
class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen>
    with SingleTickerProviderStateMixin {
  /// Un seul contrôleur répétitif pilote TOUTES les particules (boucle
  /// sans couture : chaque trajectoire est périodique sur [0, 1]).
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 16),
  )..repeat();

  @override
  void initState() {
    super.initState();
    // ⭐ Préchauffage de la liste des écoles PENDANT le launcher : dès que
    //    la page école s'affiche (après 7 s), la liste est déjà en cache.
    PublicSchoolsRepository.warmUp(ref.read(apiClientProvider).dio);
  }

  @override
  void dispose() {
    _controller.dispose();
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
            // ⭐ Particules du domaine éducatif en dispersion fluide.
            Positioned.fill(
              child: RepaintBoundary(
                child: _SplashParticles(controller: _controller),
              ),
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
                      // ⭐ 2026-12-12 — TEXTE BIEN VISIBLE (retour direction :
                      //    « le texte semble être transparent ») — blanc quasi
                      //    plein + graisse renforcée, plus d'alpha 0.65.
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.95),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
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
                  // ⭐ 2026-12-12 — PIED DE PAGE LISIBLE (retour direction) :
                  //    alpha 0.35 → 0.95 + w700 — le texte est désormais
                  //    nettement ressorti sur le fond navy.
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.95),
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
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

// ─────────────────────────────────────────────────────────────────────────────
// Particules éducatives — dispersion fluide
// ─────────────────────────────────────────────────────────────────────────────

/// Une particule : icône Material OU glyphe texte (π, ×, A+…), position de
/// base (fractions 0-1), amplitudes/fréquences de dérive (trajectoire de
/// Lissajous = mouvement fluide, jamais linéaire), vitesse de rotation et
/// oscillation d'opacité (« respiration »).
class _EduParticle {
  const _EduParticle({
    this.icon,
    this.glyph,
    required this.baseX,
    required this.baseY,
    required this.size,
    required this.color,
    required this.opacity,
    required this.amplitudeX,
    required this.amplitudeY,
    required this.frequencyX,
    required this.frequencyY,
    required this.phaseX,
    required this.phaseY,
    required this.rotation,
  });

  final IconData? icon;
  final String? glyph;
  final double baseX;
  final double baseY;
  final double size;
  final Color color;
  final double opacity;
  final double amplitudeX;
  final double amplitudeY;
  final double frequencyX;
  final double frequencyY;
  final double phaseX;
  final double phaseY;
  final double rotation;

  Widget render() {
    final TextStyle style = TextStyle(
      color: color,
      fontSize: size,
      fontWeight: FontWeight.w700,
      height: 1.0,
      letterSpacing: -0.2,
    );
    if (icon != null) {
      return Icon(icon, size: size, color: color);
    }
    return Text(glyph!, style: style);
  }
}

/// Jeu de particules déterministe (aucun Random à l'exécution : le rendu est
/// identique à chaque lancement — identité de marque stable). Icônes du
/// domaine éducatif + symboles scolaires, palette officielle navy/or/bleu,
/// opacités faibles pour rester derrière le logo sans le voler la vedette.
const List<_EduParticle> kSplashParticles = <_EduParticle>[
  // ── Icônes (école, livres, fournitures, sciences…) ──
  _EduParticle(icon: Icons.school_outlined, baseX: 0.10, baseY: 0.18, size: 24, color: Color(0xFFF5B335), opacity: 0.42, amplitudeX: 26, amplitudeY: 18, frequencyX: 1.0, frequencyY: 1.4, phaseX: 0.0, phaseY: 1.1, rotation: 0.7),
  _EduParticle(icon: Icons.menu_book_outlined, baseX: 0.86, baseY: 0.14, size: 21, color: Color(0xFFFFFFFF), opacity: 0.26, amplitudeX: 20, amplitudeY: 24, frequencyX: 1.3, frequencyY: 1.0, phaseX: 1.4, phaseY: 0.3, rotation: -0.9),
  _EduParticle(icon: Icons.edit_outlined, baseX: 0.16, baseY: 0.62, size: 18, color: Color(0xFFFFFFFF), opacity: 0.22, amplitudeX: 24, amplitudeY: 16, frequencyX: 1.6, frequencyY: 1.2, phaseX: 2.2, phaseY: 2.0, rotation: 1.2),
  _EduParticle(icon: Icons.calculate_outlined, baseX: 0.90, baseY: 0.56, size: 19, color: Color(0xFFF5B335), opacity: 0.30, amplitudeX: 18, amplitudeY: 22, frequencyX: 1.1, frequencyY: 1.7, phaseX: 0.8, phaseY: 1.6, rotation: -0.6),
  _EduParticle(icon: Icons.science_outlined, baseX: 0.30, baseY: 0.08, size: 20, color: Color(0xFF7FA8E0), opacity: 0.30, amplitudeX: 22, amplitudeY: 14, frequencyX: 1.4, frequencyY: 1.1, phaseX: 3.1, phaseY: 0.6, rotation: 0.8),
  _EduParticle(icon: Icons.public, baseX: 0.72, baseY: 0.86, size: 23, color: Color(0xFF7FA8E0), opacity: 0.26, amplitudeX: 26, amplitudeY: 18, frequencyX: 1.0, frequencyY: 1.5, phaseX: 1.9, phaseY: 2.6, rotation: -1.1),
  _EduParticle(icon: Icons.lightbulb_outline, baseX: 0.06, baseY: 0.40, size: 17, color: Color(0xFFF5B335), opacity: 0.34, amplitudeX: 16, amplitudeY: 20, frequencyX: 1.8, frequencyY: 1.3, phaseX: 4.0, phaseY: 1.9, rotation: 0.9),
  _EduParticle(icon: Icons.music_note_outlined, baseX: 0.94, baseY: 0.32, size: 16, color: Color(0xFFFFFFFF), opacity: 0.20, amplitudeX: 20, amplitudeY: 16, frequencyX: 1.5, frequencyY: 1.9, phaseX: 2.7, phaseY: 3.4, rotation: -0.8),
  _EduParticle(icon: Icons.palette_outlined, baseX: 0.44, baseY: 0.93, size: 18, color: Color(0xFF7FA8E0), opacity: 0.24, amplitudeX: 24, amplitudeY: 14, frequencyX: 1.2, frequencyY: 1.6, phaseX: 5.0, phaseY: 0.9, rotation: 1.0),
  _EduParticle(icon: Icons.sports_soccer_outlined, baseX: 0.58, baseY: 0.05, size: 16, color: Color(0xFFFFFFFF), opacity: 0.18, amplitudeX: 18, amplitudeY: 18, frequencyX: 1.7, frequencyY: 1.2, phaseX: 3.6, phaseY: 2.2, rotation: -1.3),
  _EduParticle(icon: Icons.translate, baseX: 0.24, baseY: 0.86, size: 17, color: Color(0xFFF5B335), opacity: 0.26, amplitudeX: 20, amplitudeY: 20, frequencyX: 1.3, frequencyY: 1.8, phaseX: 4.6, phaseY: 3.0, rotation: 0.6),
  _EduParticle(icon: Icons.history_edu, baseX: 0.66, baseY: 0.38, size: 15, color: Color(0xFFFFFFFF), opacity: 0.16, amplitudeX: 22, amplitudeY: 18, frequencyX: 1.9, frequencyY: 1.4, phaseX: 5.4, phaseY: 1.4, rotation: -0.7),
  // ── Symboles scolaires (texte) ──
  _EduParticle(glyph: 'π', baseX: 0.38, baseY: 0.16, size: 20, color: Color(0xFFF5B335), opacity: 0.36, amplitudeX: 18, amplitudeY: 22, frequencyX: 1.4, frequencyY: 1.0, phaseX: 0.6, phaseY: 2.4, rotation: 0.5),
  _EduParticle(glyph: '×', baseX: 0.52, baseY: 0.74, size: 18, color: Color(0xFFFFFFFF), opacity: 0.22, amplitudeX: 20, amplitudeY: 16, frequencyX: 1.6, frequencyY: 1.3, phaseX: 2.0, phaseY: 4.0, rotation: -0.6),
  _EduParticle(glyph: '÷', baseX: 0.78, baseY: 0.62, size: 17, color: Color(0xFF7FA8E0), opacity: 0.26, amplitudeX: 16, amplitudeY: 22, frequencyX: 1.1, frequencyY: 1.9, phaseX: 3.4, phaseY: 1.7, rotation: 0.8),
  _EduParticle(glyph: '%', baseX: 0.12, baseY: 0.76, size: 16, color: Color(0xFFFFFFFF), opacity: 0.20, amplitudeX: 22, amplitudeY: 18, frequencyX: 1.8, frequencyY: 1.5, phaseX: 4.8, phaseY: 2.8, rotation: -0.9),
  _EduParticle(glyph: 'A+', baseX: 0.68, baseY: 0.20, size: 15, color: Color(0xFFF5B335), opacity: 0.30, amplitudeX: 18, amplitudeY: 18, frequencyX: 1.5, frequencyY: 1.6, phaseX: 1.2, phaseY: 3.6, rotation: 0.4),
  _EduParticle(glyph: '123', baseX: 0.88, baseY: 0.76, size: 14, color: Color(0xFFFFFFFF), opacity: 0.18, amplitudeX: 20, amplitudeY: 16, frequencyX: 1.2, frequencyY: 1.7, phaseX: 5.8, phaseY: 0.4, rotation: -0.5),
  _EduParticle(glyph: 'aA', baseX: 0.32, baseY: 0.40, size: 14, color: Color(0xFF7FA8E0), opacity: 0.22, amplitudeX: 16, amplitudeY: 20, frequencyX: 1.9, frequencyY: 1.1, phaseX: 2.6, phaseY: 5.2, rotation: 0.7),
  _EduParticle(glyph: 'B+', baseX: 0.46, baseY: 0.60, size: 13, color: Color(0xFFFFFFFF), opacity: 0.14, amplitudeX: 18, amplitudeY: 18, frequencyX: 1.4, frequencyY: 1.9, phaseX: 4.2, phaseY: 2.1, rotation: -0.4),
  _EduParticle(glyph: '2+2', baseX: 0.20, baseY: 0.30, size: 12, color: Color(0xFF7FA8E0), opacity: 0.20, amplitudeX: 20, amplitudeY: 14, frequencyX: 1.6, frequencyY: 1.4, phaseX: 3.8, phaseY: 4.6, rotation: 0.6),
  _EduParticle(icon: Icons.auto_stories_outlined, baseX: 0.60, baseY: 0.52, size: 14, color: Color(0xFFF5B335), opacity: 0.18, amplitudeX: 24, amplitudeY: 20, frequencyX: 1.1, frequencyY: 1.3, phaseX: 0.2, phaseY: 4.4, rotation: -0.8),
  _EduParticle(icon: Icons.backpack_outlined, baseX: 0.04, baseY: 0.58, size: 16, color: Color(0xFFFFFFFF), opacity: 0.16, amplitudeX: 18, amplitudeY: 22, frequencyX: 1.7, frequencyY: 1.6, phaseX: 5.2, phaseY: 3.8, rotation: 1.1),
];

class _SplashParticles extends StatelessWidget {
  const _SplashParticles({required this.controller});

  final AnimationController controller;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (BuildContext context, Widget? _) {
        final Size size = MediaQuery.of(context).size;
        // Le temps t boucle sur [0, 1) → trajectoires périodiques sans
        // saut à la reprise de boucle (mouvement fluide continu).
        final double t = controller.value;
        final double angle = 2 * math.pi * t;

        return Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            for (final _EduParticle p in kSplashParticles)
              Positioned(
                left: p.baseX * size.width +
                    p.amplitudeX * math.sin(p.frequencyX * angle + p.phaseX),
                top: p.baseY * size.height +
                    p.amplitudeY * math.cos(p.frequencyY * angle + p.phaseY),
                child: Transform.rotate(
                  angle: p.rotation * angle,
                  child: Opacity(
                    // « Respiration » : l'opacité oscille doucement (±28 %)
                    // autour de l'opacité de base de la particule.
                    opacity: (p.opacity *
                            (0.82 + 0.18 * math.sin(2 * angle + p.phaseY)))
                        .clamp(0.0, 1.0),
                    child: p.render(),
                  ),
                ),
              ),
          ],
        );
      },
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
