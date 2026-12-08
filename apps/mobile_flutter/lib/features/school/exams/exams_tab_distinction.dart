import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_repository.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Distinction » (Tableau d'honneur).
// Miroir du DistinctionWorkspace web :
//   • Classe + période sélectionnées
//   • POST /institutional-exams/distinctions/generate-board
//     → tableau collectif (moyennes du trimestre, mentions, rang)
// ═══════════════════════════════════════════════════════════════════════════

class ExamsDistinctionTab extends ConsumerStatefulWidget {
  const ExamsDistinctionTab({super.key});

  @override
  ConsumerState<ExamsDistinctionTab> createState() => _ExamsDistinctionTabState();
}

class _ExamsDistinctionTabState extends ConsumerState<ExamsDistinctionTab> {
  ExamsRepository? _repo;
  bool _loading = true;
  List<Map<String, dynamic>> _classes = const <Map<String, dynamic>>[];
  List<ExamPeriod> _periods = const <ExamPeriod>[];
  String? _classId;
  String? _periodId;

  bool _generating = false;
  List<Map<String, dynamic>> _board = const <Map<String, dynamic>>[];
  String? _boardError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? year = examsAcademicYearId(ref);
      if (year == null || year.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      _repo ??= ExamsRepository(ref.read(apiClientProvider).dio);
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo!.classes(year),
        _repo!.periods(year),
      ]);
      if (!mounted) return;
      setState(() {
        _classes = res[0] as List<Map<String, dynamic>>;
        _periods = res[1] as List<ExamPeriod>;
        if (_classId == null && _classes.isNotEmpty) _classId = '${_classes.first['id']}';
        if (_periodId == null && _periods.isNotEmpty) _periodId = _periods.first.id;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _generate() async {
    if (_classId == null || _periodId == null) return;
    setState(() {
      _generating = true;
      _boardError = null;
    });
    final Map<String, dynamic>? result =
        await (_repo ?? ExamsRepository(ref.read(apiClientProvider).dio))
            .generateDistinctionBoard(_classId!, _periodId!);
    if (!mounted) return;
    setState(() => _generating = false);
    if (result == null) {
      setState(() => _boardError =
          'Génération impossible — il faut des moyennes VALIDATED pour cette classe et période.');
      return;
    }
    final List<Map<String, dynamic>> rows = _asMapList(
        result['students'] ?? result['board'] ?? result['distinctions'] ?? result);
    setState(() => _board = rows);
  }

  static List<Map<String, dynamic>> _asMapList(dynamic data) {
    final List<dynamic> list = data is List
        ? data
        : (data is Map ? (data['data'] as List<dynamic>? ?? const []) : const []);
    return list.whereType<Map<String, dynamic>>().toList();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: const <Widget>[
          ShimmerBox(width: double.infinity, height: 44, radius: 14),
          SizedBox(height: 12),
          ShimmerBox(width: double.infinity, height: 160, radius: 16),
        ],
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
                labelOf: (dynamic c) => '${(c as Map<String, dynamic>)['name'] ?? 'Classe'}',
                onSelect: (String id) => setState(() {
                  _classId = id;
                  _board = const <Map<String, dynamic>>[];
                }),
              ),
              const SizedBox(height: 8),
              FilterRow(
                label: 'Période',
                options: _periods,
                selectedId: _periodId,
                idOf: (dynamic p) => (p as ExamPeriod).id,
                labelOf: (dynamic p) => (p as ExamPeriod).name,
                onSelect: (String id) => setState(() {
                  _periodId = id;
                  _board = const <Map<String, dynamic>>[];
                }),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: GradientButton(
            label: 'Générer le tableau d\u2019honneur',
            icon: Icons.emoji_events,
            loading: _generating,
            onPressed: _generating ? null : _generate,
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: _boardError != null
              ? ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: <Widget>[ErrorPanel(message: _boardError!, onRetry: _generate)],
                )
              : _board.isEmpty
                  ? ListView(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      children: const <Widget>[
                        EmptyState(
                          message:
                              'Générez le tableau d\u2019honneur : distinctions calculées '
                              'à partir des moyennes VALIDATED du trimestre.',
                          icon: Icons.emoji_events_outlined,
                        ),
                      ],
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                      itemCount: _board.length,
                      itemBuilder: (BuildContext context, int i) {
                        final Map<String, dynamic> r = _board[i];
                        final num? avg = (r['average'] ?? r['moyenne']) is num
                            ? (r['average'] ?? r['moyenne']) as num?
                            : num.tryParse('${r['average'] ?? r['moyenne']}');
                        final String name =
                            '${r['studentName'] ?? r['fullName'] ?? r['name'] ?? 'Élève'}';
                        final String mention =
                            '${r['mention'] ?? r['appreciation'] ?? ''}';
                        return Container(
                          margin: const EdgeInsets.only(bottom: 7),
                          padding:
                              const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                          decoration: BoxDecoration(
                            color: i < 3
                                ? const Color(0xFFFFFBEB)
                                : Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: i < 3
                                  ? const Color(0xFFFDE68A)
                                  : HelmPalette.borderLight,
                            ),
                          ),
                          child: Row(
                            children: <Widget>[
                              SizedBox(
                                width: 26,
                                child: Text(
                                  i < 3
                                      ? ['🥇', '🥈', '🥉'][i]
                                      : '#${i + 1}',
                                  style: const TextStyle(
                                      fontSize: 12, fontWeight: FontWeight.w900),
                                ),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      name,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: HelmPalette.graphite900,
                                      ),
                                    ),
                                    if (mention.isNotEmpty)
                                      Text(
                                        mention,
                                        style: const TextStyle(
                                            fontSize: 9.5,
                                            color: HelmPalette.graphite500),
                                      ),
                                  ],
                                ),
                              ),
                              Text(
                                avg == null ? '—' : avg.toStringAsFixed(2),
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w900,
                                  color: HelmPalette.navySite,
                                ),
                              ),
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
