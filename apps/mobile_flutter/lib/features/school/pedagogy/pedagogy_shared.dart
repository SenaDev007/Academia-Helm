import 'dart:convert';
import 'dart:io' show File, Directory;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart'
    show ImmediateMultiDragGestureRecognizer;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/api/api_client.dart';
import '../../../core/auth/academic_year_controller.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/auth/user_scope.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/zoomable_table.dart';
import 'peda_insertions.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Widgets partagés du module Organisation Pédagogique — badges statut,
// en-têtes de section, états vides, cartes stats, filtres. Réutilisés par les
// 10 onglets (même pattern que le module RH).
// ═══════════════════════════════════════════════════════════════════════════

/// Identifiants de session enrichis (helpers des onglets).
String? pedaTenantId(WidgetRef ref) =>
    ref.read(authControllerProvider).tenant?.id;

/// ⭐ 2026-12-12 — CONTEXTE GLOBAL « année scolaire » (miroir
///    AcademicYearContext web) : année active du tenant résolue au login et
///    injectée en header sur toutes les requêtes. Repli : année enrichie du
///    tenant. (Avant : tenant.academicYearId souvent null au login SCHOOL →
///    les onglets pédagogiques ne chargeaient jamais leurs données.)
String? pedaAcademicYearId(WidgetRef ref) {
  final AcademicYearState ys = ref.read(academicYearProvider);
  final String? global = ys.yearId;
  if (global != null && global.isNotEmpty) return global;
  return ref.read(authControllerProvider).tenant?.academicYearId;
}

/// ⭐ 2026-12-16 — Libellé de l'année scolaire active (miroir web
///    `academicYear?.label || academicYear?.name` — en-tête Cahier Journal).
String pedaAcademicYearLabel(WidgetRef ref) {
  final AcademicYearState ys = ref.read(academicYearProvider);
  final String? name = ys.yearName;
  if (name != null && name.isNotEmpty) return name;
  final String? tenantName = ref
      .read(authControllerProvider)
      .tenant
      ?.academicYearName;
  return tenantName ?? '';
}

/// Id de l'utilisateur courant (espace pédagogie enseignant).
String? pedaUserId(WidgetRef ref) =>
    ref.read(authControllerProvider).user?.id;

/// ⭐ 2026-12-11 (parité web 1:1) — périmètre niveau, miroir du hook web
/// `useSecondaryOnlyUser` (source scope serveur) :
///   • globalAccess = promoteur / rôles plateforme → voient tout ;
///   • secondaryOnly = tous les niveaux du périmètre sont SECOND/COLLEGE/
///     LYCEE → onglets maternellePrimaireOnly masqués (Planification
///     annuelle, sous-onglets mat/prima de la Validation Direction…).
/// L'ENFORCEMENT réel reste serveur (AccessScopeGuard), comme le web.
/// ⭐ 2026-12-12 — Espace pédagogique : ensemble EXACT du web
///    PedagogicalSpaceWorkspace.GLOBAL_ACCESS_ROLES (variantes FR incluses :
///    PROMOTEUR, SCHOOL_OWNER) → accès complet sans profil enseignant.
const Set<String> kPedaGlobalRoles = <String>{
  'PROMOTER',
  'PROMOTEUR',
  'PLATFORM_OWNER',
  'PLATFORM_SUPER_ADMIN',
  'PLATFORM_ADMIN',
  'SUPER_ADMIN',
  'SCHOOL_OWNER',
};

bool pedaGlobalAccess(WidgetRef ref) {
  final String role =
      (ref.read(authControllerProvider).user?.role ?? '').toUpperCase();
  return kPedaGlobalRoles.contains(role);
}

bool pedaSecondaryOnly(WidgetRef ref) {
  if (pedaGlobalAccess(ref)) return false;
  final UserScope? scope = ref.read(userScopeProvider);
  if (scope == null || scope.allLevels || scope.levelCodes.isEmpty) {
    return false;
  }
  bool secondary(String c) =>
      RegExp(r'SECOND|COLLEGE|LYCEE', caseSensitive: false).hasMatch(c);
  return scope.levelCodes.every(secondary);
}

/// « Maternelle + Primaire uniquement » ? (drapeaux web maternellePrimaireOnly)
/// → masqué pour un compte secondaire-only sans accès global.
bool pedaHideMatPrimaireOnly(WidgetRef ref) =>
    pedaSecondaryOnly(ref) && !pedaGlobalAccess(ref);

/// ⭐ 2026-12-15 (retour promoteur) — « l'école POSÈDE le secondaire » :
///   base du filtrage de l'onglet Cahier de Texte — si l'école n'a PAS
///   activé le secondaire (bootstrap tenant.school.educationLevels),
///   l'onglet ne doit PAS apparaître, même pour la direction (web
///   PedagogicalSpaceWorkspace même règle). Repli : périmètre utilisateur
///   (levelCodes) quand les niveaux école ne sont pas encore résolus.
bool pedaSchoolHasSecondary(WidgetRef ref) {
  final UserScope? scope = ref.read(userScopeProvider);
  if (scope == null) return true; // fail-open (comme le web)
  if (scope.schoolLevelCodes.isNotEmpty) return scope.schoolHasSecondary;
  return scope.levelCodes.any((String c) =>
      RegExp('SECOND|COLLEGE|LYCEE', caseSensitive: false).hasMatch(c));
}

// ── Contenu riche (HTML) — parité RichTextEditor web ─────────────────────────
// Le web stocke les cellules du cahier journal / planification / fiches en
// HTML (contentEditable : <br>, <p>, <b>, <u>, &nbsp;…). Le mobile :
//   • affiche du texte PROPRE (pedaHtmlToPlain) — fin des « balises et
//     écritures bizarres » dans les champs des fiches déjà remplies ;
//   • enregistre du HTML SÛR (pedaPlainToHtml) pour ne pas casser le web.

/// Décodage des entités HTML les plus courantes.
String pedaDecodeHtmlEntities(String s) {
  return s
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'");
}

/// HTML → texte lisible multi-lignes : <br>/<p>/<div>/<li> = retours à la
/// ligne, toutes les autres balises supprimées, entités décodées, espaces
/// multiples compactés (les lignes restent intactes).
String pedaHtmlToPlain(String? html) {
  if (html == null) return '';
  var s = html;
  // ⭐ 2026-12-15 — insertions MÉDIA du RichTextEditor web : une image
  //    devient un repère visible 🖼 (avant : silencieusement supprimée) et
  //    les cellules de tableaux restent lisibles séparées par « | ».
  s = s.replaceAll(RegExp(r'<img[^>]*>', caseSensitive: false), ' 🖼 ');
  s = s.replaceAll(RegExp(r'</t[dh]>', caseSensitive: false), ' | ');
  s = s.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
  s = s.replaceAll(RegExp(r'</(p|div|li|tr|h[1-6])>', caseSensitive: false), '\n');
  s = s.replaceAll(RegExp(r'<li[^>]*>', caseSensitive: false), '• ');
  s = s.replaceAll(RegExp(r'<(script|style)[^>]*>.*?</\1>', dotAll: true), '');
  s = s.replaceAll(RegExp(r'<[^>]*>'), '');
  s = pedaDecodeHtmlEntities(s);
  // Espaces multiples par ligne + lignes vides en double supprimées.
  final List<String> lines = s
      .split('\n')
      .map((String l) => l.replaceAll(RegExp(r'[ \t\u00A0]+'), ' ').trim())
      .toList();
  final List<String> out = <String>[];
  for (final String l in lines) {
    if (l.isEmpty && out.isNotEmpty && out.last.isEmpty) continue;
    out.add(l);
  }
  while (out.isNotEmpty && out.first.isEmpty) {
    out.removeAt(0);
  }
  while (out.isNotEmpty && out.last.isEmpty) {
    out.removeLast();
  }
  return out.join('\n');
}

/// Texte multi-lignes → HTML sûr pour le backend (web RichTextEditor) :
/// échappement &, <, > puis \n → <br>.
String pedaPlainToHtml(String? text) {
  if (text == null) return '';
  return text
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('\n', '<br>');
}

// ── ⭐ 2026-12-15 — ZONES ENRICHIES MOBILES (parité « insertions » du web) ──
// Le RichTextEditor web (2506 l.) permet gras/souligné/listes/tableaux/
// symboles/fractions. Sur mobile, l'édition reste du TEXTE mais avec des
// MARQUEURS légers convertis en HTML web-conforme à l'enregistrement :
//   **texte**    → <b><u>texte</u></b>  (titre de séance souligné, miroir de
//                  l'insertion web « <p><b><u>…</u></b></p> » l.1255-1277)
//   *texte*      → <b>texte</b>
//   ^{texte}     → <sup>texte</sup>   ·  _{texte} → <sub>texte</sub>
//   lignes « | a | b | » consécutives → <table> professionnelle (l'éditeur
//                  insère une grille de tableau via son bouton ⊞)
// Les listes à puces « • » restent du texte (rendu identique web/mobile).

