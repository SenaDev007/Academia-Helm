import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/theme/helm_palette.dart';
import '../../features/school/pedagogy/pedagogy_shared.dart' show PedaHtmlText;
import '../../shared/widgets/helm_widgets.dart';
import '../../shared/widgets/zoomable_table.dart';
import 'parent_repository.dart';
import 'parent_state.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module 5 « Cahier journal » — PARITÉ WEB STRICTE
// (/app/parent/cahier-journal, identique au cahier enseignant) :
//   GET /parent/weeks/:classId?academicYearId=          (semaines dispo)
//   GET /parent/cahier-journal/:classId?academicYearId=&weekStart=YYYY-MM-DD
// TABLEAU recto/verso — colonnes MATIÈRES GROUPÉES (Français, Mathématiques,
// Éducation scientifique et technologique, Éducation sociale, Éducation
// artistique + matières isolées), lignes LUN→VEN avec dates, contenu HTML
// affiché en texte riche épuré. Statut de validation + titulaire.
// ⭐ PAS d'observations du directeur (retirées pour le parent — comme le web).
// ═══════════════════════════════════════════════════════════════════════════

// ─── Groupes de matières — IDENTIQUES au CahierJournalTab enseignant ────────
const List<({String groupName, List<String> subjects})> kSubjectGroups =
    <({String groupName, List<String> subjects})>[
  (
    groupName: 'Français',
    subjects: <String>[
      'Dictée', 'Grammaire', 'Conjugaison', 'Lecture', 'Vocabulaire',
      'Orthographe', 'Expression écrite', 'Graphisme', 'Écriture',
      'Combinatoire', 'Communication orale', 'Exercices structuraux',
      'Dictee', 'Exercices Structuraux', 'Communication Orale',
      'Expression Ecrite',
    ],
  ),
  (
    groupName: 'Mathématiques',
    subjects: <String>[
      'Numération', 'Calcul', 'Géométrie', 'Mesure', 'Problèmes',
      'Calcul mental', 'Mathématiques', 'Maths',
    ],
  ),
  (
    groupName: 'Éducation scientifique et technologique',
    subjects: <String>[
      'Sciences', 'Histoire', 'Géographie', 'EPS', 'Éducation physique',
      'Éducation scientifique et technologique', 'Leçon de choses',
      'Sciences et technologie', 'EST', "Sciences d'éveil",
    ],
  ),
  (
    groupName: 'Éducation sociale',
    subjects: <String>[
      'Morale', 'Civisme', 'Histoire', 'Géographie', 'Geographie',
      'Education sociale', 'Éducation sociale',
    ],
  ),
  (
    groupName: 'Éducation artistique',
    subjects: <String>[
      'Chant', 'Poésie', 'Dessin', 'Compte', 'Couture', 'Atelier',
      'Art dramatique', 'Éducation artistique plastique',
      'Éducation artistique vivante', 'Education artistique plastique',
      'Education artistique vivante', 'Poesie',
    ],
  ),
];

const List<({int id, String key, String label})> kCahierDays =
    <({int id, String key, String label})>[
  (id: 1, key: 'lundi', label: 'LUNDI'),
  (id: 2, key: 'mardi', label: 'MARDI'),
  (id: 3, key: 'mercredi', label: 'MERCREDI'),
  (id: 4, key: 'jeudi', label: 'JEUDI'),
  (id: 5, key: 'vendredi', label: 'VENDREDI'),
];

/// Une colonne du tableau (groupée ou individuelle) — miroir TableColumn web.
class _CahierColumn {
  final String key;
  final List<String> subLabels;
  const _CahierColumn(this.key, this.subLabels);
}

class ParentCahierScreen extends ConsumerStatefulWidget {
  const ParentCahierScreen({super.key});

  @override
  ConsumerState<ParentCahierScreen> createState() => _ParentCahierScreenState();
}

