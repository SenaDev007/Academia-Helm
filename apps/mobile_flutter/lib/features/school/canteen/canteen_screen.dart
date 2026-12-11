import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/auth/year_helpers.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'canteen_repository.dart';
import 'canteen_tabs.dart';

// ═══════════════════════════════════════════════════════════════════════════
// CANTINE — parité 100 % avec le module web routé `/app/canteen`
// (`ShopCanteenModulePage mode='canteen'` : 12 sous-modules).
//   • Tableau de Bord : 4 KPIs (inscrits, repas du jour, alertes stock, score
//     hygiène), Menu du Jour, Service en Temps Réel, Alertes & Rappels
//   • Menus : CRUD complet (Planifier / Modifier / Supprimer, BENIN_DISHES,
//     vue Liste / Calendrier) — canteen_tabs.dart
//   • Inscriptions : wizard 3 étapes (Classe → Élève → Régime) + Valider/Rejeter
//   • Élèves inscrits, Présences (Pointage en Direct), Régimes & Allergies,
//     Paiements, Stocks, Fournisseurs, Incidents & Hygiène, Rapports,
//     Paramètres — canteen_tabs.dart
// Endpoints identiques au web (proxy BFF → NestJS /modules-complementaires/
// canteen/*) — le mobile appelle l'API directe : mêmes données, même rendu.
// ⚠️ Exports : le web n'a AUCUN export réel (boutons décoratifs) — parité
//    exacte : aucun export mobile non plus (voir AUDIT-PARITE-CANTINE).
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

  String? get yearId =>
      academicYearIdFrom(ref);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final String? yid = yearId;
    if (yid == null || yid.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    _repo ??= CanteenRepository(ref.read(apiClientProvider).dio);
    final CanteenRepository repo = _repo!;
    final List<dynamic> results = await Future.wait(<Future<dynamic>>[
      repo.stats(yid),
      repo.menus(yid),
      repo.enrollments(yid),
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

        // ── Onglets (12 sous-modules — mêmes libellés que la sidebar web) ──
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
                        fontWeight: FontWeight.w700,
                        color: active ? Colors.white : HelmPalette.navySite,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 10),

        // ── Corps ──
        Expanded(
          child: _loading
              ? ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: <Widget>[
                    for (int i = 0; i < 5; i++) ...<Widget>[
                      const ShimmerBox(
                          width: double.infinity, height: 70, radius: 12),
                      const SizedBox(height: 8),
                    ],
                  ],
                )
              : RefreshIndicator(
                  color: HelmPalette.navySite,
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
        return CanteenMenusTab(
            repo: state._repo!, yearId: state.yearId ?? '');
      case 'enrollments':
        // ⭐ FIX — l'onglet « Inscriptions » était MORT (retombait dans le
        //    default → réaffichait le Dashboard). Wizard + validation à parité.
        return CanteenEnrollmentsTab(
            repo: state._repo!, yearId: state.yearId ?? '');
      case 'students':
        return CanteenStudentsTab(
            repo: state._repo!, yearId: state.yearId ?? '');
      case 'attendance':
        return CanteenAttendanceTab(
            repo: state._repo!, yearId: state.yearId ?? '');
      case 'diets':
        return CanteenDietsTab(repo: state._repo!);
      case 'payments':
        return CanteenPaymentsTab(
            repo: state._repo!, yearId: state.yearId ?? '');
      case 'stocks':
        return CanteenStocksTab(repo: state._repo!);
      case 'suppliers':
        return CanteenSuppliersTab(repo: state._repo!);
      case 'incidents':
        return CanteenIncidentsTab(
            repo: state._repo!, yearId: state.yearId ?? '');
      case 'reports':
        return CanteenReportsTab(
            repo: state._repo!, yearId: state.yearId ?? '');
      case 'settings':
        return CanteenSettingsTab(repo: state._repo!);
      default:
        return CanteenDashboard(stats: state._stats);
    }
  }
}

// ─── Tableau de bord (miroir CanteenDashboard.tsx) ──────────────────────────

