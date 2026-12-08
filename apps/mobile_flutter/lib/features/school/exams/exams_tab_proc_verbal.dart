import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_repository.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Procès-verbal ».
// Réplique du ProcVerbalWorkspace web : PV A4 PAYSAGE avec en-tête officiel
// République du Bénin (drapeau + ministère + école), tableau principal,
// 3 premiers/3 derniers — généré par le backend :
//   POST /institutional-exams/pv-stats-promotion/proces-verbal
// Le PDF est produit côté serveur et consultable/téléchargeable depuis le
// portail web ; le mobile déclenche la génération et en affiche le résultat.
// ═══════════════════════════════════════════════════════════════════════════

class ExamsProcVerbalTab extends ConsumerStatefulWidget {
  const ExamsProcVerbalTab({super.key});

  @override
  ConsumerState<ExamsProcVerbalTab> createState() => _ExamsProcVerbalTabState();
}

class _ExamsProcVerbalTabState extends ConsumerState<ExamsProcVerbalTab> {
  ExamsRepository? _repo;
  bool _loading = true;
  List<Map<String, dynamic>> _classes = const <Map<String, dynamic>>[];
  List<ExamPeriod> _periods = const <ExamPeriod>[];
  String? _classId;
  String? _periodId;

  bool _generating = false;
  String? _resultMsg;
  bool _resultOk = false;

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
    setState(() => _generating = true);
    final String className = _classes
        .firstWhere((Map<String, dynamic> c) => '${c['id']}' == _classId,
            orElse: () => <String, dynamic>{'name': 'Classe'})['name']?.toString() ??
        'Classe';
    final String periodName = _periods
        .firstWhere((ExamPeriod p) => p.id == _periodId,
            orElse: () => const ExamPeriod(id: '', name: 'Période'))
        .name;
    final bool ok = await (_repo ?? ExamsRepository(ref.read(apiClientProvider).dio))
        .generateProcVerbal(<String, dynamic>{
      'academicYearName': '',
      'className': className,
      'periodName': periodName,
      'periodId': _periodId,
      'classId': _classId,
      'pvMode': 'evaluation',
    });
    if (!mounted) return;
    setState(() {
      _generating = false;
      _resultOk = ok;
      _resultMsg = ok
          ? 'Procès-verbal généré avec succès pour $className ($periodName). '
              'Le PDF officiel (A4 paysage, en-tête République) est disponible '
              'dans le portail web — Examens → Procès-verbal.'
          : 'Génération impossible — il faut des notes VALIDATED pour cette '
              'classe et période. Réessayez après validation.';
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: const <Widget>[
          ShimmerBox(width: double.infinity, height: 44, radius: 14),
          SizedBox(height: 12),
          ShimmerBox(width: double.infinity, height: 120, radius: 16),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: <Widget>[
        FilterRow(
          label: 'Classe',
          options: _classes,
          selectedId: _classId,
          idOf: (dynamic c) => '${(c as Map<String, dynamic>)['id']}',
          labelOf: (dynamic c) => '${(c as Map<String, dynamic>)['name'] ?? 'Classe'}',
          onSelect: (String id) => setState(() => _classId = id),
        ),
        const SizedBox(height: 8),
        FilterRow(
          label: 'Période',
          options: _periods,
          selectedId: _periodId,
          idOf: (dynamic p) => (p as ExamPeriod).id,
          labelOf: (dynamic p) => (p as ExamPeriod).name,
          onSelect: (String id) => setState(() => _periodId = id),
        ),
        const SizedBox(height: 14),
        GradientButton(
          label: 'Générer le procès-verbal',
          icon: Icons.description,
          loading: _generating,
          onPressed: _generating ? null : _generate,
        ),
        const SizedBox(height: 12),
        if (_resultMsg != null) _ResultCard(message: _resultMsg!, ok: _resultOk),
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
                'Le PV officiel agrège les moyennes VALIDATED de la classe pour la '
                'période choisie : tableau complet des élèves, moyenne par matière, '
                'moyenne générale, rang, mentions, les 3 premiers et les 3 derniers. '
                'Le PDF A4 paysage porte l\u2019en-tête officiel République du Bénin '
                '(drapeau, ministère, identité de l\u2019école) — la même charte que '
                'les bulletins.',
                style: TextStyle(fontSize: 11, color: HelmPalette.graphite700, height: 1.45),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({required this.message, required this.ok});

  final String message;
  final bool ok;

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
      child: Row(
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
    );
  }
}
