import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/auth/year_helpers.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'shop_repository.dart';
import 'shop_tabs.dart';

// ═══════════════════════════════════════════════════════════════════════════
// ACADEMIA SHOP & ÉCONOMAT — parité 100 % avec le module web routé
// `/app/shop` (ShopCanteenModulePage mode='shop', accent amber/orange).
//
// 10 sous-modules visibles (mêmes libellés que la sidebar web) :
//   Vue d'ensemble · Catalogue · Commandes · Ventes (POS) · Paiements ·
//   Stocks & Inventaires · Fournisseurs & Achats · Kits Scolaires ·
//   Rapports & Stats · Configuration
// (Remises/Retraits/Retours : sidebar web COMMENTÉE → hors périmètre parité.)
//
// ⭐ EXPORTS PDF RÉELS du web répliqués : journal des ventes (période
//    optionnelle), catalogue, stocks, reçu de vente individuel + renvoi
//    Email / Helm Connect — mêmes routes Puppeteer backend, même contenu.
// ═══════════════════════════════════════════════════════════════════════════

const List<({String id, String label})> kShopTabs = <({String id, String label})>[
  (id: 'dashboard', label: "Vue d'ensemble"),
  (id: 'catalog', label: 'Catalogue'),
  (id: 'orders', label: 'Commandes'),
  (id: 'pos', label: 'Ventes (POS)'),
  (id: 'payments', label: 'Paiements'),
  (id: 'inventory', label: 'Stocks & Inventaires'),
  (id: 'suppliers', label: 'Fournisseurs & Achats'),
  (id: 'kits', label: 'Kits Scolaires'),
  (id: 'analysis', label: 'Rapports & Stats'),
  (id: 'settings', label: 'Configuration'),
];

/// Modes de paiement — même mapping que ShopPayments.tsx.
const Map<String, String> kShopPaymentModeLabels = <String, String>{
  'CASH': 'Espèces',
  'FEDAPAY': 'FedaPay',
  'WALLET': 'Portefeuille',
  'CARD': 'Carte bancaire',
  'MOBILE_MONEY': 'Mobile Money',
};

class ShopModuleScreen extends ConsumerStatefulWidget {
  const ShopModuleScreen({super.key});

  @override
  ConsumerState<ShopModuleScreen> createState() => _ShopModuleScreenState();
}