/// Échappement local d'une cellule de texte (sans toucher aux marqueurs).
String _pedaEscape(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');

/// ⭐ 2026-12-18 — extrait les marqueurs OPALES {{raw:<base64>}} d'une ligne
/// AVANT l'échappement HTML (le payload doit passer intact) et renvoie
/// [ligneSanitisée, liste de HTML brut à substituer].
(String, List<String>) _pedaExtractRaw(String line) {
  final List<String> raws = <String>[];
  final RegExp re = RegExp(r'\{\{raw:([^}]+)\}\}');
  final StringBuffer buf = StringBuffer();
  int pos = 0;
  for (final RegExpMatch m in re.allMatches(line)) {
    buf.write(line.substring(pos, m.start));
    final String? html = pedaUnwrapRawHtml(m.group(0)!);
    if (html != null && html.isNotEmpty) {
      raws.add(html);
      buf.write('\u0000RAW${raws.length - 1}\u0000');
    }
    pos = m.end;
  }
  buf.write(line.substring(pos));
  return (buf.toString(), raws);
}

/// ⭐ 2026-12-18 — transformation de casse (miroir web, accents FR gérés).
String _pedaTransformCase(String text, String mode) {
  switch (mode) {
    case 'upper':
      return text.toUpperCase();
    case 'lower':
      return text.toLowerCase();
    case 'sentence':
      // Première lettre de chaque phrase en majuscule.
      final StringBuffer out = StringBuffer();
      bool capNext = true;
      for (final int rune in text.runes) {
        final String ch = String.fromCharCode(rune);
        final bool isSep = '.!?'.contains(ch) || ch == '\n';
        out.write(capNext && _pedaIsLetter(ch) ? ch.toUpperCase() : ch);
        capNext = isSep || (capNext && !_pedaIsLetter(ch));
      }
      return out.toString();
    case 'words':
      return text
          .split(' ')
          .map((String w) => w.isEmpty
              ? w
              : w.substring(0, 1).toUpperCase() + w.substring(1))
          .join(' ');
    case 'toggle':
      final StringBuffer out = StringBuffer();
      for (final int rune in text.runes) {
        final String ch = String.fromCharCode(rune);
        out.write(ch == ch.toUpperCase() ? ch.toLowerCase() : ch.toUpperCase());
      }
      return out.toString();
  }
  return text;
}

bool _pedaIsLetter(String ch) =>
    RegExp(r'[A-Za-zÀ-ÖØ-öø-ÿ]').hasMatch(ch);

/// Substitue les placeholders de HTML brut après échappement/conversions.
String _pedaRestoreRaw(String s, List<String> raws) {
  for (int i = 0; i < raws.length; i++) {
    s = s.replaceAll('\u0000RAW$i\u0000', raws[i]);
  }
  return s;
}

/// Conversion ligne simple : marqueurs → HTML (après échappement).
/// ⭐ 2026-12-18 — parité complète des insertions web : italique, souligné,
/// alignement, images inline, INSERTIONS RICHES ({{raw:…}} figures/formes/
/// graphiques/calligraphie/tableaux avancés), POLICE {{ff:…}} et TAILLE
/// {{sz:N}} (miroir des menus Police/Taille du RichTextEditor web).
String _pedaLineToRichHtml(String line) {
  final (String, List<String>) extracted = _pedaExtractRaw(line);
  final String stripped = extracted.$1;
  final List<String> raws = extracted.$2;
  var s = _pedaEscape(stripped);
  // ── POLICE : {{ff:Nom}}…{{/ff}} → <span style="font-family:'Nom',…"> ──
  s = s.replaceAllMapped(
      RegExp(r'\{\{ff:([^}]+)\}\}([\s\S]*?)\{\{/ff\}\}'),
      (Match m) =>
          '<span style="font-family:\'${m[1]}\',sans-serif">${m[2]}</span>');
  // ── TAILLE : {{sz:N}}…{{/sz}} → <span style="font-size:Npx"> ──
  s = s.replaceAllMapped(
      RegExp(r'\{\{sz:(\d+)\}\}([\s\S]*?)\{\{/sz\}\}'),
      (Match m) => '<span style="font-size:${m[1]}px">${m[2]}</span>');
  // ── Insertion IMAGE : {{img:dataURL}} → <img src> (réel pour le web) ──
  s = s.replaceAllMapped(
      RegExp(r'\{\{img:([^}]+)\}\}'),
      (Match m) => '<img src="${m[1]}" alt="insertion" />');
  // Gras + souligné (** … **) — DOIT précéder * … *.
  s = s.replaceAllMapped(
      RegExp(r'\*\*(.+?)\*\*'), (Match m) => '<b><u>${m[1]}</u></b>');
  // Gras simple (* … *).
  s = s.replaceAllMapped(
      RegExp(r'(?<!\*)\*([^*]+)\*(?!\*)'), (Match m) => '<b>${m[1]}</b>');
  // ⭐ Souligné simple (__ … __) — avant le gras pour éviter les collisions.
  s = s.replaceAllMapped(
      RegExp(r'__(.+?)__'), (Match m) => '<u>${m[1]}</u>');
  // ⭐ Italique (~ … ~) — miroir du bouton « I » du web.
  s = s.replaceAllMapped(
      RegExp(r'~([^~]+)~'), (Match m) => '<i>${m[1]}</i>');
  // Exposant / indice.
  s = s.replaceAllMapped(
      RegExp(r'\^\{([^}]*)\}'), (Match m) => '<sup>${m[1]}</sup>');
  s = s.replaceAllMapped(
      RegExp(r'_\{([^}]*)\}'), (Match m) => '<sub>${m[1]}</sub>');
  return _pedaRestoreRaw(s, raws);
}

/// Texte enrichi (marqueurs mobiles) → HTML web-conforme : tableaux
/// professionnels, gras/souligné/italique, exposants/indices, ALIGNEMENT,
/// images inline, retours à la ligne.
/// Utilisé par PedaRichField pour ÉCRIRE exactement ce que le web lira.
/// ⭐ 2026-12-18 — lignes préfixées `::c::` (centré) ou `::r::` (droite) →
/// <div style="text-align:…"> (le repère est retiré du HTML web).
String pedaPlainToHtmlRich(String? text) {
  if (text == null) return '';
  final List<String> srcLines = text.split('\n');
  final List<String> out = <String>[];
  int i = 0;
  while (i < srcLines.length) {
    final String raw = srcLines[i].trim();
    // ── Grille de tableau : lignes consécutives « | … | … | » ──
    if (raw.startsWith('|') && raw.endsWith('|') && raw.length > 2) {
      final List<List<String>> rows = <List<String>>[];
      while (i < srcLines.length) {
        final String l = srcLines[i].trim();
        if (!l.startsWith('|') || !l.endsWith('|') || l.length <= 2) break;
        final String body = l.substring(1, l.length - 1);
        rows.add(body
            .split('|')
            .map((String c) => _pedaLineToRichHtml(c.trim()))
            .toList());
        i++;
      }
      final StringBuffer tb = StringBuffer('<table class="ah-table">');
      for (int r = 0; r < rows.length; r++) {
        tb.write('<tr>');
        for (final String cell in rows[r]) {
          tb.write(r == 0 ? '<th>$cell</th>' : '<td>$cell</td>');
        }
        tb.write('</tr>');
      }
      tb.write('</table>');
      out.add(tb.toString());
      continue;
    }
    // ── Alignement (::l:: gauche · ::c:: centré · ::r:: droite · ::j:: justifié) ──
    String line = srcLines[i];
    String? align;
    final String trimmed = line.trim();
    if (trimmed.startsWith('::c::')) {
      align = 'center';
      line = trimmed.substring(5);
    } else if (trimmed.startsWith('::r::')) {
      align = 'right';
      line = trimmed.substring(5);
    } else if (trimmed.startsWith('::l::')) {
      align = 'left';
      line = trimmed.substring(5);
    } else if (trimmed.startsWith('::j::')) {
      align = 'justify';
      line = trimmed.substring(5);
    }
    final String html = _pedaLineToRichHtml(line);
    out.add(align != null
        ? '<div style="text-align:$align">$html</div>'
        : html);
    i++;
  }
  return _pedaBuildListBlocks(out);
}

/// ⭐ 2026-12-18 — VRAIES LISTES web : les lignes « • … » consécutives sont
/// groupées en <ul><li>…</li></ul> et « 1. … » en <ol><li>…</li></ol> (le
/// préfixe est retiré — le web numérote/bulle lui-même, rendu identique).
String _pedaBuildListBlocks(List<String> items) {
  final List<String> out = <String>[];
  int i = 0;
  final RegExp bulletRe = RegExp(r'^•\s*');
  final RegExp numRe = RegExp(r'^\d+\.\s*');
  while (i < items.length) {
    final String it = items[i];
    if (bulletRe.hasMatch(it) && !it.contains('<table') && !it.contains('<div style')) {
      final List<String> lis = <String>[];
      while (i < items.length && bulletRe.hasMatch(items[i]) &&
          !items[i].contains('<table') && !items[i].contains('<div style')) {
        lis.add('<li>${items[i].replaceFirst(bulletRe, '')}</li>');
        i++;
      }
      out.add('<ul>${lis.join('')}</ul>');
    } else if (numRe.hasMatch(it) && !it.contains('<table') && !it.contains('<div style')) {
      final List<String> lis = <String>[];
      while (i < items.length && numRe.hasMatch(items[i]) &&
          !items[i].contains('<table') && !items[i].contains('<div style')) {
        lis.add('<li>${items[i].replaceFirst(numRe, '')}</li>');
        i++;
      }
      out.add('<ol>${lis.join('')}</ol>');
    } else {
      out.add(it);
      i++;
    }
  }
  return out.join('<br>');
}

/// Vide au sens web (strip <br>, balises, &nbsp; puis trim) ?
bool pedaHtmlIsEmpty(String? html) => pedaHtmlToPlain(html).trim().isEmpty;

/// Image depuis un dataURL (signature/cachet « data:image/png;base64,… »)
/// ou une URL http(s) — repli discret si le format est inconnu.
Widget pedaImageFromDataUrl(String src, {double height = 64, double? width}) {
  Widget buildImage(String uri) => Image.memory(
        Uri.parse(uri).data?.contentAsBytes() ??
            base64Decode(
                uri.contains(',') ? uri.split(',')[1] : uri),
        height: height,
        width: width,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
      );
  if (src.startsWith('data:image')) {
    try {
      return buildImage(src);
    } catch (_) {
      return const SizedBox.shrink();
    }
  }
  if (src.startsWith('http')) {
    return Image.network(src, height: height, width: width,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => const SizedBox.shrink());
  }
  return const SizedBox.shrink();
}

// ── ⭐ 2026-12-15 — ÉDITEUR ENRICHI MOBILE + RENDU HTML (parité web) ────────

/// Champ d'édition ENRICHI — miroir mobile du RichTextEditor web. La saisie
/// reste du texte lisible ; la barre d'outils insère :
///   • **Titre souligné** (miroir de l'insertion web « <p><b><u>…</u></b></p> »)
///   • **Gras** · x² exposant · x₂ indice (marqueurs convertis au save)
///   • Listes à puces / numérotées (préfixe chaque ligne sélectionnée)
///   • ⊞ Tableau (grille lignes×colonnes insérée en texte, convertie en
///     <table> professionnelle à l'enregistrement — web TableDialog)
///   • ± Symboles mathématiques (sheet du web MathPanel : opérations,
///     comparaisons, géométrie, ensembles, fractions usuelles)
/// L'enregistrement passe par pedaPlainToHtmlRich → HTML compris par le WEB.
class PedaRichField extends ConsumerWidget {
  const PedaRichField({
    super.key,
    required this.label,
    required this.controller,
    this.minLines = 3,
    this.maxLines = 8,
    this.hint,
    this.enabled = true,
    this.onChanged,
  });

  final String label;
  final TextEditingController controller;
  final int minLines;
  final int maxLines;
  final String? hint;
  final bool enabled;
  final ValueChanged<String>? onChanged;

  static const List<String> _symbols = <String>[
    '+', '−', '×', '÷', '=', '≠', '<', '>', '≤', '≥', '±', '√', 'π',
    'α', 'β', 'γ', 'Δ', 'θ', '°', '′', '″', '≅', '≈', '∥', '⊥', '∠',
    '∈', '∉', '⊂', '∪', '∩', '∅', '∞', '…', '→', '⇒',
    '½', '⅓', '⅔', '¼', '¾', '⅕', '⅖', '⅗', '⅘', '⅙', '⅚', '⅛', '⅜', '⅝', '⅞',
  ];

  void _insert(BuildContext context, String snippet) {
    final TextEditingValue v = controller.value;
    final TextSelection sel = v.selection;
    final int pos =
        (sel.start >= 0 && sel.end >= 0) ? sel.end : v.text.length;
    final String next = v.text.replaceRange(pos, pos, snippet);
    controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: pos + snippet.length),
    );
  }

  void _wrap(String open, String close) {
    final TextEditingValue v = controller.value;
    final TextSelection sel = v.selection;
    int start = sel.start < 0 ? v.text.length : sel.start;
    int end = sel.end < 0 ? v.text.length : sel.end;
    if (start > end) {
      final int t = start;
      start = end;
      end = t;
    }
    final String inner = v.text.substring(start, end);
    final String next =
        v.text.replaceRange(start, end, '$open$inner$close');
    controller.value = TextEditingValue(
      text: next,
      selection: TextSelection(
          baseOffset: start + open.length,
          extentOffset: start + open.length + inner.length),
    );
  }

  void _prefixLines(String Function(int index) prefixFor) {
    final TextEditingValue v = controller.value;
    final TextSelection sel = v.selection;
    int start = sel.start < 0 ? v.text.length : sel.start;
    int end = sel.end < 0 ? v.text.length : sel.end;
    if (start > end) {
      final int t = start;
      start = end;
      end = t;
    }
    // Bornes de lignes couvertes par la sélection (ou ligne du curseur).
    while (start > 0 && v.text.substring(start - 1, start) != '\n') {
      start--;
    }
    final List<String> lines =
        v.text.substring(start, end).split('\n');
    final StringBuffer buf = StringBuffer();
    for (int i = 0; i < lines.length; i++) {
      final String line = lines[i];
      buf.write(line.startsWith('• ') || RegExp(r'^\d+\.\s').hasMatch(line)
          ? line
          : '${prefixFor(i)}$line');
      if (i < lines.length - 1) buf.write('\n');
    }
    final String next =
        v.text.replaceRange(start, end, buf.toString());
    controller.value = TextEditingValue(
      text: next,
      selection: TextSelection(
          baseOffset: start, extentOffset: start + buf.length),
    );
  }

  // ⭐ 2026-12-18 — INSERTION D'IMAGE (parité web « Insérer une image ») :
  //    galerie/appareil → data URL base64 → marqueur {{img:…}} converti en
  //    <img src="…"> réel à l'enregistrement (web et PDF le rendent).
  Future<void> _pickImage(BuildContext context) async {
    try {
      final ImagePicker picker = ImagePicker();
      final XFile? file = await picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 70,
        maxWidth: 800,
      );
      if (file == null) return;
      final List<int> bytes = await file.readAsBytes();
      final String dataUrl = 'data:image/jpeg;base64,${base64Encode(bytes)}';
      _insert(context, '{{img:$dataUrl}}');
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Impossible de charger l\'image : $e'),
          backgroundColor: HelmPalette.crimson500,
        ));
      }
    }
  }

  // ⭐ 2026-12-18 — ALIGNEMENT des lignes sélectionnées (parité web) :
  //    préfixe ::l:: (gauche) / ::c:: (centré) / ::r:: (droite) /
  //    ::j:: (justifié) → <div style="text-align:…">.
  void _alignLines(BuildContext context, String marker) {
    final TextEditingValue v = controller.value;
    final TextSelection sel = v.selection;
    int start = sel.start < 0 ? v.text.length : sel.start;
    int end = sel.end < 0 ? v.text.length : sel.end;
    if (start > end) {
      final int t = start;
      start = end;
      end = t;
    }
    while (start > 0 && v.text.substring(start - 1, start) != '\n') {
      start--;
    }
    final List<String> lines = v.text.substring(start, end).split('\n');
    final StringBuffer buf = StringBuffer();
    const List<String> allMarkers = <String>['::c::', '::r::', '::l::', '::j::'];
    for (int i = 0; i < lines.length; i++) {
      final String line = lines[i];
      final bool already =
          allMarkers.any((String m) => line.startsWith(m));
      final String stripped = already ? line.substring(5) : line;
      buf.write('$marker$stripped');
      if (i < lines.length - 1) buf.write('\n');
    }
    final String next = v.text.replaceRange(start, end, buf.toString());
    controller.value = TextEditingValue(
      text: next,
      selection: TextSelection(
          baseOffset: start, extentOffset: start + buf.length),
    );
  }

  // ⭐ 2026-12-18 — CASSE (miroir web « Modifier la casse », accents FR) :
  //    transformation EN PLACE de la sélection (5 modes).
  void _transformCase(BuildContext context, String mode) {
    final TextEditingValue v = controller.value;
    final TextSelection sel = v.selection;
    int start = sel.start < 0 ? v.text.length : sel.start;
    int end = sel.end < 0 ? v.text.length : sel.end;
    if (start > end) {
      final int t = start;
      start = end;
      end = t;
    }
    final String inner = v.text.substring(start, end);
    final String transformed = _pedaTransformCase(inner, mode);
    final String next = v.text.replaceRange(start, end, transformed);
    controller.value = TextEditingValue(
      text: next,
      selection: TextSelection(baseOffset: start, extentOffset: start + transformed.length),
    );
  }

  /// Insère du HTML riche (web-exact) transporté en marqueur {{raw:…}}.
  void _insertRawHtml(BuildContext context, String? html) {
    if (html == null || html.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Insertion indisponible — vérifiez la connexion'),
        backgroundColor: HelmPalette.crimson500,
      ));
      return;
    }
    _insert(context, '\n${pedaWrapRawHtml(html)}\n');
  }

  // ── Sheets d'insertion (miroir EXACT des dialogues web — HTML identique) ──
  Future<void> _richInsertion(
      BuildContext context, Future<String?> Function() sheet) async {
    final String? html = await sheet();
    if (html != null && context.mounted) {
      _insertRawHtml(context, html);
    }
  }

  /// ⭐ POLICE — miroir des 14 polices web (FONT_OPTIONS) → {{ff:…}}.
  Future<void> _fontSheet(BuildContext context) async {
    final Map<String, String>? picked = await showModalBottomSheet<Map<String, String>>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (BuildContext ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          children: <Widget>[
            const Text('Police de caractère',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: HelmPalette.graphite900)),
            const SizedBox(height: 8),
            for (final Map<String, String> f in kPedaFontOptions)
              ListTile(
                dense: true,
                title: Text(f['label']!,
                    style: TextStyle(
                        fontSize: 13, fontFamily: _pedaFontFamily(f['value']!),
                        color: HelmPalette.graphite900)),
                onTap: () => Navigator.pop(ctx, f),
              ),
          ],
        ),
      ),
    );
    if (picked != null) _wrap('{{ff:${picked['value']}}}', '{{/ff}}');
  }

  /// ⭐ TAILLE — miroir des tailles web (8 → 72 px) → {{sz:N}}.
  Future<void> _sizeSheet(BuildContext context) async {
    final int? picked = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (BuildContext ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text('Taille de police',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: HelmPalette.graphite900)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final int n in kPedaSizeOptions)
                    InkWell(
                      onTap: () => Navigator.pop(ctx, n),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: HelmPalette.borderLight),
                        ),
                        child: Text('$n px',
                            style: TextStyle(
                                fontSize: n.clamp(9, 22).toDouble(),
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.graphite900)),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (picked != null) _wrap('{{sz:$picked}}', '{{/sz}}');
  }

  /// ⭐ CASSE — miroir des 5 modes web (transformation en place).
  Future<void> _caseSheet(BuildContext context) async {
    final String? mode = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (BuildContext ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (final MapEntry<String, String> m in const <String, String>{
              'upper': 'MAJUSCULES',
              'lower': 'minuscules',
              'sentence': 'Première lettre de phrase',
              'words': 'Première Lettre De Chaque Mot',
              'toggle': 'iNVERSER LA CASSE',
            }.entries)
              ListTile(
                dense: true,
                title: Text(m.value, style: const TextStyle(fontSize: 13)),
                onTap: () => Navigator.pop(ctx, m.key),
              ),
          ],
        ),
      ),
    );
    if (mode != null) _transformCase(context, mode);
  }

  Future<void> _symbolsSheet(BuildContext context) async {
    final String? s = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (BuildContext ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text('Symboles et opérations mathématiques',
                  style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w900,
                      color: HelmPalette.graphite900)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  for (final String s in _symbols)
                    InkWell(
                      onTap: () => Navigator.pop(ctx, s),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        width: 42,
                        height: 36,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(8),
                          border:
                              Border.all(color: HelmPalette.borderLight),
                        ),
                        child: Text(s,
                            style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: HelmPalette.graphite900)),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (s != null) _insert(context, s);
  }

  Future<void> _tableDialog(BuildContext context) async {
    int rows = 3;
    int cols = 3;
    final List<String>? grid = await showModalBottomSheet<List<String>>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx2, void Function(void Function()) setM) =>
            SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text('Tableau professionnel',
                    style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w900,
                        color: HelmPalette.graphite900)),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    const Text('Lignes :',
                        style: TextStyle(fontSize: 11.5)),
                    IconButton(
                      onPressed: () =>
                          setM(() => rows = (rows - 1).clamp(1, 12)),
                      icon: const Icon(Icons.remove_circle_outline, size: 18),
                    ),
                    Text('$rows',
                        style: const TextStyle(
                            fontSize: 12.5, fontWeight: FontWeight.w900)),
                    IconButton(
                      onPressed: () =>
                          setM(() => rows = (rows + 1).clamp(1, 12)),
                      icon: const Icon(Icons.add_circle_outline, size: 18),
                    ),
                    const SizedBox(width: 18),
                    const Text('Colonnes :',
                        style: TextStyle(fontSize: 11.5)),
                    IconButton(
                      onPressed: () =>
                          setM(() => cols = (cols - 1).clamp(1, 8)),
                      icon: const Icon(Icons.remove_circle_outline, size: 18),
                    ),
                    Text('$cols',
                        style: const TextStyle(
                            fontSize: 12.5, fontWeight: FontWeight.w900)),
                    IconButton(
                      onPressed: () =>
                          setM(() => cols = (cols + 1).clamp(1, 8)),
                      icon: const Icon(Icons.add_circle_outline, size: 18),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: PedaButton(
                    label: 'Insérer le tableau',
                    icon: Icons.table_chart_outlined,
                    onPressed: () => Navigator.pop(
                      ctx,
                      List<String>.generate(
                        rows,
                        (int r) =>
                            '| ${List<String>.filled(cols, '').join(' | ')} |',
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (grid != null) _insert(context, '\n${grid.join('\n')}\n');
  }

  Widget _toolBtn(BuildContext context, String label, String tooltip,
      VoidCallback onTap) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(7),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Text(label,
              style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                  color: HelmPalette.navy800)),
        ),
      ),
    );
  }

  /// Aperçu mobile des polices web (famille système la plus proche).
  static String _pedaFontFamily(String webFont) {
    switch (webFont) {
      case 'Caveat':
      case 'Dancing Script':
      case 'Playwrite FR Moderne':
      case 'Playwrite FR Trad':
        return 'cursive';
      case 'Comic Neue':
      case 'Patrick Hand':
        return 'sans-serif';
      case 'EB Garamond':
      case 'Playfair Display':
      case 'Tinos':
        return 'serif';
      case 'Lobster Two':
        return 'cursive';
      default:
        return 'sans-serif';
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef widgetRef) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(label,
            style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: HelmPalette.graphite700)),
        const SizedBox(height: 4),
        if (enabled) ...<Widget>[
          Wrap(
            spacing: 5,
            runSpacing: 5,
            children: <Widget>[
              _toolBtn(context, 'T̲', 'Titre souligné (insertion web)',
                  () => _wrap('**', '**')),
              _toolBtn(context, 'G', 'Gras', () => _wrap('*', '*')),
              _toolBtn(context, 'I', 'Italique', () => _wrap('~', '~')),
              _toolBtn(context, 'S', 'Souligné', () => _wrap('__', '__')),
              _toolBtn(context, 'x²', 'Exposant', () => _wrap('^{', '}')),
              _toolBtn(context, 'x₂', 'Indice', () => _wrap('_{', '}')),
              _toolBtn(context, '⇤', 'Aligner à gauche', () => _alignLines(context, '::l::')),
              _toolBtn(context, '⇉', 'Centrer les lignes sélectionnées',
                  () => _alignLines(context, '::c::')),
              _toolBtn(context, '⇥', 'Aligner à droite les lignes sélectionnées',
                  () => _alignLines(context, '::r::')),
              _toolBtn(context, '≡', 'Justifier les lignes sélectionnées',
                  () => _alignLines(context, '::j::')),
              _toolBtn(context, 'F', 'Police de caractère',
                  () => _fontSheet(context)),
              _toolBtn(context, 'Aa', 'Taille de police',
                  () => _sizeSheet(context)),
              _toolBtn(context, 'Aa⁺', 'Modifier la casse',
                  () => _caseSheet(context)),
              _toolBtn(context, '• Liste', 'Liste à puces',
                  () => _prefixLines((int i) => '• ')),
              _toolBtn(context, '1. Liste', 'Liste numérotée',
                  () => _prefixLines((int i) => '${i + 1}. ')),
              _toolBtn(context, '🖼', 'Insérer une image (galerie / appareil)',
                  () => _pickImage(context)),
              _toolBtn(context, '⊞ Tableau', 'Insérer un tableau',
                  () => _tableDialog(context)),
              _toolBtn(context, '⊞+', 'Tableaux avancés (proportionnalité, Pythagore, conversions)',
                  () => _richInsertion(context, () => pedaAdvancedTableSheet(context, widgetRef))),
              _toolBtn(context, '📐 Figures', 'Figures de géométrie (catalogue maternelle → CM2)',
                  () => _richInsertion(context, () => pedaFigureSheet(context, widgetRef))),
              _toolBtn(context, '◇ Formes', 'Formes Word (couleur, contour, taille)',
                  () => _richInsertion(context, () => pedaShapeSheet(context, widgetRef))),
              _toolBtn(context, '📈 Graphiques', 'Graphiques (bâtons, circulaire, histogramme, courbe)',
                  () => _richInsertion(context, () => pedaGraphSheet(context, widgetRef))),
              _toolBtn(context, '✎ Calligraphie', 'Feuille de calligraphie (réglure + modèles)',
                  () => _richInsertion(context, () => pedaCalligraphySheet(context, widgetRef))),
              _toolBtn(context, 'a/b Maths', 'Fractions empilées et opérations posées',
                  () => _richInsertion(context, () => pedaMathSheet(context, widgetRef))),
              _toolBtn(context, '± Symboles',
                  'Symboles et opérations mathématiques',
                  () => _symbolsSheet(context)),
            ],
          ),
          const SizedBox(height: 4),
        ],
        TextFormField(
          controller: controller,
          enabled: enabled,
          minLines: minLines,
          maxLines: maxLines,
          onChanged: onChanged,
          style: const TextStyle(fontSize: 12.5, height: 1.35),
          decoration: InputDecoration(
            hintText: hint ?? '—',
            fillColor: const Color(0xFFF8FAFC),
            filled: true,
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10)),
          ),
        ),
      ],
    );
  }
}

