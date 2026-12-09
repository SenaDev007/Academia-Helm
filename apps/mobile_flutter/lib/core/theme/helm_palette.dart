import 'package:flutter/material.dart';

/// Palette institutionnelle Academia Helm — copie exacte des tokens web.
///
/// Règle d'or (design system web) : « La couleur n'est jamais décorative.
/// Elle est hiérarchique, fonctionnelle et rare. »
/// Distribution stricte : 60 % Bleu / 25 % Blanc-Cloud / 10 % Graphite /
/// ≤ 5 % Gold-Crimson.
class HelmPalette {
  HelmPalette._();

  // ── Bleus institutionnels (app) ──
  static const Color navy900 = Color(0xFF0A2A5E);
  static const Color navy800 = Color(0xFF0D3B85);
  static const Color navy700 = Color(0xFF114FC4);
  static const Color navy600 = Color(0xFF1C6FE8);
  static const Color blue500 = Color(0xFF3B82F6);
  static const Color blue400 = Color(0xFF60A5FA); // token web manquant — aligné
  static const Color blue300 = Color(0xFF93C5FD);

  // ── Ors (accents rares) ──
  static const Color gold600 = Color(0xFFCFA63A);
  static const Color gold500 = Color(0xFFF2C94C);
  static const Color gold400 = Color(0xFFFFE08A);

  /// Or legacy du web (`helm.gold` #F5A623 — logo, CTA historiques).
  static const Color goldHelm = Color(0xFFF5A623);

  // ── Neutres ──
  static const Color cloud = Color(0xFFF7F9FC);
  static const Color mist = Color(0xFFEEF2F8);
  static const Color graphite900 = Color(0xFF0F172A);
  static const Color graphite700 = Color(0xFF334155);
  static const Color graphite500 = Color(0xFF64748B);
  static const Color borderLight = Color(0xFFE2E8F0);
  static const Color borderInput = Color(0xFFCBD5E1);

  // ── Sémantiques ──
  static const Color crimson600 = Color(0xFFB91C1C);
  static const Color crimson500 = Color(0xFFDC2626);
  static const Color emerald = Color(0xFF10B981);
  static const Color emeraldDeep = Color(0xFF16A34A);
  static const Color amber = Color(0xFFF59E0B);

  /// Texte or foncé (badges « année scolaire », badges « À venir ») —
  /// dérivé du gold-600, utilisé partout sur fond gold 13 %.
  static const Color goldText = Color(0xFF9A6E00);

  // ── Site public / portails (palette « Helm exclusive ») ──
  static const Color navySite = Color(0xFF0B2F73);
  static const Color blueSite = Color(0xFF1D4FA5);
  static const Color goldSite = Color(0xFFF5B335);
  static const Color goldSiteHover = Color(0xFFF7C359);
  static const Color navyLegacy = Color(0xFF0D1F6E);
  static const Color navyDeep = Color(0xFF071D4A);

  // ── Dégradés emblématiques (copiés du CSS web) ──
  static const LinearGradient brandGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [navySite, blueSite],
  );

  /// Carte héro login web : `linear-gradient(155deg, #0b2f73 0%, #1d4fa5 100%)`.
  static const LinearGradient heroCardGradient = LinearGradient(
    begin: Alignment(-0.6, -1.0),
    end: Alignment(0.6, 1.0),
    colors: [navySite, blueSite],
  );

  /// Fond page login web : `linear-gradient(135deg, #f0f4ff, #e8edf7 50%, #f5f0ff)`.
  static const LinearGradient loginBackdrop = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFF0F4FF), Color(0xFFE8EDF7), Color(0xFFF5F0FF)],
    stops: [0.0, 0.5, 1.0],
  );

  /// CTA or officiel : fond gold-500→gold-600, texte navy-900.
  static const LinearGradient goldCta = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [gold500, gold600],
  );

  /// Ombre douce signature des cartes (web : `0 1px 2px rgba(15,23,42,.04)`).
  static List<BoxShadow> get cardShadow => [
        BoxShadow(
          color: const Color(0xFF0F172A).withValues(alpha: 0.06),
          blurRadius: 10,
          offset: const Offset(0, 2),
        ),
      ];

  /// Ombre des cartes actives (web : `0 0 0 2px #f5b33540, 0 4px 12px #0b2f7310`).
  static List<BoxShadow> get activeCardShadow => [
        BoxShadow(
          color: goldSite.withValues(alpha: 0.25),
          blurRadius: 0,
          spreadRadius: 2,
        ),
        BoxShadow(
          color: navySite.withValues(alpha: 0.10),
          blurRadius: 12,
          offset: const Offset(0, 4),
        ),
      ];

  /// Parse un hex web (#RRGGBB ou #RRGGBBAA) en [Color] — tolérant aux erreurs.
  static Color parseHex(String? hex, Color fallback) {
    if (hex == null || hex.isEmpty) return fallback;
    var value = hex.trim().replaceFirst('#', '');
    if (value.length == 6) value = 'FF$value';
    if (value.length != 8) return fallback;
    final int? parsed = int.tryParse(value, radix: 16);
    return parsed == null ? fallback : Color(parsed);
  }
}

/// Rayons officiels de l'app mobile — ALIGNÉS SUR LE WEB (tailwind.config.js :
/// `subtle` 6 px boutons/inputs, `card` 8 px, `modal` 12 px ; chips 4 px).
/// TOUT nouveau code doit passer par ces tokens.
class HelmRadius {
  HelmRadius._();

  /// Puces, mini-badges, segments internes d'une carte (web `rounded` 4 px).
  static const double chip = 4;

  /// Champs de saisie, boutons compacts, tuiles de liste (web `subtle` 6 px).
  static const double field = 6;

  /// Boutons CTA (hauteur 48), entrées larges (web `subtle` 6 px).
  static const double button = 6;

  /// Cartes standard (HelmCard), panneaux, tableaux (web `card` 8 px).
  static const double card = 8;

  /// Dialogues et menus (web `modal` 12 px).
  static const double dialog = 12;

  /// Bottom sheets plein écran partiel (variante mobile, esthétique iOS).
  static const double sheet = 16;

  /// Pills entièrement arrondies (badges ronds, avatars de statut).
  static const double pill = 999;
}
