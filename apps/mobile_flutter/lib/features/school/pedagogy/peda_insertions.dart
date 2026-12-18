import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import 'pedagogy_shared.dart';

/// ============================================================================
/// PEDA INSERTIONS v3 (2026-12-18) — parité RIGOUREUSE des insertions web
/// ============================================================================
/// Miroir mobile des dialogues d'insertion du RichTextEditor web :
///   • 📐 Figures de géométrie  (catalogue ~110 figures — API, HTML web exact)
///   • ◇  Formes Word           (35 formes, couleur/contour/taille — API)
///   • 📈 Graphiques            (repère, bâtons, circulaire, histogramme,
///                               courbe — API chart-builders)
///   • ✎  Calligraphie          (réglure simples/cahier/seyès + modèles — API)
///   • ⊞  Tableaux avancés      (proportionnalité, Pythagore, conversions — API)
///   • a/b Fractions empilées + opérations posées (builders locaux, HTML web
///     caractère-pour-caractère)
///
/// Les insertions « riches » sont transportées dans le champ texte via un
/// marqueur opaque {{raw:<base64>}} converti en HTML RÉEL à l'enregistrement
/// (pedaPlainToHtmlRich) — le web et le PDF le rendent à l'identique.
/// ============================================================================

const String _kRawMarkerOpen = '{{raw:';
const String _kRawMarkerClose = '}}';

/// Encode un bloc HTML riche en marqueur {{raw:base64}} transportable dans le
/// champ texte (le payload ne contient que [A-Za-z0-9+/=] → aucun conflit avec
/// les autres marqueurs ni l'échappement HTML).
String pedaWrapRawHtml(String html) =>
    '$_kRawMarkerOpen${base64Encode(utf8.encode(html))}$_kRawMarkerClose';

/// Décode un marqueur {{raw:…}} (repli : contenu brut si non-base64).
String? pedaUnwrapRawHtml(String marker) {
  if (!marker.startsWith(_kRawMarkerOpen) || !marker.endsWith(_kRawMarkerClose)) {
    return null;
  }
  final String payload =
      marker.substring(_kRawMarkerOpen.length, marker.length - _kRawMarkerClose.length);
  try {
    return utf8.decode(base64Decode(payload));
  } catch (_) {
    return null;
  }
}

// ── API du catalogue d'insertions (cache mémoire par session) ───────────────

class PedaGeoFigure {
  final String slug;
  final String label;
  final String keywords;
  final String svg;
  final String vb;
  PedaGeoFigure({required this.slug, required this.label, required this.keywords, required this.svg, required this.vb});
}

class PedaGeoCategory {
  final String id;
  final String label;
  final List<PedaGeoFigure> items;
  PedaGeoCategory({required this.id, required this.label, required this.items});
}

class PedaConvDef {
  final String id;
  final String group;
  final String variant;
  final String level;
  PedaConvDef({required this.id, required this.group, required this.variant, required this.level});
}

List<PedaGeoCategory>? _geoCatalogCache;
List<PedaConvDef>? _convDefsCache;

/// Catalogue des figures de géométrie (cache mémoire — 1 requête/session).
Future<List<PedaGeoCategory>?> fetchGeoCatalog(WidgetRef ref) async {
  if (_geoCatalogCache != null) return _geoCatalogCache;
  try {
    final res = await ref.read(apiClientProvider).dio
        .get<dynamic>('/pedagogy/insertions/geo-figures');
    final data = res.data as Map<String, dynamic>;
    final cats = (data['categories'] as List? ?? [])
        .map<PedaGeoCategory>((c) => PedaGeoCategory(
              id: '${c['id'] ?? ''}',
              label: '${c['label'] ?? ''}',
              items: ((c['items'] as List? ?? []))
                  .map<PedaGeoFigure>((it) => PedaGeoFigure(
                        slug: '${it['slug'] ?? ''}',
                        label: '${it['label'] ?? ''}',
                        keywords: '${it['keywords'] ?? ''}',
                        svg: '${it['svg'] ?? ''}',
                        vb: '${it['vb'] ?? '0 0 240 170'}',
                      ))
                  .toList(),
            ))
        .toList();
    _geoCatalogCache = cats;
    return cats;
  } catch (_) {
    return null;
  }
}

/// Définitions de conversions (cache mémoire — 1 requête/session).
Future<List<PedaConvDef>?> fetchConvDefs(WidgetRef ref) async {
  if (_convDefsCache != null) return _convDefsCache;
  try {
    final res = await ref.read(apiClientProvider).dio
        .get<dynamic>('/pedagogy/insertions/conversion-groups');
    final data = res.data as Map<String, dynamic>;
    final defs = <PedaConvDef>[];
    for (final g in (data['groups'] as List? ?? [])) {
      for (final d in (g['defs'] as List? ?? [])) {
        defs.add(PedaConvDef(
          id: '${d['id'] ?? ''}',
          group: '${g['id'] ?? ''}',
          variant: '${d['variant'] ?? d['label'] ?? ''}',
          level: '${d['level'] ?? ''}',
        ));
      }
    }
    _convDefsCache = defs;
    return defs;
  } catch (_) {
    return null;
  }
}

/// POST /pedagogy/insertions/build — renvoie le HTML web EXACT d'une insertion.
Future<String?> buildInsertionHtml(WidgetRef ref, String kind, Map<String, dynamic> options) async {
  try {
    final res = await ref.read(apiClientProvider).dio.post<dynamic>(
          '/pedagogy/insertions/build',
          data: {'kind': kind, 'options': options},
        );
    final data = res.data as Map<String, dynamic>;
    final html = data['html'];
    return html is String && html.isNotEmpty ? html : null;
  } catch (_) {
    return null;
  }
}

// ── Builders LOCAUX (fraction + opération posée) — HTML web caractère près ──

