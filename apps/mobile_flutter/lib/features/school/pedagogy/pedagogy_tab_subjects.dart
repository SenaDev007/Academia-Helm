import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'pedagogy_models2.dart';
import 'pedagogy_repository.dart';
import 'pedagogy_repository2.dart';
import 'pedagogy_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Matières & programmes » — réplique 1:1 de SubjectsWorkspace.tsx.
//   Sous-onglets : Catalogue Matières · Affectation Classes
//   • GET/POST/PUT/DELETE /subjects (+ suppression multiple séquentielle)
//   • GET /pedagogy/class-subjects + POST /bulk + PUT/{id} + DELETE/{id}
//   • GET /school-levels (filtres par CODE), /pedagogy/academic-structure/classes
//   • GET /pedagogy/academic-series — filtre piste FR/EN (bilingue)
//   Suggestions catalogue par niveau + affectation directe des classes.
// ═══════════════════════════════════════════════════════════════════════════

class PedagogySubjectsTab extends ConsumerStatefulWidget {
  const PedagogySubjectsTab({super.key});

  @override
  ConsumerState<PedagogySubjectsTab> createState() => _PedagogySubjectsTabState();
}

class _PedagogySubjectsTabState extends ConsumerState<PedagogySubjectsTab> {
  PedagogyRepository? _repo;
  PedagogyApi2? _api;
  bool _loading = true;
  String _subTab = 'catalogue';
  String _language = '';
  String _search = '';
  String _levelFilter = '';

