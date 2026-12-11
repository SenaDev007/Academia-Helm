import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'pedagogy_models2.dart';
import 'pedagogy_repository.dart';
import 'pedagogy_repository2.dart';
import 'pedagogy_shared.dart';
import '../../../core/auth/auth_controller.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Matériel Pédagogique » — réplique 1:1 de
// PedagogicalMaterialsDashboard.tsx (5 sous-onglets web) :
//   1. Inventaire — CRUD matériel + mouvements stock (PURCHASE) + PDF
//   2. Distribution aux enseignants — teachers-by-level + affectations
//   3. Retour — validation/refus des soumissions enseignants (signature)
//   4. Suivi des retours — comparaison reçus/rendus (8 KPIs + statuts)
//   5. Historique — filtres enseignant/classe/statut
//   Endpoints : /pedagogy/pedagogical-materials (CRUD),
//   /pedagogy/material-movements, /pedagogy/teacher-material-assignments,
//   /pedagogy/material-returns/* (pending, validate, reject, comparison,
//   history, PDFs).
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyMaterialsTab extends ConsumerStatefulWidget {
  const PedagogyMaterialsTab({super.key});

  @override
  ConsumerState<PedagogyMaterialsTab> createState() =>
      _PedagogyMaterialsTabState();
}

class _PedagogyMaterialsTabState extends ConsumerState<PedagogyMaterialsTab> {
  PedagogyRepository? _repo;
  PedagogyApi2? _api;
  bool _loading = true;
  bool _busy = false;
  String _subTab = 'inventory';
  String _search = '';
  String _categoryFilter = '';
  String _statusFilter = '';
  String? _historyTeacher;
  String? _historyClass;

