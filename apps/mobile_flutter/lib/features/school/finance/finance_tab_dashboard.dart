import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_motion.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Finances & Économat — Onglet « Tableau de Bord ».
// Réplique 1:1 de `FinanceDashboard.tsx` (web) :
//   • KPIs réels          → GET /finance/reports/kpi?academicYearId=…
//   • Recettes mensuelles → GET /finance/reports/monthly-encaissements?…
//   • Alertes ORION       → GET /orion/alerts?academicYearId=…&acknowledged=true
//   • Impayés (recouvr.)  → GET /finance/collection/arrears?academicYearId=…
// (Le BFF web `/api/*` est un proxy pur vers NestJS — le mobile appelle le
//  NestJS direct sans le préfixe `/api`.)
// Adaptations mobile uniquement : grilles 2 colonnes (point de rupture `sm`),
// barres de proportion animées sans package, pull-to-refresh natif.
// ═══════════════════════════════════════════════════════════════════════════

final NumberFormat _kNum = NumberFormat.decimalPattern('fr');

String _fmtMoney(num v) => '${_kNum.format(v)} F CFA';

/// Tokens Tailwind exacts utilisés par le composant web.
class _Tw {
  static const Color indigo600 = Color(0xFF4F46E5);
  static const Color indigo50 = Color(0xFFEEF2FF);
  static const Color purple600 = Color(0xFF9333EA);
  static const Color purple50 = Color(0xFFFAF5FF);
  static const Color blue600 = HelmPalette.navy600;
  static const Color blue50 = Color(0xFFEFF6FF);
  static const Color blue500 = Color(0xFF3B82F6);
  static const Color emerald600 = Color(0xFF059669);
  static const Color emerald50 = Color(0xFFECFDF5);
  static const Color amber600 = Color(0xFFD97706);
  static const Color amber50 = Color(0xFFFFFBEB);
  static const Color amber200 = Color(0xFFFDE68A);
  static const Color amber500 = Color(0xFFF59E0B);
  static const Color rose600 = Color(0xFFE11D48);
  static const Color rose50 = Color(0xFFFFF1F2);
  static const Color red600 = Color(0xFFDC2626);
  static const Color red50 = Color(0xFFFEF2F2);
  static const Color red200 = Color(0xFFFECACA);
  static const Color red500 = Color(0xFFEF4444);
  static const Color red700 = Color(0xFFB91C1C);
  static const Color green50 = Color(0xFFF0FDF4);
  static const Color green500 = Color(0xFF22C55E);
  static const Color gray100 = Color(0xFFF3F4F6);
  static const Color gray400 = Color(0xFF9CA3AF);
  static const Color gray500 = Color(0xFF6B7280);
  static const Color gray600 = Color(0xFF4B5563);
  static const Color gray900 = Color(0xFF111827);
  static const Color gray200 = Color(0xFFE5E7EB);
  static const Color gray700 = Color(0xFF374151);
}

// ─────────────────────────────────────────────────────────────────────────────
// Onglet public
// ─────────────────────────────────────────────────────────────────────────────
class FinanceDashboardTab extends ConsumerStatefulWidget {
  const FinanceDashboardTab({super.key});

  @override
  ConsumerState<FinanceDashboardTab> createState() => _FinanceDashboardTabState();
}

class _FinanceDashboardTabState extends ConsumerState<FinanceDashboardTab> {
  final _DashboardRepository _repo = _DashboardRepository(null);

  bool _loading = true;
  String? _error;

  _Kpis? _kpis;
  List<_Monthly> _monthly = const <_Monthly>[];
  List<_OrionAlert> _orion = const <_OrionAlert>[];
  List<_Arrear> _arrears = const <_Arrear>[];

