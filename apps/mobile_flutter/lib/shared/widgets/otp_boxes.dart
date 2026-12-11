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

/// ⭐ 2026-12-11 — VRAI LOGO GOOGLE OFFICIEL (retour direction : « le logo
///    de Google que tu as mis sur le bouton Continuer avec Google, ce n'est
///    pas le vrai logo officiel de Google »). L'ancienne version dessinait
///    des ARCS trait approximation du G ; désormais les 4 SEGMENTS
///    OFFICIELS (rouge #EA4335, bleu #4285F4, jaune #FBBC05, vert #34A853)
///    sont tracés en paths REMPLIS — coordonnées exactes du SVG de marque
///    Google (viewBox 48×48, vérifiées par rendu pixel), mises à l'échelle
///    sur la taille du widget. Aucune dépendance d'asset, rendu identique
///    au bouton Google du web.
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
    // Viewbox officiel 48×48 → mise à l'échelle sur la taille du widget.
    final double s = size.width;
    if (s <= 0) return;
    final double scale = s / 48;
    canvas.save();
    canvas.scale(scale);

    final Paint paint = Paint()..style = PaintingStyle.fill;

    // Rouge — arc supérieur (de 24,9.5 autour du haut jusqu'à 2.56,13.22).
    final Path red = Path()
      ..moveTo(24, 9.5)
      ..cubicTo(27.54, 9.5, 30.71, 10.72, 33.21, 13.1)
      ..lineTo(40.06, 6.25)
      ..cubicTo(35.9, 2.38, 30.47, 0, 24, 0)
      ..cubicTo(14.62, 0, 6.51, 5.38, 2.56, 13.22)
      ..lineTo(10.54, 19.41)
      ..cubicTo(12.43, 13.72, 17.74, 9.5, 24, 9.5)
      ..close();
    paint.color = const Color(0xFFEA4335);
    canvas.drawPath(red, paint);

    // Bleu — segment droit + barre horizontale du G.
    final Path blue = Path()
      ..moveTo(46.98, 24.55)
      ..cubicTo(46.98, 22.98, 46.83, 21.46, 46.6, 20)
      ..lineTo(24, 20)
      ..lineTo(24, 29.02)
      ..lineTo(36.94, 29.02)
      ..cubicTo(36.36, 31.98, 34.68, 34.5, 32.16, 36.2)
      ..lineTo(39.89, 42.2)
      ..cubicTo(44.4, 38.02, 46.98, 31.84, 46.98, 24.55)
      ..close();
    paint.color = const Color(0xFF4285F4);
    canvas.drawPath(blue, paint);

    // Jaune — segment gauche.
    final Path yellow = Path()
      ..moveTo(10.53, 28.59)
      ..cubicTo(10.05, 27.14, 9.77, 25.6, 9.77, 24)
      ..cubicTo(9.77, 22.4, 10.04, 20.86, 10.53, 19.41)
      ..lineTo(2.55, 13.22)
      ..cubicTo(0.92, 16.46, 0, 20.12, 0, 24)
      ..cubicTo(0, 27.88, 0.92, 31.54, 2.56, 34.78)
      ..lineTo(10.53, 28.59)
      ..close();
    paint.color = const Color(0xFFFBBC05);
    canvas.drawPath(yellow, paint);

    // Vert — segment inférieur.
    final Path green = Path()
      ..moveTo(24, 48)
      ..cubicTo(30.48, 48, 35.93, 45.87, 39.89, 42.19)
      ..lineTo(32.16, 36.19)
      ..cubicTo(30.01, 37.64, 27.24, 38.49, 24, 38.49)
      ..cubicTo(17.74, 38.49, 12.43, 34.27, 10.53, 28.58)
      ..lineTo(2.55, 34.77)
      ..cubicTo(6.51, 42.62, 14.62, 48, 24, 48)
      ..close();
    paint.color = const Color(0xFF34A853);
    canvas.drawPath(green, paint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
