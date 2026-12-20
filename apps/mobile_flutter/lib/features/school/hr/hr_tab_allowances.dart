import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Indemnités » (AllowancesWorkspace web).
//   • POST   /hr/allowances/types         — nouveau type d'indemnité
//   • PUT    /hr/allowances/types/:id     — édition
//   • DELETE /hr/allowances/types/:id     — suppression
//   • POST   /hr/allowances/assignments   — affectation à un collaborateur
//   • PUT    /hr/allowances/assignments/:id — ajustement du montant
//   • DELETE /hr/allowances/assignments/:id — retrait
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
  List<HrStaff> _staff = const <HrStaff>[];

  // ⭐ Séparation par niveau (miroir web level-separation.tsx) — Maternelle &
  //    Primaire vs Secondaire. Chargés une fois, non bloquants.
  //    Particularité : HrAllowance ne porte pas staffId — la catégorie est
  //    résolue par nom complet (repli : Maternelle/Primaire, règle web).
  bool _levelsEnabled = false;
  Map<String, HrLevelCategory> _staffCategoryByName =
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
      final List<Map<String, dynamic>> types =
          await _repo!.allowanceTypes(tenantId);
      final List<HrAllowance> assignments =
          await _repo!.allowanceAssignments(tenantId);
      final List<HrStaff> staff = await _repo!.staff(tenantId, status: 'ACTIVE');
      if (!mounted) return;
      setState(() {
        _types = types;
        _assignments = assignments;
        _staff = staff;
        _loading = false;
      });
      // ⭐ Séparation par niveau — catégories par collaborateur (non bloquant,
      //    miroir web level-separation.tsx ; sans niveau → Maternelle/Primaire).
      //    Amorçage instantané depuis les actifs déjà chargés.
      final Map<String, HrLevelCategory> byName = <String, HrLevelCategory>{};
      for (final HrStaff s in staff) {
        if (s.fullName.isNotEmpty) byName[s.fullName] = hrStaffCategoryOf(s);
      }
      _staffCategoryByName = byName;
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
  /// les actifs alors que des affectations peuvent référencer un collaborateur
  /// sorti. Même clé que la résolution : le nom complet.
  Future<void> _loadStaffCategories() async {
    final String? tenantId = hrTenantId(ref);
    if (tenantId == null || tenantId.isEmpty || _repo == null) return;
    try {
      final List<HrStaff> staffList = await _repo!.staff(tenantId);
      if (!mounted) return;
      final Map<String, HrLevelCategory> byName = <String, HrLevelCategory>{};
      for (final HrStaff s in staffList) {
        if (s.fullName.isNotEmpty) byName[s.fullName] = hrStaffCategoryOf(s);
      }
      setState(() => _staffCategoryByName = byName);
    } catch (_) {
      // Repli : la carte des actifs reste en place (non bloquant).
    }
  }

  // ── Séparation par niveau (miroir web level-separation.tsx) ──
  HrLevelCategory _catForName(String? staffName) => staffName == null
      ? HrLevelCategory.maternelPrimaire
      : (_staffCategoryByName[staffName] ?? HrLevelCategory.maternelPrimaire);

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

  // ── Type d'indemnité : création / édition ──
  Future<void> _openTypeSheet({Map<String, dynamic>? type}) async {
    await hrShowSheet(
      context,
      builder: (_) => _TypeFormSheet(
        type: type,
        onSubmit: (Map<String, dynamic> payload) async {
          if (type == null) {
            await _repo!.createAllowanceType(payload);
            if (mounted) hrToast(context, 'Type d\'indemnité créé.');
          } else {
            await _repo!.updateAllowanceType('${type['id']}', payload);
            if (mounted) hrToast(context, 'Type d\'indemnité mis à jour.');
          }
          if (mounted) Navigator.of(context).pop();
          _load();
        },
      ),
    );
  }

  Future<void> _deleteType(Map<String, dynamic> type) async {
    final bool ok = await hrConfirm(
      context,
      title: 'Supprimer le type',
      message: 'Le type « ${type['name'] ?? type['code'] ?? 'Indemnité'} » sera '
          'supprimé du catalogue.',
      confirmLabel: 'Supprimer',
      danger: true,
    );
    if (!ok) return;
    try {
      await _repo!.deleteAllowanceType('${type['id']}');
      if (mounted) hrToast(context, 'Type supprimé.');
      _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors de la suppression.', error: true);
    }
  }

  // ── Affectation : création / édition ──
  Future<void> _openAssignmentSheet({HrAllowance? assignment}) async {
    await hrShowSheet(
      context,
      builder: (_) => _AssignmentFormSheet(
        staff: _staff,
        types: _types,
        assignment: assignment,
        yearId: hrAcademicYearId(ref),
        onSubmit: (Map<String, dynamic> payload) async {
          if (assignment == null) {
            await _repo!.assignAllowance(payload);
            if (mounted) hrToast(context, 'Indemnité affectée.');
          } else {
            await _repo!.updateAllowanceAssignment(assignment.id, payload);
            if (mounted) hrToast(context, 'Affectation mise à jour.');
          }
          if (mounted) Navigator.of(context).pop();
          _load();
        },
      ),
    );
  }

  Future<void> _deleteAssignment(HrAllowance a) async {
    final bool ok = await hrConfirm(
      context,
      title: 'Retirer l\'indemnité',
      message: 'L\'indemnité ${a.typeName ?? ''} de ${a.staffName ?? 'ce '
          'collaborateur'} sera retirée (elle ne sera plus payée).',
      confirmLabel: 'Retirer',
      danger: true,
    );
    if (!ok) return;
    try {
      await _repo!.deleteAllowanceAssignment(a.id);
      if (mounted) hrToast(context, 'Affectation retirée.');
      _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors du retrait.', error: true);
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
                  fg: HelmPalette.navy700,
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

          // ── Actions CRUD ──
          FadeSlideIn(
            child: Row(
              children: <Widget>[
                Expanded(
                  child: GradientButton(
                    label: 'Affecter une indemnité',
                    icon: Icons.person_add_alt_1,
                    height: 44,
                    onPressed: _openAssignmentSheet,
                  ),
                ),
                const SizedBox(width: 8),
                _OutlinedAction(
                  label: 'Nouveau type',
                  icon: Icons.add_circle_outline,
                  onTap: () => _openTypeSheet(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // ── Catalogue des types ──
          HrSectionHeader(title: 'Catalogue des indemnités'),
          if (_types.isEmpty)
            const HrEmptyState(
              message: 'Aucun type d\u2019indemnité défini (transport, logement, '
                  'prime de rentrée…) — créez-le avec « Nouveau type ».',
              icon: Icons.category_outlined,
            )
          else
            for (int i = 0; i < _types.length && i < 12; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 40) % 400),
                child: _TypeTile(
                  type: _types[i],
                  onEdit: () => _openTypeSheet(type: _types[i]),
                  onDelete: () => _deleteType(_types[i]),
                ),
              ),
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
              message: 'Aucune indemnité affectée à un collaborateur pour l\u2019instant '
                  '— appuyez sur « Affecter une indemnité ».',
              icon: Icons.assignment_outlined,
            )
          else if (_levelsEnabled)
            ..._levelSplitSections<HrAllowance>(
              // Liste FINALE (plafond de 50 conservé) — la séparation s'applique
              // après le plafond, comme au rendu plat.
              _assignments.take(50).toList(),
              (HrAllowance a) => _catForName(a.staffName),
              (HrAllowance a, int i) => FadeSlideIn(
                delay: Duration(milliseconds: (i * 40) % 400),
                child: _AssignmentTile(
                  a: a,
                  onEdit: () => _openAssignmentSheet(assignment: a),
                  onDelete: () => _deleteAssignment(a),
                ),
              ),
            )
          else
            for (int i = 0; i < _assignments.length && i < 50; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 40) % 400),
                child: _AssignmentTile(
                  a: _assignments[i],
                  onEdit: () => _openAssignmentSheet(assignment: _assignments[i]),
                  onDelete: () => _deleteAssignment(_assignments[i]),
                ),
              ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bouton contour (actions secondaires).
// ─────────────────────────────────────────────────────────────────────────────
class _OutlinedAction extends StatelessWidget {
  const _OutlinedAction({required this.label, required this.icon, required this.onTap});

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.35)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 16, color: HelmPalette.navySite),
              const SizedBox(width: 6),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navySite,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile type d'indemnité (édition + suppression).
// ─────────────────────────────────────────────────────────────────────────────
class _TypeTile extends StatelessWidget {
  const _TypeTile({required this.type, required this.onEdit, required this.onDelete});

  final Map<String, dynamic> type;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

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
                size: 15, color: HelmPalette.navy700),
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
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(
                hrMoney(amount is num ? amount : num.tryParse('$amount') ?? 0),
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite900,
                ),
              ),
            ),
          HrActionChip(label: 'Modifier', icon: Icons.edit_outlined, onTap: onEdit),
          const SizedBox(width: 6),
          HrActionChip(
              label: 'Supprimer',
              icon: Icons.delete_outline,
              danger: true,
              onTap: onDelete),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile affectation (ajustement + retrait).