/// Rendu HTML LÉGER en lecture seule — miroir du dangerouslySetInnerHTML web
/// (cahier journal l.2593, fiches l.3463) : gras/italique/souligné,
/// exposants/indices, puces <li>, tableaux lisibles « a | b | c », images →
/// repère 🖼. Sans dépendance externe (aucun flutter_html — build Windows sûr).
/// Rendu HTML v3 LECTURE SEULE — parité RIGOUREUSE avec le
/// dangerouslySetInnerHTML web (cahier journal, fiches) :
///   • <svg>…</svg> (figures/formes/graphiques/calligraphie insérés par le
///     mobile OU le web) → rendu RÉEL via flutter_svg ;
///   • <table class="ah-table"> (simples ET avancées : proportionnalité,
///     Pythagore, conversions, opérations posées) → vraie grille Flutter
///     avec en-têtes stylés (miroir des styles inline web) ;
///   • <span class="ah-frac"> → fraction EMPILÉE (numérateur/dénominateur) ;
///   • <span class="ah-op"> → opération posée en boîte monospace ;
///   • <div style="text-align:…"> → alignement gauche/centre/droite/justifié ;
///   • <ul>/<ol>/<li> → vraies puces / numérotation ;
///   • <img> → image réelle (data URL ou http) ;
///   • gras/italique/souligné/exposant/indice + POLICE (font-family) et
///     TAILLE (font-size) des <span style="…"> web.
class PedaHtmlText extends StatelessWidget {
  const PedaHtmlText(
      {super.key,
      this.html,
      this.fontSize = 11,
      this.color,
      this.weight,
      this.maxLines});

