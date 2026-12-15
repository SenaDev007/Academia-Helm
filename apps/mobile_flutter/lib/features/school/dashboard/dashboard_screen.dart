import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/helm_motion.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'dashboard_controller.dart';
import 'dashboard_models.dart';
import '../../../core/i18n/helm_l10n.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Tableau de pilotage école — réplique fidèle de `PilotageDashboardV2.tsx`.
//
// Ordre des sections (identique au web) :
//   1. En-tête + Actualiser                7. Personnalisations de scolarité
//   2. KPI Cards (4)                       8. Analytics des notes + ORION
//   3. Mini KPIs (recette jour, impayés…)  9. Alertes actives (si N > 0)
//   4. Vue d'ensemble effectifs + table   10. Personnel de l'établissement
//   5. Distribution des âges              11. Accès rapide aux modules
//   6. Effectifs par classe + sexes       12. Synchronisation en cours…
//
// Adaptations mobile uniquement : grilles 2 colonnes (comme le point de
// rupture md du web), tableaux par niveau en cartes (version `md:hidden`
// du web), pull-to-refresh natif.
// ═══════════════════════════════════════════════════════════════════════════

final NumberFormat _nf = NumberFormat.decimalPattern('fr');

String _formatNumber(num v) => _nf.format(v);
String _formatCurrency(num v) => '${_nf.format(v)} F CFA';

/// Clamp 0..1 avec borne minimale — `num.clamp` renvoie `num`, les widgets
/// Flutter attendent un `double` strict.
double _clamp01(double v, [double min = 0.0]) =>
    v < min ? min : (v > 1 ? 1 : v);

/// Ratio en pourcentage borné pour les `flex` des barres garçons/filles.
int _flexPct(int part, int total) {
  if (total <= 0) return 1;
  final double pct = part * 100 / total;
  return (pct < 1 ? 1 : (pct > 100 ? 100 : pct.round()));
}

/// Sous-entité « niveau » canonique — tri Maternelle → Primaire → Secondaire.
const List<String> _kLevelOrder = <String>[
  'MATERNELLE', 'PRIMAIRE', 'SECONDAIRE', 'COLLEGE', 'LYCEE',
];

class SchoolPilotageDashboard extends ConsumerWidget {
  const SchoolPilotageDashboard({super.key});

  /// i18n — fonction L(fr, en) selon la locale du profil serveur (useL web).
  static HelmL lOf(WidgetRef ref) =>
      helmL(ref.watch(helmIsEnglishProvider));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final DashboardState st = ref.watch(pilotageDashboardProvider);
    // ⭐ i18n — la fonction L(fr, en) du profil (mono-piste EN → interface EN).
    final HelmL l = SchoolPilotageDashboard.lOf(ref);
    final bool en = ref.watch(helmIsEnglishProvider);

    // Valeurs dérivées — mêmes formules que le web (lignes 1894-1915).
    final FinanceKpis kpi = st.financeKpis ?? const FinanceKpis(
      totalDue: 0, totalPaid: 0, totalEncaissement: 0,
      totalDepenses: 0, soldeNet: 0, tauxRecouvrement: 0,
    );
    final ConsolidatedReport cons = st.consolidated ?? const ConsolidatedReport(
      enrollmentTotal: 0, attendanceRate: 0, revenueTotal: 0,
      weightedAverage: 0, alertsCount: 0, alerts: [],
    );

    final num totalRevenue = cons.revenueTotal > 0
        ? cons.revenueTotal
        : (kpi.totalEncaissement > 0
            ? kpi.totalEncaissement
            : (kpi.totalPaid > 0 ? kpi.totalPaid : 0));
    // ⭐ 2026-12-12 — PARITÉ WEB (PilotageDashboardV2 lignes 1907-1919) :
    //    unpaidAmount = financeKpis.unpaidAmount || totalUnpaid ||
    //    consolidated.revenue.unpaid || (totalDue - totalPaid) || 0.
    final num unpaid = kpi.unpaidAmount > 0
        ? kpi.unpaidAmount
        : (cons.revenueUnpaid > 0
            ? cons.revenueUnpaid
            : ((kpi.totalDue - kpi.totalPaid) > 0
                ? kpi.totalDue - kpi.totalPaid
                : 0));
    // ⭐ 2026-12-12 — CARTE EFFECTIFS (retour promoteur : « la carte effectif
    //    n'affiche pas de données ») : PARITÉ WEB ligne 1920 —
    //    totalStudents = consolidated.enrollment.total || studentsStats.total
    //    || 0. Le mobile s'arrêtait au seul rapport consolidé : si
    //    /general/consolidated-report ne renvoie pas enrollment.total, la
    //    carte restait vide alors que les statistiques élèves ont le total.
    final num enrollmentTotal = cons.enrollmentTotal > 0
        ? cons.enrollmentTotal
        : (st.studentsStats?.total ?? 0);
    final int alertsCount = cons.alertsCount;

