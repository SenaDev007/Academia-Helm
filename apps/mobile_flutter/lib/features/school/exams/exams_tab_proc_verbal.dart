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
// Module Examens — Onglet « Procès-verbal ».
// Réplique mobile du ProcVerbalWorkspace web : les notes VALIDATED sont
// agrégées LOCALEMENT (élèves, matières, moyennes pondérées, rangs ex-aequo,
// top/bottom 3 — filière FR comme EN via les codes FCA/SCA/EXAM), puis le
// payload complet est posté au backend :
//   POST /institutional-exams/pv-stats-promotion/proces-verbal
// qui rend le PDF A4 PAYSAGE (en-tête officiel République du Bénin). Le
// binaire est téléchargé puis partagé depuis le téléphone (share_plus).
// ═══════════════════════════════════════════════════════════════════════════

class ExamsProcVerbalTab extends ConsumerStatefulWidget {
  const ExamsProcVerbalTab({super.key});

  @override
  ConsumerState<ExamsProcVerbalTab> createState() => _ExamsProcVerbalTabState();
}

class _ExamsProcVerbalTabState extends ConsumerState<ExamsProcVerbalTab> {
  ExamsRepository? _repo;
  ExamsPdfRepository? _pdfRepo;

  bool _loading = true; // référentiels : classes + périodes + évaluations
  bool _aggregating = false; // grilles de notes + calculs locaux
  List<Map<String, dynamic>> _classes = const <Map<String, dynamic>>[];
  List<ExamPeriod> _periods = const <ExamPeriod>[];
  List<ExamEvaluation> _validated = const <ExamEvaluation>[]; // chargées UNE fois
  String _yearName = '';

  String? _classId;
  String? _periodId;
  String _pvMode = 'evaluation'; // 'evaluation' | 'trimestriel' | 'annuel'
  String _sortMode = 'merite'; // 'merite' | 'alphabetique'
  String? _evalTypeId;

  PvAggregation? _agg;
  String? _dataError;

  bool _generating = false;
  Uint8List? _pdfBytes;
  String _pdfFileName = '';
  String? _resultMsg;
  bool _resultOk = false;

