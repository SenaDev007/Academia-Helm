import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:collection/collection.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'pedagogy_models2.dart';
import 'pedagogy_repository.dart';
import 'pedagogy_repository2.dart';
import 'pedagogy_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Emploi du temps » — réplique 1:1 de TimetablesWorkspace.tsx.
//   Sous-onglets : Configuration (jours & créneaux) · Emploi du temps
//   • GET/PUT /timetable-engine/config + POST /config/duplicate
//   • GET/POST/PUT/DELETE /timetables + /timetables/entries
//   • GET /timetables/:id/export-pdf (A4 paysage)
//   Grille jours × créneaux, saisie inline (matière, durée, étape), EDT
//   multi-classes, auto-save 10 s.
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyTimetablesTab extends ConsumerStatefulWidget {
  const PedagogyTimetablesTab({super.key});

  @override
  ConsumerState<PedagogyTimetablesTab> createState() =>
      _PedagogyTimetablesTabState();
}

class _PedagogyTimetablesTabState extends ConsumerState<PedagogyTimetablesTab> {
  PedagogyRepository? _repo;
  PedagogyApi2? _api;
  bool _loading = true;
  bool _busy = false;
  String _subTab = 'config';

  List<PedaSchoolLevel> _levels = const <PedaSchoolLevel>[];
  List<PedaClassroom> _classes = const <PedaClassroom>[];
  List<PedaSubject> _subjects = const <PedaSubject>[];
  List<PedaTimetable> _timetables = const <PedaTimetable>[];
  String? _levelId;

  // ⭐ 2026-12-14 — PARITÉ WEB (TimetablesWorkspace, double UUID) : le web
  //    maintient configLevelId (education_structure) pour /timetable-engine/
  //    config et localLevelId (school_levels) pour les EDT. Le mobile n'avait
  //    que l'UUID school_levels → config « Niveau scolaire introuvable ».
  Map<String, String> _eduIdByNorm = const <String, String>{};

  // Configuration
  List<int> _schoolDays = const <int>[1, 2, 3, 4, 5];
  List<PedaTimeBlock> _blocks = <PedaTimeBlock>[];

