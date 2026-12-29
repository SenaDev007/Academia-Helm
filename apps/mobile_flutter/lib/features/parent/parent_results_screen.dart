import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/export/export_service.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import '../../shared/widgets/zoomable_table.dart';
import '../../shared/utils/eval_labels.dart';
// ⭐ 2026-12-29 — Santé & Sport : détection de l'aptitude sportive « INAPTE »
//    (helpers purs, aucune dépendance) sur les items du bulletin parent.
import '../school/exams/eps_subject.dart';
import 'parent_repository.dart';
import 'parent_state.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module 8 « Notes et Bulletins » — PARITÉ WEB STRICTE
// (/app/parent/results — 3 onglets) :
//   Onglet Notes : trimestres dépliables → évaluations (libellé ENRICHI
//     « Évaluation mensuelle 1 – mois d'octobre 2026 », miroir
//     enrichedEvalLabel web) → TABLEAU Matière | Note | Sur | Coef. |
//     Observation (score BRUT + /maxScore comme le web — plus de conversion
//     /20), badge ABS si absent, badges TS/S/PS colorés en maternelle.
//   Onglet Bulletins : ReportCard (moy, rang, publié le, reçu le) + tableau
//     Matière | Moyenne | Coef. | Rang | Appréciation + PDF partagé.
//   Onglet Examens nationaux : décision, moyenne /20, rang, mention,
//     matricule + relevé PDF.
// ═══════════════════════════════════════════════════════════════════════════

// ─── Libellés enrichis d'évaluation (miroir lib/evaluation-labels.ts) ──────

const Map<String, String> kEvalNamesFr = <String, String>{
  'EM1': 'Évaluation mensuelle 1',
  'EM2': 'Évaluation mensuelle 2',
  'EM3': 'Évaluation mensuelle 3',
  'EM4': 'Évaluation mensuelle 4',
  'EC': 'Évaluation certificative',
  'EP': 'Évaluation de passage',
  'INT1': 'Interrogation écrite 1',
  'INT2': 'Interrogation écrite 2',
  'IE1': 'Interrogation écrite 1',
  'IE2': 'Interrogation écrite 2',
  'DS1': 'Devoir surveillé 1',
  'DS2': 'Devoir surveillé 2',
  'FCA': 'First CA',
  'FIRST_CA': 'First CA',
  'SCA': 'Second CA',
  'SECOND_CA': 'Second CA',
  'EXAM': 'Examination',
  'EXAMINATION': 'Examination',
};

const List<String> kMonthsFr = <String>[
  'janvier', 'février', 'mars', 'avril', 'mai', 'juin',
  'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre',
];

/// « mois d'octobre 2026 » / « mois de novembre 2026 » (contraction devant
/// voyelle — miroir monthLabel du web).
String _monthLabelOf(DateTime d) {
  final String mois = kMonthsFr[d.month - 1];
  const String voyelles = 'aàâeéèêëiîïoôuûùyh';
  final String contraction =
      voyelles.contains(mois[0]) ? "d'$mois" : 'de $mois';
  return 'mois $contraction ${d.year}';
}

/// « Évaluation mensuelle 1 – mois d'octobre 2026 » — miroir
/// enrichedEvalLabel(code, name, [{evaluationDate, endDate}]).
/// ⭐ 2026-12-18 — le mois vient de la DATE DE FIN (endDate) quand elle est
/// connue : une évaluation du mois de novembre peut démarrer le 30 octobre.
/// ⭐ 2026-12-23 — [stripStoredMonth] : le evaluationTypeName STOCKÉ sur le
/// bulletin porte un mois figé à la génération (ancienne règle) — on le
/// retire avant recomposition pour que le mois affiché vienne UNIQUEMENT
/// des bornes de session de l'évaluation (evaluationStartDate/EndDate
/// renvoyées par /parent/results — même source que le module Examen).
String _stripStoredMonth(String? name) {
  if (name == null) return '';
  return name
      // Raw string DOUBLEMENT guillemetée : en Dart, une raw string r'...'
      // ne peut PAS contenir de guillemet échappé (aucun échappement n'y est
      // traité) — le guillemet fermait la chaîne et le '$' devenait une
      // interpolation → erreur de compilation.
      // Miroir exact du web : /\s*[–—-]\s*mois\s+d[e\u2019']?\s*.*$/i
      .replaceAll(
          RegExp(r"\s*[–—-]\s*mois\s+d[e\u2019']?\s*.*$", caseSensitive: false),
          '')
      .trim();
}

String _enrichedEvalLabel(
  String? code,
  String? name,
  String? evaluationDate, [
  String? endDate,
]) {
  String fullName;
  if (name != null && name.trim().isNotEmpty) {
    fullName = name.trim();
  } else if (code != null && kEvalNamesFr.containsKey(code.toUpperCase())) {
    fullName = kEvalNamesFr[code.toUpperCase()]!;
  } else {
    fullName = (name != null && name.isNotEmpty) ? name : (code ?? 'Évaluation');
  }
  final DateTime? d = evalEffectiveDateOf(
    endDate: endDate,
    evaluationDate: evaluationDate,
  );
  if (d != null) {
    return '$fullName – ${_monthLabelOf(d)}';
  }
  return fullName;
}