  final String? html;
  final double fontSize;
  final Color? color;
  final FontWeight? weight;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final String src = html ?? '';
    if (src.trim().isEmpty) {
      return Text('—',
          style: TextStyle(fontSize: fontSize, color: HelmPalette.graphite500));
    }
    final TextStyle base = TextStyle(
      fontSize: fontSize,
      height: 1.35,
      color: color ?? HelmPalette.graphite900,
      fontWeight: weight ?? FontWeight.w500,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: _buildBlocks(src, base),
    );
  }

  // ── Découpe en BLOCS (svg / table / fraction / op / listes / div-aligné) ──

  List<Widget> _buildBlocks(String src, TextStyle base) {
    final List<Widget> blocks = <Widget>[];
    final RegExp blockRe = RegExp(
      r'<svg[\s\S]*?</svg>'
      r'|<table[\s\S]*?</table>'
      r'|<ul[\s\S]*?</ul>'
      r'|<ol[\s\S]*?</ol>',
      caseSensitive: false,
    );
    int pos = 0;
    for (final RegExpMatch m in blockRe.allMatches(src)) {
      if (m.start > pos) {
        _pushTextBlocks(src.substring(pos, m.start), base, blocks);
      }
      final String t = m.group(0)!;
      final String low = t.toLowerCase();
      if (low.startsWith('<svg')) {
        blocks.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: SvgPicture.string(
            t.contains('xmlns=') ? t : t.replaceFirst('<svg', '<svg xmlns="http://www.w3.org/2000/svg"'),
            fit: BoxFit.contain,
            width: double.infinity,
            height: 110,
          ),
        ));
      } else if (low.startsWith('<table')) {
        blocks.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: _pedaHtmlTable(t, base),
        ));
      } else if (low.startsWith('<ul') || low.startsWith('<ol')) {
        final bool ordered = low.startsWith('<ol');
        final RegExp liRe = RegExp(r'<li[^>]*>([\s\S]*?)</li>', caseSensitive: false);
        final List<RegExpMatch> lis = liRe.allMatches(t).toList();
        for (int i = 0; i < lis.length; i++) {
          final String inner = lis[i].group(1)!;
          blocks.add(Padding(
            padding: const EdgeInsets.only(left: 10, bottom: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(ordered ? '${i + 1}. ' : '• ',
                    style: base.copyWith(fontWeight: FontWeight.w700)),
                Expanded(child: Text.rich(
                    TextSpan(children: _buildInline(inner, base)),
                    style: base)),
              ],
            ),
          ));
        }
      }
      pos = m.end;
    }
    if (pos < src.length) {
      _pushTextBlocks(src.substring(pos), base, blocks);
    }
    if (blocks.isEmpty) {
      blocks.add(Text('—', style: TextStyle(fontSize: fontSize, color: HelmPalette.graphite500)));
    }
    return blocks;
  }

  /// Texte/paragraphes/divs alignés/fractions/ops entre les gros blocs.
  void _pushTextBlocks(String chunk, TextStyle base, List<Widget> blocks) {
    // Fractions et opérations posées (spans balancés — ordre de position).
    final List<(int, int, String)> marks = <(int, int, String)>[
      ..._scanBalancedSpans(chunk, 'ah-frac'),
      ..._scanBalancedSpans(chunk, 'ah-op'),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    int pos = 0;
    for (final (int start, int end, String kind) in marks) {
      if (start < pos) continue;
      if (start > pos) {
        _pushAlignedText(chunk.substring(pos, start), base, blocks);
      }
      final String body = chunk.substring(start, end);
      if (kind == 'frac') {
        blocks.add(Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: _pedaFraction(body, base),
        ));
      } else {
        blocks.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: _pedaOperation(body, base),
        ));
      }
      pos = end;
    }
    if (pos < chunk.length) {
      _pushAlignedText(chunk.substring(pos), base, blocks);
    }
  }

  /// Spans balancés (class="ah-frac|ah-op") — compte les <span> imbriqués.
  List<(int, int, String)> _scanBalancedSpans(String src, String cls) {
    final List<(int, int, String)> out = <(int, int, String)>[];
    final RegExp open = RegExp('<span[^>]*class="[^"]*$cls[^"]*"[^>]*>', caseSensitive: false);
    final RegExp tag = RegExp(r'<span[^>]*>|</span>', caseSensitive: false);
    for (final RegExpMatch m in open.allMatches(src)) {
      int depth = 1;
      int idx = m.end;
      while (idx < src.length && depth > 0) {
        final RegExpMatch? t = tag.firstMatch(src.substring(idx));
        if (t == null) break;
        final String tagText = t.group(0)!;
        depth += tagText.startsWith('</') ? -1 : 1;
        idx += t.end;
        if (depth == 0) {
          out.add((m.start, idx, cls));
        }
      }
    }
    return out;
  }

  /// Paragraphes + divs alignés (text-align:left|center|right|justify).
  void _pushAlignedText(String chunk, TextStyle base, List<Widget> blocks) {
    final RegExp divRe =
        RegExp(r'<div[^>]*style="[^"]*text-align:\s*(left|center|right|justify)[^"]*"[^>]*>([\s\S]*?)</div>', caseSensitive: false);
    int pos = 0;
    for (final RegExpMatch m in divRe.allMatches(chunk)) {
      if (m.start > pos) {
        _pushLines(chunk.substring(pos, m.start), base, blocks, null);
      }
      final String align = m.group(1)!;
      final TextAlign ta = switch (align) {
        'center' => TextAlign.center,
        'right' => TextAlign.right,
        'justify' => TextAlign.justify,
        _ => TextAlign.left,
      };
      _pushLines(m.group(2)!, base, blocks, ta);
      pos = m.end;
    }
    if (pos < chunk.length) {
      _pushLines(chunk.substring(pos), base, blocks, null);
    }
  }

  void _pushLines(String chunk, TextStyle base, List<Widget> blocks, TextAlign? align) {
    final List<String> lines = chunk
        .replaceAll(RegExp(r'</p>|</h[1-6]>|</div>|<br\s*/?>|</li>|</tr>', caseSensitive: false), '\n')
        .split('\n');
    for (final String line in lines) {
      if (line.trim().isEmpty) continue;
      blocks.add(Text.rich(
        TextSpan(children: _buildInline(line, base)),
        style: base,
        textAlign: align,
        softWrap: true,
      ));
    }
  }

  // ── Rendu INLINE (spans styles + tags classiques) ──
  List<InlineSpan> _buildInline(String src, TextStyle base) {
    final List<InlineSpan> spans = <InlineSpan>[];
    final List<TextStyle> stack = <TextStyle>[base];
    final RegExp tag = RegExp(r'<[^>]+>');
    int pos = 0;
    void pushText(String s) {
      if (s.isEmpty) return;
      spans.add(TextSpan(text: pedaDecodeHtmlEntities(s), style: stack.last));
    }

    void pushImage(String t) {
      final RegExpMatch? srcM =
          RegExp(r'src="([^"]+)"', caseSensitive: false).firstMatch(t);
      final String? src = srcM?.group(1);
      if (src == null || src.isEmpty) {
        pushText(' 🖼 ');
        return;
      }
      spans.add(WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: pedaImageFromDataUrl(src, height: fontSize * 3.2),
        ),
      ));
    }

    for (final RegExpMatch m in tag.allMatches(src)) {
      if (m.start > pos) pushText(src.substring(pos, m.start));
      final String t = m[0]!.toLowerCase();
      final TextStyle cur = stack.last;
      if (t == '<br>' || t.startsWith('<br ')) {
        pushText('\n');
      } else if (t.startsWith('<img')) {
        pushImage(m[0]!);
      } else if (t.startsWith('</')) {
        if (stack.length > 1) stack.removeLast();
      } else if (t.startsWith('<span') || t.startsWith('<font')) {
        // ⭐ POLICE / TAILLE web : <span style="font-family:…;font-size:Npx">
        TextStyle next = cur;
        final RegExpMatch? styleM =
            RegExp(r'style="([^"]*)"', caseSensitive: false).firstMatch(t);
        final String style = styleM?.group(1) ?? '';
        final RegExpMatch? ff =
            RegExp(r"font-family:\s*'([^']+)'", caseSensitive: false).firstMatch(style);
        if (ff != null) {
          next = next.copyWith(fontFamily: _pedaWebFontFamily(ff.group(1)!));
        }
        final RegExpMatch? fs =
            RegExp(r'font-size:\s*(\d+(?:\.\d+)?)px', caseSensitive: false).firstMatch(style);
        if (fs != null) {
          final double px = double.tryParse(fs.group(1)!) ?? fontSize;
          // Échelle relative : 12.5px web ≈ fontSize courant.
          next = next.copyWith(fontSize: (px / 12.5) * fontSize);
        }
        final RegExpMatch? fc =
            RegExp(r'color:\s*(#[0-9a-fA-F]{3,6})', caseSensitive: false).firstMatch(style);
        if (fc != null) {
          next = next.copyWith(color: _pedaHexToColor(fc.group(1)!) ?? next.color);
        }
        stack.add(next);
      } else if (t == '<b>' || t == '<strong>') {
        stack.add(cur.copyWith(fontWeight: FontWeight.w800));
      } else if (t == '<i>' || t == '<em>') {
        stack.add(cur.copyWith(fontStyle: FontStyle.italic));
      } else if (t == '<u>') {
        stack.add(cur.copyWith(decoration: TextDecoration.underline));
      } else if (t == '<sup>') {
        stack.add(cur.copyWith(fontSize: (fontSize * 0.72), height: 1.0));
      } else if (t == '<sub>') {
        stack.add(cur.copyWith(fontSize: (fontSize * 0.72), height: 1.0));
      }
      // balises ouvertes neutres (<p>, <div>, <table>, <tr>, <td>, <span>…)
      // : le style courant reste appliqué.
      pos = m.end;
    }
    if (pos < src.length) {
      pushText(src.substring(pos));
    }
    return spans;
  }
}

