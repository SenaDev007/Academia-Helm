import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_repository.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Tableau de bord ».
// Réplique 1:1 de la page web /app/exams (Refonte professionnelle) :
//   • Sélecteur de niveau scolaire (+ piste déduite Nursery/Primary → EN)
//   • KPIs (Évaluations, Validées, En attente, Planifiées)
//   • Répartition par statut        (VALIDATED / SUBMITTED / OPEN / PLANNED)
//   • Répartition par type d'éval.  (codes + compteurs + %)
//   • Complétion par classe         → GET /institutional-exams/dashboard/
//                                     completion-by-class (scoped niveau)
//   • ORION Insights                → GET /institutional-exams/dashboard/
//                                     orion-insights (vigilance IA : élèves
//                                     en difficulté, retards de saisie)
//   • Alertes                       → GET /institutional-exams/dashboard/alerts
//   • Actions rapides               (créer évaluation / valider / bulletins)
// Les endpoints dashboard sont scopés par niveau (@SchoolLevelId côté API).
// ═══════════════════════════════════════════════════════════════════════════

final NumberFormat _kNum = NumberFormat.decimalPattern('fr');

class _Completion {
  final String classId;
  final String className;
  final num completionRate;
  final int evaluationsCount;
  final int validatedCount;

  const _Completion({
    required this.classId,
    required this.className,
    required this.completionRate,
    required this.evaluationsCount,
    required this.validatedCount,
  });

  factory _Completion.fromJson(Map<String, dynamic> json) {
    return _Completion(
      classId: '${json['classId'] ?? json['id'] ?? ''}',
      className: '${json['className'] ?? json['name'] ?? 'Classe'}',
      completionRate: (json['completionRate'] ?? json['rate'] ?? 0) as num,
      evaluationsCount: ((json['evaluationsCount'] ?? json['total'] ?? 0) as num).toInt(),
      validatedCount: ((json['validatedCount'] ?? json['validated'] ?? 0) as num).toInt(),
    );
  }
}

class _Alert {
  final String title;
  final String message;
  final String? severity;

  const _Alert({required this.title, required this.message, this.severity});

  factory _Alert.fromJson(Map<String, dynamic> json) {
    return _Alert(
      title: '${json['title'] ?? json['type'] ?? 'Alerte'}',
      message: '${json['message'] ?? json['description'] ?? ''}',
      severity: json['severity']?.toString(),
    );
  }
}

/// Insight ORION — {type, priority, title, content} (API orion-insights).
class _OrionInsight {
  final String type;
  final String priority;
  final String title;
  final String content;

  const _OrionInsight({
    required this.type,
    required this.priority,
    required this.title,
    required this.content,
  });

  factory _OrionInsight.fromJson(Map<String, dynamic> json) {
    return _OrionInsight(
      type: '${json['type'] ?? 'INSIGHT'}',
      priority: '${json['priority'] ?? 'MEDIUM'}',
      title: '${json['title'] ?? 'Insight'}',
      content: '${json['content'] ?? json['message'] ?? ''}',
    );
  }
}

class ExamsDashboardTab extends ConsumerStatefulWidget {
  const ExamsDashboardTab({super.key, this.onNavigate});

  /// Navigation croisée vers un autre onglet du module
  /// (Actions rapides : évaluations / validation / bulletins).
  final ValueChanged<String>? onNavigate;

  @override
  ConsumerState<ExamsDashboardTab> createState() => _ExamsDashboardTabState();
}

class _ExamsDashboardTabState extends ConsumerState<ExamsDashboardTab> {
  ExamsRepository? _repo;

  bool _loading = true;
  String? _error;

  // ── Niveaux scolaires (sélecteur de portée) ──
  List<({String id, String code, String label})> _levels =
      const <({String id, String code, String label})>[];
  String _levelId = '';
  String _levelCode = '';

  // ── Données du dashboard ──
  Map<String, dynamic>? _kpi;
  List<_Completion> _completion = const <_Completion>[];
  List<_Alert> _alerts = const <_Alert>[];
  List<ExamEvaluation> _evals = const <ExamEvaluation>[];
  List<_OrionInsight> _orion = const <_OrionInsight>[];

