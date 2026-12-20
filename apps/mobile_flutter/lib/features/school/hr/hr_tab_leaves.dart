import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Congés & Absences » (LeavesWorkspace web).
//   • GET    /hr/leaves/requests?tenantId=&status=
//   • POST   /hr/leaves/requests              — demande pour un collaborateur
//   • PUT    /hr/leaves/requests/:id/process  — approuver / refuser (motif)
//   • DELETE /hr/leaves/requests/:id          — annulation d'une demande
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
  'ABSENCE': 'Absence justifiée',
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
  List<HrStaff> _staff = const <HrStaff>[];
  String? _statusFilter;

  // ⭐ Séparation par niveau (miroir web level-separation.tsx) — Maternelle &
  //    Primaire vs Secondaire. Chargés une fois, non bloquants.
  bool _levelsEnabled = false;
  Map<String, HrLevelCategory> _staffCategoryById =
      const <String, HrLevelCategory>{};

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
      final List<HrStaff> staff = await _repo!.staff(tenantId, status: 'ACTIVE');
      if (!mounted) return;
      setState(() {
        _leaves = leaves;
        _staff = staff;
        _loading = false;
      });
      // ⭐ Séparation par niveau — carte staffId → catégorie (non bloquant,
      //    miroir web level-separation.tsx ; sans niveau → Maternelle/Primaire).
      //    Amorçage instantané depuis les actifs déjà chargés.
      final Map<String, HrLevelCategory> categories =
          <String, HrLevelCategory>{};
      for (final HrStaff s in staff) {
        if (s.id.isNotEmpty) categories[s.id] = hrStaffCategoryOf(s);
      }
      _staffCategoryById = categories;
      hrLoadEnabledLevelCodes(ref.read(apiClientProvider).dio).then((List<String> codes) {
        if (!mounted) return;
        setState(() => _levelsEnabled = hrSecondaryLevelEnabled(codes));
        if (_levelsEnabled) _loadStaffCategories();
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Catégories complètes (tous statuts) — l'annuaire ci-dessus ne charge que
  /// les actifs alors que l'historique peut référencer un collaborateur sorti.
  Future<void> _loadStaffCategories() async {
    final String? tenantId = hrTenantId(ref);
    if (tenantId == null || tenantId.isEmpty || _repo == null) return;
    try {
      final List<HrStaff> staffList = await _repo!.staff(tenantId);
      if (!mounted) return;
      final Map<String, HrLevelCategory> map = <String, HrLevelCategory>{};
      for (final HrStaff s in staffList) {
        if (s.id.isNotEmpty) map[s.id] = hrStaffCategoryOf(s);
      }
      setState(() => _staffCategoryById = map);
    } catch (_) {
      // Repli : la carte des actifs reste en place (non bloquant).
    }
  }

  // ── Séparation par niveau (miroir web level-separation.tsx) ──
  HrLevelCategory _catFor(String? staffId) => staffId == null
      ? HrLevelCategory.maternelPrimaire
      : (_staffCategoryById[staffId] ?? HrLevelCategory.maternelPrimaire);

  /// Sections « Personnel Maternelle / Primaire » puis « Personnel du
  /// Secondaire » — en-tête omis si le groupe est vide ; les tuiles restent
  /// strictement identiques au rendu plat.
  List<Widget> _levelSplitSections<T>(
    List<T> items,
    HrLevelCategory Function(T item) categoryOf,
    Widget Function(T item, int index) tileOf,
  ) {
    final ({List<T> maternelPrimaire, List<T> secondaire}) group =
        hrSplitByLevel<T>(items, categoryOf);
    return <Widget>[
      if (group.maternelPrimaire.isNotEmpty) ...<Widget>[
        HrLevelSectionHeader(
          category: HrLevelCategory.maternelPrimaire,
          count: group.maternelPrimaire.length,
        ),
        for (int i = 0; i < group.maternelPrimaire.length; i++)
          tileOf(group.maternelPrimaire[i], i),
      ],
      if (group.secondaire.isNotEmpty) ...<Widget>[
        HrLevelSectionHeader(
          category: HrLevelCategory.secondaire,
          count: group.secondaire.length,
        ),
        for (int i = 0; i < group.secondaire.length; i++)
          tileOf(group.secondaire[i], i),
      ],
    ];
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

  // ── Nouvelle demande de congé ──
  Future<void> _openCreateSheet() async {
    final String? tenantId = hrTenantId(ref);
    if (tenantId == null || _repo == null) return;
    await hrShowSheet(
      context,
      builder: (_) => _LeaveFormSheet(
        staff: _staff,
        yearId: hrAcademicYearId(ref),
        onSubmit: (Map<String, dynamic> payload) async {
          await _repo!.createLeaveRequest(payload);
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Demande de congé soumise.');
          _load();
        },
      ),
    );
  }

  // ── Validation / refus ──
  Future<void> _approve(HrLeave leave) async {
    final bool ok = await hrConfirm(
      context,
      title: 'Approuver la demande',
      message: 'Approuver la demande de ${leave.staffName ?? 'ce collaborateur'} '
          '(${_leaveTypeLabels[leave.type.toUpperCase()] ?? leave.type}) ?',
      confirmLabel: 'Approuver',
    );
    if (!ok) return;
    try {
      await _repo!.processLeaveRequest(leave.id, status: 'APPROVED');
      if (mounted) hrToast(context, 'Demande approuvée.');
      _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors du traitement.', error: true);
    }
  }

  Future<void> _reject(HrLeave leave) async {
    await hrShowSheet(
      context,
      builder: (_) => _RejectSheet(
        leave: leave,
        onSubmit: (String reason) async {
          await _repo!.processLeaveRequest(
            leave.id,
            status: 'REJECTED',
            rejectedReason: reason,
          );
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Demande refusée.');
          _load();
        },
      ),
    );
  }

  Future<void> _delete(HrLeave leave) async {
    final bool ok = await hrConfirm(
      context,
      title: 'Annuler la demande',
      message: 'La demande de congé sera supprimée définitivement.',
      confirmLabel: 'Annuler la demande',
      danger: true,
    );
    if (!ok) return;
    try {
      await _repo!.deleteLeaveRequest(leave.id);
      if (mounted) hrToast(context, 'Demande supprimée.');
      _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors de la suppression.', error: true);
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

          // ── Action de création ──
          FadeSlideIn(
            child: GradientButton(
              label: 'Nouvelle demande de congé',
              icon: Icons.event_available,
              height: 44,
              onPressed: _openCreateSheet,
            ),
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
                  'Aucune demande de congé — créez-en une pour un collaborateur '
                  'ou les demandes du portail « Ma Présence & Congés » apparaîtront ici.',
              icon: Icons.event_busy_outlined,
            )
          else if (_levelsEnabled)
            ..._levelSplitSections<HrLeave>(
              filtered,
              (HrLeave l) => _catFor(l.staffId),
              (HrLeave l, int i) => FadeSlideIn(
                delay: Duration(milliseconds: (i * 40) % 400),
                child: _LeaveTile(
                  leave: l,
                  onApprove: () => _approve(l),
                  onReject: () => _reject(l),
                  onDelete: () => _delete(l),
                ),
              ),
            )
          else
            for (int i = 0; i < filtered.length; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 40) % 400),
                child: _LeaveTile(
                  leave: filtered[i],
                  onApprove: () => _approve(filtered[i]),
                  onReject: () => _reject(filtered[i]),
                  onDelete: () => _delete(filtered[i]),
                ),
              ),
        ],
      ),
    );
  }
}

