import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_repository.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Statistiques » (analytics).
// Données réelles :
//   • GET /institutional-exams/dashboard/performance-by-level
//     (moyenne, taux de réussite, élèves à risque par niveau — le MÊME
//      endpoint que la page Statistiques web depuis l'audit V1)
//   • GET /general/weighted-average (moyenne pondérée globale par niveau)
// Les PDF détaillés (statistiques par classe) se génèrent via le portail web.
// ═══════════════════════════════════════════════════════════════════════════

class _LevelStat {
  final String levelLabel;
  final num average;
  final int passRate;
  final int studentsAtRisk;
  final int totalExams;

  const _LevelStat({
    required this.levelLabel,
    required this.average,
    required this.passRate,
    required this.studentsAtRisk,
    required this.totalExams,
  });

  factory _LevelStat.fromJson(Map<String, dynamic> json) {
    num _n(dynamic v) =>
        v is num ? v : (v is String ? num.tryParse(v) ?? 0 : 0);
    return _LevelStat(
      levelLabel: '${json['levelLabel'] ?? json['levelName'] ?? 'Niveau'}',
      average: _n(json['average']),
      passRate: _n(json['passRate']).toInt(),
      studentsAtRisk: _n(json['studentsAtRisk']).toInt(),
      totalExams: _n(json['totalExams']).toInt(),
    );
  }
}

class ExamsAnalyticsTab extends ConsumerStatefulWidget {
  const ExamsAnalyticsTab({super.key});

  @override
  ConsumerState<ExamsAnalyticsTab> createState() => _ExamsAnalyticsTabState();
}

class _ExamsAnalyticsTabState extends ConsumerState<ExamsAnalyticsTab> {
  ExamsRepository? _repo;
  bool _loading = true;
  String? _error;
  List<_LevelStat> _levels = const <_LevelStat>[];
  Map<String, dynamic>? _weighted;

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
      final List<_LevelStat> levels =
          (await _repo!.performanceByLevel(year)).map(_LevelStat.fromJson).toList();
      final Map<String, dynamic>? weighted = await _repo!.weightedAverage(year);
      if (!mounted) return;
      setState(() {
        _levels = levels;
        _weighted = weighted;
        _loading = false;
        if (levels.isEmpty && weighted == null) {
          _error = 'Impossible de charger les statistiques — vérifiez la connexion puis réessayez.';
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

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 4; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 110, radius: 14),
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
    final num? globalWeighted = _weighted?['weightedAverage'] as num?;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // Moyenne pondérée globale (agrégation contrôlée, comme le web).
          if (globalWeighted != null) ...<Widget>[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[HelmPalette.navySite, HelmPalette.blueSite],
                ),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    'MOYENNE PONDÉRÉE GLOBALE',
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w900,
                      color: Colors.white70,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: <Widget>[
                      Text(
                        globalWeighted % 1 == 0
                            ? globalWeighted.toInt().toString()
                            : globalWeighted.toStringAsFixed(2),
                        style: const TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w900,
                          color: Colors.white,
                        ),
                      ),
                      const Text(
                        ' /20',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Colors.white70,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        'pondérée par effectif — agrégation contrôlée',
                        style: const TextStyle(
                          fontSize: 9.5,
                          color: Colors.white70,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
          SectionHeader(title: 'Performance par niveau'),
          if (_levels.isEmpty)
            const EmptyState(
              message:
                  'Aucune moyenne d\u2019élève enregistrée pour cette année — les '
                  'statistiques s\u2019alimentent dès les premières évaluations validées.',
              icon: Icons.bar_chart,
            )
          else
            ..._levels.map(_LevelStatCard.new),
          const SizedBox(height: 12),
          HelmCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const <Widget>[
                Text(
                  'Documents détaillés',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: HelmPalette.navy900),
                ),
                SizedBox(height: 6),
                Text(
                  'Les statistiques PDF par classe (tableau complet par matière, '
                  'moyennes, rangs) se génèrent depuis le portail web — '
                  'Examens → Statistiques — avec l\u2019en-tête officiel.',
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

class _LevelStatCard extends StatelessWidget {
  const _LevelStatCard(this.s);

  final _LevelStat s;

  @override
  Widget build(BuildContext context) {
    final Color avgColor = s.average >= 10 ? HelmPalette.emeraldDeep : HelmPalette.crimson500;
    final num avg = s.average;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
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
                  s.levelLabel,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                ),
              ),
              Text(
                '${avg % 1 == 0 ? avg.toInt() : avg.toStringAsFixed(2)}/20',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: avgColor),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: _Bar(
                  label: 'Réussite ${s.passRate}%',
                  value: (s.passRate / 100).clamp(0.0, 1.0),
                  color: s.passRate >= 50 ? HelmPalette.emeraldDeep : HelmPalette.amber,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Text(
                '${s.totalExams} évaluation(s)',
                style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
              ),
              const Spacer(),
              Text(
                s.studentsAtRisk > 0
                    ? '${s.studentsAtRisk} élève(s) à risque'
                    : 'Aucun élève à risque',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: s.studentsAtRisk > 0 ? HelmPalette.crimson500 : HelmPalette.emeraldDeep,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.label, required this.value, required this.color});

  final String label;
  final double value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: value,
            minHeight: 6,
            backgroundColor: HelmPalette.mist,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }
}