/// Couleur hex web (#RGB / #RRGGBB) → Flutter Color (null si invalide).
Color? _pedaHexToColor(String hex) {
  final String h = hex.replaceAll('#', '');
  try {
    if (h.length == 6) {
      return Color(int.parse(h, radix: 16) | 0xFF000000);
    }
    if (h.length == 3) {
      final String e = h.split('').map((String c) => c + c).join();
      return Color(int.parse(e, radix: 16) | 0xFF000000);
    }
  } catch (_) {}
  return null;
}

/// Mapping famille web → famille Flutter (polices embarquées du web non
/// disponibles côté mobile — aperçu fidèle par famille proche).
String _pedaWebFontFamily(String webFont) {
  switch (webFont) {
    case 'Caveat':
    case 'Dancing Script':
    case 'Playwrite FR Moderne':
    case 'Playwrite FR Trad':
    case 'Lobster Two':
      return 'cursive';
    case 'EB Garamond':
    case 'Playfair Display':
    case 'Tinos':
      return 'serif';
    case 'Courier New':
      return 'monospace';
    default:
      return 'sans-serif';
  }
}

/// Fraction EMPILÉE (miroir du <span class="ah-frac"> web).
Widget _pedaFraction(String spanHtml, TextStyle base) {
  final RegExp innerRe = RegExp(r'<span[^>]*>([\s\S]*?)</span>');
  final List<String> parts = innerRe
      .allMatches(spanHtml)
      .map((RegExpMatch m) => _pedaStripTags(m.group(1)!))
      .where((String t) => t.trim().isNotEmpty)
      .toList();
  final String num = parts.isNotEmpty ? parts[0] : '1';
  final String den = parts.length > 1 ? parts[1] : '1';
  final TextStyle s = base.copyWith(
      fontSize: base.fontSize != null ? base.fontSize! * 1.05 : null,
      fontWeight: FontWeight.w600,
      fontFamily: 'serif');
  return Column(
    mainAxisSize: MainAxisSize.min,
    children: <Widget>[
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 5),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: Color(0xFF0F172A), width: 1.6)),
        ),
        child: Text(num, style: s),
      ),
      Container(padding: const EdgeInsets.symmetric(horizontal: 5), child: Text(den, style: s)),
    ],
  );
}

/// Opération posée en boîte (miroir du <span class="ah-op"> web).
Widget _pedaOperation(String spanHtml, TextStyle base) {
  final String plain = _pedaStripTags(
      spanHtml
          .replaceAll(RegExp(r'</tr>', caseSensitive: false), '\n')
          .replaceAll(RegExp(r'</td>', caseSensitive: false), '  '),
  );
  final List<String> lines = plain
      .split('\n')
      .map((String l) => l.trimRight())
      .where((String l) => l.trim().isNotEmpty)
      .toList();
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      border: Border.all(color: const Color(0xFFCBD5E1)),
      borderRadius: BorderRadius.circular(6),
      color: Colors.white,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (final String l in lines)
          Text(l, style: base.copyWith(fontFamily: 'monospace', fontSize: (base.fontSize ?? 11) + 1)),
      ],
    ),
  );
}

/// TABLE HTML → grille Flutter (styles inline web respectés :
/// en-têtes #eff6ff bleus/gras, première colonne grise, bordures).
Widget _pedaHtmlTable(String tableHtml, TextStyle base) {
  final RegExp trRe = RegExp(r'<tr[^>]*>([\s\S]*?)</tr>', caseSensitive: false);
  final RegExp cellRe = RegExp(r'<(td|th)[^>]*?(?:style="([^"]*)")?[^>]*>([\s\S]*?)</\1>', caseSensitive: false);
  final List<TableRow> rows = <TableRow>[];
  final TextStyle cellBase = base.copyWith(fontSize: (base.fontSize ?? 11) - 0.5);
  for (final RegExpMatch tr in trRe.allMatches(tableHtml)) {
    final List<Widget> cells = <Widget>[];
    for (final RegExpMatch c in cellRe.allMatches(tr.group(1)!)) {
      final bool isTh = c.group(1)!.toLowerCase() == 'th';
      final String style = c.group(2) ?? '';
      final bool headerBg = style.contains('#eff6ff');
      final bool firstColBg = style.contains('#f8fafc');
      Color bg = Colors.transparent;
      if (headerBg) bg = const Color(0xFFEFF6FF);
      if (firstColBg) bg = const Color(0xFFF8FAFC);
      final TextAlign ta = style.contains('text-align:left')
          ? TextAlign.left
          : TextAlign.center;
      final TextStyle ts = (isTh || headerBg || style.contains('font-weight:700'))
          ? cellBase.copyWith(fontWeight: FontWeight.w800, color: headerBg ? const Color(0xFF1E40AF) : cellBase.color)
          : cellBase;
      cells.add(Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        color: bg,
        alignment: ta == TextAlign.left ? Alignment.centerLeft : Alignment.center,
        child: Text(_pedaStripTags(c.group(3) ?? ''), style: ts, textAlign: ta),
      ));
    }
    if (cells.isEmpty) continue;
    rows.add(TableRow(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFCBD5E1))),
      ),
      children: cells,
    ));
  }
  if (rows.isEmpty) return const SizedBox.shrink();
  final int nCols = rows.first.children!.length;
  return Table(
    border: TableBorder.all(color: const Color(0xFFCBD5E1), width: 1),
    defaultVerticalAlignment: TableCellVerticalAlignment.middle,
    columnWidths: <int, TableColumnWidth>{
      for (int i = 0; i < nCols; i++) i: const FlexColumnWidth(),
    },
    children: rows,
  );
}

/// Retire les balises d'un fragment et décode les entités.
String _pedaStripTags(String html) =>
    pedaDecodeHtmlEntities(html.replaceAll(RegExp(r'<[^>]+>'), ''));

// ── Mode bilingue (piste anglophone) ─────────────────────────────────────────
// ⭐ 2026-12-15 (retour promoteur) : les onglets « Pedagogical Space » et
//    « Director Validation » (piste EN) n'apparaissent que si l'école a
//    ACTIVÉ le mode bilingue (Paramètres → Option bilingue). Source unique :
//    GET /tenant-features/check/BILINGUAL_TRACK — le backend synchronise ce
//    flag avec SettingsBilingual.isEnabled (même source que le web
//    useFeature(FeatureCode.BILINGUAL_TRACK)). Cache mémoire 5 min.

const Duration _kBilingualCacheTtl = Duration(minutes: 5);
bool? _bilingualCache;
DateTime? _bilingualCacheAt;

/// Mode bilingue activé pour l'école courante ? (fail-open : erreur réseau →
/// true pour ne jamais masquer brutalement un module déjà utilisé.)
Future<bool> pedaBilingualEnabled(WidgetRef ref) async {
  final bool? cached = _bilingualCache;
  final DateTime? at = _bilingualCacheAt;
  if (cached != null && at != null &&
      DateTime.now().difference(at) < _kBilingualCacheTtl) {
    return cached;
  }
  try {
    final Response<dynamic> res = await ref.read(apiClientProvider).dio
        .get<dynamic>('/tenant-features/check/BILINGUAL_TRACK');
    final bool enabled = res.data == true || '${res.data}'.trim() == 'true';
    _bilingualCache = enabled;
    _bilingualCacheAt = DateTime.now();
    return enabled;
  } catch (_) {
    return true; // fail-open : ne jamais casser l'accès existant
  }
}

/// Format date FR court (yyyy-MM-dd → dd/MM/yyyy).
String pedaDate(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final String d = iso.length >= 10 ? iso.substring(0, 10) : iso;
  final RegExpMatch? m =
      RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(d);
  if (m == null) return d;
  return '${m.group(3)}/${m.group(2)}/${m.group(1)}';
}

