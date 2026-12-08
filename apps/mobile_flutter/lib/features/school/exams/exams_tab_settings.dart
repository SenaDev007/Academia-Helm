import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_repository.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Paramètres ».
// Réplique de la page /app/exams/settings web :
//   • Types d'évaluations configurés (EM1, EM2, EC, EP, First CA…)
//     → GET /institutional-exams/config/evaluation-types
//   • Barèmes de notes (moyenne ≥10, mentions, seuil d'alerte…)
//     → GET /institutional-exams/config/grade-scales
// La création/édition fine reste sur le portail web (formulaires complets) ;
// le mobile offre la vue de référence et les mêmes données.
// ═══════════════════════════════════════════════════════════════════════════

class ExamsSettingsTab extends ConsumerStatefulWidget {
  const ExamsSettingsTab({super.key});

  @override
  ConsumerState<ExamsSettingsTab> createState() => _ExamsSettingsTabState();
}

class _ExamsSettingsTabState extends ConsumerState<ExamsSettingsTab> {
  ExamsRepository? _repo;
  bool _loading = true;
  String? _error;
  List<ExamEvaluationType> _types = const <ExamEvaluationType>[];
  List<Map<String, dynamic>> _scales = const <Map<String, dynamic>>[];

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
        _repo!.evaluationTypes(year),
        _repo!.gradeScales(),
      ]);
      if (!mounted) return;
      setState(() {
        _types = res[0] as List<ExamEvaluationType>;
        _scales = res[1] as List<Map<String, dynamic>>;
        _loading = false;
        if (_types.isEmpty && _scales.isEmpty) {
          _error = 'Impossible de charger la configuration — vérifiez la connexion puis réessayez.';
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
          const ShimmerBox(width: double.infinity, height: 130, radius: 16),
          const SizedBox(height: 12),
          const ShimmerBox(width: double.infinity, height: 130, radius: 16),
        ],
      );
    }
    if (_error != null && _types.isEmpty && _scales.isEmpty) {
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
          // ── Types d'évaluations ──
          HelmCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const SectionHeader(title: 'Types d\u2019évaluations'),
                if (_types.isEmpty)
                  const EmptyState(
                    message:
                        'Aucun type configuré — créez vos types (Évaluation mensuelle '
                        '1, Évaluation certificative…) depuis le portail web.',
                    icon: Icons.category_outlined,
                  )
                else
                  ..._types.map(_TypeTile.new),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // ── Barèmes / échelles de notes ──
          HelmCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const SectionHeader(title: 'Barèmes & échelles de notes'),
                if (_scales.isEmpty)
                  const EmptyState(
                    message:
                        'Aucun barème personnalisé — les valeurs par défaut '
                        's\u2019appliquent (réussite ≥ 10/20, mentions standards).',
                    icon: Icons.straighten,
                  )
                else
                  ..._scales.map(_ScaleTile.new),
              ],
            ),
          ),
          const SizedBox(height: 14),
          HelmCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const <Widget>[
                Text(
                  'Édition complète',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: HelmPalette.navy900),
                ),
                SizedBox(height: 6),
                Text(
                  'La création et l\u2019édition des types d\u2019évaluations, des '
                  'périodes et des règles de verrouillage se font depuis le portail '
                  'web — Examens → Paramètres — avec les formulaires complets. '
                  'Le mobile reflète la même configuration en temps réel.',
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

class _TypeTile extends StatelessWidget {
  const _TypeTile(this.t);

  final ExamEvaluationType t;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: HelmPalette.cloud,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          const Icon(Icons.category, size: 15, color: HelmPalette.navySite),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  t.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                if (t.code != null)
                  Text(
                    'code ${t.code}',
                    style: const TextStyle(fontSize: 9.5, color: HelmPalette.graphite500),
                  ),
              ],
            ),
          ),
          Text(
            '/${t.defaultMaxScore % 1 == 0 ? t.defaultMaxScore.toInt() : t.defaultMaxScore} · coef ${t.defaultCoefficient % 1 == 0 ? t.defaultCoefficient.toInt() : t.defaultCoefficient}',
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: HelmPalette.navySite,
            ),
          ),
        ],
      ),
    );
  }
}

class _ScaleTile extends StatelessWidget {
  const _ScaleTile(this.s);

  final Map<String, dynamic> s;

  @override
  Widget build(BuildContext context) {
    final String label = '${s['label'] ?? s['name'] ?? 'Barème'}';
    final String detail =
        '${s['min'] != null ? 'min ${s['min']} ' : ''}'
        '${s['max'] != null ? 'max ${s['max']} ' : ''}'
        '${s['mention'] ?? s['appreciation'] ?? ''}';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: HelmPalette.cloud,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          const Icon(Icons.straighten, size: 15, color: HelmPalette.navySite),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: HelmPalette.graphite900,
              ),
            ),
          ),
          if (detail.trim().isNotEmpty)
            Flexible(
              child: Text(
                detail.trim(),
                textAlign: TextAlign.right,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 9.5, color: HelmPalette.graphite500),
              ),
            ),
        ],
      ),
    );
  }
}
