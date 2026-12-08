import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « CNSS & Cotisations » (CnssWorkspace web).
//   • GET /hr/cnss/declarations?tenantId=
//   • GET /hr/cnss/rates/active?tenantId=&countryCode=
//   Déclarations trimestrielles/mensuelles (base, parts employeur/salarié)
//   + barèmes actifs (taux pension, risque professionnel, famille).
// ═══════════════════════════════════════════════════════════════════════════

class HrCnssTab extends ConsumerStatefulWidget {
  const HrCnssTab({super.key});

  @override
  ConsumerState<HrCnssTab> createState() => _HrCnssTabState();
}

class _HrCnssTabState extends ConsumerState<HrCnssTab> {
  HrRepository? _repo;
  bool _loading = true;
  List<HrCnssDeclaration> _declarations = const <HrCnssDeclaration>[];
  Map<String, dynamic>? _rates;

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
      final List<HrCnssDeclaration> decls =
          await _repo!.cnssDeclarations(tenantId);
      final Map<String, dynamic>? rates =
          await _repo!.cnssRates(tenantId, 'BJ');
      if (!mounted) return;
      setState(() {
        _declarations = decls;
        _rates = rates;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _rateLine(String key, String label) {
    final dynamic v = _rates?[key];
    if (v is num) return '$label : ${v.toStringAsFixed(1)} %';
    return '$label : —';
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 5; i++) ...<Widget>[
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
          // ── Barèmes actifs ──
          HrSectionHeader(title: 'Barèmes actifs'),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: _rates == null
                ? const Text(
                    'Aucun barème CNSS actif — configurez les taux depuis le '
                    'module RH > CNSS du web.',
                    style: TextStyle(
                        fontSize: 11.5, color: HelmPalette.graphite500),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      _rateLine('pensionRate', 'Pension'),
                      _rateLine('riskRate', 'Risques professionnels'),
                      _rateLine('familyRate', 'Prestations familiales'),
                      _rateLine('employerRate', 'Part employeur'),
                      _rateLine('employeeRate', 'Part salarié'),
                    ],
                  ),
          ),
          const SizedBox(height: 14),

          HrSectionHeader(
            title: 'Déclarations',
            trailing: Text(
              '${_declarations.length} déclaration(s)',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),
          if (_declarations.isEmpty)
            const HrEmptyState(
              message:
                  'Aucune déclaration CNSS — générez la déclaration d\u2019une '
                  'période de paie validée depuis le module RH > CNSS du web.',
              icon: Icons.account_balance_outlined,
            )
          else
            ..._declarations.map(_DeclarationTile.new),
        ],
      ),
    );
  }
}

class _DeclarationTile extends StatelessWidget {
  const _DeclarationTile(this.d);

  final HrCnssDeclaration d;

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
            child: const Icon(Icons.account_balance_outlined,
                size: 15, color: HelmPalette.navySite),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  d.periodLabel ?? 'Déclaration CNSS',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  '${d.employeesCount} salarié(s) · Base ${hrMoney(d.base)} · '
                  'Employeur ${hrMoney(d.employerShare)}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          hrBadge(kCnssStatusBadges, d.status.toUpperCase()),
        ],
      ),
    );
  }
}
