import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_repository.dart';
import 'eps_subject.dart';
import 'exams_scope.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Récapitulatif trimestriel » (piste anglophone).
//
// Miroir du term-recap web (V10g) : First CA + Second CA + Examination
// = /100 par matière. Le calcul est identique à la page web :
//   • FCA /20 (First CA)   • SCA /20 (Second CA)   • Exam /60 (Examination)
//   • Total = FCA + SCA + Exam (plafonné à /100)
// Données réelles : évaluations VALIDATED de la classe + notes par évaluation.
// Pour les niveaux francophones, l'onglet explique le barème FR (moyennes
// pondérées par coefficient, visibles au registre).
// ═══════════════════════════════════════════════════════════════════════════

class ExamsRecapTab extends ConsumerStatefulWidget {
  const ExamsRecapTab({super.key});

  @override
  ConsumerState<ExamsRecapTab> createState() => _ExamsRecapTabState();
}

class _ExamsRecapTabState extends ConsumerState<ExamsRecapTab> {
  ExamsRepository? _repo;
  bool _loading = true;

  /// Portée du module (niveau sélectionné à l'ÉTAPE 1).
  ExamScope? get _scope => examScopeOf(ref);
  String? _error;

  List<Map<String, dynamic>> _classes = const <Map<String, dynamic>>[];
  List<ExamPeriod> _periods = const <ExamPeriod>[];
  List<ExamEvaluation> _validated = const <ExamEvaluation>[];
  String? _classId;
  String? _periodId;