String _escHtml(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

String pedaBuildFraction(String num, String den) {
  final n = _escHtml(num.isEmpty ? '1' : num);
  final d = _escHtml(den.isEmpty ? '1' : den);
  return '<span class="ah-frac" contenteditable="false" style="display:inline-flex;flex-direction:column;align-items:center;vertical-align:middle;line-height:1.1;margin:0 3px;font-family:\'Cambria Math\',\'Times New Roman\',serif;font-size:0.95em;">\n'
      '<span style="padding:0 4px;border-bottom:2px solid #0f172a;">$n</span>\n'
      '<span style="padding:0 4px;">$d</span>\n'
      '</span>';
}

String pedaBuildOperation(String kind, String aStr, String bStr, {bool withResult = true, bool retenues = false}) {
  String digits(String s) => s.replaceAll(RegExp(r'\D'), '');
  final a = digits(aStr.isEmpty ? '0' : aStr);
  final b = digits(bStr.isEmpty ? '0' : bStr);
  final int A = int.tryParse(a) ?? 0;
  final int B = int.tryParse(b) ?? 0;

  if (kind == 'division') {
    final int q = B == 0 ? 0 : A ~/ B;
    final int r = A - q * B;
    final res = withResult ? '$q' : '?';
    final rest = withResult ? '$r' : '?';
    return '<span class="ah-op" style="display:inline-block;font-family:\'Courier New\',monospace;font-size:15px;line-height:1.5;color:#0f172a;border:1px solid #cbd5e1;border-radius:6px;padding:8px 12px;background:#fff;">\n'
        '<table style="border-collapse:collapse;text-align:right;"><tbody>\n'
        '<tr><td style="padding:0 10px 0 18px;border-bottom:2px solid #0f172a;font-weight:bold;">${_escHtml(a)}</td><td style="padding:0 12px;border-left:2px solid #0f172a;border-bottom:2px solid #0f172a;font-weight:bold;">${_escHtml(b)}</td></tr>\n'
        '<tr><td style="padding:6px 10px 0 18px;">${_escHtml(rest)}</td><td style="padding:6px 12px;border-left:2px solid #0f172a;font-weight:bold;color:#1d4ed8;">${_escHtml(res)}</td></tr>\n'
        '</tbody></table>\n'
        '<div style="font-size:9px;color:#64748b;margin-top:2px;">reste | quotient</div>\n'
        '</span>&nbsp;';
  }

  final sign = kind == 'addition' ? '+' : kind == 'soustraction' ? '−' : '×';
  final int result = kind == 'addition' ? A + B : kind == 'soustraction' ? A - B : A * B;
  final width = math.max(a.length, math.max(b.length + 1, '${result.abs()}'.length)) + 1;

  String row(String numStr, [String padSign = '']) {
    final pad = ' ' * math.max(0, width - numStr.length - (padSign.isNotEmpty ? 1 : 0));
    return '<tr><td style="padding:1px 10px;text-align:right;white-space:pre;font-family:\'Courier New\',monospace;">$padSign$pad${_escHtml(numStr)}</td></tr>';
  }

  String carryRow = '';
  if (retenues && kind != 'multiplication') {
    String carry = '';
    if (kind == 'addition') {
      int c = 0;
      for (int i = 0; i < math.max(a.length, b.length); i++) {
        final da = int.tryParse(i < a.length ? a[a.length - 1 - i] : '0') ?? 0;
        final db = int.tryParse(i < b.length ? b[b.length - 1 - i] : '0') ?? 0;
        final s = da + db + c;
        c = s >= 10 ? 1 : 0;
        carry = (c == 1 ? '1' : ' ') + carry;
      }
    } else {
      int borrow = 0;
      for (int i = 0; i < a.length; i++) {
        final da = int.tryParse(a[a.length - 1 - i]) ?? 0;
        final db = i < b.length ? (int.tryParse(b[b.length - 1 - i]) ?? 0) : 0;
        if (da - borrow < db) {
          carry = '1$carry';
          borrow = 1;
        } else {
          carry = ' $carry';
          borrow = 0;
        }
      }
    }
    carry = carry.trimRight();
    if (carry.trim().isNotEmpty) {
      final pad = ' ' * math.max(0, width - carry.length);
      carryRow = '<tr><td style="padding:0 10px;text-align:right;white-space:pre;font-family:\'Courier New\',monospace;font-size:11px;color:#dc2626;">$pad${_escHtml(carry.trim())}</td></tr>';
    }
  }

  final resRow = withResult
      ? row('$result')
      : '<tr><td style="padding:1px 10px;text-align:right;white-space:pre;font-family:\'Courier New\',monospace;color:#94a3b8;">${'·' * math.max(0, width - 1)}</td></tr>';

  return '<span class="ah-op" style="display:inline-block;border:1px solid #cbd5e1;border-radius:6px;padding:6px 4px;background:#fff;vertical-align:middle;">\n'
      '<table style="border-collapse:collapse;"><tbody>\n'
      '$carryRow\n'
      '${row(a)}\n'
      '${row(b, sign)}\n'
      '<tr><td colspan="1" style="border-top:2px solid #0f172a;"></td></tr>\n'
      '$resRow\n'
      '</tbody></table>\n'
      '</span>&nbsp;';
}

// ── Bibliothèques de choix (miroir web) ─────────────────────────────────────

/// 14 polices du web RichTextEditor (FONT_OPTIONS).
const List<Map<String, String>> kPedaFontOptions = <Map<String, String>>[
  {'label': 'Playwrite FR Moderne — cursive', 'value': 'Playwrite FR Moderne'},
  {'label': 'Playwrite FR Trad — cursive', 'value': 'Playwrite FR Trad'},
  {'label': 'Comic Neue — script enfantine', 'value': 'Comic Neue'},
  {'label': 'Montserrat — moderne', 'value': 'Montserrat'},
  {'label': 'Playfair Display — élégante', 'value': 'Playfair Display'},
  {'label': 'EB Garamond — classique', 'value': 'EB Garamond'},
  {'label': 'Merriweather — lecture', 'value': 'Merriweather'},
  {'label': 'Dancing Script — script', 'value': 'Dancing Script'},
  {'label': 'Caveat — manuscrite', 'value': 'Caveat'},
  {'label': 'Patrick Hand — école', 'value': 'Patrick Hand'},
  {'label': 'Lobster Two — titre', 'value': 'Lobster Two'},
  {'label': 'Arimo — type Arial', 'value': 'Arimo'},
  {'label': 'Tinos — type Times', 'value': 'Tinos'},
  {'label': 'Carlito — type Calibri', 'value': 'Carlito'},
];

/// Tailles du web (SIZE_OPTIONS).
const List<int> kPedaSizeOptions = <int>[8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48, 56, 72];

/// Palette du web ShapesDialog.
const List<String> kPedaShapeColors = <String>[
  '#2563eb', '#1e3a8a', '#16a34a', '#059669', '#d97706',
  '#b45309', '#dc2626', '#db2777', '#9333ea', '#475569', '#111827',
  '#f59e0b', '#10b981', '#ffffff',
];

/// 35 formes Word du web (id + libellé — le corps SVG est généré côté API).
const List<Map<String, String>> kPedaShapes = <Map<String, String>>[
  {'id': 'rect', 'label': 'Rectangle'}, {'id': 'rect-arrondi', 'label': 'Rectangle arrondi'},
  {'id': 'ellipse', 'label': 'Ellipse'}, {'id': 'cercle', 'label': 'Cercle'},
  {'id': 'triangle', 'label': 'Triangle'}, {'id': 'triangle-rectangle', 'label': 'Triangle rectangle'},
  {'id': 'losange', 'label': 'Losange'}, {'id': 'parallelogramme', 'label': 'Parallélogramme'},
  {'id': 'trapeze', 'label': 'Trapèze'}, {'id': 'pentagone', 'label': 'Pentagone'},
  {'id': 'hexagone', 'label': 'Hexagone'}, {'id': 'octogone', 'label': 'Octogone'},
  {'id': 'croix', 'label': 'Croix'},
  {'id': 'fleche-droite', 'label': 'Flèche droite'}, {'id': 'fleche-gauche', 'label': 'Flèche gauche'},
  {'id': 'fleche-haut', 'label': 'Flèche haut'}, {'id': 'fleche-bas', 'label': 'Flèche bas'},
  {'id': 'fleche-double', 'label': 'Double flèche'}, {'id': 'chevron', 'label': 'Chevron'},
  {'id': 'etoile5', 'label': 'Étoile 5 branches'}, {'id': 'etoile6', 'label': 'Étoile 6 branches'},
  {'id': 'eclat12', 'label': 'Éclat (12 branches)'}, {'id': 'sceau8', 'label': 'Sceau (8 branches)'},
  {'id': 'legende-rect', 'label': 'Légende rectangle'}, {'id': 'legende-ellipse', 'label': 'Légende ellipse'},
  {'id': 'legende-nuee', 'label': 'Bulle de pensée'}, {'id': 'bandeau', 'label': 'Bandeau'},
  {'id': 'coeur', 'label': 'Cœur'}, {'id': 'eclair', 'label': 'Éclair'},
  {'id': 'soleil', 'label': 'Soleil'}, {'id': 'lune', 'label': 'Lune'},
  {'id': 'nuage', 'label': 'Nuage'}, {'id': 'sourire', 'label': 'Sourire'},
  {'id': 'ecusson', 'label': 'Écusson'},
  {'id': 'cube', 'label': 'Cube'}, {'id': 'cylindre', 'label': 'Cylindre'},
];

// ── UI partagée des sheets ──────────────────────────────────────────────────

Future<T?> pedaInsertionSheet<T>(BuildContext context, Widget Function(BuildContext) builder) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (BuildContext ctx) => SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 14, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom * 0.2),
        child: builder(ctx),
      ),
    ),
  );
}