  // Éditeur
  final Set<String> _selectedClasses = <String>{};
  final Map<String, List<PedaTimetableEntry>> _entriesByClass =
      <String, List<PedaTimetableEntry>>{};
  String? _activeEdtId;
  PedaTimetableEntry? _editingEntry;
  (int, String)? _cellForm; // (dayOfWeek, blockStart) de la cellule ouverte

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
        api.schoolLevels(),
        _repo!.classes(yearId),
        _repo!.subjects(yearId),
        _repo!.timetables(yearId),
        api.educationStructureLevels(), // ⭐ 2026-12-14 — UUID education_structure pour la config
      ]);
      if (!mounted) return;
      setState(() {
        _levels = rest[0] as List<PedaSchoolLevel>;
        _classes = rest[1] as List<PedaClassroom>;
        _subjects = rest[2] as List<PedaSubject>;
        _timetables = rest[3] as List<PedaTimetable>;
        _loading = false;
        _levelId ??= _levels.isNotEmpty ? _levels.first.id : null;
      });
      // ⭐ 2026-12-14 — map nom normalisé → UUID education_structure (miroir
      //    du BFF web /api/school-levels : {id: education, schoolLevelId:
      //    school_levels}). Les miroirs EN (NURSERY/PRIMARY) partagent le UUID
      //    de leur niveau FR — comme EN_MIRROR_TO_FR côté web.
      final List<Map<String, dynamic>> eduLevels = rest[4] as List<Map<String, dynamic>>;
      final Map<String, String> eduMap = <String, String>{};
      const Map<String, String> enMirrorFr = <String, String>{
        'NURSERY': 'MATERNELLE',
        'PRIMARY': 'PRIMAIRE',
        'SECONDARY': 'SECONDAIRE',
      };
      for (final Map<String, dynamic> l in eduLevels) {
        final String? id = pedaStr(l['id']);
        String name = (pedaStr(l['name']) ?? '').trim().toUpperCase();
        if (id == null || id.isEmpty || name.isEmpty) continue;
        name = enMirrorFr[name] ?? name;
        eduMap.putIfAbsent(name.toLowerCase(), () => id);
      }
      _eduIdByNorm = eduMap;
      if (_levelId != null) await _loadConfig();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadConfig() async {
    final String? yearId = pedaAcademicYearId(ref);
    // ⭐ 2026-12-14 — config = UUID education_structure (validation backend
    //    « schoolLevelId dans education_levels (pas school_levels !) »).
    final String? cfgLevelId = _configLevelId ?? _levelId;
    if (cfgLevelId == null || yearId == null) return;
    final Map<String, dynamic>? cfg =
        await _api!.timetableConfig(cfgLevelId, yearId);
    if (!mounted) return;
    if (cfg != null) {
      final PedaTimeConfig c = PedaTimeConfig.fromJson(cfg);
      setState(() {
        if (c.schoolDays.isNotEmpty) _schoolDays = c.schoolDays;
        if (c.blocks.isNotEmpty) _blocks = c.blocks;
      });
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  // ⭐ 2026-12-14 — Helpers de parité web (TimetablesWorkspace ~2066-2086) :
  //    alias de noms de niveau (FR + miroirs EN) pour matcher les classes de
  //    pedagogy_academic_classes (level.name) au niveau sélectionné. Avant :
  //    comparaison levelId (UUID pedagogy_academic_levels côté classes) ==
  //    _levelId (UUID school_levels côté /school-levels) → JAMAIS égales →
  //    « la sélection de classes ne marche pas » (chips jamais affichées,
  //    assistant Nouvelle EDT sans classes).
  // ═════════════════════════════════════════════════════════════════════════
  static String _normLevel(String? s) => (s ?? '').trim().toLowerCase();

  static const Map<String, List<String>> _kLevelAliases = <String, List<String>>{
    'maternelle': <String>['maternelle', 'nursery'],
    'primaire': <String>['primaire', 'primary'],
    'secondaire': <String>['secondaire', 'secondary'],
  };

  List<String> _aliasesForLevel(PedaSchoolLevel? l) {
    final String key = _normLevel(l?.label ?? l?.name ?? l?.code);
    return _kLevelAliases[key] ?? <String>[if (key.isNotEmpty) key];
  }

  PedaSchoolLevel? get _selectedLevel => _levels
      .where((PedaSchoolLevel l) => l.id == _levelId)
      .firstOrNull;

  /// UUID education_structure d'un niveau school_levels donné ( duplication).
  String? _configLevelIdFor(String schoolLevelId) {
    final PedaSchoolLevel? l = _levels
        .where((PedaSchoolLevel x) => x.id == schoolLevelId)
        .firstOrNull;
    final String? edu =
        _eduIdByNorm[_normLevel(l?.label ?? l?.name ?? l?.code)];
    return (edu != null && edu.isNotEmpty) ? edu : schoolLevelId;
  }

  /// UUID education_structure du niveau sélectionné (pour /timetable-engine/
  /// config) — repli : UUID school_levels (comportement antérieur).
  String? get _configLevelId {
    final PedaSchoolLevel? l = _selectedLevel;
    final String? edu = _eduIdByNorm[_normLevel(l?.label ?? l?.name ?? l?.code)];
    return (edu != null && edu.isNotEmpty) ? edu : _levelId;
  }

  // ── EDT de ce niveau (parité web : t.schoolLevelId === currentLevelUuid) ──
  List<PedaTimetable> get _levelTimetables {
    if (_levelId == null) return _timetables;
    final List<PedaTimetable> exact = _timetables
        .where((PedaTimetable t) => t.schoolLevelId == _levelId)
        .toList();
    // Repli legacy : EDT sans schoolLevelId exploitable → tous visibles
    // (comportement antérieur, évite un vide total sur d'anciennes données).
    final bool anyLevelId =
        _timetables.any((PedaTimetable t) => (t.schoolLevelId ?? '').isNotEmpty);
    return (exact.isNotEmpty || anyLevelId) ? exact : _timetables;
  }

  // ── Classes de ce niveau (parité web : alias de NOMS de niveau) ──
  List<PedaClassroom> get _levelClasses {
    final List<String> aliases = _aliasesForLevel(_selectedLevel);
    return _classes
        .where((PedaClassroom c) => aliases.contains(_normLevel(c.levelName)))
        .toList();
  }

  /// ⭐ 2026-12-14 — map classId → EDT dédié « EDT {classe} {année} » (miroir
  ///    web classTimetableMap, ~1347-1354) : routage de chaque séance vers
  ///    l'EDT de SA classe lors de l'édition multi-classes.
  Map<String, String> _classTimetableMap() {
    final String yearLabel =
        ref.read(authControllerProvider).tenant?.academicYearName ?? '';
    final Map<String, String> map = <String, String>{};
    for (final PedaClassroom c in _classes) {
      final String expected = 'EDT ${c.name ?? ''} $yearLabel'.trim();
      final PedaTimetable? tt = _timetables
          .where((PedaTimetable t) => (t.label ?? '').trim() == expected)
          .firstOrNull;
      if (tt != null) map[c.id] = tt.id;
    }
    return map;
  }

  // ═════════════════════════════════════════════════════════════════════════
  // BUILD
  // ═════════════════════════════════════════════════════════════════════════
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
    if (_levels.isEmpty) {
      return const PedaEmptyState(
        message: 'Sélection requise — Veuillez sélectionner un niveau scolaire '
            'et une année académique.',
        icon: Icons.touch_app_outlined,
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          PedaSubTabBar(
            tabs: const <(String, String)>[
              ('config', 'Configuration'),
              ('timetable', 'Emploi du temps'),
            ],
            active: _subTab,
            onSelect: (String id) => setState(() => _subTab = id),
          ),
          const SizedBox(height: 12),
          if (_subTab == 'config') _configView(context) else _editorView(context),
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // SOUS-ONGLET 1 — Configuration
  // ═════════════════════════════════════════════════════════════════════════
  Widget _configView(BuildContext context) {
    final String levelName =
        _levels.where((PedaSchoolLevel l) => l.id == _levelId).firstOrNull?.display ?? '—';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: PedaDropdown(
                label: 'Niveau scolaire :',
                value: _levelId,
                items: _levels
                    .where((PedaSchoolLevel l) => l.id != null && l.id.isNotEmpty)
                    .map((PedaSchoolLevel l) => (l.id, l.display) as (String, String))
                    .toList(),
                onChanged: (String? v) async {
                  setState(() {
                    _levelId = v;
                    _blocks = <PedaTimeBlock>[];
                    _schoolDays = const <int>[1, 2, 3, 4, 5];
                  });
                  await _loadConfig();
                },
              ),
            ),
            const SizedBox(width: 8),
            PedaButton(
              label: 'Dupliquer vers…',
              icon: Icons.copy_rounded,
              small: true,
              onPressed: _duplicateConfig,
            ),
          ],
        ),
        const SizedBox(height: 8),
        PedaBanner(
          text: '💡 La configuration des jours et créneaux est spécifique à '
              'chaque niveau scolaire. Elle sert de structure commune à tous '
              'les emplois du temps du niveau.',
          icon: Icons.lightbulb_outline_rounded,
        ),
        const SizedBox(height: 12),

        // ── Jours d'école ──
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
                'Jours d\u2019école — $levelName',
                style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    color: HelmPalette.graphite900),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  for (final int d in kPedaWeekDays.asMap().keys)
                    Material(
                      color: _schoolDays.contains(d + 1)
                          ? HelmPalette.navy700
                          : Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      child: InkWell(
                        onTap: () => setState(() {
                          _schoolDays.contains(d + 1)
                              ? _schoolDays = _schoolDays.where((int e) => e != d + 1).toList()
                              : _schoolDays = <int>[..._schoolDays, d + 1]..sort();
                        }),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                                color: _schoolDays.contains(d + 1)
                                    ? HelmPalette.navy700
                                    : HelmPalette.borderLight),
                          ),
                          child: Text(
                            kPedaWeekDays[d],
                            style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: _schoolDays.contains(d + 1)
                                    ? Colors.white
                                    : HelmPalette.graphite700),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Créneaux horaires ──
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
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      'Créneaux horaires — $levelName',
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w900,
                          color: HelmPalette.graphite900),
                    ),
                  ),
                  InkWell(
                    onTap: () => setState(() {
                      _blocks = <PedaTimeBlock>[
                        ..._blocks,
                        const PedaTimeBlock(start: '08:00', end: '10:00', type: 'BLOCK'),
                      ];
                    }),
                    child: const Text(
                      '+ Ajouter',
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                          color: HelmPalette.navy700),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (_blocks.isEmpty)
                const Text(
                  'Aucun créneau — ajoutez les blocs de cours et pauses.',
                  style: TextStyle(
                      fontSize: 11,
                      fontStyle: FontStyle.italic,
                      color: HelmPalette.graphite500),
                ),
              ..._blocks.asMap().entries.map(
                    (MapEntry<int, PedaTimeBlock> e) =>
                        _blockRow(context, e.key, e.value),
                  ),
              const SizedBox(height: 12),
              Center(
                child: PedaButton(
                  label: 'Enregistrer',
                  icon: Icons.check_circle_outline_rounded,
                  busy: _busy,
                  onPressed: () => _saveConfig(context),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _blockRow(BuildContext context, int idx, PedaTimeBlock b) {
    final TextEditingController startCtrl =
        TextEditingController(text: b.start ?? '08:00');
    final TextEditingController endCtrl =
        TextEditingController(text: b.end ?? '10:00');
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: TextFormField(
              controller: startCtrl,
              keyboardType: TextInputType.datetime,
              style: const TextStyle(fontSize: 11.5),
              decoration: const InputDecoration(
                isDense: true,
                hintText: '08:00',
                contentPadding: EdgeInsets.symmetric(vertical: 8, horizontal: 8),
                border: OutlineInputBorder(),
              ),
              onChanged: (String v) => _blocks[idx] =
                  PedaTimeBlock(start: v, end: b.end, type: b.type, activeDays: b.activeDays),
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 6),
            child: Text('→', style: TextStyle(color: HelmPalette.graphite500)),
          ),
          Expanded(
            child: TextFormField(
              controller: endCtrl,
              keyboardType: TextInputType.datetime,
              style: const TextStyle(fontSize: 11.5),
              decoration: const InputDecoration(
                isDense: true,
                hintText: '10:00',
                contentPadding: EdgeInsets.symmetric(vertical: 8, horizontal: 8),
                border: OutlineInputBorder(),
              ),
              onChanged: (String v) => _blocks[idx] =
                  PedaTimeBlock(start: b.start, end: v, type: b.type, activeDays: b.activeDays),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            flex: 2,
            child: DropdownButtonFormField<String>(
              value: b.type,
              isExpanded: true,
              style: const TextStyle(
                  fontSize: 10.5,
                  color: HelmPalette.graphite900,
                  fontWeight: FontWeight.w700),
              decoration: const InputDecoration(
                isDense: true,
                border: InputBorder.none,
                contentPadding: EdgeInsets.symmetric(vertical: 6),
              ),
              items: kPedaTimeBlockLabels.entries
                  .map((MapEntry<String, String> e) => DropdownMenuItem<String>(
                        value: e.key,
                        child: Text(e.value, overflow: TextOverflow.ellipsis),
                      ))
                  .toList(),
              onChanged: (String? v) => setState(() => _blocks[idx] =
                  PedaTimeBlock(start: b.start, end: b.end, type: v ?? 'BLOCK', activeDays: b.activeDays)),
            ),
          ),
          const SizedBox(width: 6),
          PedaIconBtn(
            icon: Icons.delete_outline_rounded,
            size: 28,
            iconSize: 14,
            color: const Color(0xFFE11D48),
            bg: const Color(0xFFFFF1F2),
            onPressed: () => setState(() => _blocks.removeAt(idx)),
          ),
        ],
      ),
    );
  }

  Future<void> _saveConfig(BuildContext context) async {
    if (_blocks.isEmpty) {
      pedaToast(context, 'Créneau incomplet — ajoutez au moins un bloc', error: true);
      return;
    }
    if (_schoolDays.isEmpty) {
      pedaToast(context, 'Aucun jour sélectionné', error: true);
      return;
    }
    final String? yearId = pedaAcademicYearId(ref);
    if (_levelId == null || yearId == null) {
      pedaToast(context, 'Niveau requis', error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await _api!.saveTimetableConfig(<String, dynamic>{
        'schoolDays': _schoolDays,
        'timeBlocks': _blocks.map((PedaTimeBlock b) => b.toJson()).toList(),
        // ⭐ 2026-12-14 — UUID education_structure (miroir web ConfigTab).
        'schoolLevelId': _configLevelId ?? _levelId,
        'academicYearId': yearId,
      });
      if (mounted) pedaToast(context, 'Configuration enregistrée');
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Duplication de la config vers d'autres niveaux.
  Future<void> _duplicateConfig() async {
    final Set<String> targets = <String>{};
    await pedaSheet<void>(
      context,
      title: 'Dupliquer vers d\u2019autres niveaux',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          children: <Widget>[
            PedaBanner(
              text: 'Les configurations existantes des niveaux ciblés seront '
                  'remplacées par celle-ci.',
              bg: const Color(0xFFFEF3C7),
              fg: const Color(0xFF92400E),
              icon: Icons.warning_amber_outlined,
            ),
            const SizedBox(height: 10),
            PedaChipMulti(
              options: _levels
                  .where((PedaSchoolLevel l) => l.id != _levelId)
                  .map((PedaSchoolLevel l) => (l.id, l.display) as (String, String))
                  .toList(),
              selected: targets,
              onToggle: (String id) => setModal(() {
                targets.contains(id) ? targets.remove(id) : targets.add(id);
              }),
            ),
            const SizedBox(height: 14),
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
                  label: 'Dupliquer vers ${targets.length} niveau(x)',
                  busy: _busy,
                  onPressed: () async {
                    final String? yearId = pedaAcademicYearId(ref);
                    if (targets.isEmpty || _levelId == null || yearId == null) return;
                    setState(() => _busy = true);
                    try {
                      await _api!.duplicateTimetableConfig(<String, dynamic>{
                        // ⭐ 2026-12-14 — UUID education_structure (miroir web).
                        'sourceSchoolLevelId': _configLevelId ?? _levelId,
                        // Cibles : mêmes alias normalisés côté education_structure.
                        'targetSchoolLevelIds': targets
                            .map((String id) => _configLevelIdFor(id) ?? id)
                            .toList(),
                        'academicYearId': yearId,
                      });
                      if (mounted) pedaToast(context, 'Duplication terminée');
                      if (ctx.mounted) Navigator.of(ctx).pop();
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
  // SOUS-ONGLET 2 — Emploi du temps (éditeur manuel)
  // ═════════════════════════════════════════════════════════════════════════
  Widget _editorView(BuildContext context) {
    final List<PedaTimetable> edts = _levelTimetables;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // ── Sélecteur niveau + EDT chips ──
        PedaDropdown(
          label: 'NIVEAU SCOLAIRE',
          value: _levelId,
          items: _levels.map((PedaSchoolLevel l) => (l.id, l.display) as (String, String)).toList(),
          onChanged: (String? v) {
            setState(() {
              _levelId = v;
              _selectedClasses.clear();
              _activeEdtId = null;
              _entriesByClass.clear();
            });
            _loadConfig();
          },
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                'Emplois du temps de ce niveau',
                style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                    color: HelmPalette.graphite700),
              ),
            ),
            PedaButton(
              label: 'Nouvelle EDT',
              icon: Icons.add_rounded,
              small: true,
              bg: const Color(0xFF4338CA),
              onPressed: () => _createEdtWizard(context),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (edts.isEmpty)
          Text(
            'Aucun EDT pour ce niveau — cliquez sur « Nouvelle EDT » : '
            'sélectionnez le niveau, puis les classes.',
            style: const TextStyle(
                fontSize: 11,
                fontStyle: FontStyle.italic,
                color: HelmPalette.graphite500),
          )
        else
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (final PedaTimetable t in edts.take(20))
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  decoration: BoxDecoration(
                    color: _activeEdtId == t.id
                        ? const Color(0xFFE0E7FF)
                        : const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                        color: _activeEdtId == t.id
                            ? const Color(0xFF818CF8)
                            : HelmPalette.borderLight),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      InkWell(
                        onTap: () => _selectEdt(t),
                        child: Text(
                          '${t.label ?? t.className ?? 'EDT'} (${t.entriesCount})',
                          style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: _activeEdtId == t.id
                                  ? const Color(0xFF3730A3)
                                  : HelmPalette.graphite700),
                        ),
                      ),
                      const SizedBox(width: 6),
                      InkWell(
                        onTap: () => _renameEdt(context, t),
                        child: const Icon(Icons.edit_outlined,
                            size: 12, color: Color(0xFF6D28D9)),
                      ),
                      const SizedBox(width: 4),
                      InkWell(
                        onTap: () => _deleteEdt(context, t),
                        child: const Icon(Icons.close_rounded,
                            size: 13, color: Color(0xFFE11D48)),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        const SizedBox(height: 10),

        // ── Sélection classes (multi) ──
        if (_levelClasses.isNotEmpty) ...<Widget>[
          Text(
            'Classe(s) du niveau — sélection multiple possible',
            style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.5,
                color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 6),
          PedaChipMulti(
            options: _levelClasses
                .map((PedaClassroom c) => (c.id, c.name ?? 'Classe') as (String, String))
                .toList(),
            selected: _selectedClasses,
            onToggle: (String id) async {
              setState(() => _selectedClasses.contains(id)
                  ? _selectedClasses.remove(id)
                  : _selectedClasses.add(id));
              await _refreshEntries();
            },
          ),
          if (_selectedClasses.length > 1)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '⭐ ${_selectedClasses.length} classes — même contenu d\u2019EDT '
                'appliqué à toutes',
                style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFFB45309)),
              ),
            ),
          const SizedBox(height: 12),
        ],

        // ── Actions globales ──
        Row(
          children: <Widget>[
            Expanded(
              child: PedaButton(
                label: 'Enregistrer',
                icon: Icons.check_circle_outline_rounded,
                small: true,
                busy: _busy,
                onPressed: () async {
                  setState(() => _busy = true);
                  final String? yearId = pedaAcademicYearId(ref);
                  if (yearId != null) {
                    final List<PedaTimetable> l =
                        await _repo!.timetables(yearId);
                    if (mounted) {
                      setState(() {
                        _timetables = l;
                        _busy = false;
                      });
                    }
                    if (mounted) pedaToast(context, 'EDT enregistré');
                  }
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: PedaButton(
                label: 'PDF A4',
                icon: Icons.picture_as_pdf_outlined,
                small: true,
                bg: const Color(0xFFDC2626),
                onPressed: () => _exportPdf(context),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // ── Grille de l'emploi du temps ──
        PedaSectionHeader(title: 'Grille de l\u2019emploi du temps'),
        _grid(context),
      ],
    );
  }

  // ── Sélection / chargement d'un EDT ──
  Future<void> _selectEdt(PedaTimetable t) async {
    setState(() {
      _activeEdtId = t.id;
      _cellForm = null;
    });
    // ⭐ 2026-12-14 — PARITÉ WEB (~1369-1389) : classe pré-sélectionnée depuis
    //    le nommage « EDT {classe} {année} » ; si l'EDT est un ancien EDT de
    //    groupe, les classes sont déduites de ses entries (entryClassIds).
    _selectedClasses.clear();
    final String yearLabel =
        ref.read(authControllerProvider).tenant?.academicYearName ?? '';
    final String label = (t.label ?? '').trim();
    final PedaClassroom? byName = _classes
        .where((PedaClassroom c) =>
            label == 'EDT ${c.name ?? ''} $yearLabel'.trim())
        .firstOrNull;
    if (byName != null) {
      _selectedClasses.add(byName.id);
      await _refreshEntries();
    } else {
      await _refreshEntries();
      _selectedClasses.addAll(_entriesByClass.keys.where((String id) =>
          id != 'all' && _classes.any((PedaClassroom c) => c.id == id)));
    }
    if (mounted) setState(() {});
  }

  Future<void> _refreshEntries() async {
    // ⭐ 2026-12-14 — PARITÉ WEB loadEntries (~1391-1416) : on fusionne les
    //    entries de TOUS les EDT du niveau courant (un EDT par classe +
    //    éventuels anciens EDT de groupe) + l'EDT actif — la grille filtre
    //    ensuite par classes sélectionnées. Avant : SEUL l'EDT actif était
    //    chargé → en édition multi-classes les séances des autres classes
    //    (dans leurs EDT dédiés) n'apparaissaient pas.
    final List<String> targetIds = <String>{
      for (final PedaTimetable t in _levelTimetables) t.id,
      if (_activeEdtId != null) _activeEdtId!,
    }.toList();
    if (targetIds.isEmpty) {
      setState(() => _entriesByClass.clear());
      return;
    }
    final List<Map<String, dynamic>?> details = await Future.wait(
      <Future<Map<String, dynamic>?>>[
        for (final String id in targetIds) _api!.timetableDetail(id),
      ],
    );
    if (!mounted) return;
    final Map<String, List<PedaTimetableEntry>> byClass =
        <String, List<PedaTimetableEntry>>{};
    for (final Map<String, dynamic>? detail in details) {
      if (detail == null || detail['entries'] is! List) continue;
      for (final Map<String, dynamic> e
          in (detail['entries'] as List).whereType<Map<String, dynamic>>()) {
        final PedaTimetableEntry entry = PedaTimetableEntry.fromJson(e);
        final String key = entry.classId ?? 'all';
        byClass.putIfAbsent(key, () => <PedaTimetableEntry>[]).add(entry);
      }
    }
    setState(() => _entriesByClass
      ..clear()
      ..addAll(byClass));
  }

  /// Toutes les séances des classes sélectionnées (dédupliquées).
  List<PedaTimetableEntry> get _visibleEntries {
    final List<String> keys = _selectedClasses.isEmpty
        ? <String>['all']
        : _selectedClasses.toList();
    final Map<String, PedaTimetableEntry> unique = <String, PedaTimetableEntry>{};
    for (final String k in keys) {
      for (final PedaTimetableEntry e in _entriesByClass[k] ?? const <PedaTimetableEntry>[]) {
        unique['${e.subjectId}|${e.startTime}|${e.endTime}|${e.dayOfWeek}'] = e;
      }
    }
    return unique.values.toList();
  }

  Widget _grid(BuildContext context) {
    final List<PedaTimeBlock> blocks =
        _blocks.isNotEmpty ? _blocks : _defaultBlocks;
    final List<int> days =
        _schoolDays.isNotEmpty ? _schoolDays : const <int>[1, 2, 3, 4, 5];
    if (_selectedClasses.isEmpty) {
      return const PedaEmptyState(
        message: 'Aucune classe sélectionnée — Cliquez sur « Nouvelle EDT » '
            '(niveau → classes, EDT nommé automatiquement) ou sélectionnez '
            'une classe ci-dessus.',
        icon: Icons.calendar_month_outlined,
      );
    }
    final List<PedaTimetableEntry> entries = _visibleEntries;
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 560),
          child: Column(
            children: <Widget>[
              // ── En-tête jours ──
              Container(
                color: const Color(0xFFF8FAFC),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                child: Row(
                  children: <Widget>[
                    SizedBox(
                      width: 88,
                      child: Text(
                        'HORAIRE',
                        style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.5,
                            color: HelmPalette.graphite500),
                      ),
                    ),
                    for (final int d in days)
                      Expanded(
                        child: Center(
                          child: Text(
                            kPedaWeekDays[d - 1].toUpperCase(),
                            style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w900,
                                color: HelmPalette.graphite700),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              // ── Lignes créneaux ──
              for (final PedaTimeBlock b in blocks)
                if (b.type == 'BLOCK')
                  _gridRow(context, days, b, entries)
                else
                  _fullWidthRow(b),
            ],
          ),
        ),
      ),
    );
  }

  List<PedaTimeBlock> get _defaultBlocks => const <PedaTimeBlock>[
        PedaTimeBlock(start: '08:00', end: '10:00', type: 'BLOCK'),
        PedaTimeBlock(start: '10:00', end: '10:15', type: 'BREAK'),
        PedaTimeBlock(start: '10:15', end: '12:15', type: 'BLOCK'),
        PedaTimeBlock(start: '12:15', end: '14:00', type: 'LUNCH'),
        PedaTimeBlock(start: '14:00', end: '16:00', type: 'BLOCK'),
        PedaTimeBlock(start: '16:00', end: '16:15', type: 'BREAK'),
        PedaTimeBlock(start: '16:15', end: '18:00', type: 'BLOCK'),
      ];

  Widget _fullWidthRow(PedaTimeBlock b) {
    final IconData icon = switch (b.type) {
      'LUNCH' => Icons.restaurant_rounded,
      'RECESS' => Icons.sports_soccer_rounded,
      'STUDY' => Icons.menu_book_rounded,
      'ACTIVITY' => Icons.emoji_events_rounded,
      'ASSEMBLY' => Icons.groups_rounded,
      _ => Icons.coffee_rounded,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        border: Border(top: BorderSide(color: HelmPalette.borderLight)),
      ),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 13, color: HelmPalette.graphite500),
          const SizedBox(width: 6),
          Text(
            '${_fmtTime(b.start)} – ${_fmtTime(b.end)} · ${kPedaTimeBlockLabels[b.type] ?? b.type}',
            style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: HelmPalette.graphite500),
          ),
        ],
      ),
    );
  }

  Widget _gridRow(BuildContext context, List<int> days, PedaTimeBlock b,
      List<PedaTimetableEntry> entries) {
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: HelmPalette.borderLight)),
      ),
      // ⭐ IntrinsicHeight obligatoire : Row.stretch sous hauteur non bornée
      //    (scroll de l'emploi du temps) force les cellules à height = ∞ en
      //    release → page blanche. Borne la ligne à la cellule la plus haute.
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SizedBox(
              width: 88,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                child: Text(
                  '${_fmtTime(b.start)}-${_fmtTime(b.end)}',
                  style: const TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w900,
                      color: HelmPalette.graphite700),
                ),
              ),
            ),
            for (final int d in days)
              Expanded(child: _gridCell(context, d, b, entries)),
          ],
        ),
      ),
    );
  }

  Widget _gridCell(BuildContext context, int day, PedaTimeBlock b,
      List<PedaTimetableEntry> entries) {
    // Séance qui chevauche ce bloc
    final PedaTimetableEntry? entry = entries.where((PedaTimetableEntry e) {
      if (e.dayOfWeek != day) return false;
      final int start = _minutes(e.startTime ?? '00:00');
      return start >= _minutes(b.start ?? '00:00') &&
          start < _minutes(b.end ?? '00:00');
    }).firstOrNull;

    if (_cellForm == (day, b.start)) {
      return _cellFormView(context, day, b, entry);
    }
    return Container(
      constraints: const BoxConstraints(minHeight: 62),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        border: Border(
            right: BorderSide(color: HelmPalette.borderLight),
            left: BorderSide(color: HelmPalette.borderLight)),
      ),
      child: entry != null
          ? Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: _entryColor(entry.subjectName ?? '').withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                    color: _entryColor(entry.subjectName ?? ''), width: 1.2),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    entry.subjectName ?? '—',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w900,
                        color: _entryColor(entry.subjectName ?? '')),
                  ),
                  if (entry.step != null)
                    Text('· ${entry.step}',
                        style: TextStyle(
                            fontSize: 8, color: _entryColor(entry.subjectName ?? ''))),
                  const SizedBox(height: 2),
                  Text(
                    '${entry.duration}min (${_fmtTime(entry.startTime)}-${_fmtTime(entry.endTime)})',
                    style: const TextStyle(
                        fontSize: 7.5, color: HelmPalette.graphite500),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: <Widget>[
                      InkWell(
                        onTap: () => setState(() {
                          _editingEntry = entry;
                          _cellForm = (day, b.start ?? '');
                        }),
                        child: Icon(Icons.edit_outlined,
                            size: 11,
                            color: _entryColor(entry.subjectName ?? '')),
                      ),
                      const SizedBox(width: 4),
                      InkWell(
                        onTap: () => _deleteEntry(context, entry),
                        child: const Icon(Icons.close_rounded,
                            size: 12, color: Color(0xFFE11D48)),
                      ),
                    ],
                  ),
                ],
              ),
            )
          : Center(
              child: InkWell(
                onTap: () => setState(() {
                  _editingEntry = null;
                  _cellForm = (day, b.start ?? '');
                }),
                child: const Icon(Icons.add_rounded,
                    size: 16, color: Color(0xFFCBD5E1)),
              ),
            ),
    );
  }

  /// Formulaire inline dans la cellule (parité du web).
  Widget _cellFormView(BuildContext context, int day, PedaTimeBlock b,
      PedaTimetableEntry? existing) {
    final TextEditingController durCtrl = TextEditingController(
        text: (existing?.duration ?? 30).toString());
    final TextEditingController customCtrl = TextEditingController();
    String? subjectId = existing?.subjectId;
    String step = existing?.step ?? '';
    final bool isLectureOrWriting = (existing?.subjectName ?? '')
            .toLowerCase()
            .contains('lecture') ||
        (existing?.subjectName ?? '').toLowerCase().contains('écriture');
    return Container(
      // ⭐ 2026-12-12 — SÉLECTEURS (retour direction : « les sélecteurs ne
      //    sont pas un vrai border radius, et ils sont dans un autre
      //    conteneur ») : la cellule devient une CARTE blanche propre et
      //    arrondie (radius 12), les champs internes partagent le MÊME rayon
      //    (6 px, token HelmRadius.field) — plus de doubles cadres bleus.
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: HelmPalette.navy700, width: 1.2),
        borderRadius: BorderRadius.circular(12),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          StatefulBuilder(
            builder: (BuildContext ctx, void Function(void Function()) setCell) {
              final List<(String, String)> subjectOptions = <(String, String)>[
                ('__none__', '— Aucune —'),
                ..._subjects.map((PedaSubject s) => (s.id, s.name ?? '—') as (String, String)),
                ('__CUSTOM__', '✏️ Autre (saisir…)'),
              ];
              return Column(
                children: <Widget>[
                  DropdownButtonFormField<String>(
                    value: subjectId,
                    isExpanded: true,
                    style: const TextStyle(fontSize: 9.5, color: HelmPalette.graphite900),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: Colors.white,
                      hintText: 'Matière',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(HelmRadius.field),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(HelmRadius.field),
                        borderSide: BorderSide(color: HelmPalette.borderLight),
                      ),
                      contentPadding:
                          EdgeInsets.symmetric(vertical: 4, horizontal: 6),
                    ),
                    items: subjectOptions
                        .map(((String, String) o) => DropdownMenuItem<String>(
                              value: o.$1,
                              child: Text(o.$2, overflow: TextOverflow.ellipsis),
                            ))
                        .toList(),
                    onChanged: (String? v) => setCell(() => subjectId = v),
                  ),
                  if (subjectId == '__CUSTOM__')
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: TextFormField(
                        controller: customCtrl,
                        style: const TextStyle(fontSize: 9.5),
                        decoration: InputDecoration(
                          isDense: true,
                          filled: true,
                          fillColor: Colors.white,
                          hintText: 'Nom de la matière',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(HelmRadius.field),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(HelmRadius.field),
                            borderSide: BorderSide(color: HelmPalette.borderLight),
                          ),
                          contentPadding:
                              EdgeInsets.symmetric(vertical: 4, horizontal: 6),
                        ),
                      ),
                    ),
                  const SizedBox(height: 4),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: TextFormField(
                          controller: durCtrl,
                          keyboardType: TextInputType.number,
                          style: const TextStyle(fontSize: 9.5),
                          decoration: InputDecoration(
                            isDense: true,
                            filled: true,
                            fillColor: Colors.white,
                            hintText: 'Durée (min)',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(HelmRadius.field),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(HelmRadius.field),
                              borderSide: BorderSide(color: HelmPalette.borderLight),
                            ),
                            contentPadding:
                                EdgeInsets.symmetric(vertical: 4, horizontal: 6),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (isLectureOrWriting)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: DropdownButtonFormField<String>(
                        value: step,
                        isExpanded: true,
                        style: const TextStyle(fontSize: 9, color: HelmPalette.graphite900),
                        decoration: InputDecoration(
                          isDense: true,
                          filled: true,
                          fillColor: Colors.white,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(HelmRadius.field),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(HelmRadius.field),
                            borderSide: BorderSide(color: HelmPalette.borderLight),
                          ),
                          contentPadding:
                              EdgeInsets.symmetric(vertical: 4, horizontal: 6),
                        ),
                        items: <DropdownMenuItem<String>>[
                          DropdownMenuItem<String>(value: '', child: Text('(Aucune étape)')),
                          for (int i = 1; i <= 9; i++)
                            DropdownMenuItem<String>(value: 'Étape $i', child: Text('Étape $i')),
                        ],
                        onChanged: (String? v) => setCell(() => step = v ?? ''),
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              Expanded(
                child: InkWell(
                  onTap: () => _saveEntry(
                    context,
                    day,
                    b,
                    existing,
                    subjectId,
                    customCtrl.text,
                    int.tryParse(durCtrl.text) ?? 30,
                    step,
                  ),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    decoration: BoxDecoration(
                      color: HelmPalette.navy700,
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Center(
                      child: Text(
                        existing == null ? '✓ Ajouter' : '✓ Modifier',
                        style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w900,
                            color: Colors.white),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 5),
              InkWell(
                onTap: () => setState(() => _cellForm = null),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: HelmPalette.borderLight),
                  ),
                  child: const Text('✕',
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                          color: HelmPalette.graphite700)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _normCode(String name) {
    final String normalized = name.toUpperCase().replaceAll(' ', '-');
    return normalized.length > 30
        ? normalized.substring(0, 30)
        : normalized;
  }

  Color _entryColor(String name) {
    const List<Color> palette = <Color>[
      HelmPalette.navy600,
      Color(0xFF059669),
      Color(0xFFD97706),
      Color(0xFF7C3AED),
      Color(0xFFDB2777),
      Color(0xFF0891B2),
      Color(0xFF65A30D),
    ];
    return palette[name.length % palette.length];
  }

  String _fmtTime(String? t) {
    if (t == null || t.length < 5) return t ?? '—';
    final String h = t.substring(0, 2);
    final String m = t.substring(3, 5);
    return '${int.parse(h)}h$m';
  }

  int _minutes(String hhmm) {
    final List<String> p = hhmm.split(':');
    if (p.length < 2) return 0;
    return (int.tryParse(p[0]) ?? 0) * 60 + (int.tryParse(p[1]) ?? 0);
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Actions éditeur
  // ═════════════════════════════════════════════════════════════════════════

  /// Assistant « Nouvelle EDT » (2 étapes : niveau → classes).
  Future<void> _createEdtWizard(BuildContext context) async {
    String? wizLevel = _levelId;
    final Set<String> picked = <String>{};
    final bool? ok = await pedaSheet<bool>(
      context,
      title: 'Nouvelle EDT',
      full: true,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          children: <Widget>[
            Text(
              'Étape 1 sur 2 — Sélectionnez le niveau scolaire',
              style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite700),
            ),
            const SizedBox(height: 8),
            PedaChipMulti(
              options: _levels
                  .map((PedaSchoolLevel l) => (l.id, l.display) as (String, String))
                  .toList(),
              selected: wizLevel == null ? <String>{} : <String>{wizLevel!},
              onToggle: (String id) => setModal(() {
                wizLevel = id;
                picked.clear();
              }),
            ),
            const SizedBox(height: 14),
            Text(
              'Étape 2 sur 2 — Sélectionnez la ou les classes',
              style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite700),
            ),
            const SizedBox(height: 8),
            if (wizLevel == null)
              Text('Choisissez d\u2019abord un niveau.',
                  style: const TextStyle(
                      fontSize: 11, fontStyle: FontStyle.italic, color: HelmPalette.graphite500))
            else
              Builder(builder: (BuildContext _) {
                // ⭐ 2026-12-14 — classes du niveau par ALIAS DE NOMS (parité
                //    web NewEdtWizard WIZARD_ALIASES ~2712-2724) — l'ancien
                //    filtre c.levelId == wizLevel comparait deux espaces
                //    d'UUID incompatibles → aucune classe proposée.
                final PedaSchoolLevel? wizLv = _levels
                    .where((PedaSchoolLevel l) => l.id == wizLevel)
                    .firstOrNull;
                final List<String> aliases = _aliasesForLevel(wizLv);
                final List<PedaClassroom> wizClasses = _classes
                    .where((PedaClassroom c) =>
                        aliases.contains(_normLevel(c.levelName)))
                    .toList();
                return PedaChipMulti(
                  options: wizClasses
                      .map((PedaClassroom c) => (c.id, c.name ?? 'Classe') as (String, String))
                      .toList(),
                  selected: picked,
                  onToggle: (String id) => setModal(() {
                    picked.contains(id) ? picked.remove(id) : picked.add(id);
                  }),
                );
              }),
            if (picked.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              PedaBanner(
                text: 'Seront créés / réutilisés : EDT {classe} {année} — '
                    '${picked.length} EDT existant(s) avec ce nom seront '
                    'réutilisés (pas de doublon).',
                icon: Icons.info_outline_rounded,
              ),
            ],
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                PedaButton(
                  label: '← Retour / Annuler',
                  small: true,
                  bg: const Color(0xFFF1F5F9),
                  fg: HelmPalette.graphite700,
                  onPressed: () => Navigator.of(ctx).pop(false),
                ),
                const SizedBox(width: 8),
                PedaButton(
                  label: picked.length > 1
                      ? 'Créer les ${picked.length} EDT'
                      : 'Créer l\u2019EDT',
                  busy: _busy,
                  onPressed: picked.isEmpty
                      ? null
                      : () => Navigator.of(ctx).pop(true),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      final String? yearId = pedaAcademicYearId(ref);
      final String yearLabel =
          ref.read(authControllerProvider).tenant?.academicYearName ?? '';
      for (final String classId in picked) {
        final PedaClassroom? c =
            _classes.where((PedaClassroom x) => x.id == classId).firstOrNull;
        if (c == null) continue;
        // ⭐ 2026-12-14 — réutilisation par NOM EXACT « EDT {classe} {année} »
        //    (parité web handleNewTimetable ~2840-2870) — l'ancien test
        //    t.className == c.name ne matchait jamais les EDT de l'assistant.
        final String expectedName = 'EDT ${c.name ?? ''} $yearLabel'.trim();
        final PedaTimetable? existing = _timetables
            .where((PedaTimetable t) => (t.label ?? '').trim() == expectedName)
            .firstOrNull;
        if (existing != null) {
          _activeEdtId = existing.id;
        } else {
          final Map<String, dynamic>? created = await _api!.createTimetable(
            <String, dynamic>{
              'academicYearId': yearId,
              'schoolLevelId': wizLevel,
              'name': 'EDT ${c.name} $yearLabel',
              'startDate': DateTime.now().toIso8601String().substring(0, 10),
            },
          );
          _activeEdtId =
              created?['id']?.toString() ?? created?['data']?['id']?.toString();
        }
        _selectedClasses
          ..clear()
          ..add(classId);
      }
      if (mounted) pedaToast(context, '${picked.length} EDT prêt(s) — sélectionnez une grille');
      await _load();
      if (_activeEdtId != null) await _refreshEntries();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _renameEdt(BuildContext context, PedaTimetable t) async {
    final TextEditingController ctrl =
        TextEditingController(text: t.label ?? t.className ?? '');
    await pedaSheet<void>(
      context,
      title: 'Renommer l\u2019emploi du temps',
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          shrinkWrap: true,
          children: <Widget>[
            PedaField(label: 'Nom de l\u2019EDT', controller: ctrl),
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
                  label: 'Renommer',
                  busy: _busy,
                  onPressed: () async {
                    if (ctrl.text.trim().isEmpty) return;
                    setState(() => _busy = true);
                    try {
                      await _api!.renameTimetable(t.id, ctrl.text.trim());
                      if (mounted) pedaToast(context, 'EDT renommé');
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

  Future<void> _deleteEdt(BuildContext context, PedaTimetable t) async {
    final bool ok = await pedaConfirm(
      context,
      title: 'Supprimer l\u2019EDT',
      message: 'Supprimer l\u2019emploi du temps « ${t.label ?? t.className} » '
          'et toutes ses séances ?',
      confirmLabel: 'Supprimer',
      danger: true,
    );
    if (!ok) return;
    try {
      await _api!.deleteTimetable(t.id);
      if (mounted) pedaToast(context, 'EDT supprimé');
      if (_activeEdtId == t.id) {
        setState(() {
          _activeEdtId = null;
          _entriesByClass.clear();
        });
      }
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    }
  }

  /// Ajout / modification d'une séance (réplication multi-classes jumelles).
  Future<void> _saveEntry(
    BuildContext context,
    int day,
    PedaTimeBlock b,
    PedaTimetableEntry? existing,
    String? subjectId,
    String customName,
    int duration,
    String step,
  ) async {
    final String? yearId = pedaAcademicYearId(ref);
    if (_activeEdtId == null || yearId == null) return;
    if (subjectId == null || subjectId == '__none__') {
      pedaToast(context, 'Choisissez une matière', error: true);
      return;
    }
    // Matière à la volée (✏️ Autre)
    String? subjId = subjectId;
    if (subjectId == '__CUSTOM__') {
      final String name = customName.trim();
      if (name.isEmpty) {
        pedaToast(context, 'Saisissez le nom de la matière', error: true);
        return;
      }
      try {
        final Map<String, dynamic>? created = await _api!.createSubject(
          <String, dynamic>{
            'academicYearId': yearId,
            'schoolLevelId': _levelId,
            'code': _normCode(name),
            'abbreviation': name.length > 5 ? name.substring(0, 5).toUpperCase() : name.toUpperCase(),
            'name': name,
            'coefficient': 1,
            'weeklyHours': 120,
          },
        );
        subjId = created?['id']?.toString() ?? created?['data']?['id']?.toString();
        if (subjId == null) return;
      } catch (e) {
        pedaToast(context, '$e', error: true);
        return;
      }
    }
    final int startMin = _minutes(b.start ?? '00:00');
    final int endMin = startMin + duration;
    final String startTime =
        '${(startMin ~/ 60).toString().padLeft(2, '0')}:${(startMin % 60).toString().padLeft(2, '0')}';
    final String endTime =
        '${(endMin ~/ 60).toString().padLeft(2, '0')}:${(endMin % 60).toString().padLeft(2, '0')}';
    setState(() => _busy = true);
    try {
      // ⭐ 2026-12-14 — PARITÉ WEB (~1757-1761) : ROUTAGE PAR CLASSE — chaque
      //    classe a SON EDT dédié (« EDT {classe} {année} », map de
      //    classTimetableMap) ; repli : l'EDT actif (anciens EDT de groupe).
      final Map<String, String> ttByClass = _classTimetableMap();
      final List<String> classIds =
          _selectedClasses.isEmpty ? <String>[''] : _selectedClasses.toList();
      for (final String classId in classIds) {
        final String ttId = ttByClass[classId] ?? _activeEdtId!;
        if (existing == null) {
          await _api!.createTimetableEntry(ttId, <String, dynamic>{
            'classId': classId,
            'subjectId': subjId,
            'dayOfWeek': day,
            'startTime': startTime,
            'endTime': endTime,
            'duration': duration,
            'timetableId': ttId,
            'academicYearId': yearId,
            'schoolLevelId': _levelId,
            if (step.isNotEmpty) 'step': step,
          });
        } else {
          await _api!.updateTimetableEntry(existing.id, <String, dynamic>{
            'subjectId': subjId,
            'dayOfWeek': day,
            'startTime': startTime,
            'endTime': endTime,
            'duration': duration,
            if (step.isNotEmpty) 'step': step,
          });
          break; // modification d'une entrée précise
        }
      }
      if (mounted) {
        pedaToast(context,
            existing == null ? 'Séance ajoutée' : 'Séance modifiée');
        setState(() => _cellForm = null);
      }
      await _refreshEntries();
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteEntry(BuildContext context, PedaTimetableEntry e) async {
    final bool ok = await pedaConfirm(
      context,
      title: 'Supprimer la séance',
      message: _selectedClasses.length > 1
          ? 'Supprimer cette séance dans les ${_selectedClasses.length} classes '
              'sélectionnées (contenu partagé) ?'
          : 'Supprimer cette séance ?',
      confirmLabel: 'Supprimer',
      danger: true,
    );
    if (!ok) return;
    try {
      await _api!.deleteTimetableEntry(e.id);
      if (mounted) {
        pedaToast(context,
            _selectedClasses.length > 1
                ? 'Supprimée dans les ${_selectedClasses.length} classes sélectionnées'
                : 'Séance supprimée');
      }
      await _refreshEntries();
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    }
  }

  Future<void> _exportPdf(BuildContext context) async {
    if (_activeEdtId == null) {
      pedaToast(context,
          'Sélectionnez au moins une classe et ajoutez une séance.', error: true);
      return;
    }
    // ⭐ 2026-12-11 — PDF via l'API directe (découplage Vercel).
    pedaPdfShare(
      context,
      'Emploi du temps (A4 paysage)',
      '/timetables/$_activeEdtId/export-pdf?classIds=${_selectedClasses.join(',')}',
    );
  }
}