    return RefreshIndicator(
      color: HelmPalette.navySite,
      onRefresh: () => ref.read(pilotageDashboardProvider.notifier).refresh(),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 30),
        children: <Widget>[
          // ── 1. En-tête ──
          _Header(
            title: l('Tableau de pilotage', 'Pilotage Dashboard'),
            scopeLabel: l('• Tous les niveaux', '• All levels'),
            yearName: st.academicYearName,
            refreshing: st.refreshing,
            onRefresh: () =>
                ref.read(pilotageDashboardProvider.notifier).refresh(),
          ),
          const SizedBox(height: 18),

          if (st.noAcademicYear) ...<Widget>[
            const _NoYearPanel(),
          ] else ...<Widget>[
            // ── 2. KPI Cards principales ──
            _KpiCards(
              enrollment: enrollmentTotal,
              attendance: cons.attendanceRate,
              revenue: totalRevenue,
              alerts: alertsCount,
              loading: st.initialLoading &&
                  st.consolidated == null &&
                  st.studentsStats == null,
            ),
            const SizedBox(height: 14),

            // ── 3. Mini KPIs ──
            _MiniKpi(
              label: 'Recette du jour',
              value: _formatCurrency(st.todayRevenue?.total ?? 0),
              icon: Icons.payments_outlined,
              color: _Tw.green600,
              bg: _Tw.green50,
              subtitle: 'Paiements encaissés aujourd\u2019hui',
              loading: st.initialLoading && st.todayRevenue == null,
            ),
            const SizedBox(height: 10),
            _MiniKpi(
              label: 'Impayés / Arriérés',
              value: _formatCurrency(unpaid),
              icon: Icons.error_outline,
              color: _Tw.red600,
              bg: _Tw.red50,
              subtitle: 'Scolarités à recouvrer',
              loading: st.initialLoading && st.financeKpis == null,
            ),
            const SizedBox(height: 10),
            _MiniKpi(
              label: 'Recettes encaissées',
              value: _formatCurrency(totalRevenue),
              icon: Icons.account_balance_outlined,
              color: _Tw.amber600,
              bg: _Tw.amber50,
              subtitle: 'Total des paiements reçus (année en cours)',
              loading: st.initialLoading && st.consolidated == null && st.financeKpis == null,
            ),
            const SizedBox(height: 16),

            // ── 4. Vue d'ensemble effectifs ──
            _OverviewSection(
              overview: st.overview,
              loading: st.initialLoading,
              en: en,
            ),
            const SizedBox(height: 16),

            // ── 5. Distribution des âges ──
            _AgeDistributionSection(
              data: st.ageDistribution,
              loading: st.initialLoading,
              en: en,
            ),
            const SizedBox(height: 16),

            // ── 6. Effectifs par classe + Répartition par sexe ──
            _ClassBarsCard(stats: st.studentsStats, loading: st.initialLoading),
            const SizedBox(height: 16),
            _GenderSplitCard(stats: st.studentsStats, loading: st.initialLoading),
            const SizedBox(height: 16),

            // ── 7. Personnalisations de frais (si > 0) ──
            _TuitionSection(data: st.tuition, loading: st.initialLoading, en: en),

            // ── 8. Analytics des notes + ORION ──
            _GradeAnalyticsSection(
              data: st.gradeAnalytics,
              loading: st.initialLoading,
              en: en,
            ),
            const SizedBox(height: 16),
            _OrionCard(alerts: st.orionAlerts, loading: st.initialLoading),
            const SizedBox(height: 16),

            // ── 9. Alertes actives consolidées ──
            if (alertsCount > 0 && cons.alerts.isNotEmpty)
              _ActiveAlertsCard(count: alertsCount, items: cons.alerts),

            // ── 10. Personnel de l'établissement ──
            _HrSection(data: st.hrOverview, loading: st.initialLoading, en: en),
            const SizedBox(height: 16),

            // ── 11. Accès rapide aux modules ──
            const _QuickAccess(),
            const SizedBox(height: 10),

            // ── 12. Synchronisation discrète ──
            if (st.refreshing)
              const Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 1.8),
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Synchronisation des données en cours…',
                        style: TextStyle(
                          fontSize: 11,
                          color: HelmPalette.graphite500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tokens Tailwind utilisés par le dashboard (copie des classes du web)
// ─────────────────────────────────────────────────────────────────────────────
class _Tw {
  static const Color blue600 = HelmPalette.navy600;
  static const Color blue700 = HelmPalette.navy700;
  static const Color blue50 = Color(0xFFEFF6FF);
  static const Color blue100 = Color(0xFFDBEAFE);
  static const Color blue200 = Color(0xFFBFDBFE);
  static const Color blue900Header = HelmPalette.navy900;
  static const Color blue800Header = HelmPalette.navy800;
  static const Color green600 = Color(0xFF16A34A);
  static const Color green50 = Color(0xFFF0FDF4);
  static const Color emerald700 = Color(0xFF047857);
  static const Color emerald600 = Color(0xFF059669);
  static const Color emerald50 = Color(0xFFECFDF5);
  static const Color emerald100 = Color(0xFFD1FAE5);
  static const Color emerald400 = Color(0xFF34D399);
  static const Color amber600 = Color(0xFFD97706);
  static const Color amber700 = Color(0xFFB45309);
  static const Color amber500 = Color(0xFFF59E0B);
  static const Color amber50 = Color(0xFFFFFBEB);
  static const Color amber100 = Color(0xFFFEF3C7);
  static const Color amber900Text = Color(0xFF78350F);
  static const Color red600 = Color(0xFFDC2626);
  static const Color red700 = Color(0xFFB91C1C);
  static const Color red50 = Color(0xFFFEF2F2);
  static const Color red100 = Color(0xFFFEE2E2);
  static const Color orange700 = Color(0xFFC2410C);
  static const Color pink700 = Color(0xFFBE185D);
  static const Color pink50 = Color(0xFFFDF2F8);
  static const Color rose900Header = Color(0xFF881337);
  static const Color rose800Header = Color(0xFF9F1239);
  static const Color rose700 = Color(0xFFBE123C);
  static const Color rose600 = Color(0xFFE11D48);
  static const Color rose50 = Color(0xFFFFF1F2);
  static const Color rose100 = Color(0xFFFFE4E6);
  static const Color rose200 = Color(0xFFFECDD3);
  static const Color indigo900Header = Color(0xFF312E81);
  static const Color indigo700Header = Color(0xFF4338CA);
  static const Color purple900Header = Color(0xFF581C87);
  static const Color purple700Header = Color(0xFF7E22CE);
  static const Color purple700 = Color(0xFF7E22CE);
  static const Color purple50 = Color(0xFFFAF5FF);
  static const Color slate900 = Color(0xFF0F172A);
  static const Color slate800 = Color(0xFF1E293B);
  static const Color slate700 = Color(0xFF334155);
  static const Color slate600 = Color(0xFF475569);
  static const Color slate500 = Color(0xFF64748B);
  static const Color slate400 = Color(0xFF94A3B8);
  static const Color slate300 = Color(0xFFCBD5E1);
  static const Color slate200 = Color(0xFFE2E8F0);
  static const Color slate100 = Color(0xFFF1F5F9);
  static const Color slate50 = Color(0xFFF8FAFC);
  static const Color cyan600 = Color(0xFF0891B2);
  static const Color cyan50 = Color(0xFFECFEFF);
  static const Color violet600 = Color(0xFF9333EA);
  static const Color violet50 = Color(0xFFF5F3FF);

  static const List<Color> ageBars = <Color>[
    Color(0xFF3B82F6), Color(0xFF10B981), Color(0xFFF59E0B),
    Color(0xFF8B5CF6), Color(0xFFEF4444),
  ];
}

// ─────────────────────────────────────────────────────────────────────────────
// 1. En-tête
// ─────────────────────────────────────────────────────────────────────────────
class _Header extends StatelessWidget {
  const _Header({
    required this.title,
    required this.scopeLabel,
    required this.yearName,
    required this.refreshing,
    required this.onRefresh,
  });

  final String title;
  final String scopeLabel;
  final String? yearName;
  final bool refreshing;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final String yearLabel = yearName?.isNotEmpty == true
        ? yearName!
        : scopeLabel.startsWith('• All') ? 'Current year' : 'Année en cours';
    final String subtitle = '$yearLabel $scopeLabel';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: HelmPalette.graphite500,
                ),
              ),
            ],
          ),
        ),
        _RefreshChip(onTap: onRefresh, loading: refreshing),
      ],
    );
  }
}

class _RefreshChip extends StatelessWidget {
  const _RefreshChip({required this.onTap, required this.loading});

  final VoidCallback onTap;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: _Tw.blue50,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: loading ? null : onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: _Tw.blue200),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              loading
                  ? const SizedBox(
                      width: 13,
                      height: 13,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(_Tw.blue700),
                      ),
                    )
                  : const Icon(Icons.monitor_heart_outlined,
                      size: 14, color: _Tw.blue700),
              const SizedBox(width: 6),
              const Text(
                'Actualiser',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: _Tw.blue700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// État « année scolaire non sélectionnée » (panneau ambre du web)
// ─────────────────────────────────────────────────────────────────────────────
class _NoYearPanel extends StatelessWidget {
  const _NoYearPanel();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: _Tw.amber50,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _Tw.amber100),
      ),
      child: Column(
        children: <Widget>[
          const Icon(Icons.access_time, size: 40, color: _Tw.amber500),
          const SizedBox(height: 14),
          const Text(
            'Année scolaire non sélectionnée',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: _Tw.amber900Text,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Sélectionnez une année scolaire pour visualiser les données de pilotage.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: _Tw.amber700, height: 1.45),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Carte de section générique — en-tête dégradé + contenu (même gabarit web)
// ─────────────────────────────────────────────────────────────────────────────
class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.gradient,
    required this.headerTextColor,
    required this.child,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final List<Color> gradient;
  final Color headerTextColor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return HelmCard(
      padding: EdgeInsets.zero,
      radius: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: gradient,
              ),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(icon, size: 15, color: headerTextColor),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        title,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: headerTextColor,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Padding(
                  padding: const EdgeInsets.only(left: 23),
                  child: Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: headerTextColor.withValues(alpha: 0.82),
                    ),
                  ),
                ),
              ],
            ),
          ),
          child,
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 2. KPI Cards — Effectifs / Assiduité / Recettes / Alertes actives
// ─────────────────────────────────────────────────────────────────────────────
class _KpiCards extends StatelessWidget {
  const _KpiCards({
    required this.enrollment,
    required this.attendance,
    required this.revenue,
    required this.alerts,
    required this.loading,
  });