Widget pedaSheetTitle(String title, String subtitle) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(title,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: HelmPalette.graphite900)),
        const SizedBox(height: 2),
        Text(subtitle,
            style: const TextStyle(fontSize: 10.5, color: HelmPalette.graphite500)),
        const SizedBox(height: 10),
      ],
    );

Widget pedaColorRow(String label, String current, ValueChanged<String> onPick) {
  return Row(
    children: <Widget>[
      Text(label, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: HelmPalette.graphite700)),
      const SizedBox(width: 8),
      Expanded(
        child: Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            for (final String c in kPedaShapeColors)
              GestureDetector(
                onTap: () => onPick(c),
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: Color(int.parse(c.substring(1), radix: 16) | 0xFF000000),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: current == c ? Colors.blue : Colors.grey.shade300,
                      width: current == c ? 2.4 : 1,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ],
  );
}

// ── Sheets d'insertion ──────────────────────────────────────────────────────

/// Sheet du catalogue de figures de géométrie (recherche + catégories,
/// miroir web FigureLibraryDialog) → {{raw:<HTML web exact>}}.
Future<String?> pedaFigureSheet(BuildContext context, WidgetRef ref) {
  return pedaInsertionSheet<String>(context, (BuildContext ctx) {
    return _FigureCatalogSheet(onPick: (PedaGeoFigure f) {
      final String html =
          '<span class="ah-fig" contenteditable="false" data-geo="${f.slug}" title="${_escHtml(f.label)}" '
          'style="display:block;max-width:100%;"><svg viewBox="${f.vb}" style="max-width:100%;max-height:100%;height:auto;" xmlns="http://www.w3.org/2000/svg">${f.svg}</svg></span>&nbsp;';
      Navigator.pop(ctx, html);
    });
  });
}

class _FigureCatalogSheet extends ConsumerStatefulWidget {
  const _FigureCatalogSheet({required this.onPick});
  final ValueChanged<PedaGeoFigure> onPick;
  @override
  ConsumerState<_FigureCatalogSheet> createState() => _FigureCatalogSheetState();
}

class _FigureCatalogSheetState extends ConsumerState<_FigureCatalogSheet> {
  List<PedaGeoCategory>? _cats;
  String _query = '';
  String _activeCat = 'all';

  @override
  void initState() {
    super.initState();
    fetchGeoCatalog(ref).then((List<PedaGeoCategory>? c) {
      if (mounted) setState(() => _cats = c);
    });
  }

  String _norm(String s) {
    final String lower = s.toLowerCase();
    const Map<String, String> accents = <String, String>{
      'é': 'e', 'è': 'e', 'ê': 'e', 'à': 'a', 'â': 'a', 'î': 'i', 'ï': 'i',
      'ô': 'o', 'ö': 'o', 'û': 'u', 'ü': 'u', 'ç': 'c',
    };
    final StringBuffer buf = StringBuffer();
    for (final int rune in lower.runes) {
      final String ch = String.fromCharCode(rune);
      buf.write(accents[ch] ?? ch);
    }
    return buf.toString();
  }

  @override
  Widget build(BuildContext context) {
    final List<PedaGeoFigure> all = (_cats ?? const <PedaGeoCategory>[])
        .expand<PedaGeoFigure>((PedaGeoCategory c) => c.items)
        .toList();
    final List<String> terms =
        _norm(_query).trim().split(RegExp(r'\s+')).where((String t) => t.isNotEmpty).toList();
    final List<PedaGeoFigure> items = all.where((PedaGeoFigure f) {
      if (_activeCat != 'all' && _activeCat != f.slug) {
        // filtrage par catégorie géré ci-dessous via parentIndex
      }
      return true;
    }).toList();
    final bool searching = terms.isNotEmpty;
    final List<PedaGeoFigure> filtered = searching
        ? items.where((PedaGeoFigure f) {
            final String hay = _norm('${f.label} ${f.keywords}');
            return terms.every((String t) => hay.contains(t));
          }).toList()
        : (_activeCat == 'all'
            ? items
            : all.where((PedaGeoFigure f) => _catOf(f.slug) == _activeCat).toList());

    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.78,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          pedaSheetTitle('Figures de géométrie',
              'Catalogue complet de la maternelle au CM2 — insertion identique au web'),
          TextField(
            onChanged: (String v) => setState(() => _query = v),
            decoration: const InputDecoration(
              hintText: 'Rechercher une figure (ex : triangle, cercle, cube…)',
              isDense: true,
              prefixIcon: Icon(Icons.search, size: 18),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 34,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: <Widget>[
                for (final PedaGeoCategory c in _cats ?? const <PedaGeoCategory>[])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text('${c.label} (${c.items.length})',
                          style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700)),
                      selected: !searching && _activeCat == c.id,
                      onSelected: (_) => setState(() { _activeCat = c.id; _query = ''; }),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _cats == null
                ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                : filtered.isEmpty
                    ? const Center(
                        child: Text('Aucune figure pour cette recherche',
                            style: TextStyle(fontSize: 12, color: HelmPalette.graphite500)))
                    : GridView.builder(
                        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 150, childAspectRatio: 1.25, crossAxisSpacing: 8, mainAxisSpacing: 8),
                        itemCount: filtered.length,
                        itemBuilder: (BuildContext c2, int i) {
                          final PedaGeoFigure f = filtered[i];
                          return InkWell(
                            onTap: () => widget.onPick(f),
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              decoration: BoxDecoration(
                                color: const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: HelmPalette.borderLight),
                              ),
                              padding: const EdgeInsets.all(6),
                              child: Column(
                                children: <Widget>[
                                  Expanded(
                                    child: SvgPicture.string(
                                      '<svg viewBox="${f.vb}" xmlns="http://www.w3.org/2000/svg">${f.svg}</svg>',
                                      fit: BoxFit.contain,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(f.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: HelmPalette.graphite700)),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  String? _catOfSlugCache;
  final Map<String, String> _slugToCat = <String, String>{};

  String _catOf(String slug) {
    if (_slugToCat.isEmpty) {
      for (final PedaGeoCategory c in _cats ?? const <PedaGeoCategory>[]) {
        for (final PedaGeoFigure f in c.items) {
          _slugToCat[f.slug] = c.id;
        }
      }
    }
    _catOfSlugCache = _slugToCat[slug];
    return _catOfSlugCache ?? '';
  }
}

/// Sheet FORMES Word (couleur remplissage/contour + épaisseur + taille) → API.
Future<String?> pedaShapeSheet(BuildContext context, WidgetRef ref) {
  return pedaInsertionSheet<String>(context, (BuildContext ctx) {
    return _ShapeSheet(onPick: (String shapeId, String fill, String stroke, double sw, int size) async {
      final String? html = await buildInsertionHtml(ref, 'shape', <String, dynamic>{
        'shapeId': shapeId, 'fill': fill, 'stroke': stroke, 'borderWidth': sw, 'size': size,
      });
      if (ctx.mounted) Navigator.pop(ctx, html);
    });
  });
}

class _ShapeSheet extends StatefulWidget {
  const _ShapeSheet({required this.onPick});
  final Future<void> Function(String shapeId, String fill, String stroke, double sw, int size) onPick;
  @override
  State<_ShapeSheet> createState() => _ShapeSheetState();
}

class _ShapeSheetState extends State<_ShapeSheet> {
  String _fill = '#2563eb';
  String _stroke = '#1e3a8a';
  double _sw = 2;
  int _size = 160;
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.78,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          pedaSheetTitle('Insérer une forme', 'Formes comme dans Word — couleur, contour et taille au choix'),
          pedaColorRow('Remplissage', _fill, (String c) => setState(() => _fill = c)),
          const SizedBox(height: 6),
          pedaColorRow('Contour', _stroke, (String c) => setState(() => _stroke = c)),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              const Text('Épaisseur', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: HelmPalette.graphite700)),
              Expanded(
                child: Slider(
                  value: _sw,
                  min: 0,
                  max: 8,
                  divisions: 8,
                  label: '${_sw.round()}',
                  onChanged: (double v) => setState(() => _sw = v),
                ),
              ),
              const SizedBox(width: 10),
              const Text('Taille', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: HelmPalette.graphite700)),
              Expanded(
                child: Slider(
                  value: _size.toDouble(),
                  min: 60,
                  max: 480,
                  divisions: 14,
                  label: '$_size px',
                  onChanged: (double v) => setState(() => _size = v.round()),
                ),
              ),
            ],
          ),
          Expanded(
            child: GridView.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 110, childAspectRatio: 1.05, crossAxisSpacing: 8, mainAxisSpacing: 8),
              itemCount: kPedaShapes.length,
              itemBuilder: (BuildContext c2, int i) {
                final Map<String, String> s = kPedaShapes[i];
                return InkWell(
                  onTap: _busy
                      ? null
                      : () async {
                          setState(() => _busy = true);
                          await widget.onPick(s['id']!, _fill, _stroke, _sw, _size);
                          if (mounted) setState(() => _busy = false);
                        },
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: HelmPalette.borderLight),
                    ),
                    padding: const EdgeInsets.all(6),
                    child: Column(
                      children: <Widget>[
                        Expanded(
                          child: FutureBuilder<String?>(
                            // vignette générée par l'API (même SVG que l'insertion)
                            future: buildInsertionSvgPreview(s['id']!, _fill, _stroke, _sw),
                            builder: (BuildContext c3, AsyncSnapshot<String?> snap) {
                              final String? svg = snap.data;
                              return svg != null && svg.isNotEmpty
                                  ? SvgPicture.string(svg, fit: BoxFit.contain)
                                  : const Icon(Icons.category_outlined, size: 22, color: Colors.grey);
                            },
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(s['label']!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: HelmPalette.graphite700)),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Vignette d'une forme — reconstruit le SVG localement depuis l'API? Pour la
/// grille, on appelle /build une seule fois par forme (léger) et on extrait le
/// <svg>…</svg> pour prévisualisation.
Future<String?> buildInsertionSvgPreview(String shapeId, String fill, String stroke, double sw) async {
  final String html = _shapePreviewCache['$shapeId|$fill|$stroke|$sw'] ?? '';
  if (html.isNotEmpty) return _extractSvg(html);
  return null;
}

final Map<String, String> _shapePreviewCache = <String, String>{};

/// Précharge (une fois) les vignettes des formes avec les couleurs courantes.
Future<void> preloadShapePreviews(WidgetRef ref, String fill, String stroke, double sw) async {
  for (final Map<String, String> s in kPedaShapes) {
    final String key = '${s['id']}|$fill|$stroke|$sw';
    if (_shapePreviewCache.containsKey(key)) continue;
    final String? html = await buildInsertionHtml(ref, 'shape', <String, dynamic>{
      'shapeId': s['id'], 'fill': fill, 'stroke': stroke, 'borderWidth': sw, 'size': 160,
    });
    if (html != null) _shapePreviewCache[key] = html;
  }
}

RegExp _svgRegex = RegExp(r'<svg[\s\S]*?</svg>', caseSensitive: false);

String? _extractSvg(String html) {
  final RegExpMatch? m = _svgRegex.firstMatch(html);
  return m?.group(0);
}

/// Sheet GRAPHIQUES (bâtons, circulaire, histogramme, courbe) → API.
Future<String?> pedaGraphSheet(BuildContext context, WidgetRef ref) {
  return pedaInsertionSheet<String>(context, (BuildContext ctx) {
    return _GraphSheet(onPick: (String tab, List<Map<String, dynamic>> rows, String title, bool colors) async {
      final String? html = await buildInsertionHtml(ref, 'graph', <String, dynamic>{
        'tab': tab, 'rows': rows, 'title': title, 'colors': colors,
      });
      if (ctx.mounted) Navigator.pop(ctx, html);
    });
  });
}

class _GraphSheet extends StatefulWidget {
  const _GraphSheet({required this.onPick});
  final Future<void> Function(String tab, List<Map<String, dynamic>> rows, String title, bool colors) onPick;
  @override
  State<_GraphSheet> createState() => _GraphSheetState();
}

class _GraphSheetState extends State<_GraphSheet> {
  String _tab = 'batons';
  String _title = 'Animaux préférés de la classe';
  bool _colors = true;
  bool _busy = false;
  List<Map<String, dynamic>> _rows = <Map<String, dynamic>>[
    {'label': 'Chien', 'value': 12}, {'label': 'Chat', 'value': 9},
    {'label': 'Oiseau', 'value': 5}, {'label': 'Poisson', 'value': 3},
  ];

  static const Map<String, String> _tabDefaults = <String, String>{
    'batons': 'Animaux préférés de la classe',
    'circulaire': 'Loisirs préférés de la classe',
    'histogramme': 'Notes du contrôle (effectifs)',
    'courbe': 'Températures de la semaine (°C)',
  };

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.82,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          pedaSheetTitle('Graphiques et diagrammes', 'Bâtons, circulaire, histogramme, courbe — identiques au web'),
          Wrap(
            spacing: 6,
            children: <Widget>[
              for (final MapEntry<String, String> t in _tabDefaults.entries)
                ChoiceChip(
                  label: Text(_tabLabel(t.key), style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700)),
                  selected: _tab == t.key,
                  onSelected: (_) {
                    setState(() {
                      _tab = t.key;
                      _title = t.value;
                      if (t.key == 'circulaire') {
                        _rows = <Map<String, dynamic>>[
                          {'label': 'Sport', 'value': 12}, {'label': 'Lecture', 'value': 7},
                          {'label': 'Jeux', 'value': 15}, {'label': 'Musique', 'value': 6},
                        ];
                      } else if (t.key == 'histogramme') {
                        _rows = <Map<String, dynamic>>[
                          {'label': '[0 ; 10[', 'value': 3}, {'label': '[10 ; 20[', 'value': 7},
                          {'label': '[20 ; 30[', 'value': 12}, {'label': '[30 ; 40[', 'value': 5},
                        ];
                      } else if (t.key == 'courbe') {
                        _rows = <Map<String, dynamic>>[
                          {'label': 'Lun', 'value': 22}, {'label': 'Mar', 'value': 24},
                          {'label': 'Mer', 'value': 21}, {'label': 'Jeu', 'value': 25},
                          {'label': 'Ven', 'value': 28}, {'label': 'Sam', 'value': 26},
                          {'label': 'Dim', 'value': 23},
                        ];
                      } else {
                        _rows = <Map<String, dynamic>>[
                          {'label': 'Chien', 'value': 12}, {'label': 'Chat', 'value': 9},
                          {'label': 'Oiseau', 'value': 5}, {'label': 'Poisson', 'value': 3},
                        ];
                      }
                    });
                  },
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: TextEditingController(text: _title),
            decoration: const InputDecoration(labelText: 'Titre', isDense: true, border: OutlineInputBorder()),
            onChanged: (String v) => _title = v,
          ),
          if (_tab == 'batons') ...<Widget>[
            CheckboxListTile(
              dense: true,
              visualDensity: VisualDensity.compact,
              title: const Text('Couleurs variées par bâton', style: TextStyle(fontSize: 11.5)),
              value: _colors,
              onChanged: (bool? v) => setState(() => _colors = v ?? true),
            ),
          ],
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              const Text('Données', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: HelmPalette.graphite700)),
              const Spacer(),
              InkWell(
                onTap: () => setState(() => _rows = <Map<String, dynamic>>[..._rows, <String, dynamic>{'label': '', 'value': 0}]),
                child: const Text('+ Ligne', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF0D9488))),
              ),
            ],
          ),
          Expanded(
            child: ListView.builder(
              itemCount: _rows.length,
              itemBuilder: (BuildContext c2, int i) {
                return Row(
                  children: <Widget>[
                    Expanded(
                      child: TextFormField(
                        initialValue: '${_rows[i]['label'] ?? ''}',
                        decoration: InputDecoration(
                          hintText: _tab == 'histogramme' ? '[10 ; 20[' : 'Libellé',
                          isDense: true,
                          border: const OutlineInputBorder(),
                        ),
                        onChanged: (String v) => _rows[i]['label'] = v,
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 64,
                      child: TextFormField(
                        initialValue: '${_rows[i]['value'] ?? 0}',
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
                        onChanged: (String v) => _rows[i]['value'] = int.tryParse(v) ?? 0,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.remove_circle_outline, size: 18, color: Colors.redAccent),
                      onPressed: () => setState(() => _rows.removeAt(i)),
                    ),
                  ],
                );
              },
            ),
          ),
          SizedBox(
            width: double.infinity,
            child: PedaButton(
              label: _busy ? 'Insertion…' : 'Insérer le graphique',
              icon: Icons.insert_chart_outlined,
              onPressed: _busy
                  ? null
                  : () async {
                      setState(() => _busy = true);
                      await widget.onPick(_tab, _rows, _title, _colors);
                      if (mounted) setState(() => _busy = false);
                    },
            ),
          ),
        ],
      ),
    );
  }

  String _tabLabel(String k) => switch (k) {
        'batons' => 'Bâtons',
        'circulaire' => 'Circulaire',
        'histogramme' => 'Histogramme',
        'courbe' => 'Courbe',
        _ => k,
      };
}

/// Sheet CALLIGRAPHIE (réglure + modèles) → API.
Future<String?> pedaCalligraphySheet(BuildContext context, WidgetRef ref) {
  return pedaInsertionSheet<String>(context, (BuildContext ctx) {
    return _CalligraphySheet(onPick: (Map<String, dynamic> opts) async {
      final String? html = await buildInsertionHtml(ref, 'calligraphy', opts);
      if (ctx.mounted) Navigator.pop(ctx, html);
    });
  });
}

class _CalligraphySheet extends StatefulWidget {
  const _CalligraphySheet({required this.onPick});
  final Future<void> Function(Map<String, dynamic> opts) onPick;
  @override
  State<_CalligraphySheet> createState() => _CalligraphySheetState();
}

class _CalligraphySheetState extends State<_CalligraphySheet> {
  String _lineStyle = 'seyes';
  int _linesCount = 4;
  String _interligne = 'moyen';
  String _writingStyle = 'script';
  String _modelText = 'a b c d e f g h i j k l m n o p q r s t u v w x y z';
  String _placement = 'chaque';
  String _renderMode = 'copier';
  bool _busy = false;

  static const List<Map<String, String>> _presets = <Map<String, String>>[
    {'label': 'Alphabet script (minuscules)', 'text': 'a b c d e f g h i j k l m n o p q r s t u v w x y z', 'style': 'script'},
    {'label': 'Alphabet script (majuscules)', 'text': 'A B C D E F G H I J K L M N O P Q R S T U V W X Y Z', 'style': 'script'},
    {'label': 'Alphabet cursive', 'text': 'a b c d e f g h i j k l m n o p q r s t u v w x y z', 'style': 'cursive'},
    {'label': 'Chiffres', 'text': '0 1 2 3 4 5 6 7 8 9', 'style': 'script'},
    {'label': 'Voyelles', 'text': 'a e i o u', 'style': 'cursive'},
    {'label': 'Mots simples (CP)', 'text': 'papa maman école chat loup', 'style': 'cursive'},
    {'label': 'Prénom / ligne vierge', 'text': '', 'style': 'script'},
  ];

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.82,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            pedaSheetTitle('Calligraphie', 'Réglure simples / cahier / seyès avec modèles — identique au web'),
            Wrap(
              spacing: 6,
              children: <Widget>[
                ChoiceChip(label: const Text('Simples', style: TextStyle(fontSize: 10.5)), selected: _lineStyle == 'simples', onSelected: (_) => setState(() => _lineStyle = 'simples')),
                ChoiceChip(label: const Text('Cahier', style: TextStyle(fontSize: 10.5)), selected: _lineStyle == 'cahier', onSelected: (_) => setState(() => _lineStyle = 'cahier')),
                ChoiceChip(label: const Text('Seyès', style: TextStyle(fontSize: 10.5)), selected: _lineStyle == 'seyes', onSelected: (_) => setState(() => _lineStyle = 'seyes')),
                const SizedBox(width: 6),
                ChoiceChip(label: const Text('Interligne petit', style: TextStyle(fontSize: 10.5)), selected: _interligne == 'petit', onSelected: (_) => setState(() => _interligne = 'petit')),
                ChoiceChip(label: const Text('moyen', style: TextStyle(fontSize: 10.5)), selected: _interligne == 'moyen', onSelected: (_) => setState(() => _interligne = 'moyen')),
                ChoiceChip(label: const Text('grand', style: TextStyle(fontSize: 10.5)), selected: _interligne == 'grand', onSelected: (_) => setState(() => _interligne = 'grand')),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                const Text('Lignes :', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: HelmPalette.graphite700)),
                IconButton(onPressed: () => setState(() => _linesCount = (_linesCount - 1).clamp(1, 30)), icon: const Icon(Icons.remove_circle_outline, size: 18)),
                Text('$_linesCount', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900)),
                IconButton(onPressed: () => setState(() => _linesCount = (_linesCount + 1).clamp(1, 30)), icon: const Icon(Icons.add_circle_outline, size: 18)),
                const SizedBox(width: 14),
                Wrap(
                  spacing: 6,
                  children: <Widget>[
                    ChoiceChip(label: const Text('Script', style: TextStyle(fontSize: 10.5)), selected: _writingStyle == 'script', onSelected: (_) => setState(() => _writingStyle = 'script')),
                    ChoiceChip(label: const Text('Cursive', style: TextStyle(fontSize: 10.5)), selected: _writingStyle == 'cursive', onSelected: (_) => setState(() => _writingStyle = 'cursive')),
                    ChoiceChip(label: const Text('Cursive trad.', style: TextStyle(fontSize: 10.5)), selected: _writingStyle == 'cursiveTrad', onSelected: (_) => setState(() => _writingStyle = 'cursiveTrad')),
                    ChoiceChip(label: const Text('Aucun modèle', style: TextStyle(fontSize: 10.5)), selected: _writingStyle == 'aucun', onSelected: (_) => setState(() => _writingStyle = 'aucun')),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              children: <Widget>[
                ChoiceChip(label: const Text('Sur chaque ligne', style: TextStyle(fontSize: 10.5)), selected: _placement == 'chaque', onSelected: (_) => setState(() => _placement = 'chaque')),
                ChoiceChip(label: const Text('Première ligne', style: TextStyle(fontSize: 10.5)), selected: _placement == 'premiere', onSelected: (_) => setState(() => _placement = 'premiere')),
                ChoiceChip(label: const Text('En continu', style: TextStyle(fontSize: 10.5)), selected: _placement == 'continu', onSelected: (_) => setState(() => _placement = 'continu')),
                const SizedBox(width: 6),
                ChoiceChip(label: const Text('À copier (gris)', style: TextStyle(fontSize: 10.5)), selected: _renderMode == 'copier', onSelected: (_) => setState(() => _renderMode = 'copier')),
                ChoiceChip(label: const Text('À tracer (pointillé)', style: TextStyle(fontSize: 10.5)), selected: _renderMode == 'tracer', onSelected: (_) => setState(() => _renderMode = 'tracer')),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final Map<String, String> p in _presets)
                  ActionChip(
                    label: Text(p['label']!, style: const TextStyle(fontSize: 10)),
                    onPressed: () => setState(() {
                      _modelText = p['text']!;
                      _writingStyle = p['style']!;
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: TextEditingController(text: _modelText),
              decoration: const InputDecoration(labelText: 'Modèle écrit', isDense: true, border: OutlineInputBorder()),
              onChanged: (String v) => _modelText = v,
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: PedaButton(
                label: _busy ? 'Insertion…' : 'Insérer la feuille de calligraphie',
                icon: Icons.draw_outlined,
                onPressed: _busy
                    ? null
                    : () async {
                        setState(() => _busy = true);
                        await widget.onPick(<String, dynamic>{
                          'lineStyle': _lineStyle,
                          'linesCount': _linesCount,
                          'interligne': _interligne,
                          'writingStyle': _writingStyle,
                          'modelText': _modelText,
                          'placement': _placement,
                          'renderMode': _renderMode,
                        });
                        if (mounted) setState(() => _busy = false);
                      },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Sheet MATHS (fractions empilées + opérations posées + symboles) — builders
/// LOCAUX identiques au web MathPanel.
Future<String?> pedaMathSheet(BuildContext context, WidgetRef ref) {
  return pedaInsertionSheet<String>(context, (BuildContext ctx) {
    return _MathSheet(onPick: (String html) => Navigator.pop(ctx, html));
  });
}

class _MathSheet extends StatefulWidget {
  const _MathSheet({required this.onPick});
  final ValueChanged<String> onPick;
  @override
  State<_MathSheet> createState() => _MathSheetState();
}

class _MathSheetState extends State<_MathSheet> {
  String _mode = 'fraction';
  String _num = '3';
  String _den = '4';
  String _opKind = 'addition';
  final TextEditingController _a = TextEditingController(text: '245');
  final TextEditingController _b = TextEditingController(text: '137');
  bool _withResult = true;
  bool _retenues = false;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.72,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            pedaSheetTitle('Mathématiques', 'Fractions empilées, opérations posées (avec retenues) — identiques au web'),
            Wrap(
              spacing: 6,
              children: <Widget>[
                ChoiceChip(label: const Text('Fraction', style: TextStyle(fontSize: 10.5)), selected: _mode == 'fraction', onSelected: (_) => setState(() => _mode = 'fraction')),
                ChoiceChip(label: const Text('Opération posée', style: TextStyle(fontSize: 10.5)), selected: _mode == 'operation', onSelected: (_) => setState(() => _mode = 'operation')),
              ],
            ),
            const SizedBox(height: 10),
            if (_mode == 'fraction') ...<Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: TextEditingController(text: _num),
                      decoration: const InputDecoration(labelText: 'Numérateur', isDense: true, border: OutlineInputBorder()),
                      onChanged: (String v) => _num = v,
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: Text('⁄', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                  ),
                  Expanded(
                    child: TextField(
                      controller: TextEditingController(text: _den),
                      decoration: const InputDecoration(labelText: 'Dénominateur', isDense: true, border: OutlineInputBorder()),
                      onChanged: (String v) => _den = v,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: PedaButton(
                  label: 'Insérer la fraction',
                  icon: Icons.functions,
                  onPressed: () => widget.onPick(pedaBuildFraction(_num, _den)),
                ),
              ),
            ] else ...<Widget>[
              Wrap(
                spacing: 6,
                children: <Widget>[
                  for (final MapEntry<String, String> k in const <String, String>{
                    'addition': '+ Addition',
                    'soustraction': '− Soustraction',
                    'multiplication': '× Multiplication',
                    'division': '÷ Division',
                  }.entries)
                    ChoiceChip(
                      label: Text(k.value, style: const TextStyle(fontSize: 10.5)),
                      selected: _opKind == k.key,
                      onSelected: (_) => setState(() => _opKind = k.key),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _a,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Opérande A', isDense: true, border: OutlineInputBorder()),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _b,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Opérande B', isDense: true, border: OutlineInputBorder()),
                    ),
                  ),
                ],
              ),
              CheckboxListTile(
                dense: true,
                visualDensity: VisualDensity.compact,
                title: const Text('Afficher le résultat', style: TextStyle(fontSize: 11.5)),
                value: _withResult,
                onChanged: (bool? v) => setState(() => _withResult = v ?? true),
              ),
              if (_opKind != 'multiplication')
                CheckboxListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  title: const Text('Faire apparaître les retenues', style: TextStyle(fontSize: 11.5)),
                  value: _retenues,
                  onChanged: (bool? v) => setState(() => _retenues = v ?? false),
                ),
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: PedaButton(
                  label: 'Insérer l\'opération posée',
                  icon: Icons.calculate_outlined,
                  onPressed: () => widget.onPick(pedaBuildOperation(_opKind, _a.text, _b.text,
                      withResult: _withResult, retenues: _retenues)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Sheet TABLEAUX AVANCÉS (proportionnalité · Pythagore · conversions) → API.
Future<String?> pedaAdvancedTableSheet(BuildContext context, WidgetRef ref) {
  return pedaInsertionSheet<String>(context, (BuildContext ctx) {
    return _AdvancedTableSheet(onPick: (String html) => Navigator.pop(ctx, html));
  });
}

class _AdvancedTableSheet extends ConsumerStatefulWidget {
  const _AdvancedTableSheet({required this.onPick});
  final ValueChanged<String> onPick;
  @override
  ConsumerState<_AdvancedTableSheet> createState() => _AdvancedTableSheetState();
}

class _AdvancedTableSheetState extends ConsumerState<_AdvancedTableSheet> {
  String _tab = 'prop';
  bool _busy = false;

  // proportionnalité
  final TextEditingController _labelA = TextEditingController(text: 'Masse de farine (kg)');
  final TextEditingController _labelB = TextEditingController(text: 'Prix (Francs CFA)');
  final TextEditingController _values = TextEditingController(text: '2, 3, 5, 7');
  final TextEditingController _coef = TextEditingController(text: '3');
  bool _autoFill = true;

  // pythagore
  int _pythSize = 10;
  bool _pythFilled = true;

  // conversions
  List<PedaConvDef> _defs = const <PedaConvDef>[];
  String? _defId;
  int _convRows = 2;
  bool _convExample = true;
  bool _convNote = true;

  @override
  void initState() {
    super.initState();
    fetchConvDefs(ref).then((List<PedaConvDef>? d) {
      if (mounted) setState(() {
        _defs = d ?? const <PedaConvDef>[];
        _defId = _defs.isNotEmpty ? _defs.first.id : null;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final List<String> groups = _defs.map((PedaConvDef d) => d.group).toSet().toList();
    final List<PedaConvDef> groupDefs =
        _defs.where((PedaConvDef d) => d.group == (_defs.where((PedaConvDef x) => x.id == _defId).toList().isNotEmpty ? _defs.firstWhere((PedaConvDef x) => x.id == _defId).group : groups.first)).toList();
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.82,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            pedaSheetTitle('Tableaux professionnels', 'Proportionnalité, table de Pythagore, conversions — identiques au web'),
            Wrap(
              spacing: 6,
              children: <Widget>[
                ChoiceChip(label: const Text('Proportionnalité', style: TextStyle(fontSize: 10.5)), selected: _tab == 'prop', onSelected: (_) => setState(() => _tab = 'prop')),
                ChoiceChip(label: const Text('Pythagore', style: TextStyle(fontSize: 10.5)), selected: _tab == 'pyth', onSelected: (_) => setState(() => _tab = 'pyth')),
                ChoiceChip(label: const Text('Conversions', style: TextStyle(fontSize: 10.5)), selected: _tab == 'conv', onSelected: (_) => setState(() => _tab = 'conv')),
              ],
            ),
            const SizedBox(height: 10),
            if (_tab == 'prop') ...<Widget>[
              TextField(controller: _labelA, decoration: const InputDecoration(labelText: 'Libellé ligne 1', isDense: true, border: OutlineInputBorder())),
              const SizedBox(height: 6),
              TextField(controller: _labelB, decoration: const InputDecoration(labelText: 'Libellé ligne 2', isDense: true, border: OutlineInputBorder())),
              const SizedBox(height: 6),
              TextField(controller: _values, decoration: const InputDecoration(labelText: 'Valeurs ligne 1 (séparées par des virgules)', isDense: true, border: OutlineInputBorder())),
              const SizedBox(height: 6),
              Row(
                children: <Widget>[
                  SizedBox(
                    width: 90,
                    child: TextField(controller: _coef, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Coefficient ×', isDense: true, border: OutlineInputBorder())),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: CheckboxListTile(
                      dense: true,
                      visualDensity: VisualDensity.compact,
                      title: const Text('Remplir automatiquement (cases vides = exercice)', style: TextStyle(fontSize: 11)),
                      value: _autoFill,
                      onChanged: (bool? v) => setState(() => _autoFill = v ?? true),
                    ),
                  ),
                ],
              ),
            ] else if (_tab == 'pyth') ...<Widget>[
              Row(
                children: <Widget>[
                  const Text('Taille :', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                  for (final int n in const <int>[5, 10, 12])
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: ChoiceChip(
                        label: Text('$n', style: const TextStyle(fontSize: 10.5)),
                        selected: _pythSize == n,
                        onSelected: (_) => setState(() => _pythSize = n),
                      ),
                    ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: CheckboxListTile(
                      dense: true,
                      visualDensity: VisualDensity.compact,
                      title: const Text('Table remplie (vide = exercice)', style: TextStyle(fontSize: 11)),
                      value: _pythFilled,
                      onChanged: (bool? v) => setState(() => _pythFilled = v ?? true),
                    ),
                  ),
                ],
              ),
            ] else ...<Widget>[
              if (_defs.isEmpty)
                const Text('Définitions de conversions indisponibles (hors ligne ?)',
                    style: TextStyle(fontSize: 11, color: HelmPalette.graphite500))
              else ...<Widget>[
                DropdownButtonFormField<String>(
                  value: _defId,
                  isDense: true,
                  decoration: const InputDecoration(labelText: 'Tableau de conversion', border: OutlineInputBorder()),
                  items: <DropdownMenuItem<String>>[
                    for (final PedaConvDef d in groupDefs)
                      DropdownMenuItem<String>(
                        value: d.id,
                        child: Text('${d.group} — ${d.variant} (${d.level})',
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5)),
                      ),
                  ],
                  onChanged: (String? v) => setState(() => _defId = v),
                ),
                const SizedBox(height: 6),
                Row(
                  children: <Widget>[
                    const Text('Lignes d\'exercice :', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                    IconButton(onPressed: () => setState(() => _convRows = (_convRows - 1).clamp(1, 8)), icon: const Icon(Icons.remove_circle_outline, size: 18)),
                    Text('$_convRows', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900)),
                    IconButton(onPressed: () => setState(() => _convRows = (_convRows + 1).clamp(1, 8)), icon: const Icon(Icons.add_circle_outline, size: 18)),
                    Expanded(
                      child: CheckboxListTile(
                        dense: true,
                        visualDensity: VisualDensity.compact,
                        title: const Text('Exemple montré', style: TextStyle(fontSize: 11)),
                        value: _convExample,
                        onChanged: (bool? v) => setState(() => _convExample = v ?? true),
                      ),
                    ),
                  ],
                ),
                CheckboxListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  title: const Text('Méthode de conversion affichée', style: TextStyle(fontSize: 11)),
                  value: _convNote,
                  onChanged: (bool? v) => setState(() => _convNote = v ?? true),
                ),
              ],
            ],
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: PedaButton(
                label: _busy ? 'Insertion…' : 'Insérer le tableau',
                icon: Icons.table_chart_outlined,
                onPressed: _busy
                    ? null
                    : () async {
                        setState(() => _busy = true);
                        String? html;
                        if (_tab == 'prop') {
                          html = await buildInsertionHtml(ref, 'table-prop', <String, dynamic>{
                            'labelA': _labelA.text,
                            'labelB': _labelB.text,
                            'values': _values.text.split(',').map((String s) => s.trim()).where((String s) => s.isNotEmpty).toList(),
                            'coef': int.tryParse(_coef.text) ?? 3,
                            'autoFill': _autoFill,
                          });
                        } else if (_tab == 'pyth') {
                          html = await buildInsertionHtml(ref, 'table-pythagore',
                              <String, dynamic>{'size': _pythSize, 'filled': _pythFilled});
                        } else if (_defId != null) {
                          html = await buildInsertionHtml(ref, 'table-conversion', <String, dynamic>{
                            'defId': _defId,
                            'rows': _convRows,
                            'showExample': _convExample,
                            'showNote': _convNote,
                          });
                        }
                        if (html != null && mounted) widget.onPick(html);
                        if (mounted) setState(() => _busy = false);
                      },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