class _ShopModuleScreenState extends ConsumerState<ShopModuleScreen> {
  ShopRepository? _repo;
  String _tab = 'dashboard';
  bool _loading = true;
  ShopStats? _stats;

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
    _repo ??= ShopRepository(ref.read(apiClientProvider).dio);
    final ShopStats? s = await _repo!.stats(yid);
    if (!mounted) return;
    setState(() {
      _stats = s;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // ── En-tête (titre web : « Academia Shop & Économat ») ──
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'Academia Shop & Économat',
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
                    ? '${_stats!.totalProducts} produit(s) actif(s) · '
                        'CA 30j : ${shopFcfa(_stats!.totalRevenueMonth)}'
                    : 'Catalogue, ventes POS, stocks et économat',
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
            itemCount: kShopTabs.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (BuildContext context, int i) {
              final ({String id, String label}) t = kShopTabs[i];
              final bool active = t.id == _tab;
              return Material(
                color: active ? const Color(0xFFEA580C) : Colors.white,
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
                            ? const Color(0xFFEA580C)
                            : const Color(0xFFEA580C).withValues(alpha: 0.25),
                      ),
                    ),
                    child: Text(
                      t.label,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: active ? Colors.white : const Color(0xFFC2410C),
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
                  color: const Color(0xFFEA580C),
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

  final _ShopModuleScreenState state;

  @override
  Widget build(BuildContext context) {
    switch (state._tab) {
      case 'catalog':
        return ShopCatalogTab(repo: state._repo!, yearId: state.yearId ?? '');
      case 'orders':
        return ShopOrdersTab(repo: state._repo!, yearId: state.yearId ?? '');
      case 'pos':
        return ShopPosTab(repo: state._repo!, yearId: state.yearId ?? '');
      case 'payments':
        return ShopPaymentsTab(repo: state._repo!, yearId: state.yearId ?? '');
      case 'inventory':
        return ShopStocksTab(repo: state._repo!, yearId: state.yearId ?? '');
      case 'suppliers':
        return ShopSuppliersTab(repo: state._repo!, yearId: state.yearId ?? '');
      case 'kits':
        return ShopKitsTab(repo: state._repo!, yearId: state.yearId ?? '');
      case 'analysis':
        return ShopAnalysisTab(repo: state._repo!, yearId: state.yearId ?? '');
      case 'settings':
        return ShopSettingsTab(repo: state._repo!);
      default:
        return ShopDashboard(
          stats: state._stats,
          repo: state._repo,
          yearId: state.yearId ?? '',
        );
    }
  }
}

// ─── Vue d'ensemble (miroir ShopDashboard.tsx) ───────────────────────────────

class ShopDashboard extends StatelessWidget {
  const ShopDashboard({
    super.key,
    required this.stats,
    required this.repo,
    required this.yearId,
  });

  final ShopStats? stats;
  final ShopRepository? repo;
  final String yearId;

  @override
  Widget build(BuildContext context) {
    final ShopStats? s = stats;
    if (s == null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: const <Widget>[
          ShopEmptyState(
            message:
                "Vue d'ensemble indisponible. Réessayez en tirant la liste.",
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        // 4 KPIs (libellés web : Chiffre d'affaires (mois) / Ventes totales
        // (30j) / Commandes en attente / Articles en rupture)
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.55,
          children: <Widget>[
            ShopStatCard(
                title: "Chiffre d'affaires (mois)",
                value: shopFcfa(s.totalRevenueMonth),
                icon: Icons.trending_up,
                color: const Color(0xFFEA580C)),
            ShopStatCard(
                title: 'Ventes totales (30j)',
                value: '${s.totalSalesMonth}',
                icon: Icons.archive_outlined,
                color: HelmPalette.navySite),
            ShopStatCard(
                title: 'Commandes en attente',
                value: '${s.pendingOrders}',
                icon: Icons.schedule,
                color: const Color(0xFFD97706)),
            ShopStatCard(
                title: 'Articles en rupture',
                value: '${s.lowStockAlerts}',
                icon: Icons.error_outline,
                color: HelmPalette.crimson500),
          ],
        ),

        // Performance des ventes — graphique 30 jours (miroir du AreaChart
        // Recharts web : évolution du CA).
        const SizedBox(height: 16),
        const ShopSectionHeader(title: 'Performance des ventes'),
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
              const Text('Évolution du CA sur les 30 derniers jours',
                  style: TextStyle(fontSize: 11,
                      color: HelmPalette.graphite500)),
              const SizedBox(height: 10),
              s.dailyRevenue.isEmpty
                  ? const ShopEmptyState(
                      message: 'Aucune donnée de vente sur la période.')
                  : _RevenueSparkline(daily: s.dailyRevenue),
            ],
          ),
        ),

        // Top produits (top 5)
        const SizedBox(height: 16),
        const ShopSectionHeader(title: 'Top produits'),
        if (s.topProducts.isEmpty)
          const ShopEmptyState(message: 'Aucune vente sur la période.')
        else
          ...s.topProducts
              .take(5)
              .map((({String name, int sales, num revenue}) p) => ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const CircleAvatar(
                      radius: 15,
                      backgroundColor: Color(0xFFFFF7ED),
                      child: Icon(Icons.inventory_2_outlined,
                          size: 15, color: Color(0xFFEA580C)),
                    ),
                    title: Text(p.name,
                        style: const TextStyle(fontSize: 13,
                            fontWeight: FontWeight.w700)),
                    subtitle: Text('${p.sales} ventes',
                        style: const TextStyle(fontSize: 11,
                            color: HelmPalette.graphite500)),
                    trailing: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEA580C).withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(shopFcfa(p.revenue),
                          style: const TextStyle(fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFC2410C))),
                    ),
                  )),

        // Ventes récentes + Exporter le journal (PDF RÉEL — parité web)
        const SizedBox(height: 16),
        Row(
          children: <Widget>[
            const Expanded(
              child: ShopSectionHeader(title: 'Ventes récentes'),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                if (repo == null) return;
                final bool ok = await repo!.downloadPaymentsHistoryPdf(
                    yearId,
                    'Journal_Ventes_${DateTime.now().toIso8601String().substring(0, 10)}.pdf');
                if (context.mounted) {
                  shopToast(context, ok
                      ? 'Journal des ventes exporté'
                      : 'Export impossible — vérifiez la connexion');
                }
              },
              icon: const Icon(Icons.download_outlined, size: 15),
              label: const Text('Exporter le journal',
                  style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        if (s.recentOrders.isEmpty)
          const ShopEmptyState(message: 'Aucune vente récente.')
        else
          ...s.recentOrders.take(6).map<Widget>(
                  // ⚠️ Paramètres typés nullable : les champs du record
                  //    peuvent être nuls selon la réponse du backend.
                  (({String? ref, String? client, num? amount, String? status,
                          String? time}) a) =>
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text((a.ref ?? '').isEmpty
                              ? (a.client ?? '')
                              : '${a.ref ?? ''} · ${a.client ?? ''}',
                              style: const TextStyle(fontSize: 12.5,
                                  fontWeight: FontWeight.w700)),
                        ),
                        Text(shopFcfa(a.amount ?? 0),
                            style: const TextStyle(fontSize: 12.5,
                                fontWeight: FontWeight.w800)),
                      ],
                    ),
                    subtitle: Text(a.time ?? '',
                        style: const TextStyle(fontSize: 10.5,
                            color: HelmPalette.graphite500)),
                    trailing: Container(
                      width: 8, height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: (a.status ?? '').toUpperCase() == 'PAID'
                            ? const Color(0xFF059669)
                            : const Color(0xFFD97706),
                      ),
                    ),
                  )),
      ],
    );
  }
}