  final num enrollment;
  final num attendance;
  final num revenue;
  final num alerts;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final List<_KpiSpec> kpis = <_KpiSpec>[
      _KpiSpec(
        label: 'Effectifs',
        value: loading ? 0 : enrollment,
        icon: Icons.groups_outlined,
        color: _Tw.blue600,
        bg: _Tw.blue50,
        border: _Tw.blue100,
        format: _KpiFormat.number,
        separator: HelmPalette.navy700,
      ),
      _KpiSpec(
        label: 'Assiduité',
        value: loading ? 0 : attendance,
        icon: Icons.trending_up,
        color: _Tw.green600,
        bg: _Tw.green50,
        border: _Tw.emerald100,
        format: _KpiFormat.percent,
        separator: _Tw.green600,
      ),
      _KpiSpec(
        label: 'Recettes',
        value: loading ? 0 : revenue,
        icon: Icons.payments,
        color: _Tw.amber600,
        bg: _Tw.amber50,
        border: _Tw.amber100,
        format: _KpiFormat.currency,
        separator: HelmPalette.gold500,
      ),
      _KpiSpec(
        label: 'Alertes actives',
        value: loading ? 0 : alerts,
        icon: Icons.warning_amber_outlined,
        color: _Tw.red600,
        bg: _Tw.red50,
        border: _Tw.red100,
        format: _KpiFormat.number,
        separator: _Tw.red600,
      ),
    ];

    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
      childAspectRatio: 1.32,
      children: kpis.map(_KpiCard.new).toList(),
    );
  }
}

enum _KpiFormat { number, percent, currency }

class _KpiSpec {
  const _KpiSpec({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
    required this.bg,
    required this.border,
    required this.format,
    required this.separator,
  });

  final String label;
  final num value;
  final IconData icon;
  final Color color;
  final Color bg;
  final Color border;
  final _KpiFormat format;
  final Color separator;
}

class _KpiCard extends StatelessWidget {
  const _KpiCard(this.spec);

  final _KpiSpec spec;

