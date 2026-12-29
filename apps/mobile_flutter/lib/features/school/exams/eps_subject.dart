// ═══════════════════════════════════════════════════════════════════════════
// ⭐ 2026-12-29 — Étape « Santé & Sport » : matière EPS + aptitude sportive.
// ═══════════════════════════════════════════════════════════════════════════
// À l'inscription/admission, l'élève est déclaré APTE ou INAPTE aux
// activités sportives (EPS). Un élève INAPTE :
//   - ne peut PAS recevoir de note en EPS (cellule « INAPTE » rouge, non
//     saisissable : saisie des notes, rattrapage, registre) ;
//   - a son EPS EXCLUE de ses moyennes/totaux/rangs/bulletins (même pattern
//     que `if (g.isAbsent) continue;`, appliqué partout côté mobile).
//
// IDENTIFICATION DE LA MATIÈRE EPS — le code est seedé côté backend
// (EPS-09 primaire / EPS-10 secondaire) mais le nom/code restent ÉDITABLES
// par l'école → matcher tolérant code / abbreviation / nom normalisé.
//
// ⚠️ NE JAMAIS matcher « Physique » seul : « Physique Chimie et Technologie »
//    (PCT-08) est une matière SCIENTIFIQUE, jamais l'EPS.
// Aucune dépendance externe : normalisation locale (accents via runes).
// ═══════════════════════════════════════════════════════════════════════════

/// Supprime les accents français courants (sans package externe) —
/// mapping runes : 'é'→'E', 'è'→'E', 'ê'→'E', 'à'→'A', 'ç'→'C', etc.
/// Les caractères combinants (U+0300–U+036F, forme NFD) sont retirés.
String _stripAccents(String input) {
  const Map<int, String> replacements = <int, String>{
    0x00C0: 'A', 0x00C1: 'A', 0x00C2: 'A', 0x00C3: 'A', 0x00C4: 'A', 0x00C5: 'A', // À Á Â Ã Ä Å
    0x00E0: 'A', 0x00E1: 'A', 0x00E2: 'A', 0x00E3: 'A', 0x00E4: 'A', 0x00E5: 'A', // à á â ã ä å
    0x00C7: 'C', 0x00E7: 'C', // Ç ç
    0x00C8: 'E', 0x00C9: 'E', 0x00CA: 'E', 0x00CB: 'E', // È É Ê Ë
    0x00E8: 'E', 0x00E9: 'E', 0x00EA: 'E', 0x00EB: 'E', // è é ê ë
    0x00CC: 'I', 0x00CD: 'I', 0x00CE: 'I', 0x00CF: 'I', // Ì Í Î Ï
    0x00EC: 'I', 0x00ED: 'I', 0x00EE: 'I', 0x00EF: 'I', // ì í î ï
    0x00D1: 'N', 0x00F1: 'N', // Ñ ñ
    0x00D2: 'O', 0x00D3: 'O', 0x00D4: 'O', 0x00D5: 'O', 0x00D6: 'O', // Ò Ó Ô Õ Ö
    0x00F2: 'O', 0x00F3: 'O', 0x00F4: 'O', 0x00F5: 'O', 0x00F6: 'O', // ò ó ô õ ö
    0x0152: 'OE', 0x0153: 'OE', // Œ œ
    0x00D9: 'U', 0x00DA: 'U', 0x00DB: 'U', 0x00DC: 'U', // Ù Ú Û Ü
    0x00F9: 'U', 0x00FA: 'U', 0x00FB: 'U', 0x00FC: 'U', // ù ú û ü
    0x00DF: 'SS', // ß
    0x00FD: 'Y', 0x00FF: 'Y', 0x0178: 'Y', // ý ÿ Ÿ
  };
  final StringBuffer out = StringBuffer();
  for (final int rune in input.runes) {
    if (rune >= 0x0300 && rune <= 0x036F) continue; // diacritiques combinants
    final String? mapped = replacements[rune];
    out.write(mapped ?? String.fromCharCode(rune));
  }
  return out.toString();
}

/// Normalise une chaîne : accents supprimés + majuscules + espaces réduits.
/// (miroir de normalizeName du service backend eps-subject.util.ts).
String _norm(String? value) {
  final String s = value ?? '';
  if (s.isEmpty) return '';
  return _stripAccents(s).toUpperCase().replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Détermine si une matière est l'Éducation Physique et Sportive (EPS).
/// Matche par :
///   • code commençant par « EPS » (EPS-09, EPS-10, EPS-13…),
///   • abbreviation « EPS »,
///   • sigle « E.P.S. » / « EPS » dans le nom (bords de mot),
///   • nom contenant « EDUCATION PHYSIQUE »,
///   • nom exact EPS / SPORT / EDUCATION SPORTIVE / EDUCATION PHYSIQUE ET
///     SPORTIVE (accents et casse ignorés).
/// ⚠️ Ne matche JAMAIS « Physique » seul (PCT-08 = Physique Chimie et
///    Technologie, matière scientifique).
bool isEpsSubject({String? code, String? name, String? abbreviation}) {
  final String c = _norm(code);
  final String abbr = _norm(abbreviation);
  final String n = _norm(name);
  if (c.startsWith('EPS')) return true;
  if (abbr == 'EPS') return true;
  // Sigle « E.P.S. » / « EPS » dans le nom (bords de mot).
  if (RegExp(r'\bE\.?\s?P\.?\s?S\.?\b').hasMatch(n)) return true;
  if (n.contains('EDUCATION PHYSIQUE')) return true;
  return const <String>[
    'SPORT',
    'EDUCATION SPORTIVE',
    'EDUCATION PHYSIQUE ET SPORTIVE',
  ].contains(n);
}

/// true si l'aptitude sportive vaut exactement « INAPTE »
/// (null / 'APTE' / toute autre valeur = apte).
bool isSportInapte(String? aptitude) => _norm(aptitude) == 'INAPTE';
