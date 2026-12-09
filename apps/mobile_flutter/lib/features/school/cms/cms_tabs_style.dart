import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'cms_repository.dart';
import 'cms_screen.dart';
import 'cms_themes_catalog.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglets style du Site Institutionnel — miroir des tabs web
// ColorsTab / ThemesTab / ComponentsTab de `CmsWorkspace.tsx` :
//   • COULEURS    — palette personnalisée (2 à 4 couleurs, customColors)
//   • THÈMES      — 40 designs professionnels + mode Clair / Sombre / Auto
//   • COMPOSANTS  — navbar, bannière, pied de page (aperçu réel de la config)
// ═══════════════════════════════════════════════════════════════════════════

// ═══════════════════════════════════════════════════════════════════════════
// COULEURS
// ═══════════════════════════════════════════════════════════════════════════

class CmsColorsTab extends ConsumerStatefulWidget {
  const CmsColorsTab({super.key});

  @override
  ConsumerState<CmsColorsTab> createState() => _CmsColorsTabState();
}

class _CmsColorsTabState extends ConsumerState<CmsColorsTab> {
  CmsRepository? _repo;
  bool _loading = true;
  bool _saving = false;
  String? _error;
  List<String> _colors = <String>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    _repo ??= CmsRepository(ref.read(apiClientProvider).dio);
    try {
      final Map<String, dynamic>? config = await _repo!.configRaw();
      if (!mounted) return;
      final dynamic raw = config?['customColors'];
      setState(() {
        _colors = raw is List
            ? raw.map((dynamic e) => '$e').toList()
            : <String>[];
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur de chargement : $e';
        });
      }
    }
  }

  Color? _parseHex(String hex) {
    final String v = hex.trim().replaceAll('#', '');
    if (v.length == 6) {
      final int? parsed = int.tryParse(v, radix: 16);
      if (parsed != null) return Color(0xFF000000 | parsed);
    }
    if (v.length == 8) {
      final int? parsed = int.tryParse(v, radix: 16);
      if (parsed != null) return Color(parsed);
    }
    return null;
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final Map<String, dynamic>? updated =
        await _repo!.saveConfig(<String, dynamic>{'customColors': _colors});
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(updated != null
          ? 'Palette enregistrée'
          : 'Erreur lors de l\u2019enregistrement de la palette'),
      backgroundColor:
          updated != null ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[const ShimmerBox(width: double.infinity, height: 200, radius: 16)],
      );
    }
    return _StyleScaffold(
      onRefresh: _load,
      children: <Widget>[
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Palette personnalisée'),
              const Text(
                'Configurez 2 à 4 couleurs. Si vide, la palette Helm par '
                'défaut est utilisée. Format : code hexadécimal (#RRGGBB).',
                style: TextStyle(
                    fontSize: 11, color: HelmPalette.graphite500, height: 1.45),
              ),
              const SizedBox(height: 10),
              if (_colors.isEmpty)
                const EmptyState(
                    message: 'Palette Helm par défaut — ajoutez vos couleurs.',
                    icon: Icons.palette_outlined)
              else
                ..._colors.asMap().entries.map(
                      (MapEntry<int, String> e) => Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: <Widget>[
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: _parseHex(e.value) ??
                                    HelmPalette.mist,
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(
                                    color: HelmPalette.borderLight),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextFormField(
                                initialValue: e.value,
                                style: const TextStyle(
                                    fontSize: 12.5, fontWeight: FontWeight.w700),
                                decoration: const InputDecoration(
                                    hintText: '#1D4ED8', isDense: true),
                                onChanged: (String v) =>
                                    _colors[e.key] = v.trim(),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Supprimer',
                              icon: const Icon(Icons.delete_outline,
                                  size: 17, color: HelmPalette.crimson500),
                              onPressed: () =>
                                  setState(() => _colors.removeAt(e.key)),
                            ),
                          ],
                        ),
                      ),
                    ),
              Row(
                children: <Widget>[
                  if (_colors.length < 4)
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => setState(() => _colors.add('#')),
                        icon: const Icon(Icons.add, size: 15),
                        label: const Text('Ajouter une couleur',
                            style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700)),
                      ),
                    ),
                  if (_colors.isNotEmpty) ...<Widget>[
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                            backgroundColor: HelmPalette.navySite),
                        onPressed: _saving ? null : _save,
                        icon: _saving
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.save_outlined, size: 16),
                        label: const Text('Enregistrer la palette',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// THÈMES — 40 designs professionnels (catalogue miroir du web).
// ═══════════════════════════════════════════════════════════════════════════

class CmsThemesTab extends ConsumerStatefulWidget {
  const CmsThemesTab({super.key});

  @override
  ConsumerState<CmsThemesTab> createState() => _CmsThemesTabState();
}

class _CmsThemesTabState extends ConsumerState<CmsThemesTab> {
  CmsRepository? _repo;
  bool _loading = true;
  bool _saving = false;
  String? _error;
  Map<String, dynamic>? _settings;
  String _mode = 'auto';
  String? _selectedThemeId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    _repo ??= CmsRepository(ref.read(apiClientProvider).dio);
    try {
      final Map<String, dynamic>? settings = await _repo!.themeSettings();
      if (!mounted) return;
      setState(() {
        _settings = settings;
        _mode = '${settings?['mode'] ?? 'auto'}';
        _selectedThemeId = settings?['themeId'] as String?;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur de chargement : $e';
        });
      }
    }
  }

  Future<void> _apply(String themeId) async {
    setState(() => _saving = true);
    final bool ok = await _repo!.saveTheme(themeId, _mode);
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok ? 'Thème appliqué' : 'Erreur lors de l\u2019application du thème'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[const ShimmerBox(width: double.infinity, height: 220, radius: 16)],
      );
    }
    final String currentName = _selectedThemeId == null
        ? 'Academia Helm (par défaut)'
        : (kCmsThemes
                .where((CmsTheme t) => t.id == _selectedThemeId)
                .map((CmsTheme t) => t.name)
                .firstOrNull ??
            _selectedThemeId!);
    return _StyleScaffold(
      onRefresh: _load,
      children: <Widget>[
        // ── Thème actuel ──
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Thème du site institutionnel'),
              const Text(
                'Choisissez un thème parmi 40 designs professionnels.',
                style: TextStyle(
                    fontSize: 11, color: HelmPalette.graphite500, height: 1.45),
              ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: HelmPalette.cloud,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Thème actuel : $currentName',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Mode : ${_mode == 'light' ? 'Clair' : _mode == 'dark' ? 'Sombre' : 'Auto'}',
                      style: const TextStyle(
                          fontSize: 10.5, color: HelmPalette.graphite500),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Mode d\u2019affichage',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite700,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                children: <Widget>[
                  for (final (String value, String label, IconData icon) m in <(String, String, IconData)>[
                    ('light', 'Clair', Icons.light_mode_outlined),
                    ('dark', 'Sombre', Icons.dark_mode_outlined),
                    ('auto', 'Auto', Icons.settings_brightness_outlined),
                  ])
                    _ModeChip(
                      label: m.$2,
                      icon: m.$3,
                      active: _mode == m.$1,
                      onTap: () => setState(() => _mode = m.$1),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Galerie des 40 thèmes ──
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Galerie des thèmes'),
              Text(
                '${kCmsThemes.length} designs professionnels — appuyez sur un thème pour l\u2019appliquer avec le mode sélectionné.',
                style: const TextStyle(
                    fontSize: 10.5, color: HelmPalette.graphite500, height: 1.4),
              ),
              const SizedBox(height: 10),
              LayoutBuilder(
                builder: (BuildContext context, BoxConstraints constraints) {
                  // Grille responsive : 2 colonnes smartphone, 3+ tablette.
                  final double w = constraints.maxWidth;
                  final int columns =
                      w >= 900 ? 4 : (w >= 620 ? 3 : 2);
                  final double tileW =
                      (w - (columns - 1) * 8) / columns;
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      for (final CmsTheme t in kCmsThemes)
                        SizedBox(
                          width: tileW,
                          child: _ThemeCard(
                            theme: t,
                            current: t.id == _selectedThemeId,
                            onTap: () => _showThemePreview(t),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _showThemePreview(CmsTheme theme) async {
    final bool isCurrent = theme.id == _selectedThemeId;
    final bool? applied = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(theme.name,
            style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w900,
                color: HelmPalette.navy900)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // Aperçu du thème (fond + accent primary).
            Container(
              height: 110,
              decoration: BoxDecoration(
                color: theme.backgroundColor,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    width: 92,
                    height: 12,
                    decoration: BoxDecoration(
                      color: theme.primaryColor,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    height: 8,
                    decoration: BoxDecoration(
                      color: theme.primaryColor.withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    height: 8,
                    decoration: BoxDecoration(
                      color: theme.primaryColor.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: theme.primaryColor,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      'Pré-inscription',
                      style: const TextStyle(
                          fontSize: 9, fontWeight: FontWeight.w900,
                          color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              theme.description,
              style: const TextStyle(
                  fontSize: 11.5, color: HelmPalette.graphite700),
            ),
            if (isCurrent)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  'Ce thème est déjà appliqué.',
                  style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF047857)),
                ),
              ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Fermer'),
          ),
          if (!isCurrent)
            FilledButton(
              style:
                  FilledButton.styleFrom(backgroundColor: HelmPalette.navySite),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Appliquer ce thème'),
            ),
        ],
      ),
    );
    if (applied == true) {
      await _apply(theme.id);
    }
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// COMPOSANTS — navbar, bannière, pied de page (aperçu réel de la config).
// ═══════════════════════════════════════════════════════════════════════════

class CmsComponentsTab extends ConsumerStatefulWidget {
  const CmsComponentsTab({super.key});

  @override
  ConsumerState<CmsComponentsTab> createState() => _CmsComponentsTabState();
}

class _CmsComponentsTabState extends ConsumerState<CmsComponentsTab> {
  CmsRepository? _repo;
  bool _loading = true;
  bool _saving = false;
  String? _error;
  Map<String, dynamic> _config = <String, dynamic>{};
  Map<String, dynamic>? _themeSettings;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    _repo ??= CmsRepository(ref.read(apiClientProvider).dio);
    try {
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo!.configRaw(),
        _repo!.themeSettings(),
      ]);
      if (!mounted) return;
      setState(() {
        _config = res[0] is Map<String, dynamic>
            ? Map<String, dynamic>.from(res[0] as Map<String, dynamic>)
            : <String, dynamic>{};
        _themeSettings = res[1] as Map<String, dynamic>?;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur de chargement : $e';
        });
      }
    }
  }

  List<Map<String, dynamic>> _navLinks() {
    final dynamic raw = _config['navLinks'];
    if (raw is List) {
      return raw.whereType<Map<String, dynamic>>().toList();
    }
    return <Map<String, dynamic>>[];
  }

  Future<void> _save(Map<String, dynamic> payload) async {
    setState(() => _saving = true);
    final Map<String, dynamic>? updated = await _repo!.saveConfig(payload);
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(updated != null
          ? 'Composant appliqué'
          : 'Erreur lors de l\u2019application'),
      backgroundColor:
          updated != null ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
    ));
    if (updated != null) {
      setState(() {
        _config = Map<String, dynamic>.from(updated);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[const ShimmerBox(width: double.infinity, height: 240, radius: 16)],
      );
    }
    final List<Map<String, dynamic>> links = _navLinks();
    final String? themeId = _themeSettings?['themeId'] as String?;
    return _StyleScaffold(
      onRefresh: _load,
      children: <Widget>[
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Composants du site'),
              const Text(
                'Personnalisez navbar, hero, footer, etc. Tous s\u2019adaptent '
                'au thème choisi.',
                style: TextStyle(
                    fontSize: 11, color: HelmPalette.graphite500, height: 1.45),
              ),
              if (themeId == null) ...<Widget>[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBEB),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFDE68A)),
                  ),
                  child: const Text(
                    'Veuillez d\u2019abord choisir un thème dans l\u2019onglet '
                    '« Thèmes ».',
                    style: TextStyle(
                        fontSize: 11, color: Color(0xFF92400E), height: 1.4),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── APERÇU NAVBAR (réel depuis navLinks) ──
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Aperçu — Barre de navigation'),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: HelmPalette.navyDeep,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  children: <Widget>[
                    for (final Map<String, dynamic> l in links)
                      Text(
                        '${l['label'] ?? 'Lien'}',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white70,
                        ),
                      ),
                    if (links.isEmpty)
                      Text(
                        'Aucun lien de navigation défini',
                        style: TextStyle(
                            fontSize: 10.5,
                            color: Colors.white.withValues(alpha: 0.5)),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Les liens affichés dans la barre de navigation publique. '
                'Chaque lien pointe vers une ancre de la page (ex : /#admissions).',
                style: TextStyle(
                    fontSize: 10.5, color: HelmPalette.graphite500, height: 1.4),
              ),
              const SizedBox(height: 8),
              ...links.asMap().entries.map(
                    (MapEntry<int, Map<String, dynamic>> e) => Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: TextFormField(
                              initialValue: '${e.value['label'] ?? ''}',
                              style: const TextStyle(fontSize: 12),
                              decoration: const InputDecoration(
                                  hintText: 'Libellé (ex : Accueil)',
                                  isDense: true),
                              onChanged: (String v) =>
                                  e.value['label'] = v.trim(),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: TextFormField(
                              initialValue: '${e.value['href'] ?? ''}',
                              style: const TextStyle(fontSize: 12),
                              decoration: const InputDecoration(
                                  hintText: 'Lien (ex : /#admissions)',
                                  isDense: true),
                              onChanged: (String v) =>
                                  e.value['href'] = v.trim(),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Supprimer',
                            icon: const Icon(Icons.delete_outline,
                                size: 16, color: HelmPalette.crimson500),
                            onPressed: () {
                              final List<Map<String, dynamic>> items =
                                  List<Map<String, dynamic>>.from(links);
                              items.removeAt(e.key);
                              _save(<String, dynamic>{'navLinks': items});
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 8,
                  children: <Widget>[
                    TextButton.icon(
                      onPressed: () {
                        final List<Map<String, dynamic>> items =
                            List<Map<String, dynamic>>.from(links);
                        items.add(<String, dynamic>{'label': '', 'href': ''});
                        _save(<String, dynamic>{'navLinks': items});
                      },
                      icon: const Icon(Icons.add, size: 15),
                      label: const Text('Ajouter un lien',
                          style: TextStyle(
                              fontSize: 11, fontWeight: FontWeight.w700)),
                    ),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                          backgroundColor: HelmPalette.navySite),
                      onPressed: _saving ? null : () => _save(<String, dynamic>{'navLinks': links}),
                      icon: _saving
                          ? const SizedBox(
                              width: 13,
                              height: 13,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.save_outlined, size: 15),
                      label: const Text('Enregistrer la navbar',
                          style: TextStyle(
                              fontSize: 11.5, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── APERÇU HERO (bannière) ──
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Aperçu — Bannière d\u2019accueil'),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: HelmPalette.navyDeep,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '${_config['heroTitle'] ?? ''}'.isEmpty
                          ? 'Titre de la bannière'
                          : '${_config['heroTitle'] ?? ''}',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w900,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${_config['heroSubtitle'] ?? ''}'.isEmpty
                          ? 'Sous-titre d\u2019accueil'
                          : '${_config['heroSubtitle'] ?? ''}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.white.withValues(alpha: 0.7),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: HelmPalette.goldSite,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '${_config['heroCtaText'] ?? 'Pré-inscription'}',
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                          color: HelmPalette.navyDeep,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Le titre, sous-titre, image et bouton d\u2019action s\u2019éditent '
                'dans l\u2019onglet « Contenu du site » → Bannière d\u2019accueil.',
                style: TextStyle(
                    fontSize: 10.5, color: HelmPalette.graphite500, height: 1.4),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── APERÇU FOOTER ──
        HelmCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(title: 'Aperçu — Pied de page'),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: HelmPalette.graphite900,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '${_config['footerAboutText'] ?? ''}'.isEmpty
                          ? 'Texte « à propos » du pied de page'
                          : '${_config['footerAboutText'] ?? ''}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: Colors.white.withValues(alpha: 0.75),
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${_config['footerCopyrightText'] ?? ''}'.isEmpty
                          ? '© Copyright'
                          : '${_config['footerCopyrightText'] ?? ''}',
                      style: TextStyle(
                          fontSize: 9.5,
                          color: Colors.white.withValues(alpha: 0.5)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Le texte « à propos » et le copyright s\u2019éditent dans '
                '« Contenu du site » → Bas de page.',
                style: TextStyle(
                    fontSize: 10.5, color: HelmPalette.graphite500, height: 1.4),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Widgets locaux style.
// ═══════════════════════════════════════════════════════════════════════════

class _StyleScaffold extends StatelessWidget {
  const _StyleScaffold({required this.children, this.onRefresh});

  final List<Widget> children;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: onRefresh ?? () async {},
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final double maxW =
              constraints.maxWidth.isFinite ? constraints.maxWidth : 640;
          final double contentW = maxW > 656 ? 640 : maxW;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: <Widget>[
              Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: contentW),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: children,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ModeChip extends StatelessWidget {
  const _ModeChip({
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? HelmPalette.navySite : Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: active
                  ? HelmPalette.navySite
                  : HelmPalette.navySite.withValues(alpha: 0.25),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon,
                  size: 13,
                  color: active ? Colors.white : HelmPalette.graphite500),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                  color: active ? Colors.white : HelmPalette.graphite700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThemeCard extends StatelessWidget {
  const _ThemeCard({
    required this.theme,
    required this.current,
    required this.onTap,
  });

  final CmsTheme theme;
  final bool current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: current ? HelmPalette.navySite : HelmPalette.borderLight,
              width: current ? 2 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // Vignette : fond background + accent primary.
              Container(
                height: 44,
                decoration: BoxDecoration(
                  color: theme.backgroundColor,
                  borderRadius: BorderRadius.circular(8),
                ),
                padding: const EdgeInsets.all(6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Container(
                      width: 44,
                      height: 7,
                      decoration: BoxDecoration(
                        color: theme.primaryColor,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Container(
                      width: double.infinity,
                      height: 5,
                      decoration: BoxDecoration(
                        color: theme.primaryColor.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Container(
                      width: double.infinity,
                      height: 5,
                      decoration: BoxDecoration(
                        color: theme.primaryColor.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      theme.name,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite900,
                      ),
                    ),
                  ),
                  if (current)
                    const Icon(Icons.check_circle,
                        size: 13, color: HelmPalette.navy700),
                ],
              ),
              Text(
                theme.description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 9,
                  color: HelmPalette.graphite500,
                  height: 1.3,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
