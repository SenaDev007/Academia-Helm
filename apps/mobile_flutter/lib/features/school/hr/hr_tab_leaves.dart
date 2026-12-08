import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Congés & Absences » (LeavesWorkspace web).
//   • GET /hr/leaves/requests?tenantId=&status=
//   Liste des demandes (type, période, statut) + compteurs par statut.
// ═══════════════════════════════════════════════════════════════════════════

const Map<String, String> _leaveTypeLabels = <String, String>{
  'ANNUAL': 'Congé annuel',
  'ANNUAL_LEAVE': 'Congé annuel',
  'SICK': 'Congé maladie',
  'SICK_LEAVE': 'Congé maladie',
  'MATERNITY': 'Congé maternité',
  'PATERNITY': 'Congé paternité',
  'UNPAID': 'Congé sans solde',
  'EXCEPTIONAL': 'Autorisation exceptionnelle',
  'LEAVE': 'Congé',
};

class HrLeavesTab extends ConsumerStatefulWidget {
  const HrLeavesTab({super.key});

  @override
  ConsumerState<HrLeavesTab> createState() => _HrLeavesTabState();
}

class _HrLeavesTabState extends ConsumerState<HrLeavesTab> {
  HrRepository? _repo;
  bool _loading = true;
  List<HrLeave> _leaves = const <HrLeave>[];
  String? _statusFilter;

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
      final List<HrLeave> leaves = await _repo!.leaveRequests(tenantId);
      if (!mounted) return;
      setState(() {
        _leaves = leaves;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<HrLeave> get _filtered => (_statusFilter == null ||
          _statusFilter!.isEmpty)
      ? _leaves
      : _leaves
          .where((HrLeave l) => l.status.toUpperCase() == _statusFilter)
          .toList();

  int _count(String status) => _leaves
      .where((HrLeave l) => l.status.toUpperCase() == status)
      .length;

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
    final List<HrLeave> filtered = _filtered;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Compteurs par statut ──
          Row(
            children: <Widget>[
              Expanded(
                child: HrStatCard(
                  label: 'En attente',
                  value: '${_count('PENDING')}',
                  icon: Icons.hourglass_top,
                  bg: const Color(0xFFFEF3C7),
                  fg: const Color(0xFFB45309),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HrStatCard(
                  label: 'Approuvés',
                  value: '${_count('APPROVED')}',
                  icon: Icons.check_circle_outline,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HrStatCard(
                  label: 'Refusés',
                  value: '${_count('REJECTED')}',
                  icon: Icons.cancel_outlined,
                  bg: const Color(0xFFFFF1F2),
                  fg: const Color(0xFFBE123C),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          HrSectionHeader(
            title: 'Demandes de congé',
            trailing: Text(
              '${filtered.length} demande(s)',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),

          HrFilterRow(
            label: 'STATUT',
            selectedId: _statusFilter,
            onSelect: (String id) => setState(() => _statusFilter = id),
            options: const <(String, String)>[
              ('', 'Tous'),
              ('PENDING', 'En attente'),
              ('APPROVED', 'Approuvés'),
              ('REJECTED', 'Refusés'),
              ('CANCELLED', 'Annulés'),
            ],
          ),
          const SizedBox(height: 6),

          if (filtered.isEmpty)
            const HrEmptyState(
              message:
                  'Aucune demande de congé — les demandes des collaborateurs '
                  '(portail « Ma Présence & Congés ») apparaissent ici.',
              icon: Icons.event_busy_outlined,
            )
          else
            ...filtered.map(_LeaveTile.new),
        ],
      ),
    );
  }
}

class _LeaveTile extends StatelessWidget {
  const _LeaveTile(this.leave);

  final HrLeave leave;

  @override
  Widget build(BuildContext context) {
    final String typeLabel =
        _leaveTypeLabels[leave.type.toUpperCase()] ?? leave.type;
    final String period =
        '${hrDate(leave.startDate)} → ${hrDate(leave.endDate)}';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: HelmPalette.navySite.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(Icons.beach_access_outlined,
                size: 15, color: HelmPalette.navySite),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  leave.staffName ?? 'Collaborateur',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  '$typeLabel · $period${leave.days > 0 ? ' · ${leave.days} j' : ''}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                ),
                if (leave.reason != null && leave.reason!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      leave.reason!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 9.5,
                        color: HelmPalette.graphite500,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          hrBadge(kLeaveStatusBadges, leave.status.toUpperCase()),
        ],
      ),
    );
  }
}
