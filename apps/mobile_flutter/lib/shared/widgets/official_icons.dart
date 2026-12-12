import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

// ═══════════════════════════════════════════════════════════════════════════
// ICONES OFFICIELLES — WhatsApp, Gmail, SMS, Helm Connect.
//
// Miroir EXACT de `src/components/finance/OfficialIcons.tsx` (web) : mêmes
// chemins SVG, mêmes couleurs (#25D366 WhatsApp, multicolore Gmail, #1A73E8
// SMS, dégradé bleu Helm Connect). Rendus via flutter_svg — net sur tous
// écrans, aucune dépendance externe.
//
// Usage :
//   OfficialIcons.whatsapp(size: 16)
//   OfficialIcons.whatsapp(size: 16, fill: Colors.white)  // sur fond vert
// ═══════════════════════════════════════════════════════════════════════════

class OfficialIcons {
  const OfficialIcons._();

  /// Logo officiel WhatsApp (vert #25D366, téléphone stylisé).
  /// [fill] permet d'inverser la couleur (blanc) sur un bouton à fond vert.
  static Widget whatsapp({double size = 16, Color fill = const Color(0xFF25D366)}) {
    final String hex = fill.value.toRadixString(16).padLeft(8, '0').substring(2);
    return SvgPicture.string(
      _whatsappPath + ' fill="#$hex"/></svg>',
      width: size,
      height: size,
    );
  }

  /// Logo officiel Gmail (enveloppe multicolore bleu/rouge/vert/jaune).
  static Widget gmail({double size = 16}) {
    return SvgPicture.string(_gmailSvg, width: size, height: size);
  }

  /// Icône SMS officielle web (bulle bleue + points blancs).
  static Widget sms({double size = 16}) {
    return SvgPicture.string(_smsSvg, width: size, height: size);
  }

  /// Icône Helm Connect (bulle bleue dégradée + points — même design que SMS).
  static Widget helmConnect({double size = 16}) {
    return SvgPicture.string(_helmConnectSvg, width: size, height: size);
  }
}

/// Chemin du logo WhatsApp — identique au `<path d="…">` de OfficialIcons.tsx.
const String _whatsappPath =
    '<svg viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg">'
    '<path d="M17.472 14.382c-.297-.149-1.758-.867-2.03-.967-.273-.099-.471-.148-.67.15-.197.297-.767.966-.94 1.164-.173.199-.347.223-.644.075-.297-.15-1.255-.463-2.39-1.475-.883-.788-1.48-1.761-1.653-2.059-.173-.297-.018-.458.13-.606.134-.133.298-.347.446-.52.149-.174.198-.298.298-.497.099-.198.05-.371-.025-.52-.075-.149-.669-1.612-.916-2.207-.242-.579-.487-.5-.669-.51-.173-.008-.371-.01-.57-.01-.198 0-.52.074-.792.372-.272.297-1.04 1.016-1.04 2.479 0 1.462 1.065 2.875 1.213 3.074.149.198 2.096 3.2 5.077 4.487.709.306 1.262.489 1.694.625.712.227 1.36.195 1.871.118.571-.085 1.758-.719 2.006-1.413.248-.694.248-1.289.173-1.413-.074-.124-.272-.198-.57-.347m-5.421 7.403h-.004a9.87 9.87 0 01-5.031-1.378l-.361-.214-3.741.982.998-3.648-.235-.374a9.86 9.86 0 01-1.51-5.26c.001-5.45 4.436-9.884 9.888-9.884 2.64 0 5.122 1.03 6.988 2.898a9.825 9.825 0 012.893 6.994c-.003 5.45-4.437 9.884-9.885 9.884m8.413-18.297A11.815 11.815 0 0012.05 0C5.495 0 .16 5.335.157 11.892c0 2.096.547 4.142 1.588 5.945L.057 24l6.305-1.654a11.882 11.882 0 005.683 1.448h.005c6.554 0 11.89-5.335 11.893-11.893A11.821 11.821 0 0020.885 3.488"';

const String _gmailSvg = '<svg viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">'
    '<path d="M4.847 22h3.665v-9.5L2 7.625V19.5C2 20.881 3.119 22 4.847 22z" fill="#4285F4"/>'
    '<path d="M15.488 22h3.665C20.881 22 22 20.881 22 19.5V7.625L15.488 12.5z" fill="#34A853"/>'
    '<path d="M15.488 4.5v8l6.512-4.875V5.75C22 2.854 18.692 1.229 16.335 3z" fill="#FBBC04"/>'
    '<path d="M8.512 12.5v-8L12 7.625 15.488 4.5v8L12 12.5z" fill="#C5221F"/>'
    '<path d="M2 5.75v2.375L8.512 12.5v-8L7.665 3C5.303 1.229 2 2.854 2 5.75z" fill="#4285F4"/>'
    '</svg>';

const String _smsSvg = '<svg viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg">'
    '<path d="M12 2C6.477 2 2 5.94 2 10.5c0 2.523 1.4 4.768 3.6 6.268V21l3.5-2.1c.93.234 1.91.35 2.9.35 5.523 0 10-3.94 10-8.75S17.523 2 12 2z" fill="#1A73E8"/>'
    '<circle cx="7" cy="10.5" r="1.2" fill="white"/>'
    '<circle cx="12" cy="10.5" r="1.2" fill="white"/>'
    '<circle cx="17" cy="10.5" r="1.2" fill="white"/>'
    '</svg>';

const String _helmConnectSvg =
    '<svg viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg">'
    '<defs><linearGradient id="helmConnectGrad" x1="0" y1="0" x2="1" y2="1">'
    '<stop offset="0" stop-color="#0958D9"/><stop offset="1" stop-color="#1677FF"/>'
    '</linearGradient></defs>'
    '<path d="M12 2C6.477 2 2 5.94 2 10.5c0 2.523 1.4 4.768 3.6 6.268V21l3.5-2.1c.93.234 1.91.35 2.9.35 5.523 0 10-3.94 10-8.75S17.523 2 12 2z" fill="url(#helmConnectGrad)"/>'
    '<circle cx="7" cy="10.5" r="1.2" fill="white"/>'
    '<circle cx="12" cy="10.5" r="1.2" fill="white"/>'
    '<circle cx="17" cy="10.5" r="1.2" fill="white"/>'
    '</svg>';