  String get _formatted {
    switch (spec.format) {
      case _KpiFormat.number:
        return _formatNumber(spec.value);
      case _KpiFormat.percent:
        return '${_formatNumber(spec.value)} %';
      case _KpiFormat.currency:
        return '${_formatNumber(spec.value)} F CFA';
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool hasData = spec.value > 0;
    return FadeSlideIn(
      child: HelmCard(
        padding: const EdgeInsets.all(14),
        borderColor: hasData ? spec.border : HelmPalette.borderLight,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: spec.bg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(spec.icon, size: 17, color: spec.color),
                ),
                if (hasData && spec.format != _KpiFormat.currency)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                    decoration: BoxDecoration(
                      color: _Tw.green50,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(Icons.circle, size: 6, color: _Tw.green600),
                        SizedBox(width: 4),
                        Text(
                          'Actif',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            color: _Tw.green600,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            const Spacer(),
            Text(
              spec.label,
              style: const TextStyle(
                fontSize: 11.5,
                color: HelmPalette.graphite500,
              ),
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                _formatted,
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: hasData ? _Tw.slate900 : _Tw.slate300,
                  letterSpacing: -0.4,
                ),
              ),
            ),
            const SizedBox(height: 8),
            AnimatedContainer(
              duration: HelmMotion.normal,
              width: hasData ? 30 : 14,
              height: 3.5,
              decoration: BoxDecoration(
                color: spec.separator.withValues(alpha: hasData ? 1 : 0.3),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 3. Mini KPI
// ─────────────────────────────────────────────────────────────────────────────
class _MiniKpi extends StatelessWidget {
  const _MiniKpi({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
    required this.bg,
    required this.subtitle,
    required this.loading,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color color;
  final Color bg;
  final String subtitle;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return HelmCard(
      padding: const EdgeInsets.all(13),
      child: loading
          ? Row(
              children: <Widget>[
                ShimmerBox(width: 38, height: 38, radius: 11),
                const SizedBox(width: 12),
                Expanded(child: ShimmerBox(height: 15)),
              ],
            )
          : Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(icon, size: 19, color: color),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        label,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: _Tw.slate800,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 10,
                          color: HelmPalette.graphite500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      value,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: color,
                        letterSpacing: -0.3,
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 4. Vue d'ensemble des effectifs + détail par niveau (version cartes mobile)
// ─────────────────────────────────────────────────────────────────────────────
class _OverviewSection extends StatelessWidget {
  const _OverviewSection({
    required this.overview,
    required this.loading,
    this.en = false,
  });

  final bool en;

  final OverviewData? overview;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    if (loading && overview == null) {
      return Column(
        children: List<Widget>.generate(
          3,
          (int i) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: ShimmerBox(width: double.infinity, height: 92, radius: 16),
          ),
        ),
      );
    }
    final OverviewData? data = overview;
    if (data == null ||
        (data.totalStudents == 0 && data.byLevel.isEmpty)) {
      return const SizedBox.shrink();
    }

    final int total = data.totalStudents;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // Bandeau des 3 chiffres clés
        _OverviewStatCard(
          label: 'Effectif total',
          value: _formatNumber(total),
          note: 'Y compris les abandons de l\u2019année',
          badge: 'Tous statuts',
          icon: Icons.groups_outlined,
          colors: const <Color>[_Tw.blue50, _Tw.blue100],
          border: _Tw.blue200,
          iconColor: _Tw.blue700,
          valueColor: _Tw.blue900Header,
          badgeColor: _Tw.blue600,
        ),
        const SizedBox(height: 10),
        _OverviewStatCard(
          label: 'Élèves actifs',
          value: _formatNumber(data.activeStudents),
          note: total > 0
              ? '${((data.activeStudents / total) * 100).round()}% de l\u2019effectif'
              : '—',
          badge: 'Actuellement scolarisés',
          icon: Icons.how_to_reg_outlined,
          colors: const <Color>[_Tw.emerald50, _Tw.emerald100],
          border: _Tw.emerald100,
          iconColor: _Tw.emerald700,
          valueColor: const Color(0xFF064E3B),
          badgeColor: _Tw.emerald600,
        ),
        const SizedBox(height: 10),
        _OverviewStatCard(
          label: 'Abandons',
          value: _formatNumber(data.totalAbandons),
          note: total > 0
              ? '${((data.totalAbandons / total) * 100).round()}% de l\u2019effectif total'
              : '—',
          badge: 'Année en cours',
          icon: Icons.person_off_outlined,
          colors: const <Color>[_Tw.red50, _Tw.red100],
          border: _Tw.red100,
          iconColor: _Tw.red700,
          valueColor: const Color(0xFF7F1D1D),
          badgeColor: _Tw.red600,
        ),
        const SizedBox(height: 14),

        // Tableau détaillé (version cartes — équivalent mobile du web)
        if (data.byLevel.isNotEmpty)
          _SectionCard(
            title: helmL(en)('Effectifs détaillés par niveau scolaire', 'Enrollment by school level'),
            subtitle: helmL(en)('Répartition par sexe, abandons et situation des scolarités', 'Gender split, dropouts and enrollment status'),
            icon: Icons.school_outlined,
            gradient: const <Color>[_Tw.blue900Header, _Tw.blue800Header],
            headerTextColor: Colors.white,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: <Widget>[
                  for (int i = 0; i < data.byLevel.length; i++) ...<Widget>[
                    if (i > 0) const SizedBox(height: 10),
                    _LevelOverviewTile(level: data.byLevel[i]),
                  ],
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: _Tw.slate50,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: _Tw.slate200),
                    ),
                    child: Row(
                      children: <Widget>[
                        const Text(
                          'TOTAL',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: _Tw.slate900,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${_formatNumber(total)} élèves • '
                          '${_formatNumber(data.activeStudents)} actifs • '
                          '${_formatNumber(data.totalAbandons)} abandons',
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: _Tw.slate600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Note : les « scolarités payées par abandons » correspondent au '
                      'montant total déjà réglé par les élèves qui ont ensuite abandonné. '
                      'Les « scolarités dues » représentent ce que ces élèves auraient '
                      'encore dû payer.',
                      style: TextStyle(
                        fontSize: 9.5,
                        color: _Tw.slate500,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _OverviewStatCard extends StatelessWidget {
  const _OverviewStatCard({
    required this.label,
    required this.value,
    required this.note,
    required this.badge,
    required this.icon,
    required this.colors,
    required this.border,
    required this.iconColor,
    required this.valueColor,
    required this.badgeColor,
  });

  final String label;
  final String value;
  final String note;
  final String badge;
  final IconData icon;
  final List<Color> colors;
  final Color border;
  final Color iconColor;
  final Color valueColor;
  final Color badgeColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.75),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: iconColor),
              ),
              Flexible(
                child: Text(
                  badge.toUpperCase(),
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                    color: badgeColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: const TextStyle(
              fontSize: 11.5,
              color: _Tw.slate600,
            ),
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.w800,
                color: valueColor,
                letterSpacing: -0.5,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            note,
            style: TextStyle(
              fontSize: 9.5,
              color: badgeColor.withValues(alpha: 0.85),
            ),
          ),
        ],
      ),
    );
  }
}

class _LevelOverviewTile extends StatelessWidget {
  const _LevelOverviewTile({required this.level});

  final LevelOverview level;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _Tw.slate50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _Tw.slate200),
      ),
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  level.level,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: _Tw.slate900,
                  ),
                ),
              ),
              Text(
                '${_formatNumber(level.total)} élèves • ${_formatNumber(level.active)} actifs',
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: _Tw.slate500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: _MiniStat(
                  value: _formatNumber(level.boys),
                  label: 'Garçons',
                  color: _Tw.blue700,
                  bg: _Tw.blue50,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _MiniStat(
                  value: _formatNumber(level.girls),
                  label: 'Filles',
                  color: _Tw.pink700,
                  bg: _Tw.pink50,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _MiniStat(
                  value: _formatNumber(level.abandons),
                  label: 'Abandons',
                  color: _Tw.red700,
                  bg: _Tw.red50,
                ),
              ),
            ],
          ),
          if (level.abandons > 0) ...<Widget>[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: _Tw.amber50,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                children: <Widget>[
                  if (level.abandonsWithPaidTuition > 0)
                    _AbandonLine(
                      label: 'Scolarités payées par abandons :',
                      value:
                          '${level.abandonsWithPaidTuition} él. • ${_formatCurrency(level.abandonPaidAmount)}',
                      color: _Tw.amber700,
                    ),
                  if (level.abandonsWithUnpaidTuition > 0) ...<Widget>[
                    if (level.abandonsWithPaidTuition > 0)
                      const SizedBox(height: 3),
                    _AbandonLine(
                      label: 'Scolarités dues par abandons :',
                      value:
                          '${level.abandonsWithUnpaidTuition} él. • ${_formatCurrency(level.abandonUnpaidAmount)}',
                      color: _Tw.orange700,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({
    required this.value,
    required this.label,
    required this.color,
    required this.bg,
  });

  final String value;
  final String label;
  final Color color;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 7),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        children: <Widget>[
          Text(
            value,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            label,
            style: TextStyle(
              fontSize: 8.5,
              color: color.withValues(alpha: 0.75),
            ),
          ),
        ],
      ),
    );
  }
}

class _AbandonLine extends StatelessWidget {
  const _AbandonLine({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontSize: 10.5, color: color),
          ),
        ),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 5. Distribution des âges
// ─────────────────────────────────────────────────────────────────────────────
class _AgeDistributionSection extends StatelessWidget {
  const _AgeDistributionSection({
    required this.data,
    required this.loading,
    this.en = false,
  });

  final bool en;

  final AgeDistributionData? data;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    if (loading && data == null) {
      return ShimmerBox(width: double.infinity, height: 220, radius: 16);
    }
    final AgeDistributionData? d = data;
    final bool empty = d == null || d.totalStudents == 0;
    return _SectionCard(
      title: helmL(en)('Distribution des âges', 'Age distribution'),
      subtitle: empty
          ? 'Tranches d\u2019âge par niveau scolaire'
          : '${_formatNumber(d.totalStudents)} élèves • Tranches d\u2019âge par niveau scolaire',
      icon: Icons.groups_outlined,
      gradient: const <Color>[_Tw.indigo900Header, _Tw.indigo700Header],
      headerTextColor: Colors.white,
      child: empty
          ? Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                children: <Widget>[
                  const Icon(Icons.groups_outlined,
                      size: 34, color: _Tw.slate300),
                  const SizedBox(height: 8),
                  const Text(
                    'Aucune donnée disponible',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: _Tw.slate400,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Les données apparaîtront après l\u2019inscription des élèves',
                    style: TextStyle(
                      fontSize: 10.5,
                      color: _Tw.slate300,
                    ),
                  ),
                ],
              ),
            )
          : Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    'Vue globale de l\u2019école',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: _Tw.slate700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 132,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        for (int i = 0; i < d.global.length; i++)
                          Expanded(
                            child: _AgeBar(
                              count: d.global[i].count,
                              maxValue: d.global
                                      .map((AgeRangeCount e) => e.count)
                                      .fold<int>(1, (int a, int b) => a > b ? a : b),
                              color: _Tw.ageBars[i % _Tw.ageBars.length],
                              label: d.global[i].ageRange,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (d.byLevel.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 14),
                    const Divider(height: 1, color: _Tw.slate100),
                    const SizedBox(height: 12),
                    const Text(
                      'Par niveau scolaire',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: _Tw.slate700,
                      ),
                    ),
                    const SizedBox(height: 10),
                    for (int i = 0; i < d.byLevel.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _LevelAgeTile(
                          level: d.byLevel[i],
                          color: _Tw.ageBars[i % _Tw.ageBars.length],
                        ),
                      ),
                  ],
                ],
              ),
            ),
    );
  }
}

class _AgeBar extends StatelessWidget {
  const _AgeBar({
    required this.count,
    required this.maxValue,
    required this.color,
    required this.label,
  });