  /// Piste linguistique déduite du niveau (web V10 : Nursery/Primary → EN).
  String get _language =>
      (_levelCode == 'NURSERY' || _levelCode == 'PRIMARY') ? 'EN' : 'FR';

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
      final ExamsRepository repo = _repo!;

      // 1. Niveaux scolaires (sélecteur — comme l'en-tête du module web).
      final List<Map<String, dynamic>> levelRows = await repo.schoolLevels();
      final List<({String id, String code, String label})> levels =
          <({String id, String code, String label})>[];
      for (final Map<String, dynamic> l in levelRows) {
        final String code =
            '${l['code'] ?? l['levelCode'] ?? ''}'.toUpperCase().trim();
        final String id = '${l['id'] ?? ''}';
        if (code.isEmpty || id.isEmpty) continue;
        levels.add((
          id: id,
          code: code,
          label: '${l['name'] ?? l['label'] ?? code}',
        ));
      }
      if (!mounted) return;
      setState(() {
        _levels = levels;
        if (_levelId.isEmpty ||
            !levels.any((l) => l.id == _levelId)) {
          _levelId = levels.isNotEmpty ? levels.first.id : '';
          _levelCode = levels.isNotEmpty ? levels.first.code : '';
        } else {
          _levelCode = levels
              .where((l) => l.id == _levelId)
              .map((l) => l.code)
              .firstOrNull ??
              _levelCode;
        }
      });

      if (_levelId.isEmpty) {
        setState(() {
          _loading = false;
          _error =
              'Aucun niveau scolaire configuré — ajoutez la structure de l\u2019école dans Paramètres → Structure.';
        });
        return;
      }

