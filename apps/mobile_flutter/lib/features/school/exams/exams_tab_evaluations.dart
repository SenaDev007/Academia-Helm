import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_repository.dart';
import 'exams_scope.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Évaluations ».
// Réplique 1:1 de la page web /app/exams/evaluations (hiérarchie 2026-11-18) :
//
//   ÉTAPE 1 — grille des TRIMESTRES (PeriodCardGrid web) :
//     une carte par trimestre (tri periodOrder) : numéro, nom, dates,
//     badge « En cours » / « Clôturé », X évaluations / Y classes concernées.
//   ÉTAPE 2 — grille des CLASSES du trimestre sélectionné (ClassCardGrid web) :
//     une carte par classe : avatar 2 lettres, effectif, matières affectées
//     (Pédagogie), badge « Z sessions », types programmés (chips complets).
//   ÉTAPE 3 — DÉTAIL de la classe (ClassDetailHeader + EvaluationProgramCard web) :
//     sessions regroupées par (classe × type × période × dates) : statut
//     agrégé (Complétée / En cours / En attente / Partiellement annulée /
//     Annulée), dates, matières à composer, barème + coefficient, actions
//     du cycle de vie (Ouvrir / Soumettre / Valider / Modifier / Annuler).
//
// ⭐ ISOLATION STRICTE (exigence promoteur) : toutes les requêtes portent
//    schoolLevelId + language (piste déduite du niveau à l'ÉTAPE 1 du module)
//    et les classes sont filtrées côté client (filterClassesForLevel — miroir
//    exact du web). Maternelle → QUE maternelle ; Nursery → QUE nursery.
// ═══════════════════════════════════════════════════════════════════════════

final DateFormat _fmtDay = DateFormat('d MMM yyyy', 'fr');

/// Session d'évaluation regroupée — miroir GroupedEvaluation web
/// (classe × type × période × startDate × endDate).
class _EvalGroup {
  final String key;
  final String classId;
  final String className;
  final String evaluationTypeId;
  final String evaluationTypeName;
  final String? evaluationTypeCode;
  final String? evaluationTypeLabel;
  final String periodId;
  final String periodName;
  final String? startDate;
  final String? endDate;
  final List<({String id, String name})> subjects;
  final List<ExamEvaluation> evaluations;
  final ExamEvaluation firstEvaluation;

  /// ⭐ FIX 2026-12-12 — le champ est MUTÉ pendant le groupage
  ///    (g.firstActiveEvaluation = ev) → ne peut pas être `final`.
  ExamEvaluation? firstActiveEvaluation;

  // ⭐ FIX 2026-12-12 — plus de `const` : firstActiveEvaluation est muté
  //    pendant le groupage (champ non final).
  // ignore: constructor_is_not_const
  _EvalGroup({
    required this.key,
    required this.classId,
    required this.className,
    required this.evaluationTypeId,
    required this.evaluationTypeName,
    this.evaluationTypeCode,
    this.evaluationTypeLabel,
    required this.periodId,
    required this.periodName,
    this.startDate,
    this.endDate,
    required this.subjects,
    required this.evaluations,
    required this.firstEvaluation,
    this.firstActiveEvaluation,
  });

  /// Statut agrégé — miroir EvaluationProgramCard web (CANCELLED ignorés dans
  /// l'agrégation : un mixte [VALIDATED + CANCELLED] = « Complétée »).
  ({String label, Color bg, Color fg}) get headerStatus {
    final List<String> activeStatuses = evaluations
        .map((ExamEvaluation e) => e.status)
        .where((String s) => s != 'CANCELLED')
        .toList();
    final bool allCancelled = activeStatuses.isEmpty && evaluations.isNotEmpty;
    final bool allValidated = activeStatuses.isNotEmpty &&
        activeStatuses.every((String s) => s == 'VALIDATED' || s == 'LOCKED');
    final bool anyCancelled = activeStatuses.isNotEmpty &&
        evaluations.any((ExamEvaluation e) => e.status == 'CANCELLED');
    final bool allPlanned =
        activeStatuses.isNotEmpty && activeStatuses.every((String s) => s == 'PLANNED');
    if (allCancelled) {
      return (label: 'Annulée', bg: const Color(0xFFFEE2E2), fg: const Color(0xFFB91C1C));
    }
    if (allValidated) {
      return (label: 'Complétée', bg: const Color(0xFFDCFCE7), fg: const Color(0xFF15803D));
    }
    if (anyCancelled) {
      return (label: 'Partiellement annulée', bg: const Color(0xFFFFEDD5), fg: const Color(0xFFC2410C));
    }
    if (allPlanned) {
      return (label: 'En attente', bg: const Color(0xFFDBEAFE), fg: HelmPalette.navy800);
    }
    return (label: 'En cours', bg: const Color(0xFFFEF3C7), fg: const Color(0xFFB45309));
  }