/// Couleur des badges qualitatifs maternelle (TS/S/PS — miroir web).
Color _qualitativeColor(String code) {
  switch (code) {
    case 'TS':
      return HelmPalette.emeraldDeep;
    case 'S':
      return HelmPalette.blue500;
    case 'PS':
      return HelmPalette.amber;
    default:
      return HelmPalette.graphite500;
  }
}

/// Couleur d'appréciation (miroir des classes text-* du web).
Color _appreciationColor(String a) {
  switch (a) {
    case 'Très Bien':
    case 'Très Satisfaisant':
      return HelmPalette.emeraldDeep;
    case 'Bien':
    case 'Satisfaisant':
      return HelmPalette.blue500;
    case 'Assez Bien':
      return const Color(0xFF0891B2); // cyan-600
    case 'Passable':
    case 'Peu Satisfaisant':
      return HelmPalette.amber;
    case 'Insuffisant':
    case 'Absent':
      return HelmPalette.crimson600;
    default:
      return HelmPalette.graphite500;
  }
}

class ParentResultsScreen extends ConsumerStatefulWidget {
  const ParentResultsScreen({super.key});

  @override
  ConsumerState<ParentResultsScreen> createState() =>
      _ParentResultsScreenState();
}

class _ParentResultsScreenState extends ConsumerState<ParentResultsScreen> {
  String _tab = 'grades'; // grades | bulletins | national
  bool _loading = true;
  // ⭐ 2026-12-14 — piste (écoles bilingues) : 'all' | 'FR' | 'EN'.
  String _trackFilter = 'all';
  bool _bilingual = false;
  String _error = '';
  List<Map<String, dynamic>> _grades = const <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _bulletins = const <Map<String, dynamic>>[];
  Map<String, dynamic> _national = const <String, dynamic>{};
  final Set<String> _openQuarters = <String>{};
  bool _autoExpanded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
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
    final String studentId = (children[idx]['id'] ?? '').toString();
    // ⭐ 2026-12-14 — mode bilingue (payload /parent/children).
    _bilingual = children[idx]['bilingualEnabled'] == true;
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final ParentRepository repo =
          ParentRepository(ref.read(apiClientProvider).dio);
      final List<dynamic> results = await Future.wait(<Future<dynamic>>[
        repo.grades(studentId, yearId),
        repo.results(studentId, yearId),
        repo.nationalExams(studentId),
      ]);
      if (!mounted) return;
      setState(() {
        _grades = (results[0] as List).cast<Map<String, dynamic>>();
        _bulletins = (results[1] as List).cast<Map<String, dynamic>>();
        _national = results[2] as Map<String, dynamic>;
        _autoExpanded = false;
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
        _error = 'Impossible de charger les notes et bulletins.';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> children = ref.watch(childrenProvider);
    final int? selected = ref.watch(selectedChildIndexProvider);

    ref.listen<int?>(selectedChildIndexProvider, (int? prev, int? next) {
      if (prev != next) _load();
    });

    final int idx = clampIdx(selected ?? 0, children.length - 1);
    final Map<String, dynamic> child =
        children.isNotEmpty ? children[idx] : const <String, dynamic>{};
    final String childName =
        '${(child['firstName'] ?? '').toString()} ${(child['lastName'] ?? '').toString()}';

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
                    color: const Color(0xFF9333EA).withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(HelmRadius.field),
                  ),
                  child: const Icon(Icons.description_outlined,
                      size: 20, color: Color(0xFF9333EA)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Notes et Bulletins',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                      Text(
                        childName,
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
          else ...<Widget>[
            if (children.length > 1)
              FadeSlideIn(
                delay: const Duration(milliseconds: 40),
                child: ChildSelectorChips(),
              ),
            if (children.length > 1) const SizedBox(height: 14),

            // ── Onglets principaux ──
            FadeSlideIn(
              delay: const Duration(milliseconds: 80),
              child: Row(
                children: <Widget>[
                  _mainTab('grades', 'Notes et Résultats', Icons.grade_outlined),
                  const SizedBox(width: 8),
                  _mainTab('bulletins', 'Bulletins', Icons.description_outlined),
                  const SizedBox(width: 8),
                  _mainTab('national', 'Examens nationaux', Icons.emoji_events_outlined),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _body(),
          ],
        ],
      ),
    );
  }

  Widget _mainTab(String id, String label, IconData icon) {
    final bool active = _tab == id;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(HelmRadius.field),
        onTap: () => setState(() => _tab = id),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: active ? const Color(0xFF7C3AED) : Colors.white,
            borderRadius: BorderRadius.circular(HelmRadius.field),
            border: Border.all(
              color:
                  active ? const Color(0xFF7C3AED) : HelmPalette.borderLight,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon,
                  size: 14,
                  color: active ? Colors.white : HelmPalette.graphite500),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: active ? Colors.white : HelmPalette.graphite700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return HelmCard(
        child: Column(
          children: <Widget>[
            const ShimmerBox(width: double.infinity, height: 56, radius: HelmRadius.field),
            const SizedBox(height: 12),
            for (int i = 0; i < 3; i++) ...<Widget>[
              const ShimmerBox(width: double.infinity, height: 34, radius: HelmRadius.field),
              const SizedBox(height: 8),
            ],
          ],
        ),
      );
    }
    if (_error.isNotEmpty) {
      return ErrorPanel(message: _error, onRetry: _load);
    }
    // ⭐ 2026-12-14 — Filtre par piste (écoles bilingues) au-dessus des onglets.
    //    ⚠️ rendu DANS un ListView → jamais d'Expanded ici (Column simple).
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (_bilingual)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SizedBox(
              height: 34,
              child: ListView(
                scrollDirection: Axis.horizontal,
                shrinkWrap: true,
                children: <Widget>[
                  for (final (String, String) p in <(String, String)>[
                    ('all', 'Toutes pistes'),
                    ('FR', 'Piste francophone'),
                    ('EN', 'Piste anglophone'),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(HelmRadius.chip),
                        onTap: () => setState(() => _trackFilter = p.$1),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: _trackFilter == p.$1
                                ? HelmPalette.navySite
                                : Colors.white,
                            borderRadius:
                                BorderRadius.circular(HelmRadius.chip),
                            border: Border.all(
                              color: _trackFilter == p.$1
                                  ? HelmPalette.navySite
                                  : HelmPalette.borderLight,
                            ),
                          ),
                          child: Text(
                            p.$2,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: _trackFilter == p.$1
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
          ),
        _tabBody(),
      ],
    );
  }

  Widget _tabBody() {
    switch (_tab) {
      case 'bulletins':
        return _bulletinsTab();
      case 'national':
        return _nationalTab();
      default:
        return _gradesTab();
    }
  }
  // ═════════════════════════════════════════════════════════════════════
  // Onglet Notes — trimestres dépliables → évaluations → TABLEAU (web)
  // ═════════════════════════════════════════════════════════════════════

  bool get _isMaternelle {
    // Détection par les données — miroir web : au moins une note qualitative.
    for (final Map<String, dynamic> q in _grades) {
      for (final Map<String, dynamic> e in _evalsOf(q)) {
        for (final Map<String, dynamic> s in _subjectsOf(e)) {
          if ((s['qualitativeCode'] ?? '').toString().isNotEmpty) return true;
        }
      }
    }
    return false;
  }

  List<Map<String, dynamic>> _evalsOf(Map<String, dynamic> quarter) {
    final List<Map<String, dynamic>> evals =
        ((quarter['evaluations'] as List?) ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .toList();
    // ⭐ 2026-12-14 — écoles bilingues : les groupes d'évaluation sont
    //    taggés language FR/EN par l'API parent (Evaluation.language) —
    //    filtrage PAR PISTE pour que le parent voie chaque piste séparément.
    if (_bilingual && _trackFilter != 'all') {
      return evals
          .where((Map<String, dynamic> e) =>
              ((e['language'] ?? 'FR').toString().toUpperCase()) ==
              _trackFilter)
          .toList();
    }
    return evals;
  }

  List<Map<String, dynamic>> _subjectsOf(Map<String, dynamic> evaluation) =>
      ((evaluation['subjects'] as List?) ?? const <dynamic>[])
          .whereType<Map<String, dynamic>>()
          .toList();

  Widget _gradesTab() {
    if (_grades.isEmpty) {
      return const ParentEmptyState(
        icon: Icons.grade_outlined,
        title: 'Aucune note disponible pour cette période.',
        message:
            "Les notes apparaîtront ici dès que l'enseignant aura saisi et validé les évaluations.",
      );
    }
    // ⭐ 2026-12-14 — trimestres filtrés par piste (les groupes vides
    //    disparaissent) + message dédié quand la piste n'a pas encore de notes.
    final List<Map<String, dynamic>> quarters =
        _bilingual && _trackFilter != 'all'
            ? _grades
                .where((Map<String, dynamic> q) => _evalsOf(q).isNotEmpty)
                .toList()
            : _grades;
    if (quarters.isEmpty) {
      return ParentEmptyState(
        icon: Icons.grade_outlined,
        title: _trackFilter == 'EN'
            ? 'Aucune note de la piste anglophone pour le moment.'
            : 'Aucune note de la piste francophone pour le moment.',
        message:
            'Elles apparaîtront dès que l\'enseignant de cette piste aura validé ses évaluations.',
      );
    }
    // Auto-expand du 1er trimestre (miroir web — expandedQuarters).
    if (!_autoExpanded && _grades.isNotEmpty) {
      _autoExpanded = true;
      _openQuarters
        ..clear()
        ..add((_grades.first['quarterId'] ?? 'q0').toString());
    }
    final bool maternelle = _isMaternelle;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (int i = 0; i < quarters.length; i++)
          FadeSlideIn(
            delay: Duration(milliseconds: clampIdx(i * 40, 240)),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _quarterCard(quarters[i], maternelle),
            ),
          ),
      ],
    );
  }

