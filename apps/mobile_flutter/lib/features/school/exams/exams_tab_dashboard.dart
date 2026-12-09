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
// Réplique 1:1 de `ExamsDashboard.tsx` (web) :
//   • KPIs              → GET /institutional-exams/dashboard/kpi
//   • Complétion/classe → GET /institutional-exams/dashboard/completion-by-class
//   • Alertes           → GET /institutional-exams/dashboard/alerts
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

class ExamsDashboardTab extends ConsumerStatefulWidget {
  const ExamsDashboardTab({super.key});

  @override
  ConsumerState<ExamsDashboardTab> createState() => _ExamsDashboardTabState();
}

class _ExamsDashboardTabState extends ConsumerState<ExamsDashboardTab> {
  ExamsRepository? _repo;

  bool _loading = true;
  String? _error;

  Map<String, dynamic>? _kpi;
  List<_Completion> _completion = const <_Completion>[];
  List<_Alert> _alerts = const <_Alert>[];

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
        _repo!.dashboardKpi(year),
        _repo!.completionByClass(year),
        _repo!.alerts(year),
      ]);
      if (!mounted) return;
      final List<_Completion> completion = (res[1] as List<Map<String, dynamic>>)
          .map(_Completion.fromJson)
          .toList();
      final List<_Alert> alerts = (res[2] as List<Map<String, dynamic>>)
          .map(_Alert.fromJson)
          .toList();
      setState(() {
        _kpi = res[0] as Map<String, dynamic>?;
        _completion = completion;
        _alerts = alerts;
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
    if (_error != null && _kpi == null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[
          ErrorPanel(message: _error!, onRetry: _load),
        ],
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── KPIs du dashboard examens ──
          Row(
            children: <Widget>[
              Expanded(
                child: StatCard(
                  label: 'Évaluations',
                  value: '${_kpi?['totalEvaluations'] ?? 0}',
                  icon: Icons.calendar_month,
                  bg: const Color(0xFFEFF6FF),
                  fg: const Color(0xFF1D4ED8),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: StatCard(
                  label: 'À valider',
                  value: '${_kpi?['pendingValidation'] ?? 0}',
                  icon: Icons.hourglass_top,
                  bg: const Color(0xFFFEF3C7),
                  fg: const Color(0xFFB45309),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: StatCard(
                  label: 'Notes manquantes',
                  value: '${_kpi?['missingGradesCount'] ?? 0}',
                  icon: Icons.edit_note,
                  bg: const Color(0xFFFFF1F2),
                  fg: const Color(0xFFBE123C),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: StatCard(
                  label: 'Complétion',
                  value: _fmtRate(_kpi?['completionRate'] as num?),
                  icon: Icons.verified_outlined,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              ),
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
                    message: 'Aucune donnée de complétion pour cette année.',
                    icon: Icons.checklist_outlined,
                  )
                else
                  ..._completion.map(_CompletionTile.new),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // ── Alertes (évaluations sans notes, validations en attente…) ──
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
        ],
      ),
    );
  }
}

class _CompletionTile extends StatelessWidget {
  const _CompletionTile(this.c);

  final _Completion c;

  @override
  Widget build(BuildContext context) {
    final num rate = c.completionRate <= 1 ? c.completionRate * 100 : c.completionRate;
    final Color color = rate >= 80
        ? HelmPalette.emeraldDeep
        : rate >= 40
            ? HelmPalette.amber
            : HelmPalette.crimson500;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  c.className,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              Text(
                '${c.validatedCount}/${c.evaluationsCount} · ${rate % 1 == 0 ? rate.toInt() : rate.toStringAsFixed(1)}%',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: (rate / 100).clamp(0.0, 1.0),
              minHeight: 6,
              backgroundColor: HelmPalette.mist,
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ],
      ),
    );
  }
}

class _AlertTile extends StatelessWidget {
  const _AlertTile(this.a);

  final _Alert a;

  @override
  Widget build(BuildContext context) {
    final bool danger = (a.severity ?? '').toLowerCase().contains('danger') ||
        (a.severity ?? '').toLowerCase().contains('high');
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: danger ? const Color(0xFFFFF1F2) : const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: danger
              ? const Color(0xFFFECDD3)
              : const Color(0xFFFDE68A),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            danger ? Icons.warning_amber : Icons.info_outline,
            size: 16,
            color: danger ? const Color(0xFFBE123C) : const Color(0xFFB45309),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  a.title,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: danger ? const Color(0xFF9F1239) : const Color(0xFF92400E),
                  ),
                ),
                if (a.message.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      a.message,
                      style: const TextStyle(
                        fontSize: 11,
                        color: HelmPalette.graphite700,
                        height: 1.35,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
