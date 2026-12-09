import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'compl_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Écran générique des modules complémentaires — réplique du cœur des
// `*ModulePage.tsx` web (HomeView KPIs + listes des sous-modules).
// Chaque module fournit : titre, KPIs du dashboard (clé → libellé FR du web),
// onglets et la ressource API correspondante. Les endpoints optionnels sont
// silencieux comme sur le web.
// ═══════════════════════════════════════════════════════════════════════════

class ComplModuleScreen extends ConsumerStatefulWidget {
  const ComplModuleScreen({
    super.key,
    required this.title,
    required this.subtitle,
    required this.statsModule,
    required this.kpis,
    required this.tabs,
  });

  final String title;
  final String subtitle;

  /// Module du dashboard (ex: 'library').
  final String statsModule;

  /// KPIs du dashboard — clé brute API → libellé exact du web.
  final List<({String key, String label})> kpis;

  /// Onglets et ressource API ('module/resource') de chacun.
  final List<({String id, String label, String resource})> tabs;

  @override
  ConsumerState<ComplModuleScreen> createState() => _ComplModuleScreenState();
}

class _ComplModuleScreenState extends ConsumerState<ComplModuleScreen> {
  ComplRepository? _repo;
  String _tab = 'dashboard';
  bool _loadingStats = true;
  ComplStats? _stats;
  final Map<String, List<ComplList>> _lists = <String, List<ComplList>>{};
  final Set<String> _listLoading = <String>{};

  @override
  void initState() {
    super.initState();
    _loadStats();
  }

  Future<void> _loadStats() async {
    setState(() => _loadingStats = true);
    final String? yearId =
        ref.read(authControllerProvider).tenant?.academicYearId;
    if (yearId == null || yearId.isEmpty) {
      if (mounted) setState(() => _loadingStats = false);
      return;
    }
    _repo ??= ComplRepository(ref.read(apiClientProvider).dio);
    final ComplStats? stats =
        await _repo!.stats(widget.statsModule, yearId);
    if (!mounted) return;
    setState(() {
      _stats = stats;
      _loadingStats = false;
    });
  }

  Future<void> _ensureList(String tabId) async {
    final String? yearId =
        ref.read(authControllerProvider).tenant?.academicYearId;
    final ({String id, String label, String resource}) tab =
        widget.tabs.firstWhere((({String id, String label, String resource}) t) =>
            t.id == tabId);
    if (_lists.containsKey(tabId) ||
        _listLoading.contains(tabId) ||
        yearId == null ||
        yearId.isEmpty) {
      return;
    }
    final List<String> parts = tab.resource.split('/');
    _listLoading.add(tabId);
    final List<ComplList> rows = await _repo!.list(parts[0], parts[1], yearId);
    if (!mounted) return;
    setState(() {
      _lists[tabId] = rows;
      _listLoading.remove(tabId);
    });
  }

