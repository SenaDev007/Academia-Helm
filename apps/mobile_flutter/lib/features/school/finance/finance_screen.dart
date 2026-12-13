import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/academic_year_controller.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'finance_tab_accounts.dart';
import 'finance_tab_aggregation.dart';
import 'finance_tab_audit.dart';
import 'finance_tab_cash_registers.dart';
import 'finance_tab_collection_summary.dart';
import 'finance_tab_dashboard.dart';
import 'finance_tab_expenses.dart';
import 'finance_tab_fees.dart';
import 'finance_tab_general_fees.dart';
import 'finance_tab_overrides.dart';
import 'finance_tab_payments.dart';
import 'finance_tab_recovery.dart';
import 'finance_tab_reports.dart';
import 'finance_tab_settings.dart';
import 'finance_tab_treasury.dart';
import '../../../core/i18n/helm_l10n.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Finances & Économat — réplique de `layout.tsx` (web).
//
// En-tête : « Finances & Économat » — « Pilotage financier : frais, comptes
// élèves, encaissements, recouvrement, dépenses, clôture, rapports et
// paramétrage » + 4 KPIs d'en-tête (Recettes Total, Taux de Recouvrement,
// Dépenses, Impayés Critiques) mappés depuis GET /finance/reports/kpi
// (totalRevenue←totalEncaissement, recoveryRate←tauxRecouvrement,
// totalExpenses←totalDepenses, criticalArrears←totalDue−totalPaid).
// 14 onglets — ordre et labels EXACTS de FINANCE_TABS (layout.tsx web) :
// dashboard · fees · overrides · accounts · general-fees · cash-registers ·
// payments · collection-summary · collection · expenses · treasury ·
// reports · audit · settings. Chaque onglet est autonome et charge ses
// propres données (mêmes endpoints NestJS que le web).
// ⭐ Onglet « Agrégation & Bilan Global » ajouté après settings — miroir de la
// page LIVE /app/finance/aggregation (tab id 'aggregation').
// ═══════════════════════════════════════════════════════════════════════════

final NumberFormat _kNum = NumberFormat.decimalPattern('fr');
final NumberFormat _kMoney = NumberFormat.decimalPattern('fr');

String _fmtMoney(num v) => '${_kMoney.format(v)} F CFA';

/// Les 14 onglets du web — ordre et labels exacts (`layout.tsx` FINANCE_TABS).
const List<({String id, String fr, String en})> kFinanceTabs =
    <({String id, String fr, String en})>[
  (id: 'dashboard', fr: 'Tableau de Bord', en: 'Dashboard'),
  (id: 'fees', fr: 'Configuration des frais', en: 'Fee Setup'),
  (id: 'overrides', fr: 'Personnalisations', en: 'Customizations'),
  (id: 'accounts', fr: 'Comptes élèves', en: 'Student Accounts'),
  (id: 'general-fees', fr: 'Frais généraux', en: 'General Fees'),
  (id: 'cash-registers', fr: 'Multi-caisses', en: 'Cash Registers'),
  (id: 'payments', fr: 'Encaissements', en: 'Collections'),
  (id: 'collection-summary', fr: 'Bilan des encaissements', en: 'Collections Summary'),
  (id: 'collection', fr: 'Recouvrement & Arriérés', en: 'Recovery & Arrears'),
  (id: 'expenses', fr: 'Dépenses', en: 'Expenses'),
  (id: 'treasury', fr: 'Clôture & Trésorerie', en: 'Closing & Treasury'),
  (id: 'reports', fr: 'Rapports financiers', en: 'Financial Reports'),
  (id: 'audit', fr: 'Contrôle & Audit', en: 'Control & Audit'),
  (id: 'settings', fr: 'Paramétrage', en: 'Settings'),
  (id: 'aggregation', fr: 'Agrégation & Bilan Global', en: 'Aggregation & Global Balance'),
];

class FinanceModuleScreen extends ConsumerStatefulWidget {
  /// Onglet initial — la route `/app/finance/payments` (module
  /// « Encaissements » du secrétaire-comptable) ouvre directement l'onglet
  /// correspondant, comme le web.
  ///
  /// [presetStudentId] — navigation croisée « Régime & Finance » du module
  /// Élèves (miroir de `/app/finance/accounts?studentId=…`) : l'onglet
  /// Comptes élèves pré-sélectionne le compte de cet élève dès le chargement.
  const FinanceModuleScreen({super.key,
      this.initialTab = 'dashboard',
      this.presetStudentId});

