import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/helm_palette.dart';

/// Saisie d'un code OTP à 6 chiffres en 6 CASES séparées — même ergonomie
/// que les modales OTP du web (`otp-input` LoginPage) : navigation auto par
/// focus (backspace recule), collage du code complet, validation auto dès
/// que les 6 chiffres sont saisis.
class OtpCodeBoxes extends StatefulWidget {
  const OtpCodeBoxes({
    super.key,
    required this.controller,
    this.onCompleted,
    this.autofocus = true,
    this.enabled = true,
    this.error = false,
    this.boxCount = 6,
  });

  /// Contrôleur partagé — le widget y écrit le code complet (6 chiffres).
  final TextEditingController controller;
  final ValueChanged<String>? onCompleted;
  final bool autofocus;
  final bool enabled;
  final bool error;
  final int boxCount;

  @override
  State<OtpCodeBoxes> createState() => _OtpCodeBoxesState();
}

class _OtpCodeBoxesState extends State<OtpCodeBoxes> {
  late final List<TextEditingController> _boxCtrls;
  late final List<FocusNode> _focusNodes;

  @override
  void initState() {
    super.initState();
    _boxCtrls = List<TextEditingController>.generate(
      widget.boxCount,
      (_) => TextEditingController(),
    );
    _focusNodes = List<FocusNode>.generate(widget.boxCount, (_) => FocusNode());
    // Pré-remplissage si le contrôleur externe a déjà un code.
    final String initial = widget.controller.text.replaceAll(RegExp(r'\D'), '');
    for (int i = 0; i < widget.boxCount && i < initial.length; i++) {
      _boxCtrls[i].text = initial[i];
    }
    // ⭐ Synchronisation inverse : si le code externe est modifié/vidé de
    //    l'extérieur (ex. clear() après un succès), les cases suivent.
    widget.controller.addListener(_onExternalChange);
  }

  void _onExternalChange() {
    final String external = widget.controller.text.replaceAll(RegExp(r'\D'), '');
    final String current = _boxCtrls.map((TextEditingController c) => c.text).join();
    if (external == current) return;
    for (int i = 0; i < widget.boxCount; i++) {
      _boxCtrls[i].text = i < external.length ? external[i] : '';
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onExternalChange);
    for (final TextEditingController c in _boxCtrls) {
      c.dispose();
    }
    for (final FocusNode f in _focusNodes) {
      f.dispose();
    }
    super.dispose();
  }

  void _syncExternal() {
    final StringBuffer sb = StringBuffer();
    for (final TextEditingController c in _boxCtrls) {
      sb.write(c.text);
    }
    widget.controller.text = sb.toString();
  }

  void _handleChange(int index, String value) {
    // Collage d'un code complet (long-press coller sur une case).
    final String digits = value.replaceAll(RegExp(r'\D'), '');
    if (digits.length > 1) {
      for (int i = 0; i < widget.boxCount; i++) {
        _boxCtrls[i].text = i < digits.length ? digits[i] : '';
      }
      _syncExternal();
      final int filled = digits.length.clamp(0, widget.boxCount);
      if (filled == widget.boxCount) {
        _focusNodes[widget.boxCount - 1].unfocus();
        widget.onCompleted?.call(widget.controller.text);
      } else {
        _focusNodes[filled].requestFocus();
      }
      setState(() {});
      return;
    }

    _boxCtrls[index].text = digits.isEmpty ? '' : digits.substring(0, 1);
    _syncExternal();

    if (digits.isNotEmpty && index < widget.boxCount - 1) {
      _focusNodes[index + 1].requestFocus();
    }
    final bool complete =
        _boxCtrls.every((TextEditingController c) => c.text.isNotEmpty);
    if (complete) {
      _focusNodes[widget.boxCount - 1].unfocus();
      widget.onCompleted?.call(widget.controller.text);
    }
    setState(() {});
  }

  void _handleBackspace(int index) {
    if (_boxCtrls[index].text.isEmpty && index > 0) {
      _boxCtrls[index - 1].clear();
      _syncExternal();
      _focusNodes[index - 1].requestFocus();
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: List<Widget>.generate(widget.boxCount, (int i) {
        final bool filled = _boxCtrls[i].text.isNotEmpty;
        return Expanded(
          child: Container(
            margin: EdgeInsets.only(
              right: i == widget.boxCount - 1 ? 0 : 8,
            ),
            child: TextField(
              controller: _boxCtrls[i],
              focusNode: _focusNodes[i],
              enabled: widget.enabled,
              autofocus: widget.autofocus && i == 0,
              maxLength: 1,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              inputFormatters: <TextInputFormatter>[
                FilteringTextInputFormatter.digitsOnly,
              ],
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: widget.error
                    ? HelmPalette.crimson600
                    : HelmPalette.navy900,
              ),
              decoration: InputDecoration(
                counterText: '',
                filled: true,
                fillColor: filled
                    ? HelmPalette.navySite.withValues(alpha: 0.04)
                    : Colors.white,
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: HelmPalette.borderInput),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(
                    color: widget.error
                        ? HelmPalette.crimson500
                        : filled
                            ? HelmPalette.navySite.withValues(alpha: 0.45)
                            : HelmPalette.borderInput,
                    width: widget.error || filled ? 1.6 : 1,
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(
                    color: widget.error
                        ? HelmPalette.crimson500
                        : HelmPalette.navySite,
                    width: 1.8,
                  ),
                ),
              ),
              onChanged: (String v) => _handleChange(i, v),
              onTap: () => _boxCtrls[i].selection =
                  TextSelection.collapsed(offset: _boxCtrls[i].text.length),
            ),
          ),
        );
      }),
    );
  }
}

/// « G » multicolore du logo Google (dessiné en CustomPaint — aucune
/// dépendance d'asset, même rendu que le bouton Google du web).
class GoogleGlyph extends StatelessWidget {
  const GoogleGlyph({super.key, this.size = 18});

  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _GoogleGlyphPainter(),
    );
  }
}

class _GoogleGlyphPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final double s = size.width;
    final Paint paint = Paint()..style = PaintingStyle.stroke;
    final double stroke = s * 0.155;
    paint.strokeWidth = stroke;
    final double r = (s - stroke) / 2;
    final Offset c = Offset(s / 2, s / 2);
    final Rect arcRect = Rect.fromCircle(center: c, radius: r);

    // Bleu (barre droite du G)
    paint.color = const Color(0xFF4285F4);
    canvas.drawArc(arcRect, -0.45, 1.35, false, paint);
    // Vert (bas)
    paint.color = const Color(0xFF34A853);
    canvas.drawArc(arcRect, 1.0, 1.25, false, paint);
    // Jaune (gauche bas)
    paint.color = const Color(0xFFFBBC05);
    canvas.drawArc(arcRect, 2.35, 0.85, false, paint);
    // Rouge (haut gauche)
    paint.color = const Color(0xFFEA4335);
    canvas.drawArc(arcRect, 3.35, 0.62, false, paint);
    // Barre horizontale bleue du G
    paint.color = const Color(0xFF4285F4);
    canvas.drawLine(
      Offset(c.dx + r * 0.12, c.dy),
      Offset(c.dx + r, c.dy),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