  @override
  void initState() {
    super.initState();
    _repo.attach(ref.read(apiClientProvider).dio);
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // Année enrichie de la session, sinon GET /academic-years/current (secours).
      final String? enriched = ref.read(authControllerProvider).tenant?.academicYearId;
      String year = (enriched != null && enriched.isNotEmpty) ? enriched : '';
      if (year.isEmpty) year = await _repo.activeYearId() ?? '';
      if (!mounted) return;
      if (year.isEmpty) {
        setState(() {
          _loading = false;
          _error = 'Aucune année académique active — veuillez sélectionner une année scolaire.';
        });
        return;
      }

      // Comme le web : chaque appel échoue silencieusement (catch → valeur vide).
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo.kpi(year),
        _repo.monthlyEncaissements(year),
        _repo.orionAlerts(year),
        _repo.arrears(year),
      ]);
      if (!mounted) return;
      final _Kpis? kpi = res[0] as _Kpis?;
      final List<_Monthly> monthly = res[1] as List<_Monthly>;
      final List<_OrionAlert> orion = res[2] as List<_OrionAlert>;
      final List<_Arrear> arrears = res[3] as List<_Arrear>;
      setState(() {
        _kpis = kpi;
        _monthly = monthly;
        _orion = orion;
        _arrears = arrears;
        _loading = false;
        if (kpi == null && monthly.isEmpty && orion.isEmpty && arrears.isEmpty) {
          _error = 'Impossible de charger les données financières — vérifiez la connexion puis réessayez.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _DashboardRepository.messageOf(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final _Kpis k = _kpis ?? const _Kpis();
    final num soldeNet = k.soldeNet ?? (k.totalEncaissement - k.totalDepenses);
    final num prevGlobal = k.previsonnementGlobal ?? k.totalDue;
    final double maxMonthly = _monthly.isEmpty
        ? 1.0
        : _monthly
            .map((_Monthly m) => m.total)
            .reduce((num a, num b) => a > b ? a : b)
            .clamp(1.0, double.infinity)
            .toDouble();

    if (_error != null && !_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[
          ErrorPanel(message: _error!, onRetry: _load),
        ],
      );
    }

    return RefreshIndicator(
      color: HelmPalette.navySite,
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          const Text(
            'Vue d\u2019ensemble',
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: HelmPalette.navy900,
            ),
          ),
          const SizedBox(height: 10),

          // ── Section KPI — cartes aérées (même ordre / mêmes couleurs web) ──
          _KpiGrid(cards: <_KpiCard>[
            _KpiCard(
              label: 'Prévisionnel global',
              value: _loading ? '—' : _fmtMoney(prevGlobal),
              hint: 'avant personnalisations',
              color: _Tw.indigo600,
              bg: _Tw.indigo50,
              icon: Icons.payments_outlined,
            ),
            _KpiCard(
              label: 'Réductions',
              value: _loading ? '—' : _fmtMoney(k.totalReductions),
              hint: 'personnalisations',
              color: _Tw.purple600,
              bg: _Tw.purple50,
              icon: Icons.percent,
            ),
            _KpiCard(
              label: 'Prévisionnel net',
              value: _loading ? '—' : _fmtMoney(k.totalDue),
              hint: 'après personnalisations',
              color: _Tw.blue600,
              bg: _Tw.blue50,
              icon: Icons.payments_outlined,
            ),
            _KpiCard(
              label: 'Total encaissé',
              value: _loading ? '—' : _fmtMoney(k.totalEncaissement),
              color: _Tw.emerald600,
              bg: _Tw.emerald50,
              icon: Icons.trending_up,
            ),
            _KpiCard(
              label: 'Taux recouvrement',
              value: _loading ? '—' : '${k.tauxRecouvrement}%',
              color: _Tw.amber600,
              bg: _Tw.amber50,
              icon: Icons.insert_chart_outlined,
            ),
            _KpiCard(
              label: 'Dépenses',
              value: _loading ? '—' : _fmtMoney(k.totalDepenses),
              color: _Tw.rose600,
              bg: _Tw.rose50,
              icon: Icons.trending_down,
            ),
            _KpiCard(
              label: 'Solde net',
              value: _loading ? '—' : _fmtMoney(soldeNet),
              color: soldeNet >= 0 ? _Tw.emerald600 : _Tw.red600,
              bg: _Tw.gray100,
              icon: Icons.account_balance_wallet_outlined,
              iconColor: _Tw.gray600,
            ),
          ]),
          const SizedBox(height: 16),

          // ── Évolution des recettes (tableau simple + barres proportionnelles) ──
          FadeSlideIn(
            delay: const Duration(milliseconds: 60),
            child: _MonthlyCard(monthly: _monthly, loading: _loading, maxMonthly: maxMonthly),
          ),
          const SizedBox(height: 16),

          // ── Alertes de recouvrement (top 5 impayés) ──
          FadeSlideIn(
            delay: const Duration(milliseconds: 120),
            child: _ArrearsCard(arrears: _arrears, loading: _loading),
          ),
          const SizedBox(height: 16),

          // ── ORION — Alertes financières ──
          FadeSlideIn(
            delay: const Duration(milliseconds: 180),
            child: _OrionCard(alerts: _orion, loading: _loading),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Grille KPI (2 colonnes — équivalent `grid-cols-2` web)
// ─────────────────────────────────────────────────────────────────────────────
class _KpiCard {
  const _KpiCard({
    required this.label,
    required this.value,
    required this.color,
    required this.bg,
    required this.icon,
    this.hint,
    this.iconColor,
  });

  final String label;
  final String value;
  final String? hint;
  final Color color;
  final Color bg;
  final IconData icon;
  final Color? iconColor;
}

class _KpiGrid extends StatelessWidget {
  const _KpiGrid({required this.cards});

  final List<_KpiCard> cards;

  @override
  Widget build(BuildContext context) {
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: 1.45,
      children: cards.map((_KpiCard c) {
        return Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
            boxShadow: HelmPalette.cardShadow,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      c.label,
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: _Tw.gray500,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: c.bg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(c.icon, size: 16, color: c.iconColor ?? c.color),
                  ),
                ],
              ),
              const Spacer(),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  c.value,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: c.color,
                    letterSpacing: -0.4,
                  ),
                ),
              ),
              if (c.hint != null)
                Text(
                  c.hint!,
                  style: const TextStyle(fontSize: 9, color: _Tw.gray400),
                ),
            ],
          ),
        );
      }).toList(),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Évolution des recettes — tableau mensuel avec barres proportionnelles
