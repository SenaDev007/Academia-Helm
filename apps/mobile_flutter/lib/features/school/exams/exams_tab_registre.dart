import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_repository.dart';
import 'exams_scope.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Registre des notes » (refonte hiérarchique web).
//   1. Sélection d'une classe (auto-première)
//   2. Évaluations VALIDATED groupées par période (Trimestre → Type)
//   3. Tap sur une évaluation → tableau de détails EN LECTURE SEULE
//      (mêmes données que la GradingSheet web)
// ═══════════════════════════════════════════════════════════════════════════

class ExamsRegistreTab extends ConsumerStatefulWidget {
  const ExamsRegistreTab({super.key});

  @override
  ConsumerState<ExamsRegistreTab> createState() => _ExamsRegistreTabState();
}

class _ExamsRegistreTabState extends ConsumerState<ExamsRegistreTab> {
  ExamsRepository? _repo;
  bool _loading = true;

  /// Portée du module (niveau sélectionné à l'ÉTAPE 1).
  ExamScope? get _scope => examScopeOf(ref);
  String? _error;

  List<Map<String, dynamic>> _classes = const <Map<String, dynamic>>[];
  List<ExamEvaluation> _validated = const <ExamEvaluation>[];
  String? _classId;
  /// Évaluation ouverte en lecture seule (null = liste hiérarchique).
  ExamEvaluation? _openEval;
  List<GradeRow> _openGrades = const <GradeRow>[];
  bool _gradesLoading = false;

  @override
  void initState() {
    super.initState();
    ref.listenManual<ExamScopeState>(examScopeProvider, (ExamScopeState? prev, ExamScopeState next) {
      if (prev?.scope?.levelId != next.scope?.levelId) _load();
    });
    _load();
  }

