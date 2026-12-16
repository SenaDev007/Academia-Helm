import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/helm_palette.dart';

// ═══════════════════════════════════════════════════════════════════════════
// HELM CONNECT — RENDU RICHE DES MESSAGES (miroir de renderRichContent,
// apps/web-app/src/components/communication/WhatsAppChat.tsx:363).
//
// Le web rend le contenu des messages via dangerouslySetInnerHTML :
//   • blocs de code ```lang … ``` (fond sombre, label langage, bouton Copier) ;
//   • `code inline` (monospace, fond gris clair) ;
//   • ~~barré~~ (line-through) ;
//   • ||spoiler|| (clic pour révéler) ;
//   • > citation (bordure gauche + fond gris, style Discord) ;
//   • @mention / @here / @everyone / @tous (badges colorés) ;
//   • balises HTML des commandes slash (<i>…</i> de /me, etc.).
//
// Le mobile affichait tout ce markup BRUT (« écritures bizarres ») — ce
// widget rend exactement les mêmes motifs en widgets Flutter natifs.
//
// Chaîne de traitement (miroir de l'ordre du web) :
//   1. HTML léger → marqueurs invisibles \u0001 (italique) / \u0002 (gras),
//      autres balises supprimées, entités décodées ;
//   2. blocs de code ``` extraits AVANT tout (jamais transformés ensuite) ;
//   3. lignes « > » → citations (blocs) ;
//   4. inline : spoiler → barré → code inline → mentions ;
//   5. les marqueurs de style sont résolus en DERNIER (styles préservés
//      à travers toutes les passes).
// ═══════════════════════════════════════════════════════════════════════════

/// Aperçu 1 ligne : masque le chiffré E2E et retire le HTML (miroir de la
/// liste de conversations web : `isEncrypted(…) ? '🔒 Message chiffré'
/// : stripHtml(…)`).
String connectMaskPreview(String? raw) {
  if (raw == null || raw.isEmpty) return '';
  if (raw.startsWith('E2E:')) return '🔒 Message chiffré';
  return connectStripHtml(raw);
}

/// Équivalent mobile de stripHtml (web) : retire les balises et décode les
/// entités HTML de base produites par escapeHtml.
String connectStripHtml(String s) {
  String out = s.replaceAll(RegExp(r'<br\s*/?>'), '\n');
  out = out.replaceAll(RegExp(r'<[^>]*>'), '');
  out = out
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&amp;', '&');
  return out;
}

class _CodeBlockData {
  const _CodeBlockData(this.lang, this.code);
  final String lang;
  final String code;
}

// ─── Widget principal ────────────────────────────────────────────────────────

