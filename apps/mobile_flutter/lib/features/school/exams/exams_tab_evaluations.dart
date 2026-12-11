import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_repository.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Évaluations » (vue PAR CLASSE).
//
// Miroir du pattern web 2026-11-17 : grille de CARTES PAR CLASSE (une carte =
// une classe avec ses informations — matières affectées, évaluations de la
// période sélectionnée, statuts) → au tap, on entre DANS la classe et on voit
// SES évaluations programmées avec leurs actions
// (Ouvrir la saisie / Valider / Annuler).
// Données réelles :
//   • GET /institutional-exams/evaluations
//   • GET /all-classes
//   • GET /settings/academic-years/:id/periods
//   • GET /pedagogy/class-subjects (matières × classes)
//   • GET /institutional-exams/config/evaluation-types
// ═══════════════════════════════════════════════════════════════════════════

final DateFormat _kDate = DateFormat('dd/MM/yyyy');

String _fmtDate(String? iso) {
  if (iso == null || iso.isEmpty) return '';
  final DateTime? d = DateTime.tryParse(iso);
  return d == null ? '' : _kDate.format(d);
}

class _ClassInfo {
  final String id;
  final String name;
  final int subjectsCount;

  const _ClassInfo({required this.id, required this.name, required this.subjectsCount});
}

class ExamsEvaluationsTab extends ConsumerStatefulWidget {
  const ExamsEvaluationsTab({super.key});

  @override
  ConsumerState<ExamsEvaluationsTab> createState() => _ExamsEvaluationsTabState();
}

class _ExamsEvaluationsTabState extends ConsumerState<ExamsEvaluationsTab> {
  ExamsRepository? _repo;

  bool _loading = true;
  String? _error;

  List<ExamEvaluation> _evaluations = const <ExamEvaluation>[];
  List<Map<String, dynamic>> _classes = const <Map<String, dynamic>>[];
  List<ExamPeriod> _periods = const <ExamPeriod>[];
  Map<String, int> _subjectsByClass = const <String, int>{};

