import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/constants/api_constants.dart';
import '../../core/theme/helm_motion.dart';
import '../../core/theme/helm_palette.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Bibliothèque de composants « Academia Helm » — élégance mobile :
// dégradés 135° navy→blue, accents or rares, radius doux, motion fluide.
// ═══════════════════════════════════════════════════════════════════════════

/// Logo de marque — LOGO OFFICIEL Academia Helm (écusson : intérieur blanc,
/// motif navy, point doré central — le même fichier que le site web/PWA).
/// ⭐ 2026-12-10 — SUPPRESSION DU HALO (retour direction) : ni lueur dorée
/// pulsante (BoxShadow), ni anneau conique rotatif autour du logo —
/// l'écusson officiel est posé proprement, sans décor. Le paramètre
/// [animated] reste accepté pour compatibilité avec les 13 appels existants
/// mais n'a plus aucun effet.
class HelmLogo extends StatelessWidget {
  const HelmLogo({super.key, this.size = 38, this.animated = true});

  final double size;

  /// Ignoré depuis la suppression du halo (compatibilité des appels).
  // ignore: unused_element_parameter
  final bool animated;

  @override
  Widget build(BuildContext context) {
    final double s = size;
    // ⭐ LOGO OFFICIEL — écusson Academia Helm (asset web identique), posé
    //    directement (« logo only »), SANS halo ni anneau.
    return Padding(
      padding: EdgeInsets.all(s * 0.10),
      child: Image.asset(
        'assets/brand/logo_academia_helm.png',
        width: s,
        height: s,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
      ),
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
            // ⭐ 2026-12-12 — PADDING HORIZONTAL obligatoire : sans lui,
            //    icône + libellé venaient TOUCHER le bord arrondi du bouton
            //    (« Nouvel encaissement », « Enregistrer », « Télécharger
            //    PDF »… retour promoteur : « le libellé est collé jusqu'au
            //    bord du bouton »). Miroir web : px-3/py-2 des <button>.
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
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
                            Icon(icon, size: 16, color: foregroundColor),
                            const SizedBox(width: 6),
                          ],
                          // ⭐ 2026-12-11 — libellé TOUJOURS lisible : Flexible +
                          // maxLines 1 + ellipsis. Avant, un libellé long
                          // (« Valider le rattrapage », « Valider la saisie »)
                          // débordait d'un bouton demi-largeur et était rogné
                          // des DEUX côtés (Row centré) → bouton apparemment
                          // sans libellé (retour promoteur).
                          Flexible(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: foregroundColor,
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5,
                                letterSpacing: 0.1,
                              ),
                            ),
                          ),
                        ],
                      ),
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
///
/// ⭐ 2026-12-11 — RÉCUPÉRATION RÉELLE DU LOGO (retour direction : « à
///    gauche du nom de l'école, il faut que le logo de l'école soit
///    récupéré »). La liste publique des écoles renvoie `logoUrl: null`
///    (les logos ont été déplacés vers tenantIdentityProfile) ; quand
///    [tenantId] est fourni, l'avatar charge l'endpoint PUBLIC
///    `GET /api/tenants/:tenantId/logo` — image binaire (base64 servi par
///    l'API) ou redirection 302 vers l'URL externe, que HttpClient suit
///    automatiquement. En 404 (école sans logo) → placeholder dégradé.
///    Priorité : [logoUrl] explicite → logo tenant → placeholder.
class SchoolLogoAvatar extends StatelessWidget {
  const SchoolLogoAvatar({
    super.key,
    this.logoUrl,
    this.tenantId,
    this.size = 40,
    this.radius = 12,
  });

  final String? logoUrl;
  final String? tenantId;
  final double size;
  final double radius;

  /// URL effectivement chargée : logo explicite de la liste, sinon
  /// endpoint public du logo tenant (identique à la fiche école web).
  String? get _resolvedUrl {
    if (logoUrl != null && logoUrl!.isNotEmpty) return logoUrl;
    final String id = tenantId ?? '';
    if (id.isNotEmpty) return ApiConstants.tenantLogoUrl(id);
    return null;
  }

