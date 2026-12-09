import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';
import 'hr_tab_administration.dart';
import 'hr_tab_allowances.dart';
import 'hr_tab_attendance.dart';
import 'hr_tab_collaborators.dart';
import 'hr_tab_cnss.dart';
import 'hr_tab_leaves.dart';
import 'hr_tab_overview.dart';
import 'hr_tab_payroll.dart';
import 'hr_tab_recruiter.dart';
import 'hr_tab_recruitment.dart';
import 'hr_tab_reporting.dart';
import 'hr_tab_settings.dart';
import '../../../core/i18n/helm_l10n.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Personnel, RH & Paie — réplique de `hr-tabs.ts` (web).
//
// En-tête : « Personnel, RH & Paie » — « Staff, contrats, paie, CNSS »
// + 4 KPIs d'en-tête mappés depuis GET /hr/overview/dashboard
// (totalStaff, pendingSignatureContracts, monthlyPayroll, cnssCharges).
// 12 onglets avec les labels exacts du web ; chaque onglet est autonome et
// charge ses propres données (mêmes endpoints NestJS que le web).
// ═══════════════════════════════════════════════════════════════════════════

/// Les 12 onglets du web — labels exacts (`hr-tabs.ts`).
const List<({String id, String fr, String en})> kHrTabs =
    <({String id, String fr, String en})>[
  (id: 'overview', fr: 'Tableau de bord', en: 'Dashboard'),
  (id: 'recruiter-settings', fr: 'Recruteur', en: 'Recruiter'),
  (id: 'administration', fr: 'Administration', en: 'Administration'),
  (id: 'recruitment', fr: 'Recrutement', en: 'Recruitment'),
  (id: 'collaborators', fr: 'Collaborateurs', en: 'Staff'),
  (id: 'leaves', fr: 'Congés & Absences', en: 'Leave & Absences'),
  (id: 'attendance', fr: 'Présences', en: 'Attendance'),
  (id: 'allowances', fr: 'Indemnités', en: 'Allowances'),
  (id: 'payroll', fr: 'Paie', en: 'Payroll'),
  (id: 'cnss', fr: 'CNSS & Cotisations', en: 'CNSS & Contributions'),
  (id: 'reporting', fr: 'Rapports', en: 'Reports'),
  (id: 'settings', fr: 'Paramètres', en: 'Settings'),
];

class HrModuleScreen extends ConsumerStatefulWidget {
  const HrModuleScreen({super.key});

  @override
  ConsumerState<HrModuleScreen> createState() => _HrModuleScreenState();
}

class _HrModuleScreenState extends ConsumerState<HrModuleScreen> {
  String _activeTab = 'overview';

  // ── KPIs d'en-tête (GET /hr/overview/dashboard → snapshot) ──
  bool _kpiLoading = true;
  HrSnapshot? _snapshot;

  @override
  void initState() {
    super.initState();
    _loadKpis();
  }