/// Badges de statut des documents pédagogiques soumis (journals, fiches,
/// registres, évaluations, cahiers de textes) — mapping exact du web
/// (DirectorPedagogyControl.tsx : SUBMITTED/VALIDATED/REJECTED).
const Map<String, ({String label, Color bg, Color fg})> kPedaDocStatusBadges =
    <String, ({String label, Color bg, Color fg})>{
  'SUBMITTED': (label: 'En attente', bg: Color(0xFFDBEAFE), fg: HelmPalette.navy800),
  'VALIDATED': (label: 'Validé', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'REJECTED': (label: 'Rejeté', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
  'DRAFT': (label: 'Brouillon', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
};

/// Libellés FR des catégories de documents pédagogiques.
const Map<String, String> kPedaDocTypeLabels = <String, String>{
  'cahier-journals': 'Cahier journal',
  'fiches': 'Fiche pédagogique',
  'registers': 'Registre d\u2019appel',
  'evaluations': 'Évaluation mensuelle',
  'cahier-textes': 'Cahier de texte',
};

/// Libellés des statuts d'emploi du temps.
const Map<String, ({String label, Color bg, Color fg})> kPedaTimetableStatusBadges =
    <String, ({String label, Color bg, Color fg})>{
  'DRAFT': (label: 'Brouillon', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
  'PUBLISHED': (label: 'Publié', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'ACTIVE': (label: 'Actif', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'ARCHIVED': (label: 'Archivé', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
};

/// Badge statut générique (fond pastille + texte coloré).
class PedaStatusBadge extends StatelessWidget {
  const PedaStatusBadge({super.key, required this.label, required this.bg, required this.fg});

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          color: fg,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

/// Badge depuis une table de mapping (fallback gris).
Widget pedaBadge(Map<String, ({String label, Color bg, Color fg})> table, String status) {
  final ({String label, Color bg, Color fg}) b =
      table[status] ?? (label: status, bg: const Color(0xFFF1F5F9), fg: const Color(0xFF475569));
  return PedaStatusBadge(label: b.label, bg: b.bg, fg: b.fg);
}

/// Jauge de taux (%) — barre colorée + pourcentage, comme le web.
class PedaRateBar extends StatelessWidget {
  const PedaRateBar({super.key, required this.label, required this.rate});

  final String label;
  final num rate;

  @override
  Widget build(BuildContext context) {
    final double v = (rate.toDouble() / 100).clamp(0.0, 1.0).toDouble();
    final Color color = rate >= 75
        ? const Color(0xFF059669)
        : rate >= 50
            ? const Color(0xFFD97706)
            : const Color(0xFFDC2626);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.graphite700,
                  ),
                ),
              ),
              Text(
                '${rate.toStringAsFixed(rate == rate.roundToDouble() ? 0 : 1)}%',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w900,
                  color: color,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: v,
              minHeight: 8,
              backgroundColor: HelmPalette.mist,
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ],
      ),
    );
  }
}

/// En-tête de section — libellé uppercase espacé, comme le web.
class PedaSectionHeader extends StatelessWidget {
  const PedaSectionHeader({super.key, required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              title.toUpperCase(),
              style: const TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w900,
                color: HelmPalette.graphite500,
                letterSpacing: 1.4,
              ),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// État vide — icône + message.
class PedaEmptyState extends StatelessWidget {
  const PedaEmptyState({super.key, required this.message, this.icon = Icons.inbox_outlined});

  final String message;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.10)),
      ),
      child: Column(
        children: <Widget>[
          Icon(icon, size: 30, color: HelmPalette.borderInput),
          const SizedBox(height: 10),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12.5,
              color: HelmPalette.graphite500,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

/// Loader centré avec message optionnel.
class PedaCenterLoader extends StatelessWidget {
  const PedaCenterLoader({super.key, this.message});

  final String? message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const CircularProgressIndicator(strokeWidth: 2.4),
            if (message != null) ...<Widget>[
              const SizedBox(height: 12),
              Text(
                message!,
                style: const TextStyle(fontSize: 12, color: HelmPalette.graphite500),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Carte statistique compacte (KPIs d'onglets).
class PedaStatCard extends StatelessWidget {
  const PedaStatCard({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    required this.bg,
    required this.fg,
    this.sub,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color bg;
  final Color fg;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, size: 14, color: fg),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: fg.withValues(alpha: 0.85),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: fg,
            ),
          ),
          if (sub != null) ...<Widget>[
            const SizedBox(height: 2),
            Text(
              sub!,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 9.5,
                color: fg.withValues(alpha: 0.75),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Rangée sélecteur « Label : [chip] [chip] … » — filtres identiques au web.
class PedaFilterRow extends StatelessWidget {
  const PedaFilterRow({
    super.key,
    required this.label,
    required this.options,
    required this.selectedId,
    required this.onSelect,
  });

  final String label;
  final List<(String, String)> options; // (id, label)
  final String? selectedId;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w800,
            color: HelmPalette.graphite500,
            letterSpacing: 0.6,
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 34,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: options.length,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (BuildContext context, int i) {
              final (String id, String lbl) = options[i];
              final bool active = id == selectedId;
              return Material(
                color: active ? HelmPalette.navySite : Colors.white,
                borderRadius: BorderRadius.circular(17),
                child: InkWell(
                  onTap: () => onSelect(id),
                  borderRadius: BorderRadius.circular(17),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(17),
                      border: Border.all(
                        color: active ? HelmPalette.navySite : HelmPalette.borderLight,
                      ),
                    ),
                    child: Center(
                      child: Text(
                        lbl,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                          color: active ? Colors.white : HelmPalette.graphite700,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Rangée d'information « Label : valeur » dans une carte de détail.
class PedaInfoRow extends StatelessWidget {
  const PedaInfoRow({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 118,
            child: Text(
              label,
              style: const TextStyle(fontSize: 11, color: HelmPalette.graphite500),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: HelmPalette.graphite900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Briques UI pour les onglets à CRUD complet (parité web 1:1).
// ═══════════════════════════════════════════════════════════════════════════

/// ⭐ 2026-12-11 v2 — INDÉPENDANCE TOTALE (demande promoteur) : télécharge le
/// PDF via l'API NESTJS DIRECTE (api.academiahelm.com, Bearer du compte)
/// puis ouvre la feuille de partage système — même pattern que le module
/// Examens (exams_pdf_repository.sharePdf). AUCUN repli sur le domaine web
/// (academiahelm.com) : si l'API est injoignable ou si la route renvoie une
/// erreur, message clair avec bouton « Réessayer » — le mobile reste 100 %
/// autonome et rend le PDF identique au web (même route, même générateur
/// backend PDFKit).
Future<void> pedaPdfShare(BuildContext context, String title, String path) async {
  final Dio dio =
      ProviderScope.containerOf(context).read(apiClientProvider).dio;
  Uint8List? bytes;
  try {
    final Response<dynamic> res = await dio.get<List<int>>(
      path,
      options: Options(
        responseType: ResponseType.bytes,
        sendTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(seconds: 120),
      ),
    );
    final dynamic d = res.data;
    if (d is Uint8List) {
      bytes = d;
    } else if (d is List<int>) {
      bytes = Uint8List.fromList(d);
    }
  } catch (_) {
    bytes = null;
  }
  if (bytes != null && bytes.isNotEmpty) {
    try {
      final Directory dir = await getTemporaryDirectory();
      // Nom de fichier assaini + horodaté (comme le module Examens).
      final String safe =
          title.replaceAll(RegExp(r'\s+'), '_').replaceAll(RegExp(r'[^\w\-]'), '');
      final File file =
          File('${dir.path}/$safe-${DateTime.now().millisecondsSinceEpoch}.pdf');
      await file.writeAsBytes(bytes, flush: true);
      await Share.shareXFiles(<XFile>[XFile(file.path)], text: title);
      return;
    } catch (_) {
      // Feuille de partage système indisponible → message d'erreur ci-dessous.
    }
  }
  // ⭐ PLUS AUCUN repli sur le domaine web (academiahelm.com supprimé) —
  // le mobile est indépendant : erreur claire + bouton Réessayer.
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).hideCurrentSnackBar();
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: const Text(
        'PDF indisponible — connexion à l\'API impossible. '
        'Vérifiez le réseau puis réessayez.',
        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
      ),
      backgroundColor: const Color(0xFF9F1239),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      action: SnackBarAction(
        label: 'Réessayer',
        textColor: Colors.white,
        onPressed: () => pedaPdfShare(context, title, path),
      ),
    ),
  );
}

/// Toast (SnackBar) — remplace `sonner` du web.
void pedaToast(BuildContext context, String message, {bool error = false}) {
  ScaffoldMessenger.of(context).hideCurrentSnackBar();
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(message,
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
      backgroundColor: error ? const Color(0xFF9F1239) : HelmPalette.navy900,
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 3),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
  );
}

/// Barre de sous-onglets internes d'un onglet (labels exacts du web).
class PedaSubTabBar extends StatelessWidget {
  const PedaSubTabBar({super.key, required this.tabs, required this.active, required this.onSelect});

  final List<(String, String)> tabs; // (id, label)
  final String active;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        itemCount: tabs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 2),
        itemBuilder: (BuildContext context, int i) {
          final (String id, String label) = tabs[i];
          final bool isActive = id == active;
          return Material(
            color: isActive ? const Color(0xFFEFF6FF) : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            child: InkWell(
              onTap: () => onSelect(id),
              borderRadius: BorderRadius.circular(9),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(9),
                  border: Border(
                    bottom: BorderSide(
                      width: 2.4,
                      color: isActive
                          ? HelmPalette.navySite
                          : Colors.transparent,
                    ),
                  ),
                ),
                child: Center(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                      color: isActive
                          ? HelmPalette.navySite
                          : HelmPalette.graphite700,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Bouton principal coloré — mapping des boutons du web (Nouvelle fiche,
/// Enregistrer, Soumettre, PDF…).
class PedaButton extends StatelessWidget {
  const PedaButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.bg = HelmPalette.navySite,
    this.fg = Colors.white,
    this.busy = false,
    this.small = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final Color bg;
  final Color fg;
  final bool busy;
  final bool small;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: onPressed == null ? const Color(0xFFCBD5E1) : bg,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        onTap: busy ? null : onPressed,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          padding: EdgeInsets.symmetric(
              horizontal: small ? 12 : 15, vertical: small ? 8 : 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (busy)
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, valueColor: AlwaysStoppedAnimation<Color>(fg)),
                )
              else if (icon != null)
                Icon(icon, size: small ? 14 : 16, color: fg),
              if (icon != null || busy) const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  fontSize: small ? 11 : 12.5,
                  fontWeight: FontWeight.w800,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// ⭐ 2026-12-14 — Code de statut CANONIQUE (PRESENT/ABSENT/EXCUSED/LATE)
/// à partir d'un code court (PM/AM/EM, PS/AS/ES…) ou plein — parité backend
/// (pedagogical-space.service : comparaison littérale des statuts). Utilisé
/// pour l'affichage des chips : l'API renvoie les statuts PLENS et les chips
/// manipulent des codes courts, il faut comparer les formes canoniques.
String pedaStatusCode(String v) {
  final String c = v.toUpperCase().trim();
  if (c == 'ABSENT' || c == 'EXCUSED' || c == 'PRESENT' || c == 'LATE') {
    return c;
  }
  if (c.isEmpty) return 'PRESENT';
  switch (c[0]) {
    case 'A':
      return 'ABSENT';
    case 'E':
      return 'EXCUSED';
    default:
      return 'PRESENT';
  }
}

/// ⭐ 2026-12-14 — PANNEAU UNIQUE (retour direction : « les sélecteurs sont
/// dans un autre conteneur, ce n'est pas professionnel » — parité web qui
/// met titre + sélecteurs + boutons + tableau dans UNE SEULE carte).
class PedaPanel extends StatelessWidget {
  const PedaPanel({
    super.key,
    this.title,
    this.trailing,
    this.controls,
    required this.child,
  });

  /// Titre de la carte (ex. « Appel Journalier », « REGISTRE D'APPEL »).
  final String? title;

  /// Widget à droite du titre (badge de statut, bouton actualiser…).
  final Widget? trailing;

  /// Barre de contrôle libre : sélecteurs + boutons (lignes composées par
  /// l'appelant — Row d'Expanded ou Wrap), rendue sous le titre.
  final Widget? controls;

  /// Contenu principal : tableau, grille, cartes…
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final bool hasHeader = title != null || trailing != null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (hasHeader) ...<Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    title ?? '',
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                        color: HelmPalette.graphite900),
                  ),
                ),
                if (trailing != null) trailing!,
              ],
            ),
            const SizedBox(height: 10),
          ],
          if (controls != null) ...<Widget>[
            controls!,
            const SizedBox(height: 12),
          ],
          Container(height: 1, color: HelmPalette.borderLight),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

/// Bouton icône compact (actions de ligne : modifier, supprimer, stock…).
class PedaIconBtn extends StatelessWidget {
  const PedaIconBtn({
    super.key,
    required this.icon,
    required this.onPressed,
    this.color = HelmPalette.graphite700,
    this.bg = const Color(0xFFF1F5F9),
    this.size = 32,
    this.iconSize = 16,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final Color color;
  final Color bg;
  final double size;
  final double iconSize;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final Widget inner = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(size / 2.6),
      ),
      child: Icon(icon, size: iconSize, color: color),
    );
    return Tooltip(
      message: tooltip ?? '',
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(size / 2.6),
        child: inner,
      ),
    );
  }
}

/// Champ texte de formulaire (modals) — style unifié du web.
class PedaField extends StatelessWidget {
  const PedaField({
    super.key,
    required this.label,
    this.controller,
    this.hint,
    this.keyboardType,
    this.maxLines = 1,
    this.required_ = false,
    this.enabled = true,
    this.validator,
    this.initialValue,
    this.suffix,
    this.onChanged,
  });

  final String label;
  final TextEditingController? controller;
  final String? hint;
  final TextInputType? keyboardType;
  final int maxLines;
  final bool required_;
  final bool enabled;
  final String? Function(String?)? validator;
  final String? initialValue;
  final Widget? suffix;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text.rich(
          TextSpan(
            text: label,
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: HelmPalette.graphite700,
            ),
            children: required_
                ? const <InlineSpan>[
                    TextSpan(
                        text: ' *',
                        style: TextStyle(
                            color: Color(0xFFDC2626), fontWeight: FontWeight.w900)),
                  ]
                : null,
          ),
        ),
        const SizedBox(height: 5),
        TextFormField(
          controller: controller,
          initialValue: initialValue,
          keyboardType: keyboardType,
          maxLines: maxLines,
          enabled: enabled,
          validator: validator,
          onChanged: onChanged,
          style: const TextStyle(fontSize: 12.5, color: HelmPalette.graphite900),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(
                fontSize: 11.5, color: HelmPalette.borderInput),
            suffixIcon: suffix,
            isDense: true,
            filled: true,
            fillColor: enabled ? Colors.white : const Color(0xFFF8FAFC),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: HelmPalette.borderLight),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: HelmPalette.borderLight),
            ),
          ),
        ),
      ],
    );
  }
}

/// Sélecteur déroulant de formulaire.
class PedaDropdown extends StatelessWidget {
  const PedaDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.required_ = false,
    this.enabled = true,
  });

  final String label;
  final String? value;
  final List<(String, String)> items; // (id, label)
  final ValueChanged<String?> onChanged;
  final bool required_;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text.rich(
          TextSpan(
            text: label,
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: HelmPalette.graphite700,
            ),
            children: required_
                ? const <InlineSpan>[
                    TextSpan(
                        text: ' *',
                        style: TextStyle(
                            color: Color(0xFFDC2626), fontWeight: FontWeight.w900)),
                  ]
                : null,
          ),
        ),
        const SizedBox(height: 5),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: enabled ? Colors.white : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: DropdownButtonFormField<String>(
            value: value,
            isExpanded: true,
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
            style: const TextStyle(
              fontSize: 12.5,
              color: HelmPalette.graphite900,
              fontWeight: FontWeight.w600,
            ),
            decoration: const InputDecoration(
              isDense: true,
              border: InputBorder.none,
              contentPadding: EdgeInsets.symmetric(vertical: 11),
            ),
            items: items
                .map(((String, String) rec) => DropdownMenuItem<String>(
                      value: rec.$1,
                      child: Text(rec.$2, overflow: TextOverflow.ellipsis),
                    ))
                .toList(),
            onChanged: enabled ? onChanged : null,
          ),
        ),
      ],
    );
  }
}