  final int count;
  final int maxValue;
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    final double fraction = count <= 0 ? 0.02 : _clamp01(count / maxValue, 0.02);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: <Widget>[
          Text(
            '$count',
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              color: _Tw.slate700,
            ),
          ),
          const SizedBox(height: 3),
          Expanded(
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final double h = constraints.maxHeight * fraction;
                return Align(
                  alignment: Alignment.bottomCenter,
                  child: AnimatedContainer(
                    duration: HelmMotion.slow,
                    curve: HelmMotion.ease,
                    width: double.infinity,
                    height: h,
                    decoration: BoxDecoration(
                      borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(6)),
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: <Color>[color, color.withValues(alpha: 0.82)],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 8, color: _Tw.slate500),
          ),
        ],
      ),
    );
  }
}

class _LevelAgeTile extends StatelessWidget {
  const _LevelAgeTile({required this.level, required this.color});

  final LevelAgeDistribution level;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final int max = level.distribution
        .map((AgeRangeCount e) => e.count)
        .fold<int>(1, (int a, int b) => a > b ? a : b);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _Tw.slate200),
      ),
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  level.levelLabel,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: _Tw.slate700,
                  ),
                ),
              ),
              Text(
                '${_formatNumber(level.distribution.fold<int>(0, (int s, AgeRangeCount d) => s + d.count))} élèves',
                style: const TextStyle(fontSize: 9.5, color: _Tw.slate400),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              for (final AgeRangeCount d in level.distribution)
                Expanded(
                  child: Column(
                    children: <Widget>[
                      Container(
                        height: 14,
                        margin: const EdgeInsets.symmetric(horizontal: 1),
                        decoration: BoxDecoration(
                          color: _Tw.slate100,
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: AnimatedFractionallySizedBox(
                            duration: HelmMotion.slow,
                            widthFactor:
                                d.count <= 0 ? 0.02 : _clamp01(d.count / max, 0.02),
                            heightFactor: 1,
                            child: Container(
                              decoration: BoxDecoration(
                                color: color,
                                borderRadius: BorderRadius.circular(7),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        d.count > 0 ? '${d.count}' : '',
                        style: const TextStyle(
                          fontSize: 7.5,
                          color: _Tw.slate500,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 6. Effectifs par classe (barres horizontales) + Répartition par sexe
// ─────────────────────────────────────────────────────────────────────────────
class _ClassBarsCard extends StatefulWidget {
  const _ClassBarsCard({required this.stats, required this.loading});

  final StudentsStatistics? stats;
  final bool loading;

  @override
  State<_ClassBarsCard> createState() => _ClassBarsCardState();
}

class _ClassBarsCardState extends State<_ClassBarsCard> {
  bool _showAll = false;

  @override
  Widget build(BuildContext context) {
    final StudentsStatistics? stats = widget.stats;
    if (widget.loading && stats == null) {
      return ShimmerBox(width: double.infinity, height: 200, radius: 16);
    }
    final List<ClassCount> byClass = stats?.byClass ?? const <ClassCount>[];
    final int limit = _showAll ? 50 : 6;
    final List<ClassCount> visible = byClass.take(limit).toList();
    final int maxValue = visible
        .map((ClassCount c) => c.count)
        .fold<int>(1, (int a, int b) => a > b ? a : b);

    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Row(
            children: <Widget>[
              Icon(Icons.groups_outlined, size: 16, color: _Tw.blue600),
              SizedBox(width: 8),
              Text(
                'Effectifs par classe',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: _Tw.slate900,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (visible.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text(
                  'Aucune donnée disponible',
                  style: TextStyle(fontSize: 12, color: _Tw.slate400),
                ),
              ),
            )
          else
            Column(
              children: <Widget>[
                for (final ClassCount c in visible)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _ClassBar(
                      label: c.label,
                      value: c.count,
                      fraction: c.count / maxValue,
                    ),
                  ),
              ],
            ),
          if (byClass.length > 6) ...<Widget>[
            const SizedBox(height: 4),
            Material(
              color: _Tw.blue50,
              borderRadius: BorderRadius.circular(10),
              child: InkWell(
                onTap: () => setState(() => _showAll = !_showAll),
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: _Tw.blue200),
                  ),
                  child: Center(
                    child: Text(
                      _showAll
                          ? 'Voir moins'
                          : 'Voir tout (${byClass.length} classes)',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: _Tw.blue600,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ClassBar extends StatelessWidget {
  const _ClassBar({
    required this.label,
    required this.value,
    required this.fraction,
  });

  final String label;
  final int value;
  final double fraction;

  @override
  Widget build(BuildContext context) {
    final bool onBar = fraction > 0.30;
    return Row(
      children: <Widget>[
        SizedBox(
          width: 74,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: _Tw.slate600,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Container(
            height: 22,
            decoration: BoxDecoration(
              color: _Tw.slate100,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Stack(
              children: <Widget>[
                Align(
                  alignment: Alignment.centerLeft,
                  child: AnimatedFractionallySizedBox(
                    duration: HelmMotion.slow,
                    curve: HelmMotion.ease,
                    widthFactor: _clamp01(fraction),
                    heightFactor: 1,
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(11),
                        gradient: const LinearGradient(
                          colors: <Color>[Color(0xFF1A2BA6), Color(0xFF3B4FD4)],
                        ),
                      ),
                    ),
                  ),
                ),
                if (onBar)
                  Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text(
                        _formatNumber(value),
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (!onBar) ...<Widget>[
          const SizedBox(width: 8),
          SizedBox(
            width: 34,
            child: Text(
              _formatNumber(value),
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: _Tw.slate700,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _GenderSplitCard extends StatelessWidget {
  const _GenderSplitCard({required this.stats, required this.loading});

  final StudentsStatistics? stats;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    if (loading && stats == null) {
      return ShimmerBox(width: double.infinity, height: 180, radius: 16);
    }
    final List<GenderByLevel> raw = stats?.byGenderByLevel ?? const <GenderByLevel>[];
    final List<GenderByLevel> sorted = <GenderByLevel>[...raw]..sort(
        (GenderByLevel a, GenderByLevel b) {
          final int ai = _kLevelOrder.indexOf(
              (a.levelCode ?? a.level).toUpperCase());
          final int bi = _kLevelOrder.indexOf(
              (b.levelCode ?? b.level).toUpperCase());
          if (ai == -1 && bi == -1) return a.level.compareTo(b.level);
          if (ai == -1) return 1;
          if (bi == -1) return -1;
          return ai - bi;
        },
      );

    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Row(
            children: <Widget>[
              Icon(Icons.people_outline, size: 16, color: _Tw.pink700),
              SizedBox(width: 8),
              Text(
                'Répartition par sexe',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: _Tw.slate800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (sorted.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: Text(
                  'Aucune donnée disponible',
                  style: TextStyle(fontSize: 12, color: _Tw.slate400),
                ),
              ),
            )
          else ...<Widget>[
            for (final GenderByLevel lvl in sorted)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: _Tw.slate200),
                  ),
                  child: Column(
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              lvl.level,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: _Tw.slate700,
                              ),
                            ),
                          ),
                          Text(
                            '${lvl.total} élèves',
                            style: const TextStyle(
                              fontSize: 9,
                              color: _Tw.slate400,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Row(
                        children: <Widget>[
                          Expanded(
                            flex: _flexPct(lvl.boys, lvl.total),
                            child: Container(
                              height: 18,
                              decoration: BoxDecoration(
                                color: const Color(0xFF3B82F6),
                                borderRadius: BorderRadius.horizontal(
                                  left: Radius.circular(9),
                                ),
                              ),
                              alignment: Alignment.center,
                              child: lvl.boys > 0
                                  ? Text(
                                      '${lvl.boys} G',
                                      style: const TextStyle(
                                        fontSize: 8.5,
                                        fontWeight: FontWeight.w800,
                                        color: Colors.white,
                                      ),
                                    )
                                  : null,
                            ),
                          ),
                          Expanded(
                            flex: _flexPct(lvl.girls, lvl.total),
                            child: Container(
                              height: 18,
                              decoration: BoxDecoration(
                                color: const Color(0xFFEC4899),
                                borderRadius: BorderRadius.horizontal(
                                  right: Radius.circular(9),
                                ),
                              ),
                              alignment: Alignment.center,
                              child: lvl.girls > 0
                                  ? Text(
                                      '${lvl.girls} F',
                                      style: const TextStyle(
                                        fontSize: 8.5,
                                        fontWeight: FontWeight.w800,
                                        color: Colors.white,
                                      ),
                                    )
                                  : null,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          Text('Garçons : ${lvl.boys}',
                              style: const TextStyle(
                                  fontSize: 8.5, color: _Tw.slate400)),
                          Text('Filles : ${lvl.girls}',
                              style: const TextStyle(
                                  fontSize: 8.5, color: _Tw.slate400)),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            const Divider(height: 1, color: _Tw.slate100),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                _LegendDot(color: const Color(0xFF3B82F6), label: 'Garçons'),
                const SizedBox(width: 14),
                _LegendDot(color: const Color(0xFFEC4899), label: 'Filles'),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 11,
          height: 11,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: const TextStyle(fontSize: 9.5, color: _Tw.slate500),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 7. Personnalisations de frais de scolarité (si > 0)
// ─────────────────────────────────────────────────────────────────────────────
class _TuitionSection extends StatelessWidget {
  const _TuitionSection({
    required this.data,
    required this.loading,
    this.en = false,
  });

  final bool en;

  final TuitionPersonalizationsData? data;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    if (loading && data == null) return const SizedBox.shrink();
    final TuitionPersonalizationsData? d = data;
    if (d == null || d.totalOverrides == 0) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: _SectionCard(
        title: helmL(en)('Personnalisations de frais de scolarité', 'Tuition personalizations'),
        subtitle:
            '${helmL(en)('Élèves bénéficiant d\u2019un tarif personnalisé', 'Students on a personalized rate')} • ${d.totalOverrides} ${helmL(en)('élève(s) concerné(s)', 'student(s) affected')}',
        icon: Icons.savings_outlined,
        gradient: const <Color>[Color(0xFFB45309), Color(0xFFD97706)],
        headerTextColor: Colors.white,
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: _TuitionSummary(
                      caption: 'MONTANT STANDARD',
                      value: _formatCurrency(d.totalOriginalAmount),
                      note: 'Ce qu\u2019ils auraient dû payer',
                      captionColor: _Tw.amber700,
                      valueColor: _Tw.slate700,
                      strike: true,
                    ),
                  ),
                  Expanded(
                    child: _TuitionSummary(
                      caption: 'APRÈS PERSONNALISATION',
                      value: _formatCurrency(d.totalCustomAmount),
                      note: 'Ce qu\u2019ils vont payer',
                      captionColor: _Tw.emerald700,
                      valueColor: _Tw.emerald700,
                    ),
                  ),
                  Expanded(
                    child: _TuitionSummary(
                      caption: 'RÉDUCTION TOTALE',
                      value: _formatCurrency(d.totalReductionAmount),
                      note: 'Soit -${d.reductionPercentage.toStringAsFixed(0)}% en moyenne',
                      captionColor: _Tw.red700,
                      valueColor: _Tw.red700,
                    ),
                  ),
                ],
              ),
            ),
            if (d.byLevel.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
                child: Column(
                  children: <Widget>[
                    for (final TuitionLevelAggregation lvl in d.byLevel)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: _Tw.slate50,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: _Tw.slate200),
                          ),
                          child: Column(
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Text(
                                      lvl.levelLabel,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: _Tw.slate900,
                                      ),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: _Tw.amber100,
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    child: Text(
                                      '-${lvl.reductionPercentage.toStringAsFixed(0)}%',
                                      style: const TextStyle(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w800,
                                        color: _Tw.amber700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Row(
                                children: <Widget>[
                                  Text(
                                    '${lvl.studentCount} élève(s)',
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: _Tw.slate600,
                                    ),
                                  ),
                                  const Spacer(),
                                  Flexible(
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        '${_formatCurrency(lvl.originalAmount)} → ${_formatCurrency(lvl.customAmount)}  (−${_formatCurrency(lvl.reductionAmount)})',
                                        style: const TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                          color: _Tw.slate500,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: const BoxDecoration(
                color: _Tw.slate50,
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(16)),
              ),
              child: const Text(
                'Note : les personnalisations sont des ajustements individuels du tarif de '
                'scolarité accordés à certains élèves (bourses, réductions familiales, etc.).',
                style: TextStyle(
                  fontSize: 9.5,
                  color: _Tw.slate500,
                  height: 1.4,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TuitionSummary extends StatelessWidget {
  const _TuitionSummary({
    required this.caption,
    required this.value,
    required this.note,
    required this.captionColor,
    required this.valueColor,
    this.strike = false,
  });

  final String caption;
  final String value;
  final String note;
  final Color captionColor;
  final Color valueColor;
  final bool strike;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          caption,
          style: TextStyle(
            fontSize: 7.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.6,
            color: captionColor,
          ),
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: valueColor,
              decoration: strike ? TextDecoration.lineThrough : null,
            ),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          note,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 8, color: _Tw.slate400),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 8. Analytics des notes
// ─────────────────────────────────────────────────────────────────────────────
class _GradeAnalyticsSection extends StatelessWidget {
  const _GradeAnalyticsSection({
    required this.data,
    required this.loading,
    this.en = false,
  });

  final bool en;

  final GradeAnalyticsData? data;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    if (loading && data == null) {
      return ShimmerBox(width: double.infinity, height: 240, radius: 16);
    }
    final GradeAnalyticsData? d = data;
    final bool empty = d == null || d.byLevel.isEmpty;
    final HelmL l = helmL(en);
    return _SectionCard(
      title: l('Analytics des notes', 'Grade analytics'),
      subtitle: empty
          ? l('Par niveau scolaire', 'By school level')
          : '${l('Période :', 'Period:')} ${d.currentPeriod} • ${_formatNumber(d.totalStudents)} ${l('élèves évalués', 'students assessed')}',
      icon: Icons.emoji_events_outlined,
      gradient: const <Color>[_Tw.purple900Header, _Tw.purple700Header],
      headerTextColor: Colors.white,
      child: empty
          ? Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                children: <Widget>[
                  const Icon(Icons.emoji_events_outlined,
                      size: 34, color: _Tw.slate300),
                  const SizedBox(height: 8),
                  const Text(
                    'Aucune donnée disponible',
                    style: TextStyle(fontSize: 12.5, color: _Tw.slate400),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Les résultats apparaîtront après la première évaluation',
                    style: TextStyle(fontSize: 10.5, color: _Tw.slate300),
                  ),
                ],
              ),
            )
          : Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: <Widget>[
                  for (final LevelGrades lvl in d.byLevel)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _LevelGradesTile(level: lvl),
                    ),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: _Tw.slate50,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text(
                      'Note : ces résultats reflètent la période courante. Pour la '
                      'maternelle, les notes sont qualitatives (TS = Très Satisfaisant, '
                      'S = Satisfaisant, PS = Peu Satisfaisant). Les moyennes du primaire '
                      'et secondaire sont sur 20.',
                      style: TextStyle(
                        fontSize: 9.5,
                        color: _Tw.slate500,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _LevelGradesTile extends StatelessWidget {
  const _LevelGradesTile({required this.level});

  final LevelGrades level;

  @override
  Widget build(BuildContext context) {
    final bool qualitative = level.scale == 'qualitative';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _Tw.slate200),
      ),
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      level.levelLabel,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: _Tw.slate900,
                      ),
                    ),
                    Text(
                      '${level.studentCount} élèves évalués',
                      style: const TextStyle(
                        fontSize: 9.5,
                        color: _Tw.slate400,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: qualitative ? _Tw.purple50 : _Tw.blue50,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  qualitative ? 'Qualitatif' : level.scale,
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    color: qualitative ? _Tw.purple700 : _Tw.blue700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // ⭐ FIX « page blanche à l'infini après la dernière section » :
          //    Row.stretch sous hauteur non bornée (ListView du tableau de
          //    pilotage) force chaque boîte à height = ∞ en release (asserts
          //    strippés) — les sections suivantes (Accès rapide, sync) sont
          //    repoussées à l'infini et la page défile dans le blanc.
          //    IntrinsicHeight borne la ligne à la boîte la plus haute
          //    (hauteurs égales préservées, layout fini).
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Expanded(
                  child: _AverageBox(
                    caption: 'PLUS FORTE',
                    value: level.highestAverage?.value ?? '—',
                    name: level.highestAverage?.studentName ?? '—',
                    className: level.highestAverage?.className ?? '',
                    bg: _Tw.emerald50,
                    border: _Tw.emerald100,
                    captionColor: _Tw.emerald600,
                    valueColor: const Color(0xFF065F46),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _AverageBox(
                    caption: 'PLUS FAIBLE',
                    value: level.lowestAverage?.value ?? '—',
                    name: level.lowestAverage?.studentName ?? '—',
                    className: level.lowestAverage?.className ?? '',
                    bg: _Tw.red50,
                    border: _Tw.red100,
                    captionColor: _Tw.red600,
                    valueColor: const Color(0xFF7F1D1D),
                  ),
                ),
              ],
            ),
          ),
          if (level.topStudents.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'TOP 3',
                style: TextStyle(
                  fontSize: 8.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.8,
                  color: _Tw.slate500,
                ),
              ),
            ),
            const SizedBox(height: 6),
            for (final TopStudent student in level.topStudents)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: student.rank == 1
                            ? _Tw.amber100
                            : student.rank == 2
                                ? _Tw.slate200
                                : const Color(0xFFFFEDD5),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        '${student.rank}',
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w800,
                          color: student.rank == 1
                              ? _Tw.amber700
                              : student.rank == 2
                                  ? _Tw.slate600
                                  : _Tw.orange700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        student.studentName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: _Tw.slate700,
                        ),
                      ),
                    ),
                    Text(
                      '${student.average}${student.scale == '/20' ? '/20' : ''}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: _Tw.slate900,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _AverageBox extends StatelessWidget {
  const _AverageBox({
    required this.caption,
    required this.value,
    required this.name,
    required this.className,
    required this.bg,
    required this.border,
    required this.captionColor,
    required this.valueColor,
  });

  final String caption;
  final String value;
  final String name;
  final String className;
  final Color bg;
  final Color border;
  final Color captionColor;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            caption,
            style: TextStyle(
              fontSize: 7.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
              color: captionColor,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: valueColor,
              ),
            ),
          ),
          Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 9, color: captionColor),
          ),
          if (className.isNotEmpty)
            Text(
              className,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 8,
                color: captionColor.withValues(alpha: 0.7),
              ),
            ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Carte Analyse ORION
// ─────────────────────────────────────────────────────────────────────────────
class _OrionCard extends StatelessWidget {
  const _OrionCard({required this.alerts, required this.loading});

  final List<DashboardAlert>? alerts;
  final bool loading;

  Color _severityColor(String severity) {
    switch (severity.toUpperCase()) {
      case 'CRITICAL':
        return _Tw.red600;
      case 'HIGH':
        return _Tw.orange700;
      case 'MEDIUM':
        return _Tw.amber600;
      default:
        return _Tw.blue600;
    }
  }

  Color _severityBg(String severity) {
    switch (severity.toUpperCase()) {
      case 'CRITICAL':
        return _Tw.red50;
      case 'HIGH':
        return const Color(0xFFFFF7ED);
      case 'MEDIUM':
        return _Tw.amber50;
      default:
        return _Tw.blue50;
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<DashboardAlert> list = alerts ?? const <DashboardAlert>[];
    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: loading
          ? Column(
              children: <Widget>[
                ShimmerBox(width: 130, height: 15),
                const SizedBox(height: 14),
                ShimmerBox(width: double.infinity, height: 70, radius: 10),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Row(
                  children: <Widget>[
                    Icon(Icons.psychology_outlined,
                        size: 17, color: HelmPalette.navy900),
                    SizedBox(width: 8),
                    Text(
                      'Analyse ORION',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (list.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Column(
                      children: <Widget>[
                        const Icon(Icons.check_circle_outline,
                            size: 32, color: _Tw.emerald400),
                        const SizedBox(height: 8),
                        const Text(
                          'Aucune alerte active',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: _Tw.slate600,
                          ),
                        ),
                        const SizedBox(height: 3),
                        const Text(
                          'Tout est sous contrôle',
                          style: TextStyle(
                            fontSize: 10.5,
                            color: _Tw.slate400,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  for (final DashboardAlert a in list.take(3))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: _severityBg(a.severity),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _severityColor(a.severity)
                                .withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Icon(Icons.warning_amber_outlined,
                                size: 15,
                                color: _severityColor(a.severity)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    a.title,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: _Tw.slate800,
                                    ),
                                  ),
                                  if (a.message != null &&
                                      a.message!.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Text(
                                        a.message!,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          color: _severityColor(a.severity)
                                              .withValues(alpha: 0.9),
                                          height: 1.35,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
              ],
            ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 9. Alertes actives consolidées
// ─────────────────────────────────────────────────────────────────────────────
class _ActiveAlertsCard extends StatelessWidget {
  const _ActiveAlertsCard({required this.count, required this.items});

  final int count;
  final List<DashboardAlert> items;

  Color _color(String severity) {
    switch (severity) {
      case 'critical':
        return _Tw.red600;
      case 'high':
        return _Tw.orange700;
      default:
        return _Tw.amber600;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: HelmCard(
        padding: const EdgeInsets.all(14),
        borderColor: _Tw.amber100,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Icon(Icons.warning_amber_outlined,
                    size: 17, color: _Tw.amber500),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Alertes actives ($count)',
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: _Tw.slate900,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            for (final DashboardAlert a in items.take(5))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _Tw.amber50.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: _Tw.amber100),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Icon(Icons.error_outline,
                          size: 15, color: _color(a.severity)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              a.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: _Tw.slate800,
                              ),
                            ),
                            if (a.description != null &&
                                a.description!.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(
                                  a.description!,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    color: _Tw.slate500,
                                    height: 1.35,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (a.date != null)
                        Text(
                          DateFormat('dd/MM/yyyy').format(a.date!),
                          style: const TextStyle(
                            fontSize: 9.5,
                            color: _Tw.slate400,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 10. Personnel de l'établissement
// ─────────────────────────────────────────────────────────────────────────────
class _HrSection extends StatelessWidget {
  const _HrSection({
    required this.data,
    required this.loading,
    this.en = false,
  });

  final bool en;

  final HROverviewData? data;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    if (loading && data == null) {
      return ShimmerBox(width: double.infinity, height: 200, radius: 16);
    }
    final HROverviewData? d = data;
    if (d == null || d.totalStaff == 0) return const SizedBox.shrink();

    final HelmL l = helmL(en);
    return _SectionCard(
      title: l('Personnel de l\u2019établissement', 'School staff'),
      subtitle:
          '${_formatNumber(d.totalStaff)} ${l('personne(s) au total', 'people in total')} • ${l('Administration + Corps enseignant', 'Administration + Teaching staff')}',
      icon: Icons.manage_accounts_outlined,
      gradient: const <Color>[_Tw.rose900Header, _Tw.rose800Header],
      headerTextColor: Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: <Widget>[
            // ⭐ FIX « page blanche à l'infini après Personnel de
            //    l'établissement » — même cause racine que le reste du
            //    fichier : Row.stretch sous hauteur non bornée (ListView)
            //    force les cartes à height = ∞ en release. IntrinsicHeight
            //    borne la ligne (hauteurs égales préservées).
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Expanded(
                    child: _StaffCard(
                      badge: 'ADMINISTRATION',
                      label: 'Personnel administratif',
                      value: _formatNumber(d.adminStaffCount),
                      note: d.totalStaff > 0
                          ? '${((d.adminStaffCount / d.totalStaff) * 100).round()}% du personnel'
                          : '—',
                      icon: Icons.manage_accounts_outlined,
                      bg: const <Color>[_Tw.rose50, _Tw.rose100],
                      border: _Tw.rose200,
                      iconBg: _Tw.rose100,
                      iconColor: _Tw.rose700,
                      badgeColor: _Tw.rose600,
                      valueColor: const Color(0xFF881337),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _StaffCard(
                      badge: 'ENSEIGNANTS',
                      label: 'Corps enseignant',
                      value: _formatNumber(d.teachersCount),
                      note: d.totalStaff > 0
                          ? '${((d.teachersCount / d.totalStaff) * 100).round()}% du personnel'
                          : '—',
                      icon: Icons.school_outlined,
                      bg: const <Color>[_Tw.blue50, _Tw.blue100],
                      border: _Tw.blue200,
                      iconBg: _Tw.blue100,
                      iconColor: _Tw.blue700,
                      badgeColor: _Tw.blue600,
                      valueColor: _Tw.blue900Header,
                    ),
                  ),
                ],
              ),
            ),
            if (d.teachersByLevel.isNotEmpty) ...<Widget>[
              const SizedBox(height: 14),
              const Align(
                alignment: Alignment.centerLeft,
                child: Row(
                  children: <Widget>[
                    Icon(Icons.school_outlined, size: 13, color: _Tw.blue600),
                    SizedBox(width: 6),
                    Text(
                      'Enseignants par niveau scolaire',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: _Tw.slate700,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              // ⭐ 2026-12-13 (retour promoteur : « les cartes Maternelle,
              //    Secondaire… chevauchent une carte ») — la GridView à
              //    childAspectRatio fixe (2.4) écrasait les tuiles sur les
              //    petits écrans : le texte « X% des enseignants » passait
              //    sur 2 lignes et DÉBORDAIT sur la tuile voisine. Wrap à
              //    hauteur intrinsèque : plus aucun chevauchement possible,
              //    quelle que soit la taille de l'écran.
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: d.teachersByLevel
                    .map(
                      (TeachersByLevel lvl) => Container(
                        width: 154,
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: _Tw.slate50,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: _Tw.slate200),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: <Widget>[
                            Text(
                              lvl.levelLabel.toUpperCase(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 8,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.5,
                                color: _Tw.slate500,
                              ),
                            ),
                            Text(
                              _formatNumber(lvl.count),
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: _Tw.slate900,
                              ),
                            ),
                            Text(
                              d.teachersCount > 0
                                  ? '${((lvl.count / d.teachersCount) * 100).round()}% des enseignants'
                                  : '—',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 8,
                                color: _Tw.slate400,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                    .toList(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StaffCard extends StatelessWidget {
  const _StaffCard({
    required this.badge,
    required this.label,
    required this.value,
    required this.note,
    required this.icon,
    required this.bg,
    required this.border,
    required this.iconBg,
    required this.iconColor,
    required this.badgeColor,
    required this.valueColor,
  });

  final String badge;
  final String label;
  final String value;
  final String note;
  final IconData icon;
  final List<Color> bg;
  final Color border;
  final Color iconBg;
  final Color iconColor;
  final Color badgeColor;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: bg,
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, size: 16, color: iconColor),
              ),
              Flexible(
                child: Text(
                  badge,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 7.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                    color: badgeColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            label,
            style: const TextStyle(
              fontSize: 10.5,
              color: _Tw.slate600,
            ),
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: valueColor,
              ),
            ),
          ),
          Text(
            note,
            style: TextStyle(
              fontSize: 8.5,
              color: badgeColor.withValues(alpha: 0.85),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 11. Accès rapide aux modules (6 cartes, couleurs web exactes)
// ─────────────────────────────────────────────────────────────────────────────
class _QuickModule {
  const _QuickModule(this.label, this.description, this.icon, this.color, this.bg, this.border);

  final String label;
  final String description;
  final IconData icon;
  final Color color;
  final Color bg;
  final Color border;
}

const List<_QuickModule> _kQuickAccess = <_QuickModule>[
  _QuickModule(
    'Organisation Pédagogique', 'Classes, matières, emplois du temps',
    Icons.school_outlined, _Tw.violet600, _Tw.violet50, Color(0xFFEDE9FE),
  ),
  _QuickModule(
    'Élèves & Scolarité', 'Inscriptions, effectifs, transferts',
    Icons.groups_outlined, _Tw.blue600, _Tw.blue50, _Tw.blue100,
  ),
  _QuickModule(
    'Finances & Économat', 'Recettes, dépenses, trésorerie',
    Icons.account_balance_wallet_outlined, _Tw.emerald600, _Tw.emerald50, _Tw.emerald100,
  ),
  _QuickModule(
    'Examens & Notes', 'Évaluations, bulletins, moyennes',
    Icons.school_outlined, _Tw.amber600, _Tw.amber50, _Tw.amber100,
  ),
  _QuickModule(
    'Personnel, RH & Paie', 'Effectifs, salaires, congés',
    Icons.manage_accounts_outlined, _Tw.rose600, _Tw.rose50, _Tw.rose100,
  ),
  _QuickModule(
    'Communication', 'SMS, emails, notifications',
    Icons.chat_bubble_outline, _Tw.cyan600, _Tw.cyan50, Color(0xFFCFFAFE),
  ),
];

class _QuickAccess extends StatelessWidget {
  const _QuickAccess();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Text(
          'Accès rapide aux modules',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: HelmPalette.navy900,
          ),
        ),
        const SizedBox(height: 12),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.62,
          children: _kQuickAccess.map((_QuickModule m) {
            return Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                onTap: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                          '« ${m.label} » sera activé au fil du portage module par module.'),
                    ),
                  );
                },
                borderRadius: BorderRadius.circular(14),
                child: Ink(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: HelmPalette.borderLight),
                    boxShadow: HelmPalette.cardShadow,
                  ),
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: m.bg,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: m.border),
                        ),
                        child: Icon(m.icon, size: 15, color: m.color),
                      ),
                      const Spacer(),
                      Text(
                        m.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        m.description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 9,
                          color: HelmPalette.graphite500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }
}