  /// studentId → (nom, matricule, fca, sca, exam) — notes brutes par code type.
  List<_RecapRow> _rows = const <_RecapRow>[];
  bool _rowsLoading = false;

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
      _rows = const <_RecapRow>[];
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
      // ⭐ SCOPÉ niveau + piste — récap anglophone du niveau sélectionné
      // uniquement (miroir web recap/page).
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo!.classes(year, schoolLevelId: scope.levelId),
        _repo!.periods(year),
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
        _periods = res[1] as List<ExamPeriod>;
        _validated = res[2] as List<ExamEvaluation>;
        if (_classId == null && _classes.isNotEmpty) _classId = '${_classes.first['id']}';
        if (_periodId == null && _periods.isNotEmpty) _periodId = _periods.first.id;
        _loading = false;
        if (_classes.isEmpty && _validated.isEmpty) {
          _error = 'Impossible de charger le récapitulatif — vérifiez la connexion puis réessayez.';
        }
      });
      await _computeRows();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur de chargement : $e';
        });
      }
    }
  }

  /// Évaluations VALIDATED de la classe+période, par code de type anglophone.
  Map<String, List<ExamEvaluation>> get _evalsByCode {
    final Map<String, List<ExamEvaluation>> out = <String, List<ExamEvaluation>>{};
    for (final ExamEvaluation e in _validated) {
      if (e.classId != _classId) continue;
      if (_periodId != null && e.periodId != _periodId) continue;
      final String code = (e.evaluationTypeCode ?? '').toUpperCase();
      if (code.isEmpty) continue;
      out.putIfAbsent(code, () => <ExamEvaluation>[]).add(e);
    }
    return out;
  }

  Future<void> _computeRows() async {
    final Map<String, List<ExamEvaluation>> byCode = _evalsByCode;
    final List<ExamEvaluation> fca = byCode['FIRST_CA'] ?? byCode['FCA'] ?? const <ExamEvaluation>[];
    final List<ExamEvaluation> sca = byCode['SECOND_CA'] ?? byCode['SCA'] ?? const <ExamEvaluation>[];
    final List<ExamEvaluation> exam = byCode['EXAM'] ?? byCode['EXAMINATION'] ?? const <ExamEvaluation>[];
    if (fca.isEmpty && sca.isEmpty && exam.isEmpty) {
      setState(() => _rows = const <_RecapRow>[]);
      return;
    }
    setState(() => _rowsLoading = true);
    final ExamsRepository repo = _repo ?? ExamsRepository(ref.read(apiClientProvider).dio);

    // Chargement des notes par évaluation (parallel).
    // ⭐ FIX 2026-12-10 — la déclaration de `all` avait été supprimée par le
    //    lot grades()==null (bbb81ce4b) alors que ses 3 usages restaient :
    //    compile error « The getter 'all' isn't defined » → APK cassé.
    //    Réintroduite : toutes les évaluations du récap (FCA + SCA + EXAM).
    final List<ExamEvaluation> all = <ExamEvaluation>[...fca, ...sca, ...exam];
    // ⭐ 2026-12-10 — grades() renvoie null si l'API a échoué : filtrer les
    // null (l'évaluation est simplement ignorée dans le récapitulatif).
    final List<List<GradeRow>?> results = await Future.wait(
      all.map((ExamEvaluation e) => repo.grades(e.id)),
    );
    final List<List<GradeRow>> grades = results
        .map((List<GradeRow>? r) => r ?? const <GradeRow>[])
        .toList();

    final Map<String, _RecapRow> rows = <String, _RecapRow>{};
    for (int i = 0; i < all.length; i++) {
      final ExamEvaluation ev = all[i];
      final num max = ev.maxScore <= 0 ? 20 : ev.maxScore;
      final String code = (ev.evaluationTypeCode ?? '').toUpperCase();
      for (final GradeRow g in grades[i]) {
        final _RecapRow row = rows.putIfAbsent(
          g.studentId,
          () => _RecapRow(studentId: g.studentId, name: g.studentName, matricule: g.matricule),
        );
        // ⭐ 2026-12-29 — Santé & Sport : EPS d'un élève INAPTE → EXCLUE du
        //    total /100 et du classement (même pattern que isAbsent).
        final bool epsInapte = isEpsSubject(
              code: ev.subjectCode,
              name: ev.subjectName,
              abbreviation: ev.subjectAbbreviation,
            ) &&
            isSportInapte(g.sportAptitude);
        if (epsInapte || g.isAbsent || g.score == null) continue;
        // Ramener la note à la base canonique : FCA/20, SCA/20, Exam/60.
        final num scaled = g.score! / max;
        if (code == 'FIRST_CA' || code == 'FCA') {
          row.fca += (scaled * 20).round();
        } else if (code == 'SECOND_CA' || code == 'SCA') {
          row.sca += (scaled * 20).round();
        } else if (code == 'EXAM' || code == 'EXAMINATION') {
          row.exam += (scaled * 60).round();
        }
      }
    }
    final List<_RecapRow> list = rows.values.toList()..sort(_compareRows);
    if (!mounted) return;
    setState(() {
      _rows = list;
      _rowsLoading = false;
    });
  }

  int _compareRows(_RecapRow a, _RecapRow b) {
    final int ta = a.total;
    final int tb = b.total;
    if (ta != tb) return tb - ta; // décroissant par total /100
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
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
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Column(
            children: <Widget>[
              FilterRow(
                label: 'Classe',
                options: _classes,
                selectedId: _classId,
                idOf: (dynamic c) => '${(c as Map<String, dynamic>)['id']}',
                labelOf: (dynamic c) =>
                    classNameForScope(c as Map<String, dynamic>,
                    isEN: examScopeOf(ref)?.isEN ?? false),
                onSelect: (String id) {
                  setState(() => _classId = id);
                  _computeRows();
                },
              ),
              const SizedBox(height: 8),
              FilterRow(
                label: 'Période',
                options: _periods,
                selectedId: _periodId,
                idOf: (dynamic p) => (p as ExamPeriod).id,
                labelOf: (dynamic p) => (p as ExamPeriod).name,
                onSelect: (String id) {
                  setState(() => _periodId = id);
                  _computeRows();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(child: _buildTable()),
      ],
    );
  }

  Widget _buildTable() {
    if (_rowsLoading) {
      return ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: <Widget>[
          for (int i = 0; i < 6; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 40, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    if (_rows.isEmpty) {
      return ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: <Widget>[
          EmptyState(
            message:
                'Aucun récapitulatif disponible : il faut des évaluations VALIDATED '
                'de types First CA / Second CA / Examination pour la classe et la période.',
            icon: Icons.table_chart_outlined,
          ),
          const SizedBox(height: 12),
          HelmCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const <Widget>[
                Text(
                  'Barème anglophone',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: HelmPalette.navy900),
                ),
                SizedBox(height: 6),
                Text(
                  'First CA /20  +  Second CA /20  +  Examination /60  =  Total /100 '
                  'par matière. Le récapitulatif suit le classement par total décroissant.',
                  style: TextStyle(fontSize: 11, color: HelmPalette.graphite700, height: 1.4),
                ),
              ],
            ),
          ),
        ],
      );
    }
    return RefreshIndicator(
      onRefresh: _computeRows,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        itemCount: _rows.length,
        itemBuilder: (BuildContext context, int i) {
          final _RecapRow r = _rows[i];
          return _RecapTile(row: r, rank: i + 1);
        },
      ),
    );
  }
}

/// Ligne de récapitulatif (élève + FCA + SCA + Exam + Total).
class _RecapRow {
  final String studentId;
  final String name;
  final String? matricule;
  int fca = 0;
  int sca = 0;
  int exam = 0;

  _RecapRow({required this.studentId, required this.name, this.matricule});

  int get total {
    final int t = fca + sca + exam;
    return t > 100 ? 100 : t;
  }
}

class _RecapTile extends StatelessWidget {
  const _RecapTile({required this.row, required this.rank});

  final _RecapRow row;
  final int rank;

  @override
  Widget build(BuildContext context) {
    final Color totalColor = row.total >= 50
        ? HelmPalette.emeraldDeep
        : row.total >= 35
            ? HelmPalette.amber
            : HelmPalette.crimson500;
    return Container(
      margin: const EdgeInsets.only(bottom: 7),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 24,
            child: Text(
              '#$rank',
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w900,
                color: HelmPalette.graphite500,
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  row.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  'First CA ${row.fca} · Second CA ${row.sca} · Exam ${row.exam}',
                  style: const TextStyle(fontSize: 9.5, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: totalColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Text(
              '${row.total}/100',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w900,
                color: totalColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
