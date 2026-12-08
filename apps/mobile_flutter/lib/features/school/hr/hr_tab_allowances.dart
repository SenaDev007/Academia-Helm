import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Indemnités » (AllowancesWorkspace web).
//   • GET /hr/allowances/types?tenantId=
//   • GET /hr/allowances/assignments?tenantId=
//   Catalogue des types d'indemnités + affectations aux collaborateurs.
// ═══════════════════════════════════════════════════════════════════════════

class HrAllowancesTab extends ConsumerStatefulWidget {
  const HrAllowancesTab({super.key});

  @override
  ConsumerState<HrAllowancesTab> createState() => _HrAllowancesTabState();
}

class _HrAllowancesTabState extends ConsumerState<HrAllowancesTab> {
  HrRepository? _repo;
  bool _loading = true;
  List<Map<String, dynamic>> _types = const <Map<String, dynamic>>[];
  List<HrAllowance> _assignments = const <HrAllowance>[];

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
      final List<Map<String, dynamic>> types =
          await _repo!.allowanceTypes(tenantId);
      final List<HrAllowance> assignments =
          await _repo!.allowanceAssignments(tenantId);
      if (!mounted) return;
      setState(() {
        _types = types;
        _assignments = assignments;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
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
    final num totalMonthly = _assignments.fold<num>(0, (num a, HrAllowance b) => a + b.amount);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Compteurs ──
          Row(
            children: <Widget>[
              Expanded(
                child: HrStatCard(
                  label: 'Types d\u2019indemnité',
                  value: '${_types.length}',
                  icon: Icons.category_outlined,
                  bg: const Color(0xFFEFF6FF),
                  fg: const Color(0xFF1D4ED8),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HrStatCard(
                  label: 'Affectations',
                  value: '${_assignments.length}',
                  icon: Icons.how_to_reg_outlined,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HrStatCard(
                  label: 'Total',
                  value: hrMoney(totalMonthly),
                  icon: Icons.payments_outlined,
                  bg: const Color(0xFFFEF3C7),
                  fg: const Color(0xFFB45309),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // ── Catalogue des types ──
          HrSectionHeader(title: 'Catalogue des indemnités'),
          if (_types.isEmpty)
            const HrEmptyState(
              message: 'Aucun type d\u2019indemnité défini (transport, logement, '
                  'prime de rentrée…).',
              icon: Icons.category_outlined,
            )
          else
            ..._types.take(12).map(_TypeTile.new),
          const SizedBox(height: 14),

          // ── Affectations ──
          HrSectionHeader(
            title: 'Affectations aux collaborateurs',
            trailing: Text(
              '${_assignments.length}',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),
          if (_assignments.isEmpty)
            const HrEmptyState(
              message: 'Aucune indemnité affectée à un collaborateur pour l\u2019instant.',
              icon: Icons.assignment_outlined,
            )
          else
            ..._assignments.take(50).map(_AssignmentTile.new),
        ],
      ),
    );
  }
}

class _TypeTile extends StatelessWidget {
  const _TypeTile(this.type);

  final Map<String, dynamic> type;

  @override
  Widget build(BuildContext context) {
    final String name = '${type['name'] ?? type['label'] ?? 'Indemnité'}';
    final String? code = type['code'] as String?;
    final dynamic amount = type['defaultAmount'] ?? type['amount'];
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
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(Icons.redeem_outlined,
                size: 15, color: Color(0xFF1D4ED8)),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                if (code != null && code.isNotEmpty)
                  Text(
                    'Code : $code',
                    style: const TextStyle(
                        fontSize: 9.5, color: HelmPalette.graphite500),
                  ),
              ],
            ),
          ),
          if (amount != null)
            Text(
              hrMoney(amount is num ? amount : num.tryParse('$amount') ?? 0),
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: HelmPalette.graphite900,
              ),
            ),
        ],
      ),
    );
  }
}

class _AssignmentTile extends StatelessWidget {
  const _AssignmentTile(this.a);

  final HrAllowance a;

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
            decoration: const BoxDecoration(
              color: Color(0xFFECFDF5),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.person_add_alt_1_outlined,
                size: 15, color: Color(0xFF047857)),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  a.staffName ?? 'Collaborateur',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  '${a.typeName ?? 'Indemnité'}${a.periodLabel != null ? ' · ${a.periodLabel}' : ''}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          Text(
            hrMoney(a.amount),
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: HelmPalette.graphite900,
            ),
          ),
        ],
      ),
    );
  }
}