  String? _selectedPeriodId;
  /// Classe ouverte (vue détail) — null = grille des classes.
  String? _openClassId;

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
        _repo!.evaluations(year),
        _repo!.classes(year),
        _repo!.periods(year),
        _repo!.classSubjects(year),
      ]);
      if (!mounted) return;
      final List<ExamEvaluation> evals = res[0] as List<ExamEvaluation>;
      final List<Map<String, dynamic>> classes = res[1] as List<Map<String, dynamic>>;
      final List<ExamPeriod> periods = res[2] as List<ExamPeriod>;
      final List<ClassSubject> cs = res[3] as List<ClassSubject>;

      final Map<String, int> subjByClass = <String, int>{};
      for (final ClassSubject s in cs) {
        if (s.classId.isEmpty) continue;
        subjByClass[s.classId] = (subjByClass[s.classId] ?? 0) + 1;
      }

      setState(() {
        _evaluations = evals;
        _classes = classes;
        _periods = periods;
        _subjectsByClass = subjByClass;
        if (_selectedPeriodId == null && periods.isNotEmpty) {
          _selectedPeriodId = periods.first.id;
        }
        _loading = false;
        if (evals.isEmpty && classes.isEmpty) {
          _error = 'Impossible de charger les évaluations — vérifiez la connexion puis réessayez.';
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

  List<ExamEvaluation> _evalsFor(String? classId) => _evaluations
      .where((ExamEvaluation e) =>
          e.classId == classId &&
          (_selectedPeriodId == null || e.periodId == _selectedPeriodId))
      .toList();

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          const ShimmerBox(width: double.infinity, height: 44, radius: 14),
          const SizedBox(height: 12),
          const ShimmerBox(width: double.infinity, height: 180, radius: 16),
        ],
      );
    }
    if (_error != null && _evaluations.isEmpty && _classes.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[ErrorPanel(message: _error!, onRetry: _load)],
      );
    }

    final bool isDetail = _openClassId != null;
    return Column(
      children: <Widget>[
        // ── Filtre période + bouton créer (comme le web) ──
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Row(
            children: <Widget>[
              Expanded(
                child: FilterRow(
                  label: 'Période',
                  options: _periods,
                  selectedId: _selectedPeriodId,
                  idOf: (dynamic p) => (p as ExamPeriod).id,
                  labelOf: (dynamic p) => (p as ExamPeriod).name,
                  onSelect: (String id) => setState(() {
                    _selectedPeriodId = id;
                  }),
                ),
              ),
              const SizedBox(width: 10),
              MiniActionButton(
                label: 'Nouvelle',
                icon: Icons.add,
                filled: true,
                onPressed: _openCreateSheet,
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),

        Expanded(
          child: isDetail ? _buildClassDetail() : _buildClassGrid(),
        ),
      ],
    );
  }

  // ─── Vue 1 : grille des classes (cartes) ────────────────────────────────────
  Widget _buildClassGrid() {
    if (_classes.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: const <Widget>[
          EmptyState(
            message: 'Aucune classe pour cette année — créez vos classes dans Organisation Pédagogique.',
            icon: Icons.school_outlined,
          ),
        ],
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          SectionHeader(
            title: 'Évaluations par classe',
            trailing: Text(
              '${_classes.length} classe(s)',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 1.15,
            ),
            itemCount: _classes.length,
            itemBuilder: (BuildContext context, int i) {
              final Map<String, dynamic> cls = _classes[i];
              final String classId = '${cls['id']}';
              final String name = '${cls['name'] ?? 'Classe'}';
              final List<ExamEvaluation> evs = _evalsFor(classId);
              final int subjects = _subjectsByClass[classId] ?? 0;
              return _ClassCard(
                name: name,
                subjectsCount: subjects,
                evaluations: evs,
                onTap: () => setState(() => _openClassId = classId),
              );
            },
          ),
        ],
      ),
    );
  }

  // ─── Vue 2 : détail d'une classe (ses évaluations programmées) ──────────────
  Widget _buildClassDetail() {
    final Map<String, dynamic> cls =
        _classes.firstWhere((Map<String, dynamic> c) => '${c['id']}' == _openClassId,
            orElse: () => <String, dynamic>{'id': _openClassId, 'name': 'Classe'});
    final String className = '${cls['name'] ?? 'Classe'}';
    final List<ExamEvaluation> evs = _evalsFor(_openClassId);

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // Bandeau classe + retour
          HelmCard(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: <Widget>[
                Material(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    onTap: () => setState(() => _openClassId = null),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: HelmPalette.borderLight),
                      ),
                      child: const Icon(Icons.arrow_back, size: 16, color: HelmPalette.navySite),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        className,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                      Text(
                        '${_subjectsByClass[_openClassId] ?? 0} matière(s) affectée(s) · ${evs.length} évaluation(s) programmée(s)',
                        style: const TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SectionHeader(title: 'Évaluations programmées'),
          if (evs.isEmpty)
            const EmptyState(
              message:
                  'Aucune évaluation programmée pour cette période dans cette classe — utilisez « Nouvelle » pour en créer une.',
              icon: Icons.event_busy,
            )
          else
            ...evs.map((ExamEvaluation e) => _EvaluationCard(
                  ev: e,
                  onAction: (String action) => _handleAction(e, action),
                )),
        ],
      ),
    );
  }

  // ─── Actions du cycle de vie ────────────────────────────────────────────────
  Future<void> _handleAction(ExamEvaluation ev, String action) async {
    final ExamsRepository repo =
        _repo ?? ExamsRepository(ref.read(apiClientProvider).dio);
    bool ok = false;
    String msg = '';
    if (action == 'open') {
      ok = await repo.openEvaluation(ev.id);
      msg = ok ? 'Saisie des notes ouverte.' : 'Ouverture impossible.';
    } else if (action == 'validate') {
      ok = await repo.validateEvaluation(ev.id);
      msg = ok ? 'Évaluation validée — notes visibles au registre et aux bulletins.' : 'Validation impossible.';
    } else if (action == 'cancel') {
      final String? reason = await _promptReason();
      if (reason == null) return;
      ok = await repo.cancelEvaluation(ev.id, reason);
      msg = ok ? 'Évaluation annulée.' : 'Annulation impossible.';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
      ),
    );
    if (ok) await _load();
  }

  Future<String?> _promptReason() async {
    final TextEditingController ctrl = TextEditingController();
    final String? reason = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Annuler l\u2019évaluation', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 2,
          decoration: const InputDecoration(
            hintText: 'Motif de l\u2019annulation (obligatoire)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Retour')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Annuler l\u2019évaluation',
                style: TextStyle(color: HelmPalette.crimson500, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    return (reason == null || reason.isEmpty) ? null : reason;
  }

  // ─── Création d'évaluation (bottom sheet, miroir du modal web) ──────────────
  Future<void> _openCreateSheet() async {
    final ExamsRepository repo =
        _repo ?? ExamsRepository(ref.read(apiClientProvider).dio);
    final String? year = examsAcademicYearId(ref);
    if (year == null || year.isEmpty) return;

    // Types d'évaluations + matières par classe chargés à la demande.
    final List<ExamEvaluationType> types = await repo.evaluationTypes(year);
    final List<ClassSubject> subjects = await repo.classSubjects(year);
    if (!mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext ctx) => _CreateEvaluationSheet(
        repo: repo,
        yearId: year,
        classes: _classes,
        periods: _periods,
        types: types,
        subjects: subjects,
        defaultClassId: _openClassId,
        defaultPeriodId: _selectedPeriodId,
        onCreated: _load,
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Carte classe — une carte = une classe avec ses informations (comme le web).
// ─────────────────────────────────────────────────────────────────────────────
class _ClassCard extends StatelessWidget {
  const _ClassCard({
    required this.name,
    required this.subjectsCount,
    required this.evaluations,
    required this.onTap,
  });

  final String name;
  final int subjectsCount;
  final List<ExamEvaluation> evaluations;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Map<String, int> byStatus = <String, int>{};
    for (final ExamEvaluation e in evaluations) {
      byStatus[e.status] = (byStatus[e.status] ?? 0) + 1;
    }
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.12)),
            boxShadow: HelmPalette.cardShadow,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: HelmPalette.navySite.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.school, size: 17, color: HelmPalette.navySite),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      name,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                  ),
                  const Icon(Icons.chevron_right, size: 16, color: HelmPalette.graphite500),
                ],
              ),
              const Spacer(),
              Text(
                '$subjectsCount matière(s) · ${evaluations.length} éval(s)',
                style: const TextStyle(
                  fontSize: 10.5,
                  color: HelmPalette.graphite500,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: byStatus.entries
                    .take(3)
                    .map((MapEntry<String, int> e) => evalStatusBadge(e.key))
                    .toList(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Carte évaluation (détail de classe) — infos + actions du cycle de vie.
// ─────────────────────────────────────────────────────────────────────────────
class _EvaluationCard extends StatelessWidget {
  const _EvaluationCard({required this.ev, required this.onAction});

  final ExamEvaluation ev;
  final void Function(String action) onAction;

  @override
  Widget build(BuildContext context) {
    final bool canOpen = ev.status == 'DRAFT' || ev.status == 'PLANNED';
    final bool canValidate = ev.status == 'SUBMITTED';
    final bool canCancel = ev.status != 'VALIDATED' && ev.status != 'LOCKED' && ev.status != 'CANCELLED';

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
                  ev.displayTitle,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              evalStatusBadge(ev.status),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${ev.subjectName ?? 'Matière'} · ${_fmtDate(ev.evaluationDate)} · barème /${ev.maxScore % 1 == 0 ? ev.maxScore.toInt() : ev.maxScore} · coef ${ev.coefficient}',
            style: const TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
          ),
          if (ev.periodName != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                ev.periodName!,
                style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
              ),
            ),
          if (canOpen || canValidate || canCancel) ...<Widget>[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                if (canOpen)
                  MiniActionButton(
                    label: 'Ouvrir la saisie',
                    icon: Icons.play_arrow,
                    filled: true,
                    onPressed: () => onAction('open'),
                  ),
                if (canValidate)
                  MiniActionButton(
                    label: 'Valider',
                    icon: Icons.check_circle,
                    color: HelmPalette.emeraldDeep,
                    onPressed: () => onAction('validate'),
                  ),
                if (canCancel)
                  MiniActionButton(
                    label: 'Annuler',
                    icon: Icons.close,
                    color: HelmPalette.crimson500,
                    onPressed: () => onAction('cancel'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Formulaire de création d'évaluation (miroir du modal web).
// ─────────────────────────────────────────────────────────────────────────────
class _CreateEvaluationSheet extends StatefulWidget {
  const _CreateEvaluationSheet({
    required this.repo,
    required this.yearId,
    required this.classes,
    required this.periods,
    required this.types,
    required this.subjects,
    required this.defaultClassId,
    required this.defaultPeriodId,
    required this.onCreated,
  });

  final ExamsRepository repo;
  final String yearId;
  final List<Map<String, dynamic>> classes;
  final List<ExamPeriod> periods;
  final List<ExamEvaluationType> types;
  final List<ClassSubject> subjects;
  final String? defaultClassId;
  final String? defaultPeriodId;
  final Future<void> Function() onCreated;

  @override
  State<_CreateEvaluationSheet> createState() => _CreateEvaluationSheetState();
}

class _CreateEvaluationSheetState extends State<_CreateEvaluationSheet> {
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _maxCtrl = TextEditingController();
  final TextEditingController _coefCtrl = TextEditingController(text: '1');
  final TextEditingController _dateCtrl = TextEditingController();

  String? _classId;
  String? _subjectId;
  String? _typeId;
  String? _periodId;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _classId = widget.defaultClassId ??
        (widget.classes.isNotEmpty ? '${widget.classes.first['id']}' : null);
    _periodId = widget.defaultPeriodId ??
        (widget.periods.isNotEmpty ? widget.periods.first.id : null);
    _maxCtrl.text = '20';
    final DateTime now = DateTime.now();
    _dateCtrl.text = DateFormat('yyyy-MM-dd').format(now);
  }

  List<ClassSubject> get _subjectsForClass {
    final List<ClassSubject> all = widget.subjects
        .where((ClassSubject s) => s.classId == _classId)
        .toList();
    // ⭐ Parité piste anglophone (miroir matchesLevelLanguage web) : une
    //    classe EN (NURSERY/PRIMARY ou language=EN) ne propose que des
    //    matières EN ; une classe FR accepte les matières sans langue ou FR.
    final bool isEn = _langForClass(_classId ?? '') == 'EN';
    return all.where((ClassSubject s) {
      final String? lang = s.language?.toUpperCase();
      if (isEn) return lang == 'EN';
      return lang == null || lang.isEmpty || lang == 'FR';
    }).toList();
  }

  /// ⭐ Piste linguistique de la classe sélectionnée — miroir web
  ///    languageForLevel (NURSERY/PRIMARY → EN, sinon class language, FR).
  String _langForClass(String classId) {
    for (final Map<String, dynamic> c in widget.classes) {
      if ('${c['id']}' != classId) continue;
      final List<String> codes = <String>[
        '${c['levelCode'] ?? ''}',
        '${c['level'] ?? ''}',
        '${c['cycle'] ?? ''}',
      ]
          .map((String s) => s.trim().toUpperCase())
          .where((String s) => s.isNotEmpty)
          .toList();
      for (final String code in codes) {
        if (code == 'NURSERY' || code == 'PRIMARY') return 'EN';
      }
      final String lang = '${c['language'] ?? c['langue'] ?? ''}'.toUpperCase();
      if (lang == 'EN' ||
          lang.contains('ENGLISH') ||
          lang.contains('ANGLAIS') ||
          lang.contains('ANGLOPHONE')) {
        return 'EN';
      }
      break;
    }
    return 'FR';
  }

  Future<void> _pickDate() async {
    final DateTime initial = DateTime.tryParse(_dateCtrl.text) ?? DateTime.now();
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(initial.year - 2),
      lastDate: DateTime(initial.year + 3),
    );
    if (picked != null) {
      setState(() => _dateCtrl.text = DateFormat('yyyy-MM-dd').format(picked));
    }
  }

  Future<void> _submit() async {
    if (_classId == null ||
        _subjectId == null ||
        _typeId == null ||
        _periodId == null ||
        _dateCtrl.text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Classe, matière, type, période et date sont obligatoires.'),
        backgroundColor: HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    setState(() => _saving = true);
    final ExamEvaluationType type =
        widget.types.firstWhere((ExamEvaluationType t) => t.id == _typeId);
    final num maxScore = num.tryParse(_maxCtrl.text.replaceAll(',', '.')) ?? type.defaultMaxScore;
    final num coef = num.tryParse(_coefCtrl.text.replaceAll(',', '.')) ?? type.defaultCoefficient;

    final bool ok = await widget.repo.createEvaluation(<String, dynamic>{
      'title': _titleCtrl.text.trim().isEmpty ? null : _titleCtrl.text.trim(),
      'classId': _classId,
      'subjectId': _subjectId,
      'evaluationTypeId': _typeId,
      'periodId': _periodId,
      'academicYearId': widget.yearId,
      'evaluationDate': DateTime.tryParse(_dateCtrl.text)?.toIso8601String(),
      'maxScore': maxScore,
      'coefficient': coef,
      'status': 'PLANNED',
      // ⭐ Parité piste anglophone (web : language: scopeLang||'FR') — la
      //    piste suit la CLASSE sélectionnée (NURSERY/PRIMARY → EN).
      'language': _langForClass(_classId!),
    });
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Évaluation créée — programmée pour la période sélectionnée.'
          : 'Création impossible — vérifiez les champs puis réessayez.'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
    ));
    if (ok) {
      Navigator.pop(context);
      await widget.onCreated();
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<ClassSubject> subjects = _subjectsForClass;
    return Padding(
      padding: EdgeInsets.fromLTRB(
          16, 16, 16, MediaQuery.of(context).viewInsets.bottom + 20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              'Nouvelle évaluation',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: HelmPalette.navy900,
              ),
            ),
            const SizedBox(height: 3),
            const Text(
              'Devoir, interrogation, composition ou examen blanc — programmez '
              'l\u2019évaluation puis ouvrez la saisie des notes.',
              style: TextStyle(fontSize: 11, color: HelmPalette.graphite500),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _titleCtrl,
              decoration: const InputDecoration(
                labelText: 'Titre (optionnel)',
                hintText: 'Ex : Composition Trimestre 1',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            _Dropdown<ClassSubject>(
              label: 'Classe',
              items: widget.classes
                  .map((Map<String, dynamic> c) => (
                        id: '${c['id']}',
                        label: '${c['name'] ?? 'Classe'}',
                      ))
                  .toList(),
              value: _classId,
              onChange: (String? v) => setState(() {
                _classId = v;
                _subjectId = null;
              }),
            ),
            const SizedBox(height: 10),
            _Dropdown<String>(
              label: 'Matière',
              items: subjects
                  .map((ClassSubject s) => (id: s.subjectId, label: s.subjectName))
                  .toList(),
              value: _subjectId,
              onChange: (String? v) => setState(() => _subjectId = v),
              emptyLabel: _classId == null
                  ? 'Choisissez d\u2019abord une classe'
                  : 'Aucune matière affectée à cette classe',
            ),
            const SizedBox(height: 10),
            _Dropdown<String>(
              label: 'Type d\u2019évaluation',
              items: widget.types
                  .map((ExamEvaluationType t) => (id: t.id, label: t.name))
                  .toList(),
              value: _typeId,
              onChange: (String? v) {
                setState(() {
                  _typeId = v;
                  final ExamEvaluationType t =
                      widget.types.firstWhere((ExamEvaluationType x) => x.id == v);
                  _maxCtrl.text = t.defaultMaxScore % 1 == 0
                      ? t.defaultMaxScore.toInt().toString()
                      : t.defaultMaxScore.toString();
                });
              },
              emptyLabel: 'Aucun type configuré (Paramètres)',
            ),
            const SizedBox(height: 10),
            _Dropdown<String>(
              label: 'Période',
              items: widget.periods
                  .map((ExamPeriod p) => (id: p.id, label: p.name))
                  .toList(),
              value: _periodId,
              onChange: (String? v) => setState(() => _periodId = v),
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _dateCtrl,
                    readOnly: true,
                    onTap: _pickDate,
                    decoration: const InputDecoration(
                      labelText: 'Date',
                      border: OutlineInputBorder(),
                      isDense: true,
                      suffixIcon: Icon(Icons.calendar_today, size: 16),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _maxCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Barème',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _coefCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Coef.',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            GradientButton(
              label: 'Créer l\u2019évaluation',
              icon: Icons.add,
              loading: _saving,
              onPressed: _saving ? null : _submit,
            ),
          ],
        ),
      ),
    );
  }
}

/// Dropdown compact du formulaire (label + options, style cohérent).
class _Dropdown<T> extends StatelessWidget {
  const _Dropdown({
    required this.label,
    required this.items,
    required this.value,
    required this.onChange,
    this.emptyLabel,
  });

  final String label;
  final List<({String id, String label})> items;
  final String? value;
  final ValueChanged<String?> onChange;
  final String? emptyLabel;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w800,
            color: HelmPalette.graphite500,
            letterSpacing: 0.4,
          ),
        ),
        const SizedBox(height: 4),
        if (items.isEmpty)
          Text(
            emptyLabel ?? '—',
            style: const TextStyle(fontSize: 11.5, color: HelmPalette.graphite500),
          )
        else
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              border: Border.all(color: HelmPalette.borderInput),
              borderRadius: BorderRadius.circular(10),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: items.any((({String id, String label}) it) => it.id == value)
                    ? value
                    : null,
                isExpanded: true,
                hint: Text('Choisir…',
                    style: const TextStyle(fontSize: 12.5, color: HelmPalette.graphite500)),
                icon: const Icon(Icons.expand_more, size: 18),
                items: items
                    .map((({String id, String label}) it) => DropdownMenuItem<String>(
                          value: it.id,
                          child: Text(it.label,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5)),
                        ))
                    .toList(),
                onChanged: onChange,
              ),
            ),
          ),
      ],
    );
  }
}