  /// ⭐ 2026-12-16 (retour promoteur : « le logo apparaît puis disparaît,
  ///    on ne voit plus que l'icône générique ») — PARITÉ WEB sur le rendu
  ///    du logo : le profil d'identité (Paramètres → Identité) stocke le
  ///    logo en DATA URI base64 (identity-profile.service.ts:150 « logoUrl
  ///    en base64 peut être lourd ») ou en chemin RELATIF. Le navigateur web
  ///    rend nativement les deux (src="data:…", résolution d'origine pour
  ///    un chemin relatif) — Image.network de Flutter NE supporte NI les
  ///    data URI NI les chemins relatifs → errorBuilder → placeholder
  ///    générique dès que le bootstrap remplace l'URL initiale (endpoint
  ///    binaire tenant logo) par celle du profil. D'où « apparaît puis
  ///    disparaît ». Fix : décoder les data URI en Image.memory et
  ///    absolutiser les chemins relatifs contre prodApiBase.
  static Uint8List? _decodeDataUri(String url) {
    try {
      final RegExpMatch? m = RegExp(
        r'^data:[^;,]*(;base64)?,(.*)$',
        dotAll: true,
      ).firstMatch(url);
      if (m == null) return null;
      final bool isBase64 = m.group(1) != null;
      final String payload = m.group(2) ?? '';
      if (!isBase64) return null; // SVG brut non rendu nativement
      final String clean =
          payload.replaceAll(RegExp(r'\s'), '').replaceAll('-', '+').replaceAll('_', '/');
      final String padded =
          clean + ('=' * ((4 - clean.length % 4) % 4));
      return base64Decode(padded);
    } catch (_) {
      return null;
    }
  }

  static String _absoluteUrl(String url) {
    if (url.startsWith('http://') || url.startsWith('https://')) return url;
    if (url.startsWith('/')) return '${ApiConstants.prodApiBase}$url';
    return url;
  }