  Future<void> _loadKpis() async {
    setState(() => _kpiLoading = true);
    try {
      final String? tenantId = hrTenantId(ref);
      final String? yearId = hrAcademicYearId(ref);
      if (tenantId == null || tenantId.isEmpty) {
        setState(() => _kpiLoading = false);
        return;
      }
      final HrRepository repo = HrRepository(ref.read(apiClientProvider).dio);
      final Map<String, dynamic>? data =
          await repo.overviewDashboard(tenantId, yearId ?? '');
      if (!mounted) return;
      final Map<String, dynamic> snap = data?['snapshot'] is Map<String, dynamic>
          ? data!['snapshot'] as Map<String, dynamic>
          : const <String, dynamic>{};
      setState(() {
        _snapshot = HrSnapshot.fromJson(snap);
        _kpiLoading = false;
      });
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
                l('Personnel, RH & Paie', 'Staff, HR & Payroll'),
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                l('Staff, contrats, paie, CNSS', 'Staff, contracts, payroll, CNSS'),
                style: TextStyle(fontSize: 11.5, color: HelmPalette.graphite500),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // ── KPIs d'en-tête (mapping exact du web) ──
        _HeaderKpis(loading: _kpiLoading, snapshot: _snapshot),
        const SizedBox(height: 12),

        // ── Barre d'onglets scrollable (labels exacts web) ──
        _TabBar(
          active: _activeTab,
          onSelect: (String id) => setState(() => _activeTab = id),
        ),
        const SizedBox(height: 12),

        // ── Contenu (chaque onglet est autonome) ──
        Expanded(child: _TabContent(active: _activeTab, onKpiRefresh: _loadKpis)),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// KPIs d'en-tête — mêmes libellés et mapping que HROverview.tsx.
// ─────────────────────────────────────────────────────────────────────────────
class _HeaderKpis extends StatelessWidget {
  const _HeaderKpis({required this.loading, this.snapshot});

  final bool loading;
  final HrSnapshot? snapshot;

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 16),
        child: ShimmerBox(width: double.infinity, height: 64, radius: 14),
      );
    }
    final HrSnapshot snap = snapshot ??
        const HrSnapshot(
          totalStaff: 0,
          totalTeachers: 0,
          totalAdmin: 0,
          monthlyPayroll: 0,
          cnssCharges: 0,
          leaveCount: 0,
          pendingSignatureContracts: 0,
        );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: _HeaderKpi(
                  label: 'Effectif Total',
                  value: '${snap.totalStaff}',
                  sub: '${snap.totalTeachers} ens. · ${snap.totalAdmin} admin',
                  icon: Icons.groups_2,
                  bg: const Color(0xFFEFF6FF),
                  fg: HelmPalette.navy700,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _HeaderKpi(
                  label: 'En attente signature',
                  value: '${snap.pendingSignatureContracts}',
                  sub: 'Contrats non signés',
                  icon: Icons.draw_outlined,
                  bg: const Color(0xFFFEF3C7),
                  fg: const Color(0xFFB45309),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: _HeaderKpi(
                  label: 'Masse Salariale',
                  value: hrMoney(snap.monthlyPayroll),
                  sub: 'Dernier mois validé',
                  icon: Icons.payments_outlined,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _HeaderKpi(
                  label: 'Charges Sociales',
                  value: hrMoney(snap.cnssCharges),
                  sub: 'Cotisations CNSS estimées',
                  icon: Icons.shield_outlined,
                  bg: const Color(0xFFF5F3FF),
                  fg: const Color(0xFF6D28D9),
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
    required this.sub,
    required this.icon,
    required this.bg,
    required this.fg,
  });

  final String label;
  final String value;
  final String sub;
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
          Text(
            sub,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 8.5,
              color: fg.withValues(alpha: 0.7),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Barre d'onglets — chips scrollables horizontalement (style module Examens).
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
        itemCount: kHrTabs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (BuildContext context, int i) {
          final ({String id, String fr, String en}) tab = kHrTabs[i];
        final String label = helmL(ref.watch(helmIsEnglishProvider))(tab.fr, tab.en);
          final bool isActive = tab.id == active;
          return Material(
            color: isActive ? HelmPalette.navySite : Colors.white,
            borderRadius: BorderRadius.circular(19),
            child: InkWell(
              onTap: () => onSelect(tab.id),
              borderRadius: BorderRadius.circular(19),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(19),
                  border: Border.all(
                    color: isActive
                        ? HelmPalette.navySite
                        : HelmPalette.navySite.withValues(alpha: 0.25),
                  ),
                ),
                child: Center(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                      color: isActive ? Colors.white : HelmPalette.graphite700,
                    ),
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
// Aiguillage des onglets.
// ─────────────────────────────────────────────────────────────────────────────
class _TabContent extends StatelessWidget {
  const _TabContent({required this.active, required this.onKpiRefresh});

  final String active;
  final VoidCallback onKpiRefresh;

  @override
  Widget build(BuildContext context) {
    switch (active) {
      case 'overview':
        return const HrOverviewTab();
      case 'recruiter-settings':
        return const HrRecruiterTab();
      case 'administration':
        return const HrAdministrationTab();
      case 'recruitment':
        return const HrRecruitmentTab();
      case 'collaborators':
        return const HrCollaboratorsTab();
      case 'leaves':
        return const HrLeavesTab();
      case 'attendance':
        return const HrAttendanceTab();
      case 'allowances':
        return const HrAllowancesTab();
      case 'payroll':
        return const HrPayrollTab();
      case 'cnss':
        return const HrCnssTab();
      case 'reporting':
        return const HrReportingTab();
      case 'settings':
        return const HrSettingsTab();
      default:
        return const HrOverviewTab();
    }
  }
}