// ─────────────────────────────────────────────────────────────────────────────
class _AssignmentTile extends StatelessWidget {
  const _AssignmentTile({required this.a, required this.onEdit, required this.onDelete});

  final HrAllowance a;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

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
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              hrMoney(a.amount),
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: HelmPalette.graphite900,
              ),
            ),
          ),
          HrActionChip(label: 'Ajuster', icon: Icons.tune_outlined, onTap: onEdit),
          const SizedBox(width: 6),
          HrActionChip(
              label: 'Retirer',
              icon: Icons.remove_circle_outline,
              danger: true,
              onTap: onDelete),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « type d'indemnité » (Create/UpdateAllowanceTypeDto).
// ─────────────────────────────────────────────────────────────────────────────
class _TypeFormSheet extends StatefulWidget {
  const _TypeFormSheet({required this.onSubmit, this.type});

  final Map<String, dynamic>? type;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_TypeFormSheet> createState() => _TypeFormSheetState();
}

class _TypeFormSheetState extends State<_TypeFormSheet> {
  late final TextEditingController _name = TextEditingController(
      text: '${widget.type?['name'] ?? ''}');
  late final TextEditingController _code = TextEditingController(
      text: '${widget.type?['code'] ?? ''}');
  late final TextEditingController _amount = TextEditingController(
      text: widget.type?['defaultAmount'] == null && widget.type?['amount'] == null
          ? ''
          : '${(widget.type?['defaultAmount'] ?? widget.type?['amount'] ?? '')}');
  late bool _taxable = widget.type?['isTaxable'] == true;
  late bool _cnss = widget.type?['isCnss'] == true;
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    if (_name.text.trim().isEmpty || _code.text.trim().isEmpty) {
      setState(() => _error = 'Le nom et le code sont obligatoires.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final num? amount = num.tryParse(_amount.text.replaceAll(RegExp(r'[\s,]'), ''));
    try {
      await widget.onSubmit(<String, dynamic>{
        'name': _name.text.trim(),
        'code': _code.text.trim().toUpperCase(),
        'defaultAmount': amount,
        'isTaxable': _taxable,
        'isCnss': _cnss,
        'isActive': true,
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
          _error = 'Erreur lors de l\'enregistrement.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: widget.type == null ? 'Nouveau type d\u2019indemnité' : 'Modifier le type',
      subtitle: 'Catalogue payé en plus du salaire de base',
      submitLabel: widget.type == null ? 'Créer le type' : 'Enregistrer',
      submitIcon: widget.type == null ? Icons.add_circle_outline : Icons.save_outlined,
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
        HrField(label: 'Nom', controller: _name, hint: 'Ex. : Prime de transport'),
        HrField(label: 'Code', controller: _code, hint: 'Ex. : TRANSPORT'),
        HrField(
            label: 'Montant par défaut (FCFA)',
            controller: _amount,
            keyboardType: TextInputType.number),
        SwitchListTile(
          value: _taxable,
          onChanged: (bool v) => setState(() => _taxable = v),
          activeColor: HelmPalette.navySite,
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Imposable (soumis à l\u2019IST)',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
          ),
        ),
        SwitchListTile(
          value: _cnss,
          onChanged: (bool v) => setState(() => _cnss = v),
          activeColor: HelmPalette.navySite,
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Soumis aux cotisations CNSS',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « affectation d'indemnité » (AssignAllowanceToStaffDto).
// ─────────────────────────────────────────────────────────────────────────────
class _AssignmentFormSheet extends StatefulWidget {
  const _AssignmentFormSheet({
    required this.staff,
    required this.types,
    required this.yearId,
    required this.onSubmit,
    this.assignment,
  });

  final List<HrStaff> staff;
  final List<Map<String, dynamic>> types;
  final String? yearId;
  final HrAllowance? assignment;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_AssignmentFormSheet> createState() => _AssignmentFormSheetState();
}

class _AssignmentFormSheetState extends State<_AssignmentFormSheet> {
  String? _staffId;
  String? _typeId;
  late final TextEditingController _amount = TextEditingController(
      text: widget.assignment == null ? '' : '${widget.assignment!.amount.round()}');
  final TextEditingController _start = TextEditingController(
      text: DateTime.now().toIso8601String().substring(0, 10));
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // Préremplissage du montant depuis le type choisi (comme le web).
    if (widget.assignment == null && widget.types.isNotEmpty) {
      _typeId = '${widget.types.first['id']}';
      final dynamic def =
          widget.types.first['defaultAmount'] ?? widget.types.first['amount'];
      if (def != null && _amount.text.isEmpty) _amount.text = '$def';
    }
  }

  Future<void> _submit() async {
    if (widget.assignment == null && (_staffId == null || _staffId!.isEmpty)) {
      setState(() => _error = 'Sélectionnez le collaborateur.');
      return;
    }
    if (widget.assignment == null && (_typeId == null || _typeId!.isEmpty)) {
      setState(() => _error = 'Sélectionnez le type d\u2019indemnité.');
      return;
    }
    final num? amount = num.tryParse(_amount.text.replaceAll(RegExp(r'[\s,]'), ''));
    if (amount == null || amount <= 0) {
      setState(() => _error = 'Indiquez le montant mensuel.');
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
          'allowanceTypeId': _typeId,
          'amount': amount,
          'startDate': _start.text.trim(),
          'academicYearId': widget.yearId,
        });
      } else {
        await widget.onSubmit(<String, dynamic>{'amount': amount});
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
          _error = 'Erreur lors de l\'affectation.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: widget.assignment == null
          ? 'Affecter une indemnité'
          : 'Ajuster le montant',
      subtitle: widget.assignment == null
          ? '${widget.assignment?.staffName ?? 'Nouvelle affectation mensuelle'}'
          : '${widget.assignment!.staffName ?? 'Collaborateur'} · ${widget.assignment!.typeName ?? 'Indemnité'}',
      submitLabel: widget.assignment == null ? 'Affecter' : 'Enregistrer',
      submitIcon: widget.assignment == null ? Icons.person_add_alt_1 : Icons.save_outlined,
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
        if (widget.assignment == null) ...<Widget>[
          HrSelectField(
            label: 'Collaborateur',
            value: _staffId,
            options: widget.staff
                .map((HrStaff s) => (s.id, s.fullName.isEmpty ? 'Collaborateur' : s.fullName))
                .toList(),
            onChanged: (String? v) => setState(() => _staffId = v),
          ),
          HrSelectField(
            label: 'Type d\u2019indemnité',
            value: _typeId,
            options: widget.types
                .map((Map<String, dynamic> t) => (
                      '${t['id']}',
                      '${t['name'] ?? t['code'] ?? 'Indemnité'}'
                    ))
                .toList(),
            onChanged: (String? v) {
              setState(() {
                _typeId = v;
                for (final Map<String, dynamic> t in widget.types) {
                  if ('${t['id']}' == v) {
                    final dynamic def =
                        t['defaultAmount'] ?? t['amount'];
                    if (def != null) _amount.text = '$def';
                    break;
                  }
                }
              });
            },
          ),
          HrDateField(label: 'À compter du', controller: _start),
        ],
        HrField(
          label: 'Montant mensuel (FCFA)',
          controller: _amount,
          keyboardType: TextInputType.number,
        ),
      ],
    );
  }
}
