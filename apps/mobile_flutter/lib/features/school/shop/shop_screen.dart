import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../compl/compl_screen.dart';
import 'shop_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Academia Shop — réplique du cœur du module web (ShopCanteenModulePage mode
// 'shop') : 3 onglets mobiles parmi les 14 sous-modules web.
//   • Vue d'ensemble : KPIs (CA du mois, ventes 30j, commandes en attente,
//     ruptures), top produits, commandes récentes
//   • Catalogue : produits avec prix et stock
//   • Commandes : liste avec client, élève, montant, statut
// Les vues d'écriture (POS, stocks, fournisseurs, kits, configuration)
// restent sur le web.
// ═══════════════════════════════════════════════════════════════════════════

const List<({String id, String label})> kShopTabs = <({String id, String label})>[
  (id: 'dashboard', label: 'Vue d\'ensemble'),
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

/// Ressources API génériques des onglets étendus (modules-complementaires).
/// ⭐ FIX 2026-12-11 — « Paiements » : GET shop/payments N'EXISTE PAS côté
///    API (404 avalé → liste vide permanente) ; le web lit shop/sales
///    (ShopPayments.tsx) — alignement sur la même source.
const Map<String, String> kShopResources = <String, String>{
  'pos': 'shop/sales',
  'payments': 'shop/sales',
  'inventory': 'shop/stocks',
  'suppliers': 'shop/suppliers',
  'kits': 'shop/kits',
};

/// KPIs du panneau Rapports & Stats — mêmes clés que le dashboard web shop.
const List<({String key, String label})> kShopKpis = <({String key, String label})>[
  (key: 'totalRevenueMonth', label: 'CA du mois'),
  (key: 'totalSalesMonth', label: 'Ventes (30 j)'),
  (key: 'totalOrders', label: 'Commandes en attente'),
  (key: 'lowStockAlerts', label: 'Articles en rupture'),
];

/// Libellés modes de paiement — mapping exact du web.
const Map<String, String> kShopPaymentModeLabels = <String, String>{
  'CASH': 'Espèces',
  'FEDAPAY': 'FedaPay',
  'WALLET': 'Portefeuille',
  'CARD': 'Carte',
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
  List<ShopProduct> _products = const <ShopProduct>[];
  List<ShopOrder> _orders = const <ShopOrder>[];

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
    _repo ??= ShopRepository(ref.read(apiClientProvider).dio);
    final ShopRepository repo = _repo!;
    final List<dynamic> results = await Future.wait(<Future<dynamic>>[
      repo.stats(yearId),
      repo.products(yearId),
      repo.orders(yearId),
    ]);
    if (!mounted) return;
    setState(() {
      _stats = results[0] is ShopStats ? results[0] as ShopStats : null;
      _products = results[1] as List<ShopProduct>;
      _orders = results[2] as List<ShopOrder>;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // ── En-tête (positionnement web : module boutique pur) ──
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'Academia Shop',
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
                    ? '${_stats!.totalSalesMonth} vente(s) 30 j · '
                        '${_stats!.totalOrders} commande(s) en attente'
                    : 'Catalogue, ventes, commandes et stocks de la boutique',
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

  final _ShopModuleScreenState state;

  @override
  Widget build(BuildContext context) {
    switch (state._tab) {
      case 'catalog':
        return _CatalogList(state._products);
      case 'orders':
        return _OrdersList(state._orders);
      case 'analysis':
        return const ComplStatsPanel(statsModule: 'shop', kpis: kShopKpis);
      case 'settings':
        return const ComplResourceLoader(
            module: 'shop', resource: 'shop/settings');
      default:
        final String? res = kShopResources[state._tab];
        if (res != null) {
          return ComplResourceLoader(module: 'shop', resource: res);
        }
        return _Dashboard(state._stats);
    }
  }
}

// ─── Vue d'ensemble ─────────────────────────────────────────────────────────

class _Dashboard extends StatelessWidget {
  const _Dashboard(this.stats);

  final ShopStats? stats;

  @override
  Widget build(BuildContext context) {
    final ShopStats? s = stats;
    if (s == null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: const <Widget>[
          ShopEmptyState(
            message:
                'Statistiques indisponibles (année scolaire ou service shop '
                'inaccessible). Réessayez en tirant la liste.',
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
            ShopStatCard(
                title: 'CA du mois',
                value: shopCurrency(s.totalRevenueMonth),
                icon: Icons.trending_up_outlined,
                color: const Color(0xFF059669)),
            ShopStatCard(
                title: 'Ventes (30 j)',
                value: '${s.totalSalesMonth}',
                subtitle: 'transactions',
                icon: Icons.shopping_cart_outlined,
                color: HelmPalette.navy600),
            ShopStatCard(
                title: 'Commandes en attente',
                value: '${s.totalOrders}',
                subtitle: 'À préparer',
                icon: Icons.schedule_outlined,
                color: const Color(0xFFD97706)),
            ShopStatCard(
                title: 'Articles en rupture',
                value: '${s.lowStockAlerts}',
                subtitle: 'Action requise',
                icon: Icons.error_outline,
                color: const Color(0xFFDC2626)),
          ],
        ),

        // Top produits
        if (s.topProducts.isNotEmpty) ...<Widget>[
          const SizedBox(height: 16),
          const ShopSectionHeader(title: 'Produits vedettes'),
          ...s.topProducts.take(5).map(_TopProductTile.new),
        ],

        // Commandes récentes
        if (s.recentOrders.isNotEmpty) ...<Widget>[
          const SizedBox(height: 16),
          const ShopSectionHeader(title: 'Commandes récentes'),
          ...s.recentOrders.take(6).map(_RecentOrderTile.new),
        ],
      ],
    );
  }
}

class _TopProductTile extends StatelessWidget {
  const _TopProductTile(this.p);

  final ShopTopProduct p;

  @override
  Widget build(BuildContext context) {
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
          const Icon(Icons.star_outline, size: 15, color: Color(0xFFD97706)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              p.name,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: HelmPalette.graphite900,
              ),
            ),
          ),
          Text(
            '${p.sales} vendu(s)',
            style: const TextStyle(
                fontSize: 10, color: HelmPalette.graphite500),
          ),
          const SizedBox(width: 10),
          Text(
            shopCurrency(p.revenue),
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: Color(0xFF059669),
            ),
          ),
        ],
      ),
    );
  }
}