  Future<void> _load() async {
    final ExamScope? scope = examScopeOf(ref);
    if (scope == null || scope.levelId.isEmpty) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _openEval = null;
    });
    try {
      final String? year = examsAcademicYearId(ref);
      if (year == null || year.isEmpty) {
        setState(() {
          _loading = false;
          _error = 'Aucune année académique active — veuillez sélectionner une année scolaire.';
        });
        return;
      }
      _repo ??= ExamsRepository(ref.read(apiClientProvider).dio);
      // ⭐ SCOPÉ niveau + piste — le registre d'un niveau ne montre QUE les
      // notes validées de CE niveau (miroir web registre/page).
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo!.classes(year),
        _repo!.evaluations(year, status: 'VALIDATED',
            schoolLevelId: scope.levelId, language: scope.language),
      ]);
      if (!mounted) return;
      // ⭐ Isolation stricte niveau + piste (miroir filterClassesForLevel web).
      final List<Map<String, dynamic>> levelClasses = filterClassesForLevel(
        res[0] as List<Map<String, dynamic>>,
        scope.levelId,
        scope.language,
      );
      sortClassesPedagogically(levelClasses, isEN: scope.isEN);
      setState(() {
        _classes = levelClasses;
        _validated = res[1] as List<ExamEvaluation>;
        if (_classId == null && _classes.isNotEmpty) _classId = '${_classes.first['id']}';
        _loading = false;
        if (_classes.isEmpty && _validated.isEmpty) {
          _error = 'Impossible de charger le registre — vérifiez la connexion puis réessayez.';
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur de chargement : $e';
        });
      }
    }
  }

  /// Évaluations validées de la classe — groupées par période puis type.
  Map<String, List<ExamEvaluation>> get _groupedByPeriod {
    final Map<String, List<ExamEvaluation>> out = <String, List<ExamEvaluation>>{};
    for (final ExamEvaluation e in _validated) {
      if (e.classId != _classId) continue;
      final String key = e.periodId ?? '—';
      out.putIfAbsent(key, () => <ExamEvaluation>[]).add(e);
    }
    return out;
  }

  Future<void> _open(ExamEvaluation ev) async {
    setState(() {
      _openEval = ev;
      _gradesLoading = true;
      _openGrades = const <GradeRow>[];
    });
    // ⭐ 2026-12-10 — grades() renvoie null si l'API a échoué : on traite ce
    // cas comme une liste vide (lecture seule ici), sans planter le tab.
    final List<GradeRow>? rows =
        await (_repo ?? ExamsRepository(ref.read(apiClientProvider).dio)).grades(ev.id);
    if (!mounted) return;
    setState(() {
      _openGrades = rows ?? const <GradeRow>[];
      _gradesLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          const ShimmerBox(width: double.infinity, height: 44, radius: 14),
          const SizedBox(height: 12),
          const ShimmerBox(width: double.infinity, height: 200, radius: 16),
        ],
      );
    }
    if (_error != null && _classes.isEmpty && _validated.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[ErrorPanel(message: _error!, onRetry: _load)],
      );
    }

    // ── Vue détail (lecture seule) ──
    if (_openEval != null) {
      return _buildDetail();
    }

    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: FilterRow(
            label: 'Classe',
            options: _classes,
            selectedId: _classId,
            idOf: (dynamic c) => '${(c as Map<String, dynamic>)['id']}',
            labelOf: (dynamic c) =>
                    classNameForScope(c as Map<String, dynamic>,
                    isEN: examScopeOf(ref)?.isEN ?? false),
            onSelect: (String id) => setState(() => _classId = id),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(child: _buildHierarchy()),
      ],
    );
  }

  Widget _buildHierarchy() {
    final Map<String, List<ExamEvaluation>> groups = _groupedByPeriod;
    final List<Map<String, dynamic>> cls = _classes
        .where((Map<String, dynamic> c) => '${c['id']}' == _classId)
        .toList();
    final String className = cls.isNotEmpty ? '${cls.first['name']}' : 'Classe';

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          SectionHeader(title: 'Registre des notes — $className (notes validées)'),
          if (groups.isEmpty)
            const EmptyState(
              message:
                  'Aucune note VALIDÉE pour cette classe — validez des évaluations dans l\u2019onglet Validation.',
              icon: Icons.assignment_outlined,
            )
          else
            ...groups.entries.map((MapEntry<String, List<ExamEvaluation>> entry) {
              final List<ExamEvaluation> evals = entry.value;
              final String periodName = evals.first.periodName ?? 'Période';
              // Sous-groupement par type d'évaluation (EM1, EM2, EC…).
              final Map<String, List<ExamEvaluation>> byType = <String, List<ExamEvaluation>>{};
              for (final ExamEvaluation e in evals) {
                final String t = e.evaluationTypeName ?? 'Évaluation';
                byType.putIfAbsent(t, () => <ExamEvaluation>[]).add(e);
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    margin: const EdgeInsets.only(top: 8, bottom: 6),
                    decoration: BoxDecoration(
                      color: HelmPalette.navySite.withValues(alpha: 0.07),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      periodName,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navySite,
                      ),
                    ),
                  ),
                  ...byType.entries.expand((MapEntry<String, List<ExamEvaluation>> t) => <Widget>[
                        Padding(
                          padding: const EdgeInsets.only(left: 8, top: 4, bottom: 4),
                          child: Text(
                            t.key,
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.graphite500,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                        ...t.value.map(_EvalTile),
                      ]),
                  const SizedBox(height: 6),
                ],
              );
            }),
        ],
      ),
    );
  }

  Widget _EvalTile(ExamEvaluation ev) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: () => _open(ev),
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.12)),
            ),
            child: Row(
              children: <Widget>[
                const Icon(Icons.lock, size: 14, color: HelmPalette.emeraldDeep),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        ev.displayTitle,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite900,
                        ),
                      ),
                      Text(
                        '${ev.subjectName ?? 'Matière'} · barème /${ev.maxScore % 1 == 0 ? ev.maxScore.toInt() : ev.maxScore} · ${ev.gradesCount} note(s)',
                        style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, size: 16, color: HelmPalette.graphite500),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ─── Détail lecture seule (miroir GradingSheet read-only) ──────────────────
  Widget _buildDetail() {
    final ExamEvaluation ev = _openEval!;
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: HelmCard(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: <Widget>[
                Material(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    onTap: () => setState(() => _openEval = null),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: HelmPalette.borderLight),
                      ),
                      child: const Icon(Icons.arrow_back, size: 16, color: HelmPalette.navySite),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        ev.displayTitle,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                      Text(
                        '${ev.className ?? 'Classe'} · ${ev.subjectName ?? 'Matière'} · lecture seule',
                        style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
                      ),
                    ],
                  ),
                ),
                evalStatusBadge(ev.status),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: _gradesLoading
              ? ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: <Widget>[
                    for (int i = 0; i < 6; i++) ...<Widget>[
                      const ShimmerBox(width: double.infinity, height: 44, radius: 12),
                      const SizedBox(height: 8),
                    ],
                  ],
                )
              : _openGrades.isEmpty
                  ? ListView(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      children: const <Widget>[
                        EmptyState(
                          message: 'Aucune note enregistrée pour cette évaluation.',
                          icon: Icons.grade_outlined,
                        ),
                      ],
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                      itemCount: _openGrades.length,
                      itemBuilder: (BuildContext context, int i) {
                        final GradeRow r = _openGrades[i];
                        // ⭐ 2026-12-10 — Parité absent/malade (miroir web/saisie) :
                        //    MALADE (violet) pour un élève malade, ABSENT (rouge) sinon.
                        final bool sick = r.isAbsent && r.absenceType == 'SICK';
                        return Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                          decoration: BoxDecoration(
                            color: sick
                                ? const Color(0xFFF5F3FF)
                                : r.isAbsent
                                    ? const Color(0xFFFFF1F2)
                                    : Colors.white,
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(
                              color: sick
                                  ? const Color(0xFFDDD6FE)
                                  : r.isAbsent
                                      ? const Color(0xFFFECDD3)
                                      : HelmPalette.borderLight,
                            ),
                          ),
                          child: Column(
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Text(
                                      r.studentName,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: r.isAbsent
                                            ? HelmPalette.graphite500
                                            : HelmPalette.graphite900,
                                        decoration:
                                            r.isAbsent ? TextDecoration.lineThrough : null,
                                      ),
                                    ),
                                  ),
                                  StatusBadge(
                                    label: r.isAbsent
                                        ? (sick ? 'MALADE' : 'ABSENT')
                                        : (r.score == null
                                            ? '—'
                                            : '/${ev.maxScore % 1 == 0 ? ev.maxScore.toInt() : ev.maxScore} · ${r.score! % 1 == 0 ? r.score!.toInt() : r.score!}'),
                                    bg: sick
                                        ? const Color(0xFFEDE9FE)
                                        : r.isAbsent
                                            ? const Color(0xFFFFE4E6)
                                            : const Color(0xFFDCFCE7),
                                    fg: sick
                                        ? const Color(0xFF6D28D9)
                                        : r.isAbsent
                                            ? const Color(0xFF9F1239)
                                            : const Color(0xFF166534),
                                  ),
                                ],
                              ),
                              // ⭐ 2026-12-11 — Parité Saisie des notes : bandeau
                              //    « MALADE » (violet) / « ABSENT » (rouge) sur TOUTE
                              //    la ligne de l'élève — exactement comme l'onglet
                              //    Saisie des notes (_GradeInputRow).
                              if (r.isAbsent) ...<Widget>[
                                const SizedBox(height: 6),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(vertical: 7),
                                  decoration: BoxDecoration(
                                    color: sick
                                        ? const Color(0xFF7C3AED)
                                        : const Color(0xFFB91C1C),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    sick ? 'MALADE' : 'ABSENT',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 2.2,
                                      color: Colors.white.withValues(alpha: 0.96),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
        ),
      ],
    );
  }
}