  /// Barème/coef de la 1ère évaluation active.
  num get maxScore => firstEvaluation.maxScore;
  num get coefficient => firstEvaluation.coefficient;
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
  List<ClassSubject> _classSubjects = const <ClassSubject>[];

  // ⭐ HIÉRARCHIE web — TRIMESTRE → CLASSE → ÉVALUATIONS :
  //   null = grille des TRIMESTRES (étape 1) ; un id = grille des classes.
  String? _selectedPeriodId;
  /// Classe ouverte (vue détail) — null = grille des classes.
  String? _openClassId;

  ExamScope? get _scope => examScopeOf(ref);
  bool get _isEN => _scope?.isEN ?? false;

  @override
  void initState() {
    super.initState();
    ref.listenManual<ExamScopeState>(examScopeProvider, (ExamScopeState? prev, ExamScopeState next) {
      if (prev?.scope?.levelId != next.scope?.levelId) {
        _openClassId = null;
        _selectedPeriodId = null;
        _load();
      }
    });
    _load();
  }

  Future<void> _load() async {
    final ExamScope? scope = _scope;
    if (scope == null || scope.levelId.isEmpty) {
      setState(() => _loading = false);
      return;
    }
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

      // ⭐ TOUTES les requêtes en parallèle + SCOPÉES (miroir Promise.all web) :
      // évaluations et classes du niveau + piste uniquement.
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo!.evaluations(year, schoolLevelId: scope.levelId, language: scope.language),
        _repo!.classes(year),
        _repo!.periods(year),
        _repo!.classSubjects(year),
      ]);
      if (!mounted) return;
      final List<ExamEvaluation> evals = res[0] as List<ExamEvaluation>;
      final List<Map<String, dynamic>> allClasses = res[1] as List<Map<String, dynamic>>;
      final List<ExamPeriod> periods = res[2] as List<ExamPeriod>;
      final List<ClassSubject> cs = res[3] as List<ClassSubject>;

      // ⭐ Isolation stricte niveau + piste (miroir filterClassesForLevel web)
      //    puis tri pédagogique (Maternelle → Primaire → Secondaire).
      final List<Map<String, dynamic>> levelClasses = filterClassesForLevel(
        allClasses,
        scope.levelId,
        scope.language,
      );
      sortClassesPedagogically(levelClasses, isEN: scope.isEN);

      // Périodes triées par periodOrder (miroir PeriodCardGrid web).
      final List<ExamPeriod> sortedPeriods = periods.toList()
        ..sort((ExamPeriod a, ExamPeriod b) {
          final int cmp = a.periodOrder - b.periodOrder;
          if (cmp != 0) return cmp;
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });

      setState(() {
        _evaluations = evals;
        _classes = levelClasses;
        _periods = sortedPeriods;
        _classSubjects = cs;
        _loading = false;
        if (evals.isEmpty && levelClasses.isEmpty) {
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

  // ─── Données dérivées (miroir buildEvaluationGroups / stats web) ───────────

  List<ExamEvaluation> _evalsFor(String? classId) => _evaluations
      .where((ExamEvaluation e) =>
          e.classId == classId &&
          (_selectedPeriodId == null || e.periodId == _selectedPeriodId))
      .toList();

  List<ClassSubject> _subjectsForClass(String? classId) => _classSubjects
      .where((ClassSubject s) => s.classId == classId)
      .where((ClassSubject s) {
        // Piste linguistique : classe EN → matières EN uniquement.
        final bool enClass = _isEN;
        final String? lang = s.language?.toUpperCase();
        if (enClass) return lang == 'EN';
        return lang == null || lang.isEmpty || lang == 'FR';
      })
      .toList();

  /// Sessions regroupées d'une classe (miroir buildEvaluationGroups).
  List<_EvalGroup> _groupsFor(String? classId) {
    final List<ExamEvaluation> evs = _evalsFor(classId);
    final Map<String, _EvalGroup> map = <String, _EvalGroup>{};
    for (final ExamEvaluation ev in evs) {
      final String cid = ev.classId ?? '_no_class';
      final String typeId = ev.evaluationTypeId ?? '_no_type';
      final String periodId = ev.periodId ?? '_no_period';
      final String sd = ev.startDate ?? ev.evaluationDate;
      final String ed = ev.endDate ?? ev.startDate ?? ev.evaluationDate;
      final String key = '$cid|$typeId|$periodId|$sd|$ed';
      _EvalGroup? g = map[key];
      if (g == null) {
        g = _EvalGroup(
          key: key,
          classId: cid,
          className: ev.className ?? translateClassName('Classe'),
          evaluationTypeId: typeId,
          evaluationTypeName: ev.evaluationTypeName ?? 'Évaluation',
          evaluationTypeCode: ev.evaluationTypeCode,
          periodId: periodId,
          periodName: ev.periodName ?? '',
          startDate: ev.startDate,
          endDate: ev.endDate,
          subjects: <({String id, String name})>[],  // mutable (miroir web subjects.push)
          evaluations: <ExamEvaluation>[],
          firstEvaluation: ev,
        );
        map[key] = g;
      }
      g.evaluations.add(ev);
      // 1ère évaluation NON annulée (badge principal — miroir web).
      if (ev.status != 'CANCELLED' && g.firstActiveEvaluation == null) {
        g.firstActiveEvaluation = ev;
      }
      // Matières listées = session COURANTE uniquement (annulées exclues).
      if (ev.status != 'CANCELLED' && ev.subjectId != null) {
        final bool exists =
            g.subjects.any((({String id, String name}) s) => s.id == ev.subjectId);
        if (!exists) {
          g.subjects.add((id: ev.subjectId!, name: ev.subjectName ?? 'Matière'));
        }
      }
    }
    final List<_EvalGroup> out = map.values.toList()
      ..sort((_EvalGroup a, _EvalGroup b) {
        final int c = classOrderIndex(a.className) - classOrderIndex(b.className);
        if (c != 0) return c;
        final DateTime da = DateTime.tryParse(a.startDate ?? '') ?? DateTime(2000);
        final DateTime db = DateTime.tryParse(b.startDate ?? '') ?? DateTime(2000);
        return da.compareTo(db);
      });
    // Libellé enrichi : nom du type + mois dérivé (miroir enrichedEvalLabel).
    return out.map((_EvalGroup g) {
      final String month = _monthLabelOfGroup(g);
      return _EvalGroup(
        key: g.key,
        classId: g.classId,
        className: g.className,
        evaluationTypeId: g.evaluationTypeId,
        evaluationTypeName: g.evaluationTypeName,
        evaluationTypeCode: g.evaluationTypeCode,
        evaluationTypeLabel: evalTypeFullName(g.evaluationTypeCode, g.evaluationTypeName) +
            (month.isEmpty ? '' : ' – $month'),
        periodId: g.periodId,
        periodName: g.periodName,
        startDate: g.startDate,
        endDate: g.endDate,
        subjects: g.subjects,
        evaluations: g.evaluations,
        firstEvaluation: g.firstEvaluation,
        firstActiveEvaluation: g.firstActiveEvaluation,
      );
    }).toList();
  }

  String _monthLabelOfGroup(_EvalGroup g) {
    final DateTime? d = DateTime.tryParse(g.startDate ?? '');
    if (d == null) return '';
    const List<String> monthsFR = <String>[
      'janvier', 'février', 'mars', 'avril', 'mai', 'juin',
      'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre',
    ];
    const List<String> monthsEN = <String>[
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December',
    ];
    return _isEN
        ? '${monthsEN[d.month - 1]} ${d.year}'
        : 'mois d\u2019${monthsFR[d.month - 1]} ${d.year}';
  }

  /// Types programmés d'une classe pour le trimestre (chips des cartes classe).
  List<({String id, String name})> _typesForClass(String classId) {
    final Map<String, ({String id, String name})> types = <String, ({String id, String name})>{};
    for (final _EvalGroup g in _groupsFor(classId)) {
      types[g.evaluationTypeId] = (
        id: g.evaluationTypeId,
        name: evalTypeFullName(g.evaluationTypeCode, g.evaluationTypeName),
      );
    }
    return types.values.toList();
  }

  /// Stats par trimestre : X évaluations / Y classes concernées.
  ({int evals, int classes}) _periodStats(String periodId) {
    final Set<String> classIds = <String>{};
    int count = 0;
    for (final ExamEvaluation e in _evaluations) {
      if (e.periodId != periodId) continue;
      count++;
      if (e.classId != null) classIds.add(e.classId!);
    }
    return (evals: count, classes: classIds.length);
  }

  // ─── Build ────────────────────────────────────────────────────────────────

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

    final Map<String, String> L = examLabels(_scope?.language);
    final bool isDetail = _openClassId != null;
    return Column(
      children: <Widget>[
        // ── Barre d'outils : retour (étapes 2/3) + bouton Nouvelle (web) ──
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Row(
            children: <Widget>[
              if (isDetail || _selectedPeriodId != null)
                MiniActionButton(
                  label: isDetail
                      ? (L['backToClasses'] ?? 'Toutes les classes')
                      : (L['backToPeriods'] ?? 'Retour aux trimestres'),
                  icon: Icons.arrow_back,
                  onPressed: () => setState(() {
                    if (isDetail) {
                      _openClassId = null;
                    } else {
                      _selectedPeriodId = null;
                    }
                  }),
                ),
              const Spacer(),
              MiniActionButton(
                label: L['newEvaluation'] ?? 'Nouvelle évaluation',
                icon: Icons.add,
                filled: true,
                onPressed: _openCreateSheet,
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),

        Expanded(
          child: isDetail
              ? _buildClassDetail()
              : (_selectedPeriodId == null ? _buildPeriodGrid() : _buildClassGrid()),
        ),
      ],
    );
  }

  // ─── ÉTAPE 1 : grille des TRIMESTRES (PeriodCardGrid web) ──────────────────
  Widget _buildPeriodGrid() {
    final Map<String, String> L = examLabels(_scope?.language);
    if (_periods.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[
          EmptyState(
            message:
                '${L['noPeriodsConfigured']} — ${L['noPeriodsHint']}',
            icon: Icons.event_busy,
          ),
        ],
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          SectionHeader(title: L['periodsTitle']!),
          Text(
            L['periodsSubtitle']!,
            style: const TextStyle(fontSize: 11, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 10),
          ..._periods.map((ExamPeriod p) => _PeriodCard(
                period: p,
                index: _periods.indexOf(p) + 1,
                isEN: _isEN,
                stats: _periodStats(p.id),
                periodName: translatePeriodName(p.name, _scope?.language),
                onOpen: () => setState(() => _selectedPeriodId = p.id),
              )),
        ],
      ),
    );
  }

  // ─── ÉTAPE 2 : grille des CLASSES du trimestre (ClassCardGrid web) ─────────
  Widget _buildClassGrid() {
    final Map<String, String> L = examLabels(_scope?.language);
    if (_classes.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[
          EmptyState(
            message: L['noClassesInPeriod']!,
            icon: Icons.school_outlined,
          ),
        ],
      );
    }
    final ExamPeriod period =
        _periods.firstWhere((ExamPeriod p) => p.id == _selectedPeriodId,
            orElse: () => _periods.first);
    final String periodName = translatePeriodName(period.name, _scope?.language);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  L['byClassTitle']!,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w900,
                    color: HelmPalette.navy900,
                  ),
                ),
              ),
              Text(
                '${L['typesForTerm']} · $periodName',
                style: const TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            L['byClassSubtitle']!,
            style: const TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 10),
          ..._classes.map((Map<String, dynamic> cls) {
            final String classId = '${cls['id']}';
            final List<_EvalGroup> groups = _groupsFor(classId);
            final List<ClassSubject> subjects = _subjectsForClass(classId);
            return _ClassCardWeb(
              className: classNameForScope(cls, isEN: _isEN),
              studentCount: _studentCountOf(cls),
              subjectsCount: subjects.length,
              sessionsCount: groups.length,
              types: _typesForClass(classId),
              hasSubjects: subjects.isNotEmpty,
              isEN: _isEN,
              labels: L,
              onTap: () => setState(() => _openClassId = classId),
            );
          }),
        ],
      ),
    );
  }

  int _studentCountOf(Map<String, dynamic> cls) {
    final dynamic sc = cls['studentCount'] ?? cls['_count'];
    if (sc is num) return sc.toInt();
    if (sc is Map) return ((sc['students'] ?? sc['studentCount'] ?? 0) as num).toInt();
    return 0;
  }

  // ─── ÉTAPE 3 : détail d'une classe (ClassDetailHeader + cartes groupées) ──
  Widget _buildClassDetail() {
    final Map<String, String> L = examLabels(_scope?.language);
    final Map<String, dynamic> cls =
        _classes.firstWhere((Map<String, dynamic> c) => '${c['id']}' == _openClassId,
            orElse: () => <String, dynamic>{'id': _openClassId, 'name': 'Classe'});
    final String className = classNameForScope(cls, isEN: _isEN);
    final List<_EvalGroup> groups = _groupsFor(_openClassId);
    final List<ClassSubject> subjects = _subjectsForClass(_openClassId);
    final List<({String id, String name})> types = _typesForClass(_openClassId ?? '');
    ExamPeriod? period;
    for (final ExamPeriod p in _periods) {
      if (p.id == _selectedPeriodId) {
        period = p;
        break;
      }
    }
    final String periodName =
        period != null ? translatePeriodName(period.name, _scope?.language) : '';

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── En-tête détail (ClassDetailHeader web) ──
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: HelmPalette.borderLight),
              boxShadow: HelmPalette.cardShadow,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: <Color>[Color(0xFFEFF6FF), Color(0xFFEEF2FF)],
                    ),
                    borderRadius: BorderRadius.vertical(top: Radius.circular(15)),
                  ),
                  child: Row(
                    children: <Widget>[
                      _ClassAvatar(name: className, size: 42),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              className,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w900,
                                color: HelmPalette.navy900,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${_studentCountOf(cls)} ${L['studentsLabel']} · '
                              '${subjects.length} ${L['subjectsAssigned']} · '
                              '${groups.length} ${L['classDetailSessions']}',
                              style: const TextStyle(
                                  fontSize: 10.5, color: Color(0xFF64748B)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (types.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: types
                          .map((({String id, String name}) t) => _SubjectChip(label: t.name))
                          .toList(),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SectionHeader(
            title:
                '${L['typesForTerm']}${periodName.isEmpty ? '' : ' · $periodName'}',
          ),
          if (groups.isEmpty)
            EmptyState(
              message: subjects.isEmpty
                  ? (L['configureSubjectsFirst']!)
                  : (L['noSessionsForTerm']!),
              icon: Icons.event_busy,
            )
          else
            ...groups.map((group) => _EvaluationProgramCard(
                  group: group,
                  isMaternelle: _scope?.isMaternelle ?? false,
                  isEN: _isEN,
                  onAction: (String action) => _handleAction(group, action),
                )),
        ],
      ),
    );
  }

  // ─── Actions du cycle de vie (sur le GROUPE, comme le web) ─────────────────
  Future<void> _handleAction(_EvalGroup group, String action) async {
    final ExamsRepository repo =
        _repo ?? ExamsRepository(ref.read(apiClientProvider).dio);
    bool ok = false;
    String msg = '';
    final List<ExamEvaluation> targets = group.evaluations
        .where((ExamEvaluation e) => e.status != 'CANCELLED')
        .toList();
    if (action == 'open') {
      ok = await _applyAll(repo.openEvaluation, targets);
      msg = ok ? 'Saisie des notes ouverte.' : 'Ouverture impossible.';
    } else if (action == 'submit') {
      ok = await _applyAll(repo.submitEvaluation, targets);
      msg = ok ? 'Évaluation soumise au directeur.' : 'Soumission impossible.';
    } else if (action == 'validate') {
      ok = await _applyAll(repo.validateEvaluation, targets);
      msg = ok ? 'Évaluation validée — notes verrouillées au registre et aux bulletins.' : 'Validation impossible.';
    } else if (action == 'cancel') {
      final String? reason = await _promptReason();
      if (reason == null) return;
      ok = await _applyAllReason(repo.cancelEvaluation, targets, reason);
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

  Future<bool> _applyAll(
      Future<bool> Function(String id) fn, List<ExamEvaluation> targets) async {
    for (final ExamEvaluation ev in targets) {
      final bool ok = await fn(ev.id);
      if (!ok) return false;
    }
    return true;
  }

  Future<bool> _applyAllReason(
      Future<bool> Function(String id, String reason) fn,
      List<ExamEvaluation> targets,
      String reason) async {
    for (final ExamEvaluation ev in targets) {
      final bool ok = await fn(ev.id, reason);
      if (!ok) return false;
    }
    return true;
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
        isEN: _isEN,
        onCreated: _load,
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// AVATAR de classe — 2 premières lettres, fond bleu (miroir web).
// ─────────────────────────────────────────────────────────────────────────────
class _ClassAvatar extends StatelessWidget {
  const _ClassAvatar({required this.name, this.size = 40});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final String initials = name.length >= 2
        ? name.substring(0, 2).toUpperCase()
        : name.toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: const Color(0xFF2563EB),
        borderRadius: BorderRadius.circular(size * 0.3),
      ),
      child: Text(
        initials,
        style: TextStyle(
          fontSize: size * 0.34,
          fontWeight: FontWeight.w900,
          color: Colors.white,
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Chip matière / type — pastille bleu clair (miroir span web).
// ─────────────────────────────────────────────────────────────────────────────
class _SubjectChip extends StatelessWidget {
  const _SubjectChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: const Color(0xFFBFDBFE)),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: Color(0xFF1D4ED8),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ÉTAPE 1 — Carte TRIMESTRE (miroir PeriodCardGrid web).
// ─────────────────────────────────────────────────────────────────────────────
class _PeriodCard extends StatelessWidget {
  const _PeriodCard({
    required this.period,
    required this.index,
    required this.isEN,
    required this.stats,
    required this.periodName,
    required this.onOpen,
  });

  final ExamPeriod period;
  final int index;
  final bool isEN;
  final ({int evals, int classes}) stats;
  final String periodName;
  final VoidCallback onOpen;

  String _fmtDate(String? d) {
    final DateTime? dt = DateTime.tryParse(d ?? '');
    if (dt == null) return '—';
    return isEN
        ? DateFormat('dd/MM/yyyy').format(dt)
        : _fmtDay.format(dt);
  }

  @override
  Widget build(BuildContext context) {
    final bool active = period.isActive && !period.isClosed;
    final Map<String, String> L = examLabels(isEN ? 'EN' : 'FR');
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onOpen,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: active ? const Color(0xFF6EE7B7) : HelmPalette.borderLight,
                width: active ? 2 : 1,
              ),
              boxShadow: HelmPalette.cardShadow,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: <Color>[Color(0xFFEFF6FF), Color(0xFFEEF2FF)],
                    ),
                    borderRadius: BorderRadius.vertical(top: Radius.circular(15)),
                  ),
                  child: Row(
                    children: <Widget>[
                      _ClassAvatar(name: '$index', size: 40),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              periodName,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w900,
                                color: HelmPalette.navy900,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${_fmtDate(period.startDate)} → ${_fmtDate(period.endDate)}',
                              style: const TextStyle(
                                  fontSize: 10.5, color: Color(0xFF64748B)),
                            ),
                          ],
                        ),
                      ),
                      if (active)
                        StatusBadge(label: L['active']!, bg: const Color(0xFFDCFCE7), fg: const Color(0xFF15803D))
                      else if (period.isClosed)
                        StatusBadge(label: L['closed']!, bg: const Color(0xFFF1F5F9), fg: const Color(0xFF64748B)),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                  child: Row(
                    children: <Widget>[
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: stats.evals > 0
                              ? const Color(0xFFDBEAFE)
                              : const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${stats.evals} ${L['evaluationsLabel']}',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: stats.evals > 0
                                ? const Color(0xFF1D4ED8)
                                : const Color(0xFF94A3B8),
                          ),
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${stats.classes} ${L['classesLabel']}',
                        style: const TextStyle(
                            fontSize: 10.5, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ÉTAPE 2 — Carte CLASSE (miroir ClassCardGrid web).
// ─────────────────────────────────────────────────────────────────────────────
class _ClassCardWeb extends StatelessWidget {
  const _ClassCardWeb({
    required this.className,
    required this.studentCount,
    required this.subjectsCount,
    required this.sessionsCount,
    required this.types,
    required this.hasSubjects,
    required this.isEN,
    required this.labels,
    required this.onTap,
  });

  final String className;
  final int studentCount;
  final int subjectsCount;
  final int sessionsCount;
  final List<({String id, String name})> types;
  final bool hasSubjects;
  final bool isEN;
  final Map<String, String> labels;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: hasSubjects ? HelmPalette.borderLight : const Color(0xFFFCD34D),
                width: 1.5,
              ),
              boxShadow: HelmPalette.cardShadow,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: <Color>[Color(0xFFEFF6FF), Color(0xFFEEF2FF)],
                    ),
                    borderRadius: BorderRadius.vertical(top: Radius.circular(15)),
                  ),
                  child: Row(
                    children: <Widget>[
                      _ClassAvatar(name: className),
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
                                fontWeight: FontWeight.w900,
                                color: HelmPalette.navy900,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '$studentCount ${labels['studentsLabel']} · $subjectsCount ${labels['subjectsAssigned']}',
                              style: const TextStyle(
                                  fontSize: 10.5, color: Color(0xFF64748B)),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: sessionsCount > 0
                              ? const Color(0xFFDBEAFE)
                              : const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '$sessionsCount ${labels['sessionsLabel']}',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: sessionsCount > 0
                                ? const Color(0xFF1D4ED8)
                                : const Color(0xFF64748B),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        labels['typesForTerm']!,
                        style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF94A3B8),
                          letterSpacing: 0.8,
                        ),
                      ),
                      const SizedBox(height: 6),
                      if (types.isNotEmpty)
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: types
                              .map((({String id, String name}) t) => _SubjectChip(label: t.name))
                              .toList(),
                        )
                      else
                        Text(
                          hasSubjects
                              ? (labels['noSessionsForTerm']!)
                              : (labels['configureSubjectsFirst']!),
                          style: const TextStyle(
                              fontSize: 10.5,
                              fontStyle: FontStyle.italic,
                              color: Color(0xFF94A3B8)),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ÉTAPE 3 — Carte session groupée (miroir EvaluationProgramCard web).
// ─────────────────────────────────────────────────────────────────────────────
class _EvaluationProgramCard extends StatelessWidget {
  const _EvaluationProgramCard({
    required this.group,
    required this.isMaternelle,
    required this.isEN,
    required this.onAction,
  });

  final _EvalGroup group;
  final bool isMaternelle;
  final bool isEN;
  final void Function(String action) onAction;

  String get _dateRange {
    final DateTime? sd = DateTime.tryParse(group.startDate ?? '');
    final DateTime? ed = DateTime.tryParse(group.endDate ?? '');
    if (sd == null) return isEN ? 'Date not set' : 'Date non définie';
    final bool sameDay = ed != null &&
        sd.year == ed.year && sd.month == ed.month && sd.day == ed.day;
    String f(DateTime d) => isEN
        ? DateFormat('MMM d, yyyy', 'en_US').format(d)
        : _fmtDay.format(d);
    if (sameDay || ed == null) {
      return isEN ? 'On ${f(sd)}' : 'Le ${f(sd)}';
    }
    return isEN ? 'From ${f(sd)} to ${f(ed)}' : 'Du ${f(sd)} au ${f(ed)}';
  }

  @override
  Widget build(BuildContext context) {
    final ({String label, Color bg, Color fg}) status = group.headerStatus;
    final ExamEvaluation ref1 = group.firstActiveEvaluation ?? group.firstEvaluation;
    final bool canOpen = ref1.status == 'DRAFT' || ref1.status == 'PLANNED';
    final bool canSubmit = ref1.status == 'OPEN_FOR_GRADING';
    final bool canValidate = ref1.status == 'SUBMITTED';
    final bool canCancel = ref1.status != 'VALIDATED' &&
        ref1.status != 'LOCKED' &&
        ref1.status != 'CANCELLED';

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: HelmPalette.borderLight, width: 1.5),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // ── En-tête : classe + statut agrégé ──
          Container(
            padding: const EdgeInsets.all(14),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: <Color>[Color(0xFFEFF6FF), Color(0xFFEEF2FF)],
              ),
              borderRadius: BorderRadius.vertical(top: Radius.circular(15)),
            ),
            child: Row(
              children: <Widget>[
                _ClassAvatar(name: group.className),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        group.className,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w900,
                          color: HelmPalette.navy900,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${group.subjects.length} ${isEN ? (group.subjects.length > 1 ? 'subjects to assess' : 'subject to assess') : (group.subjects.length > 1 ? 'matières à composer' : 'matière à composer')}',
                        style: const TextStyle(
                            fontSize: 10.5, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
                StatusBadge(label: status.label, bg: status.bg, fg: status.fg),
              ],
            ),
          ),

          // ── Corps : type + période + dates + matières + barème ──
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  group.evaluationTypeLabel ??
                      evalTypeFullName(group.evaluationTypeCode, group.evaluationTypeName),
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                ),
                if (group.periodName.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      translatePeriodName(group.periodName, isEN ? 'EN' : 'FR'),
                      style: const TextStyle(
                          fontSize: 10.5, color: Color(0xFF64748B)),
                    ),
                  ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Row(
                    children: <Widget>[
                      const Icon(Icons.calendar_month, size: 13, color: Color(0xFF3B82F6)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _dateRange,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF334155),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  isEN ? 'Subjects to assess' : 'Matières à composer',
                  style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF94A3B8),
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 6),
                if (group.subjects.isEmpty)
                  Text(
                    isEN ? 'No subject' : 'Aucune matière',
                    style: const TextStyle(
                        fontSize: 10.5,
                        fontStyle: FontStyle.italic,
                        color: Color(0xFF94A3B8)),
                  )
                else
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: group.subjects
                        .map((({String id, String name}) s) => _SubjectChip(label: s.name))
                        .toList(),
                  ),
                if (!isMaternelle) ...<Widget>[
                  const SizedBox(height: 10),
                  Row(
                    children: <Widget>[
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFFDBEAFE),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '/${group.maxScore % 1 == 0 ? group.maxScore.toInt() : group.maxScore}',
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF1D4ED8),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE2E8F0),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'coef ${group.coefficient % 1 == 0 ? group.coefficient.toInt() : group.coefficient}',
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF334155),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),

          // ── Pied : actions du cycle de vie (comme le web) ──
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(15)),
              border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              alignment: WrapAlignment.end,
              children: <Widget>[
                if (canOpen)
                  MiniActionButton(
                    label: isEN ? 'Open grading' : 'Ouvrir la saisie',
                    icon: Icons.play_arrow,
                    filled: true,
                    color: const Color(0xFFD97706),
                    onPressed: () => onAction('open'),
                  ),
                if (canSubmit)
                  MiniActionButton(
                    label: isEN ? 'Submit' : 'Soumettre',
                    icon: Icons.send,
                    color: const Color(0xFF7C3AED),
                    onPressed: () => onAction('submit'),
                  ),
                if (canValidate)
                  MiniActionButton(
                    label: isEN ? 'Validate' : 'Valider',
                    icon: Icons.check_circle,
                    color: HelmPalette.emeraldDeep,
                    onPressed: () => onAction('validate'),
                  ),
                if (canCancel)
                  MiniActionButton(
                    label: isEN ? 'Cancel' : 'Annuler',
                    icon: Icons.close,
                    color: HelmPalette.crimson500,
                    onPressed: () => onAction('cancel'),
                  ),
                if (!canOpen && !canSubmit && !canValidate && !canCancel)
                  Text(
                    isEN ? 'No action' : 'Aucune action',
                    style: const TextStyle(
                        fontSize: 10.5,
                        fontStyle: FontStyle.italic,
                        color: Color(0xFF94A3B8)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Formulaire de création d'évaluation (miroir du modal web).
// ⭐ SCOPÉ : classes du niveau/piste uniquement ; la piste linguistique de
//    l'évaluation SUIT la classe sélectionnée (web : language du scope).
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
    required this.isEN,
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
  final bool isEN;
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
            _Dropdown<Map<String, dynamic>>(
              label: 'Classe',
              items: widget.classes
                  .map((Map<String, dynamic> c) => (
                        id: '${c['id']}',
                        label: classNameForScope(c, isEN: widget.isEN),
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
                  .map((ExamEvaluationType t) => (
                        id: t.id,
                        label: evalTypeFullName(t.code, t.name),
                      ))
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
                  .map((ExamPeriod p) => (
                        id: p.id,
                        label: translatePeriodName(p.name, widget.isEN ? 'EN' : 'FR'),
                      ))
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
