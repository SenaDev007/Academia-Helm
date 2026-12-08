import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Administration » (UnifiedAdministrationWorkspace web).
// Affectations administratives (staff_admin_assignments) : qui dirige /
// gère quel niveau — la base des cachets nominatifs et des signatures
// officielles (bulletins, reçus, registre d'appel).
//   • GET /staff-admin-assignments?academicYearId=
// ═══════════════════════════════════════════════════════════════════════════

const Map<String, IconData> _roleIcons = <String, IconData>{
  'DIRECTEUR': Icons.admin_panel_settings_outlined,
  'DIRECTEUR_ADJOINT': Icons.shield_outlined,
  'DIRECTEUR_GENERAL': Icons.admin_panel_settings,
  'PROVISEUR': Icons.school,
  'SECRETAIRE': Icons.description_outlined,
  'SECRETAIRE_COMPTABLE': Icons.calculate_outlined,
  'COMPTABLE': Icons.account_balance_wallet_outlined,
  'SURVEILLANT': Icons.visibility_outlined,
  'CENSEUR': Icons.clipboard_check_outlined,
  'ECONOME': Icons.savings_outlined,
  'INTENDANT': Icons.inventory_2_outlined,
  'PROMOTEUR': Icons.star_outline,
};

class HrAdministrationTab extends ConsumerStatefulWidget {
  const HrAdministrationTab({super.key});

  @override
  ConsumerState<HrAdministrationTab> createState() => _HrAdministrationTabState();
}

class _HrAdministrationTabState extends ConsumerState<HrAdministrationTab> {
  HrRepository? _repo;
  bool _loading = true;
  List<HrAdminAssignment> _assignments = const <HrAdminAssignment>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? yearId = hrAcademicYearId(ref);
      if (yearId == null || yearId.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      _repo ??= HrRepository(ref.read(apiClientProvider).dio);
      final List<HrAdminAssignment> rows =
          await _repo!.adminAssignments(yearId);
      if (!mounted) return;
      setState(() {
        _assignments = rows;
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
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          HrSectionHeader(
            title: 'Affectations administratives',
            trailing: Text(
              '${_assignments.length} affectation(s)',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(bottom: 10),
            child: Text(
              'Qui occupe quel poste pour quel niveau — cette configuration '
              'alimente les cachets nominatifs et les signatures appliquées '
              'automatiquement aux bulletins, reçus de paiement et registres.',
              style: TextStyle(
                fontSize: 10.5,
                color: HelmPalette.graphite500,
                height: 1.45,
              ),
            ),
          ),
          if (_assignments.isEmpty)
            const HrEmptyState(
              message:
                  'Aucune affectation administrative pour cette année — '
                  'paramétrez les postes (directeur, comptable, secrétaire…) '
                  'depuis le module RH > Administration du web.',
              icon: Icons.badge_outlined,
            )
          else
            ..._assignments.map(_AssignmentTile.new),
        ],
      ),
    );
  }
}

class _AssignmentTile extends StatelessWidget {
  const _AssignmentTile(this.a);

  final HrAdminAssignment a;

  @override
  Widget build(BuildContext context) {
    final String roleKey = a.adminRole.toUpperCase();
    final String roleLabel = kAdminRoleLabels[roleKey] ?? a.adminRole;
    final String levelLabel =
        kLevelCodeLabels[a.schoolLevelCode.toUpperCase()] ?? a.schoolLevelCode;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: a.isActive
              ? HelmPalette.borderLight
              : HelmPalette.borderLight.withValues(alpha: 0.6),
        ),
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
            child: Icon(_roleIcons[roleKey] ?? Icons.badge_outlined,
                size: 15, color: HelmPalette.navySite),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  roleLabel,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  '${a.staffName ?? 'Non affecté'} · $levelLabel',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          if (a.isActive)
            const HrStatusBadge(
                label: 'Actif',
                bg: Color(0xFFDCFCE7),
                fg: Color(0xFF166534))
          else
            const HrStatusBadge(
                label: 'Inactif',
                bg: Color(0xFFF1F5F9),
                fg: Color(0xFF475569)),
        ],
      ),
    );
  }
}