class _RecentOrderTile extends StatelessWidget {
  const _RecentOrderTile(this.o);

  final ShopRecentOrder o;

  @override
  Widget build(BuildContext context) {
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
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${o.refNo} — ${o.name}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  [o.items, o.student]
                      .whereType<String>()
                      .join(' • '),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 10, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Text(
                shopCurrency(o.amount),
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF059669),
                ),
              ),
              Text(
                kShopPaymentModeLabels[o.mode.toUpperCase()] ?? o.mode,
                style: const TextStyle(
                    fontSize: 9, color: HelmPalette.graphite500),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ─── Catalogue ──────────────────────────────────────────────────────────────

class _CatalogList extends StatelessWidget {
  const _CatalogList(this.products);

  final List<ShopProduct> products;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        ShopSectionHeader(
            title: 'Catalogue (${products.length} produit(s))'),
        if (products.isEmpty)
          const ShopEmptyState(
              message:
                  'Aucun produit. Créez le catalogue depuis la version web '
                  '(Catalogue).')
        else
          ...products.map(_ProductTile.new),
      ],
    );
  }
}

class _ProductTile extends StatelessWidget {
  const _ProductTile(this.p);

  final ShopProduct p;

  @override
  Widget build(BuildContext context) {
    final bool lowStock = (p.stockQty ?? 99) <= 3;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: lowStock
              ? const Color(0xFFDC2626).withValues(alpha: 0.35)
              : HelmPalette.borderLight,
        ),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.inventory_2_outlined,
                size: 17, color: HelmPalette.navy600),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  p.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                if (p.code != null)
                  Text(p.code!,
                      style: const TextStyle(
                          fontSize: 10, color: HelmPalette.graphite500)),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Text(
                p.price != null ? shopCurrency(p.price!) : '—',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF059669),
                ),
              ),
              Text(
                p.stockQty != null ? 'Stock : ${p.stockQty}' : 'Stock : —',
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  color: lowStock
                      ? const Color(0xFFDC2626)
                      : HelmPalette.graphite500,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ─── Commandes ──────────────────────────────────────────────────────────────

const Map<String, ({String label, Color bg, Color fg})> kShopOrderBadges =
    <String, ({String label, Color bg, Color fg})>{
  'PENDING': (label: 'En attente', bg: Color(0xFFFEF3C7), fg: Color(0xFF92400E)),
  'PREPARING': (label: 'En préparation', bg: Color(0xFFDBEAFE), fg: HelmPalette.navy800),
  'READY': (label: 'Prête', bg: Color(0xFFEDE9FE), fg: Color(0xFF5B21B6)),
  'DELIVERED': (label: 'Livrée', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'COMPLETED': (label: 'Terminée', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'CANCELLED': (label: 'Annulée', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
};

class _OrdersList extends StatelessWidget {
  const _OrdersList(this.orders);

  final List<ShopOrder> orders;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        ShopSectionHeader(title: 'Commandes (${orders.length})'),
        if (orders.isEmpty)
          const ShopEmptyState(
              message:
                  'Aucune commande. Les commandes parents/élèves apparaîtront ici.')
        else
          ...orders.map(_OrderTile.new),
      ],
    );
  }
}

class _OrderTile extends StatelessWidget {
  const _OrderTile(this.o);

  final ShopOrder o;

  @override
  Widget build(BuildContext context) {
    final ({String label, Color bg, Color fg}) badge =
        kShopOrderBadges[o.status.toUpperCase()] ??
            (label: o.status, bg: const Color(0xFFF1F5F9), fg: const Color(0xFF475569));
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '${o.refNo} — ${o.customerName}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: badge.bg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  badge.label,
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w900,
                    color: badge.fg,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  [o.studentName, shopDate(o.createdAt)]
                      .whereType<String>()
                      .join(' • '),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 10.5, color: HelmPalette.graphite500),
                ),
              ),
              Text(
                o.amount != null ? shopCurrency(o.amount!) : '—',
                style: const TextStyle(
                  fontSize: 11.5,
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

// ─── Widgets partagés du module ─────────────────────────────────────────────

class ShopStatCard extends StatelessWidget {
  const ShopStatCard({
    super.key,
    required this.title,
    required this.value,
    required this.icon,
    required this.color,
    this.subtitle,
  });

  final String title;
  final String value;
  final String? subtitle;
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
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: HelmPalette.graphite900,
            ),
          ),
          Text(
            title,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: HelmPalette.graphite700,
            ),
          ),
          if (subtitle != null)
            Text(
              subtitle!,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 9, color: HelmPalette.graphite500),
            ),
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

class ShopEmptyState extends StatelessWidget {
  const ShopEmptyState({super.key, required this.message});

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

/// Montant FCFA compact — ex : 1 250 000 → « 1 250 000 F » (séparateurs).
String shopCurrency(num? amount) {
  if (amount == null) return '—';
  final String s = amount.toInt().toString();
  final StringBuffer out = StringBuffer();
  for (int i = 0; i < s.length; i++) {
    out.write(s[i]);
    final int remaining = s.length - 1 - i;
    if (remaining > 0 && remaining % 3 == 0) out.write(' ');
  }
  return '${out} F';
}

/// Date FR courte.
String shopDate(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final RegExpMatch? m =
      RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(iso);
  if (m == null) return iso.length > 10 ? iso.substring(0, 10) : iso;
  return '${m.group(3)}/${m.group(2)}/${m.group(1)}';
}
