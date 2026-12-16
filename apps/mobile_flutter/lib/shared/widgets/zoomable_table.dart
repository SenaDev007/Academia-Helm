import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

// ═══════════════════════════════════════════════════════════════════════════
// ZOOMABLE TABLE v2 — pinch-to-zoom LOCAL, 100% transparent au layout.
//
// Régression corrigée (retour promoteur 2026-12-17) : la v1 enveloppait le
// tableau dans un InteractiveViewer(constrained:false) — deux défauts
// structurels (vérifiés dans la source Flutter interactive_viewer.dart) :
//   1. constrained:false → l'enfant est posé sous OverflowBox(maxWidth:∞,
//      maxHeight:∞) → TOUT DataTable dessous reçoit des contraintes infinies
//      → exception de layout → ErrorWidget → PAGES BLANCHES (Mes classes,
//      relevés annuels, planification mensuelle, cahier journal, fiches…),
//      et un double ZoomableTable imbriqué faisait planter la fiche.
//   2. le GestureDetector onScale* d'IV installe un ScaleGestureRecognizer
//      qui ACCEPTE les drags à UN doigt → il gagne l'arène face aux
//      SingleChildScrollView internes même avec panEnabled:false → le scroll
//      vertical du tableau était mort et l'horizontal très lent.
//
// Solution v2 — AUCUN InteractiveViewer :
//   • layout : ClipRect → RawGestureDetector → IgnorePointer(ignoring: zoom)
//     → Transform(translate+offset, scale) → enfant. L'enfant reçoit LES
//     MÊMES contraintES que son parent direct (Transform est un proxy de
//     layout : à ×1 le rendu est bit-à-bit identique à l'ancien tableau) ;
//   • gestes : un recognizer MAISON (_TwoFingerScaleGestureRecognizer) qui
//     n'ACCEPTE l'arène que lorsqu'un DEUXIÈME doigt se pose → à ×1 un seul
//     doigt n'entre jamais en compétition → les scrolls verticaux et
//     horizontaux du tableau fonctionnent exactement comme avant (plus de
//     lenteur, plus de blocage) ; à 2 doigts l'arène est gagnée NET (les
//     drags en cours sont annulés proprement) et le TABLEAU zoome ;
//   • zoomé : l'enfant ignore les doigts (IgnorePointer) → 1 doigt PANNE le
//     tableau agrandi, pincer vers l'intérieur, double-taper ou le bouton
//     « Taille normale » ramène à ×1 ;
//   • le zoom global de l'application (hors tableaux) reste inchangé.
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
  // État de la transformation courante (×1, offset nul = rendu d'origine).
  double _scale = 1.0;
  Offset _offset = Offset.zero;

  bool get _zoomed => _scale > 1.01;

  // Session de pinch en cours (entre start et end du recognizer 2 doigts).
  bool _pinching = false;
  double _baseScale = 1.0;
  Offset _baseOffset = Offset.zero;
  Offset _baseFocal = Offset.zero;

  RenderBox? get _box {
    final RenderObject? ro = context.findRenderObject();
    return ro is RenderBox ? ro : null;
  }

  /// Taille de la zone zoomable = taille LAYOUT de l'enfant (non zoomée).
  Size get _size {
    final RenderBox? b = _box;
    if (b == null || !b.hasSize) return Size.zero;
    return b.size;
  }

  /// Garde le contenu zoomé dans les bornes : offset ∈ [V(1-s), 0].
  Offset _clampOffset(Offset o, double scale) {
    final Size v = _size;
    if (v.width <= 0 || v.height <= 0) return Offset.zero;
    final double minX = v.width * (1.0 - scale); // ≤ 0 dès que scale ≥ 1
    final double minY = v.height * (1.0 - scale);
    return Offset(
        o.dx.clamp(minX, 0.0).toDouble(), o.dy.clamp(minY, 0.0).toDouble());
  }

  Offset _toLocal(Offset global) {
    final RenderBox? b = _box;
    if (b != null && b.hasSize) return b.globalToLocal(global);
    return global;
  }

  void _onPinchStart(ScaleStartDetails details) {
    _pinching = true;
    _baseScale = _scale;
    _baseOffset = _offset;
    _baseFocal = _toLocal(details.focalPoint);
  }

  void _onPinchUpdate(ScaleUpdateDetails details) {
    if (!_pinching) return;
    final Offset focal = _toLocal(details.focalPoint);
    final double scale =
        (_baseScale * details.scale).clamp(1.0, widget.maxScale).toDouble();
    // Point du contenu sous les doigts au démarrage : c = (f0 - o0) / s0.
    // Le garder fixe sous le foyer courant : o = f - c × s.
    final Offset content =
        (_baseFocal - _baseOffset) / _baseScale;
    final Offset offset = _clampOffset(focal - content * scale, scale);
    setState(() {
      _scale = scale;
      _offset = offset;
    });
  }

  void _onPinchEnd(ScaleEndDetails details) {
    _pinching = false;
    if (_scale <= 1.02) {
      _reset();
    } else {
      // Rester zoomé : IgnorePointer + pan + pastille déjà reflétés par le
      // dernier setState d'update. Pas d'action supplémentaire.
    }
  }

  void _reset() {
    setState(() {
      _scale = 1.0;
      _offset = Offset.zero;
    });
  }

  void _onPanStart(DragStartDetails details) {}

  void _onPanUpdate(DragUpdateDetails details) {
    if (!_zoomed || _pinching) return;
    setState(() {
      _offset = _clampOffset(_offset + details.delta, _scale);
    });
  }

  void _onPanEnd(DragEndDetails details) {}

  @override
  Widget build(BuildContext context) {
    final Widget transformed = Transform(
      alignment: Alignment.topLeft,
      transform: Matrix4.identity()
        ..translate(_offset.dx, _offset.dy)
        ..scale(_scale),
      child: widget.child,
    );

    return Stack(
      clipBehavior: Clip.hardEdge,
      children: <Widget>[
        Padding(
          padding: widget.padding,
          child: ClipRect(
            child: RawGestureDetector(
              // Translucide : capte les doigts même sur les interstices du
              // tableau SANS empêcher l'enfant (à ×1) ni les ancêtres
              // (scrolls de page) d'être touchés.
              behavior: HitTestBehavior.translucent,
              gestures: <Type, GestureRecognizerFactory>{
                // Pinch : n'accepte qu'à partir de 2 doigts → zéro
                // interférence avec le scroll à 1 doigt.
                _TwoFingerScaleGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<
                        _TwoFingerScaleGestureRecognizer>(
                  () => _TwoFingerScaleGestureRecognizer(
                    debugOwner: this,
                    onStart: _onPinchStart,
                    onUpdate: _onPinchUpdate,
                    onEnd: _onPinchEnd,
                  ),
                  (_TwoFingerScaleGestureRecognizer instance) {},
                ),
                // Zoomé : 1 doigt = pan du tableau agrandi (l'enfant ignore
                // les pointeurs → aucune compétition).
                if (_zoomed)
                  PanGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<
                          PanGestureRecognizer>(
                    () => PanGestureRecognizer(debugOwner: this),
                    (PanGestureRecognizer instance) {
                      instance.onStart = _onPanStart;
                      instance.onUpdate = _onPanUpdate;
                      instance.onEnd = _onPanEnd;
                    },
                  ),
                // Zoomé : double-tap = retour à la taille normale.
                if (_zoomed)
                  DoubleTapGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<
                          DoubleTapGestureRecognizer>(
                    () => DoubleTapGestureRecognizer(debugOwner: this),
                    (DoubleTapGestureRecognizer instance) {
                      instance.onDoubleTap = _reset;
                    },
                  ),
              },
              child: IgnorePointer(
                // Zoom actif : l'enfant ignore les doigts → le pan/zoom d'UN
                // doigt pilote le tableau agrandi (les scrolls internes
                // cèdent volontairement le geste).
                ignoring: _zoomed,
                child: transformed,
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
                  padding: EdgeInsets.symmetric(horizontal: 10, vertical: 5),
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
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// RECOGNIZER « 2 DOIGTS UNIQUEMENT » — le cœur de la correction.
//
// Un recognizer standard (scale/pan) accepte l'arène dès qu'un doigt bouge →
// il vole le geste aux SingleChildScrollView internes. Celui-ci ne devient
// JAMAIS candidat tant qu'un seul doigt est posé :
//   • 1 doigt  → jamais accepté → l'arène est balayée au relâchement en
//     faveur du scroll interne (comportement d'origine, identique) ;
//   • 2e doigt → ACCEPTATION IMMÉDIATE des deux arènes → le tableau zoome
//     et les drags de scroll en cours sont annulés proprement (aucune
//     course scroll↔zoom, aucune lenteur).
// ═══════════════════════════════════════════════════════════════════════════

class _TwoFingerScaleGestureRecognizer extends OneSequenceGestureRecognizer {
  _TwoFingerScaleGestureRecognizer({
    required Object debugOwner,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
  }) : super(debugOwner: debugOwner);

  final GestureScaleStartCallback onStart;
  final GestureScaleUpdateCallback onUpdate;
  final GestureScaleEndCallback onEnd;

  final Map<int, Offset> _pointers = <int, Offset>{};
  final Set<int> _accepted = <int>{};
  bool _active = false;
  double _startSpan = 0.0;

  Offset get _focal {
    double x = 0, y = 0;
    for (final Offset o in _pointers.values) {
      x += o.dx;
      y += o.dy;
    }
    return _pointers.isEmpty
        ? Offset.zero
        : Offset(x / _pointers.length, y / _pointers.length);
  }

  double get _span {
    if (_pointers.length < 2) return 0;
    final List<Offset> pts = _pointers.values.toList();
    return (pts[0] - pts[1]).distance;
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    startTrackingPointer(event.pointer, event.transform);
    _pointers[event.pointer] = event.position;
    // Deuxième doigt → prise de contrôle immédiate des arènes.
    if (!_active && _pointers.length >= 2) {
      _active = true;
      _startSpan = _span;
      for (final int pointer in _pointers.keys) {
        _accepted.add(pointer);
        resolvePointer(pointer, GestureDisposition.accepted);
      }
      onStart(ScaleStartDetails(
        focalPoint: _focal,
        localFocalPoint: _focal,
        pointerCount: _pointers.length,
      ));
    }
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent && _pointers.containsKey(event.pointer)) {
      _pointers[event.pointer] = event.position;
      if (_active) {
        final double scale =
            _startSpan > 0 ? (_span / _startSpan) : 1.0;
        onUpdate(ScaleUpdateDetails(
          focalPoint: _focal,
          localFocalPoint: _focal,
          scale: scale,
          pointerCount: _pointers.length,
        ));
      }
      return;
    }
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      _pointers.remove(event.pointer);
      _accepted.remove(event.pointer);
      // Moins de 2 doigts → fin du pinch ; le doigt restant rend son arène
      // au scroll interne (rejet explicite) pour reprendre sans à-coup.
      if (_active && _pointers.length < 2) {
        _active = false;
        onEnd(ScaleEndDetails(pointerCount: _pointers.length));
        for (final int pointer in _pointers.keys) {
          resolvePointer(pointer, GestureDisposition.rejected);
        }
      }
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    // Doigt isolé jamais devenu pinch → libérer l'arène (le balayage du
    // framework donnera le geste au scroll interne, comme sans le wrapper).
    if (!_accepted.contains(pointer)) {
      resolvePointer(pointer, GestureDisposition.rejected);
    }
  }

  @override
  void dispose() {
    _pointers.clear();
    _accepted.clear();
    _active = false;
    super.dispose();
  }

  @override
  String get debugDescription => 'two finger scale';
}
