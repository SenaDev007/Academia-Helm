import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_promo_repository.dart';
import 'exams_repository.dart';
import 'exams_scope.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Promotion & Redoublement » (workflow RÉEL).
// Miroir du PromotionWorkspace web :
//   • GET /exams/promotion/class/:classId?academicYearId=… — élèves + moyenne
//     annuelle (/20) + décision du conseil (PASSE / REDOUBLE / RACHAT)
//   • « Générer le PDF promotion » — POST /institutional-exams/
//     pv-stats-promotion/promotion (payload EXACT du web) → partage du fichier
//   • « Appliquer la promotion » — POST /exams/promotion/apply (crée l'année
//     suivante + classes + réinscriptions + comptes financiers) → sheet de
//     confirmation récapitulative puis panneau de résultat (steps)
// La section existante « performance par niveau » est conservée sous le flux.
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
  ExamsPromoRepository? _promo;

  bool _loading = true;
  String? _error;

  List<Map<String, dynamic>> _classes = const <Map<String, dynamic>>[];
  String? _classId;

  bool _studentsLoading = false;
  List<Map<String, dynamic>> _students = const <Map<String, dynamic>>[];

  bool _generatingPdf = false;
  bool _applying = false;

  // Section « performance par niveau » (donnée existante conservée).
  List<_LevelPerformance> _levels = const <_LevelPerformance>[];
  int _validatedCount = 0;

  @override
  void initState() {
    super.initState();
    ref.listenManual<ExamScopeState>(examScopeProvider, (ExamScopeState? prev, ExamScopeState next) {
      if (prev?.scope?.levelId != next.scope?.levelId) _load();
    });
    _load();
  }

  // ── Chargement ─────────────────────────────────────────────────────────────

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
      _promo ??= ExamsPromoRepository(ref.read(apiClientProvider).dio);
      // ⭐ FIX FUITE 2026-12-15 — évaluations scopées par piste (FR/EN)
      //    (miroir web PromotionWorkspace : language: scopeLang).
      final ExamScope? scope0 = examScopeOf(ref);
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo!.classes(year, schoolLevelId: scope0?.levelId),
        _repo!.performanceByLevel(year),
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
        _levels = (res[1] as List<Map<String, dynamic>>)
            .map(_LevelPerformance.fromJson)
            .toList();
        _validatedCount = (res[2] as List<ExamEvaluation>).length;
        if (_classId == null && _classes.isNotEmpty) {
          _classId = '${_classes.first['id']}';
        }
        _loading = false;
        if (_classes.isEmpty && _levels.isEmpty) {
          _error = 'Impossible de charger les données de promotion — vérifiez la connexion puis réessayez.';
        }
      });
      await _loadStudents();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur de chargement : $e';
        });
      }
    }
  }

  Future<void> _loadStudents() async {
    final String? year = examsAcademicYearId(ref);
    if (year == null || year.isEmpty || _classId == null) {
      if (mounted) setState(() => _students = const <Map<String, dynamic>>[]);
      return;
    }
    _promo ??= ExamsPromoRepository(ref.read(apiClientProvider).dio);
    setState(() => _studentsLoading = true);
    // ⭐ FIX FUITE 2026-12-15 — moyennes annuelles isolées par piste (FR/EN) :
    //    en école bilingue la même classe porte les évals des deux pistes.
    final ExamScope? scope = examScopeOf(ref);
    final List<Map<String, dynamic>> rows = await _promo!.promotionStudents(
      _classId!,
      year,
      language: scope?.language,
    );
    if (!mounted) return;
    setState(() {
      _students = rows;
      _studentsLoading = false;
    });
  }

  // ── Dérivés (miroir exact du web) ──────────────────────────────────────────

  /// Passants : décision PASSE ou rachat appliqué (web exact).
  List<Map<String, dynamic>> get _passants => _students
      .where((Map<String, dynamic> s) =>
          '${s['decision']}' == 'PASSE' || s['rachatApplied'] == true)
      .toList();

  /// Redoublants : REDOUBLE ou RACHAT sans rachat appliqué (web exact).
  List<Map<String, dynamic>> get _redoublants => _students
      .where((Map<String, dynamic> s) =>
          ('${s['decision']}' == 'REDOUBLE' || '${s['decision']}' == 'RACHAT') &&
          s['rachatApplied'] != true)
      .toList();

  /// Candidats au rachat : décision RACHAT sans rachat appliqué (web exact).
  List<Map<String, dynamic>> get _rachatCandidates => _students
      .where((Map<String, dynamic> s) =>
          '${s['decision']}' == 'RACHAT' && s['rachatApplied'] != true)
      .toList();

  Map<String, dynamic>? get _selectedClass {
    for (final Map<String, dynamic> c in _classes) {
      if ('${c['id']}' == _classId) return c;
    }
    return null;
  }

  String get _selectedClassName =>
      '${_selectedClass?['name'] ?? ''}';

  String get _classAverageLabel {
    final List<num> values = <num>[];
    for (final Map<String, dynamic> s in _students) {
      final num? v = promoNumOf(s['generalAverage']);
      if (v != null) values.add(v);
    }
    if (values.isEmpty) return '—';
    final num mean = values.fold<num>(0, (num a, num b) => a + b) / values.length;
    return '${mean % 1 == 0 ? mean.toInt().toString() : mean.toStringAsFixed(1)}/20';
  }

  // ── PDF promotion (payload web exact) ──────────────────────────────────────

  Map<String, dynamic> _promotionPdfRow(Map<String, dynamic> s) =>
      <String, dynamic>{
        'id': s['id'],
        'matricule': s['matricule'],
        'name': s['name'],
        'gender': s['gender'],
        'generalAverage': s['generalAverage'],
        'decision': s['decision'],
        'rachatApplied': s['rachatApplied'] == true,
      };

  Map<String, dynamic> _rachatPdfRow(Map<String, dynamic> s) =>
      <String, dynamic>{
        'id': s['id'],
        'matricule': s['matricule'],
        'name': s['name'],
        'gender': s['gender'],
        'generalAverage': s['generalAverage'],
        'decision': s['decision'],
      };

  Future<void> _generatePdf() async {
    if (_classId == null || _students.isEmpty || _generatingPdf) return;
    setState(() => _generatingPdf = true);
    final Map<String, dynamic>? cls = _selectedClass;
    final Map<String, dynamic> payload = <String, dynamic>{
      'academicYearName':
          ref.read(authControllerProvider).tenant?.academicYearName ?? '',
      'className': _selectedClassName,
      'passants': _passants.map(_promotionPdfRow).toList(),
      'redoublants': _redoublants.map(_promotionPdfRow).toList(),
      'rachatCandidates': _rachatCandidates.map(_rachatPdfRow).toList(),
      // ⭐ FIX 2026-12-12 — parité piste anglophone : le web déduit
      //    scopeLang du niveau sélectionné (NURSERY/PRIMARY → EN) ;
      //    'FR' codé en dur donnait un PDF promotion FR pour les classes EN.
      'scopeLang':
          cls == null ? 'FR' : promoLanguageOf(cls),
      'scopeLevel': cls == null ? null : promoLevelOfOrNull(cls),
    };
    final Uint8List? bytes = await _promo!.promotionPdf(payload);
    if (!mounted) return;
    setState(() => _generatingPdf = false);
    if (bytes == null || bytes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Génération du PDF impossible — vérifiez la connexion puis réessayez.'),
        backgroundColor: HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    try {
      final Directory dir = await getTemporaryDirectory();
      final String safeClass = promoSafeFileName(_selectedClassName);
      final File file = File('${dir.path}/promotion_$safeClass.pdf');
      await file.writeAsBytes(bytes, flush: true);
      await Share.shareXFiles(<XFile>[XFile(file.path)],
          text: 'Promotion & Redoublement — ${_selectedClassName} — Academia Helm');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('PDF promotion généré — enregistré dans Téléchargements.'),
          backgroundColor: HelmPalette.emeraldDeep,
          behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Impossible de préparer le fichier : $e'),
          backgroundColor: HelmPalette.crimson500,
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  // ── Application de la promotion ────────────────────────────────────────────

  Future<void> _applyPromotion() async {
    final String? year = examsAcademicYearId(ref);
    if (year == null || year.isEmpty || _classId == null || _students.isEmpty) {
      return;
    }
    final bool? confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
            20, 20, 20, 20 + MediaQuery.of(ctx).padding.bottom * 0.5),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              'Appliquer la promotion',
              style: TextStyle(
                  fontSize: 15.5, fontWeight: FontWeight.w800, color: HelmPalette.navy900),
            ),
            const SizedBox(height: 4),
            Text(
              '${_selectedClassName} — année suivante',
              style: const TextStyle(fontSize: 11.5, color: HelmPalette.graphite500),
            ),
            const SizedBox(height: 14),
            _applyRecapLine(Icons.check_circle_outline, HelmPalette.emeraldDeep,
                '${_passants.length} élève(s) admis (passants + rachats appliqués)'),
            const SizedBox(height: 8),
            _applyRecapLine(Icons.restart_alt, HelmPalette.crimson500,
                '${_redoublants.length} redoublant(s) réinscrit(s)'),
            const SizedBox(height: 8),
            _applyRecapLine(Icons.trending_up, HelmPalette.amber,
                '${_rachatCandidates.length} candidat(s) au rachat'),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: HelmPalette.amber.withValues(alpha: 0.35)),
              ),
              child: const Row(
                children: <Widget>[
                  Icon(Icons.account_balance_wallet_outlined,
                      size: 16, color: Color(0xFF92400E)),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Cette action créera les comptes financiers de l\u2019année '
                      'scolaire suivante (structure, frais et réinscriptions).',
                      style: TextStyle(
                          fontSize: 11.5, color: Color(0xFF92400E), height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.of(ctx).pop(false),
                    child: const Text('Annuler',
                        style: TextStyle(color: HelmPalette.graphite700)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: GradientButton(
                    label: 'Confirmer',
                    icon: Icons.rocket_launch_outlined,
                    onPressed: () => Navigator.of(ctx).pop(true),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;

    setState(() => _applying = true);
    // Payload EXACT du web (handleApplyPromotion) :
    // {academicYearId, students:[{studentId, matricule, name, generalAverage,
    //  decision, rachatApplied, currentClassId}]}.
    final Map<String, dynamic> payload = <String, dynamic>{
      'academicYearId': year,
      'students': _students
          .map((Map<String, dynamic> s) => <String, dynamic>{
                'studentId': s['id'],
                'matricule': s['matricule'],
                'name': s['name'],
                'generalAverage': s['generalAverage'],
                'decision': s['decision'],
                'rachatApplied': s['rachatApplied'] == true,
                'currentClassId': _classId,
              })
          .toList(),
    };
    final Map<String, dynamic>? result = await _promo!.applyPromotion(payload);
    if (!mounted) return;
    setState(() => _applying = false);
    if (result == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Application impossible — vérifiez la connexion puis réessayez.'),
        backgroundColor: HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    await _showApplyResult(result);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            'Promotion appliquée : ${result['promoted'] ?? 0} promu(s), '
            '${result['repeated'] ?? 0} réinscrit(s) — ${result['nextYearLabel'] ?? ''}.'),
        backgroundColor: HelmPalette.emeraldDeep,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 5),
      ));
    }
  }

  Widget _applyRecapLine(IconData icon, Color color, String text) {
    return Row(
      children: <Widget>[
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
                fontSize: 12.5, fontWeight: FontWeight.w700, color: HelmPalette.graphite900),
          ),
        ),
      ],
    );
  }

  Future<void> _showApplyResult(Map<String, dynamic> result) {
    final List<dynamic> steps =
        result['steps'] is List ? result['steps'] as List<dynamic> : const <dynamic>[];
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
            20, 20, 20, 20 + MediaQuery.of(ctx).padding.bottom * 0.5),
        // ⭐ P1 — la liste « Étapes exécutées » peut s'allonger : hauteur
        //    plafonnée + scroll pour garder le bouton « Terminer » visible.
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.86,
          ),
          child: SingleChildScrollView(
            child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Row(
              children: <Widget>[
                Icon(Icons.verified_outlined, size: 18, color: HelmPalette.emeraldDeep),
                SizedBox(width: 8),
                Text(
                  'Promotion appliquée',
                  style: TextStyle(
                      fontSize: 15.5, fontWeight: FontWeight.w800, color: HelmPalette.navy900),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _resultLine('Année suivante', '${result['nextYearLabel'] ?? '—'}'),
            _resultLine('Élèves promus', '${result['promoted'] ?? 0}'),
            _resultLine('Redoublants réinscrits', '${result['repeated'] ?? 0}'),
            _resultLine('Comptes financiers créés', '${result['accountsCreated'] ?? 0}'),
            if (steps.isNotEmpty) ...<Widget>[
              const SizedBox(height: 14),
              const Text(
                'Étapes exécutées',
                style: TextStyle(
                    fontSize: 10, fontWeight: FontWeight.w900,
                    color: HelmPalette.graphite500, letterSpacing: 1.2),
              ),
              const SizedBox(height: 8),
              for (final dynamic step in steps)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    '${step ?? ''}',
                    style: const TextStyle(
                        fontSize: 11.5, color: HelmPalette.graphite700, height: 1.4),
                  ),
                ),
            ],
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: GradientButton(
                label: 'Terminer',
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ),
          ],
        ),
            ),
          ),
        ),
    );
  }

  Widget _resultLine(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Text(label,
              style: const TextStyle(fontSize: 12.5, color: HelmPalette.graphite700)),
          Text(value,
              style: const TextStyle(
                  fontSize: 12.5, fontWeight: FontWeight.w800, color: HelmPalette.navy900)),
        ],
      ),
    );
  }

  // ── UI ─────────────────────────────────────────────────────────────────────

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
    if (_error != null && _classes.isEmpty) {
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
            title: 'Promotion & Redoublement — décisions par classe',
            trailing: Text(
              '${_validatedCount} éval. validée(s)',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),
          FilterRow(
            label: 'Classe',
            options: _classes,
            selectedId: _classId,
            idOf: (dynamic c) => '${(c as Map<String, dynamic>)['id']}',
            labelOf: (dynamic c) => '${(c as Map<String, dynamic>)['name'] ?? 'Classe'}',
            onSelect: (String id) {
              setState(() {
                _classId = id;
                _students = const <Map<String, dynamic>>[];
              });
              _loadStudents();
            },
          ),
          const SizedBox(height: 14),
          if (_studentsLoading)
            const CenterLoader(message: 'Chargement des moyennes annuelles…')
          else if (_classId == null)
            const EmptyState(
              message: 'Sélectionnez une classe pour consulter les décisions de promotion.',
              icon: Icons.class_outlined,
            )
          else if (_students.isEmpty)
            const EmptyState(
              message:
                  'Aucun élève inscrit dans cette classe — les moyennes annuelles '
                  '(StudentPeriodAverage) alimentent les décisions de promotion.',
              icon: Icons.person_off_outlined,
            )
          else ...<Widget>[
            // ── KPIs ──
            Row(
              children: <Widget>[
                Expanded(
                  child: StatCard(
                    label: 'Total',
                    value: '${_students.length}',
                    icon: Icons.groups,
                    bg: const Color(0xFFEFF6FF),
                    fg: HelmPalette.navy700,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: StatCard(
                    label: 'Admis',
                    value: '${_passants.length}',
                    icon: Icons.check_circle_outline,
                    bg: const Color(0xFFDCFCE7),
                    fg: const Color(0xFF166534),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Expanded(
                  child: StatCard(
                    label: 'Redoublants',
                    value: '${_redoublants.length}',
                    icon: Icons.restart_alt,
                    bg: const Color(0xFFFFE4E6),
                    fg: const Color(0xFF9F1239),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: StatCard(
                    label: 'Moyenne classe',
                    value: _classAverageLabel,
                    icon: Icons.insights,
                    bg: const Color(0xFFFEF3C7),
                    fg: const Color(0xFF92400E),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            // ── Liste élèves (aérée, 2 colonnes ≥ 600 px) ──
            LayoutBuilder(
              builder: (BuildContext context, BoxConstraints c) {
                if (c.maxWidth >= 600) {
                  return GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      mainAxisExtent: 108,
                    ),
                    itemCount: _students.length,
                    itemBuilder: (BuildContext context, int i) =>
                        _StudentCard(_students[i]),
                  );
                }
                return Column(
                  children: <Widget>[
                    for (final Map<String, dynamic> s in _students) ...<Widget>[
                      _StudentCard(s),
                      const SizedBox(height: 10),
                    ],
                  ],
                );
              },
            ),
            const SizedBox(height: 16),
            GradientButton(
              label: 'Générer le PDF promotion',
              icon: Icons.picture_as_pdf_outlined,
              loading: _generatingPdf,
              onPressed: _generatingPdf ? null : _generatePdf,
            ),
            const SizedBox(height: 8),
            GradientButton(
              label: 'Appliquer la promotion',
              icon: Icons.rocket_launch_outlined,
              loading: _applying,
              onPressed: _applying ? null : _applyPromotion,
            ),
          ],
          const SizedBox(height: 22),
          // ── Section existante conservée : performance par niveau ──
          SectionHeader(title: 'Consolidation par niveau — moyennes annuelles'),
          if (_levels.isEmpty)
            const EmptyState(
              message:
                  'Aucune moyenne d\u2019élève enregistrée — les moyennes annuelles '
                  '(StudentPeriodAverage) alimentent les décisions de promotion.',
              icon: Icons.trending_up,
            )
          else
            ..._levels.map(_LevelCard.new),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Carte élève — nom (gras), matricule, moyenne /20 (1 décimale), badge
// décision (PASSE vert / RACHAT orange / REDOUBLE rouge) + badge rachat.
// ─────────────────────────────────────────────────────────────────────────────
class _StudentCard extends StatelessWidget {
  const _StudentCard(this.s);

  final Map<String, dynamic> s;

  @override
  Widget build(BuildContext context) {
    final String name = '${s['name'] ?? 'Élève'}';
    final String matricule = '${s['matricule'] ?? ''}';
    final num? avg = promoNumOf(s['generalAverage']);
    final String decision = '${s['decision']}';
    final bool rachatApplied = s['rachatApplied'] == true;

    final ({String label, Color bg, Color fg}) badge;
    if (rachatApplied && decision != 'PASSE') {
      badge = (label: 'Admis (rachat)', bg: const Color(0xFFDCFCE7), fg: const Color(0xFF166534));
    } else if (decision == 'PASSE') {
      badge = (label: 'Admis', bg: const Color(0xFFDCFCE7), fg: const Color(0xFF166534));
    } else if (decision == 'RACHAT') {
      badge = (label: 'Rachat', bg: const Color(0xFFFEF3C7), fg: const Color(0xFF92400E));
    } else {
      badge = (label: 'Redouble', bg: const Color(0xFFFFE4E6), fg: const Color(0xFF9F1239));
    }

    final Color avgColor = avg == null
        ? HelmPalette.graphite500
        : (decision == 'PASSE' || rachatApplied
            ? HelmPalette.emeraldDeep
            : (decision == 'RACHAT' ? HelmPalette.amber : HelmPalette.crimson500));
    final String avgLabel = avg == null
        ? '—'
        : '${avg % 1 == 0 ? avg.toInt().toString() : avg.toStringAsFixed(1)}/20';

    return Container(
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
                  name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                avgLabel,
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: avgColor),
              ),
            ],
          ),
          if (matricule.isNotEmpty && matricule != 'null') ...<Widget>[
            const SizedBox(height: 2),
            Text(
              matricule,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 9.5, color: HelmPalette.graphite500),
            ),
          ],
          const SizedBox(height: 9),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              StatusBadge(label: badge.label, bg: badge.bg, fg: badge.fg),
              if (rachatApplied)
                const StatusBadge(
                  label: 'Rachat appliqué',
                  bg: Color(0xFFDCFCE7),
                  fg: Color(0xFF166534),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Carte niveau — contenu existant conservé (performance par niveau).
// ─────────────────────────────────────────────────────────────────────────────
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