class _LeaveTile extends StatelessWidget {
  const _LeaveTile({
    required this.leave,
    required this.onApprove,
    required this.onReject,
    required this.onDelete,
  });

  final HrLeave leave;
  final VoidCallback onApprove;
  final VoidCallback onReject;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final String typeLabel =
        _leaveTypeLabels[leave.type.toUpperCase()] ?? leave.type;
    final String period =
        '${hrDate(leave.startDate)} → ${hrDate(leave.endDate)}';
    final bool pending = leave.status.toUpperCase() == 'PENDING';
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
                if (pending)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: <Widget>[
                        HrActionChip(
                            label: 'Approuver',
                            icon: Icons.check,
                            onTap: onApprove),
                        HrActionChip(
                            label: 'Refuser',
                            icon: Icons.close,
                            danger: true,
                            onTap: onReject),
                        HrActionChip(
                            label: 'Annuler',
                            icon: Icons.delete_outline,
                            danger: true,
                            onTap: onDelete),
                      ],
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

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « nouvelle demande de congé » (CreateLeaveRequestDto).
// ─────────────────────────────────────────────────────────────────────────────
class _LeaveFormSheet extends StatefulWidget {
  const _LeaveFormSheet({
    required this.staff,
    required this.yearId,
    required this.onSubmit,
  });