class ConnectRichText extends StatelessWidget {
  const ConnectRichText(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final List<Widget> blocks = _parse(text, style ?? const TextStyle());
    if (blocks.length == 1) return blocks.single;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: blocks,
    );
  }

  List<Widget> _parse(String raw, TextStyle base) {
    if (raw.isEmpty) return <Widget>[const SizedBox.shrink()];

    // Passe 1 : HTML léger (commandes slash web) → marqueurs de style.
    final String normalized = _normalizeHtml(raw);

    // Passe 2 : blocs de code ``` (extraits AVANT tout le reste, miroir web).
    final List<Object> chunks = <Object>[]; // String | _CodeBlockData
    int pos = 0;
    for (final RegExpMatch m
        in RegExp(r'```(\w*)\n?([\s\S]*?)```').allMatches(normalized)) {
      if (m.start > pos) chunks.add(normalized.substring(pos, m.start));
      chunks.add(_CodeBlockData(m.group(1) ?? '', m.group(2) ?? ''));
      pos = m.end;
    }
    if (pos < normalized.length) chunks.add(normalized.substring(pos));

    final List<Widget> out = <Widget>[];
    for (final Object chunk in chunks) {
      if (chunk is _CodeBlockData) {
        out.add(_CodeBlockCard(data: chunk));
        continue;
      }
      // Passe 3 : lignes — citations « > » en blocs (style Discord).
      final List<String> lines = (chunk as String).split('\n');
      final List<InlineSpan> lineSpans = <InlineSpan>[];
      for (final String line in lines) {
        if (line.startsWith('> ')) {
          if (lineSpans.isNotEmpty) {
            out.add(_TextBlock(spans: lineSpans, base: base));
            lineSpans.clear();
          }
          out.add(_QuoteBlock(
              spans: _markerSpans(line.substring(2), base), base: base));
        } else {
          if (lineSpans.isNotEmpty) lineSpans.add(const TextSpan(text: '\n'));
          lineSpans.addAll(_inlineSpans(line, base));
        }
      }
      if (lineSpans.isNotEmpty) {
        out.add(_TextBlock(spans: lineSpans, base: base));
      }
    }
    return out;
  }

  // ── Passe 1 : HTML léger ────────────────────────────────────────────────

  /// Les balises <i>/<em>/<b>/<strong> deviennent des marqueurs invisibles
  /// \u0001 (italique) / \u0002 (gras) qui traversent toutes les passes puis
  /// sont résolus à la fin ; les autres balises sont supprimées.
  static String _normalizeHtml(String input) {
    final RegExp tag = RegExp(r'<(/?)([a-zA-Z][a-zA-Z0-9]*)[^>]*>');
    final StringBuffer out = StringBuffer();
    bool italic = false, bold = false;
    int pos = 0;
    for (final RegExpMatch m in tag.allMatches(input)) {
      out.write(_decodeEntities(input.substring(pos, m.start)));
      pos = m.end;
      final String name = m.group(2)!.toLowerCase();
      final bool closing = m.group(1) == '/';
      if (name == 'i' || name == 'em') {
        italic = !closing;
      } else if (name == 'b' || name == 'strong') {
        bold = !closing;
      }
      out.write(italic ? '\u0001' : '');
      out.write(bold ? '\u0002' : '');
    }
    out.write(_decodeEntities(input.substring(pos)));
    return out.toString();
  }

  static String _decodeEntities(String s) => s
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&');

  // ── Passe 4 : transformations inline ────────────────────────────────────

  List<InlineSpan> _inlineSpans(String line, TextStyle base) {
    List<InlineSpan> spans = <InlineSpan>[TextSpan(text: line, style: base)];
    spans = _withSpoiler(spans);
    spans = _withStrike(spans);
    spans = _withInlineCode(spans);
    spans = _withMentions(spans);
    return _resolveStyleMarkers(spans);
  }

  /// Remplace les feuilles TextSpan par f(texte, style) — les styles des
  /// feuilles traversent les passes sans être perdus.
  List<InlineSpan> _mapLeaves(
    List<InlineSpan> spans,
    List<InlineSpan> Function(String text, TextStyle style) f,
  ) {
    final List<InlineSpan> out = <InlineSpan>[];
    for (final InlineSpan s in spans) {
      if (s is TextSpan) {
        if (s.children == null || s.children!.isEmpty) {
          final String t = s.text ?? '';
          if (t.isEmpty) {
            continue;
          }
          out.addAll(f(t, s.style ?? const TextStyle()));
        } else {
          out.add(TextSpan(
            text: s.text,
            style: s.style,
            children: _mapLeaves(s.children!, f),
          ));
        }
      } else {
        out.add(s); // WidgetSpan (spoiler déjà posé) : intact
      }
    }
    return out;
  }

  // ||spoiler|| → tap pour révéler (première passe, miroir web)
  List<InlineSpan> _withSpoiler(List<InlineSpan> spans) => _mapLeaves(
        spans,
        (String t, TextStyle style) {
          final List<InlineSpan> out = <InlineSpan>[];
          int pos = 0;
          for (final RegExpMatch m in RegExp(r'\|\|([^|]+)\|\|').allMatches(t)) {
            if (m.start > pos) {
              out.add(TextSpan(text: t.substring(pos, m.start), style: style));
            }
            out.add(WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: _Spoiler(spans: _markerSpans(m.group(1)!, style)),
            ));
            pos = m.end;
          }
          if (pos == 0) {
            out.add(TextSpan(text: t, style: style));
          } else if (pos < t.length) {
            out.add(TextSpan(text: t.substring(pos), style: style));
          }
          return out;
        },
      );

  // ~~barré~~
  List<InlineSpan> _withStrike(List<InlineSpan> spans) => _mapLeaves(
        spans,
        (String t, TextStyle style) {
          final List<InlineSpan> out = <InlineSpan>[];
          int pos = 0;
          for (final RegExpMatch m in RegExp(r'~~([^~]+)~~').allMatches(t)) {
            if (m.start > pos) {
              out.add(TextSpan(text: t.substring(pos, m.start), style: style));
            }
            out.add(TextSpan(
                text: m.group(1),
                style: style.copyWith(
                    decoration: TextDecoration.lineThrough)));
            pos = m.end;
          }
          if (pos == 0) {
            out.add(TextSpan(text: t, style: style));
          } else if (pos < t.length) {
            out.add(TextSpan(text: t.substring(pos), style: style));
          }
          return out;
        },
      );

  // `code inline` → monospace fond gris clair
  List<InlineSpan> _withInlineCode(List<InlineSpan> spans) => _mapLeaves(
        spans,
        (String t, TextStyle style) {
          final List<InlineSpan> out = <InlineSpan>[];
          int pos = 0;
          for (final RegExpMatch m in RegExp(r'`([^`]+)`').allMatches(t)) {
            if (m.start > pos) {
              out.add(TextSpan(text: t.substring(pos, m.start), style: style));
            }
            out.add(WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(3),
                ),
                child: Text(
                  m.group(1)!,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: (style.fontSize ?? 13.5) * 0.875,
                    color: const Color(0xFF0F172A),
                  ),
                ),
              ),
            ));
            pos = m.end;
          }
          if (pos == 0) {
            out.add(TextSpan(text: t, style: style));
          } else if (pos < t.length) {
            out.add(TextSpan(text: t.substring(pos), style: style));
          }
          return out;
        },
      );

  // @here/@everyone/@tous (badge ambre) + @utilisateur (badge bleu Helm)
  List<InlineSpan> _withMentions(List<InlineSpan> spans) => _mapLeaves(
        spans,
        (String t, TextStyle style) {
          final List<InlineSpan> out = <InlineSpan>[];
          int pos = 0;
          for (final RegExpMatch m in RegExp(
                  "@(here|everyone|tous)\\b|@([A-Za-zÀ-ÿ][A-Za-zÀ-ÿ0-9_\\-']{1,29})",
                  caseSensitive: false)
              .allMatches(t)) {
            if (m.start > pos) {
              out.add(TextSpan(text: t.substring(pos, m.start), style: style));
            }
            final bool special = m.group(1) != null;
            out.add(WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                decoration: BoxDecoration(
                  color: special
                      ? const Color(0x33F59E0B)
                      : HelmPalette.navy700.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(3),
                ),
                child: Text(
                  m.group(0)!,
                  style: TextStyle(
                    fontSize: style.fontSize,
                    fontWeight: FontWeight.w600,
                    color: special
                        ? const Color(0xFFB45309)
                        : HelmPalette.navy700,
                  ),
                ),
              ),
            ));
            pos = m.end;
          }
          if (pos == 0) {
            out.add(TextSpan(text: t, style: style));
          } else if (pos < t.length) {
            out.add(TextSpan(text: t.substring(pos), style: style));
          }
          return out;
        },
      );

  // ── Passe 5 : marqueurs \u0001/\u0002 → italique/gras ───────────────────

  List<InlineSpan> _resolveStyleMarkers(List<InlineSpan> spans) => _mapLeaves(
        spans,
        (String t, TextStyle style) => _markerSpans(t, style),
      );

  /// Découpe un texte porteur de marqueurs \u0001 (italique) / \u0002 (gras)
  /// en TextSpan stylés.
  static List<InlineSpan> _markerSpans(String text, TextStyle style) {
    if (!text.contains('\u0001') && !text.contains('\u0002')) {
      return <InlineSpan>[TextSpan(text: text, style: style)];
    }
    final List<InlineSpan> out = <InlineSpan>[];
    final StringBuffer buf = StringBuffer();
    bool italic = false, bold = false;
    void flush() {
      if (buf.isNotEmpty) {
        out.add(TextSpan(
          text: buf.toString(),
          style: style.copyWith(
            fontStyle: italic ? FontStyle.italic : null,
            fontWeight: bold ? FontWeight.w700 : null,
          ),
        ));
        buf.clear();
      }
    }

    for (final String ch in text.split('')) {
      if (ch == '\u0001') {
        flush();
        italic = !italic;
      } else if (ch == '\u0002') {
        flush();
        bold = !bold;
      } else {
        buf.write(ch);
      }
    }
    flush();
    return out;
  }
}