  @override
  Widget build(BuildContext context) {
    final String? url = _resolvedUrl;
    if (url != null && url.startsWith('data:')) {
      final Uint8List? bytes = _decodeDataUri(url);
      if (bytes != null) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: Image.memory(
            bytes,
            width: size,
            height: size,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, __, ___) => _placeholder(),
          ),
        );
      }
      return _placeholder();
    }
    if (url != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Image.network(
          _absoluteUrl(url),
          width: size,
          height: size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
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

// ═══════════════════════════════════════════════════════════════════════════
// ILLUSTRATIONS PROFESSIONNELLES (2026-12-10) — flat vector dédié au domaine
// éducatif, palette officielle navy #0B2F73 / bleu #1D4FA5 / or #F5B335.
// Motion design : flottement vertical doux en boucle + entrée fondu-glissé
// (FadeSlideIn) + coins arrondis généreux (effet border radius).
// ═══════════════════════════════════════════════════════════════════════════

/// Illustration de marque animée — image asset posée dans un conteneur à
/// coins très arrondis, ombre douce navy + liseré discret ; léger
/// flottement vertical en boucle (comme les blobs animés du web).
/// Utilisée en bandeau héro des écrans « Sélectionnez votre école », du
/// portail et de la connexion.
///
/// ⭐ 2026-12-11 — IMAGE ENTIÈRE, ZONE ADAPTÉE AU RATIO NATUREL (retour
///    direction : « les images sont trop zoomées, coupées en haut comme en
///    bas, il faut qu'on voie TOUTE l'image »). Avant : hauteur fixe
///    (110-150 dp) + BoxFit.cover sur une image 4:3 → ~50 % du visuel
///    rogné verticalement. Maintenant :
///    1. le ratio intrinsèque de l'asset est résolu au chargement
///       (ImageStream listener) ;
///    2. la zone épouse EXACTEMENT ce ratio : hauteur = largeur / ratio
///       (bornée par [maxHeight] — si la borne s'applique, c'est la LARGEUR
///       qui s'ajuste au ratio, jamais l'image qui est rognée) ;
///    3. l'image est donc toujours affichée ENTIÈRE, sans bandes blanches
///       (fit cover dans une boîte de ratio identique = pixel-perfect).
class HelmIllustration extends StatefulWidget {
  const HelmIllustration({
    super.key,
    required this.asset,
    this.height = 120,
    this.width = double.infinity,
    this.radius = 18,
    this.float = true,
    this.fit = BoxFit.cover,
    this.maxHeight = 320,
    this.borderColor,
    this.semanticLabel,
  });

  final String asset;
  final double height;
  final double? width;
  final double radius;
  final bool float;
  final BoxFit fit;

  /// Hauteur maximale de la zone : au-delà, la largeur se réduit pour
  /// conserver le ratio (l'image reste entière — aucun recadrage).
  final double maxHeight;

  /// Couleur du liseré (par défaut : navy discret ; les écrans d'auth
  /// passent l'or de marque pour garder leur design d'origine).
  final Color? borderColor;
  final String? semanticLabel;

  @override
  State<HelmIllustration> createState() => _HelmIllustrationState();
}

class _HelmIllustrationState extends State<HelmIllustration>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  )..repeat(reverse: true);

  late final Animation<double> _float = Tween<double>(begin: -4, end: 4)
      .animate(CurvedAnimation(parent: _c, curve: Curves.easeInOut));

  /// Ratio intrinsèque (largeur / hauteur) de l'asset — résolu au chargement.
  double? _ratio;
  ImageStream? _stream;
  ImageStreamListener? _listener;

  @override
  void initState() {
    super.initState();
    _resolveRatio();
  }

  @override
  void didUpdateWidget(covariant HelmIllustration oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.asset != widget.asset) _resolveRatio();
  }

  void _resolveRatio() {
    final ImageStream newStream =
        AssetImage(widget.asset).resolve(const ImageConfiguration());
    final ImageStreamListener listener =
        ImageStreamListener((ImageInfo info, bool _) {
      final int w = info.image.width;
      final int h = info.image.height;
      if (w > 0 && h > 0 && mounted) {
        setState(() => _ratio = w / h);
      }
    });
    newStream.addListener(listener);
    _stream = newStream;
    _listener = listener;
  }

  @override
  void dispose() {
    if (_stream != null && _listener != null) {
      _stream!.removeListener(_listener!);
    }
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _float,
      builder: (BuildContext context, _) => Transform.translate(
        offset: Offset(0, _float.value),
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final double available = widget.width == double.infinity
                ? constraints.maxWidth
                : widget.width!;
            // Zone EXACTEMENT au ratio naturel de l'image (image entière) ;
            // au-delà de maxHeight, la largeur se réduit — jamais de recadrage.
            double boxWidth = available;
            double boxHeight = widget.height;
            if (_ratio != null && _ratio! > 0 && available.isFinite) {
              final double exact = available / _ratio!;
              if (exact <= widget.maxHeight) {
                boxHeight = exact;
              } else {
                boxHeight = widget.maxHeight;
                boxWidth = widget.maxHeight * _ratio!;
              }
            }
            return Center(
              child: Container(
                width: boxWidth,
                height: boxHeight,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(widget.radius),
                  border: Border.all(
                    color: widget.borderColor ??
                        HelmPalette.navySite.withValues(alpha: 0.10),
                  ),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: HelmPalette.navySite.withValues(alpha: 0.10),
                      blurRadius: 18,
                      offset: const Offset(0, 8),
                    ),
                    BoxShadow(
                      color: HelmPalette.goldSite.withValues(alpha: 0.08),
                      blurRadius: 24,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                // Avant résolution du ratio : contain (aucun recadrage) ;
                // après : cover dans une boîte de ratio identique = image
                // entière, sans bandes.
                child: Image.asset(
                  widget.asset,
                  width: boxWidth,
                  height: boxHeight,
                  fit: _ratio == null ? BoxFit.contain : widget.fit,
                  semanticLabel: widget.semanticLabel,
                  filterQuality: FilterQuality.medium,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Avatar portail — illustration professionnelle (personnage du domaine
/// éducatif : direction, enseignant, parent, public) dans un conteneur
/// arrondi (border radius 14), ombre navy douce + liseré or au survol de
/// l'activité. Remplace les pastilles d'icônes plates des cartes portail.
class PortalAvatar extends StatelessWidget {
  const PortalAvatar({
    super.key,
    required this.asset,
    this.size = 52,
    this.radius = 14,
    this.highlight = false,
  });

  final String asset;
  final double size;
  final double radius;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: highlight
              ? HelmPalette.goldSite.withValues(alpha: 0.55)
              : HelmPalette.navySite.withValues(alpha: 0.12),
          width: highlight ? 1.6 : 1,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: HelmPalette.navySite.withValues(alpha: 0.10),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Image.asset(
        asset,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
      ),
    );
  }
}

/// Effet d'appui « spring » — compresse légèrement (scale 0.97) l'élément
/// touché puis le relâche avec un retour élastique (équivalent des
/// micro-interactions framer-motion du site web).
class PressableSpring extends StatefulWidget {
  const PressableSpring({super.key, required this.child, required this.onTap});

  final Widget child;
  final VoidCallback onTap;

  @override
  State<PressableSpring> createState() => _PressableSpringState();
}

class _PressableSpringState extends State<PressableSpring> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _pressed ? 0.97 : 1.0,
        duration: HelmMotion.fast,
        curve: _pressed ? Curves.easeOut : HelmMotion.springOut,
        child: AnimatedOpacity(
          opacity: _pressed ? 0.92 : 1.0,
          duration: HelmMotion.fast,
          child: widget.child,
        ),
      ),
    );
  }
}
