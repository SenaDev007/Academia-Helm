import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Paramètres » (SettingsWorkspace web).
//   • GET /hr/payroll/rates/active?tenantId=   → barèmes de paie actifs
//   • GET /hr/contracts/settings?tenantId=     → paramètres des contrats
//   Vue de configuration (lecture) : barèmes CNSS/ITS, règles de contrat —
//   la modification se fait depuis le module RH > Paramètres du web.
// ═══════════════════════════════════════════════════════════════════════════

class HrSettingsTab extends ConsumerStatefulWidget {
  const HrSettingsTab({super.key});

  @override
  ConsumerState<HrSettingsTab> createState() => _HrSettingsTabState();
}

class _HrSettingsTabState extends ConsumerState<HrSettingsTab> {
  HrRepository? _repo;
  bool _loading = true;
  HrPayrollRates? _rates;
  Map<String, dynamic>? _contractSettings;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? tenantId = hrTenantId(ref);
      if (tenantId == null || tenantId.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      _repo ??= HrRepository(ref.read(apiClientProvider).dio);
      final HrPayrollRates? rates = await _repo!.payrollRates(tenantId);
      final Map<String, dynamic>? cs =
          await _repo!.contractSettings(tenantId);
      if (!mounted) return;
      setState(() {
        _rates = rates;
        _contractSettings = cs;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _pct(num? v) {
    if (v == null) return '—';
    final num n = v <= 1 ? v * 100 : v;
    return '${n % 1 == 0 ? n.toInt().toString() : n.toStringAsFixed(1)} %';
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          const ShimmerBox(width: double.infinity, height: 170, radius: 14),
          const SizedBox(height: 10),
          const ShimmerBox(width: double.infinity, height: 130, radius: 14),
        ],
      );
    }
    final Map<String, dynamic> cs = _contractSettings ?? const <String, dynamic>{};
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Barèmes de paie ──
          HrSectionHeader(title: 'Barèmes de paie actifs'),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: _rates == null
                ? const Text(
                    'Aucun barème actif — configurez les taux (CNSS, ITS, '
                    'ancienneté) depuis le module RH > Paramètres du web.',
                    style: TextStyle(
                        fontSize: 11.5, color: HelmPalette.graphite500),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      HrInfoRow(
                          label: 'CNSS employeur',
                          value: _pct(_rates!.cnssEmployerRate)),
                      HrInfoRow(
                          label: 'CNSS salarié',
                          value: _pct(_rates!.cnssEmployeeRate)),
                      HrInfoRow(label: 'ITS (1re tranche)', value: _pct(_rates!.its1Rate)),
                      if (_rates!.its2Rate != null)
                        HrInfoRow(label: 'ITS (2e tranche)', value: _pct(_rates!.its2Rate)),
                      if (_rates!.seniorityRate != null)
                        HrInfoRow(label: 'Prime ancienneté', value: _pct(_rates!.seniorityRate)),
                    ],
                  ),
          ),
          const SizedBox(height: 14),

          // ── Paramètres des contrats ──
          HrSectionHeader(title: 'Paramètres des contrats'),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: cs.isEmpty
                ? const Text(
                    'Aucun paramètre de contrat exposé — période d\u2019essai, '
                    'durées types et modèles se règlent dans RH > Paramètres '
                    'du web.',
                    style: TextStyle(
                        fontSize: 11.5, color: HelmPalette.graphite500),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      if (cs['trialPeriodDays'] != null)
                        HrInfoRow(
                            label: 'Période d\u2019essai',
                            value: '${cs['trialPeriodDays']} jours'),
                      if (cs['defaultContractType'] != null)
                        HrInfoRow(
                            label: 'Type par défaut',
                            value: '${cs['defaultContractType']}'),
                      if (cs['annualLeaveDays'] != null)
                        HrInfoRow(
                            label: 'Congé annuel',
                            value: '${cs['annualLeaveDays']} jours'),
                      if (cs['noticePeriodDays'] != null)
                        HrInfoRow(
                            label: 'Préavis',
                            value: '${cs['noticePeriodDays']} jours'),
                    ],
                  ),
          ),
          const SizedBox(height: 14),
          const HrEmptyState(
            message:
                'La modification des barèmes et paramètres se fait depuis le '
                'web (RH > Paramètres) — cette vue reflète la configuration '
                'active de votre établissement.',
            icon: Icons.info_outline,
          ),
        ],
      ),
    );
  }
}