/// Boîte de confirmation brandée (ConfirmModal du web).
Future<bool> pedaConfirm(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirmer',
  String cancelLabel = 'Annuler',
  bool danger = false,
}) async {
  final bool? ok = await showDialog<bool>(
    context: context,
    builder: (BuildContext ctx) => AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: <Widget>[
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: danger ? const Color(0xFFFFE4E6) : const Color(0xFFFEF3C7),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              danger ? Icons.warning_amber_rounded : Icons.help_outline_rounded,
              size: 17,
              color: danger ? const Color(0xFF9F1239) : const Color(0xFFB45309),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(title,
                style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900)),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(ctx).size.height * 0.4,
        ),
        child: SingleChildScrollView(
          child: Text(message,
              style: const TextStyle(
                  fontSize: 12.5, height: 1.45, color: HelmPalette.graphite700)),
        ),
      ),
      actions: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            Expanded(
              child: PedaButton(
                label: cancelLabel,
                small: true,
                bg: const Color(0xFFF1F5F9),
                fg: HelmPalette.graphite700,
                onPressed: () => Navigator.of(ctx).pop(false),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: PedaButton(
                label: confirmLabel,
                small: true,
                busy: false,
                bg: danger ? const Color(0xFFDC2626) : HelmPalette.navySite,
                onPressed: () => Navigator.of(ctx).pop(true),
              ),
            ),
          ],
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// Feuille modale générique (FormModal du web) — titre + contenu scrollable
/// + footer d'actions sticky (toujours visible, jamais masqué par le clavier
/// ni par la barre système). Les boutons Annuler/Enregistrer doivent être
/// passés via [actions] au lieu d'être laissés au fond du contenu scrollable.
Future<T?> pedaSheet<T>(
  BuildContext context, {
  required String title,
  required WidgetBuilder builder,
  WidgetBuilder? actions,
  bool full = false,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (BuildContext ctx) {
      final double insets = MediaQuery.of(ctx).viewInsets.bottom;
      final double maxH = MediaQuery.of(ctx).size.height *
          (full ? 0.94 : 0.86) -
          insets;
      return Padding(
        padding: EdgeInsets.only(bottom: insets),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: maxH.clamp(320.0, double.infinity),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 12, 0),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(title,
                          style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.graphite900)),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close_rounded, size: 20),
                      color: HelmPalette.graphite500,
                    ),
                  ],
                ),
              ),
              Flexible(child: builder(ctx)),
              if (actions != null)
                Container(
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    border: Border(
                        top: BorderSide(color: Color(0xFFE2E8F0), width: 1)),
                  ),
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  child: actions(ctx),
                ),
            ],
          ),
        ),
      );
    },
  );
}

/// Canvas de signature — capture manuscrite, renvoie un dataURL PNG base64
/// (SignatureCanvas du web). `initial` affiche une signature existante.
class PedaSignaturePad extends StatefulWidget {
  const PedaSignaturePad({
    super.key,
    this.initial,
    this.width = 340,
    this.height = 150,
  });

  final String? initial;
  final double width;
  final double height;

  @override
  State<PedaSignaturePad> createState() => PedaSignaturePadState();
}

class PedaSignaturePadState extends State<PedaSignaturePad> {
  final GlobalKey _paintKey = GlobalKey();
  /// Points de chaque trait — source d'export (RenderRepaintBoundary.toImage).
  final List<List<Offset>> _strokes = <List<Offset>>[];
  /// Chemins tracés, construits incrémentalement (lissage quadratique par
  /// points milieux) — le peintre ne reconstruit jamais un trait existant.
  final List<ui.Path> _paths = <ui.Path>[];
  /// Traits actifs par identifiant de pointeur (support multi-doigts).
  final Map<int, int> _activeStroke = <int, int>{};
  /// Horloge de repaint : incrémentée à chaque point ajouté. Le CustomPaint
  /// l'écoute via CustomPainter(repaint:) → SEULE la couche du pad est
  /// re-rastérisée, sans setState ni rebuild de widget pendant le tracé.
  final ValueNotifier<int> _repaint = ValueNotifier<int>(0);
  String? _existing;

  @override
  void initState() {
    super.initState();
    _existing = widget.initial;
  }

  @override
  void dispose() {
    _repaint.dispose();
    super.dispose();
  }

  bool get isEmpty => _strokes.isEmpty && _existing == null;

  void clear() {
    setState(() {
      _strokes.clear();
      _paths.clear();
      _activeStroke.clear();
      _existing = null;
    });
    _repaint.value++;
  }

  // ── Capture du tracé : Listener brut (événements pointer immédiats) ──
  // Contrairement à onPanStart/onPanUpdate d'un GestureDetector, les events
  // arrivent DÈS LE PREMIER PIXEL : pas de zone morte de slop (~18-36 px),
  // pas d'attente de résolution de l'arène de gestes face au ListView de la
  // page ni au zoom écran global. C'est ce qui rendait le tracé « séquencé ».

  void _onPointerDown(PointerDownEvent e) {
    final bool needsRebuild = _strokes.isEmpty || _existing != null;
    if (_existing != null) {
      // Redessiner par-dessus remplace la signature existante (fini le
      // passage obligé par « Effacer la signature »).
      _existing = null;
    }
    final Offset p = e.localPosition;
    _strokes.add(<Offset>[p]);
    _activeStroke[e.pointer] = _strokes.length - 1;
    _paths.add(ui.Path()..moveTo(p.dx, p.dy));
    _repaint.value++; // point visible immédiatement (feedback au toucher)
    // Un SEUL rebuild par trait (état des boutons), JAMAIS un rebuild par
    // point : c'est lui qui saturait le raster thread sur smartphone.
    if (needsRebuild) setState(() {});
  }

  void _onPointerMove(PointerMoveEvent e) {
    final int? idx = _activeStroke[e.pointer];
    if (idx == null || idx >= _strokes.length) return;
    final List<Offset> pts = _strokes[idx];
    final Offset p = e.localPosition;
    // Anti-bruit : ignorer les micro-déplacements (< 0.7 px).
    if ((p - pts.last).distance < 0.7) return;
    pts.add(p);
    final int k = pts.length - 1; // indice du nouveau point
    final ui.Path path = _paths[idx];
    if (k < 2) {
      // Premier segment : amorcer la courbe au milieu des deux points.
      path
        ..reset()
        ..moveTo((pts[0].dx + p.dx) / 2, (pts[0].dy + p.dy) / 2);
    } else {
      // Lissage quadratique par points milieux — courbe continue sans
      // angles, même rendu que le canvas web (SignatureCanvas).
      final Offset control = pts[k - 1];
      path.quadraticBezierTo(control.dx, control.dy,
          (control.dx + p.dx) / 2, (control.dy + p.dy) / 2);
    }
    _repaint.value++;
  }

  void _onPointerEnd(PointerEvent e) {
    final int? idx = _activeStroke.remove(e.pointer);
    if (idx != null && idx < _strokes.length && _strokes[idx].length > 1) {
      // Fermer la courbe sur la position réelle du point final.
      final Offset last = _strokes[idx].last;
      _paths[idx].lineTo(last.dx, last.dy);
      _repaint.value++;
    }
  }