  List<PedaMaterialFull> _materials = const <PedaMaterialFull>[];
  List<PedaSchoolLevel> _levels = const <PedaSchoolLevel>[];
  List<PedaTeachersByLevel> _teachersByLevel = const <PedaTeachersByLevel>[];
  List<PedaMaterialAssign> _assignments = const <PedaMaterialAssign>[];
  List<PedaMaterialAssign> _pendingReturns = const <PedaMaterialAssign>[];
  List<PedaReturnComparison> _comparisons = const <PedaReturnComparison>[];
  Map<String, num> _comparisonTotals = const <String, num>{};
  List<PedaMaterialAssign> _history = const <PedaMaterialAssign>[];
  List<PedaClassroom> _classes = const <PedaClassroom>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? yearId = pedaAcademicYearId(ref);
      if (yearId == null || yearId.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      _repo ??= PedagogyRepository(ref.read(apiClientProvider).dio);
      _api ??= PedagogyApi2(ref.read(apiClientProvider).dio);
      final PedagogyApi2 api = _api!;
      final List<dynamic> rest = await Future.wait(<Future<dynamic>>[
        _repo!.pedagogicalMaterials(yearId),
        api.schoolLevels(),
        api.teachersByLevel(yearId),
        api.teacherMaterialAssignments(yearId),
        api.materialReturnsPending(yearId),
        _loadComparison(api, yearId),
        _repo!.classes(yearId),
      ]);
      if (!mounted) return;
      setState(() {
        _materials = rest[0] as List<PedaMaterialFull>;
        _levels = rest[1] as List<PedaSchoolLevel>;
        _teachersByLevel = rest[2] as List<PedaTeachersByLevel>;
        _assignments = rest[3] as List<PedaMaterialAssign>;
        _pendingReturns = rest[4] as List<PedaMaterialAssign>;
        final (List<PedaReturnComparison>, Map<String, num>) cmp =
            rest[5] as (List<PedaReturnComparison>, Map<String, num>);
        _comparisons = cmp.$1;
        _comparisonTotals = cmp.$2;
        _classes = rest[6] as List<PedaClassroom>;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<(List<PedaReturnComparison>, Map<String, num>)> _loadComparison(
      PedagogyApi2 api, String yearId) async {
    try {
      final Map<String, dynamic>? d = await api.returnComparison(yearId);
      final List<Map<String, dynamic>> rows =
          d?['comparisons'] is List ? (d!['comparisons'] as List).whereType<Map<String, dynamic>>().toList() : const <Map<String, dynamic>>[];
      final Map<String, dynamic> totals =
          d?['totals'] is Map<String, dynamic> ? d!['totals'] as Map<String, dynamic> : const <String, dynamic>{};
      return (
        rows.map(PedaReturnComparison.fromJson).toList(),
        totals.map((String k, dynamic v) => MapEntry(k, _numOf(v))),
      );
    } catch (_) {
      return (<PedaReturnComparison>[], <String, num>{});
    }
  }

  num _numOf(dynamic v) => v is num ? v : (num.tryParse('$v') ?? 0);

  Future<void> _loadHistory() async {
    final String? yearId = pedaAcademicYearId(ref);
    if (yearId == null) return;
    setState(() => _busy = true);
    try {
      final List<PedaMaterialAssign> h = await _api!.materialReturnsHistory(
        yearId,
        teacherId: _historyTeacher,
        classId: _historyClass,
      );
      if (!mounted) return;
      setState(() => _history = h);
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
          for (int i = 0; i < 5; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 56, radius: 12),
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
          PedaSubTabBar(
            tabs: const <(String, String)>[
              ('inventory', 'Inventaire'),
              ('distribution', 'Distribution aux enseignants'),
              ('returns', 'Retour'),
              ('tracking', 'Suivi des retours'),
              ('history', 'Historique'),
            ],
            active: _subTab,
            onSelect: (String id) {
              setState(() => _subTab = id);
              if (id == 'history') _loadHistory();
            },
          ),
          const SizedBox(height: 12),
          if (_subTab == 'inventory') _inventoryView(context),
          if (_subTab == 'distribution') _distributionView(context),
          if (_subTab == 'returns') _returnsView(context),
          if (_subTab == 'tracking') _trackingView(context),
          if (_subTab == 'history') _historyView(context),
        ],
      ),
    );
  }

  num get _totalStock => _materials.fold<num>(0, (num n, PedaMaterialFull m) => n + m.stockTotal);
  num get _totalAvailable => _materials.fold<num>(0, (num n, PedaMaterialFull m) => n + m.stockAvailable);

  // ═════════════════════════════════════════════════════════════════════════
  // 1. INVENTAIRE
  // ═════════════════════════════════════════════════════════════════════════
  Widget _inventoryView(BuildContext context) {
    final String q = _search.trim().toLowerCase();
    List<PedaMaterialFull> list = _materials.where((PedaMaterialFull m) {
      final bool okQ = q.isEmpty ||
          (m.name ?? '').toLowerCase().contains(q) ||
          (m.code ?? '').toLowerCase().contains(q);
      final bool okCat = _categoryFilter.isEmpty || m.category == _categoryFilter;
      return okQ && okCat;
    }).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Column(
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Inventaire du matériel pédagogique',
                          style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w900,
                              color: HelmPalette.graphite900),
                        ),
                        Text(
                          '${_materials.length} type(s) · $_totalStock en stock · $_totalAvailable disponible(s)',
                          style: const TextStyle(
                              fontSize: 10.5, color: HelmPalette.graphite500),
                        ),
                      ],
                    ),
                  ),
                  PedaButton(
                    label: 'PDF Inventaire',
                    icon: Icons.picture_as_pdf_outlined,
                    small: true,
                    bg: const Color(0xFF0E9F6E),
                    onPressed: () => _pdf(context, '/pedagogy/material-returns/inventory-pdf',
                        'Inventaire du matériel pédagogique'),
                  ),
                  const SizedBox(width: 6),
                  PedaButton(
                    label: 'Nouveau matériel',
                    icon: Icons.add_rounded,
                    small: true,
                    onPressed: () => _materialModal(context, null),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                onChanged: (String v) => setState(() => _search = v),
                decoration: InputDecoration(
                  hintText: 'Rechercher par nom ou code...',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  isDense: true,
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: HelmPalette.borderLight),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: HelmPalette.borderLight),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              PedaFilterRow(
                label: 'CATÉGORIE',
                options: <(String, String)>[
                  const ('', 'Toutes catégories'),
                  ...kPedaMaterialCategoryLabels.entries
                      .map((MapEntry<String, String> e) => (e.key, e.value) as (String, String)),
                ],
                selectedId: _categoryFilter,
                onSelect: (String id) => setState(() => _categoryFilter = id),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (list.isEmpty)
          const PedaEmptyState(
            message: 'Aucun matériel enregistré — Cliquez sur "Nouveau matériel" '
                'pour commencer l\u2019inventaire.',
            icon: Icons.inventory_2_outlined,
          )
        else
          ...list.map((PedaMaterialFull m) => _materialCard(context, m)),
      ],
    );
  }

  Widget _materialCard(BuildContext context, PedaMaterialFull m) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.inventory_2_outlined,
                    size: 16, color: HelmPalette.navy700),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      m.name ?? 'Matériel',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w900,
                          color: HelmPalette.graphite900),
                    ),
                    if (m.description != null && m.description!.isNotEmpty)
                      Text(
                        m.description!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 9.5, color: HelmPalette.graphite500),
                      ),
                  ],
                ),
              ),
              PedaStatusBadge(
                label: kPedaMaterialCategoryLabels[m.category] ?? m.category,
                bg: const Color(0xFFF5F3FF),
                fg: const Color(0xFF6D28D9),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: <Widget>[
              if (m.code != null)
                PedaStatusBadge(
                  label: m.code!,
                  bg: const Color(0xFFF1F5F9),
                  fg: const Color(0xFF475569),
                ),
              if (m.schoolLevelName != null)
                PedaStatusBadge(
                  label: m.schoolLevelName!,
                  bg: const Color(0xFFEFF6FF),
                  fg: HelmPalette.navy700,
                ),
              if (m.subjectName != null)
                PedaStatusBadge(
                  label: m.subjectName!,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              PedaStatusBadge(
                label: m.isActive ? 'Actif ✓' : 'Inactif ✕',
                bg: m.isActive ? const Color(0xFFDCFCE7) : const Color(0xFFFFE4E6),
                fg: m.isActive ? const Color(0xFF166534) : const Color(0xFF9F1239),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Stock total : ${m.stockTotal.toStringAsFixed(0)} · Dispo. : '
                  '${m.stockAvailable.toStringAsFixed(0)}',
                  style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF047857)),
                ),
              ),
              PedaIconBtn(
                icon: Icons.arrow_upward_rounded,
                tooltip: 'Ajouter du stock',
                color: HelmPalette.navy700,
                bg: const Color(0xFFEFF6FF),
                onPressed: () => _addStockModal(context, m),
              ),
              const SizedBox(width: 6),
              PedaIconBtn(
                icon: Icons.edit_outlined,
                tooltip: 'Modifier',
                onPressed: () => _materialModal(context, m),
              ),
              const SizedBox(width: 6),
              PedaIconBtn(
                icon: Icons.delete_outline_rounded,
                tooltip: 'Supprimer',
                color: const Color(0xFFE11D48),
                bg: const Color(0xFFFFF1F2),
                onPressed: () => _deleteMaterial(context, m),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Modal « Nouveau matériel pédagogique » / « Modifier le matériel ».
  Future<void> _materialModal(BuildContext context, PedaMaterialFull? existing) async {
    final TextEditingController codeCtrl =
        TextEditingController(text: existing?.code ?? '');
    final TextEditingController nameCtrl =
        TextEditingController(text: existing?.name ?? '');
    final TextEditingController descCtrl =
        TextEditingController(text: existing?.description ?? '');
    String category = existing?.category ?? 'BOOK';
    String? levelId = existing?.schoolLevelId;
    String? subjectId = existing?.subjectId;
    bool active = existing?.isActive ?? true;
    final List<PedaSubject> subjects =
        await _repo!.subjects(pedaAcademicYearId(ref) ?? '');
    await pedaSheet<void>(
      context,
      title: existing == null
          ? 'Nouveau matériel pédagogique'
          : 'Modifier le matériel',
      full: true,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          children: <Widget>[
            PedaField(label: 'Code *', controller: codeCtrl, hint: 'MANuel-FR-6A'),
            const SizedBox(height: 10),
            PedaDropdown(
              label: 'Catégorie',
              value: category,
              items: kPedaMaterialCategoryLabels.entries
                  .map((MapEntry<String, String> e) => (e.key, e.value) as (String, String))
                  .toList(),
              onChanged: (String? v) => setModal(() => category = v ?? 'BOOK'),
            ),
            const SizedBox(height: 10),
            PedaField(
              label: 'Nom *',
              controller: nameCtrl,
              hint: 'Manuel de Français 6e — Collection Édicef',
            ),
            const SizedBox(height: 10),
            PedaDropdown(
              label: 'Niveau scolaire *',
              required_: true,
              value: levelId,
              items: _levels.map((PedaSchoolLevel l) => (l.id, l.display) as (String, String)).toList(),
              onChanged: (String? v) => setModal(() => levelId = v),
            ),
            const SizedBox(height: 10),
            PedaDropdown(
              label: 'Matière (optionnel)',
              value: subjectId,
              enabled: levelId != null,
              items: subjects
                  .map((PedaSubject s) => (s.id, s.name ?? '—') as (String, String))
                  .toList(),
              onChanged: (String? v) => setModal(() => subjectId = v),
            ),
            const SizedBox(height: 10),
            PedaField(label: 'Description', controller: descCtrl, maxLines: 2),
            const SizedBox(height: 8),
            CheckboxListTile(
              value: active,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
              activeColor: const Color(0xFF166534),
              title: Text('Matériel actif (visible dans les distributions)',
                  style: const TextStyle(
                      fontSize: 11.5, fontWeight: FontWeight.w700, color: HelmPalette.graphite900)),
              onChanged: (bool? v) => setModal(() => active = v == true),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                PedaButton(
                  label: 'Annuler',
                  small: true,
                  bg: const Color(0xFFF1F5F9),
                  fg: HelmPalette.graphite700,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                const SizedBox(width: 8),
                PedaButton(
                  label: existing == null ? 'Créer le matériel' : 'Enregistrer',
                  busy: _busy,
                  onPressed: () async {
                    if (nameCtrl.text.trim().isEmpty ||
                        codeCtrl.text.trim().isEmpty ||
                        levelId == null) {
                      pedaToast(ctx, 'Code, nom et niveau obligatoires', error: true);
                      return;
                    }
                    final String? yearId = pedaAcademicYearId(ref);
                    if (yearId == null) return;
                    setState(() => _busy = true);
                    try {
                      final Map<String, dynamic> body = <String, dynamic>{
                        'academicYearId': yearId,
                        'code': codeCtrl.text.trim(),
                        'name': nameCtrl.text.trim(),
                        'category': category,
                        'schoolLevelId': levelId,
                        if (subjectId != null) 'subjectId': subjectId,
                        if (descCtrl.text.trim().isNotEmpty)
                          'description': descCtrl.text.trim(),
                        'isActive': active,
                      };
                      if (existing == null) {
                        await _api!.createMaterial(body);
                        if (mounted) pedaToast(context, 'Matériel créé');
                      } else {
                        await _api!.updateMaterial(existing.id, body);
                        if (mounted) pedaToast(context, 'Matériel mis à jour');
                      }
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      _load();
                    } catch (e) {
                      if (ctx.mounted) pedaToast(ctx, '$e', error: true);
                    } finally {
                      if (mounted) setState(() => _busy = false);
                    }
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Modal « Ajouter du stock » (mouvement PURCHASE).
  Future<void> _addStockModal(BuildContext context, PedaMaterialFull m) async {
    final TextEditingController qtyCtrl = TextEditingController(text: '10');
    final TextEditingController notesCtrl = TextEditingController();
    await pedaSheet<void>(
      context,
      title: 'Ajouter du stock — ${m.name}',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          shrinkWrap: true,
          children: <Widget>[
            PedaBanner(
              text: 'Un mouvement de stock de type PURCHASE sera enregistré '
                  'pour ce matériel.',
              icon: Icons.info_outline_rounded,
            ),
            const SizedBox(height: 12),
            PedaField(
              label: 'Quantité à ajouter *',
              controller: qtyCtrl,
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 10),
            PedaField(label: 'Notes (optionnel)', controller: notesCtrl, maxLines: 2),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                PedaButton(
                  label: 'Annuler',
                  small: true,
                  bg: const Color(0xFFF1F5F9),
                  fg: HelmPalette.graphite700,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                const SizedBox(width: 8),
                PedaButton(
                  label: 'Ajouter au stock',
                  busy: _busy,
                  onPressed: () async {
                    final num? qty = num.tryParse(qtyCtrl.text);
                    if (qty == null || qty <= 0) {
                      pedaToast(ctx, 'Quantité invalide', error: true);
                      return;
                    }
                    final String? yearId = pedaAcademicYearId(ref);
                    if (yearId == null) return;
                    setState(() => _busy = true);
                    try {
                      await _api!.addMaterialMovement(<String, dynamic>{
                        'materialId': m.id,
                        'academicYearId': yearId,
                        'movementType': 'PURCHASE',
                        'quantity': qty,
                        if (notesCtrl.text.trim().isNotEmpty)
                          'notes': notesCtrl.text.trim(),
                        if (m.schoolLevelId != null) 'schoolLevelId': m.schoolLevelId,
                      });
                      if (mounted) pedaToast(context, 'Stock ajouté');
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      _load();
                    } catch (e) {
                      if (ctx.mounted) pedaToast(ctx, '$e', error: true);
                    } finally {
                      if (mounted) setState(() => _busy = false);
                    }
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteMaterial(BuildContext context, PedaMaterialFull m) async {
    final bool ok = await pedaConfirm(
      context,
      title: 'Supprimer le matériel',
      message: 'Suppression irréversible de « ${m.name} ». Le stock sera '
          'supprimé, les affectations conservées pour l\u2019historique.',
      confirmLabel: 'Supprimer',
      danger: true,
    );
    if (!ok) return;
    try {
      await _api!.deleteMaterial(m.id);
      if (mounted) pedaToast(context, 'Matériel supprimé');
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 2. DISTRIBUTION AUX ENSEIGNANTS
  // ═════════════════════════════════════════════════════════════════════════
  Widget _distributionView(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Distribution aux enseignants',
                    style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w900,
                        color: HelmPalette.graphite900),
                  ),
                  Text(
                    '${_assignments.length} affectation(s) — '
                    '${_assignments.map((PedaMaterialAssign a) => a.teacherId).toSet().length} enseignant(s)',
                    style: const TextStyle(
                        fontSize: 10.5, color: HelmPalette.graphite500),
                  ),
                ],
              ),
            ),
            PedaButton(
              label: 'PDF Distributions',
              icon: Icons.picture_as_pdf_outlined,
              small: true,
              bg: const Color(0xFF0E9F6E),
              onPressed: () => _pdf(context, '/pedagogy/material-returns/distribution-pdf',
                  'État des distributions du matériel'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_teachersByLevel.isEmpty)
          const PedaEmptyState(
            message: 'Aucun enseignant trouvé — Les enseignants apparaîtront '
                'ici dès qu\u2019ils auront un profil Teacher avec un niveau '
                'scolaire.',
            icon: Icons.people_outline_rounded,
          )
        else
          ..._teachersByLevel.map((PedaTeachersByLevel lvl) {
            if (lvl.teachers.isEmpty) return const SizedBox.shrink();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEEF2FF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '${lvl.schoolLevelName ?? 'Niveau'} — ${lvl.teachers.length} enseignant(s)',
                    style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF3730A3)),
                  ),
                ),
                const SizedBox(height: 6),
                ...lvl.teachers.map((PedaTeacherRow t) {
                  final List<PedaMaterialAssign> asg = _assignments
                      .where((PedaMaterialAssign a) => a.teacherId == t.id)
                      .toList();
                  return Container(
                    margin: const EdgeInsets.only(bottom: 7),
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: HelmPalette.borderLight),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                t.fullName ?? 'Enseignant',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                    color: HelmPalette.graphite900),
                              ),
                              Text(
                                '${t.matricule ?? '—'} · ${t.email ?? '—'}',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 9.5, color: HelmPalette.graphite500),
                              ),
                              if (asg.isNotEmpty)
                                Text(
                                  '${asg.length} matériel(s) affecté(s) · '
                                  '${asg.where((PedaMaterialAssign a) => a.signed).length} signé(s)',
                                  style: const TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w700,
                                      color: HelmPalette.navy700),
                                ),
                            ],
                          ),
                        ),
                        PedaButton(
                          label: 'Distribuer',
                          icon: Icons.local_shipping_outlined,
                          small: true,
                          onPressed: () => _distributeModal(context, t),
                        ),
                      ],
                    ),
                  );
                }),
                const SizedBox(height: 8),
              ],
            );
          }),
      ],
    );
  }

  /// Modal « Distribuer du matériel » — multi-matériels + quantités + état.
  Future<void> _distributeModal(BuildContext context, PedaTeacherRow teacher) async {
    final Map<String, num> quantities = <String, num>{};
    final Map<String, String> conditions = <String, String>{};
    String? commonClass;
    final TextEditingController notesCtrl = TextEditingController();
    await pedaSheet<void>(
      context,
      title: 'Distribuer du matériel — ${teacher.fullName}',
      full: true,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          children: <Widget>[
            PedaBanner(
              text: 'Après validation : l\u2019enseignant verra ce matériel dans '
                  'son Espace Pédagogique → onglet Matériel et devra signer la '
                  'réception.',
              icon: Icons.info_outline_rounded,
            ),
            const SizedBox(height: 10),
            Text(
              'Cochez les matériels à distribuer *',
              style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite700),
            ),
            const SizedBox(height: 6),
            if (_materials.isEmpty)
              const Text(
                'Aucun matériel dans l\u2019inventaire. Créez-en depuis l\u2019onglet '
                'Inventaire d\u2019abord.',
                style: TextStyle(
                    fontSize: 11, fontStyle: FontStyle.italic, color: HelmPalette.graphite500),
              )
            else
              ..._materials.map((PedaMaterialFull m) {
                final bool picked = quantities.containsKey(m.id);
                final num max = m.stockAvailable;
                final bool disabled = max <= 0;
                final Widget row = Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: picked
                        ? const Color(0xFFEFF6FF)
                        : Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                        color: picked
                            ? HelmPalette.navy700
                            : HelmPalette.borderLight),
                  ),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: InkWell(
                          onTap: disabled
                              ? null
                              : () => setModal(() {
                                    picked
                                        ? quantities.remove(m.id)
                                        : quantities[m.id] = 1;
                                  }),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                '${m.name} (${m.code ?? '—'})',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: disabled
                                        ? HelmPalette.graphite500
                                        : HelmPalette.graphite900),
                              ),
                              Text(
                                '${kPedaMaterialCategoryLabels[m.category] ?? m.category} · '
                                'Dispo. ${max.toStringAsFixed(0)}',
                                style: const TextStyle(
                                    fontSize: 9, color: HelmPalette.graphite500),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (picked) ...<Widget>[
                        SizedBox(
                          width: 58,
                          child: TextFormField(
                            initialValue: '1',
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 11),
                            decoration: const InputDecoration(
                              isDense: true,
                              border: OutlineInputBorder(),
                              contentPadding: EdgeInsets.symmetric(vertical: 5),
                            ),
                            onChanged: (String v) =>
                                quantities[m.id] = num.tryParse(v) ?? 1,
                          ),
                        ),
                        const SizedBox(width: 6),
                        SizedBox(
                          width: 96,
                          child: DropdownButtonFormField<String>(
                            value: conditions[m.id] ?? 'NEUF',
                            isExpanded: true,
                            style: const TextStyle(
                                fontSize: 9.5,
                                color: HelmPalette.graphite900,
                                fontWeight: FontWeight.w700),
                            decoration: const InputDecoration(
                              isDense: true,
                              border: OutlineInputBorder(),
                              contentPadding:
                                  EdgeInsets.symmetric(vertical: 5, horizontal: 5),
                            ),
                            items: const <DropdownMenuItem<String>>[
                              DropdownMenuItem<String>(value: 'NEUF', child: Text('Neuf')),
                              DropdownMenuItem<String>(value: 'BON', child: Text('Bon état')),
                              DropdownMenuItem<String>(value: 'USE', child: Text('Usé')),
                              DropdownMenuItem<String>(value: 'DAMAGED', child: Text('Endommagé')),
                            ],
                            onChanged: (String? v) => setModal(
                                () => conditions[m.id] = v ?? 'NEUF'),
                          ),
                        ),
                      ],
                    ],
                  ),
                );
                return disabled && !picked
                    ? Opacity(opacity: 0.5, child: row)
                    : row;
              }),
            const SizedBox(height: 8),
            PedaDropdown(
              label: 'Classe commune (optionnel)',
              value: commonClass,
              items: <(String, String)>[
                const ('', '— Aucune —'),
                ..._classes.map((PedaClassroom c) => (c.id, c.name ?? '—') as (String, String)),
              ],
              onChanged: (String? v) => setModal(() => commonClass = v),
            ),
            const SizedBox(height: 10),
            PedaField(
              label: 'Notes (optionnel)',
              controller: notesCtrl,
              hint: 'Ex: Remis en main propre le...',
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                PedaButton(
                  label: 'Annuler',
                  small: true,
                  bg: const Color(0xFFF1F5F9),
                  fg: HelmPalette.graphite700,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                const SizedBox(width: 8),
                PedaButton(
                  label: 'Valider la distribution (${quantities.length})',
                  busy: _busy,
                  onPressed: quantities.isEmpty
                      ? null
                      : () async {
                          final String? yearId = pedaAcademicYearId(ref);
                          if (yearId == null) return;
                          setState(() => _busy = true);
                          try {
                            int ok = 0;
                            for (final MapEntry<String, num> e
                                in quantities.entries) {
                              try {
                                await _api!.distributeMaterial(<String, dynamic>{
                                  'teacherId': teacher.id,
                                  'materialId': e.key,
                                  'quantity': e.value,
                                  'conditionAtIssue': conditions[e.key] ?? 'NEUF',
                                  'academicYearId': yearId,
                                  if ((commonClass ?? '').isNotEmpty)
                                    'classId': commonClass,
                                  if (notesCtrl.text.trim().isNotEmpty)
                                    'notes': notesCtrl.text.trim(),
                                });
                                ok++;
                              } catch (_) {}
                            }
                            if (mounted) {
                              pedaToast(context,
                                  '$ok matériel(s) distribué(s) à ${teacher.fullName}');
                            }
                            if (ctx.mounted) Navigator.of(ctx).pop();
                            _load();
                          } finally {
                            if (mounted) setState(() => _busy = false);
                          }
                        },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 3. RETOUR — validation direction
  // ═════════════════════════════════════════════════════════════════════════
  Widget _returnsView(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        PedaBanner(
          text: _pendingReturns.isEmpty
              ? 'Aucune soumission en attente — Les soumissions apparaîtront '
                  'ici lorsque les enseignants cliqueront "Envoyer".'
              : 'Soumissions en attente de validation — Les enseignants ont '
                  'soumis leurs retours signés. Vérifiez les quantités puis '
                  'validez ou refusez.',
          bg: _pendingReturns.isEmpty
              ? const Color(0xFFECFDF5)
              : const Color(0xFFFEF3C7),
          fg: _pendingReturns.isEmpty
              ? const Color(0xFF166534)
              : const Color(0xFF92400E),
          icon: Icons.pending_actions_outlined,
        ),
        const SizedBox(height: 10),
        ..._groupByTeacher(_pendingReturns).entries.map(
          (MapEntry<PedaMaterialAssign, List<PedaMaterialAssign>> e) =>
              _teacherReturnGroup(context, e.key, e.value),
        ),
      ],
    );
  }

  Map<PedaMaterialAssign, List<PedaMaterialAssign>> _groupByTeacher(
      List<PedaMaterialAssign> list) {
    final Map<PedaMaterialAssign, List<PedaMaterialAssign>> map =
        <PedaMaterialAssign, List<PedaMaterialAssign>>{};
    for (final PedaMaterialAssign a in list) {
      final String key = a.teacherId ?? '—';
      map.putIfAbsent(
        PedaMaterialAssign(
            id: key,
            teacherName: a.teacherName,
            teacherMatricule: a.teacherMatricule,
            quantity: a.quantity,
          ),
        () => <PedaMaterialAssign>[],
      ).add(a);
    }
    return map;
  }

  Widget _teacherReturnGroup(BuildContext context, PedaMaterialAssign teacher,
      List<PedaMaterialAssign> items) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        children: <Widget>[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(11),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        teacher.teacherName ?? 'Enseignant',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w900,
                            color: HelmPalette.graphite900),
                      ),
                      Text(
                        'Matricule : ${teacher.teacherMatricule ?? '—'}',
                        style: const TextStyle(
                            fontSize: 9.5, color: HelmPalette.graphite500),
                      ),
                    ],
                  ),
                ),
                PedaStatusBadge(
                  label: '${items.length} matériel(s)',
                  bg: const Color(0xFFE0E7FF),
                  fg: const Color(0xFF3730A3),
                ),
              ],
            ),
          ),
          if (teacher.returnSignatureUrl != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: PedaSignatureImage(dataUrl: teacher.returnSignatureUrl!, height: 50),
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: <Widget>[
                for (final PedaMaterialAssign a in items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 9),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              pedaCellText(
                                  '${a.materialName ?? '—'} [${a.materialCode ?? '—'}]'),
                              Text(
                                'Qté attribuée ${a.quantity.toStringAsFixed(0)} · '
                                'Retourné ${a.returnQuantity.toStringAsFixed(0)} · '
                                '${a.returnCondition ?? '—'}',
                                style: const TextStyle(
                                    fontSize: 9.5, color: HelmPalette.graphite500),
                              ),
                              if (a.returnNotes != null && a.returnNotes!.isNotEmpty)
                                Text(
                                  a.returnNotes!,
                                  style: const TextStyle(
                                      fontSize: 9.5,
                                      fontStyle: FontStyle.italic,
                                      color: HelmPalette.graphite700),
                                ),
                            ],
                          ),
                        ),
                        PedaButton(
                          label: 'Valider',
                          small: true,
                          bg: const Color(0xFF0E9F6E),
                          onPressed: () => _validateReturnModal(context, a),
                        ),
                        const SizedBox(width: 6),
                        PedaButton(
                          label: 'Refuser',
                          small: true,
                          bg: const Color(0xFFE11D48),
                          onPressed: () => _rejectReturnModal(context, a),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _validateReturnModal(BuildContext context, PedaMaterialAssign a) async {
    final TextEditingController lostCtrl = TextEditingController(text: '0');
    final TextEditingController notesCtrl =
        TextEditingController(text: a.returnNotes ?? '');
    await pedaSheet<void>(
      context,
      title: 'Valider le retour',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          shrinkWrap: true,
          children: <Widget>[
            PedaInfoRow(
              label: 'Quantité attribuée',
              value: a.quantity.toStringAsFixed(0),
            ),
            PedaInfoRow(
              label: 'Quantité retournée',
              value: a.returnQuantity.toStringAsFixed(0),
            ),
            const SizedBox(height: 10),
            PedaField(
              label: 'Quantité perdue (non retournée)',
              controller: lostCtrl,
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 10),
            PedaField(
              label: 'Notes sur les pertes (optionnel)',
              controller: notesCtrl,
              maxLines: 2,
              hint: 'Ex : 2 manuels manquants — élève parti sans rendre...',
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                PedaButton(
                  label: 'Annuler',
                  small: true,
                  bg: const Color(0xFFF1F5F9),
                  fg: HelmPalette.graphite700,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                const SizedBox(width: 8),
                PedaButton(
                  label: 'Valider',
                  busy: _busy,
                  bg: const Color(0xFF0E9F6E),
                  onPressed: () async {
                    setState(() => _busy = true);
                    try {
                      await _api!.validateMaterialReturn(a.id, <String, dynamic>{
                        'validatedBy': pedaUserId(ref),
                        'lostQuantity': num.tryParse(lostCtrl.text) ?? 0,
                        if (notesCtrl.text.trim().isNotEmpty)
                          'lostNotes': notesCtrl.text.trim(),
                      });
                      if (mounted) pedaToast(context, 'Retour validé');
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      _load();
                    } catch (e) {
                      if (ctx.mounted) pedaToast(ctx, '$e', error: true);
                    } finally {
                      if (mounted) setState(() => _busy = false);
                    }
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _rejectReturnModal(BuildContext context, PedaMaterialAssign a) async {
    final TextEditingController reasonCtrl = TextEditingController();
    await pedaSheet<void>(
      context,
      title: 'Refuser le retour',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          shrinkWrap: true,
          children: <Widget>[
            PedaBanner(
              text: 'L\u2019enseignant devra corriger sa déclaration et '
                  'resoumettre. Indiquez un motif clair.',
              bg: const Color(0xFFFFF1F2),
              fg: const Color(0xFF9F1239),
              icon: Icons.warning_amber_outlined,
            ),
            const SizedBox(height: 12),
            PedaField(
              label: 'Motif du refus *',
              controller: reasonCtrl,
              maxLines: 3,
              hint: 'Ex : Quantité retournée incorrecte — état du matériel non précisé...',
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                PedaButton(
                  label: 'Annuler',
                  small: true,
                  bg: const Color(0xFFF1F5F9),
                  fg: HelmPalette.graphite700,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                const SizedBox(width: 8),
                PedaButton(
                  label: 'Refuser',
                  busy: _busy,
                  bg: const Color(0xFFE11D48),
                  onPressed: () async {
                    if (reasonCtrl.text.trim().isEmpty) {
                      pedaToast(ctx, 'Motif obligatoire', error: true);
                      return;
                    }
                    setState(() => _busy = true);
                    try {
                      await _api!.rejectMaterialReturn(a.id, <String, dynamic>{
                        'validatedBy': pedaUserId(ref),
                        'rejectionReason': reasonCtrl.text.trim(),
                      });
                      if (mounted) {
                        pedaToast(context,
                            'Retour refusé — l\u2019enseignant peut corriger et resoumettre');
                      }
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      _load();
                    } catch (e) {
                      if (ctx.mounted) pedaToast(ctx, '$e', error: true);
                    } finally {
                      if (mounted) setState(() => _busy = false);
                    }
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 4. SUIVI DES RETOURS — 8 KPIs + tableau comparatif
  // ═════════════════════════════════════════════════════════════════════════
  Widget _trackingView(BuildContext context) {
    final num totalReceived = _comparisonTotals['totalReceived'] ?? 0;
    final num totalReturned = _comparisonTotals['totalReturned'] ?? 0;
    final num totalLost = _comparisonTotals['totalLost'] ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Suivi des retours',
                    style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w900,
                        color: HelmPalette.graphite900),
                  ),
                  Text(
                    'Comparaison automatique reçu vs rendu — identifie les pertes',
                    style: const TextStyle(
                        fontSize: 10.5, color: HelmPalette.graphite500),
                  ),
                ],
              ),
            ),
            PedaButton(
              label: 'PDF Comparaison',
              icon: Icons.picture_as_pdf_outlined,
              small: true,
              bg: const Color(0xFF0E9F6E),
              onPressed: () => _pdf(context, '/pedagogy/material-returns/comparison-pdf',
                  'Comparaison des retours de matériel'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        // ── 8 KPI cards (grille 4×2) ──
        GridView.count(
          crossAxisCount: 4,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          childAspectRatio: 1.15,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          children: <Widget>[
            _kpi('Enseignants', '${_comparisons.length}', const Color(0xFFEFF6FF), HelmPalette.navy700),
            _kpi('Total reçu', '$totalReceived', const Color(0xFFECFDF5), const Color(0xFF047857)),
            _kpi('Total rendu', '$totalReturned', const Color(0xFFECFDF5), const Color(0xFF047857)),
            _kpi('Total perdu', '$totalLost', const Color(0xFFFFF1F2), const Color(0xFF9F1239)),
            _kpi('Complets', '${_comparisons.where((PedaReturnComparison c) => c.status == 'COMPLET').length}',
                const Color(0xFFDCFCE7), const Color(0xFF166534)),
            _kpi('Partiels', '${_comparisons.where((PedaReturnComparison c) => c.status == 'PARTIEL').length}',
                const Color(0xFFFEF3C7), const Color(0xFFB45309)),
            _kpi('Pertes', '${_comparisons.where((PedaReturnComparison c) => c.status == 'PERTE').length}',
                const Color(0xFFFFF1F2), const Color(0xFF9F1239)),
            _kpi('En attente', '${_comparisons.where((PedaReturnComparison c) => c.status == 'EN_ATTENTE').length}',
                const Color(0xFFF1F5F9), const Color(0xFF475569)),
          ],
        ),
        const SizedBox(height: 12),
        PedaSectionHeader(title: 'Comparaison par enseignant'),
        if (_comparisons.isEmpty)
          const PedaEmptyState(
            message: 'Aucune distribution à comparer — Les enseignants '
                'apparaîtront ici dès qu\u2019ils recevront du matériel.',
            icon: Icons.compare_arrows_rounded,
          )
        else
          PedaTable(
            headers: const <String>[
              'Enseignant', 'Matricule', 'Items', 'Reçu', 'Rendu', 'Perdu', 'Statut',
            ],
            widths: const <int>[3, 2, 1, 1, 1, 1, 2],
            minTableWidth: 560,
            rows: <List<Widget>>[
              for (final PedaReturnComparison c in _comparisons)
                <Widget>[
                  pedaCellText(c.teacherName ?? '—'),
                  pedaCellText(c.teacherMatricule ?? '—', bold: false),
                  pedaCellText('${c.itemsCount}'),
                  pedaCellText('${c.totalReceived.toStringAsFixed(0)}'),
                  pedaCellText('${c.totalReturned.toStringAsFixed(0)}'),
                  pedaCellText('${c.totalLost.toStringAsFixed(0)}',
                      color: c.totalLost > 0 ? const Color(0xFF9F1239) : null),
                  _comparisonBadge(c.status),
                ],
            ],
          ),
      ],
    );
  }

  Widget _kpi(String label, String value, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Text(
            value,
            style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w900,
                color: fg),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 8,
                fontWeight: FontWeight.w700,
                color: fg.withValues(alpha: 0.8)),
          ),
        ],
      ),
    );
  }

  Widget _comparisonBadge(String status) {
    const Map<String, (String, Color, Color)> m = <String, (String, Color, Color)>{
      'COMPLET': ('Complet', Color(0xFFDCFCE7), Color(0xFF166534)),
      'PARTIEL': ('Partiel', Color(0xFFFEF3C7), Color(0xFFB45309)),
      'PERTE': ('Perte', Color(0xFFFFF1F2), Color(0xFF9F1239)),
      'NON_RETOURNE': ('Non retourné', Color(0xFFFFF1F2), Color(0xFF9F1239)),
      'EN_ATTENTE': ('En attente', Color(0xFFFEF3C7), Color(0xFFB45309)),
      'AUCUN': ('Aucun matériel', Color(0xFFF1F5F9), Color(0xFF64748B)),
    };
    final (String label, Color bg, Color fg) =
        m[status] ?? (status, const Color(0xFFF1F5F9), const Color(0xFF64748B));
    return PedaStatusBadge(label: label, bg: bg, fg: fg);
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 5. HISTORIQUE
  // ═════════════════════════════════════════════════════════════════════════
  Widget _historyView(BuildContext context) {
    final List<PedaMaterialAssign> list = _history
        .where((PedaMaterialAssign a) =>
            _statusFilter.isEmpty || a.returnStatus == _statusFilter)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Filtres',
                style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                    color: HelmPalette.graphite700),
              ),
              const SizedBox(height: 8),
              PedaDropdown(
                label: 'Enseignant',
                value: _historyTeacher,
                items: <(String, String)>[
                  const ('', 'Tous les enseignants'),
                  ..._teachersByLevel.expand((PedaTeachersByLevel l) => l.teachers)
                      .map((PedaTeacherRow t) => (t.id, t.fullName ?? '—') as (String, String)),
                ],
                onChanged: (String? v) {
                  setState(() => _historyTeacher = v);
                  _loadHistory();
                },
              ),
              const SizedBox(height: 8),
              PedaDropdown(
                label: 'Classe',
                value: _historyClass,
                items: <(String, String)>[
                  const ('', 'Toutes les classes'),
                  ..._classes.map((PedaClassroom c) => (c.id, c.name ?? '—') as (String, String)),
                ],
                onChanged: (String? v) {
                  setState(() => _historyClass = v);
                  _loadHistory();
                },
              ),
              const SizedBox(height: 8),
              PedaFilterRow(
                label: 'STATUT',
                options: const <(String, String)>[
                  ('', 'Tous les statuts'),
                  ('PENDING', 'En attente'),
                  ('SUBMITTED', 'Soumis'),
                  ('VALIDATED', 'Validé'),
                  ('REJECTED', 'Refusé'),
                ],
                selectedId: _statusFilter,
                onSelect: (String id) => setState(() => _statusFilter = id),
              ),
              const SizedBox(height: 6),
              Text(
                '${list.length} entrée(s)',
                style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy700),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (list.isEmpty)
          const PedaEmptyState(
            message: 'Aucun historique trouvé.',
            icon: Icons.history_rounded,
          )
        else
          ...list.map((PedaMaterialAssign a) => Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: HelmPalette.borderLight),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: pedaCellText(a.materialName ?? '—'),
                        ),
                        _returnStatusBadge(a.returnStatus),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${a.teacherName ?? '—'} · '
                      '${kPedaMaterialCategoryLabels[a.conditionAtIssue] ?? a.conditionAtIssue ?? '—'} · '
                      '${a.className ?? 'Sans classe'}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 10, color: HelmPalette.graphite500),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Qté ${a.quantity.toStringAsFixed(0)} · '
                      'Retourné ${a.returnQuantity.toStringAsFixed(0)} · '
                      'Perdu ${(a.quantity - a.returnQuantity).toStringAsFixed(0)}',
                      style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: HelmPalette.graphite700),
                    ),
                  ],
                ),
              )),
      ],
    );
  }

  Widget _returnStatusBadge(String status) {
    const Map<String, (String, Color, Color)> m = <String, (String, Color, Color)>{
      'PENDING': ('À compléter', Color(0xFFFEF3C7), Color(0xFFB45309)),
      'SUBMITTED': ('Soumis', Color(0xFFDBEAFE), HelmPalette.navy800),
      'VALIDATED': ('Validé', Color(0xFFDCFCE7), Color(0xFF166534)),
      'REJECTED': ('Refusé', Color(0xFFFFF1F2), Color(0xFF9F1239)),
    };
    final (String label, Color bg, Color fg) =
        m[status] ?? (status, const Color(0xFFF1F5F9), const Color(0xFF64748B));
    return PedaStatusBadge(label: label, bg: bg, fg: fg);
  }

  Future<void> _pdf(BuildContext context, String path, String title) {
    // ⭐ 2026-12-11 — PDF via l'API directe (découplage Vercel).
    return pedaPdfShare(context, title, path);
  }
}
