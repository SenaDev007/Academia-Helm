import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:academia_helm/core/theme/helm_palette.dart';

void main() {
  test('Palette Helm — valeurs institutionnelles', () {
    expect(HelmPalette.navy900, const Color(0xFF0A2A5E));
    expect(HelmPalette.gold500, const Color(0xFFF2C94C));
    expect(HelmPalette.navySite, const Color(0xFF0B2F73));
    expect(HelmPalette.goldSite, const Color(0xFFF5B335));
  });
}