  /// Exporte la signature en dataURL `data:image/png;base64,…`.
  Future<String?> export() async {
    if (isEmpty) return null;
    if (_strokes.isEmpty && _existing != null) return _existing;
    try {
      final RenderObject? ro =
          _paintKey.currentContext?.findRenderObject();
      if (ro == null) return null;
      final double dpr =
          MediaQuery.of(context).devicePixelRatio.clamp(1.0, 3.0).toDouble();
      final ui.Image img = await (ro as dynamic)
          .toImage((widget.width * dpr).round(), (widget.height * dpr).round())
          as ui.Image;
      final ByteData? bd =
          await img.toByteData(format: ui.ImageByteFormat.png);
      img.dispose();
      if (bd == null) return null;
      return 'data:image/png;base64,'
          '${base64Encode(bd.buffer.asUint8List())}';
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: RawGestureDetector(
              // ⭐ Victoire immédiate de l'arène de gestes dès le premier
              //    mouvement : le ListView de la page et l'InteractiveViewer
              //    global (zoom écran) ne défilent PLUS pendant le tracé.
              gestures: <Type, GestureRecognizerFactory>{
                ImmediateMultiDragGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<
                        ImmediateMultiDragGestureRecognizer>(
                  () => ImmediateMultiDragGestureRecognizer(),
                  (ImmediateMultiDragGestureRecognizer instance) {},
                ),
              },
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: _onPointerDown,
                onPointerMove: _onPointerMove,
                onPointerUp: _onPointerEnd,
                onPointerCancel: _onPointerEnd,
                child: (_existing != null && _strokes.isEmpty)
                    ? Center(child: PedaSignatureImage(dataUrl: _existing!))
                    : RepaintBoundary(
                        key: _paintKey,
                        child: CustomPaint(
                          painter: _SignaturePainter(
                              strokes: _strokes,
                              paths: _paths,
                              repaint: _repaint),
                          child: const SizedBox.expand(),
                        ),
                      ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            if (!isEmpty)
              TextButton.icon(
                onPressed: clear,
                icon: const Icon(Icons.backspace_outlined, size: 15),
                label: const Text('Effacer la signature',
                    style: TextStyle(fontSize: 11.5)),
                style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFFDC2626)),
              ),
            const Spacer(),
            if (!isEmpty)
              const Text('✓ Signature capturée',
                  style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF047857))),
          ],
        ),
      ],
    );
  }
}

class _SignaturePainter extends CustomPainter {
  const _SignaturePainter({
    required this.strokes,
    required this.paths,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final List<List<Offset>> strokes;
  final List<ui.Path> paths;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = HelmPalette.navy900
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    // Traits lissés — chemins déjà construits (incrémentaux), aucun travail
    // de reconstruction ici : O(nb traits) par frame quel que soit le nombre
    // de points.
    for (final ui.Path path in paths) {
      canvas.drawPath(path, paint);
    }
    // Point isolé (simple tap) — cercle plein.
    final Paint dot = Paint()
      ..color = HelmPalette.navy900
      ..style = PaintingStyle.fill;
    for (final List<Offset> s in strokes) {
      if (s.length == 1) {
        canvas.drawCircle(s.first, 1.7, dot);
      }
    }
  }

  // Les repaints sont pilotés par le listenable `repaint` (incrémenté à
  // chaque point ajouté) et par les changements de structure (undo/clear).
  @override
  bool shouldRepaint(_SignaturePainter oldDelegate) =>
      oldDelegate.strokes.length != strokes.length ||
      oldDelegate.paths.length != paths.length;
}

/// Signature existante (dataURL du profil) — rendue via Image.memory.
class PedaSignatureImage extends StatelessWidget {
  const PedaSignatureImage({super.key, required this.dataUrl, this.height = 64});

  final String dataUrl;
  final double height;

  @override
  Widget build(BuildContext context) {
    final String b64 = dataUrl.contains(',')
        ? dataUrl.split(',')[1]
        : dataUrl;
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Image.memory(
        base64Decode(b64),
        height: height,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => const SizedBox(
          height: 40,
          child: Center(
            child: Text('Signature',
                style: TextStyle(
                    fontSize: 10, color: HelmPalette.graphite500)),
          ),
        ),
      ),
    );
  }
}

/// ⭐ 2026-12-12 (parité web stricte, retour promoteur « Je veux de vrais
///    tableaux, exactement comme au niveau de la version web ») — VRAI
///    DataTable, même pattern que `WebTable` (module Élèves) :
///   • bordures sur CHAQUE cellule (traits verticaux ET horizontaux) ;
///   • en-tête gris slate-50 uppercase 10px w800, hauteur 42 ;
///   • lignes aérées (min 44) sans espace vide au-dessus du contenu ;
///   • colonnes proportionnelles aux flex `widths` (fixées en px) →
///     l'en-tête et les cellules restent alignés, plus aucune colonne
///     « écrasée » sous scroll horizontal ;
///   • taps de ligne optionnels (`rowTaps`) → sélection immédiate comme
///     sur le web (sans case à cocher).
class PedaTable extends StatelessWidget {
  const PedaTable({
    super.key,
    required this.headers,
    required this.rows,
    this.widths = const <int>[],
    this.alignments,
    this.minTableWidth = 420,
    this.rowTaps,
  });

  final List<String> headers;
  final List<List<Widget>> rows;
  final List<int> widths; // flex weights
  final List<TextAlign>? alignments;
  final double minTableWidth;

  /// Tap par ligne (même index que `rows`) — sélection immédiate.
  final List<VoidCallback?>? rowTaps;

  // Dimensionnement (miroir WebTable + unité par flex du web).
  static const double _kColumnUnit = 110; // px logiques par unité de flex
  static const double _kMinTotal = 640; // largeur minimale du tableau
  static const double _kHeadingRowHeight = 42;
  static const double _kDataRowMinHeight = 44;
  static const double _kColumnSpacing = 18;
  static const double _kHorizontalMargin = 12;

  @override
  Widget build(BuildContext context) {
    assert(widths.isEmpty || widths.length == headers.length);
    final int n = headers.length;
    final List<int> flexes = widths.isEmpty
        ? List<int>.filled(n, 1)
        : widths.map((int w) => w > 0 ? w : 1).toList();
    final int sumFlex =
        flexes.fold<int>(0, (int a, int b) => a + b);
    // Largeur du tableau : max(largeur demandée, Σflex × 110, 640).
    final double computed = sumFlex * _kColumnUnit;
    final double tableWidth =
        minTableWidth > computed ? minTableWidth : (computed > _kMinTotal ? computed : _kMinTotal);
    // Colonnes proportionnelles aux flex : la place restante après les
    // marges/espaces du DataTable est répartie au prorata des flex.
    final double spacingTotal = n > 1 ? _kColumnSpacing * (n - 1) : 0.0;
    final double contentTotal =
        (tableWidth - _kHorizontalMargin * 2 - spacingTotal).clamp(120.0, double.infinity).toDouble();
    final double unit = sumFlex > 0 ? contentTotal / sumFlex : contentTotal;

    TextAlign alignFor(int col) {
      if (alignments == null || col >= alignments!.length) return TextAlign.left;
      return alignments![col];
    }

    // ⭐ PINCH-TO-ZOOM local du tableau (ZoomableTable) — le scroll
    //    horizontal interne reste actif à ×1.
    return ZoomableTable(
      child: Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: tableWidth,
          child: DataTable(
            showCheckboxColumn: false,
            headingRowColor: WidgetStateProperty.all(const Color(0xFFF8FAFC)),
            headingRowHeight: _kHeadingRowHeight,
            dataRowMinHeight: _kDataRowMinHeight,
            // ⭐ Hauteur max ILLIMITÉE : sinon le défaut (48) écraserait les
            //    cellules riches (chips matières, badges multi-lignes).
            dataRowMaxHeight: double.infinity,
            columnSpacing: _kColumnSpacing,
            horizontalMargin: _kHorizontalMargin,
            dividerThickness: 0.6,
            border: TableBorder.all(
              color: HelmPalette.borderLight.withValues(alpha: 0.55),
              width: 0.6,
              borderRadius: BorderRadius.circular(14),
            ),
            columns: <DataColumn>[
              for (int i = 0; i < n; i++)
                DataColumn(
                  label: SizedBox(
                    width: flexes[i] * unit,
                    child: Text(
                      headers[i].toUpperCase(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite500,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ),
                ),
            ],
            rows: <DataRow>[
              for (int r = 0; r < rows.length; r++)
                DataRow(
                  onSelectChanged:
                      (rowTaps != null && r < rowTaps!.length && rowTaps![r] != null)
                          ? (bool? _) => rowTaps![r]!.call()
                          : null,
                  cells: <DataCell>[
                    for (int i = 0; i < rows[r].length; i++)
                      DataCell(
                        SizedBox(
                          width: i < n ? flexes[i] * unit : flexes.last * unit,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Align(
                              alignment:
                                  alignFor(i) == TextAlign.center
                                      ? Alignment.center
                                      : alignFor(i) == TextAlign.right
                                          ? Alignment.centerRight
                                          : Alignment.centerLeft,
                              child: rows[r][i],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

/// Texte typique de cellule de tableau.
Widget pedaCellText(String text,
    {bool bold = true, Color? color, double size = 11}) {
  return Text(
    text,
    overflow: TextOverflow.ellipsis,
    maxLines: 2,
    style: TextStyle(
      fontSize: size,
      fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
      color: color ?? HelmPalette.graphite900,
    ),
  );
}

/// Bandeau d'information coloré (bannières bleues / ambre / vertes du web).
class PedaBanner extends StatelessWidget {
  const PedaBanner({
    super.key,
    required this.text,
    this.bg = const Color(0xFFEFF6FF),
    this.fg = HelmPalette.navy800,
    this.icon,
    this.trailing,
  });

  final String text;
  final Color bg;
  final Color fg;
  final IconData? icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(icon, size: 16, color: fg),
            const SizedBox(width: 9),
          ],
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                  fontSize: 11.5, height: 1.45, fontWeight: FontWeight.w600, color: fg),
            ),
          ),
          if (trailing != null) ...<Widget>[const SizedBox(width: 8), trailing!],
        ],
      ),
    );
  }
}

/// Chips de sélection multiple (classes, matières, checkboxes du web).
class PedaChipMulti extends StatelessWidget {
  const PedaChipMulti({
    super.key,
    required this.options,
    required this.selected,
    required this.onToggle,
  });

  final List<(String, String)> options; // (id, label)
  final Set<String> selected;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 7,
      runSpacing: 7,
      children: <Widget>[
        for (final (String id, String label) in options)
          Material(
            color: selected.contains(id)
                ? HelmPalette.navySite
                : Colors.white,
            borderRadius: BorderRadius.circular(15),
            child: InkWell(
              onTap: () => onToggle(id),
              borderRadius: BorderRadius.circular(15),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(
                    color: selected.contains(id)
                        ? HelmPalette.navySite
                        : HelmPalette.borderLight,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (selected.contains(id))
                      const Icon(Icons.check_rounded,
                          size: 12, color: Colors.white),
                    if (selected.contains(id)) const SizedBox(width: 4),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight:
                            selected.contains(id) ? FontWeight.w800 : FontWeight.w600,
                        color: selected.contains(id)
                            ? Colors.white
                            : HelmPalette.graphite700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