// ─────────────────────────────────────────────────────────────────────────────
class _MonthlyCard extends StatelessWidget {
  const _MonthlyCard({
    required this.monthly,
    required this.loading,
    required this.maxMonthly,
  });

  final List<_Monthly> monthly;
  final bool loading;
  final double maxMonthly;

  @override
  Widget build(BuildContext context) {
    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text(
            'Évolution des recettes',
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: HelmPalette.navy900,
            ),
          ),
          const SizedBox(height: 2),
          const Text(
            'Performance financière mensuelle',
            style: TextStyle(fontSize: 11.5, color: _Tw.gray500),
          ),
          const SizedBox(height: 14),
          if (loading)
            const ShimmerBox(width: double.infinity, height: 180, radius: 12)
          else if (monthly.isEmpty)
            Container(
              height: 160,
              decoration: BoxDecoration(
                border: Border.all(
                  color: _Tw.gray200,
                  style: BorderStyle.solid,
                ),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: const <Widget>[
                  Icon(Icons.insert_chart_outlined, size: 32, color: _Tw.gray400),
                  SizedBox(height: 8),
                  Text(
                    'Aucune donnée mensuelle disponible',
                    style: TextStyle(fontSize: 13, color: _Tw.gray400),
                  ),
                ],
              ),
            )
          else
            Column(
              children: <Widget>[
                const Row(
                  children: <Widget>[
                    Expanded(
                      flex: 3,
                      child: Text(
                        'Mois',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: _Tw.gray500,
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 4,
                      child: Text(
                        'Encaissements',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: _Tw.gray500,
                        ),
                      ),
                    ),
                    SizedBox(width: 12),
                    Expanded(
                      flex: 4,
                      child: Text(
                        'Proportion',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: _Tw.gray500,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                ...monthly.map((_Monthly m) {
                  final int percentage = ((m.total / maxMonthly) * 100).round();
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          flex: 3,
                          child: Text(
                            m.month,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: _Tw.gray900,
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 4,
                          child: Text(
                            _fmtMoney(m.total),
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: _Tw.gray900,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 4,
                          child: Row(
                            children: <Widget>[
                              Expanded(
                                child: Container(
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: _Tw.gray100,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: TweenAnimationBuilder<double>(
                                      tween: Tween<double>(begin: 0, end: percentage / 100),
                                      duration: HelmMotion.slow,
                                      curve: HelmMotion.ease,
                                      builder: (BuildContext c, double t, _) =>
                                          FractionallySizedBox(
                                        widthFactor: t < 0 ? 0 : (t > 1 ? 1 : t),
                                        child: Container(
                                          decoration: BoxDecoration(
                                            color: _Tw.blue500,
                                            borderRadius: BorderRadius.circular(999),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 36,
                                child: Text(
                                  '$percentage%',
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    color: _Tw.gray500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Alertes de recouvrement — top 5 impayés (GET /finance/collection/arrears)
// ─────────────────────────────────────────────────────────────────────────────
class _ArrearsCard extends StatelessWidget {
  const _ArrearsCard({required this.arrears, required this.loading});

  final List<_Arrear> arrears;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final List<_Arrear> top = arrears.take(5).toList();
    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: const <Widget>[
              Icon(Icons.error_outline, size: 16, color: _Tw.red500),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Alertes de Recouvrement',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: _Tw.gray900,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (loading)
            Column(
              children: const <Widget>[
                ShimmerBox(width: double.infinity, height: 40, radius: 10),
                SizedBox(height: 10),
                ShimmerBox(width: double.infinity, height: 40, radius: 10),
                SizedBox(height: 10),
                ShimmerBox(width: double.infinity, height: 40, radius: 10),
              ],
            )
          else if (top.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Column(
                children: <Widget>[
                  Container(
                    width: 40,
                    height: 40,
                    decoration: const BoxDecoration(
                      color: _Tw.green50,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.refresh, size: 20, color: _Tw.green500),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Aucun impayé critique détecté.',
                    style: TextStyle(fontSize: 13, color: _Tw.gray500),
                  ),
                ],
              ),
            )
          else
            Column(
              children: top.map((_Arrear a) {
                final String level = a.arrearsLevel.isEmpty ? 'CRITIQUE' : a.arrearsLevel;
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  margin: const EdgeInsets.only(bottom: 6),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: HelmPalette.borderLight),
                  ),
                  child: Row(
                    children: <Widget>[
                      Container(
                        width: 36,
                        height: 36,
                        alignment: Alignment.center,
                        decoration: const BoxDecoration(
                          color: _Tw.gray100,
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          a.initial,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: _Tw.gray600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              a.fullName,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: _Tw.gray900,
                              ),
                            ),
                            Text(
                              a.className,
                              style: const TextStyle(fontSize: 10.5, color: _Tw.gray500),
                            ),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: <Widget>[
                          Text(
                            _fmtMoney(a.balanceDue),
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: _Tw.red600,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: _Tw.red50,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: _Tw.red200),
                            ),
                            child: Text(
                              level.toUpperCase(),
                              style: const TextStyle(
                                fontSize: 8.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.4,
                                color: _Tw.red700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ORION — Alertes financières (GET /orion/alerts)
// ─────────────────────────────────────────────────────────────────────────────
class _OrionCard extends StatelessWidget {
  const _OrionCard({required this.alerts, required this.loading});

  final List<_OrionAlert> alerts;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: _Tw.indigo50,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.insert_chart_outlined, size: 16, color: _Tw.indigo600),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'ORION — Alertes financières',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: _Tw.gray900,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (loading)
            Column(
              children: const <Widget>[
                ShimmerBox(width: double.infinity, height: 64, radius: 10),
                SizedBox(height: 10),
                ShimmerBox(width: double.infinity, height: 64, radius: 10),
              ],
            )
          else if (alerts.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Column(
                children: <Widget>[
                  Container(
                    width: 40,
                    height: 40,
                    decoration: const BoxDecoration(
                      color: _Tw.green50,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.refresh, size: 20, color: _Tw.green500),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Aucune anomalie détectée. Santé financière optimale.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: _Tw.gray500),
                  ),
                ],
              ),
            )
          else
            Column(
              children: alerts.map((_OrionAlert a) {
                final bool critical = a.level == 'CRITICAL';
                final Color bg = critical ? _Tw.red50 : _Tw.amber50;
                final Color border = critical ? _Tw.red200 : _Tw.amber200;
                final Color iconColor = critical ? _Tw.red500 : _Tw.amber500;
                return Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Icon(
                            critical ? Icons.north_east : Icons.schedule,
                            size: 13,
                            color: iconColor,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              a.title.toUpperCase(),
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.5,
                                color: _Tw.gray700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        a.message,
                        style: const TextStyle(
                          fontSize: 11.5,
                          height: 1.35,
                          color: _Tw.gray600,
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Repository privé — mêmes endpoints NestJS que la web-app (sans /api)
// ═══════════════════════════════════════════════════════════════════════════
class _DashboardRepository {
  _DashboardRepository(Dio? dio) : _dio = dio;

  Dio? _dio;

  void attach(Dio dio) => _dio = dio;

  Dio get dio {
    final Dio? d = _dio;
    if (d == null) {
      throw StateError('Dio non attaché au repository finances');
    }
    return d;
  }

  // GET /finance/reports/kpi?academicYearId=…
  Future<_Kpis?> kpi(String yearId) async {
    final Map<String, dynamic>? data = await _get(
      '/finance/reports/kpi',
      query: <String, dynamic>{'academicYearId': yearId},
    );
    return data == null ? null : _Kpis.fromJson(data);
  }

  // GET /finance/reports/monthly-encaissements?academicYearId=…
  Future<List<_Monthly>> monthlyEncaissements(String yearId) async {
    final dynamic data = await _getRaw(
      '/finance/reports/monthly-encaissements',
      query: <String, dynamic>{'academicYearId': yearId},
    );
    return _asList(data)
        .whereType<Map<String, dynamic>>()
        .map(_Monthly.fromJson)
        .toList();
  }

  // GET /orion/alerts?academicYearId=…&acknowledged=true (défaut web getOrionAlerts)
  Future<List<_OrionAlert>> orionAlerts(String yearId) async {
    final dynamic data = await _getRaw(
      '/orion/alerts',
      query: <String, dynamic>{'academicYearId': yearId, 'acknowledged': 'true'},
    );
    return _asList(data)
        .whereType<Map<String, dynamic>>()
        .map(_OrionAlert.fromJson)
        .toList();
  }

  // GET /finance/collection/arrears?academicYearId=…
  Future<List<_Arrear>> arrears(String yearId) async {
    final dynamic data = await _getRaw(
      '/finance/collection/arrears',
      query: <String, dynamic>{'academicYearId': yearId},
    );
    return _asList(data)
        .whereType<Map<String, dynamic>>()
        .map(_Arrear.fromJson)
        .toList();
  }

  // Année académique active de secours — GET /academic-years/current
  Future<String?> activeYearId() async {
    final Map<String, dynamic>? data = await _get('/academic-years/current');
    if (data == null) return null;
    final Map<String, dynamic> node =
        data['year'] is Map<String, dynamic> ? data['year'] as Map<String, dynamic> : data;
    final String? id = (data['id'] ?? node['id'])?.toString();
    return (id == null || id.isEmpty) ? null : id;
  }

  static String messageOf(Object e) {
    if (e is DioException) {
      final dynamic data = e.response?.data;
      if (data is Map<String, dynamic>) {
        final dynamic msg = data['message'] ?? data['error'];
        if (msg != null && '$msg'.isNotEmpty) return '$msg';
      }
      return 'Erreur réseau (${e.response?.statusCode ?? 'connexion'}) — vérifiez la connexion puis réessayez.';
    }
    return 'Une erreur inattendue est survenue.';
  }

  // ── Bas niveau (pattern students_repository) ──
  Future<dynamic> _getRaw(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    try {
      final Response<dynamic> res =
          await dio.get<dynamic>(path, queryParameters: _clean(query));
      return res.data;
    } catch (_) {
      return null; // échec silencieux — comme les catch(() => …) du web
    }
  }

  Future<Map<String, dynamic>?> _get(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    final dynamic data = await _getRaw(path, query: query);
    return data is Map<String, dynamic> ? data : null;
  }

  Map<String, dynamic> _clean(Map<String, dynamic> query) {
    final Map<String, dynamic> out = <String, dynamic>{};
    query.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }

  List<dynamic> _asList(dynamic data) {
    if (data is List) return data;
    if (data is Map) {
      final dynamic d = data['data'];
      if (d is List) return d;
    }
    return const <dynamic>[];
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Modèles privés (parsing JSON tolérant)
// ═══════════════════════════════════════════════════════════════════════════

/// KPIs du rapport (GET /finance/reports/kpi) — clés exactes du web.
class _Kpis {
  final num totalEncaissement;
  final num totalDue;
  final num tauxRecouvrement;
  final num totalDepenses;
  final num? soldeNet;
  final num? previsonnementGlobal;
  final num totalReductions;

  const _Kpis({
    this.totalEncaissement = 0,
    this.totalDue = 0,
    this.tauxRecouvrement = 0,
    this.totalDepenses = 0,
    this.soldeNet,
    this.previsonnementGlobal,
    this.totalReductions = 0,
  });

  factory _Kpis.fromJson(Map<String, dynamic> json) => _Kpis(
        totalEncaissement: _n(json['totalEncaissement']),
        totalDue: _n(json['totalDue']),
        tauxRecouvrement: _n(json['tauxRecouvrement']),
        totalDepenses: _n(json['totalDepenses']),
        soldeNet: json['soldeNet'] == null ? null : _n(json['soldeNet']),
        previsonnementGlobal:
            json['previsonnementGlobal'] == null ? null : _n(json['previsonnementGlobal']),
        totalReductions: _n(json['totalReductions']),
      );
}

/// Encaissement mensuel (GET /finance/reports/monthly-encaissements).
class _Monthly {
  final String month;
  final num total;

  const _Monthly({required this.month, required this.total});

  factory _Monthly.fromJson(Map<String, dynamic> json) => _Monthly(
        month: _s(json['month']),
        total: _n(json['total']),
      );
}

/// Alerte ORION (GET /orion/alerts) — level INFO/ATTENTION/CRITICAL.
class _OrionAlert {
  final String title;
  final String message;
  final String level;

  const _OrionAlert({required this.title, required this.message, required this.level});

  factory _OrionAlert.fromJson(Map<String, dynamic> json) => _OrionAlert(
        title: _s(json['title']),
        message: _s(json['message']),
        level: _s(json['level']),
      );
}

/// Impayé élève (GET /finance/collection/arrears).
class _Arrear {
  final String id;
  final String firstName;
  final String lastName;
  final String className;
  final num balanceDue;
  final String arrearsLevel;

  const _Arrear({
    required this.id,
    required this.firstName,
    required this.lastName,
    required this.className,
    required this.balanceDue,
    required this.arrearsLevel,
  });

  String get fullName => '$firstName $lastName'.trim();
  String get initial {
    final String l = lastName.trim();
    return l.isEmpty ? '?' : l[0].toUpperCase();
  }

  factory _Arrear.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> student =
        json['student'] is Map<String, dynamic> ? json['student'] as Map<String, dynamic> : const <String, dynamic>{};
    // Classe via la 1ère inscription : student.studentEnrollments[0].class.name
    String className = '';
    final dynamic enrollments = student['studentEnrollments'];
    if (enrollments is List && enrollments.isNotEmpty) {
      final dynamic first = enrollments.first;
      if (first is Map<String, dynamic>) {
        final dynamic cls = first['class'];
        if (cls is Map<String, dynamic>) className = _s(cls['name']);
      }
    }
    return _Arrear(
      id: _s(json['id']),
      firstName: _s(student['firstName']),
      lastName: _s(student['lastName']),
      className: className.isEmpty ? 'Classe N/A' : className,
      balanceDue: _n(json['balanceDue']),
      arrearsLevel: _s(json['arrearsLevel']),
    );
  }
}

// ── Helpers de parsing tolérant ──
String _s(dynamic v) => v is String ? v : (v == null ? '' : '$v');

num _n(dynamic v, [num def = 0]) {
  if (v is num) return v;
  if (v is String) {
    final num? parsed = num.tryParse(v.replaceAll(' ', '').replaceAll(',', '.'));
    if (parsed != null) return parsed;
  }
  return def;
}
