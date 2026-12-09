import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../compl/compl_screen.dart';
import 'canteen_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Cantine — réplique du cœur du module web (ShopCanteenModulePage mode
// 'canteen') : 3 onglets mobiles parmi les 12 sous-modules web.
//   • Tableau de Bord : KPIs (inscrits, repas du jour, alertes stock, score
//     hygiène), menu du jour, activité récente, alertes
//   • Menus : liste des menus publiés
//   • Élèves inscrits : inscriptions cantine (classe, formule, statut)
// ═══════════════════════════════════════════════════════════════════════════

const List<({String id, String label})> kCanteenTabs = <({String id, String label})>[
  (id: 'dashboard', label: 'Tableau de Bord'),
  (id: 'menus', label: 'Menus'),
  (id: 'enrollments', label: 'Inscriptions'),
  (id: 'students', label: 'Élèves inscrits'),
  (id: 'attendance', label: 'Présences'),
  (id: 'diets', label: 'Régimes & Allergies'),
  (id: 'payments', label: 'Paiements'),
  (id: 'stocks', label: 'Stocks'),
  (id: 'suppliers', label: 'Fournisseurs'),
  (id: 'incidents', label: 'Incidents & Hygiène'),
  (id: 'reports', label: 'Rapports'),
  (id: 'settings', label: 'Paramètres'),
];

/// Ressources API génériques des onglets étendus (modules-complementaires).
const Map<String, String> kCanteenResources = <String, String>{
  'attendance': 'canteen/attendance',
  'diets': 'canteen/diets',
  'payments': 'canteen/payments',
  'stocks': 'canteen/stocks',
  'suppliers': 'canteen/suppliers',
  'incidents': 'canteen/incidents',
};

/// KPIs du panneau Rapports — mêmes clés que le dashboard web canteen.
const List<({String key, String label})> kCanteenKpis = <({String key, String label})>[
  (key: 'enrolledStudents', label: 'Élèves inscrits'),
  (key: 'mealsToday', label: 'Repas du jour'),
  (key: 'stockAlerts', label: 'Alertes stock'),
];

class CanteenModuleScreen extends ConsumerStatefulWidget {
  const CanteenModuleScreen({super.key});

  @override
  ConsumerState<CanteenModuleScreen> createState() => _CanteenModuleScreenState();
}

class _CanteenModuleScreenState extends ConsumerState<CanteenModuleScreen> {
  CanteenRepository? _repo;
  String _tab = 'dashboard';
  bool _loading = true;
  CanteenStats? _stats;
  List<CanteenMenu> _menus = const <CanteenMenu>[];
  List<CanteenEnrollment> _enrollments = const <CanteenEnrollment>[];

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
    _repo ??= CanteenRepository(ref.read(apiClientProvider).dio);
    final CanteenRepository repo = _repo!;
    final List<dynamic> results = await Future.wait(<Future<dynamic>>[
      repo.stats(yearId),
      repo.menus(yearId),
      repo.enrollments(yearId),
    ]);
    if (!mounted) return;
    setState(() {
      _stats = results[0] is CanteenStats ? results[0] as CanteenStats : null;
      _menus = results[1] as List<CanteenMenu>;
      _enrollments = results[2] as List<CanteenEnrollment>;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // ── En-tête (positionnement web : module cantine pur) ──
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'Cantine',
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                _stats != null
                    ? '${_stats!.enrolledStudents} élève(s) inscrit(s) · '
                        '${_stats!.mealsToday} repas aujourd\'hui'
                    : 'Inscriptions, menus, présences et gestion quotidienne',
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
            itemCount: kCanteenTabs.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (BuildContext context, int i) {
              final ({String id, String label}) t = kCanteenTabs[i];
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
          child: _loading
              ? ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  children: <Widget>[
                    for (int i = 0; i < 5; i++) ...<Widget>[
                      const ShimmerBox(
                          width: double.infinity, height: 70, radius: 12),
                      const SizedBox(height: 8),
                    ],
                  ],
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: _TabBody(state: this),
                ),
        ),
      ],
    );
  }
}

