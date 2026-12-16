import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_pdf_repository.dart';
import 'exams_repository.dart';
import 'exams_scope.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Statistiques » (analytics).
// Données réelles :
//   • GET /institutional-exams/dashboard/performance-by-level
//     (moyenne, taux de réussite, élèves à risque par niveau — le MÊME
//      endpoint que la page Statistiques web depuis l'audit V1)
//   • GET /general/weighted-average (moyenne pondérée globale par niveau)
// + Section « Export PDF par classe » : taux de réussite, intervalles et
//   meilleures notes/moyennes calculés LOCALEMENT (miroir StatsWorkspace web)
//   puis POST /institutional-exams/pv-stats-promotion/statistiques → PDF A4
//   paysage (en-tête officiel) téléchargé et partagé depuis le téléphone.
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
  ExamsPdfRepository? _pdfRepo;
  bool _loading = true;
  String? _error;
  List<_LevelStat> _levels = const <_LevelStat>[];
  Map<String, dynamic>? _weighted;

  // ── Export PDF par classe ──
  bool _exportLoading = true;
  String? _exportFatal;
  List<Map<String, dynamic>> _classes = const <Map<String, dynamic>>[];
  List<ExamPeriod> _periods = const <ExamPeriod>[];
  List<ExamEvaluation> _validated = const <ExamEvaluation>[];
  String _yearName = '';
  String? _classId;
  String? _periodId;
  String _statMode = 'evaluation'; // 'evaluation' | 'trimestriel' | 'annuel'
  String _mainTab = 'notes'; // 'notes' | 'moyennes'
  String _subTab = 'taux-reussite'; // 'taux-reussite' | 'intervalle' | 'meilleurs'
  String? _evalTypeId;
  bool _generating = false;
  String? _exportError;
  Uint8List? _pdfBytes;
  String _pdfFileName = '';

  @override
  void initState() {
    super.initState();
    ref.listenManual<ExamScopeState>(examScopeProvider, (ExamScopeState? prev, ExamScopeState next) {
      if (prev?.scope?.levelId != next.scope?.levelId) _load();
    });
    _load();
    _initExport();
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
      final List<_LevelStat> all =
          (await _repo!.performanceByLevel(year)).map(_LevelStat.fromJson).toList();
      final Map<String, dynamic>? weighted = await _repo!.weightedAverage(year);
      if (!mounted) return;
      // ⭐ ISOLATION — statistiques du NIVEAU sélectionné uniquement
      // (miroir web StatsWorkspace : la vue suit useExamScope).
      final ExamScope? scope = examScopeOf(ref);
      final List<_LevelStat> levels = (scope == null || scope.levelCode.isEmpty)
          ? all
          : all
              .where((_LevelStat s) => '${s.levelLabel}'.toUpperCase().contains(
                  scope.levelCode.toUpperCase()))
              .toList();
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

  // ── Export PDF : référentiels (classes + périodes + évaluations VALIDATED,
  //    cette dernière chargée UNE fois) ──
  Future<void> _initExport() async {
    setState(() => _exportLoading = true);
    try {
      final String? year = examsAcademicYearId(ref);
      if (year == null || year.isEmpty) {
        if (!mounted) return;
        setState(() {
          _exportLoading = false;
          _exportFatal = 'Aucune année académique active — sélectionnez une année scolaire.';
        });
        return;
      }
      _repo ??= ExamsRepository(ref.read(apiClientProvider).dio);
      _pdfRepo ??= ExamsPdfRepository(ref.read(apiClientProvider).dio);
      _yearName = ref.read(authControllerProvider).tenant?.academicYearName ?? '';
      // ⭐ FIX FUITE 2026-12-15 — évaluations scopées par piste (FR/EN)
      //    (miroir web StatsWorkspace : language: scopeLang).
      final ExamScope? scope0 = examScopeOf(ref);
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo!.classes(year, schoolLevelId: scope0?.levelId),
        _repo!.periods(year),
        _repo!.evaluations(year,
            status: 'VALIDATED',
            schoolLevelId: scope0?.levelId,
            language: scope0?.language),
      ]);
      if (!mounted) return;
      setState(() {
        _classes = res[0] as List<Map<String, dynamic>>;
      // ⭐ Isolation stricte niveau + piste (miroir filterClassesForLevel web).
      final ExamScope? scope = examScopeOf(ref);
      final List<Map<String, dynamic>> levelClasses =
          filterClassesForLevel(_classes, scope?.levelId, scope?.language);
      sortClassesPedagogically(levelClasses, isEN: scope?.isEN ?? false);
      _classes = levelClasses;
        _periods = res[1] as List<ExamPeriod>;
        _validated = res[2] as List<ExamEvaluation>;
        if (_classId == null && _classes.isNotEmpty) _classId = '${_classes.first['id']}';
        if (_periodId == null && _periods.isNotEmpty) _periodId = _periods.first.id;
        _exportLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _exportLoading = false;
        _exportFatal = 'Erreur de chargement des classes : $e';
      });
    }
  }

  Future<void> _refreshAll() async {
    await _load();
    await _initExport();
  }

  // ── Export PDF : sélection courante ──

  String get _className {
    for (final Map<String, dynamic> c in _classes) {
      if ('${c['id']}' == _classId) return '${c['name'] ?? 'Classe'}';
    }
    return 'Classe';
  }

  String get _periodLabel {
    if (_statMode == 'annuel') return _yearName.isEmpty ? 'Année scolaire' : _yearName;
    for (final ExamPeriod p in _periods) {
      if (p.id == _periodId) return p.name;
    }
    return 'Période';
  }

  List<ExamEvaluation> get _classEvals => _validated
      .where((ExamEvaluation ev) => ev.classId != null && ev.classId == _classId)
      .toList();

  /// Types d'évaluation dérivés des évaluations VALIDATED de la classe + mode
  /// (miroir web : Map evaluationTypeId → {id, name}, triés par name).
  List<Map<String, dynamic>> get _evalTypeOptions {
    final List<ExamEvaluation> scope = ExamsPdfRepository.filterEvaluations(
      _classEvals,
      mode: _statMode,
      periodId: _periodId,
    );
    return ExamsPdfRepository.evaluationTypeOptions(scope);
  }

  /// Type sélectionné s'il est encore disponible, sinon le premier (défaut web).
  String? get _effectiveEvalTypeId {
    final List<Map<String, dynamic>> options = _evalTypeOptions;
    for (final Map<String, dynamic> o in options) {
      if (o['id'] == _evalTypeId) return _evalTypeId;
    }
    return options.isNotEmpty ? options.first['id'] as String? : null;
  }

  List<ExamEvaluation> get _filteredEvals => ExamsPdfRepository.filterEvaluations(
        _classEvals,
        mode: _statMode,
        periodId: _periodId,
        evaluationTypeId: _effectiveEvalTypeId,
      );

  // ── Export PDF : génération + partage ──

  Future<void> _generateStats() async {
    if (_generating || _pdfRepo == null) return;
    final List<ExamEvaluation> filtered = _filteredEvals;
    if (filtered.isEmpty) {
      setState(() {
        _exportError = 'Aucune évaluation VALIDATED pour cette classe/période.';
        _pdfBytes = null;
      });
      return;
    }
    setState(() {
      _generating = true;
      _exportError = null;
    });
    try {
      final StatsAggregation? agg = await _pdfRepo!.aggregateStats(
        evals: filtered,
        mainTab: _mainTab,
        className: _className,
        topN: 10,
      );
      if (!mounted) return;
      if (agg == null) {
        setState(() {
          _generating = false;
          _exportError = 'Aucune donnée de notes pour cette sélection.';
        });
        return;
      }
      final Map<String, dynamic> payload = _pdfRepo!.buildStatsPayload(
        academicYearName: _yearName,
        periodName: _periodLabel,
        className: _className,
        statMode: _statMode,
        mainTab: _mainTab,
        subTab: _subTab,
        agg: agg,
        topN: 10,
      );
      final Uint8List? bytes = await _pdfRepo!.postStatistiquesPdf(payload);
      if (!mounted) return;
      if (bytes == null || bytes.isEmpty) {
        setState(() {
          _generating = false;
          _pdfBytes = null;
          _exportError = 'Génération impossible — le serveur n\u2019a pas renvoyé de PDF. '
              'Vérifiez la connexion puis réessayez.';
        });
        return;
      }
      final String fileName =
          'stats_${_statMode}_${ExamsPdfRepository.safeFileNamePart(_className)}.pdf';
      final bool shared = await _pdfRepo!.sharePdf(
        bytes,
        fileName,
        text: 'Statistiques (${_statMode == 'annuel' ? 'annuel' : _statMode == 'trimestriel' ? 'trimestriel' : 'évaluation'} '
            '· ${_mainTab == 'notes' ? 'notes' : 'moyennes'}) — $_className · $_periodLabel — Academia Helm',
      );
      if (!mounted) return;
      setState(() {
        _generating = false;
        _pdfBytes = bytes;
        _pdfFileName = fileName;
        _exportError = shared
            ? null
            : 'PDF généré — le partage automatique a échoué, relancez-le ci-dessous.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _generating = false;
        _exportError = 'Erreur lors de la génération : $e';
      });
    }
  }

  Future<void> _shareAgain() async {
    final Uint8List? bytes = _pdfBytes;
    if (bytes == null || bytes.isEmpty || _pdfFileName.isEmpty || _pdfRepo == null) return;
    final bool ok = await _pdfRepo!.sharePdf(
      bytes,
      _pdfFileName,
      text: 'Statistiques — $_className · $_periodLabel — Academia Helm',
    );
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Partage impossible — réessayez.'),
        backgroundColor: HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
      ));
    } else {
      setState(() => _exportError = null);
    }
  }

  // ── UI ──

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
      onRefresh: _refreshAll,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final double maxW = constraints.maxWidth.isFinite ? constraints.maxWidth : 640;
          final double contentW = maxW > 656 ? 640 : maxW;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: <Widget>[
              Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: contentW),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: _content(globalWeighted),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _content(num? globalWeighted) {
    return <Widget>[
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
      const SizedBox(height: 14),
      SectionHeader(title: 'Export PDF par classe'),
      _exportCard(),
    ];
  }

  // ── Carte « Export PDF par classe » ──

  Widget _exportCard() {
    if (_exportLoading) {
      return const CenterLoader(message: 'Chargement des classes et des évaluations…');
    }
    if (_exportFatal != null) {
      return _amberCard(_exportFatal!);
    }
    final bool hasData = _filteredEvals.isNotEmpty;
    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text(
            'Statistiques PDF par classe',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: HelmPalette.navy900),
          ),
          const SizedBox(height: 6),
          const Text(
            'Taux de réussite, intervalles de notes et meilleures notes/moyennes '
            'sont calculés sur l\u2019app à partir des évaluations VALIDATED, puis '
            'le PDF officiel A4 paysage — en-tête République du Bénin — est '
            'généré par le serveur et partageable depuis le téléphone.',
            style: TextStyle(fontSize: 11, color: HelmPalette.graphite700, height: 1.45),
          ),
          const SizedBox(height: 12),
          FilterRow(
            label: 'Classe',
            options: _classes,
            selectedId: _classId,
            idOf: (dynamic c) => '${(c as Map<String, dynamic>)['id']}',
            labelOf: (dynamic c) => '${(c as Map<String, dynamic>)['name'] ?? 'Classe'}',
            onSelect: (String id) {
              if (id != _classId) setState(() => _classId = id);
            },
          ),
          const SizedBox(height: 8),
          if (_statMode != 'annuel') ...<Widget>[
            FilterRow(
              label: 'Période',
              options: _periods,
              selectedId: _periodId,
              idOf: (dynamic p) => (p as ExamPeriod).id,
              labelOf: (dynamic p) => (p as ExamPeriod).name,
              onSelect: (String id) {
                if (id != _periodId) setState(() => _periodId = id);
              },
            ),
            const SizedBox(height: 8),
          ],
          FilterRow(
            label: 'Mode',
            options: _statModeOptions,
            selectedId: _statMode,
            idOf: (dynamic o) => '${(o as Map)['id']}',
            labelOf: (dynamic o) => '${(o as Map)['name']}',
            onSelect: (String id) {
              if (id != _statMode) setState(() => _statMode = id);
            },
          ),
          const SizedBox(height: 8),
          FilterRow(
            label: 'Données',
            options: _mainTabOptions,
            selectedId: _mainTab,
            idOf: (dynamic o) => '${(o as Map)['id']}',
            labelOf: (dynamic o) => '${(o as Map)['name']}',
            onSelect: (String id) {
              if (id != _mainTab) setState(() => _mainTab = id);
            },
          ),
          const SizedBox(height: 8),
          FilterRow(
            label: 'Tableau du PDF',
            options: _subTabOptions,
            selectedId: _subTab,
            idOf: (dynamic o) => '${(o as Map)['id']}',
            labelOf: (dynamic o) => '${(o as Map)['name']}',
            onSelect: (String id) {
              if (id != _subTab) setState(() => _subTab = id);
            },
          ),
          if (_statMode == 'evaluation' && _evalTypeOptions.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            FilterRow(
              label: 'Type d\u2019évaluation',
              options: _evalTypeOptions,
              selectedId: _effectiveEvalTypeId,
              idOf: (dynamic o) => '${(o as Map)['id']}',
              labelOf: (dynamic o) => '${(o as Map)['name']}',
              onSelect: (String id) {
                if (id != _evalTypeId) setState(() => _evalTypeId = id);
              },
            ),
          ],
          const SizedBox(height: 12),
          if (!hasData)
            _amberCard('Aucune évaluation VALIDATED pour cette classe/période — '
                'validez des notes pour cette sélection puis réessayez.')
          else ...<Widget>[
            if (_exportError != null) _amberCard(_exportError!),
            if (_pdfBytes != null) _greenCard(),
          ],
          const SizedBox(height: 10),
          GradientButton(
            label: 'Générer les statistiques PDF',
            icon: Icons.picture_as_pdf,
            loading: _generating,
            onPressed: (_generating || !hasData) ? null : _generateStats,
          ),
        ],
      ),
    );
  }

  Widget _greenCard() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFECFDF5),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFA7F3D0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: const <Widget>[
              Icon(Icons.check_circle, size: 16, color: Color(0xFF047857)),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'PDF prêt — partagez-le ci-dessous.',
                  style: TextStyle(fontSize: 11, height: 1.4, color: Color(0xFF065F46)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          MiniActionButton(
            label: 'Partager le PDF',
            icon: Icons.share,
            filled: true,
            color: const Color(0xFF047857),
            onPressed: _shareAgain,
          ),
        ],
      ),
    );
  }

  Widget _amberCard(String message) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFDE68A)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Icon(Icons.info_outline, size: 16, color: Color(0xFFB45309)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                fontSize: 11,
                height: 1.4,
                color: Color(0xFF92400E),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static const List<Map<String, dynamic>> _statModeOptions = <Map<String, dynamic>>[
    <String, dynamic>{'id': 'evaluation', 'name': 'Évaluation'},
    <String, dynamic>{'id': 'trimestriel', 'name': 'Trimestriel'},
    <String, dynamic>{'id': 'annuel', 'name': 'Annuel'},
  ];

  static const List<Map<String, dynamic>> _mainTabOptions = <Map<String, dynamic>>[
    <String, dynamic>{'id': 'notes', 'name': 'Notes'},
    <String, dynamic>{'id': 'moyennes', 'name': 'Moyennes'},
  ];

  static const List<Map<String, dynamic>> _subTabOptions = <Map<String, dynamic>>[
    <String, dynamic>{'id': 'taux-reussite', 'name': 'Taux de réussite'},
    <String, dynamic>{'id': 'intervalle', 'name': 'Intervalle des notes'},
    <String, dynamic>{'id': 'meilleurs', 'name': 'Meilleures notes / moyennes'},
  ];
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