// ─── Blocs ───────────────────────────────────────────────────────────────────

class _TextBlock extends StatelessWidget {
  const _TextBlock({required this.spans, required this.base});
  final List<InlineSpan> spans;
  final TextStyle base;

  @override
  Widget build(BuildContext context) {
    return Text.rich(TextSpan(style: base, children: spans));
  }
}

class _QuoteBlock extends StatelessWidget {
  const _QuoteBlock({required this.spans, required this.base});
  final List<InlineSpan> spans;
  final TextStyle base;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        border:
            const Border(left: BorderSide(color: Color(0xFFCBD5E1), width: 3)),
        borderRadius: const BorderRadius.only(
            topRight: Radius.circular(4), bottomRight: Radius.circular(4)),
      ),
      child: Text.rich(TextSpan(style: base, children: spans)),
    );
  }
}

class _CodeBlockCard extends StatelessWidget {
  const _CodeBlockCard({required this.data});
  final _CodeBlockData data;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFF1E293B)),
      ),
      clipBehavior: Clip.hardEdge,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            color: const Color(0xFF0B1322),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    data.lang.isEmpty ? 'code' : data.lang,
                    style: const TextStyle(
                        fontSize: 10.5,
                        color: Color(0xFF94A3B8),
                        fontFamily: 'monospace'),
                  ),
                ),
                GestureDetector(
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: data.code));
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('Code copié'),
                      behavior: SnackBarBehavior.floating,
                      duration: Duration(seconds: 1),
                    ));
                  },
                  child: const Text('Copier',
                      style: TextStyle(
                          fontSize: 10.5, color: Color(0xFF94A3B8))),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
            child: SelectableText(
              data.code,
              style: const TextStyle(
                color: Color(0xFFF1F5F9),
                fontFamily: 'monospace',
                fontSize: 11.5,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Spoiler extends StatefulWidget {
  const _Spoiler({required this.spans});
  final List<InlineSpan> spans;

  @override
  State<_Spoiler> createState() => _SpoilerState();
}

class _SpoilerState extends State<_Spoiler> {
  bool _revealed = false;

  @override
  Widget build(BuildContext context) {
    if (_revealed) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        decoration: BoxDecoration(
          color: const Color(0xFF334155),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text.rich(TextSpan(children: widget.spans)),
      );
    }
    return GestureDetector(
      onTap: () => setState(() => _revealed = true),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        decoration: BoxDecoration(
          color: const Color(0xFF1E293B),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text.rich(TextSpan(
          children: <InlineSpan>[
            for (final InlineSpan s in widget.spans)
              if (s is TextSpan)
                TextSpan(
                  text: s.text,
                  style: (s.style ?? const TextStyle())
                      .copyWith(color: const Color(0xFF1E293B)),
                )
              else
                s,
          ],
        )),
      ),
    );
  }
}
