import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Paie » (PayrollWorkspace web).
//   • GET /hr/payroll/periods?tenantId=
//   • GET /hr/payroll/statistics?tenantId=&academicYearId=
//   Périodes de paie (brouillon → calcul → validation → paiement) + stats
//   annuelles : masse salariale, CNSS employeur/salarié, ITS.
// ═══════════════════════════════════════════════════════════════════════════

class HrPayrollTab extends ConsumerStatefulWidget {
  const HrPayrollTab({super.key});

  @override
  ConsumerState<HrPayrollTab> createState() => _HrPayrollTabState();
}

class _HrPayrollTabState extends ConsumerState<HrPayrollTab> {
  HrRepository? _repo;
  bool _loading = true;
  List<HrPayrollPeriod> _periods = const <HrPayrollPeriod>[];
  Map<String, dynamic>? _stats;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? tenantId = hrTenantId(ref);
      final String? yearId = hrAcademicYearId(ref);
      if (tenantId == null || tenantId.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      _repo ??= HrRepository(ref.read(apiClientProvider).dio);
      final List<HrPayrollPeriod> periods =
          await _repo!.payrollPeriods(tenantId);
      final Map<String, dynamic>? stats =
          await _repo!.payrollStatistics(tenantId, yearId ?? '');
      if (!mounted) return;
      setState(() {
        _periods = periods;
        _stats = stats;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  num _statValue(List<String> keys) {
    for (final String k in keys) {
      final dynamic v = _stats?[k];
      if (v is num) return v;
      if (v is String && num.tryParse(v) != null) return num.parse(v);
    }
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 6; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 62, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Statistiques annuelles ──
          Row(
            children: <Widget>[
              Expanded(
                child: HrStatCard(
                  label: 'Masse salariale',
                  value: hrMoney(_statValue(<String>[
                    'totalGross',
                    'totalNet',
                    'grossPayroll',
                    'annualPayroll'
                  ])),
                  icon: Icons.savings_outlined,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HrStatCard(
                  label: 'CNSS (2 parts)',
                  value: hrMoney(_statValue(<String>[
                    'totalCnss',
                    'cnssTotal',
                    'totalCnssCharges'
                  ])),
                  icon: Icons.shield_outlined,
                  bg: const Color(0xFFF5F3FF),
                  fg: const Color(0xFF6D28D9),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: HrStatCard(
                  label: 'ITS retenu',
                  value: hrMoney(_statValue(<String>['totalITS', 'itsTotal'])),
                  icon: Icons.receipt_long_outlined,
                  bg: const Color(0xFFFEF3C7),
                  fg: const Color(0xFFB45309),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HrStatCard(
                  label: 'Périodes',
                  value: '${_periods.length}',
                  icon: Icons.calendar_month,
                  bg: const Color(0xFFEFF6FF),
                  fg: const Color(0xFF1D4ED8),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          HrSectionHeader(title: 'Périodes de paie'),
          if (_periods.isEmpty)
            const HrEmptyState(
              message:
                  'Aucune période de paie créée — lancez le calcul depuis le '
                  'module RH > Paie du web (sélection du mois → Calculer).',
              icon: Icons.request_quote_outlined,
            )
          else
            ..._periods.map(_PeriodTile.new),
        ],
      ),
    );
  }
}

class _PeriodTile extends StatelessWidget {
  const _PeriodTile(this.p);

  final HrPayrollPeriod p;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: HelmPalette.navySite.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(Icons.request_quote_outlined,
                size: 15, color: HelmPalette.navySite),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  p.label ?? p.periodName ?? 'Période de paie',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  '${p.employeesCount} salarié(s) · Net ${hrMoney(p.totalNet)}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          hrBadge(kPayrollStatusBadges, p.status.toUpperCase()),
        ],
      ),
    );
  }
}
