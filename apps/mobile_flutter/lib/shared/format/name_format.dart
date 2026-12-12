// ═══════════════════════════════════════════════════════════════════════════
// STANDARD NATIONAL DES NOMS — consigne promoteur 2026-12-12 (retour sur le
// module Élèves & Scolarité) :
//
//   « Obligatoirement, le nom de famille est en majuscule et le prénom
//     commence par une lettre majuscule. Ça doit être standard partout. »
//
// Règles appliquées (identiques au web : `{lastName.toUpperCase()} {firstName}`) :
//   • NOM DE FAMILLE  → ENTIÈREMENT EN MAJUSCULES (« doe dupont » → « DOE DUPONT ») ;
//   • PRÉNOM          → majuscule initiale sur chaque segment
//                       (« jean-pierre » → « Jean-Pierre »,
//                        « marie claire » → « Marie Claire »,
//                        « JEAN » → « Jean ») ;
//   • AFFICHAGE       → « NOM Prénom » (ordre du web) ;
//   • ÉCRITURES       → normalisation AVANT POST/PUT (inscriptions,
//                       éditions, tuteurs) pour assainir la base au fil de
//                       l'eau, en plus de l'affichage.
// Utilisé par tous les modules qui affichent ou écrivent des noms de
// personnes (élèves, tuteurs, enseignants, sanctions…).
// ═══════════════════════════════════════════════════════════════════════════

/// Nom de famille → TOUT EN MAJUSCULES (chaque mot). Tolère les espaces
/// multiples et les espaces insécables. `null`/vide → chaîne vide.
String helmFormatLastName(String? raw) {
  if (raw == null) return '';
  final String clean = raw
      .trim()
      .replaceAll(RegExp(r'[\u00A0\u202F]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ');
  if (clean.isEmpty) return '';
  return clean.toUpperCase();
}

/// Prénom → majuscule initiale de chaque segment (séparateurs espace et
/// trait d'union), le reste en minuscules (« jean-Pierre » → « Jean-Pierre »).
/// `null`/vide → chaîne vide.
String helmFormatFirstName(String? raw) {
  if (raw == null) return '';
  final String clean = raw
      .trim()
      .replaceAll(RegExp(r'[\u00A0\u202F]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ');
  if (clean.isEmpty) return '';
  final StringBuffer out = StringBuffer();
  bool upperNext = true; // début du prénom → majuscule
  for (int i = 0; i < clean.length; i++) {
    final String ch = clean[i];
    if (ch == ' ' || ch == '-') {
      out.write(ch);
      upperNext = true;
      continue;
    }
    if (upperNext) {
      out.write(ch.toUpperCase());
      upperNext = false;
    } else {
      out.write(ch.toLowerCase());
    }
  }
  return out.toString();
}

/// Nom complet normalisé « NOM Prénom » — ordre et casse du web
/// (EnrollmentsContent.tsx : `{lastName.toUpperCase()} {firstName}`).
String helmFormatFullName({String? firstName, String? lastName}) =>
    '${helmFormatLastName(lastName)} ${helmFormatFirstName(firstName)}'.trim();