class _ParentCahierScreenState extends ConsumerState<ParentCahierScreen> {
  bool _loading = true;
  String _error = '';
  String _weekStart = currentWeekStart();
  Map<String, dynamic> _data = const <String, dynamic>{};
  List<Map<String, dynamic>> _weeks = const <Map<String, dynamic>>[];
  // ⭐ 2026-12-14 — écoles bilingues : piste du journal actif + Scheme of
  //    Work de la piste anglophone (chargé à la demande).
  String _journalTrack = 'FR';
  bool _sowOpen = false;
  Map<String, dynamic>? _sow;

  Future<void> _loadSow() async {
    if (_sow != null) return;
    final List<Map<String, dynamic>> children = ref.read(childrenProvider);
    final String? yearId = ref.read(parentAcademicYearIdProvider);
    final int idx =
        clampIdx(ref.read(selectedChildIndexProvider) ?? 0, children.length - 1);
    if (children.isEmpty || yearId == null) return;
    final String classId = (children[idx]['classId'] ?? '').toString();
    if (classId.isEmpty) return;
    try {
      final Map<String, dynamic> sow = await ParentRepository(
        ref.read(apiClientProvider).dio,
      ).monthlyPlans(classId, yearId, documentType: 'SCHEME_OF_WORK');
      if (!mounted) return;
      setState(() => _sow = sow);
    } catch (_) {
      if (!mounted) return;
      setState(() => _sow = <String, dynamic>{'available': false});
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _load();
      _loadWeeks();
    });
  }

  Future<void> _load() async {
    final List<Map<String, dynamic>> children = ref.read(childrenProvider);
    final String? yearId = ref.read(parentAcademicYearIdProvider);
    final int idx =
        clampIdx(ref.read(selectedChildIndexProvider) ?? 0, children.length - 1);
    if (children.isEmpty || yearId == null) {
      if (!mounted) return;
      setState(() => _loading = false);
      return;
    }
    final String classId = (children[idx]['classId'] ?? '').toString();
    if (classId.isEmpty) {
      if (!mounted) return;
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final ParentRepository repo =
          ParentRepository(ref.read(apiClientProvider).dio);
      final Map<String, dynamic> data =
          await repo.cahierJournal(classId, yearId, weekStart: _weekStart);
      if (!mounted) return;
      setState(() {
        _data = data;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Impossible de charger le cahier journal de cette semaine.';
        _loading = false;
      });
    }
  }

  Future<void> _loadWeeks() async {
    final List<Map<String, dynamic>> children = ref.read(childrenProvider);
    final String? yearId = ref.read(parentAcademicYearIdProvider);
    final int idx =
        clampIdx(ref.read(selectedChildIndexProvider) ?? 0, children.length - 1);
    if (children.isEmpty || yearId == null) return;
    final String classId = (children[idx]['classId'] ?? '').toString();
    if (classId.isEmpty) return;
    try {
      final List<Map<String, dynamic>> weeks = await ParentRepository(
        ref.read(apiClientProvider).dio,
      ).weeks(classId, yearId);
      if (!mounted || weeks.isEmpty) return;
      setState(() => _weeks = weeks);
    } catch (_) {
      // Silencieux : la navigation par chips reste optionnelle.
    }
  }

  // ─── Construction des colonnes groupées (miroir buildGroupedColumns) ──────

  // ⭐ 2026-12-14 — écoles bilingues : journaux PAR PISTE (FR + EN).
  List<Map<String, dynamic>> get _journals {
    final dynamic raw = _data['journals'];
    if (raw is List) {
      return raw.whereType<Map<String, dynamic>>().toList(growable: false);
    }
    return const <Map<String, dynamic>>[];
  }

  bool get _bilingual {
    final List<Map<String, dynamic>> children = ref.watch(childrenProvider);
    final int idx = clampIdx(
        ref.watch(selectedChildIndexProvider) ?? 0, children.length - 1);
    return children.isNotEmpty && children[idx]['bilingualEnabled'] == true;
  }

  Map<String, dynamic> get _activeJournal {
    final List<Map<String, dynamic>> journals = _journals;
    if (journals.isEmpty) return const <String, dynamic>{};
    return journals.firstWhere(
      (Map<String, dynamic> j) =>
          (j['track'] ?? 'FR').toString() == _journalTrack,
      orElse: () => journals.first,
    );
  }

  Map<String, dynamic> get _entries {
    final Map<String, dynamic> active = _activeJournal;
    final dynamic raw =
        (active.isNotEmpty ? active['entries'] : null) ?? _data['entries'];
    if (raw is Map<String, dynamic>) return raw;
    if (raw is String && raw.isNotEmpty) {
      try {
        final dynamic parsed = jsonDecode(raw);
        if (parsed is Map<String, dynamic>) return parsed;
      } catch (_) {
        return const <String, dynamic>{};
      }
    }
    return const <String, dynamic>{};
  }

  List<String> _extractSubjects(Map<String, dynamic> entries) {
    final List<String> subjects = <String>[];
    final Set<String> seen = <String>{};
    for (final String dayKey in entries.keys) {
      final dynamic dayData = entries[dayKey];
      if (dayData is Map<String, dynamic>) {
        for (final String key in dayData.keys) {
          if (key != 'observations' &&
              key != 'directorObservation' &&
              key != '_key' &&
              seen.add(key)) {
            subjects.add(key);
          }
        }
      }
    }
    return subjects;
  }

  List<_CahierColumn> _groupedColumns(List<String> subjectNames) {
    final Set<String> used = <String>{};
    final List<_CahierColumn> result = <_CahierColumn>[];
    for (final ({String groupName, List<String> subjects}) group
        in kSubjectGroups) {
      final List<String> matching = subjectNames
          .where((String name) => group.subjects.any((String g) =>
              g.trim().toLowerCase() == name.trim().toLowerCase()))
          .toList();
      if (matching.isNotEmpty) {
        result.add(_CahierColumn(group.groupName, matching));
        used.addAll(matching.map((String s) => s.trim().toLowerCase()));
      }
    }
    for (final String s in subjectNames) {
      if (!used.contains(s.trim().toLowerCase())) {
        result.add(_CahierColumn(s, const <String>[]));
      }
    }
    return result;
  }

  String _entryContent(Map<String, dynamic> entries, String dayKey, String colKey) {
    final dynamic dayData = entries[dayKey];
    if (dayData is Map<String, dynamic>) {
      return (dayData[colKey] ?? '').toString();
    }
    return '';
  }

  String _plain(String s) {
    String r = s
        .replaceAll(RegExp(r'<br\s*/?>'), '\n')
        .replaceAll(RegExp(r'</(p|div|li|h[1-6])>'), '\n')
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .trim();
    return r;
  }

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> children = ref.watch(childrenProvider);
    final int? selected = ref.watch(selectedChildIndexProvider);

    ref.listen<int?>(selectedChildIndexProvider, (int? prev, int? next) {
      if (prev != next) {
        _load();
        _loadWeeks();
      }
    });

    final int idx = clampIdx(selected ?? 0, children.length - 1);
    final Map<String, dynamic> child =
        children.isNotEmpty ? children[idx] : const <String, dynamic>{};

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: <Widget>[
          FadeSlideIn(
            child: Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: HelmPalette.emeraldDeep.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(HelmRadius.field),
                  ),
                  child: const Icon(Icons.menu_book,
                      size: 20, color: HelmPalette.emeraldDeep),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Cahier journal',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                      Text(
                        (child['className'] ?? 'Classe non assignée').toString(),
                        style: TextStyle(
                          fontSize: 12,
                          color: HelmPalette.graphite500.withValues(alpha: 0.95),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (children.isEmpty)
            const ParentEmptyState(
              icon: Icons.groups,
              title: 'Aucun enfant lié à votre compte',
              message:
                  "Contactez l'administration de l'école pour lier vos enfants à votre compte.",
            )
          else if ((child['classId'] ?? '').toString().isEmpty)
            const ParentEmptyState(
              icon: Icons.class_outlined,
              title: 'Aucune classe rattachée',
              message:
                  "Cet enfant n'est pas encore rattaché à une classe pour l'année courante.",
            )
          else ...<Widget>[
            if (children.length > 1)
              FadeSlideIn(
                delay: const Duration(milliseconds: 40),
                child: ChildSelectorChips(),
              ),
            if (children.length > 1) const SizedBox(height: 14),

            // ── Navigation semaines ──
            FadeSlideIn(
              delay: const Duration(milliseconds: 80),
              child: HelmCard(
                padding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 10),
                child: Row(
                  children: <Widget>[
                    IconButton(
                      onPressed: () {
                        setState(
                            () => _weekStart = shiftWeek(_weekStart, -7));
                        _load();
                      },
                      icon: const Icon(Icons.chevron_left, size: 20),
                      color: HelmPalette.graphite700,
                      tooltip: 'Semaine précédente',
                    ),
                    Expanded(
                      child: Column(
                        children: <Widget>[
                          Text(
                            'Semaine du ${fmtDayMonth(_weekStart)}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.navy900,
                            ),
                          ),
                          Text(
                            'au ${fmtDayMonth(shiftWeek(_weekStart, 4))}',
                            style: TextStyle(
                              fontSize: 11,
                              color:
                                  HelmPalette.graphite500.withValues(alpha: 0.95),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () {
                        setState(
                            () => _weekStart = shiftWeek(_weekStart, 7));
                        _load();
                      },
                      icon: const Icon(Icons.chevron_right, size: 20),
                      color: HelmPalette.graphite700,
                      tooltip: 'Semaine suivante',
                    ),
                  ],
                ),
              ),
            ),

            // ── ⭐ 2026-12-14 — Bascule de piste (écoles bilingues) :
            //    journal FR ou EN, tenu par l'enseignant de la piste ──
            if (_bilingual && _journals.length > 1) ...<Widget>[
              const SizedBox(height: 10),
              SizedBox(
                height: 34,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: <Widget>[
                    for (final (String, String, bool) p in <(String, String, bool)>[
                      ('FR', 'Piste francophone', true),
                      ('EN', 'Piste anglophone',
                          _journals.any((Map<String, dynamic> j) =>
                              (j['track'] ?? 'FR').toString() == 'EN')),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: InkWell(
                          borderRadius:
                              BorderRadius.circular(HelmRadius.chip),
                          onTap: p.$3
                              ? () => setState(() => _journalTrack = p.$1)
                              : null,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: _journalTrack == p.$1
                                  ? HelmPalette.navySite
                                  : Colors.white,
                              borderRadius:
                                  BorderRadius.circular(HelmRadius.chip),
                              border: Border.all(
                                color: _journalTrack == p.$1
                                    ? HelmPalette.navySite
                                    : HelmPalette.borderLight,
                              ),
                            ),
                            child: Text(
                              p.$2 + (p.$3 ? '' : ' (à venir)'),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: _journalTrack == p.$1
                                    ? Colors.white
                                    : HelmPalette.graphite700,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],

            // ── Chips des semaines disponibles ──
            if (_weeks.isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              SizedBox(
                height: 34,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _weeks.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (BuildContext context, int i) {
                    final String ws =
                        (_weeks[i]['weekStart'] ?? '').toString();
                    final bool active = ws == _weekStart;
                    return InkWell(
                      borderRadius: BorderRadius.circular(HelmRadius.chip),
                      onTap: () {
                        if (ws.isEmpty) return;
                        setState(() => _weekStart = ws);
                        _load();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: active
                              ? HelmPalette.emeraldDeep
                              : Colors.white,
                          borderRadius:
                              BorderRadius.circular(HelmRadius.chip),
                          border: Border.all(
                            color: active
                                ? HelmPalette.emeraldDeep
                                : HelmPalette.borderLight,
                          ),
                        ),
                        child: Text(
                          fmtDayMonth(ws),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: active
                                ? Colors.white
                                : HelmPalette.graphite700,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
            const SizedBox(height: 14),
            _body(),
          ],
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return HelmCard(
        child: Column(
          children: <Widget>[
            const ShimmerBox(width: 200, height: 12),
            const SizedBox(height: 10),
            for (int i = 0; i < 3; i++) ...<Widget>[
              const ShimmerBox(width: double.infinity, height: 40, radius: HelmRadius.field),
              const SizedBox(height: 8),
            ],
          ],
        ),
      );
    }
    if (_error.isNotEmpty) {
      return ErrorPanel(message: _error, onRetry: _load);
    }
    if (_data.isEmpty || _data['available'] != true) {
      return ParentEmptyState(
        icon: Icons.menu_book_outlined,
        title: _data['message']?.toString() ??
            'Cahier journal non disponible pour cette semaine.',
        message:
            "Le cahier journal est rempli chaque semaine par l'enseignant titulaire.",
      );
    }

    final String className = (_data['className'] ?? '—').toString();
    final Map<String, dynamic> activeJournal = _activeJournal;
    final String? teacherName = (activeJournal['teacherName'] ??
            _data['teacherName'])
        ?.toString();
    final String status = (_data['status'] ?? '').toString();
    final Map<String, dynamic> entries = _entries;
    final List<String> subjectNames = _extractSubjects(entries);
    final List<_CahierColumn> columns = _groupedColumns(subjectNames);

    // Recto = 1re moitié des colonnes, Verso = 2de (miroir web).
    final int half = (columns.length / 2).ceil();
    final List<_CahierColumn> recto =
        columns.take(half).toList(growable: false);
    final List<_CahierColumn> verso =
        columns.skip(half).toList(growable: false);

    final DateTime? weekDate = DateTime.tryParse(_weekStart);

    return FadeSlideIn(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // ── En-tête cahier ──
          HelmCard(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const Icon(Icons.auto_stories,
                        size: 15, color: HelmPalette.graphite500),
                    const SizedBox(width: 6),
                    const Text('Classe : ',
                        style: TextStyle(
                            fontSize: 12.5, color: HelmPalette.graphite500)),
                    Text(
                      className,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                    const Spacer(),
                    statusBadge(_statusLabel(status), _statusColor(status),
                        fontSize: 10.5),
                  ],
                ),
                if (teacherName != null && teacherName.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Titulaire : $teacherName'
                      '${_journalTrack == 'EN' ? ' — Piste anglophone' : ''}',
                      style: TextStyle(
                        fontSize: 11,
                        color: HelmPalette.graphite500.withValues(alpha: 0.95),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // ── Titre + infos classe (identique enseignant) ──
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      'CAHIER JOURNAL',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.4,
                        color: HelmPalette.navy900,
                      ),
                    ),
                    Text(
                      'Nom de la classe : $className',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: HelmPalette.graphite500.withValues(alpha: 0.95),
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Text(
                    'Semaine du ${fmtDayMonth(_weekStart)}',
                    style: TextStyle(
                        fontSize: 11,
                        color: HelmPalette.graphite500.withValues(alpha: 0.95)),
                  ),
                  Text(
                    'au ${fmtDayMonth(shiftWeek(_weekStart, 4))}',
                    style: TextStyle(
                        fontSize: 11,
                        color: HelmPalette.graphite500.withValues(alpha: 0.95)),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),

          if (columns.isEmpty)
            const ParentEmptyState(
              icon: Icons.menu_book_outlined,
              title: 'Aucune entrée enregistrée',
              message:
                  "L'enseignant n'a pas encore rempli le cahier cette semaine.",
            )
          else ...<Widget>[
            // ── PAGE 1 — RECTO ──
            if (recto.isNotEmpty) ...<Widget>[
              _pageLabel('Page 1 — Recto'),
              _table(entries, recto, weekDate),
              const SizedBox(height: 16),
            ],
            // ── PAGE 2 — VERSO ──
            if (verso.isNotEmpty) ...<Widget>[
              _pageLabel('Page 2 — Verso'),
              _table(entries, verso, weekDate),
            ],
            // ⭐ PAS d'observations du directeur — retirées pour le parent.
          ],

          // ── ⭐ 2026-12-14 — Scheme of Work (piste anglophone, écoles
          //    bilingues) : mêmes documents que l'espace pédagogique EN. ──
          if (_bilingual) ...<Widget>[
            const SizedBox(height: 16),
            HelmCard(
              onTap: () {
                setState(() => _sowOpen = !_sowOpen);
                if (_sowOpen) _loadSow();
              },
              child: Row(
                children: <Widget>[
                  const Icon(Icons.public, size: 18, color: HelmPalette.navySite),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Scheme of Work — Piste anglophone',
                      style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900),
                    ),
                  ),
                  Icon(
                    _sowOpen
                        ? Icons.keyboard_arrow_up
                        : Icons.keyboard_arrow_down,
                    size: 18,
                    color: HelmPalette.graphite500,
                  ),
                ],
              ),
            ),
            if (_sowOpen) ...<Widget>[
              const SizedBox(height: 10),
              if (_sow == null)
                const Center(
                    child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: CircularProgressIndicator(strokeWidth: 2),
                ))
              else if (_sow!['available'] != true ||
                  (_sow!['plans'] as List?)?.isEmpty == true)
                HelmCard(
                  child: Text(
                    'Aucun Scheme of Work publié pour cette classe pour le moment.',
                    style: TextStyle(
                        fontSize: 12,
                        color: HelmPalette.graphite500.withValues(alpha: 0.95)),
                  ),
                )
              else
                for (final Map<String, dynamic> plan
                    in (_sow!['plans'] as List)
                        .whereType<Map<String, dynamic>>())
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: HelmCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  (plan['subject'] ?? '').toString(),
                                  style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                      color: HelmPalette.navy900),
                                ),
                              ),
                              Text(
                                ((plan['teacherName'] ?? '') as String)
                                        .isNotEmpty
                                    ? (plan['teacherName'] ?? '').toString()
                                    : '—',
                                style: TextStyle(
                                    fontSize: 10.5,
                                    color: HelmPalette.graphite500
                                        .withValues(alpha: 0.95)),
                              ),
                            ],
                          ),
                          const Divider(height: 12),
                          for (final Map<String, dynamic> cell
                              in ((plan['cells'] as List?) ?? const <dynamic>[])
                                  .whereType<Map<String, dynamic>>())
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  SizedBox(
                                    width: 92,
                                    child: Text(
                                      '${plan['month'] ?? ''} · W${cell['weekNumber'] ?? ''}',
                                      style: const TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w800,
                                          color: HelmPalette.navySite),
                                    ),
                                  ),
                                  Expanded(
                                    child: Text(
                                      (cell['content'] ?? '').toString(),
                                      style: TextStyle(
                                          fontSize: 10.5,
                                          color: HelmPalette.graphite700
                                              .withValues(alpha: 0.95)),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _pageLabel(String label) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.7,
          color: HelmPalette.graphite500.withValues(alpha: 0.9),
        ),
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════
  // TABLEAU — lignes jours × colonnes matières groupées (miroir web)
  // ═════════════════════════════════════════════════════════════════════

  static const double _kDayColWidth = 64;
  static const double _kColWidth = 176;

  Widget _table(Map<String, dynamic> entries, List<_CahierColumn> cols,
      DateTime? weekDate) {
    return HelmCard(
      padding: EdgeInsets.zero,
      child:       ZoomableTable(  // ⭐ pinch-zoom
        child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // ── En-tête : JOURS + colonnes ──
            Container(
              decoration: const BoxDecoration(
                color: Color(0xFFF1F5F9),
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(HelmRadius.card),
                  topRight: Radius.circular(HelmRadius.card),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _cell(
                    width: _kDayColWidth,
                    child: const Text(
                      'JOURS',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite700,
                      ),
                    ),
                  ),
                  for (final _CahierColumn col in cols)
                    Container(
                      width: _kColWidth,
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        border: Border.all(
                            color: HelmPalette.borderLight, width: 0.7),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            col.key.toUpperCase(),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.graphite700,
                            ),
                          ),
                          if (col.subLabels.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: Text(
                                col.subLabels.join(' · '),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 7.5,
                                  color: HelmPalette.graphite500
                                      .withValues(alpha: 0.9),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            // ── Lignes jours ──
            for (final ({int id, String key, String label}) day
                in kCahierDays)
              // ⭐ FIX : Row.stretch sous hauteur non bornée (ListView →
              //    HelmCard → scroll horizontal → Column) force chaque cellule
              //    du tableau à height = ∞ en release (asserts strippés) →
              //    page blanche infinie sous le cahier. IntrinsicHeight borne
              //    chaque ligne à la cellule la plus haute.
              IntrinsicHeight(
                child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Container(
                    width: _kDayColWidth,
                    padding: const EdgeInsets.all(6),
                    alignment: Alignment.topLeft,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      border: Border.all(
                          color: HelmPalette.borderLight, width: 0.7),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          day.label,
                          style: const TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite700,
                          ),
                        ),
                        if (weekDate != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              fmtDayMonth(shiftWeek(
                                  _weekStart, day.id - 1)),
                              style: TextStyle(
                                fontSize: 7.5,
                                color: HelmPalette.graphite500
                                    .withValues(alpha: 0.8),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  for (final _CahierColumn col in cols)
                    Container(
                      width: _kColWidth,
                      padding: const EdgeInsets.all(6),
                      alignment: Alignment.topLeft,
                      constraints: const BoxConstraints(minHeight: 64),
                      decoration: BoxDecoration(
                        border: Border.all(
                            color: HelmPalette.borderLight, width: 0.7),
                      ),
                      child: Builder(builder: (BuildContext ctx) {
                        // ⭐ 2026-12-16 — RENDU WEB STRICT (retour direction :
                        //    « au niveau de cahier journal, on n'a pas
                        //    exactement le même rendu comme au niveau web »)
                        //    : PedaHtmlText = miroir du dangerouslySetInnerHTML
                        //    web (gras/italique/souligné, puces <li>, tableaux
                        //    « a | b | c », images 🖼, entités décodées).
                        //    Avant : _plain() aplatisait TOUT en texte brut →
                        //    ni gras, ni puces, ni mise en forme.
                        final String content =
                            _entryContent(entries, day.key, col.key);
                        if (_plain(content).isEmpty) {
                          return Text(
                            '—',
                            style: TextStyle(
                              fontSize: 9,
                              color: HelmPalette.graphite500
                                  .withValues(alpha: 0.45),
                            ),
                          );
                        }
                        return PedaHtmlText(
                          html: content,
                          fontSize: 9.5,
                          color: HelmPalette.graphite700.withValues(alpha: 0.95),
                        );
                      }),
                    ),
                ],
                ),
              ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _cell({double? width, required Widget child}) {
    return Container(
      width: width,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        border: Border.all(color: HelmPalette.borderLight, width: 0.7),
      ),
      child: child,
    );
  }

  String _statusLabel(String status) {
    switch (status) {
      case 'VALIDATED':
        return 'Validé';
      case 'SUBMITTED':
        return 'En attente de validation';
      default:
        return status.isEmpty ? 'Brouillon' : status;
    }
  }

  Color _statusColor(String status) {
    switch (status) {
      case 'VALIDATED':
        return HelmPalette.emeraldDeep;
      case 'SUBMITTED':
        return HelmPalette.amber;
      default:
        return HelmPalette.graphite500;
    }
  }
}