  final List<HrStaff> staff;
  final String? yearId;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_LeaveFormSheet> createState() => _LeaveFormSheetState();
}

class _LeaveFormSheetState extends State<_LeaveFormSheet> {
  String? _staffId;
  String _type = 'ANNUAL';
  final TextEditingController _start = TextEditingController(
      text: DateTime.now().toIso8601String().substring(0, 10));
  final TextEditingController _end = TextEditingController(
      text: DateTime.now().toIso8601String().substring(0, 10));
  final TextEditingController _reason = TextEditingController();
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    if (_staffId == null || _staffId!.isEmpty) {
      setState(() => _error = 'Sélectionnez le collaborateur concerné.');
      return;
    }
    final DateTime? start = DateTime.tryParse(_start.text.trim());
    final DateTime? end = DateTime.tryParse(_end.text.trim());
    if (start == null || end == null) {
      setState(() => _error = 'Renseignez les dates de début et de fin.');
      return;
    }
    if (end.isBefore(start)) {
      setState(() => _error = 'La date de fin doit suivre la date de début.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(<String, dynamic>{
        'staffId': _staffId,
        'type': _type,
        'startDate': _start.text.trim(),
        'endDate': _end.text.trim(),
        'reason': _reason.text.trim().isEmpty ? null : _reason.text.trim(),
        'academicYearId': widget.yearId,
      });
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
          _error = 'Erreur lors de la soumission de la demande.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Nouvelle demande de congé',
      subtitle: 'Déposée par la direction pour un collaborateur',
      submitLabel: 'Soumettre la demande',
      submitIcon: Icons.event_available,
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
        HrSelectField(
          label: 'Collaborateur',
          value: _staffId,
          options: widget.staff
              .map((HrStaff s) => (s.id, s.fullName.isEmpty ? 'Collaborateur' : s.fullName))
              .toList(),
          onChanged: (String? v) => setState(() => _staffId = v),
        ),
        HrSelectField(
          label: 'Type de congé',
          value: _type,
          options: const <(String, String)>[
            ('ANNUAL', 'Congé annuel'),
            ('SICK', 'Congé maladie'),
            ('MATERNITY', 'Congé maternité'),
            ('PATERNITY', 'Congé paternité'),
            ('UNPAID', 'Congé sans solde'),
            ('EXCEPTIONAL', 'Autorisation exceptionnelle'),
            ('ABSENCE', 'Absence justifiée'),
          ],
          onChanged: (String? v) => setState(() => _type = v ?? 'ANNUAL'),
        ),
        HrDateField(label: 'Date de début', controller: _start),
        HrDateField(label: 'Date de fin', controller: _end),
        HrField(
          label: 'Motif',
          controller: _reason,
          maxLines: 3,
          hint: 'Justification (facultatif)',
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « refus avec commentaire » (ProcessLeaveRequestDto).
// ─────────────────────────────────────────────────────────────────────────────
class _RejectSheet extends StatefulWidget {
  const _RejectSheet({required this.leave, required this.onSubmit});

  final HrLeave leave;
  final Future<void> Function(String reason) onSubmit;

  @override
  State<_RejectSheet> createState() => _RejectSheetState();
}

class _RejectSheetState extends State<_RejectSheet> {
  final TextEditingController _reason = TextEditingController();
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    if (_reason.text.trim().length < 5) {
      setState(() => _error = 'Indiquez le motif du refus (min. 5 caractères).');
      return;
    }
    setState(() => _loading = true);
    try {
      await widget.onSubmit(_reason.text.trim());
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
          _error = 'Erreur lors du refus de la demande.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Refuser la demande',
      subtitle: '${widget.leave.staffName ?? 'Collaborateur'} — le motif sera notifié',
      submitLabel: 'Confirmer le refus',
      submitIcon: Icons.block_outlined,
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
        HrField(
          label: 'Motif du refus',
          controller: _reason,
          maxLines: 3,
          hint: 'Ex. : période d\'examens, effectif insuffisant…',
        ),
      ],
    );
  }
}