  @override
  Widget build(BuildContext context) {
    // Charge la liste de l'onglet actif (hors dashboard).
    if (_tab != 'dashboard') {
      WidgetsBinding.instance.addPostFrameCallback((_) => _ensureList(_tab));
    }
    final List<ComplList>? rows = _lists[_tab];
    final bool listLoading = _listLoading.contains(_tab);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                widget.title,
                style: const TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                widget.subtitle,
                style: const TextStyle(
                    fontSize: 11.5, color: HelmPalette.graphite500),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Onglets ──
        SizedBox(
          height: 38,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: widget.tabs.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (BuildContext context, int i) {
              final ({String id, String label, String resource}) t =
                  widget.tabs[i];
              final bool active = t.id == _tab;
              return Material(
                color: active ? HelmPalette.navySite : Colors.white,
                borderRadius: BorderRadius.circular(19),
                child: InkWell(
                  onTap: () => setState(() => _tab = t.id),
                  borderRadius: BorderRadius.circular(19),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(19),
                      border: Border.all(
                        color: active
                            ? HelmPalette.navySite
                            : HelmPalette.navySite.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Text(
                      t.label,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight:
                            active ? FontWeight.w800 : FontWeight.w600,
                        color:
                            active ? Colors.white : HelmPalette.graphite700,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),

        Expanded(
          child: _tab == 'dashboard'
              ? RefreshIndicator(
                  onRefresh: _loadStats,
                  child: _DashboardTab(
                    stats: _stats,
                    loading: _loadingStats,
                    kpis: widget.kpis,
                  ),
                )
              : RefreshIndicator(
                  onRefresh: () async {
                    setState(() {
                      _lists.remove(_tab);
                    });
                    await _ensureList(_tab);
                  },
                  child: listLoading
                      ? ListView(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                          children: <Widget>[
                            for (int i = 0; i < 5; i++) ...<Widget>[
                              const ShimmerBox(
                                  width: double.infinity,
                                  height: 64,
                                  radius: 12),
                              const SizedBox(height: 8),
                            ],
                          ],
                        )
                      : _ListTab(rows: rows ?? const <ComplList>[]),
                ),
        ),
      ],
    );
  }
}

// ─── Onglet Tableau de bord (KPIs du web) ───────────────────────────────────

class _DashboardTab extends StatelessWidget {
  const _DashboardTab({
    required this.stats,
    required this.loading,
    required this.kpis,
  });

  final ComplStats? stats;
  final bool loading;
  final List<({String key, String label})> kpis;

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 4; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 80, radius: 12),
            const SizedBox(height: 10),
          ],
        ],
      );
    }
    final ComplStats? s = stats;
    final List<({String key, String label, num? value})> values =
        <({String key, String label, num? value})>[
      for (final ({String key, String label}) k in kpis)
        if (s?.numField(k.key) != null)
          (key: k.key, label: k.label, value: s!.numField(k.key)),
    ];
    final List<Map<String, dynamic>> top =
        s?.listField('topBooks') ?? const <Map<String, dynamic>>[];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        if (values.isEmpty)
          const _ComplEmpty(
              message:
                  'Statistiques indisponibles (année scolaire ou service '
                  'inaccessible). Réessayez en tirant la liste.')
        else
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 2.2,
            children: <Widget>[
              for (final ({String key, String label, num? value}) v in values)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: HelmPalette.borderLight),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        v.value is int || (v.value ?? 0).round() == v.value
                            ? '${v.value?.round()}'
                            : '${v.value}',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: HelmPalette.graphite900,
                        ),
                      ),
                      Text(
                        v.label,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 10, color: HelmPalette.graphite500),
                      ),
                    ],
                  ),
                ),
            ],
          ),

        // Listes annexes du dashboard (ex: topBooks library)
        if (top.isNotEmpty) ...<Widget>[
          const SizedBox(height: 14),
          const Text(
            'CLASSEMENT',
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w900,
              color: HelmPalette.graphite500,
              letterSpacing: 1.4,
            ),
          ),
          const SizedBox(height: 8),
          for (final Map<String, dynamic> item in top.take(5))
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '${item['title'] ?? item['name'] ?? '—'}'
                      '${item['author'] != null ? ' — ${item['author']}' : ''}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: HelmPalette.graphite900,
                      ),
                    ),
                  ),
                  Text('${item['count'] ?? ''}',
                      style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy600)),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

// ─── Onglet liste générique ─────────────────────────────────────────────────

class _ListTab extends StatelessWidget {
  const _ListTab({required this.rows});

  final List<ComplList> rows;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: const <Widget>[
          _ComplEmpty(
            message:
                'Aucune donnée pour cette section. Créez les éléments depuis '
                'la version web ou vérifiez la connexion.',
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        ...rows.map(_ComplTile.new),
      ],
    );
  }
}

class _ComplTile extends StatelessWidget {
  const _ComplTile(this.item);

  final ComplList item;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  item.title,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                if (item.subtitle.isNotEmpty)
                  Text(
                    item.subtitle,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 10.5, color: HelmPalette.graphite500),
                  ),
                if (item.date != null && item.date!.isNotEmpty)
                  Text(
                    _frDate(item.date),
                    style: const TextStyle(
                        fontSize: 10, color: HelmPalette.graphite500),
                  ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              if (item.amount != null)
                Text(
                  '${_fmtAmount(item.amount!)} F',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF059669),
                  ),
                ),
              if (item.count != null)
                Text(
                  '× ${item.count}',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.graphite700,
                  ),
                ),
              if (item.status != null && item.status!.isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(top: 3),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: HelmPalette.navySite.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    _statusFr(item.status!),
                    style: const TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navySite,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ComplEmpty extends StatelessWidget {
  const _ComplEmpty({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontSize: 11.5,
          color: HelmPalette.graphite500,
          height: 1.45,
        ),
      ),
    );
  }
}

// ─── Utilitaires ────────────────────────────────────────────────────────────

/// Statuts courants traduits (defensive — l'anglais reste lisible).
String _statusFr(String status) {
  const Map<String, String> map = <String, String>{
    'ACTIVE': 'Actif', 'INACTIVE': 'Inactif', 'PENDING': 'En attente',
    'APPROVED': 'Approuvé', 'REJECTED': 'Refusé', 'CANCELLED': 'Annulé',
    'OPEN': 'Ouvert', 'CLOSED': 'Fermé', 'RESOLVED': 'Résolu',
    'RETURNED': 'Rendu', 'BORROWED': 'Emprunté', 'OVERDUE': 'En retard',
    'LOST': 'Perdu', 'AVAILABLE': 'Disponible', 'OUT_OF_STOCK': 'Rupture',
    'LOW': 'Faible', 'HIGH': 'Élevé', 'CRITICAL': 'Critique',
    'MODERATE': 'Modéré', 'VALIDATED': 'Validé', 'DRAFT': 'Brouillon',
    'PUBLISHED': 'Publié', 'CONFIRMED': 'Confirmé', 'PRESENT': 'Présent',
    'ABSENT': 'Absent', 'LATE': 'Retard', 'MISSION': 'Mission',
    'HALF_DAY': 'Demi-journée', 'SCHEDULED': 'Planifié', 'DONE': 'Terminé',
    'IN_PROGRESS': 'En cours', 'COMPLETED': 'Terminé', 'MAJOR': 'Majeur',
    'MINOR': 'Mineur', 'MAINTENANCE': 'Maintenance', 'ON_ROUTE': 'En route',
    'IDLE': 'Au repos',
  };
  return map[status.toUpperCase()] ?? status;
}

