import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../settings/settings_tabs_business.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Administration » (UnifiedAdministrationWorkspace web).
//   • GET    /hr/staff?includePromoter=true   — la fiche du PROMOTEUR est
//                                              AUTO-CRÉÉE côté serveur si absente
//   • GET    /hr/staff/promoter-status        — état de la fiche promoteur
//   • POST   /hr/staff/toggle-promoter        — activer / désactiver
//   • GET    /staff-admin-assignments         — affectations administratives
//   • POST   /staff-admin-assignments         — affecter un poste + niveau
//   • PUT    /staff-admin-assignments/:id     — modifier / désactiver
//   • DELETE /staff-admin-assignments/:id     — supprimer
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
  List<HrStaff> _staff = const <HrStaff>[];
  HrPromoterStatus? _promoter;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool ensurePromoter = false}) async {
    setState(() => _loading = true);
    try {
      final String? tenantId = hrTenantId(ref);
      final String? yearId = hrAcademicYearId(ref);
      if (tenantId == null || tenantId.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      _repo ??= HrRepository(ref.read(apiClientProvider).dio);
      // includePromoter=true → le serveur crée la fiche promoteur si absente
      // (même comportement que le web RH > Administration).
      final List<HrStaff> staff = ensurePromoter
          ? await _repo!.staffWithPromoter(tenantId)
          : await _repo!.staff(tenantId);
      final HrPromoterStatus? promoter = await _repo!.promoterStatus(tenantId);
      final List<HrAdminAssignment> rows = yearId == null || yearId.isEmpty
          ? const <HrAdminAssignment>[]
          : await _repo!.adminAssignments(yearId);
      if (!mounted) return;
      setState(() {
        _staff = staff;
        _promoter = promoter;
        _assignments = rows;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  // ── « Créer ma fiche » — déclenche l'auto-création côté serveur ──
  Future<void> _ensurePromoterFiche() async {
    setState(() => _busy = true);
    try {
      await _load(ensurePromoter: true);
      if (mounted) {
        hrToast(
          context,
          (_promoter?.exists ?? false)
              ? 'Votre fiche promoteur est prête.'
              : 'Aucun compte promoteur détecté — connectez-vous avec le compte '
                  'promoteur de l\u2019établissement.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Bascule visibilité promoteur (POST toggle-promoter) ──
  Future<void> _togglePromoter(bool active) async {
    final bool ok = await hrConfirm(
      context,
      title: active ? 'Réactiver ma fiche' : 'Désactiver ma fiche',
      message: active
          ? 'La fiche du promoteur redevient visible dans toutes les listes RH.'
          : 'La fiche du promoteur sera masquée de toutes les listes RH '
              '(elle reste conservée).',
      confirmLabel: active ? 'Réactiver' : 'Désactiver',
      danger: !active,
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await _repo!.togglePromoter(active);
      if (mounted) hrToast(context, active ? 'Fiche réactivée.' : 'Fiche désactivée.');
      await _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors de la bascule.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Affectations administratives ──
  Future<void> _openAssignmentSheet({HrAdminAssignment? assignment}) async {
    final String? yearId = hrAcademicYearId(ref);
    await hrShowSheet(
      context,
      builder: (_) => _AssignmentFormSheet(
        staff: _staff,
        assignment: assignment,
        yearId: yearId,
        onSubmit: (Map<String, dynamic> payload) async {
          if (assignment == null) {
            await _repo!.createAdminAssignment(payload);
            if (mounted) hrToast(context, 'Affectation créée.');
          } else {
            await _repo!.updateAdminAssignment(assignment.id, payload);
            if (mounted) hrToast(context, 'Affectation mise à jour.');
          }
          if (mounted) Navigator.of(context).pop();
          _load();
        },
      ),
    );
  }

  Future<void> _deleteAssignment(HrAdminAssignment a) async {
    final bool ok = await hrConfirm(
      context,
      title: 'Supprimer l\u2019affectation',
      message: '${kAdminRoleLabels[a.adminRole.toUpperCase()] ?? a.adminRole} '
          '(${a.staffName ?? 'non affecté'}) sera retiré pour ce niveau.',
      confirmLabel: 'Supprimer',
      danger: true,
    );
    if (!ok) return;
    try {
      await _repo!.deleteAdminAssignment(a.id);
      if (mounted) hrToast(context, 'Affectation supprimée.');
      _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors de la suppression.', error: true);
    }
  }

  Future<void> _toggleAssignmentActive(HrAdminAssignment a) async {
    setState(() => _busy = true);
    try {
      await _repo!.updateAdminAssignment(a.id, <String, dynamic>{'isActive': !a.isActive});
      if (mounted) {
        hrToast(context, a.isActive ? 'Affectation désactivée.' : 'Affectation réactivée.');
      }
      await _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors de la bascule.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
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
      onRefresh: () => _load(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Fiche du promoteur (statut + actions) ──
          FadeSlideIn(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: (_promoter?.exists ?? false)
                      ? HelmPalette.navySite.withValues(alpha: 0.18)
                      : HelmPalette.borderLight,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: HelmPalette.goldSite.withValues(alpha: 0.15),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.star_outline,
                            size: 16, color: HelmPalette.navySite),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          'Ma fiche (promoteur)',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite900,
                          ),
                        ),
                      ),
                      if (_promoter?.exists ?? false)
                        HrStatusBadge(
                          label: (_promoter!.active) ? 'Active' : 'Désactivée',
                          bg: _promoter!.active
                              ? kStaffStatusBadges['ACTIVE']!.bg
                              : kStaffStatusBadges['INACTIVE']!.bg,
                          fg: _promoter!.active
                              ? kStaffStatusBadges['ACTIVE']!.fg
                              : kStaffStatusBadges['INACTIVE']!.fg,
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    (_promoter?.exists ?? false)
                        ? 'Fiche : ${_promoter!.promoterName ?? '—'} — elle alimente les '
                            'cachets et signatures officiels des documents.'
                        : 'Aucune fiche promoteur — le serveur la crée '
                            'automatiquement à partir de votre compte.',
                    style: const TextStyle(
                      fontSize: 10.5,
                      color: HelmPalette.graphite500,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      if (!(_promoter?.exists ?? false))
                        HrActionChip(
                          label: 'Créer ma fiche',
                          icon: Icons.badge_outlined,
                          onTap: _busy ? () {} : _ensurePromoterFiche,
                        )
                      else ...<Widget>[
                        if (!(_promoter!.active))
                          HrActionChip(
                            label: 'Réactiver ma fiche',
                            icon: Icons.restore_outlined,
                            onTap: _busy ? () {} : () => _togglePromoter(true),
                          )
                        else
                          HrActionChip(
                            label: 'Désactiver ma fiche',
                            icon: Icons.archive_outlined,
                            danger: true,
                            onTap: _busy ? () {} : () => _togglePromoter(false),
                          ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // ⭐ 2026-12-09 — ZONE DE SIGNATURE DU DIRECTEUR CONNECTÉ (parité
          //    web UnifiedAdministrationWorkspace) : la zone « Ma signature de
          //    direction » apparaît ICI dès que le compte est directeur affecté
          //    (RH → Administration) — correctif « Aucun individu n'a été
          //    trouvé pour votre compte / zone absente ». Même endpoint que le
          //    web (/hr/director-signature) ; la section affiche elle-même le
          //    bandeau explicatif si aucun poste de direction n'est résolu.
          HrSectionHeader(title: 'Ma signature de direction'),
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              'Dessinez UNE FOIS votre signature : elle est apposée '
              'automatiquement sur les bulletins des niveaux qui vous sont '
              'affectés ci-dessous.',
              style: const TextStyle(
                fontSize: 10.5,
                color: HelmPalette.graphite500,
                height: 1.45,
              ),
            ),
          ),
          const DirectorSignatureSection(hideWhenNotAllowed: false),
          const SizedBox(height: 14),

          HrSectionHeader(
            title: 'Affectations administratives',
            trailing: Text(
              '${_assignments.length} affectation(s)',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              'Qui occupe quel poste pour quel niveau — cette configuration '
              'alimente les cachets nominatifs et les signatures appliquées '
              'automatiquement aux bulletins, reçus de paiement et registres.',
              style: const TextStyle(
                fontSize: 10.5,
                color: HelmPalette.graphite500,
                height: 1.45,
              ),
            ),
          ),

          FadeSlideIn(
            child: GradientButton(
              label: 'Affecter un poste administratif',
              icon: Icons.admin_panel_settings_outlined,
              height: 44,
              onPressed: () => _openAssignmentSheet(),
            ),
          ),
          const SizedBox(height: 12),

          if (_assignments.isEmpty)
            const HrEmptyState(
              message:
                  'Aucune affectation administrative pour cette année — '
                  'affectez les postes (directeur, comptable, secrétaire…) '
                  'avec « Affecter un poste administratif ».',
              icon: Icons.badge_outlined,
            )
          else
            for (int i = 0; i < _assignments.length; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 40) % 400),
                child: _AssignmentTile(
                  _assignments[i],
                  busy: _busy,
                  onEdit: () => _openAssignmentSheet(assignment: _assignments[i]),
                  onToggle: () => _toggleAssignmentActive(_assignments[i]),
                  onDelete: () => _deleteAssignment(_assignments[i]),
                ),
              ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile affectation (modifier / activer-désactiver / supprimer).
// ─────────────────────────────────────────────────────────────────────────────
class _AssignmentTile extends StatelessWidget {
  const _AssignmentTile({
    required this.a,
    required this.busy,
    required this.onEdit,
    required this.onToggle,
    required this.onDelete,
  });

  final HrAdminAssignment a;
  final bool busy;
  final VoidCallback onEdit;
  final VoidCallback onToggle;
  final VoidCallback onDelete;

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
        crossAxisAlignment: CrossAxisAlignment.start,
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
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    HrActionChip(
                        label: 'Modifier',
                        icon: Icons.edit_outlined,
                        onTap: busy ? () {} : onEdit),
                    HrActionChip(
                      label: a.isActive ? 'Désactiver' : 'Réactiver',
                      icon: a.isActive
                          ? Icons.archive_outlined
                          : Icons.restore_outlined,
                      danger: a.isActive,
                      onTap: busy ? () {} : onToggle,
                    ),
                    HrActionChip(
                        label: 'Supprimer',
                        icon: Icons.delete_outline,
                        danger: true,
                        onTap: busy ? () {} : onDelete),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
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

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « affectation administrative » (POST/PUT staff-admin-assignments).
// ─────────────────────────────────────────────────────────────────────────────
class _AssignmentFormSheet extends StatefulWidget {
  const _AssignmentFormSheet({
    required this.staff,
    required this.yearId,
    required this.onSubmit,
    this.assignment,
  });

  final List<HrStaff> staff;
  final String? yearId;
  final HrAdminAssignment? assignment;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_AssignmentFormSheet> createState() => _AssignmentFormSheetState();
}

class _AssignmentFormSheetState extends State<_AssignmentFormSheet> {
  late String _role =
      widget.assignment == null ? 'DIRECTEUR' : widget.assignment!.adminRole;
  // ⭐ 2026-12-09 — ISOLATION DES DONNÉES : plus de défaut « ALL » — le défaut
  //    « Tous les niveaux » créait des affectations administratives ALL qui
  //    ouvraient le périmètre de données (élève/finance/pédagogie/examens) à
  //    TOUS les niveaux — fuite rapportée (secrétaire comptable du secondaire
  //    voyant les classes primaire/maternel). Le niveau doit être choisi
  //    explicitement (deuxième option du formulaire, pas un défaut caché).
  late String _level = widget.assignment == null
      ? 'SEC'
      : widget.assignment!.schoolLevelCode;
  String? _staffId;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // La fiche du promoteur figure aussi dans la liste (le web l'auto-crée).
    for (final HrStaff s in widget.staff) {
      if (s.roleType.toUpperCase() == 'PROMOTEUR') {
        _staffId ??= s.id;
        break;
      }
    }
  }

  Future<void> _submit() async {
    if (widget.assignment == null && (_staffId == null || _staffId!.isEmpty)) {
      setState(() => _error = 'Sélectionnez le collaborateur à affecter.');
      return;
    }
    if (widget.yearId == null || widget.yearId!.isEmpty) {
      setState(() => _error =
          'Aucune année académique active — sélectionnez votre établissement.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (widget.assignment == null) {
        await widget.onSubmit(<String, dynamic>{
          'staffId': _staffId,
          'adminRole': _role,
          'schoolLevelCode': _level,
          'academicYearId': widget.yearId,
        });
      } else {
        await widget.onSubmit(<String, dynamic>{
          'adminRole': _role,
          'schoolLevelCode': _level,
          'academicYearId': widget.yearId,
        });
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur lors de l\u2019enregistrement de l\u2019affectation.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: widget.assignment == null
          ? 'Affecter un poste administratif'
          : 'Modifier l\u2019affectation',
      subtitle: 'Poste + niveau — base des cachets et signatures officiels',
      submitLabel: widget.assignment == null ? 'Affecter' : 'Enregistrer',
      submitIcon: Icons.admin_panel_settings_outlined,
      loading: _loading,
      onSubmit: _submit,
      children: <Widget>[
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(_error!,
                style: const TextStyle(
                    fontSize: 11.5,
                    color: HelmPalette.crimson600,
                    fontWeight: FontWeight.w700)),
          ),
        if (widget.assignment == null)
          HrSelectField(
            label: 'Collaborateur',
            value: _staffId,
            options: widget.staff
                .map((HrStaff s) => (
                      s.id,
                      '${s.fullName.isEmpty ? 'Collaborateur' : s.fullName}'
                      '${s.roleType.toUpperCase() == 'PROMOTEUR' ? ' (promoteur)' : ''}'
                    ))
                .toList(),
            onChanged: (String? v) => setState(() => _staffId = v),
          ),
        HrSelectField(
          label: 'Poste administratif',
          value: _role,
          options: kAdminRoleLabels.entries
              .map((MapEntry<String, String> e) => (e.key, e.value))
              .toList(),
          onChanged: (String? v) => setState(() => _role = v ?? 'DIRECTEUR'),
        ),
        HrSelectField(
          label: 'Niveau administré',
          value: _level,
          options: kLevelCodeLabels.entries
              .map((MapEntry<String, String> e) => (e.key, e.value))
              .toList(),
          onChanged: (String? v) => setState(() => _level = v ?? 'SEC'),
        ),
        if (widget.assignment == null && _level == 'ALL')
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '« Tous les niveaux » ouvre le périmètre de données (élèves, '
              'finances, pédagogie, examens) de TOUTE l\'école à ce poste — '
              'à n\'utiliser que pour un directeur général.',
              style: TextStyle(
                fontSize: 10,
                color: HelmPalette.amber.withValues(alpha: 0.95),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
      ],
    );
  }
}
