import 'package:flutter/material.dart';

// ═══════════════════════════════════════════════════════════════════════════
// ZOOMABLE TABLE — pinch-to-zoom LOCAL sur chaque tableau de données.
//
// Problème (retour promoteur 2026-12-16) : le zoom global ScreenZoom
// (MaterialApp builder) ne fonctionne PAS sur les tableaux — ils sont dans
// des conteneurs à scroll (SingleChildScrollView horizontaux/verticaux
// imbriqués) qui gagnent l'arène des gestes ; pincer sur un tableau ne fait
// rien (ou scrolle), pincer HORS du tableau zoome toute l'application.
//
// Solution : chaque tableau est enveloppé dans son PROPRE InteractiveViewer.
//   • à l'échelle ×1 : pan désactivé → les scrolls internes du tableau
//     (horizontal pour les colonnes, vertical pour la page) fonctionnent
//     exactement comme avant — AUCUN conflit de gestes ;
//   • PINCH À DEUX DOIGTS sur le tableau → le TABLEAU zoome (×1 à ×4) — le
//     InteractiveViewer le plus proche gagne l'arène face aux scrolls
//     (le pinch a un déplacement moyen ≈ 0 → les recognizers de drag cèdent
//     devant le recognizer d'échelle) ;
//   • zoom actif : IgnorePointer sur l'enfant → un doigt PANNE le tableau
//     agrandi (les scrolls internes cèdent volontairement le geste) ;
//   • double-tap ou bouton ↺ → retour à ×1, les scrolls internes reprennent.
// Le zoom global de l'application reste actif partout HORS des tableaux.
// ═══════════════════════════════════════════════════════════════════════════

class ZoomableTable extends StatefulWidget {
  const ZoomableTable({
    super.key,
    required this.child,
    this.maxScale = 4.0,
    this.padding = EdgeInsets.zero,
  });

  /// Le tableau complet (en-tête + corps, scrolls internes inclus).
  final Widget child;

  /// Zoom maximum (par défaut ×4).
  final double maxScale;

  /// Marge extérieure reportée autour de la zone zoomable.
  final EdgeInsetsGeometry padding;

  @override
  State<ZoomableTable> createState() => _ZoomableTableState();
}

class _ZoomableTableState extends State<ZoomableTable> {
  final TransformationController _ctrl = TransformationController();
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_onTransform);
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onTransform);
    _ctrl.dispose();
    super.dispose();
  }

  void _onTransform() {
    final bool z = _ctrl.value.getMaxScaleOnAxis() > 1.01;
    if (z != _zoomed && mounted) {
      setState(() => _zoomed = z);
    }
  }

  void _reset() {
    _ctrl.value = Matrix4.identity();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double viewportWidth = constraints.maxWidth;
        return Stack(
          children: <Widget>[
            Padding(
              padding: widget.padding,
              child: ClipRect(
                child: InteractiveViewer(
                  transformationController: _ctrl,
                  minScale: 1.0,
                  maxScale: widget.maxScale,
                  // ×1 : pas de pan → les scrolls internes du tableau
                  // reçoivent les gestes à un doigt (comportement inchangé).
                  panEnabled: _zoomed,
                  scaleEnabled: true,
                  constrained: false,
                  alignment: Alignment.topLeft,
                  clipBehavior: Clip.hardEdge,
                  boundaryMargin: const EdgeInsets.all(double.infinity),
                  child: GestureDetector(
                    // Double-tap : retour à la taille normale.
                    onDoubleTap: _reset,
                    child: IgnorePointer(
                      // Zoom actif : l'enfant ignore les doigts → l'IV
                      // panne/zoome le tableau agrandi d'un seul geste.
                      ignoring: _zoomed,
                      child: SizedBox(
                        width: viewportWidth.isFinite
                            ? viewportWidth
                            : double.infinity,
                        child: widget.child,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // Pastille flottante de réinitialisation (visible zoomé seulement).
            if (_zoomed)
              Positioned(
                top: 6,
                right: 6,
                child: Material(
                  color: const Color(0xCC0F172A),
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: _reset,
                    child: const Padding(
                      padding:
                          EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(Icons.fit_screen_outlined,
                              size: 13, color: Colors.white),
                          SizedBox(width: 4),
                          Text('Taille normale',
                              style: TextStyle(
                                  fontSize: 10.5,
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