/// Graphique CA 30 jours — barres horizontales sans dépendance (miroir
/// simplifié de l'AreaChart Recharts du web).
class _RevenueSparkline extends StatelessWidget {
  final List<({String day, num revenue})> daily;
  const _RevenueSparkline({required this.daily});

  @override
  Widget build(BuildContext context) {
    final num max = daily.fold<num>(0, (num m, d) => d.revenue > m ? d.revenue : m);
    return SizedBox(
      height: 110,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: daily
            .take(30)
            .map((({String day, num revenue}) d) => Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 1.5),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: <Widget>[
                        Container(
                          height: max == 0
                              ? 4
                              : ((d.revenue / max) * 90).clamp(4, 90).toDouble(),
                          decoration: BoxDecoration(
                            color: d.revenue > 0
                                ? const Color(0xFFEA580C)
                                : HelmPalette.mist,
                            borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(3)),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(d.day.length >= 10 ? d.day.substring(8, 10) : '',
                            style: const TextStyle(fontSize: 7.5,
                                color: HelmPalette.graphite500)),
                      ],
                    ),
                  ),
                ))
            .toList(),
      ),
    );
  }
}

// ─── Widgets partagés (conservés) ────────────────────────────────────────────

class ShopStatCard extends StatelessWidget {
  const ShopStatCard({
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
                  fontSize: value.length > 10 ? 13 : 19,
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

class ShopSectionHeader extends StatelessWidget {
  const ShopSectionHeader({super.key, required this.title});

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

class ShopEmptyState extends StatelessWidget {
  const ShopEmptyState({super.key, required this.message});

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
void shopToast(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
  );
}
