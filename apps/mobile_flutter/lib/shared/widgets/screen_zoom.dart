import 'package:flutter/material.dart';

// ═══════════════════════════════════════════════════════════════════════════
// ⭐ 2026-12-15 — ZOOM ÉCRAN GLOBAL (demande promoteur : « dans toute
// l'application mobile, il faut que le zoom travaille pour que l'utilisateur
// puisse zoomer sur les pages — onglets, modules, sous-onglets, tableaux,
// documents de visualisation »).
//
// Enveloppe InteractiveViewer branchée au niveau du builder MaterialApp
// (app.dart) : TOUTE l'application devient zoomable, y compris les
// dialogues/documents plein écran.
//
// Comportement :
//   • pincement à deux doigts → agrandit tout l'écran (×1 à ×3,5) ;
//   • tant que le zoom est actif (>×1), le déplacement à UN doigt panne la
//     vue (les ListViews internes cèdent le geste — on est en mode « lecture
//     agrandie ») ;
//   • à l'échelle ×1, le pan est DÉSACTIVÉ : le défilement vertical des
//     ListViews internes fonctionne normalement (aucun conflit de gestes) ;
//   • double-tap → retour instantané à la taille normale.
// ═══════════════════════════════════════════════════════════════════════════

class ScreenZoom extends StatefulWidget {
  const ScreenZoom({super.key, required this.child});

  final Widget child;

  @override
  State<ScreenZoom> createState() => _ScreenZoomState();
}

class _ScreenZoomState extends State<ScreenZoom> {
  final TransformationController _ctrl = TransformationController();

  /// Zoom actif (>×1) → pan à un doigt autorisé, scroll interne cédé.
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

  @override
  Widget build(BuildContext context) {
    return InteractiveViewer(
      transformationController: _ctrl,
      minScale: 1.0,
      maxScale: 3.5,
      // ⭐ À l'échelle ×1 : pan désactivé → les ListViews/scrolls internes
      //    reçoivent le geste à un doigt (comportement inchangé). Une fois
      //    zoomé : pan à un doigt pour lire les zones agrandies.
      panEnabled: _zoomed,
      scaleEnabled: true,
      constrained: true,
      alignment: Alignment.topCenter,
      clipBehavior: Clip.hardEdge,
      child: GestureDetector(
        // Double-tap : retour à la taille normale (sortie de zoom rapide).
        onDoubleTap: () {
          _ctrl.value = Matrix4.identity();
        },
        child: widget.child,
      ),
    );
  }
}