class _TabBody extends StatelessWidget {
  const _TabBody({required this.state});

  final _CanteenModuleScreenState state;

  @override
  Widget build(BuildContext context) {
    switch (state._tab) {
      case 'menus':
        return _MenusList(state._menus);
      case 'students':
        return _EnrollmentsList(state._enrollments);
      case 'reports':
        return const ComplStatsPanel(
            statsModule: 'canteen', kpis: kCanteenKpis);
      case 'settings':
        return const ComplResourceLoader(
            module: 'canteen', resource: 'canteen/settings');
      default:
        final String? res = kCanteenResources[state._tab];
        if (res != null) {
          return ComplResourceLoader(module: 'canteen', resource: res);
        }
        return _Dashboard(state._stats);
    }
  }
}

// ─── Tableau de bord ────────────────────────────────────────────────────────

class _Dashboard extends StatelessWidget {
  const _Dashboard(this.stats);

  final CanteenStats? stats;

  @override
  Widget build(BuildContext context) {
    final CanteenStats? s = stats;
    if (s == null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: const <Widget>[
          CanteenEmptyState(
            message:
                'Tableau de bord indisponible (année scolaire ou service '
                'cantine inaccessible). Réessayez en tirant la liste.',
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.55,
          children: <Widget>[
            CanteenStatCard(
                title: 'Élèves inscrits',
                value: '${s.enrolledStudents}',
                icon: Icons.groups_outlined,
                color: const HelmPalette.navy600),
            CanteenStatCard(
                title: 'Repas du jour',
                value: '${s.mealsToday}',
                icon: Icons.restaurant_outlined,
                color: const Color(0xFF059669)),
            CanteenStatCard(
                title: 'Alertes stock',
                value: '${s.stockAlerts}',
                icon: Icons.inventory_2_outlined,
                color: const Color(0xFFD97706)),
            CanteenStatCard(
                title: 'Score hygiène',
                value: s.hygieneScore ?? '—',
                icon: Icons.health_and_safety_outlined,
                color: const Color(0xFF7C3AED)),
          ],
        ),

        // Menu du jour
        if (s.todayMenu.isNotEmpty) ...<Widget>[
          const SizedBox(height: 16),
          const CanteenSectionHeader(title: 'Menu du jour'),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Column(
              children: <Widget>[
                for (final ({String label, String value}) m in s.todayMenu)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: <Widget>[
                        Text(
                          m.label,
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite500,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            m.value,
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: HelmPalette.graphite900,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],

        // Activité récente
        if (s.recentActivity.isNotEmpty) ...<Widget>[
          const SizedBox(height: 16),
          const CanteenSectionHeader(title: 'Activité récente'),
          ...s.recentActivity.take(6).map(_ActivityTile.new),
        ],

        // Alertes
        if (s.alerts.isNotEmpty) ...<Widget>[
          const SizedBox(height: 16),
          const CanteenSectionHeader(title: 'Alertes'),
          ...s.alerts.take(5).map(_AlertTile.new),
        ],
      ],
    );
  }
}

class _ActivityTile extends StatelessWidget {
  const _ActivityTile(this.item);

  final ({String student, String time, String status}) item;

  @override
  Widget build(BuildContext context) {
    final bool present =
        item.status.toLowerCase().contains('present') ||
            item.status.toUpperCase() == 'OK';
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            present ? Icons.check_circle_outline : Icons.help_outline,
            size: 15,
            color: present
                ? const Color(0xFF059669)
                : const Color(0xFF64748B),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              item.student,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: HelmPalette.graphite900,
              ),
            ),
          ),
          Text(
            item.status,
            style: const TextStyle(
                fontSize: 10, color: HelmPalette.graphite500),
          ),
          const SizedBox(width: 8),
          Text(
            item.time,
            style: const TextStyle(
                fontSize: 9.5, color: HelmPalette.graphite500),
          ),
        ],
      ),
    );
  }
}

