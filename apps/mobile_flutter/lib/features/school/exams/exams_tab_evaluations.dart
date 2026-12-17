import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/auth/year_helpers.dart';
import '../../../core/api/api_client.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../../../shared/utils/eval_labels.dart';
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

// ⭐ 2026-12-15 — SUPPRIMÉ : `final DateFormat _fmtDay = DateFormat('d MMM
//    yyyy', 'fr')` top-level. Sans initializeDateFormatting() (ajouté dans
//    main.dart le même jour), sa simple PREMIÈRE LECTURE levait
//    LocaleDataException → l'onglet Évaluations entier passait en page grise
//    dès la grille des trimestres. Les dates passent désormais par
//    examDayFormat/examDateRange (exams_shared.dart) : localisées + repli sûr.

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
  /// Listes MUTABLES — le regroupement les remplit au fil des évaluations
  /// (miroir web buildEvaluationGroups : subjects.push / evaluations.push).
  List<({String id, String name})> subjects;
  List<ExamEvaluation> evaluations;
  final ExamEvaluation firstEvaluation;
  ExamEvaluation? firstActiveEvaluation;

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
  // ⭐ 2026-12-16 — Échec RÉEL du chargement des classes (403 périmètre /
  //    400 niveau / 500 / réseau) : distingué d'un vrai « aucune classe »
  //    (miroir web : bannière d'erreur BFF route.ts — jamais de faux vide).
  bool _classesFailed = false;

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
      final String? year = (await ensureAcademicYearFrom(ref)).yearId ?? examsAcademicYearId(ref);
      if (year == null || year.isEmpty) {
        setState(() {
          _loading = false;
          _error = 'Aucune année académique active — veuillez sélectionner une année scolaire.';
        });
        return;
      }
      _repo ??= ExamsRepository(ref.read(apiClientProvider).dio);

      // ⭐ RENDU PROGRESSIF (2026-12-14) : étape 1 = navigation (classes +
      //    trimestres) → la grille trimestres/classes s'affiche IMMÉDIATEMENT
      //    (_loading=false) ; étape 2 = évaluations + matières → les fiches
      //    se remplissent en arrière-plan. L'ancienne version attendait les
      //    4 réponses en tout-ou-rien → « zone grise à l'infini » perçue dès
      //    qu'un seul appel traînait.
      //    ⭐ 2026-12-16 (PARITÉ WEB) — classes STRICTES + schoolLevelId en
      //    query + bypass cache 5 min : le BFF web envoie TOUJOURS le niveau
      //    explicite (comptes restreints : UUID par niveau) ; le mobile se
      //    fiais du header global null pour un secrétaire multi-niveaux →
      //    400 avalée → « aucune classe avec évaluation programmée pour ce
      //    trimestre » alors que les stats trimestres (évaluations, non
      //    scopées) affichaient 5 classes / 63 évaluations.
      List<Map<String, dynamic>>? allClassesRaw = null;
      List<ExamPeriod> periods = const <ExamPeriod>[];
      try {
        ApiClient.bypassCache = true;
        final List<dynamic> nav = await Future.wait(<Future<dynamic>>[
          _repo!.classesStrict(year, schoolLevelId: scope.levelId),
          _repo!.periods(year),
        ]).timeout(const Duration(seconds: 30));
        allClassesRaw = nav[0] as List<Map<String, dynamic>>?;
        periods = nav[1] as List<ExamPeriod>;
      } finally {
        ApiClient.bypassCache = false;
      }
      if (!mounted) return;
      final bool classesFailed = allClassesRaw == null;
      final List<Map<String, dynamic>> allClasses = allClassesRaw ?? const <Map<String, dynamic>>[];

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
        _classes = levelClasses;
        _periods = sortedPeriods;
        _classesFailed = classesFailed;
        _loading = false;
      });

      List<ExamEvaluation> evals = const <ExamEvaluation>[];
      List<ClassSubject> cs = const <ClassSubject>[];
      try {
        final List<dynamic> res2 = await Future.wait(<Future<dynamic>>[
          _repo!.evaluations(year, schoolLevelId: scope.levelId, language: scope.language),
          _repo!.classSubjects(year),
        ]).timeout(const Duration(seconds: 30));
        if (!mounted) return;
        evals = res2[0] as List<ExamEvaluation>;
        cs = res2[1] as List<ClassSubject>;
      } on TimeoutException {
        // Navigation déjà affichée ; les fiches montrent « aucune
        // évaluation » — réessayables via pull-to-refresh.
      } catch (_) {
        // idem — échec toléré pour ne pas casser la navigation.
      }
      setState(() {
        _evaluations = evals;
        _classSubjects = cs;
        if (evals.isEmpty && levelClasses.isEmpty && !classesFailed) {
          _error = 'Impossible de charger les évaluations — vérifiez la connexion puis réessayez.';
        }
      });
    } on TimeoutException {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Chargement trop long — vérifiez la connexion puis réessayez.';
        });
      }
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

  /// ⭐ FIX FUITE 2026-12-15 — Résolution classe physique → classe officielle
  ///    (miroir web : assignmentsForClass). Les class_subjects du module
  ///    Pédagogie vivent sur la classe OFFICIELLE (academicClassId =
  ///    pedagogy_academic_classes.id) alors que le sélecteur liste les classes
  ///    PHYSIQUES (/classes → id). Avant : comparaison directe id physique vs
  ///    academicClassId → les matières n'étaient JAMAIS appariées (0 matière
  ///    par classe). Désormais : classes.officialClassId → cartes matières.
  String? _officialIdOf(String? classId) {
    if (classId == null || classId.isEmpty) return null;
    for (final Map<String, dynamic> c in _classes) {
      if ('${c['id']}' == classId) {
        final String? off = c['officialClassId']?.toString();
        return (off != null && off.isNotEmpty) ? off : null;
      }
    }
    return null;
  }

  List<ClassSubject> _subjectsForClass(String? classId) {
    if (classId == null || classId.isEmpty) return const <ClassSubject>[];
    final String? officialId = _officialIdOf(classId);
    return _classSubjects
        .where((ClassSubject s) =>
            s.classId == officialId || // carte sur la classe officielle
            s.classId == classId) // carte legacy sur la classe physique
        .where((ClassSubject s) {
          // ⭐ FIX FUITE 2026-12-15 — isolation PAR PISTE (exigence promoteur) :
          // piste FR → matières FR uniquement (non marquées = FR historique) ;
          // piste EN → matières EN uniquement. Dans les écoles bilingues la
          // classe officielle porte AUSSI les cartes de l'autre piste
          // (ensureEnSubjectCardsForFrClass) — sans filtre, le sélecteur de
          // création mélangait les matières FR et EN.
          final String? lang = s.language?.toUpperCase();
          if (_isEN) return lang == 'EN';
          return lang == null || lang.isEmpty || lang == 'FR';
        })
        .toList();
  }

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
    // ⭐ 2026-12-18 — MOIS PAR DATE DE FIN + ANTI-COLLISION (règle
    //    promoteur, miroir web buildEvalLabels) : une évaluation du mois de
    //    novembre peut DÉMARRER le 30 octobre — son mois vient de sa DATE
    //    DE FIN ; et deux évaluations mensuelles d'une même famille (EM /
    //    INT / DS / EN) d'un même scope classe × période ne partagent
    //    jamais un mois (EM1 = octobre ⇒ EM2 = novembre).
    final Map<String, List<EvalMonthInput>> scopeInputs = <String, List<EvalMonthInput>>{};
    for (final _EvalGroup g in out) {
      final String scopeKey = '${g.classId}|${g.periodId}';
      final List<EvalMonthInput> inputs =
          scopeInputs.putIfAbsent(scopeKey, () => <EvalMonthInput>[]);
      for (final ExamEvaluation ev in g.evaluations) {
        inputs.add(EvalMonthInput(
          code: ev.evaluationTypeCode,
          name: ev.evaluationTypeName,
          endDate: ev.endDate,
          evaluationDate: ev.evaluationDate,
          startDate: ev.startDate,
        ));
      }
    }
    final Map<String, Map<String, String>> labelsByScope = <String, Map<String, String>>{
      for (final MapEntry<String, List<EvalMonthInput>> e in scopeInputs.entries)
        e.key: buildEvalLabelsForScope(e.value, isEn: _isEN),
    };
    return out.map((_EvalGroup g) {
      final String code = (g.evaluationTypeCode ?? '').toUpperCase().trim();
      final Map<String, String> scopeLabels =
          labelsByScope['${g.classId}|${g.periodId}'] ?? const <String, String>{};
      final String? resolved = code.isEmpty ? null : scopeLabels[code];
      final String fullName = evalTypeFullName(g.evaluationTypeCode, g.evaluationTypeName);
      // Repli mono-groupe : mois de la date de FIN de la session.
      final String month = _monthLabelOfGroup(g);
      final String label = resolved ?? (fullName + (month.isEmpty ? '' : ' – $month'));
      return _EvalGroup(
        key: g.key,
        classId: g.classId,
        className: g.className,
        evaluationTypeId: g.evaluationTypeId,
        evaluationTypeName: g.evaluationTypeName,
        evaluationTypeCode: g.evaluationTypeCode,
        evaluationTypeLabel: label,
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

  /// Mois de la session (repli mono-groupe) : DATE DE FIN prioritaire —
  /// une évaluation du mois de novembre peut démarrer le 30 octobre.
  String _monthLabelOfGroup(_EvalGroup g) {
    final DateTime? d = evalEffectiveDateOf(
          endDate: g.endDate,
          evaluationDate: g.startDate,
          startDate: g.startDate,
        ) ??
        DateTime.tryParse(g.startDate ?? '');
    if (d == null) return '';
    return _isEN
        ? '${kEvalMonthsEn[d.month - 1]} ${d.year}'
        : 'mois d\u2019${kEvalMonthsFr[d.month - 1]} ${d.year}';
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
    if (_classesFailed) {
      // ⭐ 2026-12-16 — échec réseau/serveur : panneau d'erreur honnête
      //    (jamais de faux « aucune classe avec évaluation programmée »).
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[
          ErrorPanel(
            message: _error ??
                'Impossible de charger les classes — vérifiez la connexion puis réessayez.',
            onRetry: _load,
          ),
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
    // ⭐ 2026-12-16 (PARITÉ WEB STRICTE — page.tsx:2454-2486) : le web ne
    //    liste QUE les classes ayant des sessions dans le trimestre sélectionné
    //    (filter(sessionsCount > 0)) ; l'état vide « aucune classe avec
    //    évaluations programmées pour ce trimestre » n'apparaît QUE quand
    //    aucune classe du niveau n'a de session dans CE trimestre — plus un
    //    état vide global calculé sans le trimestre.
    final List<Map<String, dynamic>> visibleClasses = _classes
        .where((Map<String, dynamic> cls) =>
            _groupsFor('${cls['id']}').isNotEmpty)
        .toList();
    if (_classes.isEmpty || visibleClasses.isEmpty) {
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
          ...visibleClasses.map((Map<String, dynamic> cls) {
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
    } else if (action == 'edit') {
      // ⭐ FIX (EXAMS-A) — Modifier : feuille en mode ÉDITION pré-remplie
      //    depuis le groupe (miroir handleOpenEdit web).
      await _openEditSheet(group);
      return;
    } else if (action == 'delete') {
      // ⭐ FIX (EXAMS-A) — Supprimer : confirmation française puis DELETE
      //    définitif par évaluation non LOCKED (miroir handleDelete web).
      await _confirmDeleteGroup(group);
      return;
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

  /// ⭐ FIX (EXAMS-A) — Suppression d'une session (miroir handleDelete web) :
  /// confirmation française (notes rattachées annoncées), DELETE définitif
  /// pour chaque évaluation non LOCKED, puis actualisation de la liste.
  Future<void> _confirmDeleteGroup(_EvalGroup group) async {
    final ExamsRepository repo =
        _repo ?? ExamsRepository(ref.read(apiClientProvider).dio);
    // LOCKED (délibération) protégé — miroir web (status !== 'LOCKED').
    final List<ExamEvaluation> deletable = group.evaluations
        .where((ExamEvaluation e) => e.status != 'LOCKED')
        .toList();
    if (deletable.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            'Session verrouillée (délibération) — suppression impossible.'),
        backgroundColor: HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    final int gradesTotal = deletable.fold<int>(
        0, (int n, ExamEvaluation e) => n + e.gradesCount);
    final String subjectNames =
        group.subjects.map((({String id, String name}) s) => s.name).join(', ');
    final bool confirmed = await showDialog<bool>(
          context: context,
          builder: (BuildContext ctx) => AlertDialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Text(
              group.subjects.length > 1
                  ? 'Supprimer ${group.subjects.length} évaluation(s) pour ${group.className} ?'
                  : 'Supprimer l\u2019évaluation pour ${group.className} ?',
              style: const TextStyle(
                  fontSize: 15, fontWeight: FontWeight.w800),
            ),
            content: Text(
              'Matières : $subjectNames\n\n'
              '${gradesTotal > 0 ? '$gradesTotal note(s) rattachée(s) seront supprimée(s) définitivement.\n\n' : ''}'
              'Cette action est irréversible.',
              style: const TextStyle(fontSize: 12.5, height: 1.45),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Retour'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(
                  'Supprimer',
                  style: TextStyle(
                    color: HelmPalette.crimson500,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed || !mounted) return;
    final List<String> failures = <String>[];
    for (final ExamEvaluation ev in deletable) {
      final String? err = await repo.deleteEvaluation(ev.id);
      if (err != null) failures.add('${ev.subjectName ?? '—'} : $err');
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(failures.isEmpty
          ? (group.subjects.length > 1
              ? '${deletable.length} évaluation(s) supprimée(s) pour ${group.className}'
              : 'Évaluation supprimée.')
          : 'Suppression échouée — ${failures.length} évaluation(s) NON '
              'supprimée(s) : ${failures.take(2).join(' … ')}'),
      backgroundColor: failures.isEmpty
          ? HelmPalette.emeraldDeep
          : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
    ));
    await _load();
  }

  // ─── Création / édition d'évaluation (bottom sheet, miroir du modal web) ─
  Future<void> _openCreateSheet() async {
    final ExamsRepository repo =
        _repo ?? ExamsRepository(ref.read(apiClientProvider).dio);
    final String? year = (await ensureAcademicYearFrom(ref)).yearId ?? examsAcademicYearId(ref);
    if (year == null || year.isEmpty) return;
    final ExamScope? scope = _scope;

    // ⭐ FIX (EXAMS-A) — types SCOPÉS niveau + piste (miroir web
    //    academicSettingsService.getActive : GET /exams/settings/active?
    //    schoolYearId=&levelCode=&language= → config.assessmentTypes),
    //    repli piste EN First CA / Second CA / Examination, puis ancien
    //    endpoint (tous les types de l'école) si le paramétrage échoue.
    final List<ExamEvaluationType> types =
        await repo.evaluationTypesScoped(
              year,
              levelCode: scope?.levelCode,
              language: scope?.language,
            ) ??
            await repo.evaluationTypes(year);
    // Matières par classe (Pédagogie) — déjà chargées pour l'onglet.
    final List<ClassSubject> subjects = _classSubjects.isNotEmpty
        ? _classSubjects
        : await repo.classSubjects(year);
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
        classSubjects: subjects,
        defaultClassId: _openClassId,
        defaultPeriodId: _selectedPeriodId,
        isEN: _isEN,
        isMaternelle: scope?.isMaternelle ?? false,
        scopeLanguage: scope?.language ?? 'FR',
        onCreated: _load,
      ),
    );
  }

  /// ⭐ FIX (EXAMS-A) — ÉDITION d'une session (miroir handleOpenEdit web) :
  /// même feuille pré-remplie depuis le groupe (type unique, matières
  /// cochables, dates, barème) ; à l'enregistrement : DIFF matières —
  /// retirées → DELETE définitif, conservées → PATCH, ajoutées → bulk.
  Future<void> _openEditSheet(_EvalGroup group) async {
    final ExamsRepository repo =
        _repo ?? ExamsRepository(ref.read(apiClientProvider).dio);
    final String? year = (await ensureAcademicYearFrom(ref)).yearId ?? examsAcademicYearId(ref);
    if (year == null || year.isEmpty) return;
    final ExamScope? scope = _scope;

    final List<ExamEvaluationType> types =
        await repo.evaluationTypesScoped(
              year,
              levelCode: scope?.levelCode,
              language: scope?.language,
            ) ??
            await repo.evaluationTypes(year);
    final List<ClassSubject> subjects = _classSubjects.isNotEmpty
        ? _classSubjects
        : await repo.classSubjects(year);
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
        classSubjects: subjects,
        defaultClassId: group.classId == '_no_class' ? null : group.classId,
        defaultPeriodId:
            group.periodId == '_no_period' ? null : group.periodId,
        isEN: _isEN,
        isMaternelle: scope?.isMaternelle ?? false,
        scopeLanguage: scope?.language ?? 'FR',
        editGroup: group,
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
    // ⭐ 2026-12-15 — examDayFormat (localisé + repli sûr) : l'ancien
    //    _fmtDay = DateFormat('d MMM yyyy', 'fr') top-level levait
    //    LocaleDataException (intl non initialisé) → PAGE GRISE dès la
    //    grille des trimestres (étape 1 de l'onglet Évaluations).
    return isEN
        ? DateFormat('dd/MM/yyyy').format(dt)
        : examDayFormat(dt, isEN: false);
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

  // ⭐ 2026-12-15 — examDateRange (helper localisé avec repli sûr) :
  //    DateFormat('d MMM yyyy', 'fr') direct (_fmtDay) levait
  //    LocaleDataException (intl non initialisé) → page grise de l'onglet.
  String get _dateRange => examDateRange(
        DateTime.tryParse(group.startDate ?? ''),
        DateTime.tryParse(group.endDate ?? ''),
        isEN: isEN,
      );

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
    // ⭐ FIX (EXAMS-A) — actions manquantes (miroir getAvailableActions web) :
    //    Modifier tant que non validée/verrouillée/annulée ; Supprimer tant
    //    que non verrouillée (seul LOCKED — délibération — reste protégé).
    final bool canEdit = canCancel;
    final bool canDelete = ref1.status != 'LOCKED';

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
                if (canEdit)
                  MiniActionButton(
                    label: isEN ? 'Edit' : 'Modifier',
                    icon: Icons.edit_outlined,
                    color: const Color(0xFF2563EB),
                    onPressed: () => onAction('edit'),
                  ),
                if (canCancel)
                  MiniActionButton(
                    label: isEN ? 'Cancel' : 'Annuler',
                    icon: Icons.close,
                    color: const Color(0xFFEA580C),
                    onPressed: () => onAction('cancel'),
                  ),
                if (canDelete)
                  MiniActionButton(
                    label: isEN ? 'Delete' : 'Supprimer',
                    icon: Icons.delete_outline,
                    color: HelmPalette.crimson500,
                    onPressed: () => onAction('delete'),
                  ),
                if (!canOpen && !canSubmit && !canValidate && !canEdit &&
                    !canCancel && !canDelete)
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
// Formulaire de création / édition d'évaluation (miroir du modal web).
// ⭐ FIX (EXAMS-A) — parité complète avec le modal web (réorganisation du
//    2026-11-17) :
//    • CRÉATION (modal simplifié) : CLASSES en MULTI-sélection (cases à
//      cocher + Tout sélectionner / Tout désélectionner) + TRIMESTRE +
//      TYPE(S) multi-sélection — les matières de CHAQUE classe (Pédagogie >
//      Matières & Programmes) sont associées AUTOMATIQUEMENT (aperçu) ;
//      types SCOPÉS niveau + piste (GET /exams/settings/active — repli EN :
//      First CA / Second CA / Examination) ; envoi via le bulk create
//      (POST /institutional-exams/evaluations/bulk) avec subjectsByClass
//      (matières PROPRES à chaque classe) + language (piste) ;
//    • MATERNELLE : qualitatif (TS/S/PS) — barème/coef masqués, 0/0 envoyés
//      (miroir web ~1671-1684) ;
//    • PISTE EN : pas de coefficient, barème par type (CA 20 / Exam 60) ;
//    • ÉDITION d'une session : pré-remplissage complet (type unique, dates,
//      barème, matières cochables) + DIFF matières à l'enregistrement
//      (retirées → DELETE, conservées → PATCH, ajoutées → bulk) — miroir
//      handleSave web (2026-11-19, notes des matières conservées préservées).
// ─────────────────────────────────────────────────────────────────────────────
class _CreateEvaluationSheet extends StatefulWidget {
  const _CreateEvaluationSheet({
    required this.repo,
    required this.yearId,
    required this.classes,
    required this.periods,
    required this.types,
    required this.classSubjects,
    required this.isEN,
    required this.isMaternelle,
    required this.scopeLanguage,
    required this.onCreated,
    this.defaultClassId,
    this.defaultPeriodId,
    this.editGroup,
  });

  final ExamsRepository repo;
  final String yearId;
  final List<Map<String, dynamic>> classes;
  final List<ExamPeriod> periods;
  final List<ExamEvaluationType> types;

  /// Affectations matières × classes (Pédagogie > Matières & Programmes).
  final List<ClassSubject> classSubjects;
  final String? defaultClassId;
  final String? defaultPeriodId;
  final bool isEN;

  /// Niveau maternelle → évaluation qualitative (pas de barème numérique).
  final bool isMaternelle;

  /// Piste de la portée ('FR' | 'EN') — miroir web language: scopeLang||'FR'.
  final String scopeLanguage;

  /// Non null → mode ÉDITION (session existante — miroir handleOpenEdit web).
  final _EvalGroup? editGroup;
  final Future<void> Function() onCreated;

  @override
  State<_CreateEvaluationSheet> createState() => _CreateEvaluationSheetState();
}

class _CreateEvaluationSheetState extends State<_CreateEvaluationSheet> {
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _descCtrl = TextEditingController();
  final TextEditingController _maxCtrl = TextEditingController();
  final TextEditingController _coefCtrl = TextEditingController(text: '1');
  final TextEditingController _dateCtrl = TextEditingController();
  final TextEditingController _endDateCtrl = TextEditingController();

  bool get _isEdit => widget.editGroup != null;

  // CRÉATION — sélections multiples (miroir form.classIds / evaluationTypeIds).
  final Set<String> _classIds = <String>{};
  final Set<String> _typeIds = <String>{};

  // ÉDITION — classe fixe, type unique, matières cochables (DIFF web).
  String? _classId;
  String? _typeId;
  final Set<String> _subjectIds = <String>{};

  String? _periodId;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final _EvalGroup? group = widget.editGroup;
    if (group != null) {
      // ⭐ Mode ÉDITION — pré-remplissage depuis la 1ère évaluation active
      //    (miroir handleOpenEdit web : firstActiveEvaluation).
      final ExamEvaluation first =
          group.firstActiveEvaluation ?? group.firstEvaluation;
      _classId = group.classId == '_no_class' ? null : group.classId;
      _typeId =
          group.evaluationTypeId == '_no_type' ? null : group.evaluationTypeId;
      _periodId =
          group.periodId == '_no_period' ? null : group.periodId;
      _subjectIds.addAll(group.subjects.map((({String id, String name}) s) => s.id));
      _titleCtrl.text = first.title ?? '';
      _maxCtrl.text = _numText(first.maxScore, widget.isMaternelle ? 0 : 20);
      _coefCtrl.text = _numText(first.coefficient, widget.isMaternelle ? 0 : 1);
      final String today = DateFormat('yyyy-MM-dd').format(DateTime.now());
      _dateCtrl.text =
          _dayOf(first.startDate ?? first.evaluationDate) ?? today;
      _endDateCtrl.text = _dayOf(
              first.endDate ?? first.startDate ?? first.evaluationDate) ??
          today;
    } else {
      // CRÉATION — miroir handleOpenCreate web : classe courante pré-cochée,
      // trimestre courant présélectionné, dates par défaut = aujourd'hui.
      _classId = widget.defaultClassId;
      if (widget.defaultClassId != null) {
        _classIds.add(widget.defaultClassId!);
      }
      _periodId = widget.defaultPeriodId ??
          (widget.periods.isNotEmpty ? widget.periods.first.id : null);
      _maxCtrl.text = widget.isMaternelle ? '0' : '20';
      _coefCtrl.text = widget.isMaternelle ? '0' : '1';
      final String today = DateFormat('yyyy-MM-dd').format(DateTime.now());
      _dateCtrl.text = today;
      _endDateCtrl.text = today;
    }
  }

  /// Matières affectées d'une classe (Pédagogie) — piste linguistique
  /// respectée (miroir matchesLevelLanguage web).
  /// ⭐ FIX FUITE 2026-12-15 :
  ///   1. Résolution classe physique → classe OFFICIELLE (officialClassId)
  ///      comme le web — les class_subjects vivent sur la classe officielle
  ///      (academicClassId), pas sur la section physique du sélecteur.
  ///   2. Filtrage PAR PISTE DE LA PORTÉE (widget.scopeLanguage) et non plus
  ///      par la langue de la classe : sur la piste EN avec classes miroirs
  ///      (classe FR réutilisée en vue EN), ce sont les cartes matières EN —
  ///      posées sur la MÊME classe officielle FR — qui doivent apparaître.
  List<ClassSubject> _subjectsForClassId(String? classId) {
    if (classId == null || classId.isEmpty) return const <ClassSubject>[];
    String? officialId;
    for (final Map<String, dynamic> c in widget.classes) {
      if ('${c['id']}' == classId) {
        final String? off = c['officialClassId']?.toString();
        officialId = (off != null && off.isNotEmpty) ? off : null;
        break;
      }
    }
    final bool isEn =
        widget.scopeLanguage.toUpperCase() == 'EN';
    return widget.classSubjects
        .where((ClassSubject s) =>
            s.classId == officialId ||
            s.classId == classId)
        .where((ClassSubject s) {
          final String? lang = s.language?.toUpperCase();
          if (isEn) return lang == 'EN';
          return lang == null || lang.isEmpty || lang == 'FR';
        })
        .toList();
  }

  /// subjectsByClass du payload bulk — matières PROPRES à chaque classe
  /// (miroir web : une classe peut composer ses propres matières).
  Map<String, List<String>> get _subjectsByClass {
    final Map<String, List<String>> out = <String, List<String>>{};
    for (final String cid in _classIds) {
      out[cid] = _subjectsForClassId(cid)
          .map((ClassSubject s) => s.subjectId)
          .toSet()
          .toList();
    }
    return out;
  }

  String _numText(num? v, num fallback) {
    final num n = (v == null || v == 0) ? fallback : v;
    return n % 1 == 0 ? n.toInt().toString() : '$n';
  }

  String? _dayOf(String? iso) {
    final DateTime? d = DateTime.tryParse(iso ?? '');
    return d == null ? null : DateFormat('yyyy-MM-dd').format(d);
  }

  void _err(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message),
      backgroundColor: HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
    ));
  }

  Future<void> _pickDate(TextEditingController ctrl) async {
    final DateTime initial = DateTime.tryParse(ctrl.text) ?? DateTime.now();
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(initial.year - 2),
      lastDate: DateTime(initial.year + 3),
    );
    if (picked != null) {
      setState(() => ctrl.text = DateFormat('yyyy-MM-dd').format(picked));
    }
  }

  /// Payload de base commun (miroir basePayload web handleSave) : dates ISO,
  /// langue de la piste, barème/coef (maternelle → 0/0 ; EN → pas de
  /// coefficient ; FR → respectSubjectCoefficients).

  Map<String, dynamic> _basePayload() {
    final DateTime? start = DateTime.tryParse(_dateCtrl.text);
    final DateTime? end =
        DateTime.tryParse(_endDateCtrl.text) ?? start;
    final String? startIso = start?.toIso8601String();
    final String? endIso = end?.toIso8601String();
    final Map<String, dynamic> payload = <String, dynamic>{
      'description':
          _descCtrl.text.trim().isEmpty ? null : _descCtrl.text.trim(),
      'periodId': _periodId,
      'evaluationDate': startIso,
      'startDate': startIso,
      'endDate': endIso,
      // ⭐ Miroir web : language: scopeLang || 'FR' (piste de la portée).
      'language': widget.scopeLanguage,
    };
    if (!widget.isMaternelle) {
      payload['maxScore'] =
          num.tryParse(_maxCtrl.text.replaceAll(',', '.')) ?? 20;
      if (!widget.isEN) {
        payload['coefficient'] =
            num.tryParse(_coefCtrl.text.replaceAll(',', '.')) ?? 1;
        // ⭐ Coefficient PAR MATIÈRE de Pédagogie appliqué par le backend.
        payload['respectSubjectCoefficients'] = true;
      }
    } else {
      // ⭐ Maternelle = qualitatif (TS/S/PS) — pas de barème ni coefficient.
      payload['maxScore'] = 0;
      payload['coefficient'] = 0;
    }
    return payload;
  }

  // ── CRÉATION — une programmation par classe × type (bulk, miroir web) ──
  Future<void> _submit() async {
    if (_classIds.isEmpty ||
        _typeIds.isEmpty ||
        _periodId == null ||
        _dateCtrl.text.isEmpty ||
        _endDateCtrl.text.isEmpty) {
      _err(widget.isEN
          ? 'Select the class(es), the term and at least one assessment type.'
          : 'Sélectionnez la/les classe(s), le trimestre et au moins un type d\u2019évaluation.');
      return;
    }
    // Garde-fou web : chaque classe sélectionnée doit avoir SES matières
    // configurées dans Pédagogie > Matières & Programmes.
    final List<String> missing = <String>[];
    for (final String cid in _classIds) {
      if (_subjectsForClassId(cid).isEmpty) {
        missing.add(classNameForScope(
          widget.classes.firstWhere(
            (Map<String, dynamic> c) => '${c['id']}' == cid,
            orElse: () => <String, dynamic>{'name': cid},
          ),
          isEN: widget.isEN,
        ));
      }
    }
    if (missing.isNotEmpty) {
      _err('Aucune matière configurée pour : ${missing.join(', ')} — '
          'paramétrez les matières dans Pédagogie d\u2019abord.');
      return;
    }
    setState(() => _saving = true);
    final ExamPeriod period = widget.periods.firstWhere(
      (ExamPeriod p) => p.id == _periodId,
      orElse: () => ExamPeriod(id: _periodId!, name: ''),
    );
    final String periodLabel =
        translatePeriodName(period.name, widget.scopeLanguage);
    final Map<String, dynamic> base = _basePayload();
    final Map<String, List<String>> subjectsByClass = _subjectsByClass;
    int created = 0;
    final List<String> failures = <String>[];
    // ⭐ Un bulk create PAR type coché (une session d'évaluation par classe
    //    et par type — miroir boucle for typeId web).
    for (final String typeId in _typeIds) {
      final ExamEvaluationType t = widget.types
          .firstWhere((ExamEvaluationType x) => x.id == typeId);
      final String custom = _titleCtrl.text.trim();
      final String title = custom.isNotEmpty
          ? custom
          : (t.name.isNotEmpty ? '${t.name} - $periodLabel' : '');
      final (bool ok, int n, String? err) =
          await widget.repo.createBulkEvaluations(<String, dynamic>{
        ...base,
        'title': title.isEmpty ? null : title,
        'evaluationTypeId': typeId,
        'classIds': _classIds.toList(),
        'subjectsByClass': subjectsByClass,
      });
      created += n;
      if (!ok) failures.add('${t.name} : ${err ?? 'erreur inconnue'}');
    }
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(failures.isEmpty
          ? (created > 0
              ? '$created évaluation(s) programmée(s) — les matières de chaque classe ont été associées automatiquement.'
              : 'Aucune évaluation créée — vérifiez les matières affectées (Pédagogie).')
          : 'Création échouée — ${failures.length} type(s) en échec : ${failures.take(2).join(' … ')}'),
      backgroundColor:
          failures.isEmpty ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
    ));
    if (failures.isEmpty) {
      Navigator.pop(context);
      await widget.onCreated();
    }
  }

  // ── ÉDITION — DIFF matières (miroir handleSave web, garde-fou du
  //    2026-11-19 : les notes des matières conservées ne sont jamais perdues) ─
  Future<void> _submitEdit() async {
    final _EvalGroup group = widget.editGroup!;
    if (_subjectIds.isEmpty ||
        _periodId == null ||
        _typeId == null ||
        _dateCtrl.text.isEmpty ||
        _endDateCtrl.text.isEmpty) {
      _err('Veuillez remplir tous les champs obligatoires.');
      return;
    }
    // Évaluations actives (non annulées) du groupe indexées par matière.
    final Map<String, ExamEvaluation> bySubject = <String, ExamEvaluation>{};
    for (final ExamEvaluation ev in group.evaluations) {
      if (ev.subjectId != null &&
          ev.status != 'CANCELLED' &&
          !bySubject.containsKey(ev.subjectId)) {
        bySubject[ev.subjectId!] = ev;
      }
    }
    final List<String> removed =
        bySubject.keys.where((String sid) => !_subjectIds.contains(sid)).toList();
    final List<String> added =
        _subjectIds.where((String sid) => !bySubject.containsKey(sid)).toList();
    final List<String> kept =
        bySubject.keys.where(_subjectIds.contains).toList();
    final List<ExamEvaluation> removalTargets =
        removed.map((String sid) => bySubject[sid]!).toList();
    // ⭐ Purge des zombies CANCELLED hérités d'anciennes reprogrammations
    //    (miroir purgeTargets web — aucun résidu au back-office).
    final Set<String> removalIds =
        removalTargets.map((ExamEvaluation e) => e.id).toSet();
    final List<ExamEvaluation> purgeTargets = group.evaluations
        .where((ExamEvaluation ev) =>
            ev.status == 'CANCELLED' &&
            ev.subjectId != null &&
            !_subjectIds.contains(ev.subjectId) &&
            !removalIds.contains(ev.id))
        .toList();

    if (removalTargets.isNotEmpty || purgeTargets.isNotEmpty) {
      final bool ok = await _confirmRemoval(removalTargets, purgeTargets);
      if (!ok || !mounted) return;
    }
    setState(() => _saving = true);
    final Map<String, dynamic> base = _basePayload();
    final List<String> failures = <String>[];
    int updated = 0;
    int skipped = 0;
    // 1. Matières retirées + purge → DELETE définitif (notes supprimées).
    for (final ExamEvaluation ev in <ExamEvaluation>[...removalTargets, ...purgeTargets]) {
      final String? err = await widget.repo.deleteEvaluation(ev.id);
      if (err != null) failures.add('${ev.subjectName ?? '—'} : $err');
    }
    // 2. Matières conservées → PATCH des métadonnées (notes + statut
    //    préservés ; VALIDATED/LOCKED protégées — miroir web).
    for (final String sid in kept) {
      final ExamEvaluation ev = bySubject[sid]!;
      if (ev.status == 'VALIDATED' ||
          ev.status == 'LOCKED' ||
          ev.status == 'CANCELLED') {
        skipped++;
        continue;
      }
      final num maxScore =
          num.tryParse(_maxCtrl.text.replaceAll(',', '.')) ?? 20;
      final Map<String, dynamic> payload = <String, dynamic>{
        'title': _titleCtrl.text.trim().isEmpty ? null : _titleCtrl.text.trim(),
        'description':
            _descCtrl.text.trim().isEmpty ? null : _descCtrl.text.trim(),
        'periodId': _periodId,
        'evaluationTypeId': _typeId,
        'evaluationDate': base['evaluationDate'],
        'startDate': base['startDate'],
        'endDate': base['endDate'],
        if (!widget.isMaternelle) ...<String, dynamic>{
          'maxScore': maxScore,
          'coefficient':
              num.tryParse(_coefCtrl.text.replaceAll(',', '.')) ?? 1,
        },
      };
      final String? err = await widget.repo.updateEvaluation(ev.id, payload);
      if (err != null) {
        failures.add('${ev.subjectName ?? '—'} : $err');
      } else {
        updated++;
      }
    }
    // 3. Nouvelles matières → bulk create pour elles seules (miroir web).
    if (added.isNotEmpty) {
      final (bool ok, int n, String? err) =
          await widget.repo.createBulkEvaluations(<String, dynamic>{
        ...base,
        'title':
            _titleCtrl.text.trim().isEmpty ? null : _titleCtrl.text.trim(),
        'evaluationTypeId': _typeId,
        'classIds': <String>[_classId ?? group.classId],
        'subjectIds': added,
      });
      if (!ok) failures.add('Ajout de matières : ${err ?? 'erreur inconnue'}');
    }
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(failures.isEmpty
          ? 'Session modifiée'
              '${updated > 0 ? ' · $updated mise(s) à jour' : ''}'
              '${skipped > 0 ? ' · $skipped validée(s) conservée(s) telles quelles (notes protégées)' : ''}'
              '${removalTargets.length + purgeTargets.length > 0 ? ' · ${removalTargets.length + purgeTargets.length} matière(s) retirée(s)' : ''}'
              '${added.isNotEmpty ? ' · ${added.length} matière(s) ajoutée(s)' : ''}'
          : 'Modification échouée — ${failures.length} évaluation(s) NON modifiée(s) : ${failures.take(2).join(' … ')}'),
      backgroundColor:
          failures.isEmpty ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
    ));
    if (failures.isEmpty) {
      Navigator.pop(context);
      await widget.onCreated();
    }
  }

  /// Garde-fou UX web : confirmation EXPLICITE quand on retire des matières
  /// (surtout si elles portent déjà des notes saisies).
  Future<bool> _confirmRemoval(
    List<ExamEvaluation> removed,
    List<ExamEvaluation> purge,
  ) async {
    final int grades = removed.fold<int>(0, (int n, ExamEvaluation e) => n + e.gradesCount) +
        purge.fold<int>(0, (int n, ExamEvaluation e) => n + e.gradesCount);
    final List<String> lines = <String>[
      for (final ExamEvaluation ev in removed)
        '• ${ev.subjectName ?? '—'}${ev.gradesCount > 0 ? ' (${ev.gradesCount} note(s))' : ''}',
      for (final ExamEvaluation ev in purge)
        '• ${ev.subjectName ?? '—'} (annulée)',
    ];
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Retirer ${removed.length + purge.length} matière(s) de la session ?',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
        ),
        // ⭐ P4 — la liste des matières retirées peut être longue : hauteur
        //    plafonnée + scroll pour garder les actions visibles.
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.5,
          ),
          child: SingleChildScrollView(
            child: Text(
          '${lines.join('\n')}\n\n'
          '${grades > 0 ? '$grades note(s) déjà saisie(s) seront supprimée(s) définitivement.\n\n' : ''}'
          'Les autres matières conservent leurs notes et leur statut.',
          style: const TextStyle(fontSize: 12.5, height: 1.45),
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Retour'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              'Retirer',
              style: TextStyle(
                color: HelmPalette.crimson500,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final bool isMat = widget.isMaternelle;
    return Padding(
      padding: EdgeInsets.fromLTRB(
          16, 16, 16, MediaQuery.of(context).viewInsets.bottom + 20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              _isEdit ? 'Modifier la session' : 'Nouvelle évaluation',
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: HelmPalette.navy900,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              _isEdit
                  ? 'Ajustez le type, le trimestre, les dates, le barème ou les '
                      'matières — les notes des matières conservées sont préservées.'
                  : 'Choisissez les classes, le trimestre et le(s) type(s) : les '
                      'matières de chaque classe (Pédagogie) sont associées '
                      'automatiquement.',
              style: const TextStyle(fontSize: 11, color: HelmPalette.graphite500),
            ),
            const SizedBox(height: 14),

            if (!_isEdit) ...<Widget>[
              // ── 1. CLASSES (sélection multiple — miroir web) ──
              _classCheckList(),
              const SizedBox(height: 10),
              _Dropdown<String>(
                label: 'Période',
                items: widget.periods
                    .map((ExamPeriod p) => (
                          id: p.id,
                          label:
                              '${translatePeriodName(p.name, widget.scopeLanguage)}'
                              '${p.isClosed ? ' (clôturé)' : (p.isActive ? ' (en cours)' : '')}',
                        ))
                    .toList(),
                value: _periodId,
                onChange: (String? v) => setState(() => _periodId = v),
              ),
              const SizedBox(height: 10),
              // ── 3. TYPE(S) d'évaluation (sélection multiple) ──
              _typeCheckList(),
              const SizedBox(height: 10),
              // ── Aperçu : matières associées AUTOMATIQUEMENT par classe ──
              _subjectsPreview(),
              const SizedBox(height: 10),
            ] else ...<Widget>[
              // ── ÉDITION : type unique + période + matières cochables ──
              _Dropdown<String>(
                label: 'Type d\u2019évaluation',
                items: widget.types
                    .map((ExamEvaluationType t) => (
                          id: t.id,
                          label: evalTypeFullName(t.code, t.name),
                        ))
                    .toList(),
                value: _typeId,
                onChange: (String? v) => setState(() => _typeId = v),
                emptyLabel: 'Aucun type configuré (Paramètres)',
              ),
              const SizedBox(height: 10),
              _Dropdown<String>(
                label: 'Période',
                items: widget.periods
                    .map((ExamPeriod p) => (
                          id: p.id,
                          label: translatePeriodName(p.name, widget.scopeLanguage),
                        ))
                    .toList(),
                value: _periodId,
                onChange: (String? v) => setState(() => _periodId = v),
              ),
              const SizedBox(height: 10),
              _subjectCheckList(),
              const SizedBox(height: 10),
            ],

            // ── Titre (optionnel — auto « Type - Période » sinon) ──
            TextField(
              controller: _titleCtrl,
              decoration: InputDecoration(
                labelText: _isEdit ? 'Titre' : 'Titre (optionnel)',
                hintText: 'Ex : Composition Trimestre 1',
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),

            // ── Dates + barème (options avancées web) ──
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _dateCtrl,
                    readOnly: true,
                    onTap: () => _pickDate(_dateCtrl),
                    decoration: const InputDecoration(
                      labelText: 'Début',
                      border: OutlineInputBorder(),
                      isDense: true,
                      suffixIcon: Icon(Icons.calendar_today, size: 16),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _endDateCtrl,
                    readOnly: true,
                    onTap: () => _pickDate(_endDateCtrl),
                    decoration: const InputDecoration(
                      labelText: 'Fin',
                      border: OutlineInputBorder(),
                      isDense: true,
                      suffixIcon: Icon(Icons.calendar_today, size: 16),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (isMat)
              // ⭐ Maternelle — qualitatif (TS/S/PS) : ni barème ni coefficient.
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFFDF2F8),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFBCFE8)),
                ),
                child: const Text(
                  'Évaluation qualitative (TS / S / PS) — pas de barème ni de '
                  'coefficient.',
                  style: TextStyle(fontSize: 11, color: Color(0xFF9D174D)),
                ),
              )
            else
              Row(
                children: <Widget>[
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
                  if (!widget.isEN) ...<Widget>[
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
                ],
              ),
            if (!isMat && widget.isEN)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text(
                  'CA : sur 40 · Examination : sur 60 — les coefficients ne '
                  's\u2019appliquent pas à la piste anglophone.',
                  style: TextStyle(fontSize: 10, color: HelmPalette.graphite500),
                ),
              )
            else if (!isMat)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text(
                  'Les coefficients par matière définis dans Pédagogie sont '
                  'appliqués automatiquement — cette valeur ne sert que de repli.',
                  style: TextStyle(fontSize: 10, color: HelmPalette.graphite500),
                ),
              ),
            const SizedBox(height: 10),
            TextField(
              controller: _descCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Description (optionnelle)',
                hintText: 'Chapitres abordés, consignes particulières…',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 16),
            GradientButton(
              label: _isEdit ? 'Enregistrer les modifications' : 'Créer l\u2019évaluation',
              icon: _isEdit ? Icons.save_outlined : Icons.add,
              loading: _saving,
              onPressed: _saving
                  ? null
                  : (_isEdit ? _submitEdit : _submit),
            ),
          ],
        ),
      ),
    );
  }

  // ── Listes à cases à cocher (miroir web : classes / types multi-select) ──

  Widget _checkListBox({required Widget child}) {
    return Container(
      constraints: const BoxConstraints(maxHeight: 190),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        border: Border.all(color: HelmPalette.borderInput),
        borderRadius: BorderRadius.circular(10),
      ),
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: child,
        ),
      ),
    );
  }

  Widget _checkRow({
    required bool checked,
    required String title,
    String? trailing,
    required ValueChanged<bool?> onChanged,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => onChanged(!checked),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: <Widget>[
            Checkbox(
              value: checked,
              onChanged: onChanged,
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            const SizedBox(width: 2),
            Expanded(
              child: Text(
                title,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 12.5, color: HelmPalette.graphite700),
              ),
            ),
            if (trailing != null)
              Text(
                trailing,
                style: const TextStyle(
                    fontSize: 10, color: HelmPalette.graphite500),
              ),
          ],
        ),
      ),
    );
  }

  Widget _classCheckList() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          'Classes ($_classIds sélectionnée${_classIds.length > 1 ? 's' : ''})',
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w800,
            color: HelmPalette.graphite500,
            letterSpacing: 0.4,
          ),
        ),
        const SizedBox(height: 4),
        if (widget.classes.isEmpty)
          const Text(
            'Aucune classe disponible pour ce niveau.',
            style: TextStyle(fontSize: 11.5, color: HelmPalette.graphite500),
          )
        else ...<Widget>[
          _checkListBox(
            child: Column(
              children: widget.classes.map((Map<String, dynamic> c) {
                final String cid = '${c['id']}';
                final int subjects =
                    _subjectsForClassId(cid).length;
                return _checkRow(
                  checked: _classIds.contains(cid),
                  title: classNameForScope(c, isEN: widget.isEN),
                  trailing:
                      '${_studentCount(c)} élèves · $subjects matière(s)',
                  onChanged: (bool? v) => setState(() {
                    if (v == true) {
                      _classIds.add(cid);
                    } else {
                      _classIds.remove(cid);
                    }
                  }),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              if (_classIds.length < widget.classes.length)
                GestureDetector(
                  onTap: () => setState(() => _classIds
                    ..clear()
                    ..addAll(widget.classes.map((Map<String, dynamic> c) => '${c['id']}'))),
                  child: const Text(
                    'Tout sélectionner',
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF2563EB)),
                  ),
                ),
              if (_classIds.isNotEmpty) ...<Widget>[
                const SizedBox(width: 14),
                GestureDetector(
                  onTap: () => setState(() => _classIds.clear()),
                  child: const Text(
                    'Tout désélectionner',
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite500),
                  ),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }

  Widget _typeCheckList() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          'Types d\u2019évaluation (${_typeIds.length} sélectionné${_typeIds.length > 1 ? 's' : ''})',
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w800,
            color: HelmPalette.graphite500,
            letterSpacing: 0.4,
          ),
        ),
        const SizedBox(height: 2),
        const Text(
          'Cochez un ou plusieurs types — une session d\u2019évaluation sera '
          'créée par classe et par type.',
          style: TextStyle(fontSize: 10, color: HelmPalette.graphite500),
        ),
        const SizedBox(height: 4),
        if (widget.types.isEmpty)
          const Text(
            'Aucun type configuré (Paramètres académiques).',
            style: TextStyle(fontSize: 11.5, color: HelmPalette.graphite500),
          )
        else ...<Widget>[
          _checkListBox(
            child: Column(
              children: widget.types.map((ExamEvaluationType t) {
                return _checkRow(
                  checked: _typeIds.contains(t.id),
                  title: evalTypeFullName(t.code, t.name),
                  onChanged: (bool? v) => setState(() {
                    if (v == true) {
                      _typeIds.add(t.id);
                    } else {
                      _typeIds.remove(t.id);
                    }
                  }),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              if (_typeIds.length < widget.types.length)
                GestureDetector(
                  onTap: () => setState(() =>
                      _typeIds..addAll(widget.types.map((ExamEvaluationType t) => t.id))),
                  child: const Text(
                    'Tout sélectionner',
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF2563EB)),
                  ),
                ),
              if (_typeIds.isNotEmpty) ...<Widget>[
                const SizedBox(width: 14),
                GestureDetector(
                  onTap: () => setState(() => _typeIds.clear()),
                  child: const Text(
                    'Tout désélectionner',
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite500),
                  ),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }

  /// Aperçu — matières associées automatiquement par classe (miroir web).
  Widget _subjectsPreview() {
    if (_classIds.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Text(
          'MATIÈRES ASSOCIÉES AUTOMATIQUEMENT PAR CLASSE',
          style: TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w900,
            color: Color(0xFF94A3B8),
            letterSpacing: 0.8,
          ),
        ),
        const SizedBox(height: 6),
        ..._classIds.map((String cid) {
          final List<ClassSubject> subjects = _subjectsForClassId(cid);
          final Map<String, dynamic> cls = widget.classes.firstWhere(
            (Map<String, dynamic> c) => '${c['id']}' == cid,
            orElse: () => <String, dynamic>{'name': cid},
          );
          return Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: subjects.isEmpty
                    ? const Color(0xFFFCD34D)
                    : HelmPalette.borderLight,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${classNameForScope(cls, isEN: widget.isEN)} — '
                  '${subjects.length} matière(s)',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite700,
                  ),
                ),
                if (subjects.isEmpty)
                  const Text(
                    'Aucune matière affectée — configurez-la dans Pédagogie.',
                    style: TextStyle(
                        fontSize: 10.5, color: Color(0xFFB45309)),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Wrap(
                      spacing: 5,
                      runSpacing: 5,
                      children: subjects
                          .map((ClassSubject s) => _SubjectChip(
                                label: widget.isMaternelle || widget.isEN
                                    ? s.subjectName
                                    : '${s.subjectName} · coef ${s.coefficient % 1 == 0 ? s.coefficient.toInt() : s.coefficient}',
                              ))
                          .toList(),
                    ),
                  ),
              ],
            ),
          );
        }),
      ],
    );
  }

  /// ÉDITION — matières cochables de la classe (DIFF : retirées → DELETE,
  /// ajoutées → bulk create).
  Widget _subjectCheckList() {
    final List<ClassSubject> subjects = _subjectsForClassId(_classId);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          'Matières de la session (${_subjectIds.length} sélectionnée${_subjectIds.length > 1 ? 's' : ''})',
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w800,
            color: HelmPalette.graphite500,
            letterSpacing: 0.4,
          ),
        ),
        const SizedBox(height: 4),
        if (subjects.isEmpty)
          const Text(
            'Aucune matière affectée à cette classe (Pédagogie).',
            style: TextStyle(fontSize: 11.5, color: HelmPalette.graphite500),
          )
        else
          _checkListBox(
            child: Column(
              children: subjects.map((ClassSubject s) {
                return _checkRow(
                  checked: _subjectIds.contains(s.subjectId),
                  title: s.subjectName,
                  trailing: (widget.isMaternelle || widget.isEN)
                      ? null
                      : 'coef ${s.coefficient % 1 == 0 ? s.coefficient.toInt() : s.coefficient}',
                  onChanged: (bool? v) => setState(() {
                    if (v == true) {
                      _subjectIds.add(s.subjectId);
                    } else {
                      _subjectIds.remove(s.subjectId);
                    }
                  }),
                );
              }).toList(),
            ),
          ),
      ],
    );
  }

  int _studentCount(Map<String, dynamic> cls) {
    final dynamic sc = cls['studentCount'] ?? cls['_count'];
    if (sc is num) return sc.toInt();
    if (sc is Map) return ((sc['students'] ?? sc['studentCount'] ?? 0) as num).toInt();
    return 0;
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