      // 2. Données du niveau sélectionné (scope schoolLevelId + language).
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo!.dashboardKpi(year, schoolLevelId: _levelId, language: _language),
        _repo!.completionByClass(year,
            schoolLevelId: _levelId, language: _language),
        _repo!.alerts(year, schoolLevelId: _levelId, language: _language),
        _repo!.orionInsights(year, _levelId, language: _language),
        _repo!.evaluations(year),
      ]);
      if (!mounted) return;
      final List<_Completion> completion =
          (res[1] as List<Map<String, dynamic>>).map(_Completion.fromJson).toList();
      final List<_Alert> alerts =
          (res[2] as List<Map<String, dynamic>>).map(_Alert.fromJson).toList();
      final List<_OrionInsight> orion =
          (res[3] as List<Map<String, dynamic>>).map(_OrionInsight.fromJson).toList();
      setState(() {
        _kpi = res[0] as Map<String, dynamic>?;
        _completion = completion;
        _alerts = alerts;
        _orion = orion;
        _evals = res[4] as List<ExamEvaluation>;
        _loading = false;
        if (_kpi == null && completion.isEmpty && alerts.isEmpty) {
          _error = 'Impossible de charger les données examens — vérifiez la connexion puis réessayez.';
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

  String _fmtRate(num? v) {
    if (v == null) return '0%';
    final num n = v <= 1 ? v * 100 : v;
    return n % 1 == 0 ? '${n.toInt()}%' : '${n.toStringAsFixed(1)}%';
  }

  // ── KPIs calculés depuis les évaluations (comme la page web) ──
  int get _totalEvals => _evals.length;
  int get _validatedEvals =>
      _evals.where((e) => e.status == 'VALIDATED').length;
  int get _submittedEvals =>
      _evals.where((e) => e.status == 'SUBMITTED').length;
  int get _openEvals =>
      _evals.where((e) => e.status == 'OPEN_FOR_GRADING').length;
  int get _plannedEvals => _evals.where((e) => e.status == 'PLANNED').length;

  /// Répartition par statut (VALIDATED / SUBMITTED / OPEN_FOR_GRADING /
  /// PLANNED) — même découpage que le web.
  List<(String label, int count, Color color)> get _statusBars =>
      <(String, int, Color)>[
        ('Validées', _validatedEvals, const Color(0xFF10B981)),
        ('Soumises', _submittedEvals, const Color(0xFFF59E0B)),
        ('En saisie', _openEvals, const Color(0xFF3B82F6)),
        ('Planifiées', _plannedEvals, const Color(0xFF94A3B8)),
      ];

  /// Répartition par type d'évaluation (code → count → %) — comme le web.
  List<(String code, int count, num pct, Color color)> get _typeBars {
    final Map<String, int> counts = <String, int>{};
    for (final ExamEvaluation e in _evals) {
      final String code =
          (e.evaluationTypeCode ?? e.evaluationTypeName ?? '—').trim();
      if (code.isEmpty) continue;
      counts[code] = (counts[code] ?? 0) + 1;
    }
    const List<Color> palette = <Color>[
      HelmPalette.navy700,
      Color(0xFF10B981),
      Color(0xFFF59E0B),
      Color(0xFF8B5CF6),
      Color(0xFFEC4899),
      Color(0xFF06B6D4),
      Color(0xFFF43F5E),
    ];
    final List<(String, int, num, Color)> out = <(String, int, num, Color)>[];
    int i = 0;
    for (final MapEntry<String, int> e in counts.entries) {
      final num pct = _totalEvals > 0 ? (e.value / _totalEvals) * 100 : 0;
      out.add((e.key, e.value, pct, palette[i % palette.length]));
      i++;
    }
    out.sort((a, b) => b.$2.compareTo(a.$2));
    return out;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          const ShimmerBox(width: double.infinity, height: 120, radius: 16),
          const SizedBox(height: 12),
          const ShimmerBox(width: double.infinity, height: 220, radius: 16),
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
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final double maxW =
              constraints.maxWidth.isFinite ? constraints.maxWidth : 640;
          final double contentW = maxW > 656 ? 640 : maxW;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: <Widget>[
              Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: contentW),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      if (_error != null) ...<Widget>[
                        _NoticeBox(text: _error!, error: true),
                        const SizedBox(height: 12),
                      ],

                      // ── Sélecteur de niveau (portée du dashboard) ──
                      _buildLevelScope(),
                      const SizedBox(height: 12),

                      // ── KPIs du dashboard (mapping web) ──
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: StatCard(
                              label: 'Évaluations totales',
                              value: _kNum.format(_kpi?['totalEvaluations'] ?? _totalEvals),
                              icon: Icons.calendar_month,
                              bg: const Color(0xFFEFF6FF),
                              fg: HelmPalette.navy700,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: StatCard(
                              label: 'Évaluations validées',
                              value: _kNum.format(_validatedEvals),
                              icon: Icons.check_circle_outline,
                              bg: const Color(0xFFECFDF5),
                              fg: const Color(0xFF047857),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: StatCard(
                              label: 'En attente',
                              value: _kNum.format(_submittedEvals + _openEvals),
                              icon: Icons.hourglass_top,
                              bg: const Color(0xFFFEF3C7),
                              fg: const Color(0xFFB45309),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: StatCard(
                              label: 'Planifiées',
                              value: _kNum.format(_plannedEvals),
                              icon: Icons.event_outlined,
                              bg: const Color(0xFFF8FAFC),
                              fg: const Color(0xFF475569),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // ── Répartitions (statut + type) ──
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Expanded(child: _buildStatusBarCard()),
                          const SizedBox(width: 10),
                          Expanded(child: _buildTypeBarCard()),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // ── Complétion par classe ──
                      HelmCard(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            const SectionHeader(title: 'Complétion par classe'),
                            if (_completion.isEmpty)
                              const EmptyState(
                                message:
                                    'Aucune donnée de complétion pour cette année.',
                                icon: Icons.checklist_outlined,
                              )
                            else
                              ..._completion.map(_CompletionTile.new),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // ── ORION Insights (vigilance IA) ──
                      _buildOrionCard(),
                      const SizedBox(height: 16),

                      // ── Alertes (évaluations sans notes, validations…) ──
                      HelmCard(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            const SectionHeader(title: 'Alertes & attentions'),
                            if (_alerts.isEmpty)
                              const EmptyState(
                                message: 'Aucune alerte — tout est en ordre.',
                                icon: Icons.notifications_off_outlined,
                              )
                            else
                              ..._alerts.map(_AlertTile.new),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // ── Actions rapides (comme le web) ──
                      _buildQuickActions(),
                      const SizedBox(height: 8),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  // ── Sélecteur de niveau ──
  Widget _buildLevelScope() {
    return HelmCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Expanded(
                child: SectionHeader(title: 'Niveau scolaire'),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  'Piste $_language',
                  style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w900,
                    color: HelmPalette.navy700,
                  ),
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final ({String id, String code, String label}) l in _levels)
                _LevelChip(
                  label: l.label,
                  lang: (l.code == 'NURSERY' || l.code == 'PRIMARY') ? 'EN' : 'FR',
                  active: l.id == _levelId,
                  onTap: () {
                    if (l.id == _levelId) return;
                    setState(() {
                      _levelId = l.id;
                      _levelCode = l.code;
                    });
                    _load();
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Carte Répartition par statut ──
  Widget _buildStatusBarCard() {
    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const SectionHeader(title: 'Répartition par statut'),
          if (_totalEvals == 0)
            const EmptyState(
                message: 'Aucune évaluation sur la période.',
                icon: Icons.bar_chart_outlined)
          else
            ..._statusBars.map(
              ((String, int, Color) b) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(b.$1,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: HelmPalette.graphite700,
                              )),
                        ),
                        Text(
                          '${b.$2} · ${_totalEvals > 0 ? ((b.$2 / _totalEvals) * 100).round() : 0}%',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: b.$3,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: _totalEvals > 0 ? b.$2 / _totalEvals : 0,
                        minHeight: 7,
                        backgroundColor: HelmPalette.mist,
                        valueColor: AlwaysStoppedAnimation<Color>(b.$3),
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

  // ── Carte Répartition par type d'évaluation ──
  Widget _buildTypeBarCard() {
    final List<(String, int, num, Color)> types = _typeBars;
    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const SectionHeader(title: "Répartition par type d'évaluation"),
          if (types.isEmpty)
            const EmptyState(
                message: 'Aucune donnée.', icon: Icons.pie_chart_outline)
          else
            ...types.map(
              ((String, int, num, Color) t) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                          color: t.$4, borderRadius: BorderRadius.circular(2)),
                    ),
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 62,
                      child: Text(
                        t.$1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite700,
                        ),
                      ),
                    ),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: (t.$3 / 100).clamp(0.0, 1.0),
                          minHeight: 12,
                          backgroundColor: HelmPalette.mist,
                          valueColor: AlwaysStoppedAnimation<Color>(t.$4),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 44,
                      child: Text(
                        '${t.$2} · ${t.$3.round()}%',
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite500,
                        ),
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

  // ── Carte ORION Insights ──
  Widget _buildOrionCard() {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF1E293B)),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.shield_outlined,
                    size: 18, color: Color(0xFF10B981)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      'ORION Insights',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                        color: Colors.white,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const Text(
                      'Vigilance examens — détection automatique des anomalies',
                      style: TextStyle(
                        fontSize: 10,
                        color: Color(0xFF94A3B8),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  color: Color(0xFF10B981),
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_orion.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
              ),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.verified_user_outlined,
                      size: 16, color: Color(0xFF10B981)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Aucune anomalie détectée — intégrité certificative normale.',
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.white.withValues(alpha: 0.75),
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            ..._orion.map(_OrionTile.new),
          const SizedBox(height: 10),
          Text(
            'Les données ORION sont générées automatiquement (moyennes sous le '
            'seuil d\u2019alerte, évaluations en retard de saisie). Elles '
            'constituent une aide à la décision.',
            style: TextStyle(
              fontSize: 9.5,
              color: Colors.white.withValues(alpha: 0.45),
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }

  // ── Actions rapides (3 cartes — comme le web) ──
  Widget _buildQuickActions() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Expanded(
          child: _QuickAction(
            icon: Icons.post_add_outlined,
            title: 'Créer une évaluation',
            subtitle: 'Planifier une nouvelle évaluation',
            color: HelmPalette.navy700,
            bg: const Color(0xFFEFF6FF),
            onTap: () => widget.onNavigate?.call('evaluations'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _QuickAction(
            icon: Icons.shield_outlined,
            title: 'Valider les notes',
            subtitle: '$_submittedEvals évaluation(s) en attente',
            color: const Color(0xFFB45309),
            bg: const Color(0xFFFEF3C7),
            onTap: () => widget.onNavigate?.call('validation'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _QuickAction(
            icon: Icons.workspace_premium_outlined,
            title: 'Générer les bulletins',
            subtitle: 'Bulletins par évaluation',
            color: const Color(0xFF047857),
            bg: const Color(0xFFECFDF5),
            onTap: () => widget.onNavigate?.call('bulletins'),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Widgets locaux
// ─────────────────────────────────────────────────────────────────────────────

class _LevelChip extends StatelessWidget {
  const _LevelChip({
    required this.label,
    required this.lang,
    required this.active,
    required this.onTap,
  });

  final String label;
  final String lang;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? HelmPalette.navySite : Colors.white,
      borderRadius: BorderRadius.circular(17),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(17),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(17),
            border: Border.all(
              color: active
                  ? HelmPalette.navySite
                  : HelmPalette.navySite.withValues(alpha: 0.25),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                  color: active ? Colors.white : HelmPalette.graphite700,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                decoration: BoxDecoration(
                  color: active
                      ? Colors.white.withValues(alpha: 0.2)
                      : const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  lang,
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w900,
                    color: active ? Colors.white : HelmPalette.navy700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NoticeBox extends StatelessWidget {
  const _NoticeBox({required this.text, this.error = false});

  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: error ? const Color(0xFFFEF2F2) : const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: error ? const Color(0xFFFECACA) : const Color(0xFFBFDBFE)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            error ? Icons.error_outline : Icons.info_outline,
            size: 16,
            color: error ? const Color(0xFF991B1B) : HelmPalette.navy800,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 11.5,
                color: error ? const Color(0xFF991B1B) : HelmPalette.navy800,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Tuile ORION — pastille priorité (HIGH rouge, MEDIUM ambre) + contenu.
class _OrionTile extends StatelessWidget {
  const _OrionTile(this.i);

  final _OrionInsight i;

  @override
  Widget build(BuildContext context) {
    final bool high = i.priority.toUpperCase().contains('HIGH');
    final Color accent = high ? const Color(0xFFF43F5E) : const Color(0xFFF59E0B);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: accent.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                high ? Icons.warning_amber : Icons.schedule_outlined,
                size: 15,
                color: accent,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  i.title,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  i.priority.toUpperCase(),
                  style: TextStyle(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w900,
                    color: accent,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ],
          ),
          if (i.content.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(
                i.content,
                style: TextStyle(
                  fontSize: 10.5,
                  color: Colors.white.withValues(alpha: 0.72),
                  height: 1.45,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.bg,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final Color bg;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(icon, size: 18, color: color),
              const SizedBox(height: 7),
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: color,
                  height: 1.25,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 9.5,
                  color: color.withValues(alpha: 0.75),
                  height: 1.3,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Tuiles du tableau de bord (complétion + alertes) ────────────────────────

class _CompletionTile extends StatelessWidget {
  const _CompletionTile(this.c);

  final _Completion c;

  @override
  Widget build(BuildContext context) {
    final double pct = (c.completionRate is num) ? c.completionRate.toDouble() : 0;
    final Color bar = pct >= 80
        ? HelmPalette.emerald
        : pct >= 50
            ? HelmPalette.amber
            : HelmPalette.crimson500;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: HelmPalette.cloud,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Expanded(
                child: Text(c.className,
                    style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite900)),
              ),
              Text('${pct.toStringAsFixed(0)} %',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: bar)),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: (pct / 100).clamp(0.0, 1.0),
              minHeight: 6,
              backgroundColor: HelmPalette.mist,
              valueColor: AlwaysStoppedAnimation<Color>(bar),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${c.evaluationsCount} évaluation(s) · ${c.validatedCount} validée(s)',
            style: const TextStyle(
                fontSize: 11.5, color: HelmPalette.graphite500),
          ),
        ],
      ),
    );
  }
}

class _AlertTile extends StatelessWidget {
  const _AlertTile(this.a);

  final _Alert a;

  Color get _severityColor {
    final String s = (a.severity ?? '').toUpperCase();
    if (s.contains('CRITICAL') || s.contains('HIGH')) return HelmPalette.crimson500;
    if (s.contains('MEDIUM') || s.contains('WARN')) return HelmPalette.amber;
    return HelmPalette.navy700;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: HelmPalette.cloud,
        borderRadius: BorderRadius.circular(14),
        border: Border(left: BorderSide(color: _severityColor, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.notifications_active_outlined,
                  size: 16, color: _severityColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(a.title,
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: _severityColor)),
              ),
            ],
          ),
          if (a.message.isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(a.message,
                style: const TextStyle(
                    fontSize: 12, color: HelmPalette.graphite700)),
          ],
        ],
      ),
    );
  }
}