  List<PedaSubject> _subjects = const <PedaSubject>[];
  List<PedaClassroom> _classes = const <PedaClassroom>[];
  List<PedaSeries> _series = const <PedaSeries>[];
  List<PedaLinkFull> _links = const <PedaLinkFull>[];
  List<PedaSchoolLevel> _levels = const <PedaSchoolLevel>[];
  final Set<String> _selected = <String>{};
  // Coefficient en cours d'édition inline (id lien → valeur)
  String? _editingLink;
  final TextEditingController _coefCtrl = TextEditingController();
  // Assistant d'affectation
  String? _wizLevel;
  final Set<String> _wizClasses = <String>{};
  final Set<String> _wizSubjects = <String>{};
  final TextEditingController _wizCoefCtrl = TextEditingController(text: '1');
  final TextEditingController _wizHoursCtrl = TextEditingController(text: '120');
  bool _wizUseSubjectCoef = true;
  bool _busy = false;
  bool _creating = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _coefCtrl.dispose();
    _wizCoefCtrl.dispose();
    _wizHoursCtrl.dispose();
    super.dispose();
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
      final PedagogyRepository repo = _repo!;
      final PedagogyApi2 api = _api!;
      final List<PedaSubject> subjects =
          await repo.subjects(yearId, language: _language.isEmpty ? null : _language);
      final List<dynamic> rest = await Future.wait(<Future<dynamic>>[
        repo.classes(yearId),
        repo.series(yearId),
        api.classSubjectsFull(yearId),
        api.schoolLevels(),
      ]);
      if (!mounted) return;
      setState(() {
        _subjects = subjects;
        _classes = rest[0] as List<PedaClassroom>;
        _series = rest[1] as List<PedaSeries>;
        _links = rest[2] as List<PedaLinkFull>;
        _levels = rest[3] as List<PedaSchoolLevel>;
        _loading = false;
        _selected.clear();
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  // ── Filtres (comme le web : recherche + chips niveau par CODE) ──
  List<PedaSubject> get _filteredSubjects {
    final String q = _search.trim().toLowerCase();
    return _subjects.where((PedaSubject s) {
      final bool okQ = q.isEmpty ||
          (s.name ?? '').toLowerCase().contains(q) ||
          (s.code ?? '').toLowerCase().contains(q);
      final bool okLevel = _levelFilter.isEmpty || _matchesLevel(s.schoolLevelId);
      return okQ && okLevel;
    }).toList();
  }

  bool _matchesLevel(String? subjectLevelId) {
    final PedaSchoolLevel? lv = _levels
        .where((PedaSchoolLevel l) => l.id == subjectLevelId)
        .firstOrNull;
    return lv?.id == _levelFilter;
  }

  List<PedaClassroom> get _filteredClasses {
    if (_levelFilter.isEmpty) return _classes;
    return _classes.where((PedaClassroom c) => c.levelId == _levelFilter).toList();
  }

  // ⭐ 2026-12-12 — parité web (SubjectsWorkspace.loadClassSubjects ~559-564) :
  //    en mode bilingue, filtrage CLIENT des liens classe↔matière par la langue
  //    de la matière liée (link.subject.language) selon la piste courante :
  //    EN → uniquement les matières EN ; FR → matières FR + sans langue
  //    (rétro-compat) ; '' (Toutes) → tous les liens.
  List<PedaLinkFull> get _filteredLinks {
    final String track = _language.toUpperCase();
    if (track.isEmpty) return _links;
    return _links.where((PedaLinkFull l) {
      final String linkLang = (l.subjectLanguage ?? '').toUpperCase();
      if (track == 'EN' && linkLang != 'EN') return false;
      if (track == 'FR' && linkLang == 'EN') return false;
      return true;
    }).toList();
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
          // ── En-tête : année + piste + bouton Nouvelle matière ──
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Année scolaire active',
                      style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.8,
                          color: HelmPalette.graphite500),
                    ),
                    Text(
                      ref.read(authControllerProvider).tenant?.academicYearName ?? '—',
                      style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite900),
                    ),
                  ],
                ),
              ),
              PedaButton(
                label: 'Nouvelle matière',
                icon: Icons.add_rounded,
                small: true,
                busy: _creating,
                onPressed: () => _openSubjectModal(context, null),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // ── Sous-onglets internes (labels exacts du web) ──
          PedaSubTabBar(
            tabs: const <(String, String)>[
              ('catalogue', 'Catalogue Matières'),
              ('classes', 'Affectation Classes'),
            ],
            active: _subTab,
            onSelect: (String id) => setState(() => _subTab = id),
          ),
          const SizedBox(height: 12),

          // ── Bandeau piste linguistique (si bilingue) ──
          PedaFilterRow(
            label: 'PISTE LINGUISTIQUE',
            options: const <(String, String)>[
              ('', 'Toutes'),
              ('FR', 'Français'),
              ('EN', 'English'),
            ],
            selectedId: _language,
            onSelect: (String id) {
              setState(() => _language = id);
              _load();
            },
          ),
          const SizedBox(height: 12),

          if (_subTab == 'catalogue') _catalogueView(context) else _classesView(context),

          const SizedBox(height: 16),
          // ── Bannière ORION (décorative, comme le web) ──
          PedaBanner(
            text: 'Intelligence Pédagogique ORION — Toutes les matières '
                'obligatoires sont couvertes. Le moteur d\u2019analyse vérifie '
                'la cohérence des affectations matière ↔ classe.',
            icon: Icons.auto_awesome_outlined,
            bg: const Color(0xFFF5F3FF),
            fg: const Color(0xFF5B21B6),
          ),
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // SOUS-ONGLET 1 — Catalogue Matières
  // ═════════════════════════════════════════════════════════════════════════
  Widget _catalogueView(BuildContext context) {
    final List<PedaSubject> list = _filteredSubjects;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        TextField(
          onChanged: (String v) => setState(() => _search = v),
          decoration: InputDecoration(
            hintText: 'Chercher une matière (Code, Nom, Abrév.)',
            prefixIcon: const Icon(Icons.search, size: 19),
            isDense: true,
            filled: true,
            fillColor: Colors.white,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: HelmPalette.borderLight),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: HelmPalette.borderLight),
            ),
          ),
        ),
        const SizedBox(height: 10),

        // ── Chips de niveau (Tous + par niveau, comparaison CODE) ──
        if (_levels.isNotEmpty)
          PedaFilterRow(
            label: 'NIVEAU',
            options: <(String, String)>[
              const ('', 'Tous'),
              ..._levels.map((PedaSchoolLevel l) =>
                  (l.id, l.display) as (String, String)),
            ],
            selectedId: _levelFilter,
            onSelect: (String id) => setState(() => _levelFilter = id),
          ),
        const SizedBox(height: 10),

        // ── Barre de sélection multiple (rose, comme le web) ──
        if (_selected.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF1F2),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFFDA4AF)),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: const BoxDecoration(
                      color: Color(0xFFE11D48), shape: BoxShape.circle),
                  child: Text(
                    '${_selected.length}',
                    style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: Colors.white),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'matière(s) sélectionnée(s)',
                    style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF9F1239)),
                  ),
                ),
                PedaButton(
                  label: 'Désélectionner',
                  small: true,
                  bg: Colors.white,
                  fg: const Color(0xFF9F1239),
                  onPressed: () => setState(() => _selected.clear()),
                ),
                const SizedBox(width: 6),
                PedaButton(
                  label: 'Supprimer ${_selected.length}',
                  small: true,
                  bg: const Color(0xFFE11D48),
                  onPressed: () => _bulkDelete(context),
                ),
              ],
            ),
          ),

        // ── Tableau du catalogue ──
        PedaSectionHeader(
            title: 'Catalogue des matières',
            trailing: PedaStatusBadge(
              label: '${list.length} matières',
              bg: const Color(0xFFEFF6FF),
              fg: HelmPalette.navy700,
            )),
        if (list.isEmpty)
          const PedaEmptyState(
            message: 'Aucune matière n\u2019est définie pour cette année scolaire.',
            icon: Icons.menu_book_outlined,
          )
        else
          PedaTable(
            headers: const <String>[
              'Matière', 'Niveau Scolaire', 'Volume Hebdo', 'Coefficient', 'Actions',
            ],
            widths: const <int>[4, 2, 2, 2, 3],
            minTableWidth: 520,
            rows: <List<Widget>>[
              for (final PedaSubject s in list)
                <Widget>[
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          SizedBox(
                            width: 18,
                            height: 18,
                            child: Checkbox(
                              value: _selected.contains(s.id),
                              activeColor: const Color(0xFFE11D48),
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              visualDensity: VisualDensity.compact,
                              onChanged: (bool? v) => setState(() {
                                v == true
                                    ? _selected.add(s.id)
                                    : _selected.remove(s.id);
                              }),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              s.name ?? 'Matière',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: HelmPalette.graphite900),
                            ),
                          ),
                          if (s.language != null) ...<Widget>[
                            const SizedBox(width: 5),
                            PedaStatusBadge(
                              label: s.language!,
                              bg: s.language == 'EN'
                                  ? const Color(0xFFFEF3C7)
                                  : const Color(0xFFDCFCE7),
                              fg: s.language == 'EN'
                                  ? const Color(0xFFB45309)
                                  : const Color(0xFF166534),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        (s.code ?? '').toUpperCase(),
                        style: const TextStyle(
                            fontSize: 9, color: HelmPalette.graphite500),
                      ),
                    ],
                  ),
                  pedaCellText(_levelLabel(s.schoolLevelId) ?? '—'),
                  pedaCellText('${s.weeklyHours}h',
                      color: HelmPalette.navy700),
                  pedaCellText(s.coefficient.toString(),
                      color: const Color(0xFFB45309)),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: <Widget>[
                      InkWell(
                        onTap: () => _openSubjectModal(context, s),
                        child: const Text('Modifier',
                            style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.navy700)),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () => _deleteSubject(context, s),
                        child: const Text('Supprimer',
                            style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFFE11D48))),
                      ),
                    ],
                  ),
                ],
            ],
          ),
        const SizedBox(height: 16),

        // ── Affectations des matières par classe (2e bloc du web) ──
        PedaSectionHeader(title: 'Affectation des matières par classe'),
        if (_filteredLinks.isEmpty)
          const PedaEmptyState(
            message: 'Aucune classe disponible pour cette année scolaire.',
            icon: Icons.groups_outlined,
          )
        else
          ..._classAssignmentBlocks(context),
      ],
    );
  }

  String? _levelLabel(String? levelId) {
    if (levelId == null) return null;
    for (final PedaSchoolLevel l in _levels) {
      if (l.id == levelId) return l.display;
    }
    return null;
  }

  List<Widget> _classAssignmentBlocks(BuildContext context) {
    final Map<String, List<PedaLinkFull>> byClass = <String, List<PedaLinkFull>>{};
    // ⭐ Parité web : liens filtrés par piste linguistique (loadClassSubjects).
    for (final PedaLinkFull l in _filteredLinks) {
      final String k = l.className ?? 'Sans classe';
      byClass.putIfAbsent(k, () => <PedaLinkFull>[]).add(l);
    }
    final List<String> keys = byClass.keys.toList()..sort();
    return <Widget>[
      for (final String className in keys)
        _ClassAssignBlock(
          className: className,
          links: byClass[className]!,
          editingId: _editingLink,
          coefCtrl: _coefCtrl,
          onStartEdit: (PedaLinkFull l) {
            setState(() {
              _editingLink = l.id;
              _coefCtrl.text = l.coefficient.toString();
            });
          },
          onSaveEdit: (PedaLinkFull l) => _saveLinkCoef(context, l),
          onCancelEdit: () => setState(() => _editingLink = null),
          onRemove: (PedaLinkFull l) => _removeLink(context, l),
        ),
    ];
  }

  // ═════════════════════════════════════════════════════════════════════════
  // SOUS-ONGLET 2 — Affectation Classes
  // ⭐ 2026-12-12 — VRAI TABLEAU (retour direction : « je veux de vrais
  //    tableaux dans tous les sous-onglets, avec des colonnes exactement
  //    comme au niveau de la version web ») — mêmes 5 colonnes que le web
  //    (SubjectsWorkspace « Table Classes Assignments ») : Classe | Série |
  //    Matières affectées | Volume Hebdo Total | Actions. Scroll horizontal
  //    du tableau (PedaTable) + vertical de la page.
  // ═════════════════════════════════════════════════════════════════════════
  Widget _classesView(BuildContext context) {
    final List<PedaClassroom> classes = _filteredClasses;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        PedaBanner(
          text: 'Affectation des Matières aux Classes — Gérez les coefficients '
              'et volumes horaires spécifiques pour chaque classe. Vous pouvez '
              'affecter des matières en masse ou retirer individuellement des '
              'matières affectées.',
          bg: const Color(0xFFFFFBEB),
          fg: const Color(0xFF92400E),
          icon: Icons.info_outline_rounded,
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                'Matières affectées par classe',
                style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900),
              ),
            ),
            PedaButton(
              label: 'Assistant d\u2019affectation',
              icon: Icons.auto_fix_high_outlined,
              small: true,
              onPressed: () => _openAssignWizard(context),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (_levels.isNotEmpty)
          PedaFilterRow(
            label: 'FILTRER PAR NIVEAU',
            options: <(String, String)>[
              const ('', 'Tous les niveaux'),
              ..._levels.map((PedaSchoolLevel l) =>
                  (l.id, l.display) as (String, String)),
            ],
            selectedId: _levelFilter,
            onSelect: (String id) => setState(() => _levelFilter = id),
          ),
        const SizedBox(height: 12),
        if (classes.isEmpty)
          const PedaEmptyState(
            message: 'Aucune classe disponible pour cette année scolaire.',
            icon: Icons.groups_outlined,
          )
        else
          PedaTable(
            headers: const <String>[
              'Classe', 'Série', 'Matières affectées', 'Volume Hebdo Total', 'Actions',
            ],
            widths: const <int>[2, 2, 6, 2, 3],
            minTableWidth: 680,
            rows: <List<Widget>>[
              for (final PedaClassroom c in classes) _classRowCells(context, c),
            ],
          ),
      ],
    );
  }

  List<Widget> _classRowCells(BuildContext context, PedaClassroom c) {
    final List<PedaLinkFull> links = _filteredLinks
        .where((PedaLinkFull l) => l.classId == c.id || l.className == c.name)
        .toList();
    final PedaSeries? serie = _series
        .where((PedaSeries s) =>
            s.name != null && (c.name ?? '').contains(s.name!))
        .firstOrNull;
    // ⚠️ Parité web : weeklyHours = volume TOTAL de la classe (identique pour
    //    toutes les matières d'une classe) → on prend le MAX, pas la somme.
    final num totalHours = links.isEmpty
        ? 0
        : links
            .map((PedaLinkFull l) => l.weeklyHours)
            .reduce((num a, num b) => a > b ? a : b);
    return <Widget>[
      // ── Classe ──
      pedaCellText(c.name ?? 'Classe', size: 12),
      // ── Série ──
      serie != null
          ? PedaStatusBadge(
              label: serie.name!,
              bg: const Color(0xFFE0E7FF),
              fg: const Color(0xFF3730A3),
            )
          : pedaCellText('—', bold: false, color: HelmPalette.graphite500),
      // ── Matières affectées (chips avec coefficient + retrait) ──
      links.isEmpty
          ? Text(
              'Aucune matière affectée',
              style: const TextStyle(
                  fontSize: 10.5,
                  fontStyle: FontStyle.italic,
                  color: HelmPalette.graphite500),
            )
          : Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final PedaLinkFull l in links)
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 9, vertical: 5),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: HelmPalette.borderLight),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          '${l.subjectName ?? '—'} (Coeff. ${l.coefficient})',
                          style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: HelmPalette.graphite700),
                        ),
                        const SizedBox(width: 5),
                        InkWell(
                          onTap: () => _removeLink(context, l),
                          child: const Icon(Icons.close_rounded,
                              size: 12, color: Color(0xFFE11D48)),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
      // ── Volume Hebdo Total ──
      Align(
        alignment: Alignment.center,
        child: Text(
          totalHours > 0 ? _fmtHours(totalHours) : '—',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            color: totalHours > 0
                ? HelmPalette.graphite900
                : HelmPalette.graphite500,
          ),
        ),
      ),
      // ── Actions (parité web : affecter · modifier · tout supprimer) ──
      Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: <Widget>[
          PedaIconBtn(
            icon: Icons.person_add_alt_1_outlined,
            tooltip: 'Affecter des matières',
            color: HelmPalette.navy700,
            bg: const Color(0xFFEFF6FF),
            onPressed: () => _openAssignWizard(context, presetClassId: c.id),
          ),
          const SizedBox(width: 4),
          PedaIconBtn(
            icon: Icons.edit_outlined,
            tooltip: links.isEmpty
                ? 'Aucune matière à modifier'
                : 'Modifier les affectations',
            color: links.isEmpty
                ? const Color(0xFFCBD5E1)
                : const Color(0xFFB45309),
            bg: links.isEmpty ? Colors.white : const Color(0xFFFFFBEB),
            onPressed: links.isEmpty
                ? null
                : () => _openAssignWizard(
                      context,
                      presetClassId: c.id,
                      presetSubjectIds: links
                          .map((PedaLinkFull l) => l.subjectId)
                          .whereType<String>()
                          .toSet(),
                    ),
          ),
          const SizedBox(width: 4),
          PedaIconBtn(
            icon: Icons.cleaning_services_outlined,
            tooltip: 'Supprimer toutes les affectations',
            color: links.isEmpty
                ? const Color(0xFFCBD5E1)
                : const Color(0xFFE11D48),
            onPressed: links.isEmpty
                ? null
                : () => _clearClassAssignments(context, c, links),
          ),
        ],
      ),
    ];
  }

  String _fmtHours(num minutes) {
    final int h = (minutes / 60).floor();
    final int m = minutes.toInt() % 60;
    return m == 0 ? '${h}h' : '${h}h${m.toString().padLeft(2, '0')}';
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Actions
  // ═════════════════════════════════════════════════════════════════════════

  /// Modal « Nouvelle Matière » / « Modifier la matière » (+ suggestions).
  Future<void> _openSubjectModal(BuildContext context, PedaSubject? existing) async {
    final TextEditingController codeCtrl =
        TextEditingController(text: existing?.code ?? '');
    final TextEditingController nameCtrl =
        TextEditingController(text: existing?.name ?? '');
    final TextEditingController abbrCtrl = TextEditingController();
    final TextEditingController coefCtrl =
        TextEditingController(text: existing?.coefficient.toString() ?? '1');
    final TextEditingController hoursCtrl =
        TextEditingController(text: (existing?.weeklyHours ?? 0).toString());
    String? levelId = existing?.schoolLevelId;
    final Set<String> targetClasses = <String>{};
    final Set<String> pickedSuggestions = <String>{};
    final Map<String, num> suggestionCoefs = <String, num>{};
    await pedaSheet<void>(
      context,
      title: existing == null ? 'Nouvelle Matière' : 'Modifier la matière',
      full: true,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) =>
            ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          shrinkWrap: true,
          children: <Widget>[
            PedaDropdown(
              label: 'Niveau Scolaire',
              required_: true,
              value: levelId,
              items: _levels.map((PedaSchoolLevel l) => (l.id, l.display)).toList(),
              onChanged: (String? v) => setModal(() => levelId = v),
            ),
            const SizedBox(height: 10),
            PedaField(
              label: 'Code Matière',
              controller: codeCtrl,
              hint: 'EX: MATH-01',
            ),
            const SizedBox(height: 10),
            PedaField(
              label: 'Nom de la matière',
              controller: nameCtrl,
              hint: 'Mathématiques',
            ),
            const SizedBox(height: 10),
            PedaField(
              label: 'Abréviation',
              controller: abbrCtrl,
              hint: 'EX: MATH',
            ),
            const SizedBox(height: 10),
            PedaField(
              label: 'Coefficient',
              controller: coefCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              hint: '1',
            ),
            const SizedBox(height: 10),
            PedaField(
              label: 'Volume Hebdo (minutes)',
              controller: hoursCtrl,
              keyboardType: TextInputType.number,
              hint: '120 (2h)',
            ),
            if (_language.isNotEmpty && existing == null) ...<Widget>[
              const SizedBox(height: 8),
              PedaBanner(
                text: 'La matière sera rattachée à la piste '
                    '${_language == 'EN' ? 'English (EN)' : 'Français (FR)'}.',
                icon: Icons.language_rounded,
              ),
            ],

            // ── Panneau : affecter directement aux classes ──
            if (levelId != null && existing == null) ...<Widget>[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF0FDF4),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF86EFAC)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        const Icon(Icons.check_circle_outline_rounded,
                            size: 15, color: Color(0xFF166534)),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            'Affecter directement aux classes (optionnel)',
                            style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF166534)),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    PedaChipMulti(
                      options: _classes
                          .where((PedaClassroom c) =>
                              c.levelId == levelId || _levelFilter.isEmpty)
                          .map((PedaClassroom c) => (c.id, c.name ?? 'Classe') as (String, String))
                          .toList(),
                      selected: targetClasses,
                      onToggle: (String id) => setModal(() {
                        targetClasses.contains(id)
                            ? targetClasses.remove(id)
                            : targetClasses.add(id);
                      }),
                    ),
                    if (targetClasses.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 6),
                      Text(
                        '${targetClasses.length} classe(s) ciblée(s)',
                        style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF166534)),
                      ),
                    ],
                  ],
                ),
              ),
            ],

            // ── Panneau : matières suggérées pour ce niveau ──
            if (existing == null && levelId != null) ...<Widget>[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFEEF2FF),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFA5B4FC)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        const Icon(Icons.lightbulb_outline_rounded,
                            size: 15, color: Color(0xFF3730A3)),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            'Matières suggérées pour ce niveau',
                            style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF3730A3)),
                          ),
                        ),
                        InkWell(
                          onTap: () => setModal(() {
                            final List<PedaSuggestedSubject> cat = _catalogFor(levelId);
                            if (pickedSuggestions.length == cat.length) {
                              pickedSuggestions.clear();
                            } else {
                              for (final PedaSuggestedSubject s in cat) {
                                pickedSuggestions.add(s.code);
                                suggestionCoefs[s.code] = 1;
                              }
                            }
                          }),
                          child: Text(
                            pickedSuggestions.isNotEmpty
                                ? 'Tout désélectionner'
                                : 'Tout sélectionner',
                            style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF4338CA)),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ..._catalogFor(levelId).map((PedaSuggestedSubject s) {
                      final bool exists = _subjects.any((PedaSubject e) =>
                          (e.code ?? '').toUpperCase() == s.code.toUpperCase());
                      final bool picked = pickedSuggestions.contains(s.code);
                      return Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding:
                            const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(
                          color: picked
                              ? const Color(0xFFE0E7FF)
                              : Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: picked
                                  ? const Color(0xFF818CF8)
                                  : HelmPalette.borderLight),
                        ),
                        child: Row(
                          children: <Widget>[
                            SizedBox(
                              width: 20,
                              height: 20,
                              child: Checkbox(
                                value: picked || exists,
                                activeColor: const Color(0xFF4338CA),
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                visualDensity: VisualDensity.compact,
                                onChanged: exists
                                    ? null
                                    : (bool? v) => setModal(() {
                                          v == true
                                              ? pickedSuggestions.add(s.code)
                                              : pickedSuggestions.remove(s.code);
                                          if (v == true) suggestionCoefs[s.code] = 1;
                                        }),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    '${s.code} · ${s.name}',
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: exists
                                          ? HelmPalette.graphite500
                                          : HelmPalette.graphite900,
                                      decoration:
                                          exists ? TextDecoration.lineThrough : null,
                                    ),
                                  ),
                                  if (s.abbr != null)
                                    Text('Abrév. : ${s.abbr}',
                                        style: const TextStyle(
                                            fontSize: 9,
                                            color: HelmPalette.graphite500)),
                                ],
                              ),
                            ),
                            if (exists)
                              const PedaStatusBadge(
                                label: 'Déjà ajoutée',
                                bg: Color(0xFFF1F5F9),
                                fg: Color(0xFF64748B),
                              )
                            else if (picked)
                              Container(
                                width: 56,
                                margin: const EdgeInsets.only(left: 6),
                                child: TextFormField(
                                  initialValue: '1',
                                  keyboardType: TextInputType.number,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(fontSize: 11),
                                  decoration: const InputDecoration(
                                    isDense: true,
                                    hintText: 'Coef.',
                                    contentPadding:
                                        EdgeInsets.symmetric(vertical: 6),
                                    border: OutlineInputBorder(),
                                  ),
                                  onChanged: (String v) => suggestionCoefs[s.code] =
                                      num.tryParse(v) ?? 1,
                                ),
                              ),
                          ],
                        ),
                      );
                    }),
                    if (pickedSuggestions.isNotEmpty)
                      PedaButton(
                        label: 'Enregistrer ${pickedSuggestions.length} matière(s)',
                        busy: _busy,
                        onPressed: () async {
                          await _bulkCreateSuggestions(
                            context,
                            levelId!,
                            pickedSuggestions,
                            suggestionCoefs,
                            targetClasses,
                            num.tryParse(hoursCtrl.text) ?? 120,
                          );
                          Navigator.of(ctx).pop();
                        },
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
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
                  label: existing == null ? 'Créer la matière' : 'Enregistrer',
                  busy: _busy,
                  onPressed: () async {
                    final String name = nameCtrl.text.trim();
                    if (name.isEmpty || levelId == null) {
                      pedaToast(ctx, 'Nom et niveau obligatoires', error: true);
                      return;
                    }
                    final String? yearId = pedaAcademicYearId(ref);
                    if (yearId == null) return;
                    setState(() => _busy = true);
                    try {
                      final Map<String, dynamic> body = <String, dynamic>{
                        'academicYearId': yearId,
                        'schoolLevelId': levelId,
                        'code': codeCtrl.text.trim().toUpperCase(),
                        'name': name,
                        if (abbrCtrl.text.trim().isNotEmpty)
                          'abbreviation': abbrCtrl.text.trim().toUpperCase(),
                        'coefficient': num.tryParse(coefCtrl.text) ?? 1,
                        'weeklyHours': num.tryParse(hoursCtrl.text) ?? 0,
                        if (_language.isNotEmpty) 'language': _language,
                      };
                      if (existing == null) {
                        final Map<String, dynamic>? created =
                            await _api!.createSubject(body);
                        final String? newId =
                            created?['id']?.toString() ?? created?['data']?['id']?.toString();
                        if (targetClasses.isNotEmpty && newId != null) {
                          await _api!.bulkClassSubjects(<String, dynamic>{
                            'academicYearId': yearId,
                            'classIds': targetClasses.toList(),
                            'subjectIds': <String>[newId],
                            'weeklyHours': num.tryParse(hoursCtrl.text) ?? 0,
                            'coefficient': num.tryParse(coefCtrl.text) ?? 1,
                            'useSubjectCoefficients': false,
                          });
                        }
                        if (mounted) pedaToast(context, 'Matière créée');
                      } else {
                        await _api!.updateSubject(existing.id, body);
                        if (mounted) pedaToast(context, 'Matière mise à jour');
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

  List<PedaSuggestedSubject> _catalogFor(String? levelId) {
    final PedaSchoolLevel? lv =
        _levels.where((PedaSchoolLevel l) => l.id == levelId).firstOrNull;
    final String key = pedaResolveLevelKey(lv?.code, lv?.name);
    if (_language == 'EN') return kPedaSubjectCatalog['EN']!;
    return kPedaSubjectCatalog[key]!;
  }

  /// Création groupée des suggestions + affectation aux classes ciblées.
  Future<void> _bulkCreateSuggestions(
    BuildContext context,
    String levelId,
    Set<String> picked,
    Map<String, num> coefs,
    Set<String> targetClasses,
    num weeklyHours,
  ) async {
    final String? yearId = pedaAcademicYearId(ref);
    if (yearId == null) return;
    setState(() => _busy = true);
    try {
      final List<PedaSuggestedSubject> cat = _catalogFor(levelId);
      final List<String> createdIds = <String>[];
      for (final PedaSuggestedSubject s in cat) {
        if (!picked.contains(s.code)) continue;
        final Map<String, dynamic>? created = await _api!.createSubject(
          <String, dynamic>{
            'academicYearId': yearId,
            'schoolLevelId': levelId,
            'code': s.code,
            'name': s.name,
            if (s.abbr != null) 'abbreviation': s.abbr,
            'coefficient': coefs[s.code] ?? 1,
            'weeklyHours': weeklyHours,
            if (_language.isNotEmpty) 'language': _language,
          },
        );
        final String? id =
            created?['id']?.toString() ?? created?['data']?['id']?.toString();
        if (id != null) createdIds.add(id);
      }
      if (createdIds.isNotEmpty && targetClasses.isNotEmpty) {
        await _api!.bulkClassSubjects(<String, dynamic>{
          'academicYearId': yearId,
          'classIds': targetClasses.toList(),
          'subjectIds': createdIds,
          'weeklyHours': weeklyHours,
          'coefficient': 1,
          'useSubjectCoefficients': true,
          'subjectCoefficients': <String, dynamic>{
            for (int i = 0; i < createdIds.length; i++)
              createdIds[i]: coefs[cat
                      .where((PedaSuggestedSubject s) => picked.contains(s.code))
                      .elementAt(i)
                      .code] ??
                  1,
          },
        });
      }
      if (mounted) pedaToast(context, '${createdIds.length} matière(s) créée(s)');
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteSubject(BuildContext context, PedaSubject s) async {
    final bool ok = await pedaConfirm(
      context,
      title: 'Supprimer la matière',
      message: 'Voulez-vous vraiment supprimer la matière « ${s.name} » ? '
          'Cette action est irréversible et affectera toutes les classes associées.',
      confirmLabel: 'Supprimer',
      danger: true,
    );
    if (!ok) return;
    try {
      await _api!.deleteSubject(s.id);
      if (mounted) pedaToast(context, 'Matière supprimée');
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    }
  }

  Future<void> _bulkDelete(BuildContext context) async {
    final int n = _selected.length;
    final bool ok = await pedaConfirm(
      context,
      title: 'Supprimer $n matière(s)',
      message: 'Cette action est irréversible. Les matières utilisées par des '
          'classes ne pourront pas être supprimées.',
      confirmLabel: 'Supprimer $n',
      danger: true,
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      for (final String id in _selected.toList()) {
        try {
          await _api!.deleteSubject(id);
        } catch (_) {/* continue comme Promise.allSettled */}
      }
      if (mounted) pedaToast(context, 'Suppression terminée');
      _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Édition inline du coefficient d'un lien (PUT /pedagogy/class-subjects/{id}).
  Future<void> _saveLinkCoef(BuildContext context, PedaLinkFull l) async {
    final num? coef = num.tryParse(_coefCtrl.text);
    if (coef == null) {
      setState(() => _editingLink = null);
      return;
    }
    try {
      await _api!.updateClassSubject(l.id, <String, dynamic>{'coefficient': coef});
      if (mounted) pedaToast(context, 'Coefficient mis à jour');
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    }
    if (mounted) setState(() => _editingLink = null);
  }

  Future<void> _removeLink(BuildContext context, PedaLinkFull l) async {
    final bool ok = await pedaConfirm(
      context,
      title: 'Retirer la matière de la classe',
      message: 'Voulez-vous vraiment retirer la matière « ${l.subjectName} » '
          'de cette classe ? Les enseignants affectés perdront automatiquement '
          'cette affectation.',
      confirmLabel: 'Retirer',
      danger: true,
    );
    if (!ok) return;
    try {
      await _api!.deleteClassSubject(l.id);
      if (mounted) pedaToast(context, 'Matière retirée');
      _load();
    } catch (e) {
      if (mounted) pedaToast(context, '$e', error: true);
    }
  }

  Future<void> _clearClassAssignments(
      BuildContext context, PedaClassroom c, List<PedaLinkFull> links) async {
    final bool ok = await pedaConfirm(
      context,
      title: 'Supprimer les affectations',
      message: 'Supprimer toutes les affectations de ${c.name} '
          '(${links.length} matière(s)) ?',
      confirmLabel: 'Supprimer tout',
      danger: true,
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      for (final PedaLinkFull l in links) {
        try {
          await _api!.deleteClassSubject(l.id);
        } catch (_) {}
      }
      if (mounted) pedaToast(context, 'Affectations supprimées');
      _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Assistant d'affectation en masse (POST /pedagogy/class-subjects/bulk).
  Future<void> _openAssignWizard(
      BuildContext context, {
      String? presetClassId,
      // ⭐ 2026-12-12 — parité web : bouton « Modifier les affectations » d'une
      //    ligne du tableau Classes → pré-sélection des matières déjà liées.
      Set<String> presetSubjectIds = const <String>{},
      }) async {
    _wizLevel = null;
    _wizClasses.clear();
    _wizSubjects.clear();
    if (presetClassId != null) _wizClasses.add(presetClassId);
    _wizSubjects.addAll(presetSubjectIds);
    _wizUseSubjectCoef = true;
    await pedaSheet<void>(
      context,
      title: 'Assistant d\u2019affectation en masse',
      full: true,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setModal) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          children: <Widget>[
            PedaBanner(
              text: 'Sélectionnez un niveau scolaire, puis les matières et '
                  'classes à affecter. Si une matière est déjà affectée à une '
                  'classe, elle sera ignorée (pas de doublon).',
              icon: Icons.info_outline_rounded,
            ),
            const SizedBox(height: 12),
            Text('Étape 1 : Niveau scolaire',
                style: const TextStyle(
                    fontSize: 11.5, fontWeight: FontWeight.w800, color: HelmPalette.graphite700)),
            const SizedBox(height: 6),
            PedaChipMulti(
              options:
                  _levels.map((PedaSchoolLevel l) => (l.id, l.display) as (String, String)).toList(),
              selected: _wizLevel == null ? <String>{} : <String>{_wizLevel!},
              onToggle: (String id) => setModal(() {
                _wizLevel = _wizLevel == id ? null : id;
                _wizClasses.clear();
                _wizSubjects.clear();
              }),
            ),
            const SizedBox(height: 12),

            // ── Étape 2 : classes ──
            Text('Étape 2 : Classes',
                style: const TextStyle(
                    fontSize: 11.5, fontWeight: FontWeight.w800, color: HelmPalette.graphite700)),
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                InkWell(
                  onTap: () => setModal(() {
                    if (_wizLevel != null) {
                      _wizClasses
                        ..clear()
                        ..addAll(_classes
                            .where((PedaClassroom c) => c.levelId == _wizLevel)
                            .map((PedaClassroom c) => c.id));
                    }
                  }),
                  child: const Text('Tout sélectionner',
                      style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy700)),
                ),
                const SizedBox(width: 12),
                InkWell(
                  onTap: () => setModal(() => _wizClasses.clear()),
                  child: const Text('Tout désélectionner',
                      style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite500)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (_wizLevel == null)
              Text('Choisissez d\u2019abord un niveau.',
                  style: const TextStyle(
                      fontSize: 11, fontStyle: FontStyle.italic, color: HelmPalette.graphite500))
            else
              PedaChipMulti(
                options: _classes
                    .where((PedaClassroom c) => c.levelId == _wizLevel)
                    .map((PedaClassroom c) => (c.id, c.name ?? 'Classe') as (String, String))
                    .toList(),
                selected: _wizClasses,
                onToggle: (String id) => setModal(() {
                  _wizClasses.contains(id)
                      ? _wizClasses.remove(id)
                      : _wizClasses.add(id);
                }),
              ),
            const SizedBox(height: 12),

            // ── Étape 3 : matières ──
            Text('Étape 3 : Matières',
                style: const TextStyle(
                    fontSize: 11.5, fontWeight: FontWeight.w800, color: HelmPalette.graphite700)),
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                InkWell(
                  onTap: () => setModal(() {
                    if (_wizLevel != null) {
                      _wizSubjects
                        ..clear()
                        ..addAll(_subjects
                            .where((PedaSubject s) => s.schoolLevelId == _wizLevel)
                            .map((PedaSubject s) => s.id));
                    }
                  }),
                  child: const Text('Tout sélectionner',
                      style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy700)),
                ),
                const SizedBox(width: 12),
                InkWell(
                  onTap: () => setModal(() => _wizSubjects.clear()),
                  child: const Text('Tout désélectionner',
                      style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite500)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (_wizLevel != null)
              PedaChipMulti(
                options: _subjects
                    .where((PedaSubject s) => s.schoolLevelId == _wizLevel)
                    .map((PedaSubject s) => (s.id, '${s.name} (${s.code})') as (String, String))
                    .toList(),
                selected: _wizSubjects,
                onToggle: (String id) => setModal(() {
                  _wizSubjects.contains(id)
                      ? _wizSubjects.remove(id)
                      : _wizSubjects.add(id);
                }),
              ),
            const SizedBox(height: 12),

            Row(
              children: <Widget>[
                Expanded(
                  child: PedaField(
                    label: 'Coefficient Global',
                    controller: _wizCoefCtrl,
                    keyboardType: TextInputType.number,
                    enabled: !_wizUseSubjectCoef,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: PedaField(
                    label: 'Heures Hebdo (min)',
                    controller: _wizHoursCtrl,
                    keyboardType: TextInputType.number,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              value: _wizUseSubjectCoef,
              activeColor: const Color(0xFF166534),
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
              title: Text(
                'Utiliser le coefficient défini sur chaque matière',
                style: const TextStyle(
                    fontSize: 11.5, fontWeight: FontWeight.w700, color: HelmPalette.graphite900),
              ),
              subtitle: Text(
                'Les coefficients saisis lors de la création des matières sont '
                'repris automatiquement. Décochez pour forcer le coefficient global.',
                style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
              ),
              onChanged: (bool? v) => setModal(() => _wizUseSubjectCoef = v == true),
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
                  label: 'Affecter en masse',
                  busy: _busy,
                  onPressed: _wizClasses.isEmpty || _wizSubjects.isEmpty
                      ? null
                      : () async {
                          final String? yearId = pedaAcademicYearId(ref);
                          if (yearId == null) return;
                          setState(() => _busy = true);
                          try {
                            await _api!.bulkClassSubjects(<String, dynamic>{
                              'academicYearId': yearId,
                              'classIds': _wizClasses.toList(),
                              'subjectIds': _wizSubjects.toList(),
                              'weeklyHours': num.tryParse(_wizHoursCtrl.text) ?? 120,
                              'coefficient': num.tryParse(_wizCoefCtrl.text) ?? 1,
                              'useSubjectCoefficients': _wizUseSubjectCoef,
                            });
                            if (mounted) {
                              pedaToast(context,
                                  'Affectation en masse effectuée avec succès.');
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
}

/// Bloc repliable « classe » du 2e bloc catalogue — sous-tableau avec
/// coefficient éditable inline (parité du web).
class _ClassAssignBlock extends StatefulWidget {
  const _ClassAssignBlock({
    required this.className,
    required this.links,
    required this.editingId,
    required this.coefCtrl,
    required this.onStartEdit,
    required this.onSaveEdit,
    required this.onCancelEdit,
    required this.onRemove,
  });

  final String className;
  final List<PedaLinkFull> links;
  final String? editingId;
  final TextEditingController coefCtrl;
  final ValueChanged<PedaLinkFull> onStartEdit;
  final ValueChanged<PedaLinkFull> onSaveEdit;
  final VoidCallback onCancelEdit;
  final ValueChanged<PedaLinkFull> onRemove;

  @override
  State<_ClassAssignBlock> createState() => _ClassAssignBlockState();
}

class _ClassAssignBlockState extends State<_ClassAssignBlock> {
  bool _open = false;
  final Set<String> _selectedLinks = <String>{};

  @override
  Widget build(BuildContext context) {
    final List<PedaLinkFull> links = widget.links;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        children: <Widget>[
          InkWell(
            onTap: () => setState(() => _open = !_open),
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: <Widget>[
                  Icon(
                    _open
                        ? Icons.keyboard_arrow_down_rounded
                        : Icons.keyboard_arrow_right_rounded,
                    size: 18,
                    color: HelmPalette.graphite500,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.className,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite900),
                    ),
                  ),
                  PedaStatusBadge(
                    label: '${links.length} matière(s)',
                    bg: const Color(0xFFEFF6FF),
                    fg: HelmPalette.navy700,
                  ),
                ],
              ),
            ),
          ),
          if (_open) ...<Widget>[
            if (_selectedLinks.isNotEmpty)
              Container(
                margin: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF1F2),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        '${_selectedLinks.length} matière(s) sélectionnée(s) sur ${links.length}',
                        style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF9F1239)),
                      ),
                    ),
                    PedaButton(
                      label: 'Supprimer (${_selectedLinks.length})',
                      small: true,
                      bg: const Color(0xFFE11D48),
                      onPressed: () {
                        for (final PedaLinkFull l in links) {
                          if (_selectedLinks.contains(l.id)) widget.onRemove(l);
                        }
                        _selectedLinks.clear();
                      },
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
              child: PedaTable(
                headers: const <String>['Matière', 'Coefficient', 'Volume Hebdo', 'Actions'],
                widths: const <int>[4, 2, 2, 2],
                minTableWidth: 380,
                rows: <List<Widget>>[
                  for (final PedaLinkFull l in links)
                    <Widget>[
                      Row(
                        children: <Widget>[
                          SizedBox(
                            width: 18,
                            height: 18,
                            child: Checkbox(
                              value: _selectedLinks.contains(l.id),
                              activeColor: const Color(0xFFE11D48),
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              visualDensity: VisualDensity.compact,
                              onChanged: (bool? v) => setState(() {
                                v == true
                                    ? _selectedLinks.add(l.id)
                                    : _selectedLinks.remove(l.id);
                              }),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              l.subjectName ?? '—',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: HelmPalette.graphite900),
                            ),
                          ),
                        ],
                      ),
                      widget.editingId == l.id
                          ? Row(
                              children: <Widget>[
                                Expanded(
                                  child: TextFormField(
                                    controller: widget.coefCtrl,
                                    keyboardType: TextInputType.number,
                                    style: const TextStyle(fontSize: 10.5),
                                    decoration: const InputDecoration(
                                      isDense: true,
                                      contentPadding:
                                          EdgeInsets.symmetric(vertical: 6, horizontal: 6),
                                      border: OutlineInputBorder(),
                                    ),
                                  ),
                                ),
                                InkWell(
                                  onTap: () => widget.onSaveEdit(l),
                                  child: const Icon(Icons.check_rounded,
                                      size: 15, color: Color(0xFF16A34A)),
                                ),
                                InkWell(
                                  onTap: widget.onCancelEdit,
                                  child: const Icon(Icons.close_rounded,
                                      size: 15, color: Color(0xFF9F1239)),
                                ),
                              ],
                            )
                          : InkWell(
                              onTap: () => widget.onStartEdit(l),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFE0E7FF),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '${l.coefficient}',
                                  style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w900,
                                      color: Color(0xFF3730A3)),
                                ),
                              ),
                            ),
                      pedaCellText('${l.weeklyHours.toInt()} min',
                          bold: false,
                          color: HelmPalette.graphite500),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: <Widget>[
                          PedaIconBtn(
                            icon: Icons.edit_outlined,
                            tooltip: 'Modifier le coefficient',
                            size: 26,
                            iconSize: 13,
                            onPressed: () => widget.onStartEdit(l),
                          ),
                          const SizedBox(width: 5),
                          PedaIconBtn(
                            icon: Icons.delete_outline_rounded,
                            tooltip: 'Supprimer cette matière',
                            size: 26,
                            iconSize: 13,
                            color: const Color(0xFFE11D48),
                            bg: const Color(0xFFFFF1F2),
                            onPressed: () => widget.onRemove(l),
                          ),
                        ],
                      ),
                    ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