class _AlertTile extends StatelessWidget {
  const _AlertTile(this.item);

  final ({String type, String title, String desc, String time}) item;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Icon(Icons.warning_amber_outlined,
              size: 15, color: Color(0xFFD97706)),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  item.title,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF92400E),
                  ),
                ),
                if (item.desc.isNotEmpty)
                  Text(
                    item.desc,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 10,
                      height: 1.3,
                      color: Color(0xFFA16207),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Menus ──────────────────────────────────────────────────────────────────

class _MenusList extends StatelessWidget {
  const _MenusList(this.menus);

  final List<CanteenMenu> menus;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        const CanteenSectionHeader(title: 'Menus publiés'),
        if (menus.isEmpty)
          const CanteenEmptyState(
              message: 'Aucun menu publié. Créez les menus depuis la version web.')
        else
          ...menus.map(_MenuTile.new),
      ],
    );
  }
}

class _MenuTile extends StatelessWidget {
  const _MenuTile(this.m);

  final CanteenMenu m;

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
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: const Color(0xFFECFDF5),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.restaurant_menu_outlined,
                size: 17, color: Color(0xFF059669)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  m.main ?? 'Menu',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  [m.period, m.side].whereType<String>().join(' • '),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 10.5, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Text(
                canteenDate(m.date),
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: HelmPalette.graphite700,
                ),
              ),
              if (m.price != null)
                Text(
                  '${m.price} F',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF059669),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// ─── Élèves inscrits ────────────────────────────────────────────────────────

class _EnrollmentsList extends StatelessWidget {
  const _EnrollmentsList(this.enrollments);

  final List<CanteenEnrollment> enrollments;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        CanteenSectionHeader(
            title: 'Inscriptions cantine (${enrollments.length})'),
        if (enrollments.isEmpty)
          const CanteenEmptyState(
              message: 'Aucun élève inscrit à la cantine pour cette année.')
        else
          ...enrollments.map(_EnrollmentTile.new),
      ],
    );
  }
}

class _EnrollmentTile extends StatelessWidget {
  const _EnrollmentTile(this.e);

  final CanteenEnrollment e;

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
          CircleAvatar(
            radius: 16,
            backgroundColor: const Color(0xFFEFF6FF),
            child: Text(
              e.studentName.isNotEmpty ? e.studentName[0].toUpperCase() : 'E',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w900,
                color: HelmPalette.navy700,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  e.studentName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  [e.className, e.matricule, e.plan]
                      .whereType<String>()
                      .join(' • '),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 10, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: e.status.toUpperCase() == 'ACTIVE'
                  ? const Color(0xFFDCFCE7)
                  : const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              e.status.toUpperCase() == 'ACTIVE' ? 'Actif' : e.status,
              style: TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w900,
                color: e.status.toUpperCase() == 'ACTIVE'
                    ? const Color(0xFF166534)
                    : const Color(0xFF475569),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Widgets partagés du module ─────────────────────────────────────────────

class CanteenStatCard extends StatelessWidget {
  const CanteenStatCard({
    super.key,
    required this.title,
    required this.value,
    required this.icon,
    required this.color,
  });

  final String title;
  final String value;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 18, color: color),
          const Spacer(),
          Text(
            value,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: HelmPalette.graphite900,
            ),
          ),
          Text(
            title,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 10, color: HelmPalette.graphite500),
          ),
        ],
      ),
    );
  }
}

class CanteenSectionHeader extends StatelessWidget {
  const CanteenSectionHeader({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        title.toUpperCase(),
        style: const TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w900,
          color: HelmPalette.graphite500,
          letterSpacing: 1.4,
        ),
      ),
    );
  }
}

class CanteenEmptyState extends StatelessWidget {
  const CanteenEmptyState({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 18),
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

/// Date FR courte.
String canteenDate(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final RegExpMatch? m =
      RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(iso);
  if (m == null) return iso.length > 10 ? iso.substring(0, 10) : iso;
  return '${m.group(3)}/${m.group(2)}/${m.group(1)}';
}
