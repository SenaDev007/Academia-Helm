import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Collaborateurs » (CollaboratorsWorkspace web).
// Annuaire du personnel : recherche, statut (actif / suspendu / sorti),
// poste, département, matricule — données GET /hr/staff.
// ═══════════════════════════════════════════════════════════════════════════

class HrCollaboratorsTab extends ConsumerStatefulWidget {
  const HrCollaboratorsTab({super.key});

  @override
  ConsumerState<HrCollaboratorsTab> createState() => _HrCollaboratorsTabState();
}

class _HrCollaboratorsTabState extends ConsumerState<HrCollaboratorsTab> {
  HrRepository? _repo;
  bool _loading = true;
  List<HrStaff> _staff = const <HrStaff>[];
  String _query = '';
  String? _statusFilter; // null = tous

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
      final List<HrStaff> staff = await _repo!.staff(tenantId);
      if (!mounted) return;
      setState(() {
        _staff = staff;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<HrStaff> get _filtered {
    Iterable<HrStaff> out = _staff;
    if (_statusFilter != null) {
      out = out.where((HrStaff s) => s.status == _statusFilter);
    }
    if (_query.trim().isNotEmpty) {
      final String q = _query.trim().toLowerCase();
      out = out.where((HrStaff s) =>
          s.fullName.toLowerCase().contains(q) ||
          (s.position ?? '').toLowerCase().contains(q) ||
          (s.employeeNumber ?? '').toLowerCase().contains(q) ||
          (s.department ?? '').toLowerCase().contains(q));
    }
    return out.toList();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 7; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 62, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    final List<HrStaff> filtered = _filtered;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          HrSectionHeader(
            title: 'Annuaire du personnel',
            trailing: Text(
              '${filtered.length}/${_staff.length}',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),

          // ── Recherche ──
          TextField(
            onChanged: (String v) => setState(() => _query = v),
            decoration: InputDecoration(
              hintText: 'Rechercher un collaborateur, un poste, un matricule…',
              prefixIcon: const Icon(Icons.search, size: 18),
              isDense: true,
              filled: true,
              fillColor: Colors.white,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: HelmPalette.borderLight),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: HelmPalette.borderLight),
              ),
            ),
            style: const TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 10),

          // ── Filtre statut ──
          HrFilterRow(
            label: 'STATUT',
            selectedId: _statusFilter,
            onSelect: (String id) =>
                setState(() => _statusFilter = id.isEmpty ? null : id),
            options: const <(String, String)>[
              ('', 'Tous'),
              ('ACTIVE', 'Actifs'),
              ('PENDING_SIGNATURE', 'À signer'),
              ('SUSPENDED', 'Suspendus'),
              ('TERMINATED', 'Sortis'),
            ],
          ),
          const SizedBox(height: 6),

          if (filtered.isEmpty)
            const HrEmptyState(
              message:
                  'Aucun collaborateur trouvé — créez les dossiers du personnel '
                  'depuis le module RH du web (Collaborateurs → Nouveau).',
              icon: Icons.people_outline,
            )
          else
            ...filtered.map(_StaffTile.new),
        ],
      ),
    );
  }
}

class _StaffTile extends StatelessWidget {
  const _StaffTile(this.staff);

  final HrStaff staff;

  IconData get _roleIcon {
    switch (staff.roleType.toUpperCase()) {
      case 'TEACHER':
        return Icons.school_outlined;
      case 'ADMIN':
      case 'ADMINISTRATIF':
        return Icons.badge_outlined;
      case 'SUPPORT':
        return Icons.cleaning_services_outlined;
      default:
        return Icons.person_outline;
    }
  }

  @override
  Widget build(BuildContext context) {
    final Map<String, ({String label, Color bg, Color fg})> badges =
        kStaffStatusBadges;
    final ({String label, Color bg, Color fg}) b =
        badges[staff.status] ??
            (label: staff.status, bg: const Color(0xFFF1F5F9), fg: const Color(0xFF475569));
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
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: HelmPalette.navySite.withValues(alpha: 0.07),
              shape: BoxShape.circle,
            ),
            child: Icon(_roleIcon, size: 16, color: HelmPalette.navySite),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  staff.fullName.isEmpty ? 'Collaborateur' : staff.fullName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  [
                    staff.position,
                    staff.department,
                    staff.employeeNumber,
                  ].where((String? v) => v != null && v.isNotEmpty).join(' · '),
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                  overflow: TextOverflow.ellipsis,
                ),
                if (staff.statutContractuel != null &&
                    staff.statutContractuel!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      'Statut : ${staff.statutContractuel}',
                      style: TextStyle(
                        fontSize: 9,
                        color: HelmPalette.graphite500.withValues(alpha: 0.9),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          HrStatusBadge(label: b.label, bg: b.bg, fg: b.fg),
        ],
      ),
    );
  }
}