  final String initialTab;
  final String? presetStudentId;

  @override
  ConsumerState<FinanceModuleScreen> createState() => _FinanceModuleScreenState();
}

class _FinanceModuleScreenState extends ConsumerState<FinanceModuleScreen> {
  late String _activeTab = widget.initialTab;

  // ── KPIs d'en-tête (GET /finance/reports/kpi, mapping web) ──
  bool _kpiLoading = true;
  num? _totalRevenue;
  num? _recoveryRate;
  num? _totalExpenses;
  num? _criticalArrears;

  @override
  void initState() {
    super.initState();
    _loadKpis();
  }

  Future<void> _loadKpis() async {
    setState(() => _kpiLoading = true);
    try {
      // ⭐ 2026-12-12 — CONTEXTE GLOBAL « année scolaire » (miroir
      //    AcademicYearContext web) : année active résolue au login, header
      //    x-academic-year-id injecté. Repli : année enrichie du tenant.
      final AcademicYearState ys =
          await ref.read(academicYearProvider.notifier).ensureResolved();
      final String? yearId = (ys.yearId?.isNotEmpty ?? false)
          ? ys.yearId
          : ref.read(authControllerProvider).tenant?.academicYearId;
      if (yearId == null || yearId.isEmpty) {
        setState(() => _kpiLoading = false);
        return;
      }
      final res = await ref.read(apiClientProvider).dio
          .get<dynamic>('/finance/reports/kpi',
              queryParameters: <String, dynamic>{'academicYearId': yearId});
      final Map<String, dynamic>? kpi = res.data is Map<String, dynamic>
          ? res.data as Map<String, dynamic>
          : null;
      if (!mounted) return;
      if (kpi != null) {
        num _n(dynamic v) =>
            v is num ? v : (v is String ? num.tryParse(v.replaceAll(',', '.')) ?? 0 : 0);
        final num totalDue = _n(kpi['totalDue']);
        final num totalPaid = _n(kpi['totalPaid']);
        setState(() {
          _totalRevenue = _n(kpi['totalEncaissement']);
          _recoveryRate = _n(kpi['tauxRecouvrement']);
          _totalExpenses = _n(kpi['totalDepenses']);
          _criticalArrears = (totalDue - totalPaid) < 0 ? 0 : (totalDue - totalPaid);
          _kpiLoading = false;
        });
      } else {
        setState(() => _kpiLoading = false);
      }
    } catch (_) {
      if (mounted) setState(() => _kpiLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final HelmL l = helmL(ref.watch(helmIsEnglishProvider));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // ── En-tête du module (comme le web) ──
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                l('Finances & Économat', 'Finance & Stores'),
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                l('Pilotage financier : frais, comptes élèves, encaissements, '
                    'recouvrement, dépenses, clôture, rapports et paramétrage',
                    'Financial steering: fees, student accounts, collections, '
                    'recovery, expenses, closing, reports and settings'),
                style: TextStyle(fontSize: 11.5, color: HelmPalette.graphite500),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // ── KPIs d'en-tête — UNIQUEMENT sur l'onglet Tableau de Bord.
        // ⭐ 2026-12-13 (retour promoteur) : avant, les 4 KPIs s'affichaient
        //    au-dessus des onglets SUR TOUS LES ONGLETS et prenaient la
        //    moitié de l'écran mobile. Parité web : le web les porte dans le
        //    ModuleHeader (compact en desktop) ; sur mobile on ne les garde
        //    que sur le Tableau de Bord — chaque autre onglet occupe TOUTE
        //    la page. Le Tableau de Bord continue d'afficher les siennes
        //    (FinanceDashboardV2) en plus des 4 KPIs d'en-tête.
        if (_activeTab == 'dashboard') ...<Widget>[
          _HeaderKpis(
            loading: _kpiLoading,
            totalRevenue: _totalRevenue,
            recoveryRate: _recoveryRate,
            totalExpenses: _totalExpenses,
            criticalArrears: _criticalArrears,
          ),
          const SizedBox(height: 12),
        ],

        // ── Barre d'onglets scrollable (labels exacts web) ──
        _TabBar(
          active: _activeTab,
          onSelect: (String id) => setState(() => _activeTab = id),
        ),
        const SizedBox(height: 12),

        // ── Contenu (chaque onglet est autonome) ──
        Expanded(child: _TabContent(
          active: _activeTab,
          presetStudentId: widget.presetStudentId,
        )),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// KPIs d'en-tête — mêmes libellés et mapping que le ModuleContainer web.
// ─────────────────────────────────────────────────────────────────────────────
class _HeaderKpis extends StatelessWidget {
  const _HeaderKpis({
    required this.loading,
    this.totalRevenue,
    this.recoveryRate,
    this.totalExpenses,
    this.criticalArrears,
  });

  final bool loading;
  final num? totalRevenue;
  final num? recoveryRate;
  final num? totalExpenses;
  final num? criticalArrears;

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 16),
        child: ShimmerBox(width: double.infinity, height: 64, radius: 14),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: _HeaderKpi(
                  label: 'Recettes Total',
                  value: _fmtMoney(totalRevenue ?? 0),
                  icon: Icons.trending_up,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _HeaderKpi(
                  label: 'Taux de Recouvrement',
                  value: '${_kNum.format(recoveryRate ?? 0)}%',
                  icon: Icons.verified_outlined,
                  bg: const Color(0xFFEFF6FF),
                  fg: HelmPalette.navy700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: _HeaderKpi(
                  label: 'Dépenses',
                  value: _fmtMoney(totalExpenses ?? 0),
                  icon: Icons.trending_down,
                  bg: const Color(0xFFFFF1F2),
                  fg: const Color(0xFFBE123C),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _HeaderKpi(
                  label: 'Impayés Critiques',
                  value: _fmtMoney(criticalArrears ?? 0),
                  icon: Icons.error_outline,
                  bg: const Color(0xFFFFFBEB),
                  fg: const Color(0xFFB45309),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HeaderKpi extends StatelessWidget {
  const _HeaderKpi({
    required this.label,
    required this.value,
    required this.icon,
    required this.bg,
    required this.fg,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, size: 14, color: fg),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: fg.withValues(alpha: 0.85),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Barre d'onglets — chips scrollables horizontalement (style module Élèves).
// ─────────────────────────────────────────────────────────────────────────────
class _TabBar extends ConsumerWidget {
  const _TabBar({required this.active, required this.onSelect});

  final String active;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SizedBox(
      height: 38,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: kFinanceTabs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (BuildContext context, int i) {
          final ({String id, String fr, String en}) tab = kFinanceTabs[i];
        final String label = helmL(ref.watch(helmIsEnglishProvider))(tab.fr, tab.en);
          final bool isActive = tab.id == active;
          return Material(
            color: isActive ? HelmPalette.navySite : Colors.white,
            borderRadius: BorderRadius.circular(19),
            child: InkWell(
              onTap: () => onSelect(tab.id),
              borderRadius: BorderRadius.circular(19),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(19),
                  border: Border.all(
                    color: isActive
                        ? HelmPalette.navySite
                        : HelmPalette.navySite.withValues(alpha: 0.25),
                  ),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight:
                        isActive ? FontWeight.w800 : FontWeight.w600,
                    color: isActive ? Colors.white : HelmPalette.graphite700,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Aiguillage du contenu — chaque onglet charge ses propres données.
// ─────────────────────────────────────────────────────────────────────────────
class _TabContent extends StatelessWidget {
  const _TabContent({required this.active, this.presetStudentId});

  final String active;
  final String? presetStudentId;

  @override
  Widget build(BuildContext context) {
    switch (active) {
      case 'dashboard':
        return const FinanceDashboardTab();
      case 'fees':
        return const FinanceFeesTab();
      case 'overrides':
        return const FinanceOverridesTab();
      case 'accounts':
        return FinanceAccountsTab(presetStudentId: presetStudentId);
      case 'general-fees':
        return const FinanceGeneralFeesTab();
      case 'cash-registers':
        return const FinanceCashRegistersTab();
      case 'payments':
        return const FinancePaymentsTab();
      case 'collection-summary':
        return const FinanceCollectionSummaryTab();
      case 'collection':
        return const FinanceRecoveryTab();
      case 'expenses':
        return const FinanceExpensesTab();
      case 'treasury':
        return const FinanceTreasuryTab();
      case 'reports':
        return const FinanceReportsTab();
      case 'audit':
        return const FinanceAuditTab();
      case 'settings':
        return const FinanceSettingsTab();
      case 'aggregation':
        return const FinanceAggregationTab();
      default:
        return const FinanceDashboardTab();
    }
  }
}
