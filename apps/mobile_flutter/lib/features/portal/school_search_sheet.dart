import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_exception.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/models/models.dart';
import '../../core/storage/session_store.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'portal_screen.dart';
import 'public_schools_repository.dart';

/// Feuille « Recherche d'établissement » — transposée 1:1 de la modal web :
/// champ de recherche (debounce 300 ms), compteur « N établissement(s) »,
/// liste filtrable (nom / ville / slug / pays), sélection compacte avec
/// coché émeraude, puis CTA « Continuer vers la connexion ».
class SchoolSearchSheet extends ConsumerStatefulWidget {
  const SchoolSearchSheet({super.key, required this.type});

  final PortalType type;

  @override
  ConsumerState<SchoolSearchSheet> createState() => _SchoolSearchSheetState();
}

class _SchoolSearchSheetState extends ConsumerState<SchoolSearchSheet> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();

  List<PublicSchool> _schools = const <PublicSchool>[];
  bool _loading = true;
  bool _failed = false;
  String? _errorMessage;
  PublicSchool? _selected;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _fetch() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    // ⭐ MÊME STRATÉGIE QUE LE WEB : BFF Vercel → API directe → BFF, cache
    //    mémoire 5 min, date limite globale 45 s (jamais de spinner infini).
    try {
      final List<PublicSchool> all =
          await ref.read(publicSchoolsRepositoryProvider).fetch();
      if (!mounted) return;
      setState(() {
        _schools = all;
        // ⭐ FIX RACINE « les écoles ne chargent jamais » (2026-12-11) —
        //    même bug que school_selection_screen : _loading jamais remis à
        //    false → skeletons infinis même en cas de succès.
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _failed = true;
        _loading = false;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _failed = true;
        _loading = false;
        _errorMessage = 'Erreur de connexion au serveur. Cliquez sur Réessayer.';
      });
    }
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() {});
    });
  }

  /// Une recherche est en cours (filtre local sur nom/ville/slug/pays).
  bool get hasQuery => _controller.text.trim().isNotEmpty;

  List<PublicSchool> get _filtered {
    final String q = _controller.text.trim().toLowerCase();
    if (q.isEmpty) return _schools;
    return _schools.where((PublicSchool s) {
      final String hay = <String>[
        s.name,
        s.city ?? '',
        s.slug,
        s.subdomain ?? '',
        s.country ?? '',
      ]          .join(' ')
          .toLowerCase();
      return hay.contains(q);
    }).toList();
  }

  Future<void> _continue() async {
    final PublicSchool? school = _selected;
    if (school == null) return;
    if (school.effectiveSlug.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            "Erreur : cette école n'a pas de slug configuré. Veuillez contacter le support."),
      ));
      return;
    }
    await ref.read(sessionStoreProvider).saveSelectedSchool(school);
    ref.read(tenantBrandingProvider.notifier).state =
        TenantBranding.fromSchool(school);

    if (!mounted) return;
    // Capturer le routeur AVANT la fermeture de la feuille (le contexte
    // de la sheet est désactivé après pop).
    final GoRouter router = GoRouter.of(context);
    Navigator.of(context).pop();
    if (widget.type == PortalType.publicPortal) {
      router.go('/pre-inscription');
    } else {
      // ⭐ 2026-12-16 — FIX : le portail choisi dans la feuille de recherche
      //    est transmis au login (?portal=…) → onglet présélectionné.
      router.go('/login?portal=${widget.type.name}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<PublicSchool> results = _filtered;
    final double bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.86,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        builder: (BuildContext context, ScrollController scroll) {
          return Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              children: <Widget>[
                const SizedBox(height: 10),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: HelmPalette.borderLight,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                // ── En-tête (comme la modal web) ──
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Row(
                    children: <Widget>[
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(11),
                          gradient: const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: <Color>[Color(0x180B2F73), Color(0x121D4FA5)],
                          ),
                        ),
                        child: Icon(widget.type.icon,
                            color: HelmPalette.navySite, size: 19),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              widget.type.title,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.navySite,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              widget.type.subtitle,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: HelmPalette.graphite500.withValues(alpha: 0.95),
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close, size: 20),
                        color: HelmPalette.graphite500,
                        tooltip: 'Fermer',
                      ),
                    ],
                  ),
                ),
                // ── Champ de recherche ──
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: TextField(
                    controller: _controller,
                    focusNode: _focus,
                    onChanged: _onSearchChanged,
                    decoration: InputDecoration(
                      hintText: 'Rechercher un établissement...',
                      hintStyle: const TextStyle(
                          fontSize: 13.5, color: HelmPalette.graphite500),
                      prefixIcon: const Icon(Icons.search,
                          color: HelmPalette.navySite, size: 20),
                      suffixIcon: _loading
                          ? const Padding(
                              padding: EdgeInsets.all(12),
                              child: SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              ),
                            )
                          : (_controller.text.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear, size: 17),
                                  color: HelmPalette.graphite500,
                                  onPressed: () {
                                    _controller.clear();
                                    setState(() {});
                                  },
                                )
                              : null),
                      filled: true,
                      fillColor: HelmPalette.cloud,
                      contentPadding: const EdgeInsets.symmetric(vertical: 12),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                          color: HelmPalette.navySite.withValues(alpha: 0.16),
                          width: 1.6,
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(
                          color: HelmPalette.navySite,
                          width: 1.8,
                        ),
                      ),
                    ),
                  ),
                ),
                // ── Compteur ──
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _loading
                          ? 'Chargement…'
                          : (hasQuery
                              ? '${results.length} résultat${results.length > 1 ? 's' : ''}'
                              : '${results.length} établissement${results.length > 1 ? 's' : ''}'),
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: HelmPalette.navySite,
                      ),
                    ),
                  ),
                ),
                // ── Liste / états ──
                Expanded(
                  child: _buildList(results, scroll),
                ),
                // ── Pied : CTA + retour ──
                Container(
                  padding: EdgeInsets.fromLTRB(
                      16, 10, 16, 12 + MediaQuery.of(context).padding.bottom * 0.4),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border(
                      top: BorderSide(color: HelmPalette.borderLight.withValues(alpha: 0.8)),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (_selected != null) ...<Widget>[
                        GradientButton(
                          label: widget.type == PortalType.publicPortal
                              ? 'Accéder à la pré-inscription'
                              : 'Continuer vers la connexion',
                          icon: Icons.arrow_forward,
                          onPressed: _continue,
                        ),
                        const SizedBox(height: 8),
                      ],
                      Center(
                        child: TextButton(
                          onPressed: () {
                            final GoRouter router = GoRouter.of(context);
                            Navigator.of(context).pop();
                            router.go('/portal');
                          },
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(Icons.arrow_back, size: 14,
                                  color: HelmPalette.graphite500),
                              SizedBox(width: 6),
                              Text(
                                'Retour à la sélection du portail',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: HelmPalette.graphite500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildList(List<PublicSchool> results, ScrollController scroll) {
    if (_loading) {
      return ListView.builder(
        controller: scroll,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        itemCount: 6,
        itemBuilder: (_, __) => const Padding(
          padding: EdgeInsets.only(bottom: 10),
          child: ShimmerBox(height: 64, radius: 12),
        ),
      );
    }
    if (_failed) {
      return ListView(
        controller: scroll,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.all(16),
            child: ErrorPanel(message: _errorMessage ?? '', onRetry: _fetch),
          ),
        ],
      );
    }
    if (results.isEmpty) {
      return ListView(
        controller: scroll,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 16),
            child: Column(
              children: <Widget>[
                Icon(Icons.location_city,
                    size: 40, color: HelmPalette.graphite500.withValues(alpha: 0.4)),
                const SizedBox(height: 12),
                Text(
                  hasQuery
                      ? 'Aucun établissement trouvé pour "${_controller.text.trim()}"'
                      : 'Aucun établissement disponible',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: HelmPalette.graphite500.withValues(alpha: 0.9),
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    // École sélectionnée (vue compacte, comme le web).
    if (_selected != null) {
      return ListView(
        controller: scroll,
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.2), width: 1.6),
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[Color(0x060B2F73), Color(0x081D4FA5)],
              ),
            ),
            child: Row(
              children: <Widget>[
                SchoolLogoAvatar(
                    logoUrl: _selected!.logoUrl,
                    tenantId: _selected!.id,
                    size: 48,
                    radius: 12,
                  ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              _selected!.name,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: HelmPalette.navySite,
                              ),
                            ),
                          ),
                          const Icon(Icons.check_circle,
                              color: Color(0xFF059669), size: 18),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        <String>[
                          if (_selected!.city != null &&
                              _selected!.city!.isNotEmpty) _selected!.city!,
                          if (_selected!.typeLabel.isNotEmpty) _selected!.typeLabel,
                        ].join(' · '),
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: HelmPalette.graphite500,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Changer d\'établissement',
                  onPressed: () {
                    setState(() => _selected = null);
                    _focus.requestFocus();
                  },
                  icon: const Icon(Icons.close, size: 18),
                  color: HelmPalette.graphite500,
                ),
              ],
            ),
          ),
        ],
      );
    }

    return ListView.builder(
      controller: scroll,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      itemCount: results.length,
      itemBuilder: (BuildContext context, int index) {
        final PublicSchool school = results[index];
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => setState(() => _selected = school),
              child: Ink(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: HelmPalette.borderLight),
                ),
                child: Row(
                  children: <Widget>[
                    SchoolLogoAvatar(
                        logoUrl: school.logoUrl,
                        tenantId: school.id,
                        size: 40,
                        radius: 10,
                      ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            school.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: HelmPalette.navySite,
                              height: 1.2,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            <String>[
                              if (school.city != null && school.city!.isNotEmpty)
                                school.city!,
                              if (school.typeLabel.isNotEmpty) school.typeLabel,
                              if (school.country != null &&
                                  school.country!.isNotEmpty &&
                                  school.country!.toLowerCase() != 'benin')
                                school.country!,
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              color: HelmPalette.graphite500,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right,
                        size: 18, color: HelmPalette.borderInput),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
