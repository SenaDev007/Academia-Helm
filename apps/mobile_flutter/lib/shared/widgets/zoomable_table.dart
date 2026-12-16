import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

// ═══════════════════════════════════════════════════════════════════════════
// ZOOMABLE TABLE v2 (2026-12-17) — pinch-to-zoom local SANS accaparer les
// gestes et SANS toucher au layout (réécriture après régression 1.0.95+103).
//
// V1 (InteractiveViewer) avait DEUX défauts fatals :
//   1. SCROLL FIGÉ partout — le ScaleGestureRecognizer d'InteractiveViewer
//      accepte l'arène dès le premier déplacement À UN SEUL doigt (il le
//      traite comme un pan) : le scroll vertical de la page (extérieur au
//      tableau) ne recevait plus aucun geste → saisie des notes, validation,
//      déverrouillage, registre, rattrapage… tous « figés » ;
//   2. CONTENU BLANC — InteractiveViewer(constrained: false) enveloppe le
//      child dans un OverflowBox (alignment non null) qui se dimensionne à
//      constraints.biggest : dans un ListView (hauteur NON BORNÉE) la
//      hauteur devenait INFINIE → exception de layout → tableau invisible
//      (bulletins trimestriel/annuel, bulletins d'évaluation, vues par
//      matière…).
//
// V2 — principes :
//   • ZÉRO impact layout à ×1 : le child est posé TEL QUEL (Transform ne
//     change pas le layout) — mêmes contraintes qu'avant l'existence du
//     wrapper, rendu pixel-identique au widget sans wrapper ;
//   • ZÉRO interception à un doigt hors zoom : le recognizer MAISON
//     n'accepte l'arène QUE si DEUX doigts touchent la zone (pinch) — à un
//     doigt il n'accepte JAMAIS, l'arène revient donc aux scrollables /
//     boutons du child exactement comme si le wrapper n'existait pas ;
//   • pinch à deux doigts → zoom ×1..×4 ancré sur le point milieu (focal) ;
//   • zoom actif : le child est IgnorePointer → un doigt PANNE le contenu
//     agrandi, le pinch continue de zoomer, double-tap ou bouton
//     « Taille normale » → retour à ×1.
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
  Matrix4 _value = Matrix4.identity();
  bool _zoomed = false;
  Offset? _lastFocal;
  final GlobalKey _frameKey = GlobalKey();

  /// Coordonnées du focal dans le repère du cadre NON transformé (le box du
  /// GestureDetector == box d'origine du Transform) — c'est le repère dans
  /// lequel opèrent les matrices T(focal)·S(ratio)·T(−focal).
  Offset _toFrame(Offset global) {
    final BuildContext? ctx = _frameKey.currentContext;
    final RenderObject? ro = ctx?.findRenderObject();
    if (ro is RenderBox && ro.hasSize) {
      return ro.globalToLocal(global);
    }
    return global;
  }

  void _onStart(Offset globalFocal) {
    _lastFocal = _toFrame(globalFocal);
  }

  void _onUpdate(double ratio, Offset globalFocal) {
    final Offset f1 = _toFrame(globalFocal);
    final Offset f0 = _lastFocal ?? f1;
    _lastFocal = f1;
    final double cur = _value.getMaxScaleOnAxis();
    final double next = (cur * ratio).clamp(1.0, widget.maxScale);
    if (next <= 1.0005) {
      // Retour à l'échelle normale : identité stricte (fin du pan/zoom).
      if (!_value.isIdentity() || _zoomed) {
        setState(() {
          _value = Matrix4.identity();
          _zoomed = false;
          _lastFocal = null;
        });
      }
      return;
    }
    final double eff = cur > 0 ? next / cur : 1.0;
    // Zoom ancré sur le focal + pan (focal déplacé) :
    // M' = T(f1) · S(eff) · T(−f0) · M — le point du child sous f0 reste
    // sous f1 et l'échelle est multipliée par eff.
    final Matrix4 op = Matrix4.translationValues(f1.dx, f1.dy, 0)
      ..multiply(Matrix4.diagonal3Values(eff, eff, 1.0))
      ..multiply(Matrix4.translationValues(-f0.dx, -f0.dy, 0));
    setState(() {
      _value = op.clone()..multiply(_value);
      _zoomed = true;
    });
  }

  void _onEnd() {
    _lastFocal = null; // le zoom reste actif jusqu'au reset
  }

  void _reset() {
    if (_value.isIdentity() && !_zoomed) return;
    setState(() {
      _value = Matrix4.identity();
      _zoomed = false;
      _lastFocal = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: Stack(
        children: <Widget>[
          Padding(
            padding: widget.padding,
            child: RawGestureDetector(
              // Opaque : la zone du tableau est une cible même là où le child
              // est transparent — indispensable pour PANner le contenu agrandi
              // (child alors en IgnorePointer).
              behavior: HitTestBehavior.opaque,
              gestures: <Type, GestureRecognizerFactory>{
                _PinchRecognizer:
                    GestureRecognizerFactoryWithHandlers<_PinchRecognizer>(
                  () => _PinchRecognizer(
                    zoomed: () => _zoomed,
                    onStart: _onStart,
                    onUpdate: _onUpdate,
                    onEnd: _onEnd,
                  ),
                  (_PinchRecognizer instance) {},
                ),
              },
              child: IgnorePointer(
                // Zoom actif : le child ignore les doigts → le recognizer
                // panne/zoome d'un seul geste (scrolls internes cédés).
                ignoring: _zoomed,
                child: GestureDetector(
                  // Double-tap : retour à la taille normale (uniquement
                  // zoomé — hors zoom, AUCUN recognizer supplémentaire pour
                  // ne pas retarder les taps du tableau).
                  onDoubleTap: _zoomed ? _reset : null,
                  child: Transform(
                    alignment: Alignment.topLeft,
                    transform: _value,
                    child: widget.child,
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
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Recognizer « pinch à deux doigts » :
//   • 1 doigt hors zoom : n'accepte JAMAIS l'arène → au sweep (pointer up
//     sans gagnant), le membre le plus PROFOND gagne = les tap/drag du
//     child → scroll et boutons du tableau fonctionnent à l'identique ;
//   • 2ᵉ doigt posé : resolve(accepted) immédiat sur TOUTES les arènes
//     suivies (avant tout déplacement) → le pinch démarre même posé sur un
//     scrollable interne ;
//   • 1 doigt PENDANT le zoom : accept au slop (kTouchSlop, comme les
//     scrollables — le plus profond reçoit le move en premier, donc gagne)
//     → panne le contenu agrandi.
// ═══════════════════════════════════════════════════════════════════════════
class _PinchRecognizer extends OneSequenceGestureRecognizer {
  _PinchRecognizer({
    required this.zoomed,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
  });

  /// Zoom déjà actif → le drag à un doigt panne (accept au slop).
  final bool Function() zoomed;
  final void Function(Offset globalFocal) onStart;
  final void Function(double scaleRatio, Offset globalFocal) onUpdate;
  final VoidCallback onEnd;

  final Map<int, Offset> _down = <int, Offset>{};
  final Map<int, Offset> _current = <int, Offset>{};
  bool _accepted = false;
  double _span = 0;

  Offset get _focal {
    final List<Offset> p = _current.values.toList();
    if (p.isEmpty) return Offset.zero;
    double dx = 0, dy = 0;
    for (final Offset o in p) {
      dx += o.dx;
      dy += o.dy;
    }
    return Offset(dx / p.length, dy / p.length);
  }

  double get _spanNow {
    final List<Offset> p = _current.values.toList();
    if (p.length < 2) return _span;
    return (p[0] - p[1]).distance;
  }

  void _accept() {
    if (_accepted) return;
    _accepted = true;
    resolve(GestureDisposition.accepted);
    _span = _spanNow;
    onStart(_focal);
  }

  @override
  void addPointer(PointerDownEvent event) {
    startTrackingPointer(event.pointer);
    _down[event.pointer] = event.position;
    _current[event.pointer] = event.position;
    // ⭐ 2ᵉ doigt posé → gain immédiat de toutes les arènes (avant tout
    //    déplacement) : le pinch l'emporte même au-dessus d'un scrollable.
    if (_current.length >= 2) _accept();
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent && _current.containsKey(event.pointer)) {
      _current[event.pointer] = event.position;
      if (!_accepted) {
        if (_current.length >= 2) {
          _accept();
        } else if (zoomed()) {
          final Offset start = _down[event.pointer] ?? event.position;
          if ((event.position - start).distance > kTouchSlop) _accept();
        }
      }
      if (_accepted) {
        final double span = _spanNow;
        final double ratio = _span > 0 ? span / _span : 1.0;
        _span = span;
        onUpdate(ratio, _focal);
      }
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _down.remove(event.pointer);
      _current.remove(event.pointer);
      if (_accepted && _current.isEmpty) {
        _accepted = false;
        onEnd();
      }
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  void acceptGesture(int pointer) {
    // Gagné via resolve() (déjà géré dans _accept) ou via l'arène.
    if (!_accepted && _current.length >= 2) _accept();
  }

  @override
  void rejectGesture(int pointer) {
    // Perdu pour CE pointeur (ex. : le scroll du child a gagné avant le 2ᵉ
    // doigt) — on le retire du suivi ; le pinch se poursuit sur le reste.
    _down.remove(pointer);
    _current.remove(pointer);
    _span = _spanNow;
    if (_accepted && _current.isEmpty) {
      _accepted = false;
      onEnd();
    }
    super.rejectGesture(pointer);
  }

  @override
  String get debugDescription => 'pinch to zoom table';
}