String _fmtAmount(num amount) {
  final String s = amount.toInt().toString();
  final StringBuffer out = StringBuffer();
  for (int i = 0; i < s.length; i++) {
    out.write(s[i]);
    final int remaining = s.length - 1 - i;
    if (remaining > 0 && remaining % 3 == 0) out.write(' ');
  }
  return out.toString();
}

String _frDate(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final RegExpMatch? m =
      RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(iso);
  if (m == null) return iso.length > 10 ? iso.substring(0, 10) : iso;
  return '${m.group(3)}/${m.group(2)}/${m.group(1)}';
}


// ═══════════════════════════════════════════════════════════════════════════
// Widgets publics — réutilisés par les écrans Cantine et Shop étendus.
// ═══════════════════════════════════════════════════════════════════════════

/// Charge une ressource complémentaire et affiche sa liste (ou le détail
/// clé/valeur si l'API renvoie un objet de configuration).
class ComplResourceLoader extends ConsumerStatefulWidget {
  const ComplResourceLoader({
    super.key,
    required this.module,
    required this.resource,
  });

  final String module;
  final String resource;

  @override
  ConsumerState<ComplResourceLoader> createState() =>
      _ComplResourceLoaderState();
}

class _ComplResourceLoaderState extends ConsumerState<ComplResourceLoader> {
  ComplRepository? _repo;
  bool _loading = true;
  List<ComplList>? _rows;
  Map<String, dynamic>? _config;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final String? yearId =
        ref.read(authControllerProvider).tenant?.academicYearId;
    if (yearId == null || yearId.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    _repo ??= ComplRepository(ref.read(apiClientProvider).dio);
    if (widget.resource.endsWith('/settings') ||
        widget.resource.endsWith('/configuration')) {
      // Configuration : objet clé/valeur lu en direct.
      final Response<dynamic>? res = await _repo!.dioGetRaw(
          '/modules-complementaires/${widget.resource}',
          <String, dynamic>{'academicYearId': yearId});
      final dynamic d = res?.data;
      if (mounted) {
        setState(() {
          _config = d is Map<String, dynamic>
              ? (d['data'] is Map<String, dynamic>
                  ? d['data'] as Map<String, dynamic>
                  : d)
              : null;
          _loading = false;
        });
      }
      return;
    }
    final List<String> parts = widget.resource.split('/');
    final List<ComplList> rows =
        await _repo!.list(parts[0], parts[1], yearId);
    if (!mounted) return;
    setState(() {
      _rows = rows;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 5; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 64, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    if (_config != null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: _config!.isEmpty
                ? const Text(
                    'Aucune configuration enregistrée — configurez depuis la '
                    'version web (Paramètres).',
                    style: TextStyle(
                        fontSize: 11.5, color: HelmPalette.graphite500),
                  )
                : Column(
                    children: <Widget>[
                      for (final MapEntry<String, dynamic> e
                          in _config!.entries)
                        if (e.value is! Map && e.value is! List)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: <Widget>[
                                Expanded(
                                  child: Text(
                                    e.key,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      color: HelmPalette.graphite500,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  '${e.value}',
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: HelmPalette.graphite900,
                                  ),
                                ),
                              ],
                            ),
                          ),
                    ],
                  ),
          ),
        ],
      );
    }
    final List<ComplList> rows = _rows ?? const <ComplList>[];
    if (rows.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: const <Widget>[
          _ComplEmpty(
            message:
                'Aucune donnée pour cette section. Créez les éléments depuis '
                'la version web ou vérifiez la connexion.',
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[...rows.map(_ComplTile.new)],
    );
  }
}

/// Panneau KPI public — réutilise la grille de dashboard pour un module.
class ComplStatsPanel extends ConsumerStatefulWidget {
  const ComplStatsPanel({
    super.key,
    required this.statsModule,
    required this.kpis,
  });

  final String statsModule;
  final List<({String key, String label})> kpis;

  @override
  ConsumerState<ComplStatsPanel> createState() => _ComplStatsPanelState();
}

class _ComplStatsPanelState extends ConsumerState<ComplStatsPanel> {
  ComplRepository? _repo;
  bool _loading = true;
  ComplStats? _stats;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final String? yearId =
        ref.read(authControllerProvider).tenant?.academicYearId;
    if (yearId == null || yearId.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    _repo ??= ComplRepository(ref.read(apiClientProvider).dio);
    final ComplStats? stats =
        await _repo!.stats(widget.statsModule, yearId);
    if (!mounted) return;
    setState(() {
      _stats = stats;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return _DashboardTab(stats: _stats, loading: _loading, kpis: widget.kpis);
  }
}