  @override
  void initState() {
    super.initState();
    ref.listenManual<ExamScopeState>(examScopeProvider, (ExamScopeState? prev, ExamScopeState next) {
      if (prev?.scope?.levelId != next.scope?.levelId) _bootstrap();
    });
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    setState(() => _loading = true);
    try {
      final String? year = examsAcademicYearId(ref);
      if (year == null || year.isEmpty) {
        if (mounted) {
          setState(() {
            _loading = false;
            _dataError = 'Aucune année académique active — sélectionnez une année scolaire.';
          });
        }
        return;
      }
      _repo ??= ExamsRepository(ref.read(apiClientProvider).dio);
      _pdfRepo ??= ExamsPdfRepository(ref.read(apiClientProvider).dio);
      _yearName = ref.read(authControllerProvider).tenant?.academicYearName ?? '';
      // ⭐ FIX FUITE 2026-12-15 — évaluations scopées par piste (FR/EN) : sans
      //    le filtre, les évals anglophones apparaissaient en piste FR et
      //    vice-versa (miroir web proc-verbal : language: scopeLang).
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
        _loading = false;
      });
      await _rebuild();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _dataError = 'Erreur de chargement : $e';
        });
      }
    }
  }

  // ── Sélection courante ─────────────────────────────────────────────────────

  String get _className {
    for (final Map<String, dynamic> c in _classes) {
      if ('${c['id']}' == _classId) return '${c['name'] ?? 'Classe'}';
    }
    return 'Classe';
  }

  String get _periodLabel {
    if (_pvMode == 'annuel') return _yearName.isEmpty ? 'Année scolaire' : _yearName;
    for (final ExamPeriod p in _periods) {
      if (p.id == _periodId) return p.name;
    }
    return 'Période';
  }

  /// Évaluations VALIDATED de la classe courante (liste chargée une fois).
  List<ExamEvaluation> get _classEvals => _validated
      .where((ExamEvaluation ev) => ev.classId != null && ev.classId == _classId)
      .toList();

  /// Types d'évaluation dérivés des évaluations VALIDATED de la classe + mode
  /// (miroir web : Map evaluationTypeId → {id, name}, triés par name).
  List<Map<String, dynamic>> get _evalTypeOptions {
    final List<ExamEvaluation> scope = ExamsPdfRepository.filterEvaluations(
      _classEvals,
      mode: _pvMode,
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

  String? get _evalTypeName {
    for (final Map<String, dynamic> o in _evalTypeOptions) {
      if (o['id'] == _effectiveEvalTypeId) return o['name'] as String?;
    }
    return null;
  }

  // ── Interactions ───────────────────────────────────────────────────────────

  void _onClassSelected(String id) {
    if (id == _classId) return;
    setState(() => _classId = id);
    _rebuild();
  }

  void _onPeriodSelected(String id) {
    if (id == _periodId) return;
    setState(() => _periodId = id);
    _rebuild();
  }

  void _onModeSelected(String id) {
    if (id == _pvMode) return;
    setState(() => _pvMode = id);
    _rebuild();
  }

  void _onEvalTypeSelected(String id) {
    if (id == _evalTypeId) return;
    setState(() => _evalTypeId = id);
    _rebuild();
  }

  // ── Agrégation locale (grilles en parallèle — miroir web loadPV) ──────────

  Future<void> _rebuild() async {
    if (!mounted) return;
    setState(() {
      _aggregating = true;
      _dataError = null;
      _agg = null;
      _pdfBytes = null;
      _resultMsg = null;
    });
    final List<ExamEvaluation> filtered = ExamsPdfRepository.filterEvaluations(
      _classEvals,
      mode: _pvMode,
      periodId: _periodId,
      evaluationTypeId: _effectiveEvalTypeId,
    );
    if (filtered.isEmpty) {
      if (!mounted) return;
      setState(() {
        _aggregating = false;
        _dataError = 'Aucune évaluation VALIDATED pour cette classe/période.';
      });
      return;
    }
    try {
      final PvAggregation? agg =
          await _pdfRepo!.aggregateProcVerbal(evals: filtered, mode: _pvMode);
      if (!mounted) return;
      setState(() {
        _aggregating = false;
        _agg = agg;
        if (agg == null || agg.students.isEmpty) {
          _dataError = 'Aucune évaluation VALIDATED pour cette classe/période.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _aggregating = false;
        _dataError = 'Erreur de calcul du procès-verbal : $e';
      });
    }
  }

  // ── Génération + partage du PDF ────────────────────────────────────────────

  bool get _canGenerate =>
      _agg != null && _agg!.students.isNotEmpty && !_generating && !_aggregating;

  Future<void> _generate() async {
    final PvAggregation? agg = _agg;
    if (agg == null || agg.students.isEmpty || _generating || _pdfRepo == null) return;
    setState(() => _generating = true);
    final Map<String, dynamic> payload = _pdfRepo!.buildProcVerbalPayload(
      academicYearName: _yearName,
      periodName: _periodLabel,
      evalTypeName: _evalTypeName,
      className: _className,
      pvMode: _pvMode,
      sortMode: _sortMode,
      agg: agg,
    );
    final Uint8List? bytes = await _pdfRepo!.postProcVerbalPdf(payload);
    if (!mounted) return;
    if (bytes == null || bytes.isEmpty) {
      setState(() {
        _generating = false;
        _pdfBytes = null;
        _resultOk = false;
        _resultMsg = 'Génération impossible — le serveur n\u2019a pas renvoyé de PDF. '
            'Vérifiez la connexion puis réessayez.';
      });
      return;
    }
    final String prefix = _pvMode == 'annuel'
        ? 'pv_annuel'
        : _pvMode == 'trimestriel'
            ? 'pv_trimestriel'
            : 'pv_evaluation';
    final String fileName =
        '${prefix}_${ExamsPdfRepository.safeFileNamePart(_className)}_${ExamsPdfRepository.safeFileNamePart(_periodLabel)}.pdf';
    final bool shared = await _pdfRepo!.sharePdf(
      bytes,
      fileName,
      text: 'Procès-verbal ${_pvMode == 'annuel' ? 'annuel' : _pvMode == 'trimestriel' ? 'trimestriel' : 'd\u2019évaluation'} '
          '$_className · $_periodLabel — Academia Helm',
    );
    if (!mounted) return;
    setState(() {
      _generating = false;
      _pdfBytes = bytes;
      _pdfFileName = fileName;
      _resultOk = true;
      _resultMsg = 'PDF prêt — partagez-le ci-dessous.';
      if (!shared) {
        _resultMsg = 'PDF généré — le partage automatique a échoué, relancez-le ci-dessous.';
      }
    });
  }

  Future<void> _shareAgain() async {
    final Uint8List? bytes = _pdfBytes;
    if (bytes == null || bytes.isEmpty || _pdfFileName.isEmpty || _pdfRepo == null) return;
    final bool ok = await _pdfRepo!.sharePdf(
      bytes,
      _pdfFileName,
      text: 'Procès-verbal — $_className · $_periodLabel — Academia Helm',
    );
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Partage impossible — réessayez.'),
        backgroundColor: HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  // ── UI ─────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: const <Widget>[
          ShimmerBox(width: double.infinity, height: 44, radius: 14),
          SizedBox(height: 12),
          ShimmerBox(width: double.infinity, height: 120, radius: 16),
          SizedBox(height: 12),
          ShimmerBox(width: double.infinity, height: 200, radius: 16),
        ],
      );
    }
    return LayoutBuilder(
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
                  children: _content(),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  List<Widget> _content() {
    return <Widget>[
      const _IntroCard(),
      const SizedBox(height: 14),
      FilterRow(
        label: 'Classe',
        options: _classes,
        selectedId: _classId,
        idOf: (dynamic c) => '${(c as Map<String, dynamic>)['id']}',
        labelOf: (dynamic c) => '${(c as Map<String, dynamic>)['name'] ?? 'Classe'}',
        onSelect: _onClassSelected,
      ),
      const SizedBox(height: 8),
      if (_pvMode != 'annuel') ...<Widget>[
        FilterRow(
          label: 'Période',
          options: _periods,
          selectedId: _periodId,
          idOf: (dynamic p) => (p as ExamPeriod).id,
          labelOf: (dynamic p) => (p as ExamPeriod).name,
          onSelect: _onPeriodSelected,
        ),
        const SizedBox(height: 8),
      ],
      FilterRow(
        label: 'Mode du procès-verbal',
        options: _pvModeOptions,
        selectedId: _pvMode,
        idOf: (dynamic o) => '${(o as Map)['id']}',
        labelOf: (dynamic o) => '${(o as Map)['name']}',
        onSelect: _onModeSelected,
      ),
      if (_pvMode == 'evaluation' && _evalTypeOptions.isNotEmpty) ...<Widget>[
        const SizedBox(height: 8),
        FilterRow(
          label: 'Type d\u2019évaluation',
          options: _evalTypeOptions,
          selectedId: _effectiveEvalTypeId,
          idOf: (dynamic o) => '${(o as Map)['id']}',
          labelOf: (dynamic o) => '${(o as Map)['name']}',
          onSelect: _onEvalTypeSelected,
        ),
      ],
      const SizedBox(height: 8),
      FilterRow(
        label: 'Ordre',
        options: _sortModeOptions,
        selectedId: _sortMode,
        idOf: (dynamic o) => '${(o as Map)['id']}',
        labelOf: (dynamic o) => '${(o as Map)['name']}',
        onSelect: (String id) {
          if (id != _sortMode) setState(() => _sortMode = id);
        },
      ),
      const SizedBox(height: 14),
      if (_aggregating)
        const CenterLoader(message: 'Calcul des moyennes, totaux et rangs…')
      else if (_dataError != null)
        EmptyState(
          message: _dataError!,
          icon: Icons.warning_amber_rounded,
        )
      else if (_agg != null)
        _PvSummary(agg: _agg!),
      const SizedBox(height: 14),
      GradientButton(
        label: 'Générer le procès-verbal',
        icon: Icons.picture_as_pdf,
        loading: _generating,
        onPressed: _canGenerate ? _generate : null,
      ),
      if (_resultMsg != null) ...<Widget>[
        const SizedBox(height: 12),
        _ResultCard(
          message: _resultMsg!,
          ok: _resultOk && _pdfBytes != null,
          onShare: _pdfBytes != null ? _shareAgain : null,
        ),
      ],
      const SizedBox(height: 12),
      HelmCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: const <Widget>[
            Text(
              'À propos du procès-verbal',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: HelmPalette.navy900),
            ),
            SizedBox(height: 6),
            Text(
              'Le PV officiel agrège les moyennes VALIDATED de la classe : tableau '
              'complet des élèves, moyenne par matière, total, coefficient, moyenne '
              'générale, rang, les 3 premiers et les 3 derniers. Le PDF A4 paysage '
              'porte l\u2019en-tête officiel République du Bénin (drapeau, ministère, '
              'identité de l\u2019école) — la même charte que les bulletins. En mode '
              'annuel, les trois trimestres sont regroupés ; en filière anglophone, '
              'la matière vaut FCA + SCA + EXAM sur 100.',
              style: TextStyle(fontSize: 11, color: HelmPalette.graphite700, height: 1.45),
            ),
          ],
        ),
      ),
    ];
  }

  static const List<Map<String, dynamic>> _pvModeOptions = <Map<String, dynamic>>[
    <String, dynamic>{'id': 'evaluation', 'name': 'PV d\u2019évaluation'},
    <String, dynamic>{'id': 'trimestriel', 'name': 'PV trimestriel'},
    <String, dynamic>{'id': 'annuel', 'name': 'PV annuel'},
  ];

  static const List<Map<String, dynamic>> _sortModeOptions = <Map<String, dynamic>>[
    <String, dynamic>{'id': 'merite', 'name': 'Ordre de mérite'},
    <String, dynamic>{'id': 'alphabetique', 'name': 'Ordre alphabétique'},
  ];
}