class CanteenDashboard extends StatelessWidget {
  const CanteenDashboard({super.key, required this.stats});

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
        // 4 cartes KPI (parité web : Élèves Inscrits / Repas Prévus (Midi) /
        // Alertes Stock / Score Hygiène)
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
                color: HelmPalette.navy600),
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

        // Menu du Jour (badge « Matin & Midi » côté web)
        if (s.todayMenu.isNotEmpty) ...<Widget>[
          const SizedBox(height: 16),
          const CanteenSectionHeader(title: 'Menu du Jour'),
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
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: HelmPalette.graphite900,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              if (s.todayMenu.isEmpty)
                const Text('Aucun menu disponible pour aujourd\'hui.',
                    style: TextStyle(fontSize: 12,
                        color: HelmPalette.graphite500)),
              ],
            ),
          ),
        ],
        if (s.todayMenu.isEmpty) ...<Widget>[
          const SizedBox(height: 16),
          const CanteenSectionHeader(title: 'Menu du Jour'),
          const CanteenEmptyState(
              message: 'Aucun menu disponible pour aujourd\'hui.'),
        ],

        // Service en Temps Réel — ⭐ formes réelles du backend :
        // recentActivity = {label, time} (anciennement {student,time,status}
        // supposé → tuiles vides).
        const SizedBox(height: 16),
        const CanteenSectionHeader(title: 'Service en Temps Réel'),
        if (s.recentActivity.isEmpty)
          const CanteenEmptyState(message: 'Aucune activité récente.')
        else
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Column(
              children: s.recentActivity
                  .take(6)
                  .map((({String label, String time}) a) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(
                          radius: 14,
                          backgroundColor: HelmPalette.navySite,
                          child: Text(a.label.isNotEmpty
                              ? a.label[0].toUpperCase() : '·',
                              style: const TextStyle(
                                  fontSize: 11, color: Colors.white)),
                        ),
                        title: Text(a.label,
                            style: const TextStyle(fontSize: 12.5,
                                fontWeight: FontWeight.w700)),
                        trailing: Text(a.time,
                            style: const TextStyle(fontSize: 10.5,
                                color: HelmPalette.graphite500)),
                      ))
                  .toList(),
            ),
          ),

        // Alertes & Rappels — ⭐ forme réelle : incidents bruts
        // {incidentType, description, severity, createdAt}.
        const SizedBox(height: 16),
        const CanteenSectionHeader(title: 'Alertes & Rappels'),
        if (s.alerts.isEmpty)
          const CanteenEmptyState(message: 'Aucune alerte.')
        else
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Column(
              children: s.alerts.take(5).map<Widget>(
                      // ⚠️ Paramètres typés nullable : les champs du record
                      //    peuvent être nuls selon la réponse du backend.
                      (({String? type, String? title, String? desc,
                              String? time}) a) =>
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            const Icon(Icons.warning_amber_rounded,
                                size: 16, color: Color(0xFFD97706)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(a.title ?? '',
                                      style: const TextStyle(fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                          color: HelmPalette.graphite900)),
                                  if ((a.desc ?? '').isNotEmpty)
                                    Text(a.desc ?? '',
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 11,
                                            color: HelmPalette.graphite500)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ))
                  .toList(),
            ),
          ),
      ],
    );
  }
}

// ─── Widgets partagés (conservés) ────────────────────────────────────────────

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
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Icon(icon, size: 18, color: color),
          const SizedBox(height: 4),
          Text(value,
              style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: color)),
          Text(title,
              style: const TextStyle(
                  fontSize: 10.5, color: HelmPalette.graphite500),
              maxLines: 2, overflow: TextOverflow.ellipsis),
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
      child: Text(title,
          style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: HelmPalette.graphite900)),
    );
  }
}

class CanteenEmptyState extends StatelessWidget {
  const CanteenEmptyState({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 8),
      child: Column(
        children: <Widget>[
          Icon(Icons.inbox_outlined,
              size: 34, color: HelmPalette.graphite500.withValues(alpha: 0.4)),
          const SizedBox(height: 8),
          Text(message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 12, color: HelmPalette.graphite500, height: 1.5)),
        ],
      ),
    );
  }
}

/// Toast partagé (miroir useToast du web).
void canteenToast(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
  );
}