  Widget _quarterCard(Map<String, dynamic> quarter, bool maternelle) {
    final String qid = (quarter['quarterId'] ?? 'q').toString();
    final String quarterName = (quarter['quarterName'] ?? 'Trimestre').toString();
    final List<Map<String, dynamic>> evaluations = _evalsOf(quarter);
    final bool open = _openQuarters.contains(qid);
    // ⭐ 2026-12-18 — Libellés enrichis PAR TRIMESTRE avec mois par DATE DE
    //    FIN + anti-collision familiale (miroir web buildEvalLabels) : le
    //    mois de chaque type est résolu avec ceux des AUTRES types du
    //    trimestre — EM1 = octobre ⇒ EM2 = novembre, même si EM2 démarre le
    //    30 octobre.
    final Map<String, String> quarterLabels = buildEvalLabelsForScope(
      <EvalMonthInput>[
        for (final Map<String, dynamic> e in evaluations)
          EvalMonthInput(
            code: (e['evaluationTypeCode'] ?? '').toString(),
            name: (e['evaluationTypeName'] ?? '').toString(),
            endDate: (e['evaluationEndDate'] ?? '').toString(),
            evaluationDate: (e['evaluationDate'] ?? '').toString(),
          ),
      ],
    );

    return HelmCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: <Widget>[
          InkWell(
            borderRadius: BorderRadius.circular(HelmRadius.card),
            onTap: () => setState(() {
              if (open) {
                _openQuarters.remove(qid);
              } else {
                _openQuarters.add(qid);
              }
            }),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: <Widget>[
                  AnimatedRotation(
                    turns: open ? 0.25 : 0,
                    duration: const Duration(milliseconds: 160),
                    child: const Icon(Icons.chevron_right,
                        size: 20, color: HelmPalette.graphite500),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          quarterName,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.navy900,
                          ),
                        ),
                        Text(
                          '${evaluations.length} évaluation(s)',
                          style: TextStyle(
                            fontSize: 11,
                            color:
                                HelmPalette.graphite500.withValues(alpha: 0.95),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (open) ...<Widget>[
            const Divider(height: 1),
            for (int j = 0; j < evaluations.length; j++)
              _evaluationSection(evaluations[j], maternelle, quarterLabels),
          ],
        ],
      ),
    );
  }

  // ─── Évaluation : en-tête enrichi + tableau matières (miroir web) ─────────

  Widget _evaluationSection(
    Map<String, dynamic> e,
    bool maternelle,
    Map<String, String> quarterLabels,
  ) {
    final List<Map<String, dynamic>> subjects = _subjectsOf(e);
    final String code = (e['evaluationTypeCode'] ?? '').toString();

    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFF7C3AED).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(HelmRadius.chip),
                ),
                child: const Icon(Icons.menu_book_outlined,
                    size: 15, color: Color(0xFF7C3AED)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      // ⭐ 2026-12-18 — libellé collision-aware du trimestre
                      //    (mois par DATE DE FIN, EM1 = octobre ⇒ EM2 =
                      //    novembre), repli mono-évaluation.
                      (code.isNotEmpty ? quarterLabels[code.toUpperCase()] : null) ??
                          _enrichedEvalLabel(
                            code,
                            (e['evaluationTypeName'] ?? '').toString(),
                            (e['evaluationDate'] ?? '').toString(),
                            (e['evaluationEndDate'] ?? '').toString(),
                          ),
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite900,
                      ),
                    ),
                    if ((e['evaluationDate'] ?? '').toString().isNotEmpty)
                      Row(
                        children: <Widget>[
                          Icon(Icons.calendar_today_outlined,
                              size: 10,
                              color: HelmPalette.graphite500
                                  .withValues(alpha: 0.8)),
                          const SizedBox(width: 4),
                          Text(
                            fmtDateLong((e['evaluationDate'] ?? '').toString()),
                            style: TextStyle(
                              fontSize: 10,
                              color: HelmPalette.graphite500
                                  .withValues(alpha: 0.9),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // ── TABLEAU — Matière | Note | Sur | Coef. | Observation ──
                    ZoomableTable(  // ⭐ pinch-zoom
            child: Container(
            decoration: BoxDecoration(
              border: Border.all(color: HelmPalette.borderLight),
              borderRadius: BorderRadius.circular(HelmRadius.field),
            ),
            child: Column(
              children: <Widget>[
                // Ligne d'en-têtes
                Container(
                  decoration: const BoxDecoration(
                    color: Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.only(
                      topLeft: Radius.circular(HelmRadius.field),
                      topRight: Radius.circular(HelmRadius.field),
                    ),
                  ),
                  child: Row(
                    children: <Widget>[
                      _th('Matière', flex: 4, left: true),
                      _th(maternelle ? 'Appréciation' : 'Note', flex: 2),
                      if (!maternelle) _th('Sur', flex: 2),
                      _th('Coef.', flex: 2),
                      _th('Observation', flex: 3, left: true),
                    ],
                  ),
                ),
                // Lignes matières
                for (int i = 0; i < subjects.length; i++)
                  Container(
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(
                          color: HelmPalette.borderLight.withValues(alpha: 0.7),
                          width: 0.7,
                        ),
                      ),
                    ),
                    child: Row(
                      children: <Widget>[
                        _td(
                          flex: 4,
                          left: true,
                          child: Text(
                            (subjects[i]['subjectName'] ?? 'Matière').toString(),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: HelmPalette.graphite900,
                            ),
                          ),
                        ),
                        _td(
                          flex: 2,
                          child: _noteBadge(subjects[i], maternelle),
                        ),
                        if (!maternelle)
                          _td(
                            flex: 2,
                            child: Text(
                              '/${_fmtNum(subjects[i]['maxScore'])}',
                              style: TextStyle(
                                fontSize: 10.5,
                                color: HelmPalette.graphite500
                                    .withValues(alpha: 0.95),
                              ),
                            ),
                          ),
                        _td(
                          flex: 2,
                          child: Text(
                            _fmtNum(subjects[i]['coefficient']),
                            style: TextStyle(
                              fontSize: 10.5,
                              color: HelmPalette.graphite500
                                  .withValues(alpha: 0.95),
                            ),
                          ),
                        ),
                        _td(
                          flex: 3,
                          left: true,
                          child: Builder(builder: (BuildContext ctx) {
                            final String appr =
                                (subjects[i]['appreciation'] ?? '').toString();
                            if (appr.isEmpty) {
                              return Text(
                                '—',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: HelmPalette.graphite500
                                      .withValues(alpha: 0.6),
                                ),
                              );
                            }
                            return Row(
                              children: <Widget>[
                                Icon(Icons.emoji_events_outlined,
                                    size: 10,
                                    color: _appreciationColor(appr)),
                                const SizedBox(width: 3),
                                Expanded(
                                  child: Text(
                                    appr,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                      color: _appreciationColor(appr),
                                    ),
                                  ),
                                ),
                              ],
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
        ],
      ),
    );
  }

  Widget _th(String label, {int flex = 1, bool left = false}) {
    return Expanded(
      flex: flex,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
        child: Text(
          label.toUpperCase(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: left ? TextAlign.left : TextAlign.center,
          style: TextStyle(
            fontSize: 8.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.4,
            color: HelmPalette.graphite500.withValues(alpha: 0.95),
          ),
        ),
      ),
    );
  }

  Widget _td({required int flex, required Widget child, bool left = false}) {
    return Expanded(
      flex: flex,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        child: Align(
          alignment: left ? Alignment.centerLeft : Alignment.center,
          child: child,
        ),
      ),
    );
  }

  /// Note — miroir web : ABS si absent ; badges TS/S/PS (maternelle) ;
  /// sinon score BRUT coloré (≥ 10 émeraude sinon rouge) — plus de
  /// conversion /20 (la colonne « Sur » affiche le maxScore réel).
  Widget _noteBadge(Map<String, dynamic> s, bool maternelle) {
    if (s['isAbsent'] == true) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: HelmPalette.crimson600.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(HelmRadius.chip),
        ),
        child: const Text(
          'ABS',
          style: TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w800,
            color: HelmPalette.crimson600,
          ),
        ),
      );
    }
    final String qual = (s['qualitativeCode'] ?? '').toString();
    if (maternelle && qual.isNotEmpty) {
      final Color c = _qualitativeColor(qual);
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: c.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(HelmRadius.chip),
        ),
        child: Text(
          qual,
          style: TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w800,
            color: c,
          ),
        ),
      );
    }
    final dynamic score = s['score'];
    if (score is num) {
      final Color c = score >= 10 ? HelmPalette.emeraldDeep : HelmPalette.crimson600;
      return Text(
        score.toStringAsFixed(2),
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          color: c,
        ),
      );
    }
    return Text(
      '—',
      style: TextStyle(
        fontSize: 11,
        color: HelmPalette.graphite500.withValues(alpha: 0.7),
      ),
    );
  }

  String _fmtNum(dynamic v) {
    if (v is num) {
      return v == v.truncateToDouble()
          ? v.truncate().toString()
          : v.toStringAsFixed(2);
    }
    if (v is String && v.isNotEmpty) return v;
    return '—';
  }

  // ═════════════════════════════════════════════════════════════════════
  // Onglet Bulletins — ReportCards avec moyenne, rang, items, PDF
  // ═════════════════════════════════════════════════════════════════════

  Widget _bulletinsTab() {
    if (_bulletins.isEmpty) {
      return const ParentEmptyState(
        icon: Icons.description_outlined,
        title: 'Aucun bulletin disponible pour cette période.',
        message:
            "Les bulletins seront publiés par l'école après les compositions.",
      );
    }
    // ⭐ 2026-12-14 — écoles bilingues : bulletins PAR PISTE
    //    (ReportCard.language exposé par l'API parent).
    final List<Map<String, dynamic>> bulletins =
        _bilingual && _trackFilter != 'all'
            ? _bulletins.where((Map<String, dynamic> rc) {
                final String lang =
                    ((rc['language'] ?? 'FR').toString().toUpperCase());
                return lang == _trackFilter;
              }).toList()
            : _bulletins;
    if (bulletins.isEmpty) {
      return ParentEmptyState(
        icon: Icons.description_outlined,
        title: _trackFilter == 'EN'
            ? 'Aucun bulletin de la piste anglophone pour le moment.'
            : 'Aucun bulletin de la piste francophone pour le moment.',
        message:
            'Les bulletins de cette piste seront publiés par l\'école après les compositions.',
      );
    }
    // ⭐ 2026-12-23 — RÉCAP TRIMESTRIEL D'ABORD : par trimestre, le bulletin
    //    trimestriel (type QUARTERLY) précède les bulletins d'évaluations
    //    (EM1, EM2, EC…) — parité avec l'onglet « Bulletin trimestriel » du
    //    module Examen & Notes ; le récap des notes trimestrielles est donc
    //    visible au parent + son PDF téléchargeable, quel que soit le niveau
    //    (maternelle, primaire, secondaire).
    bulletins.sort((Map<String, dynamic> a, Map<String, dynamic> b) {
      final int qa = ((a['quarterNumber'] ?? 0) as num).toInt();
      final int qb = ((b['quarterNumber'] ?? 0) as num).toInt();
      if (qa != qb) return qa - qb;
      final bool ta = (a['type'] ?? '').toString() == 'QUARTERLY';
      final bool tb = (b['type'] ?? '').toString() == 'QUARTERLY';
      if (ta != tb) return ta ? -1 : 1;
      return ((a['evaluationTypeCode'] ?? '') as String)
          .compareTo((b['evaluationTypeCode'] ?? '') as String);
    });
    return Column(
      children: <Widget>[
        for (int i = 0; i < bulletins.length; i++)
          FadeSlideIn(
            delay: Duration(milliseconds: clampIdx(i * 40, 400)),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _bulletinCard(bulletins[i]),
            ),
          ),
      ],
    );
  }

  Widget _bulletinCard(Map<String, dynamic> rc) {
    final String quarter = (rc['quarterName'] ?? 'Bulletin').toString();
    // ⭐ 2026-12-23 — libellé RECALCULÉ (mois réel = date de FIN de session,
    //    miroir module Examen) : le nom stocké peut porter un mois obsolète.
    final String evalType = _enrichedEvalLabel(
      (rc['evaluationTypeCode'] ?? '').toString(),
      _stripStoredMonth((rc['evaluationTypeName'] ?? '').toString()),
      (rc['evaluationStartDate'] ?? rc['evaluationDate'] ?? '').toString(),
      (rc['evaluationEndDate'] ?? '').toString(),
    );
    final num? avg = rc['overallAverage'] is num ? rc['overallAverage'] as num : null;
    final num? rank = rc['rank'] is num ? rc['rank'] as num : null;
    final String type = (rc['type'] ?? '').toString();
    final List<Map<String, dynamic>> items =
        (rc['items'] as List? ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .toList();
    final String filePath = (rc['filePath'] ?? '').toString();
    final bool trimestriel = type == 'QUARTERLY';

    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      evalType.isEmpty ? quarter : '$quarter — $evalType',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                    Text(
                      '${trimestriel ? 'Bulletin trimestriel — récapitulatif des notes du trimestre' : (type.isEmpty ? 'Bulletin' : type)}'
                      '${(rc['publishedAt'] ?? '').toString().isNotEmpty ? ' · Publié le ${fmtDateLong(rc['publishedAt']?.toString())}' : ''}'
                      '${rc['status'] == 'PARENT_SENT' && (rc['sentToParentAt'] ?? '').toString().isNotEmpty ? ' · Reçu le ${fmtDateLong(rc['sentToParentAt']?.toString())}' : ''}',
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1.35,
                        color: HelmPalette.graphite500.withValues(alpha: 0.95),
                      ),
                    ),
                  ],
                ),
              ),
              if (avg != null)
                statusBadge('Moy. ${avg.toStringAsFixed(2)}/20',
                    HelmPalette.emeraldDeep, fontSize: 10.5),
              if (rank != null) ...<Widget>[
                const SizedBox(width: 6),
                statusBadge('Rang $rank', const Color(0xFF2563EB), fontSize: 10.5),
              ],
            ],
          ),
          if (items.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            // ── Tableau — Matière | Moyenne | Coef. | Rang | Appréciation ──
            // ⭐ PINCH-TO-ZOOM local (ZoomableTable) : en-tête + lignes.
            ZoomableTable(
              child: Column(
                children: <Widget>[
            Row(
              children: <Widget>[
                _th('Matière', flex: 4, left: true),
                _th('Moyenne', flex: 2),
                _th('Coef.', flex: 2),
                _th('Rang', flex: 2),
                _th('Appréciation', flex: 3, left: true),
              ],
            ),
            const Divider(height: 1),
            for (int i = 0; i < items.length; i++) ...<Widget>[
              Container(
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                      color: HelmPalette.borderLight.withValues(alpha: 0.7),
                      width: 0.7,
                    ),
                  ),
                ),
                child: Row(
                  children: <Widget>[
                    _td(
                      flex: 4,
                      left: true,
                      child: Text(
                        (items[i]['subjectName'] ?? '—').toString(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: HelmPalette.graphite900,
                        ),
                      ),
                    ),
                    _td(
                      flex: 2,
                      child: Builder(builder: (BuildContext ctx) {
                        final num? average =
                            items[i]['average'] is num ? items[i]['average'] as num : null;
                        // ⭐ 2026-12-29 — Santé & Sport : une matière EPS d'élève
                        //    INAPTE arrive avec comments = 'INAPTE' (average = 0)
                        //    → afficher « INAPTE » EN ROUGE au lieu de la moyenne.
                        final String commentsRaw =
                            (items[i]['comments'] ?? items[i]['appreciation'] ?? '')
                                .toString();
                        final bool inapteEps = isSportInapte(commentsRaw);
                        return Text(
                          inapteEps
                              ? 'INAPTE'
                              : (average == null ? '—' : average.toStringAsFixed(2)),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: inapteEps
                                ? HelmPalette.crimson600
                                : HelmPalette.graphite900,
                          ),
                        );
                      }),
                    ),
                    _td(
                      flex: 2,
                      child: Text(
                        _fmtNum(items[i]['coefficient']),
                        style: TextStyle(
                          fontSize: 10.5,
                          color: HelmPalette.graphite500.withValues(alpha: 0.95),
                        ),
                      ),
                    ),
                    _td(
                      flex: 2,
                      child: Text(
                        // ⭐ 2026-12-23 — rang matière : computedRank (calculé
                        //    côté API dans la classe) sinon rank stocké.
                        _fmtNum(items[i]['computedRank'] ?? items[i]['rank']),
                        style: TextStyle(
                          fontSize: 10.5,
                          color: HelmPalette.graphite500.withValues(alpha: 0.95),
                        ),
                      ),
                    ),
                    _td(
                      flex: 3,
                      left: true,
                      child: Text(
                        (items[i]['comments'] ?? '—').toString(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 9.5,
                          color: HelmPalette.graphite500.withValues(alpha: 0.95),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
                ],
              ),
            ),
          ],
          if (filePath.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            GradientButton(
              // ⭐ 2026-12-23 — « Télécharger le PDF » (fin du « Partager le
              //    bulletin » qui ne faisait rien) : le fichier est SAUVEGARDÉ
              //    dans Téléchargements publics + toast immédiat.
              label: 'Télécharger le PDF du bulletin',
              icon: Icons.picture_as_pdf_outlined,
              onPressed: () => _shareBulletinPdf(filePath, quarter),
              height: 42,
            ),
          ],
        ],
      ),
    );
  }

  /// ⭐ 2026-12-13 — le bulletin PDF est ENREGISTRÉ dans Téléchargements
  /// publics (plus de feuille de partage).
  /// ⭐ 2026-12-23 — TOAST IMMÉDIAT « téléchargement en cours » (retour
  /// promoteur : rien ne se passait visiblement pendant le fetch).
  Future<void> _shareBulletinPdf(String url, String quarter) async {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('Téléchargement du bulletin « $quarter » en cours…'),
      backgroundColor: HelmPalette.navySite,
      duration: const Duration(seconds: 3),
    ));
    await ExportService.downloadAndShare(
      context,
      null,
      client: ref.read(apiClientProvider),
      method: 'GET',
      path: url,
      fallbackFileName:
          'bulletin-${quarter.toLowerCase().replaceAll(RegExp(r'\s+'), '-')}.pdf',
      shareText: 'Bulletin « $quarter »',
    );
  }

  // ═════════════════════════════════════════════════════════════════════
  // Onglet Examens nationaux — décision, moyenne, mention, rang + relevé PDF
  // ═════════════════════════════════════════════════════════════════════

  Widget _nationalTab() {
    final List<Map<String, dynamic>> exams =
        (_national['exams'] as List? ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .toList();
    if (exams.isEmpty) {
      return ParentEmptyState(
        icon: Icons.emoji_events_outlined,
        title: 'Aucun examen national pour cet élève pour l\'instant',
        message: _national['message']?.toString() ??
            "Les résultats apparaîtront ici dès que l'école présente l'élève "
                "et que le patronat délibère.",
      );
    }
    return Column(
      children: <Widget>[
        for (int i = 0; i < exams.length; i++)
          FadeSlideIn(
            delay: Duration(milliseconds: clampIdx(i * 40, 400)),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _nationalCard(exams[i]),
            ),
          ),
      ],
    );
  }

  Widget _nationalCard(Map<String, dynamic> e) {
    final num? moyenne = (e['moyenne'] is num) ? e['moyenne'] as num : null;
    final String decisionLabel =
        (e['decisionLabel'] ?? e['decision'] ?? '—').toString();
    // ⭐ 2026-12-14 — PARITÉ web (results/page.tsx) : décision lue sur le
    //    champ `decision` (ADMIS / AJOURNE / EN_ATTENTE / …) et non sur le
    //    libellé ; les « cas du jury » (EN_ATTENTE) s'affichent en AMBRE comme
    //    sur le web (avant : tout ce qui n'est pas « admis » en rouge).
    final String decision = (e['decision'] ?? '').toString().toUpperCase();
    final String dl = decisionLabel.toLowerCase();
    final bool admitted = decision == 'ADMIS' ||
        (dl.contains('admis') && !dl.contains('ajourn'));
    final bool enAttente = decision == 'EN_ATTENTE' ||
        (!admitted && (dl.contains('jury') || dl.contains('attente')));
    final Color decisionColor = admitted
        ? HelmPalette.emeraldDeep
        : (enAttente ? HelmPalette.amber : HelmPalette.crimson600);
    final bool releve = e['releveDispatched'] == true;
    final num? rank = e['rank'] is num ? e['rank'] as num : null;
    final String totalCandidates = (e['totalCandidates'] ?? '').toString();

    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    // ⭐ 2026-12-14 — PARITÉ web : code de l'examen affiché à
                    //    côté du nom (« (BAC26-2026-00001) »).
                    Text.rich(
                      TextSpan(
                        text: (e['examName'] ?? 'Examen national').toString(),
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                        children: <TextSpan>[
                          if ((e['examCode'] ?? '').toString().isNotEmpty)
                            TextSpan(
                              text:
                                  '  (${(e['examCode'] ?? '').toString()})',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: HelmPalette.graphite500
                                    .withValues(alpha: 0.9),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Text(
                      <String>[
                        if ((e['academicYearLabel'] ?? '').toString().isNotEmpty)
                          "Session ${(e['academicYearLabel'] ?? '').toString()}",
                        if ((e['publishedAt'] ?? '').toString().isNotEmpty)
                          'publié le ${fmtDateLong(e['publishedAt']?.toString())}',
                        if (totalCandidates.isNotEmpty)
                          '$totalCandidates candidats',
                      ].join(' · '),
                      style: TextStyle(
                        fontSize: 10.5,
                        color: HelmPalette.graphite500.withValues(alpha: 0.95),
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              statusBadge(
                decisionLabel,
                decisionColor,
                fontSize: 10.5,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              _natStat('Moyenne',
                  moyenne == null ? '—' : '${moyenne.toStringAsFixed(2)} / 20',
                  admitted ? HelmPalette.emeraldDeep : HelmPalette.crimson600),
              _natStat('Rang',
                  rank == null ? '—' : '$rank${totalCandidates.isNotEmpty ? ' / $totalCandidates' : ''}',
                  HelmPalette.graphite700),
              _natStat('Mention', (e['mention'] ?? '—').toString(),
                  HelmPalette.graphite700),
              _natStat('Matricule', (e['matricule'] ?? '—').toString(),
                  HelmPalette.graphite700),
            ],
          ),
          if (releve &&
              (e['candidateId'] ?? '').toString().isNotEmpty &&
              (e['examId'] ?? '').toString().isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            GradientButton(
              label: 'Télécharger le relevé de notes officiel',
              icon: Icons.picture_as_pdf_outlined,
              onPressed: () => _shareReleve(e),
              height: 42,
            ),
          ],
        ],
      ),
    );
  }

  Widget _natStat(String label, String value, Color color) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 8,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.4,
              color: HelmPalette.graphite500.withValues(alpha: 0.85),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _shareReleve(Map<String, dynamic> e) async {
    final List<Map<String, dynamic>> children = ref.read(childrenProvider);
    if (children.isEmpty || !mounted) return;
    final int idx = clampIdx(
        ref.read(selectedChildIndexProvider) ?? 0, children.length - 1);
    final String studentId = (children[idx]['id'] ?? '').toString();
    await ExportService.downloadAndShare(
      context,
      null,
      client: ref.read(apiClientProvider),
      method: 'GET',
      path: '/parent/national-exams/$studentId/releve/${(e['candidateId'] ?? '').toString()}/pdf',
      query: <String, dynamic>{'examId': (e['examId'] ?? '').toString()},
      // ⭐ 2026-12-14 — PARITÉ web : même nom de fichier que le navigateur
      //    (Releve_{code}_{matricule}.pdf, cf. results/page.tsx).
      fallbackFileName:
          'Releve_${(e['examCode'] ?? 'examen').toString()}_${(e['matricule'] ?? '').toString()}.pdf',
      shareText:
          'Relevé de notes — ${(e['examName'] ?? 'Examen national').toString()}',
    );
  }
}
