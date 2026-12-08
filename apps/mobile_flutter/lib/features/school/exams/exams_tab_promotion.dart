import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_repository.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Promotion & Redoublement ».
// Données RÉELLES de fin d'année :
//   • GET /institutional-exams/dashboard/performance-by-level
//     (moyenne générale, taux de réussite ≥10/20, élèves à risque, nb évaluations
//      — calculées sur StudentPeriodAverage par niveau scolaire)
//   • Évaluations VALIDATED par classe (consolidation du conseil)
// Les décisions élève par élève (Admis / Redouble) se saisissent dans le
// portail web puis s'appliquent via POST /exams/promotion/apply.
// ═══════════════════════════════════════════════════════════════════════════

class _LevelPerformance {
  final String levelId;
  final String levelCode;
  final String levelLabel;
  final num average;
  final int passRate;
  final int studentsAtRisk;
  final int totalExams;

  const _LevelPerformance({
    required this.levelId,
    required this.levelCode,
    required this.levelLabel,
    required this.average,
    required this.passRate,
    required this.studentsAtRisk,
    required this.totalExams,
  });

  factory _LevelPerformance.fromJson(Map<String, dynamic> json) {
    num _n(dynamic v) =>
        v is num ? v : (v is String ? num.tryParse(v) ?? 0 : 0);
    int _i(dynamic v) => _n(v).toInt();
    return _LevelPerformance(
      levelId: '${json['levelId'] ?? ''}',
      levelCode: '${json['levelCode'] ?? ''}',
      levelLabel: '${json['levelLabel'] ?? json['levelName'] ?? 'Niveau'}',
      average: _n(json['average']),
      passRate: _i(json['passRate']),
      studentsAtRisk: _i(json['studentsAtRisk']),
      totalExams: _i(json['totalExams']),
    );
  }
}

class ExamsPromotionTab extends ConsumerStatefulWidget {
  const ExamsPromotionTab({super.key});

  @override
  ConsumerState<ExamsPromotionTab> createState() => _ExamsPromotionTabState();
}

class _ExamsPromotionTabState extends ConsumerState<ExamsPromotionTab> {
  ExamsRepository? _repo;
  bool _loading = true;
  String? _error;
  List<_LevelPerformance> _levels = const <_LevelPerformance>[];
  int _validatedCount = 0;
  bool _applying = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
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
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo!.performanceByLevel(year),
        _repo!.evaluations(year, status: 'VALIDATED'),
      ]);
      if (!mounted) return;
      final List<_LevelPerformance> levels =
          (res[0] as List<Map<String, dynamic>>).map(_LevelPerformance.fromJson).toList();
      final List<ExamEvaluation> validated = res[1] as List<ExamEvaluation>;
      setState(() {
        _levels = levels;
        _validatedCount = validated.length;
        _loading = false;
        if (levels.isEmpty && validated.isEmpty) {
          _error = 'Impossible de charger les données de promotion — vérifiez la connexion puis réessayez.';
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

  Future<void> _openDecisions() async {
    setState(() => _applying = true);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (!mounted) return;
    setState(() => _applying = false);
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text(
        'Les décisions (Admis / Redouble / Transféré) se saisissent classe par '
        'classe dans le portail web — Examens → Promotion & Redoublement — puis '
        's\u2019appliquent en un clic (POST /exams/promotion/apply) pour l\u2019année suivante.',
      ),
      backgroundColor: HelmPalette.navySite,
      behavior: SnackBarBehavior.floating,
      duration: Duration(seconds: 6),
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 4; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 96, radius: 14),
            const SizedBox(height: 10),
          ],
        ],
      );
    }
    if (_error != null && _levels.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[ErrorPanel(message: _error!, onRetry: _load)],
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          SectionHeader(
            title: 'Consolidation par niveau — moyennes annuelles',
            trailing: Text(
              '$_validatedCount éval. validée(s)',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),
          if (_levels.isEmpty)
            const EmptyState(
              message:
                  'Aucune moyenne d\u2019élève enregistrée — les moyennes annuelles '
                  '(StudentPeriodAverage) alimentent les décisions de promotion.',
              icon: Icons.trending_up,
            )
          else
            ..._levels.map(_LevelCard.new),
          const SizedBox(height: 14),
          GradientButton(
            label: 'Gérer les décisions d\u2019admission',
            icon: Icons.rule,
            loading: _applying,
            onPressed: _applying ? null : _openDecisions,
          ),
          const SizedBox(height: 10),
          HelmCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const <Widget>[
                Text(
                  'Comment ça marche',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: HelmPalette.navy900),
                ),
                SizedBox(height: 6),
                Text(
                  '1. Le conseil valide les moyennes annuelles (onglet Validation). '
                  '2. La direction décide, élève par élève : Admis / Redouble / '
                  'Transféré — avec seuil d\u2019alerte configurable (élèves à risque). '
                  '3. « Appliquer la promotion » bascule les admis vers la classe '
                  'suivante de l\u2019année scolaire suivante — traçé dans l\u2019audit.',
                  style: TextStyle(fontSize: 11, color: HelmPalette.graphite700, height: 1.45),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LevelCard extends StatelessWidget {
  const _LevelCard(this.l);

  final _LevelPerformance l;

  @override
  Widget build(BuildContext context) {
    final Color c = l.average >= 10 ? HelmPalette.emeraldDeep : HelmPalette.crimson500;
    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.10)),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  l.levelLabel,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                ),
              ),
              Text(
                '${l.average % 1 == 0 ? l.average.toInt() : l.average.toStringAsFixed(2)}/20',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w900,
                  color: c,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: _Metric(
                  label: 'Taux de réussite',
                  value: '${l.passRate}%',
                  color: l.passRate >= 50 ? HelmPalette.emeraldDeep : HelmPalette.amber,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _Metric(
                  label: 'Élèves à risque',
                  value: '${l.studentsAtRisk}',
                  color: l.studentsAtRisk > 0 ? HelmPalette.crimson500 : HelmPalette.emeraldDeep,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _Metric(
                  label: 'Évaluations',
                  value: '${l.totalExams}',
                  color: HelmPalette.navySite,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value, required this.color});

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: <Widget>[
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w900,
              color: color,
            ),
          ),
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 8.5,
              fontWeight: FontWeight.w600,
              color: color.withValues(alpha: 0.8),
            ),
          ),
        ],
      ),
    );
  }
}