// ─── Cartes locales ──────────────────────────────────────────────────────────

class _IntroCard extends StatelessWidget {
  const _IntroCard();

  @override
  Widget build(BuildContext context) {
    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: const <Widget>[
          Text(
            'Procès-verbal officiel',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: HelmPalette.navy900),
          ),
          SizedBox(height: 6),
          Text(
            'Les notes VALIDATED sont agrégées sur l\u2019app (élèves, matières, '
            'moyennes, rangs, 3 premiers / 3 derniers) puis le PDF A4 paysage — '
            'en-tête République du Bénin — est généré par le serveur et '
            'directement partageable depuis votre téléphone.',
            style: TextStyle(fontSize: 11, color: HelmPalette.graphite700, height: 1.45),
          ),
        ],
      ),
    );
  }
}

class _PvSummary extends StatelessWidget {
  const _PvSummary({required this.agg});

  final PvAggregation agg;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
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
          const Text(
            'Aperçu calculé localement',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: HelmPalette.navy900),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: StatCard(
                  label: 'Élèves',
                  value: '${agg.students.length}',
                  icon: Icons.groups,
                  bg: const Color(0xFFEFF6FF),
                  fg: HelmPalette.navySite,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: StatCard(
                  label: 'Matières',
                  value: '${agg.subjects.length}',
                  icon: Icons.menu_book,
                  bg: const Color(0xFFECFDF5),
                  fg: HelmPalette.emeraldDeep,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: StatCard(
                  label: agg.isEN ? 'Moy. classe /100' : 'Moy. classe /20',
                  value: formatScore(agg.classAverage),
                  icon: Icons.calculate,
                  bg: const Color(0xFFFFFBEB),
                  fg: const Color(0xFFB45309),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Filière ${agg.isEN ? 'anglophone (EN) — moyennes sur 100' : 'francophone (FR) — moyennes sur 20'} '
            '· rangs calculés sur les moyennes VALIDATED',
            style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
          ),
        ],
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({required this.message, required this.ok, this.onShare});

  final String message;
  final bool ok;
  final Future<void> Function()? onShare;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: ok ? const Color(0xFFECFDF5) : const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: ok ? const Color(0xFFA7F3D0) : const Color(0xFFFDE68A),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(
                ok ? Icons.check_circle : Icons.info_outline,
                size: 16,
                color: ok ? const Color(0xFF047857) : const Color(0xFFB45309),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.4,
                    color: ok ? const Color(0xFF065F46) : const Color(0xFF92400E),
                  ),
                ),
              ),
            ],
          ),
          if (onShare != null) ...<Widget>[
            const SizedBox(height: 8),
            MiniActionButton(
              label: 'Partager le PDF',
              icon: Icons.share,
              filled: true,
              color: ok ? const Color(0xFF047857) : const Color(0xFFB45309),
              onPressed: onShare,
            ),
          ],
        ],
      ),
    );
  }
}
