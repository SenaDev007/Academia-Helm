import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/auth/year_helpers.dart';
import '../../../core/api/api_client.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../../../shared/widgets/presence_by_subject_dialog.dart';
import '../../../shared/widgets/student_record_edit_dialog.dart';
import 'exams_repository.dart';
import 'exams_scope.dart';
import 'exams_shared.dart';
import 'eps_subject.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — ONGLET « RATTRAPAGE » (absence / maladie) — lot 2026-12-12.
// Nouvel onglet JUSTE APRÈS « Déverrouillage », organisé comme la Saisie des
// notes (miroir exams_tab_grades.dart) :
//   1. Sélecteurs Classe → Période → Évaluation
//   2. Fiche de rattrapage : SEULS les élèves marqués ABSENT/SICK en session
//      normale (éligibilité serveur GET /institutional-exams/retakes/…)
//   3. ⭐ TABLEAU STRICTEMENT IDENTIQUE à la Saisie des notes — même ligne :
//      identité (nom + crayon « Corriger la fiche » + matricule), champ note
//      /barème, groupe de présence UNIFORME [P][A][M][D] (widget partagé
//      ExamPresenceButtonGroup) et bannières pleine largeur « MALADE » /
//      « ABSENT ». Saisie adaptée au niveau (2e ligne uniquement quand le
//      barème diffère) :
//        · Maternelle  : TS / S / PS (qualitatif)
//        · Primaire    : CM (/18) + CP (/2) — CP éditable si CM ≥ 10
//        · Secondaire  : note /maxScore (1er cycle 6e→3e, 2nd cycle 2nde→Tle)
//      Piste anglophone : Nursery/Primary → saisie numérique EN.
//   4. VALIDATION ENSEIGNANTE DIRECTE — AUCUNE demande de déverrouillage :
//      « Valider le rattrapage » reporte la note dans le Grade ORIGINAL
//      (registre des notes / bulletins / récap mis à jour AUTOMATIQUEMENT)
//      puis VERROUILLE la fiche — seule l'ADMINISTRATION peut modifier
//      (mode admin intégré, endpoint admin-update, permission exams.validate).
// ═══════════════════════════════════════════════════════════════════════════

class ExamsRetakesTab extends ConsumerStatefulWidget {
  const ExamsRetakesTab({super.key});

  @override
  ConsumerState<ExamsRetakesTab> createState() => _ExamsRetakesTabState();
}

class _ExamsRetakesTabState extends ConsumerState<ExamsRetakesTab> {
  ExamsRepository? _repo;

  bool _loading = true;
  String? _error;

  List<Map<String, dynamic>> _classes = const <Map<String, dynamic>>[];
  List<ExamPeriod> _periods = const <ExamPeriod>[];
  List<ExamEvaluation> _evaluations = const <ExamEvaluation>[];

  String? _classId;
  String? _periodId;
  // ⭐ NAVIGATION PAR ÉTAPES (miroir web retakes/page.tsx) :
  //   Étape 1 : Trimestres → Étape 2 : Classes du trimestre → Étape 3 : Fiche.
  String _navStep = 'periods';

  /// ⭐ 2026-12-13 (EXAMS-C) — Badges « rattrapages en attente » : comptes
  /// d'élèves éligibles (ABSENT/SICK) PAR ÉVALUATION (endpoint identique au
  /// web : GET /institutional-exams/retakes/eligible-counts?ids=…, chargé par
  /// tranches de 200 ids comme la garde contrôleur). Affichage miroir web :
  /// pastille violette par trimestre (étape 1), par classe (étape 2) et par
  /// session (étape 3 — max des comptes des évaluations de la session).
  Map<String, int> _retakeCounts = const <String, int>{};

  /// Portée du module (niveau sélectionné à l'ÉTAPE 1) — pilote la piste EN.
  ExamScope? get _scope => examScopeOf(ref);

  /// Nom de la classe ouverte (fiche) — traduit en piste EN.
  String get _openClassName {
    for (final Map<String, dynamic> c in _classes) {
      if ('${c['id']}' == _classId) {
        return classNameForScope(c, isEN: _scope?.isEN ?? false);
      }
    }
    return 'Classe';
  }

  /// ÉTAPE 1 — Trimestres (miroir web retakes/page.tsx).
  Widget _buildRetakePeriodStep() {
    final Map<String, String> L = examLabels(_scope?.language);
    if (_periods.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[
          EmptyState(
            message: '${L['noPeriodsConfigured']} — ${L['noPeriodsHint']}',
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
            'Sélectionnez un trimestre. Les élèves marqués ABSENT/MALADE en '
            'session normale passent ici leur rattrapage.',
            style: const TextStyle(fontSize: 11, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 10),
          for (int i = 0; i < _periods.length; i++) ...<Widget>[
            // ⭐ 2026-12-13 (EXAMS-C) — badge « rattrapages en attente » du
            //    trimestre (miroir RetakeEligibleBadge web, somme des sessions).
            if (_periodRetakes(_periods[i].id) > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: <Widget>[
                    const Spacer(),
                    _RetakeBadge(
                      count: _periodRetakes(_periods[i].id),
                      isEN: _scope?.isEN ?? false,
                    ),
                  ],
                ),
              ),
            GradingPeriodCard(
              period: _periods[i],
              index: i + 1,
              isEN: _scope?.isEN ?? false,
              sessions: _evaluations
                  .where((ExamEvaluation e) =>
                      e.periodId == _periods[i].id &&
                      e.status != 'CANCELLED')
                  .length,
              classes: _evaluations
                  .where((ExamEvaluation e) =>
                      e.periodId == _periods[i].id &&
                      e.status != 'CANCELLED' &&
                      e.classId != null)
                  .map((ExamEvaluation e) => e.classId!)
                  .toSet()
                  .length,
              periodName: translatePeriodName(_periods[i].name, _scope?.language),
              onOpen: () => setState(() {
                _periodId = _periods[i].id;
                _selectedGroup = null;
                _sheets = const <String, RetakeSheetData>{};
                _sheetError = null;
                _navStep = 'classes';
              }),
            ),
          ],
        ],
      ),
    );
  }

  /// ÉTAPE 2 — Classes du trimestre (miroir web retakes/page.tsx) :
  /// « Seuls les élèves marqués ABSENT/MALADE en session normale apparaissent ».
  Widget _buildRetakeClassStep() {
    final Map<String, String> L = examLabels(_scope?.language);
    final ExamPeriod period =
        _periods.firstWhere((ExamPeriod p) => p.id == _periodId,
            orElse: () => _periods.first);
    final String periodName = translatePeriodName(period.name, _scope?.language);
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Row(
            children: <Widget>[
              MiniActionButton(
                label: L['backToPeriods'] ?? 'Retour aux trimestres',
                icon: Icons.arrow_back,
                onPressed: () => setState(() => _navStep = 'periods'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Rattrapage — $periodName',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            // ⭐ 2026-12-16 — échec du chargement → panneau d'erreur + Réessayer
            //    (miroir web retakes/page.tsx:456-462 « Aucune classe trouvée
            //    pour ce niveau » n'apparaît que si l'appel a réussi et renvoyé
            //    0 classe) — jamais un faux « Aucune classe dans ce niveau. »
            //    pour une panne réseau/périmètre.
            child: _error != null && _classes.isEmpty
                ? ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    children: <Widget>[
                      ErrorPanel(message: _error!, onRetry: _load),
                    ],
                  )
                : _classes.isEmpty
                    ? ListView(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                        children: const <Widget>[
                          EmptyState(
                            message: 'Aucune classe dans ce niveau.',
                            icon: Icons.school_outlined,
                          ),
                        ],
                      )
                    : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    children: <Widget>[
                      for (final Map<String, dynamic> cls in _classes) ...<Widget>[
                        // ⭐ 2026-12-13 (EXAMS-C) — badge « rattrapages en
                        //    attente » de la classe (miroir web, somme des
                        //    sessions de la classe pour le trimestre).
                        if (_classRetakes('${cls['id']}') > 0)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Row(
                              children: <Widget>[
                                const Spacer(),
                                _RetakeBadge(
                                  count: _classRetakes('${cls['id']}'),
                                  isEN: _scope?.isEN ?? false,
                                ),
                              ],
                            ),
                          ),
                        GradingClassCard(
                          className: classNameForScope(cls, isEN: _scope?.isEN ?? false),
                          studentCount: _classStudentCount(cls),
                          sessions: _evaluations
                              .where((ExamEvaluation e) =>
                                  e.classId == '${cls['id']}' &&
                                  e.periodId == _periodId &&
                                  e.status != 'CANCELLED')
                              .length,
                          onOpen: () => setState(() {
                            _classId = '${cls['id']}';
                            _selectedGroup = null;
                            _sheets = const <String, RetakeSheetData>{};
                            _sheetError = null;
                            _navStep = 'sheet';
                          }),
                        ),
                      ],
                    ],
                  ),
          ),
        ),
      ],
    );
  }

  int _classStudentCount(Map<String, dynamic> cls) {
    final dynamic sc = cls['studentCount'] ?? cls['_count'];
    if (sc is num) return sc.toInt();
    if (sc is Map) return ((sc['students'] ?? sc['studentCount'] ?? 0) as num).toInt();
    return 0;
  }
  /// ⭐ 2026-12-17 (PARITÉ WEB) — la fiche de rattrapage s'ouvre sur la
  ///    SESSION ENTIÈRE (miroir web retakes/page.tsx : clic sur la CARTE
  ///    session → RetakeSheet(group) avec TOUTES les matières du groupe).
  ///    L'ancienne sélection sur une matière seule était un écart vs web
  ///    (« la sélection est sur une matière, ce qui n'est pas normal »).
  List<ExamEvaluation>? _selectedGroup;

  /// Fiches de rattrapage PAR évaluation du groupe (batch
  /// GET …/retakes/evaluations → { evaluationId: { maxScore, rows } }).
  Map<String, RetakeSheetData> _sheets = const <String, RetakeSheetData>{};
  bool _sheetLoading = false;
  String? _sheetError;
  bool _saving = false;
  bool _validating = false;
  bool _adminEdit = false;

  /// Modifications locales : « studentId|evaluationId » → saisie en cours
  /// (une fiche groupe = toutes les matières, miroir RetakeSheet web).
  final Map<String, RetakeEdit> _edits = <String, RetakeEdit>{};
  /// Contrôleurs de saisie (recréés au chargement, disposés au reset) —
  /// clés « studentId|evaluationId ».
  final Map<String, TextEditingController> _scoreCtrls = <String, TextEditingController>{};
  final Map<String, TextEditingController> _cmCtrls = <String, TextEditingController>{};
  final Map<String, TextEditingController> _cpCtrls = <String, TextEditingController>{};

  @override
  void initState() {
    super.initState();
    ref.listenManual<ExamScopeState>(examScopeProvider, (ExamScopeState? prev, ExamScopeState next) {
      if (prev?.scope?.levelId != next.scope?.levelId) {
        _classId = null;
        _periodId = null;
        _navStep = 'periods';
        _load();
      }
    });
    _load();
  }

  @override
  void dispose() {
    _disposeCtrls();
    super.dispose();
  }

  void _disposeCtrls() {
    _scoreCtrls.forEach((_, TextEditingController c) => c.dispose());
    _scoreCtrls.clear();
    _cmCtrls.forEach((_, TextEditingController c) => c.dispose());
    _cmCtrls.clear();
    _cpCtrls.forEach((_, TextEditingController c) => c.dispose());
    _cpCtrls.clear();
  }

  // ── Niveau de la classe sélectionnée (adaptation de la fiche) ──
  /// ('MATERNELLE'|'PRIMAIRE'|'SECONDAIRE', isEn) — miroir web useExamScope.
  /// ⭐ 2026-12-12 : le CODE du niveau révèle la PISTE — 'PRIMAIRE' = piste
  /// FR (CM/CP obligatoires), 'PRIMARY'/'NURSERY' = piste EN (numérique EN).
  (String, bool) _resolveLevel() {
    final Map<String, dynamic>? cls = _classes
        .cast<Map<String, dynamic>?>()
        .firstWhere((Map<String, dynamic>? c) => c != null && '${c['id']}' == _classId,
            orElse: () => null);
    if (cls != null) {
      final dynamic lvl = cls['schoolLevel'];
      String code = '';
      if (lvl is Map<String, dynamic>) code = '${lvl['code'] ?? ''}'.toUpperCase();
      if (code.isEmpty && cls['schoolLevelCode'] != null) {
        code = '${cls['schoolLevelCode']}'.toUpperCase();
      }
      if (code.isNotEmpty) {
        if (code.contains('MATERN') || code == 'NURSERY') {
          return ('MATERNELLE', code == 'NURSERY');
        }
        if (code.contains('PRIMAIRE') || code == 'PRIMARY') {
          return ('PRIMAIRE', code == 'PRIMARY');
        }
        if (code.contains('SECONDAIRE') || code == 'SECONDARY') {
          return ('SECONDAIRE', false);
        }
      }
    }
    // Repli : heuristique sur le nom de l'évaluation/classe (miroir
    // teacher_exams_screen._isMaternelle).
    final String groupClass = (_selectedGroup == null || _selectedGroup!.isEmpty)
        ? ''
        : (_selectedGroup!.first.className ?? '');
    final String n =
        '$groupClass ${_classes.where((Map<String, dynamic> c) => '${c['id']}' == _classId).map((Map<String, dynamic> c) => '${c['name'] ?? ''}').join(' ')}'
            .toUpperCase();
    if (n.contains('MATERN') || n.contains('NURSERY') || n.contains('SECTION')) {
      return ('MATERNELLE', n.contains('NURSERY'));
    }
    const List<String> primaire = <String>['CI', 'CP ', 'CP1', 'CE1', 'CE2', 'CM1', 'CM2', 'PRIMARY', 'PRIMAIRE'];
    for (final String p in primaire) {
      if (n.contains(' $p') || n.startsWith('$p ') || n.startsWith(p)) {
        return ('PRIMAIRE', !n.contains('PRIMAIRE'));
      }
    }
    return ('SECONDAIRE', false);
  }

  String get _selectedLevel => _resolveLevel().$1;
  bool get _isMaternelle => _selectedLevel == 'MATERNELLE';
  bool get _isPrimaire => _selectedLevel == 'PRIMAIRE';
  /// ⭐ Piste EN (niveau codé NURSERY/PRIMARY) → saisie numérique EN.
  bool get _selectedIsEn => _resolveLevel().$2;
  /// ⭐ CM /18 + CP /2 + TOTAL : PRIMAIRE piste FR uniquement (miroir web).
  bool get _useCmCp => _isPrimaire && !_selectedIsEn;

  /// Rattrapage VALIDÉ (fiche verrouillée — administration seule).
  /// ⭐ Statut d'une évaluation du groupe (miroir evalRetakeStatus web) :
  ///    'NONE' · 'DRAFT' · 'VALIDATED'.
  String _evalRetakeStatus(String evalId) {
    final RetakeSheetData? d = _sheets[evalId];
    if (d == null) return 'NONE';
    final List<RetakeRow> withRetake =
        d.rows.where((RetakeRow r) => r.status != null).toList();
    if (withRetake.isEmpty) return 'NONE';
    return withRetake.every((RetakeRow r) => r.status == 'VALIDATED')
        ? 'VALIDATED'
        : 'DRAFT';
  }

  List<ExamEvaluation> get _groupEvals =>
      _selectedGroup ?? const <ExamEvaluation>[];

  bool get _groupHasRetakes => _groupEvals
      .any((ExamEvaluation e) => _evalRetakeStatus(e.id) != 'NONE');

  /// Groupe verrouillé = des rattrapages existent et AUCUNE évaluation du
  /// groupe n'est en DRAFT (miroir isLocked web).
  bool get _validated =>
      _groupHasRetakes &&
      _groupEvals.every((ExamEvaluation e) => _evalRetakeStatus(e.id) != 'DRAFT');

  /// Ligne d'éligibilité d'un élève pour une évaluation (row null = non
  /// éligible à CETTE matière — cellule « — » comme le web).
  RetakeRow? _rowOf(String studentId, String evalId) {
    final RetakeSheetData? d = _sheets[evalId];
    if (d == null) return null;
    for (final RetakeRow r in d.rows) {
      if (r.studentId == studentId) return r;
    }
    return null;
  }

  // ── ⭐ 2026-12-29 — Santé & Sport : EPS verrouillée pour les élèves INAPTE ──
  /// La matière de cette évaluation est l'EPS (isEpsSubject — code /
  /// abréviation / nom normalisé, eps_subject.dart).
  bool _isEpsEval(ExamEvaluation ev) => isEpsSubject(
      code: ev.subjectCode,
      name: ev.subjectName,
      abbreviation: ev.subjectAbbreviation);

  /// Cellule EPS d'un élève INAPTE — verrouillée défensivement (le serveur
  /// exclut déjà les inaptes des fiches de rattrapage ; garde locale au
  /// même pattern que la saisie des notes).
  bool _inapteEpsCell(String studentId, String evalId) {
    for (final ExamEvaluation ev in _groupEvals) {
      if (ev.id != evalId) continue;
      final RetakeRow? row = _rowOf(studentId, evalId);
      return row != null &&
          isSportInapte(row.sportAptitude) &&
          _isEpsEval(ev);
    }
    return false;
  }

  bool get _canEdit => !_validated || _adminEdit;

  Future<void> _load() async {
    final ExamScope? scope = examScopeOf(ref);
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
      // ⭐ 2026-12-16 (PARITÉ WEB) — classes STRICTES + schoolLevelId en
      //    query + bypass cache 5 min : l'ancien appel avalait toute erreur
      //    (400 « School Level ID is required » des comptes restreints
      //    multi-niveaux, 403 périmètre, timeout) → faux « Aucune classe
      //    dans ce niveau. » — exactement le blocage rapporté.
      List<Map<String, dynamic>>? freshClasses;
      List<ExamPeriod> freshPeriods = const <ExamPeriod>[];
      List<ExamEvaluation>? freshEvalsStrict;
      try {
        ApiClient.bypassCache = true;
        freshClasses =
            await _repo!.classesStrict(year, schoolLevelId: scope.levelId);
        freshPeriods = await _repo!.periods(year);
        // Toutes les évaluations NON annulées : le rattrapage concerne surtout
        // les sessions saisies/verrouillées (SUBMITTED/VALIDATED/LOCKED) mais
        // aussi les fiches en cours (OPEN_FOR_GRADING, DRAFT avec absences).
        // ⭐ SCOPÉ niveau + piste — plus aucun mélange FR/EN.
        freshEvalsStrict = await _repo!.evaluationsStrict(year,
            status: 'OPEN_FOR_GRADING,SUBMITTED,PLANNED,DRAFT,VALIDATED,LOCKED',
            schoolLevelId: scope.levelId, language: scope.language);
      } finally {
        ApiClient.bypassCache = false;
      }
      final List<ExamEvaluation> freshEvals =
          freshEvalsStrict ?? const <ExamEvaluation>[];
      if (!mounted) return;
      // ⭐ Isolation stricte niveau + piste (miroir filterClassesForLevel web).
      final List<Map<String, dynamic>> levelClasses = freshClasses == null
          ? <Map<String, dynamic>>[]
          : filterClassesForLevel(
              freshClasses,
              scope.levelId,
              scope.language,
            );
      sortClassesPedagogically(levelClasses, isEN: scope.isEN);
      final List<ExamPeriod> sortedPeriods = freshPeriods.toList()
        ..sort((ExamPeriod a, ExamPeriod b) {
          final int cmp = a.periodOrder - b.periodOrder;
          if (cmp != 0) return cmp;
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
      setState(() {
        _classes = levelClasses;
        _periods = sortedPeriods;
        _evaluations = freshEvals;
        if (_classId == null && _classes.isNotEmpty) _classId = '${_classes.first['id']}';
        if (_periodId == null && _periods.isNotEmpty) _periodId = _periods.first.id;
        _loading = false;
        if (freshClasses == null) {
          // ⭐ Échec RÉEL : panneau d'erreur honnête (miroir web) au lieu du
          //    faux « aucune classe dans ce niveau ».
          _error = 'Impossible de charger les classes — vérifiez la connexion puis réessayez.';
        } else if (_classes.isEmpty && _evaluations.isEmpty) {
          _error = 'Aucune classe ni évaluation pour ce niveau — vérifiez le niveau actif puis réessayez.';
        }
      });
      await _loadSheet();
      if (mounted) await _loadRetakeCounts();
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

  List<ExamEvaluation> get _evalsForSelection => _evaluations
      .where((ExamEvaluation e) =>
          e.classId == _classId &&
          (_periodId == null || e.periodId == _periodId) &&
          !<String>['CANCELLED'].contains(e.status))
      .toList();

  // ── ⭐ 2026-12-13 (EXAMS-C) — Badges éligibles au rattrapage ────────────────

  /// Clé de session (type × dates) — identique au groupement de l'étape 3.
  String _sessionKey(ExamEvaluation e) {
    final String sd = e.startDate ?? e.evaluationDate;
    final String ed = e.endDate ?? e.startDate ?? e.evaluationDate;
    return '${e.evaluationTypeId ?? '_no_type'}|$sd|$ed';
  }

  /// Compte d'une SESSION = MAX des comptes de ses évaluations (miroir web
  /// retakesByGroup : un élève absent à toutes les matières compte une fois).
  int _sessionRetakes(List<ExamEvaluation> session) {
    int m = 0;
    for (final ExamEvaluation e in session) {
      final int v = _retakeCounts[e.id] ?? 0;
      if (v > m) m = v;
    }
    return m;
  }

  /// Sessions d'un ensemble d'évaluations (groupées par type × dates), dans
  /// l'ordre chronologique.
  List<List<ExamEvaluation>> _groupSessions(Iterable<ExamEvaluation> evals) {
    final Map<String, List<ExamEvaluation>> sessions =
        <String, List<ExamEvaluation>>{};
    for (final ExamEvaluation e in evals) {
      sessions.putIfAbsent(_sessionKey(e), () => <ExamEvaluation>[]).add(e);
    }
    return sessions.values.toList();
  }

  /// Total d'une période (étape 1) : somme des comptes de sessions.
  int _periodRetakes(String periodId) {
    int total = 0;
    for (final List<ExamEvaluation> s in _groupSessions(_evaluations
        .where((ExamEvaluation e) =>
            e.periodId == periodId && e.status != 'CANCELLED'))) {
      total += _sessionRetakes(s);
    }
    return total;
  }

  /// Total d'une classe du trimestre (étape 2) : somme des comptes de sessions.
  int _classRetakes(String classId) {
    int total = 0;
    for (final List<ExamEvaluation> s in _groupSessions(_evaluations
        .where((ExamEvaluation e) =>
            e.classId == classId &&
            e.periodId == _periodId &&
            e.status != 'CANCELLED'))) {
      total += _sessionRetakes(s);
    }
    return total;
  }

  /// Compte d'une session de l'étape 3 (classe ouverte + période courante).
  int _openSessionRetakes(List<ExamEvaluation> session) => _sessionRetakes(session);

  /// Chargement des comptes éligibles (≤ 200 ids par appel — garde contrôleur,
  /// miroir web). Badges OPTIONNELS : un échec n'affiche simplement pas les
  /// pastilles (miroir web `catch → setRetakeCounts({})`).
  Future<void> _loadRetakeCounts() async {
    final ExamsRepository? repo = _repo;
    if (repo == null) return;
    final List<String> ids = _evaluations
        .map((ExamEvaluation e) => e.id)
        .where((String s) => s.isNotEmpty)
        .toSet()
        .toList();
    final Map<String, int> out = <String, int>{};
    for (int i = 0; i < ids.length; i += 200) {
      final List<String> chunk =
          ids.sublist(i, i + 200 > ids.length ? ids.length : i + 200);
      try {
        final Map<String, int>? counts = await repo.retakeEligibleCounts(chunk);
        if (counts != null) out.addAll(counts);
      } catch (_) {
        // badges optionnels — ne jamais bloquer la page
      }
    }
    if (!mounted) return;
    setState(() => _retakeCounts = out);
  }

  String _fmtCtl(num? v) =>
      v == null ? '' : (v % 1 == 0 ? v.toInt().toString() : '$v');

  Future<void> _loadSheet() async {
    final List<ExamEvaluation> group = _groupEvals;
    if (group.isEmpty || _repo == null) {
      _disposeCtrls();
      setState(() => _sheets = const <String, RetakeSheetData>{});
      return;
    }
    setState(() => _sheetLoading = true);
    final List<String> evalIds = group
        .map((ExamEvaluation e) => e.id)
        .where((String s) => s.isNotEmpty)
        .toSet()
        .toList();
    final Map<String, RetakeSheetData>? fetched =
        await _repo!.retakeSheets(evalIds);
    if (!mounted) return;
    if (fetched == null) {
      setState(() {
        _sheetError = 'Impossible de charger la fiche de rattrapage — vérifiez la connexion puis réessayez.';
        _sheets = const <String, RetakeSheetData>{};
        _sheetLoading = false;
      });
      return;
    }
    _disposeCtrls();
    final Map<String, RetakeSheetData> loaded = <String, RetakeSheetData>{};
    for (final ExamEvaluation ev in group) {
      loaded[ev.id] = fetched[ev.id] ??
          RetakeSheetData(
              evaluationId: ev.id,
              maxScore: ev.maxScore,
              rows: const <RetakeRow>[]);
    }
    // Contrôleurs stables par (élève × matière) — la frappe ne perd ni focus
    // ni curseur (miroir saisie des notes).
    for (final RetakeSheetData d in loaded.values) {
      for (final RetakeRow r in d.rows) {
        final String key = '${r.studentId}|${d.evaluationId}';
        _scoreCtrls[key] = TextEditingController(text: _fmtCtl(r.score));
        _cmCtrls[key] = TextEditingController(text: _fmtCtl(r.cm));
        _cpCtrls[key] = TextEditingController(text: _fmtCtl(r.cp));
      }
    }
    setState(() {
      _sheets = loaded;
      _sheetError = null;
      _sheetLoading = false;
      _edits.clear();
      _adminEdit = false;
    });
  }

  // ── Édition (clés « studentId|evaluationId » — fiche groupe) ──
  RetakeEdit _editFor(String studentId, String evalId) {
    final RetakeEdit? e = _edits['$studentId|$evalId'];
    if (e != null) return e;
    final RetakeRow? row = _rowOf(studentId, evalId);
    return row != null ? _baseEdit(row) : const RetakeEdit();
  }

  void _editScore(String studentId, String evalId, String raw, num max) {
    if (_inapteEpsCell(studentId, evalId)) return; // ⭐ EPS inapte — bloqué
    final String cleaned = raw.trim().replaceAll(',', '.');
    final RetakeEdit cur = _editFor(studentId, evalId);
    if (cleaned.isEmpty) {
      setState(() => _edits['$studentId|$evalId'] = RetakeEdit(
          score: null, cm: cur.cm, cp: cur.cp, qualitative: cur.qualitative, absent: cur.absent));
      return;
    }
    final num? v = num.tryParse(cleaned);
    if (v == null) return;
    final num clamped = v > max ? max : (v < 0 ? 0 : v);
    setState(() => _edits['$studentId|$evalId'] = RetakeEdit(
        score: clamped, cm: cur.cm, cp: cur.cp, qualitative: cur.qualitative, absent: null));
  }

  void _editCm(String studentId, String evalId, String raw) {
    if (_inapteEpsCell(studentId, evalId)) return; // ⭐ EPS inapte — bloqué
    final String cleaned = raw.trim().replaceAll(',', '.');
    final num? v = cleaned.isEmpty ? null : num.tryParse(cleaned);
    if (cleaned.isNotEmpty && v == null) return;
    final num clamped = v == null ? 0 : (v > 18 ? 18 : (v < 0 ? 0 : v));
    final RetakeEdit cur = _editFor(studentId, evalId);
    setState(() => _edits['$studentId|$evalId'] = RetakeEdit(
        score: cur.score,
        cm: clamped,
        // ⭐ Parité web : CP éditable seulement si CM ≥ 10 — si CM retombe
        //    sous 10, la valeur CP en cours est remise à 0 (champ + édition).
        cp: clamped < 10 ? 0 : cur.cp,
        qualitative: cur.qualitative,
        absent: null));
    if (clamped < 10) {
      final TextEditingController? cpCtrl = _cpCtrls['$studentId|$evalId'];
      if (cpCtrl != null && cpCtrl.text.isNotEmpty) cpCtrl.clear();
    }
  }

  void _editCp(String studentId, String evalId, String raw) {
    if (_inapteEpsCell(studentId, evalId)) return; // ⭐ EPS inapte — bloqué
    final String cleaned = raw.trim().replaceAll(',', '.');
    final num? v = cleaned.isEmpty ? null : num.tryParse(cleaned);
    if (cleaned.isNotEmpty && v == null) return;
    final num clamped = v == null ? 0 : (v > 2 ? 2 : (v < 0 ? 0 : v));
    final RetakeEdit cur = _editFor(studentId, evalId);
    setState(() => _edits['$studentId|$evalId'] = RetakeEdit(
        score: cur.score, cm: cur.cm, cp: clamped, qualitative: cur.qualitative, absent: null));
  }

  void _setQualitative(String studentId, String evalId, String code) {
    if (_inapteEpsCell(studentId, evalId)) return; // ⭐ EPS inapte — bloqué
    final RetakeEdit cur = _editFor(studentId, evalId);
    setState(() => _edits['$studentId|$evalId'] = RetakeEdit(
        score: cur.score, cm: cur.cm, cp: cur.cp, qualitative: code, absent: null));
  }

  /// Statut de présence AU rattrapage pour UNE matière — miroir de la saisie
  /// des notes : 'PRESENT' · 'ABSENT' · 'SICK' (malade). PRESENT = l'élève a
  /// passé (ou n'a pas encore passé) le rattrapage ; ABSENT/SICK = encore
  /// absent/malade au rattrapage (le Grade original reste en absence).
  String _statusOf(String studentId, String evalId) {
    final RetakeEdit? edit = _edits['$studentId|$evalId'];
    if (edit != null) {
      if (edit.absent != null) return edit.absent == 'SICK' ? 'SICK' : 'ABSENT';
      return 'PRESENT';
    }
    final RetakeRow? row = _rowOf(studentId, evalId);
    if (row != null && row.retakeAbsent) {
      return row.retakeAbsenceType == 'SICK' ? 'SICK' : 'ABSENT';
    }
    return 'PRESENT';
  }

  /// ⭐ Statut UNIFORME de l'élève au rattrapage (groupe [P][A][M] de la
  ///    carte, miroir setRetakeAll web) : actif seulement si TOUTES les
  ///    matières éligibles partagent le même statut ; état mixte → '' (aucun
  ///    bouton actif — le détail par matière fait foi).
  String _studentStatus(String studentId) {
    String? uniform;
    bool any = false;
    for (final ExamEvaluation ev in _groupEvals) {
      if (_rowOf(studentId, ev.id) == null) continue;
      // ⭐ Santé & Sport : EPS d'un élève INAPTE — hors statut agrégé.
      if (_inapteEpsCell(studentId, ev.id)) continue;
      final String st = _statusOf(studentId, ev.id);
      if (!any) {
        uniform = st;
        any = true;
      } else if (uniform != st) {
        return '';
      }
    }
    return any ? (uniform ?? 'PRESENT') : 'PRESENT';
  }

  /// ⭐ Bascule du statut AU rattrapage d'UNE cellule (élève × matière) —
  /// miroir web setCell (RetakeSheet) : re-cliquer le même statut remet à
  /// Présent (valeurs ENREGISTRÉES restaurées) ; absent/malade vide la saisie.
  void _setCellAway(String studentId, String evalId, String target) {
    if (_inapteEpsCell(studentId, evalId)) return; // ⭐ EPS inapte — bloqué
    final bool backToPresent = _statusOf(studentId, evalId) == target;
    final RetakeRow? row = _rowOf(studentId, evalId);
    final RetakeEdit base = row != null ? _baseEdit(row) : const RetakeEdit();
    setState(() {
      _edits['$studentId|$evalId'] = backToPresent
          ? RetakeEdit(
              score: base.score,
              cm: base.cm,
              cp: base.cp,
              qualitative: base.qualitative,
              absent: null)
          : RetakeEdit(score: null, cm: null, cp: null, qualitative: null, absent: target);
    });
    // Synchronise les champs (démontés quand absent/malade, remontés sinon).
    final RetakeEdit e = _edits['$studentId|$evalId']!;
    _syncCtrl(_scoreCtrls['$studentId|$evalId'], e.score);
    _syncCtrl(_cmCtrls['$studentId|$evalId'], e.cm);
    _syncCtrl(_cpCtrls['$studentId|$evalId'], e.cp);
  }

  /// ⭐ Présence de l'élève sur TOUTES ses matières éligibles — miroir EXACT
  /// de setRetakeAll web (RetakeSheet) : P → remise à présent partout (bases
  /// restaurées), A/M → absent/malade partout (saisie vidée).
  void _setRetakeAll(String studentId, String? kind) {
    setState(() {
      for (final ExamEvaluation ev in _groupEvals) {
        final RetakeRow? row = _rowOf(studentId, ev.id);
        if (row == null) continue;
        // ⭐ Santé & Sport : les cellules EPS d'un élève INAPTE ne sont JAMAIS
        //    écrasées par « tout présent/absent/malade » — laissées intactes.
        if (_inapteEpsCell(studentId, ev.id)) continue;
        final String key = '$studentId|${ev.id}';
        if (kind == null) {
          final RetakeEdit base = _baseEdit(row);
          _edits[key] = RetakeEdit(
              score: base.score,
              cm: base.cm,
              cp: base.cp,
              qualitative: base.qualitative,
              absent: null);
        } else {
          _edits[key] = RetakeEdit(
              score: null, cm: null, cp: null, qualitative: null, absent: kind);
        }
      }
    });
    for (final ExamEvaluation ev in _groupEvals) {
      // ⭐ Santé & Sport : cellules EPS d'un élève INAPTE intactes.
      if (_inapteEpsCell(studentId, ev.id)) continue;
      final RetakeEdit? e = _edits['$studentId|${ev.id}'];
      if (e == null) continue;
      _syncCtrl(_scoreCtrls['$studentId|${ev.id}'], e.score);
      _syncCtrl(_cmCtrls['$studentId|${ev.id}'], e.cm);
      _syncCtrl(_cpCtrls['$studentId|${ev.id}'], e.cp);
    }
  }

  void _syncCtrl(TextEditingController? ctrl, num? v) {
    if (ctrl == null) return;
    final String text = _fmtCtl(v);
    if (ctrl.text != text) ctrl.text = text;
  }

  /// ⭐ Bouton D « Détailler la présence » (miroir de la saisie des notes /
  /// PresenceModal web) : dialogue paysage listant TOUTES les matières
  /// éligibles de l'élève (miroir web : subjects = eligibleCols) — statut par
  /// matière au rattrapage.
  Future<void> _openPresenceBySubject(String studentId, String studentName) async {
    final List<PresenceSubject> subjects = <PresenceSubject>[];
    for (final ExamEvaluation ev in _groupEvals) {
      if (_rowOf(studentId, ev.id) == null) continue;
      // ⭐ Santé & Sport : EPS d'un élève INAPTE — hors détail de présence.
      if (_inapteEpsCell(studentId, ev.id)) continue;
      subjects.add(PresenceSubject(
        id: ev.id,
        name: (ev.subjectName?.trim().isNotEmpty ?? false)
            ? ev.subjectName!
            : 'Évaluation',
        status: _statusOf(studentId, ev.id),
      ));
    }
    if (subjects.isEmpty) return;
    await showPresenceBySubjectDialog(
      context,
      studentName: studentName,
      readOnly: !_canEdit,
      subjects: subjects,
      onSet: (String evalId, String newStatus) {
        if (newStatus == 'PRESENT') {
          _setCellAway(studentId, evalId, _statusOf(studentId, evalId));
        } else if (_statusOf(studentId, evalId) != newStatus) {
          _setCellAway(studentId, evalId, newStatus);
        }
      },
    );
  }

  /// ⭐ Modal paysage « Corriger la fiche élève » (miroir de la saisie des
  /// notes / StudentNameEditModal web) : erreur de nom/prénom repérée PENDANT
  /// la saisie du rattrapage → correction immédiate (nom, sexe, téléphone
  /// parent), persistée en base et propagée partout.
  Future<void> _editStudentRecord(RetakeRow row) async {
    final StudentRecordEditResult? result = await showStudentRecordEditDialog(
      context,
      ref: ref,
      studentId: row.studentId,
      studentName: row.studentName,
      matricule: row.matricule,
    );
    if (result == null) return;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(
          'Fiche de l\u2019élève mise à jour — effectif partout'
          '${result.savedPhones > 0 ? ' · ${result.savedPhones} téléphone(s) parent enregistré(s)' : ''}'
          '${result.createdGuardian ? ' · 1 parent ajouté' : ''}'
          '${result.newSportAptitude != null ? ' · Santé sport : ${result.newSportAptitude}' : ''}.'),
      backgroundColor: HelmPalette.emeraldDeep,
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 3),
    ));
    // Le nom est recalculé côté serveur — recharge la fiche pour afficher
    // « NOM Prénom » à jour (parité web onSaved).
    await _loadSheet();
  }

  RetakeEdit _baseEdit(RetakeRow row) => RetakeEdit(
        score: row.score,
        cm: row.cm,
        cp: row.cp,
        qualitative: row.qualitativeCode,
        absent: row.retakeAbsent ? (row.retakeAbsenceType ?? 'ABSENT') : null,
      );

  // ── Enregistrement / validation (PAR évaluation du groupe — miroir web) ──
  /// Payloads groupés par évaluation : { evaluationId: [rows…] } — exactement
  /// le buildPayloads web (RetakeSheet) avant saveRetakes/adminUpdateRetakes.
  Map<String, List<Map<String, dynamic>>> _buildPayloads() {
    final Map<String, List<Map<String, dynamic>>> byEval =
        <String, List<Map<String, dynamic>>>{};
    if (_groupEvals.isEmpty) return byEval;
    final bool useCmCp = _useCmCp;
    final bool isMat = _isMaternelle;
    for (final ExamEvaluation ev in _groupEvals) {
      if (ev.id.isEmpty) continue;
      final List<Map<String, dynamic>> payload = <Map<String, dynamic>>[];
      _edits.forEach((String key, RetakeEdit e) {
        final List<String> parts = key.split('|');
        if (parts.length != 2 || parts[1] != ev.id) return;
        // ⭐ Santé & Sport : les cellules EPS d'un élève INAPTE ne partent
        //    JAMAIS dans le payload (même filtre que les saisies vides).
        if (_inapteEpsCell(parts[0], ev.id)) return;
        final bool hasValue = e.absent != null ||
            e.score != null ||
            e.qualitative != null ||
            (useCmCp && (e.cm != null || e.cp != null));
        if (!hasValue) return;
        payload.add(<String, dynamic>{
          'studentId': parts[0],
          // ⭐ isAbsent=true pour ABSENT et SICK (miroir saisie normale/web).
          'isAbsent': e.absent != null,
          'absenceType': e.absent,
          if (isMat)
            'qualitativeCode': e.absent != null ? null : e.qualitative
          else ...<String, dynamic>{
            // ⭐ 2026-12-12 — CM/CP obligatoires pour le PRIMAIRE piste FR
            //    (miroir web RetakeSheet) ; piste EN → saisie numérique.
            if (useCmCp) ...<String, dynamic>{
              'cm': e.absent != null ? null : e.cm,
              'cp': e.absent != null ? null : e.cp,
              // Primaire : score = CM + CP (miroir web GradingSheet).
              'score': e.absent != null ? null : ((e.cm ?? 0) + (e.cp ?? 0)),
            } else
              'score': e.absent != null ? null : e.score,
          },
          'maxScore': _sheets[ev.id]?.maxScore ?? ev.maxScore,
          'comment': '',
        });
      });
      if (payload.isNotEmpty) byEval[ev.id] = payload;
    }
    return byEval;
  }

  Future<void> _save() async {
    if (_repo == null || _saving || _groupEvals.isEmpty) return;
    final Map<String, List<Map<String, dynamic>>> payloads = _buildPayloads();
    if (payloads.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Rien à enregistrer — saisissez au moins une note de rattrapage.'),
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    setState(() => _saving = true);
    // ⭐ Après validation : l'ADMINISTRATION seule peut modifier — le passage
    //    se fait par admin-update qui RÉAPPLIQUE immédiatement au Grade
    //    original (registre/bulletins à jour). Comme le web : un appel PAR
    //    évaluation du groupe ayant des saisies (Promise.all web).
    final List<String?> results = await Future.wait(<Future<String?>>[
      for (final MapEntry<String, List<Map<String, dynamic>>> entry
          in payloads.entries)
        _validated
            ? _repo!.adminUpdateRetakes(entry.key, entry.value)
            : _repo!
                .saveRetakes(entry.key, entry.value)
                .then((bool ok) => ok
                    ? null
                    : 'Enregistrement impossible — vérifiez la connexion puis réessayez.'),
    ]);
    final int total = payloads.values.fold<int>(0, (int n, List<Map<String, dynamic>> l) => n + l.length);
    String? error;
    for (final String? e in results) {
      if (e != null) {
        error = e;
        break;
      }
    }
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(error ??
          (_validated
              ? '$total note(s) corrigée(s) par l\u2019administration — registre/bulletins mis à jour.'
              : '$total note(s) de rattrapage enregistrée(s).')),
      backgroundColor: error != null ? HelmPalette.crimson500 : HelmPalette.emeraldDeep,
      behavior: SnackBarBehavior.floating,
    ));
    if (error == null) await _loadSheet();
  }

  Future<void> _validate() async {
    if (_repo == null || _validating || _groupEvals.isEmpty) return;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Valider le rattrapage',
          style: TextStyle(
              fontSize: 15, fontWeight: FontWeight.w800, color: HelmPalette.navy900),
        ),
        content: const Text(
          'Les notes de rattrapage seront reportées dans les notes '
          'originales — le registre des notes et les bulletins se mettent '
          'à jour AUTOMATIQUEMENT. Aucune demande de déverrouillage n\u2019est '
          'nécessaire : la fiche sera verrouillée et seule l\u2019administration '
          'pourra la modifier.',
          style: TextStyle(
              fontSize: 12.5, color: HelmPalette.graphite700, height: 1.45),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler',
                style: TextStyle(color: HelmPalette.graphite700)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Valider',
                style: TextStyle(
                    color: HelmPalette.navySite, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    // ⭐ Enregistrer d'abord les saisies en cours (silencieux), puis valider
    //    CHAQUE évaluation du groupe en DRAFT (miroir handleValidate web :
    //    targets = evalIds.filter(status === 'DRAFT') → Promise.all).
    setState(() => _validating = true);
    final Map<String, List<Map<String, dynamic>>> payloads = _buildPayloads();
    if (payloads.isNotEmpty && !_validated) {
      await Future.wait(<Future<bool>>[
        for (final MapEntry<String, List<Map<String, dynamic>>> entry
            in payloads.entries)
          _repo!.saveRetakes(entry.key, entry.value),
      ]);
    }
    final List<String> targets = _groupEvals
        .map((ExamEvaluation e) => e.id)
        .where((String id) => _evalRetakeStatus(id) == 'DRAFT')
        .toList();
    if (targets.isEmpty) {
      if (!mounted) return;
      setState(() => _validating = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Aucune note de rattrapage à valider — saisissez d\u2019abord au moins une note.'),
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    final List<String?> results = await Future.wait(
        targets.map((String id) => _repo!.validateRetakes(id)));
    String? error;
    for (final String? e in results) {
      if (e != null) {
        error = e;
        break;
      }
    }
    if (!mounted) return;
    setState(() => _validating = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(error ??
          'Rattrapage validé — le registre des notes et les bulletins ont été '
          'mis à jour automatiquement. Fiche verrouillée (administration seule).'),
      backgroundColor: error != null ? HelmPalette.crimson500 : HelmPalette.emeraldDeep,
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 4),
    ));
    if (error == null) await _loadSheet();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _navStep == 'periods') {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: const <Widget>[
          ShimmerBox(width: double.infinity, height: 44, radius: 14),
          SizedBox(height: 12),
          ShimmerBox(width: double.infinity, height: 180, radius: 16),
        ],
      );
    }
    if (_error != null && _classes.isEmpty && _navStep == 'periods') {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[ErrorPanel(message: _error!, onRetry: _load)],
      );
    }

    // ⭐ NAVIGATION PAR ÉTAPES (miroir web retakes/page.tsx) :
    //   Étape 1 : Trimestres → Étape 2 : Classes → Étape 3 : Fiche (sessions).
    if (_navStep == 'periods') {
      return _buildRetakePeriodStep();
    }
    if (_navStep == 'classes') {
      return _buildRetakeClassStep();
    }
    if (_selectedGroup == null || _selectedGroup!.isEmpty) {
      return _buildRetakeSheetStep(); // sessions à rattraper (cartes session)
    }
    return _buildRetakeGradingStep(); // fiche de rattrapage de la session
  }

  /// ÉTAPE 3 — Fiche de la classe : SESSIONS (classe × type × dates) avec
  /// leurs matières (miroir web retakes/page.tsx — ⭐ 2026-12-17 : clic sur la
  /// CARTE session → fiche du groupe entier, comme le web ; plus de sélection
  /// sur une matière).
  Widget _buildRetakeSheetStep() {
    final bool isEN = _scope?.isEN ?? false;
    final List<ExamEvaluation> selectable = _evalsForSelection;
    // Sessions groupées par (type × dates) — CANCELLED exclus.
    final Map<String, List<ExamEvaluation>> sessions =
        <String, List<ExamEvaluation>>{};
    for (final ExamEvaluation e in selectable) {
      final String sd = e.startDate ?? e.evaluationDate;
      final String ed = e.endDate ?? e.startDate ?? e.evaluationDate;
      final String key = '${e.evaluationTypeId ?? '_no_type'}|$sd|$ed';
      sessions.putIfAbsent(key, () => <ExamEvaluation>[]).add(e);
    }
    final List<List<ExamEvaluation>> sessionList = sessions.values.toList()
      ..sort((List<ExamEvaluation> a, List<ExamEvaluation> b) {
        final DateTime da = DateTime.tryParse(
                a.first.startDate ?? a.first.evaluationDate) ??
            DateTime(2000);
        final DateTime db = DateTime.tryParse(
                b.first.startDate ?? b.first.evaluationDate) ??
            DateTime(2000);
        return da.compareTo(db);
      });

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          MiniActionButton(
            label: 'Retour aux classes',
            icon: Icons.arrow_back,
            onPressed: () => setState(() {
              _navStep = 'classes';
              _selectedGroup = null;
              _sheets = const <String, RetakeSheetData>{};
              _sheetError = null;
              _disposeCtrls();
            }),
          ),
          const SizedBox(height: 10),
          Text(
            _openClassName,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w900,
              color: HelmPalette.navy900,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            isEN
                ? 'Only pupils marked ABSENT/SICK in the normal session appear.'
                : 'Seuls les élèves marqués ABSENT/MALADE en session normale apparaissent.',
            style: const TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 12),
          SectionHeader(
              title: isEN ? 'Sessions to retake' : 'Sessions à rattraper'),
          if (sessionList.isEmpty)
            const EmptyState(
              message:
                  'Aucune évaluation pour cette classe et cette période — le rattrapage se fait sur les évaluations existantes.',
              icon: Icons.restart_alt_outlined,
            )
          else
            ...sessionList.map((List<ExamEvaluation> evs) {
              final ExamEvaluation first = evs.first;
              final int retakes = _openSessionRetakes(evs);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  // ⭐ 2026-12-13 (EXAMS-C) — badge « rattrapages en attente »
                  //    de la session (miroir web : MAX des comptes des
                  //    évaluations de la session).
                  if (retakes > 0)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: _RetakeBadge(
                        count: retakes,
                        isEN: isEN,
                      ),
                    ),
                  GradingSessionCard(
                    typeName: evalTypeFullName(
                        first.evaluationTypeCode, first.evaluationTypeName),
                    subjectEvaluations: evs,
                    isEN: isEN,
                    isMaternelle: _scope?.isMaternelle ?? false,
                    statusOf: (String s) => s,
                    // ⭐ 2026-12-17 (PARITÉ WEB) — la CARTE ENTIÈRE ouvre la
                    //    fiche de rattrapage de la SESSION (toutes les
                    //    matières), exactement comme le web (clic session →
                    //    RetakeSheet(group)). Les puces matières ouvrent la
                    //    MÊME fiche groupe — plus de sélection par matière.
                    onOpen: () => _openGroup(evs),
                    onOpenSubject: (ExamEvaluation ev) => _openGroup(evs),
                  ),
                ],
              );
            }),
        ],
      ),
    );
  }

  /// Ouvre la fiche de rattrapage d'une session (TOUTES les matières) —
  /// miroir web setSelectedGroup. Appelé au clic CARTE et clic matière.
  void _openGroup(List<ExamEvaluation> evs) {
    setState(() {
      _selectedGroup = evs;
      _sheetError = null;
      _disposeCtrls();
    });
    _loadSheet();
  }

  /// ÉTAPE 3a — Fiche de rattrapage de la SESSION ENTIÈRE (élèves
  /// ABSENT/MALADE, toutes les matières — miroir RetakeSheet web).
  Widget _buildRetakeGradingStep() {
    final ExamEvaluation first = _groupEvals.first;
    final bool isEN = _scope?.isEN ?? false;
    final String sessionTitle = evalTypeFullName(
        first.evaluationTypeCode, first.evaluationTypeName);
    final int eligibleCount = _sheets.values
        .fold<Set<String>>(<String>{},
            (Set<String> acc, RetakeSheetData d) =>
                acc..addAll(d.rows.map((RetakeRow r) => r.studentId)))
        .length;
    return Column(
      children: <Widget>[
        // ── Fil d'Ariane : retour aux sessions (MÊME classe) ──
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Row(
            children: <Widget>[
              MiniActionButton(
                label: 'Retour aux sessions',
                icon: Icons.arrow_back,
                onPressed: () => setState(() {
                  _selectedGroup = null;
                  _sheets = const <String, RetakeSheetData>{};
                  _sheetError = null;
                  _disposeCtrls();
                }),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      sessionTitle,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                    Text(
                      isEN
                          ? '$_openClassName · $eligibleCount eligible pupil${eligibleCount > 1 ? 's' : ''}'
                          : '$_openClassName · $eligibleCount élève${eligibleCount > 1 ? 's' : ''} éligible${eligibleCount > 1 ? 's' : ''}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 9.5,
                        color: HelmPalette.graphite500,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),

        // ── Statut + actions (valider / mode admin) ──
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: <Widget>[
              evalStatusBadge(first.status),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _validated
                      ? const Color(0xFFFEF2F2)
                      : _groupHasRetakes
                          ? const Color(0xFFF5F3FF)
                          : const Color(0xFFF9FAFB),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                      color: _validated
                          ? const Color(0xFFFECACA)
                          : _groupHasRetakes
                              ? const Color(0xFFDDD6FE)
                              : const Color(0xFFE5E7EB)),
                ),
                child: Text(
                  _validated
                      ? 'Validé · verrouillé'
                      : _groupHasRetakes
                          ? 'Rattrapage en cours'
                          : 'Non commencé',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    color: _validated
                        ? const Color(0xFFB91C1C)
                        : _groupHasRetakes
                            ? const Color(0xFF6D28D9)
                            : HelmPalette.graphite500,
                  ),
                ),
              ),
              const Spacer(),
              if (_validated)
                MiniActionButton(
                  label: _adminEdit ? 'Quitter admin' : 'Modifier (admin)',
                  icon: Icons.admin_panel_settings_outlined,
                  color: const Color(0xFF7C3AED),
                  filled: _adminEdit,
                  onPressed: () => setState(() => _adminEdit = !_adminEdit),
                ),
              // ⭐ FIX 2026-12-12 — parité web : « Valider le rattrapage » est
              //    TOUJOURS visible tant que la fiche n'est pas validée
              //    (désactivé + infobulle tant qu'aucun rattrapage saisi).
              if (!_validated)
                Tooltip(
                  message: _groupHasRetakes
                      ? 'Reporter les notes de rattrapage dans le registre '
                          'et verrouiller la fiche'
                      : 'Rien à valider — saisissez d\u2019abord au moins une '
                          'note de rattrapage.',
                  child: MiniActionButton(
                    label: _validating ? 'Validation…' : 'Valider le rattrapage',
                    icon: Icons.verified_outlined,
                    color: const Color(0xFF7C3AED),
                    filled: true,
                    onPressed: _validating || !_groupHasRetakes
                        ? null
                        : _validate,
                  ),
                ),
            ],
          ),
        ),

        // ── Bandeau verrouillage après validation (administration seule) ──
        if (_validated)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.lock_outline,
                      size: 14, color: Color(0xFFB91C1C)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Rattrapage validé — note reportée dans le registre des '
                      'notes et les bulletins AUTOMATIQUEMENT. Fiche '
                      'verrouillée : seule l\u2019administration peut modifier '
                      '(bouton « Modifier (admin) »).',
                      style: const TextStyle(
                        fontSize: 10.5,
                        color: Color(0xFFB91C1C),
                        height: 1.4,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          )
        else if (_groupHasRetakes)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFF5F3FF),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFDDD6FE)),
              ),
              child: const Row(
                children: <Widget>[
                  Icon(Icons.verified_outlined,
                      size: 14, color: Color(0xFF6D28D9)),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Aucune demande de déverrouillage n\u2019est nécessaire : '
                      'à la validation, la note se reporte automatiquement dans '
                      'le registre et les bulletins, puis la fiche se verrouille.',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: Color(0xFF6D28D9),
                        height: 1.4,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 8),

        // ── Fiche de rattrapage (seuls les élèves ABSENT/SICK) ──
        Expanded(child: _buildSheet()),

        // ── Barre d'enregistrement ──
        if (_edits.isNotEmpty && _canEdit)
          Container(
            padding: EdgeInsets.fromLTRB(
                16, 10, 16, 10 + MediaQuery.of(context).padding.bottom * 0.3),
            decoration: BoxDecoration(
              color: Colors.white,
              border: const Border(
                  top: BorderSide(width: 0.6, color: HelmPalette.borderLight)),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.05),
                  blurRadius: 8,
                  offset: const Offset(0, -2),
                ),
              ],
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '${_edits.length} rattrapage(s) non enregistré(s)',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.graphite700,
                    ),
                  ),
                ),
                GradientButton(
                  label: _validated ? 'Corriger (admin)' : 'Enregistrer',
                  icon: Icons.save,
                  loading: _saving,
                  height: 42,
                  onPressed: _saving ? null : _save,
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildSheet() {
    if (_groupEvals.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: const <Widget>[
          EmptyState(
            message: 'Sélectionnez une session pour saisir les rattrapages.',
            icon: Icons.restart_alt_outlined,
          ),
        ],
      );
    }
    if (_sheetLoading) {
      // ⭐ FIX « zone grise à l'infini » : chargement explicite (cf. grades).
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 40, 16, 24),
        children: <Widget>[
          const Center(child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(height: 14),
          const Center(
            child: Text(
              'Chargement des rattrapages…',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite700),
            ),
          ),
          const SizedBox(height: 20),
          for (int i = 0; i < 4; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 56, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    if (_sheetError != null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[ErrorPanel(message: _sheetError!, onRetry: _loadSheet)],
      );
    }
    // ⭐ Élèves FUSIONNÉS sur TOUTES les matières du groupe (miroir web
    //    students useMemo : union des rows par studentId, tri alphabétique).
    final Map<String, RetakeRow> firstRowByStudent = <String, RetakeRow>{};
    for (final ExamEvaluation ev in _groupEvals) {
      final RetakeSheetData? d = _sheets[ev.id];
      if (d == null) continue;
      for (final RetakeRow r in d.rows) {
        firstRowByStudent.putIfAbsent(r.studentId, () => r);
      }
    }
    final List<RetakeRow> students = firstRowByStudent.values.toList()
      ..sort((RetakeRow a, RetakeRow b) =>
          a.studentName.toLowerCase().compareTo(b.studentName.toLowerCase()));
    if (students.isEmpty) {
      final ExamEvaluation first = _groupEvals.first;
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          EmptyState(
            message: 'Aucun élève marqué ABSENT ou MALADE en session normale '
                'pour « ${first.displayTitle} » (toutes matières) — rien à rattraper.',
            icon: Icons.emoji_people_outlined,
          ),
        ],
      );
    }

    return RefreshIndicator(
      onRefresh: _loadSheet,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        itemCount: students.length,
        itemBuilder: (BuildContext ctx, int index) {
          final RetakeRow student = students[index];
          // Cellules éligibles de l'élève (une par matière où il est ABSENT/
          // SICK — les autres matières n'apparaissent pas, miroir web
          // eligibleCols).
          final List<_RetakeSubjectCell> cells = <_RetakeSubjectCell>[];
          for (final ExamEvaluation ev in _groupEvals) {
            final RetakeRow? row = _rowOf(student.studentId, ev.id);
            if (row == null) continue;
            final String key = '${student.studentId}|${ev.id}';
            final RetakeEdit baseEdit = _editFor(student.studentId, ev.id);
            cells.add(_RetakeSubjectCell(
              evalId: ev.id,
              subjectName: (ev.subjectName?.trim().isNotEmpty ?? false)
                  ? ev.subjectName!
                  : evalTypeFullName(ev.evaluationTypeCode, ev.evaluationTypeName),
              row: row,
              edit: baseEdit,
              status: _statusOf(student.studentId, ev.id),
              // ⭐ Santé & Sport : EPS d'un élève INAPTE — cellule verrouillée
              //    (badge « INAPTE » rouge à la place de la saisie).
              lockedInapte: _inapteEpsCell(student.studentId, ev.id),
              maxScore: _sheets[ev.id]?.maxScore ?? ev.maxScore,
              // putIfAbsent : contrôleurs PERSISTÉS dans les maps (stables
              // entre les rebuilds, disposés au reset) — jamais recréés.
              scoreCtrl: _scoreCtrls.putIfAbsent(key,
                  () => TextEditingController(text: _fmtCtl(baseEdit.score))),
              cmCtrl: _cmCtrls.putIfAbsent(key,
                  () => TextEditingController(text: _fmtCtl(baseEdit.cm))),
              cpCtrl: _cpCtrls.putIfAbsent(key,
                  () => TextEditingController(text: _fmtCtl(baseEdit.cp))),
              onScore: (String v) =>
                  _editScore(student.studentId, ev.id, v, _sheets[ev.id]?.maxScore ?? ev.maxScore),
              onCm: (String v) => _editCm(student.studentId, ev.id, v),
              onCp: (String v) => _editCp(student.studentId, ev.id, v),
              onQualitative: (String code) =>
                  _setQualitative(student.studentId, ev.id, code),
            ));
          }
          final bool changed = _edits.keys
              .any((String key) => key.startsWith('${student.studentId}|'));
          return _RetakeStudentCard(
            studentName: student.studentName,
            matricule: student.matricule,
            identityLine: student.matricule != null && student.matricule!.isNotEmpty
                ? '${student.matricule} · ${student.absenceType == 'SICK' ? 'Malade (session)' : 'Absent (session)'}'
                : (student.absenceType == 'SICK' ? 'Malade (session)' : 'Absent (session)'),
            subjects: cells,
            studentStatus: _studentStatus(student.studentId),
            // ⭐ Santé & Sport : au moins une matière EPS verrouillée pour
            //    cet élève → repère « INAPTE » rouge en tête de carte.
            hasInapteEps: cells.any((_RetakeSubjectCell c) => c.lockedInapte),
            isMaternelle: _isMaternelle,
            useCmCp: _useCmCp,
            readOnly: !_canEdit,
            changed: changed,
            onPresent: () => _setRetakeAll(student.studentId, null),
            onAbsent: () => _setRetakeAll(student.studentId, 'ABSENT'),
            onSick: () => _setRetakeAll(student.studentId, 'SICK'),
            onOpenPresence: () =>
                _openPresenceBySubject(student.studentId, student.studentName),
            onEditRecord: () => _editStudentRecord(student),
          );
        },
      ),
    );
  }
}

/// Édition locale d'une note de rattrapage — sémantique EXPLICITE : chaque
/// champ est ce que le constructeur reçoit (pas de copyWith qui masquerait
/// les remises à null, source de bugs d'état).
class RetakeEdit {
  final num? score;
  final num? cm;
  final num? cp;
  final String? qualitative;
  final String? absent; // null = passé · 'ABSENT' · 'SICK'

  const RetakeEdit({
    this.score,
    this.cm,
    this.cp,
    this.qualitative,
    this.absent,
  });
}

// ─────────────────────────────────────────────────────────────────────────────
// CARTE ÉLÈVE de la fiche GROUPE — ⭐ miroir RetakeSheet web (une ligne par
// élève, TOUTES ses matières éligibles à l'intérieur) :
//   · même bloc identité que la saisie : nom + crayon « Corriger la fiche
//     élève » + matricule (motif d'éligibilité « Malade/Absent (session) »),
//   · même groupe de présence UNIFORME [P][A][M][D] — s'applique à TOUTES
//     les matières (miroir setRetakeAll web),
//   · sous-ligne PAR matière éligible : nom de la matière + saisie adaptée
//     au niveau (maternelle TS/S/PS · primaire piste FR CM/CP/TOTAL ·
//     sinon note /barème) — exactement les cellules du tableau web,
//   · chip « MALADE »/« ABSENT » par matière encore absente (miroir cellule
//     verrouillée web) + bandeau pleine largeur quand TOUTES les matières
//     sont en absence (miroir ligne saisie des notes).
// ─────────────────────────────────────────────────────────────────────────────

/// Cellule (élève × matière) d'une fiche groupe — données + callbacks.
class _RetakeSubjectCell {
  const _RetakeSubjectCell({
    required this.evalId,
    required this.subjectName,
    required this.row,
    required this.edit,
    required this.status,
    required this.maxScore,
    required this.scoreCtrl,
    required this.cmCtrl,
    required this.cpCtrl,
    required this.onScore,
    required this.onCm,
    required this.onCp,
    required this.onQualitative,
    // ⭐ Santé & Sport : EPS d'un élève INAPTE — cellule verrouillée.
    this.lockedInapte = false,
  });

  final String evalId;
  final String subjectName;
  final RetakeRow row;
  final RetakeEdit edit;
  /// 'PRESENT' · 'ABSENT' · 'SICK' (encore absent/malade au rattrapage)
  final String status;
  final num maxScore;
  final TextEditingController scoreCtrl;
  final TextEditingController cmCtrl;
  final TextEditingController cpCtrl;
  final ValueChanged<String> onScore;
  final ValueChanged<String> onCm;
  final ValueChanged<String> onCp;
  final ValueChanged<String> onQualitative;

  /// ⭐ Santé & Sport : matière EPS d'un élève INAPTE — badge « INAPTE »
  ///    rouge à la place de la saisie, aucune édition possible.
  final bool lockedInapte;

  bool get isAbsent => status == 'ABSENT';
  bool get isSick => status == 'SICK';
  bool get isAway => isAbsent || isSick;
}

class _RetakeStudentCard extends StatelessWidget {
  const _RetakeStudentCard({
    required this.studentName,
    required this.matricule,
    required this.identityLine,
    required this.subjects,
    required this.studentStatus,
    required this.hasInapteEps,
    required this.isMaternelle,
    required this.useCmCp,
    required this.readOnly,
    required this.changed,
    required this.onPresent,
    required this.onAbsent,
    required this.onSick,
    required this.onOpenPresence,
    required this.onEditRecord,
  });

  final String studentName;
  final String? matricule;
  /// Matricule + motif d'éligibilité (« Malade (session) » / « Absent (session) »).
  final String identityLine;
  /// Une cellule par matière éligible (miroir eligibleCols web).
  final List<_RetakeSubjectCell> subjects;
  /// 'PRESENT' · 'ABSENT' · 'SICK' · 'MIXED' — agrégé sur toutes les matières.
  final String studentStatus;
  /// ⭐ Santé & Sport : au moins une matière EPS verrouillée (élève INAPTE)
  ///    → repère « INAPTE » rouge en tête de carte.
  final bool hasInapteEps;
  final bool isMaternelle;
  final bool useCmCp;
  final bool readOnly;
  final bool changed;
  final VoidCallback onPresent;
  final VoidCallback onAbsent;
  final VoidCallback onSick;
  final VoidCallback onOpenPresence;
  final VoidCallback onEditRecord;

  bool get _studentAway => studentStatus == 'ABSENT' || studentStatus == 'SICK';

  static const List<(String, String, Color)> _qualCodes = <(String, String, Color)>[
    ('TS', 'Très satisfaisant', Color(0xFF059669)),
    ('S', 'Satisfaisant', Color(0xFF2563EB)),
    ('PS', 'Peu satisfaisant', Color(0xFFF59E0B)),
  ];

  static String _fmt(num? v) =>
      v == null ? '' : (v % 1 == 0 ? v.toInt().toString() : '$v');

  /// Champ note / CM / CP — mêmes styles que la saisie des notes (rayon 9,
  /// densité, suffixe du barème).
  Widget _scoreField({
    required TextEditingController controller,
    required bool enabled,
    required num max,
    required String label,
    required ValueChanged<String> onChanged,
  }) {
    return SizedBox(
      width: 62,
      child: TextField(
        controller: controller,
        enabled: enabled,
        keyboardType:
            const TextInputType.numberWithOptions(decimal: true, signed: false),
        inputFormatters: <TextInputFormatter>[
          FilteringTextInputFormatter.allow(RegExp(r'^\d{0,3}[.,]?\d{0,2}')),
        ],
        onChanged: onChanged,
        textAlign: TextAlign.center,
        style: const TextStyle(
            fontSize: 13, fontWeight: FontWeight.w800, color: HelmPalette.navy900),
        decoration: InputDecoration(
          isDense: true,
          hintText: label,
          suffixText: '/$max',
          suffixStyle: const TextStyle(fontSize: 9, color: HelmPalette.graphite500),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
          filled: !enabled,
          fillColor: enabled ? null : const Color(0xFFF3F4F6),
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(9),
              borderSide: const BorderSide(color: HelmPalette.borderLight)),
        ),
      ),
    );
  }

  /// Sous-ligne d'UNE matière éligible — les cellules du tableau web.
  Widget _subjectRow(_RetakeSubjectCell c) {
    // Valeurs affichées initialisées UNE FOIS (contrôleurs vivants dans
    // l'état parent) — jamais réécrites pendant la saisie.
    if (!c.isAway) {
      if (!isMaternelle && !useCmCp && c.scoreCtrl.text.isEmpty) {
        c.scoreCtrl.text = _fmt(c.edit.score);
      }
      if (useCmCp) {
        if (c.cmCtrl.text.isEmpty) c.cmCtrl.text = _fmt(c.edit.cm);
        if (c.cpCtrl.text.isEmpty) c.cpCtrl.text = _fmt(c.edit.cp);
      }
    }
    final bool hasValue = c.edit.cm != null ||
        c.edit.cp != null ||
        c.row.cm != null ||
        c.row.cp != null;
    // ⭐ Santé & Sport : fond de ligne EPS-inapte (motif absent — rose).
    final bool epsLocked = c.lockedInapte;
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: c.isSick
            ? const Color(0xFFF5F3FF)
            : (c.isAbsent || epsLocked)
                ? const Color(0xFFFFF1F2)
                : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: c.isSick
              ? const Color(0xFFDDD6FE)
              : (c.isAbsent || epsLocked)
                  ? const Color(0xFFFECDD3)
                  : HelmPalette.borderLight,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            c.subjectName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w800,
              color: c.isAway ? HelmPalette.graphite500 : HelmPalette.graphite700,
              decoration: c.isAway ? TextDecoration.lineThrough : null,
            ),
          ),
          const SizedBox(height: 5),
          if (c.isAway)
            // ⭐ Cellule verrouillée — miroir web : « MALADE »/« ABSENT »
            //    écrit sur la cellule, saisie impossible.
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 6),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: c.isSick ? const Color(0xFF7C3AED) : const Color(0xFFB91C1C),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Text(
                c.isSick ? 'MALADE' : 'ABSENT',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 2,
                  color: Colors.white.withValues(alpha: 0.96),
                ),
              ),
            )
          else if (epsLocked)
            // ⭐ Santé & Sport : EPS d'un élève INAPTE — bandeau « INAPTE »
            //    rouge pleine largeur (fond 0xFFB91C1C, texte blanc), saisie
            //    et CM/CP masqués.
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 6),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: const Color(0xFFB91C1C),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Text(
                'INAPTE',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 2,
                  color: Colors.white.withValues(alpha: 0.96),
                ),
              ),
            )
          else
            Row(
              children: <Widget>[
                if (isMaternelle)
                  for (final (String, String, Color) q in _qualCodes) ...<Widget>[
                    _QualButton(
                      code: q.$1,
                      tooltip: q.$2,
                      color: q.$3,
                      active: c.edit.qualitative == q.$1,
                      disabled: readOnly,
                      onTap: () => c.onQualitative(q.$1),
                    ),
                    const SizedBox(width: 4),
                  ]
                else if (useCmCp) ...<Widget>[
                  // ⭐ Primaire piste FR : CM /18 + CP /2 + TOTAL — CP
                  //    éditable si CM ≥ 10 (miroir web handleCmChange).
                  _scoreField(
                    controller: c.cmCtrl,
                    enabled: !readOnly,
                    max: 18,
                    label: 'CM',
                    onChanged: c.onCm,
                  ),
                  const SizedBox(width: 6),
                  _scoreField(
                    controller: c.cpCtrl,
                    enabled: !readOnly && ((c.edit.cm ?? c.row.cm ?? 0) >= 10),
                    max: 2,
                    label: 'CP',
                    onChanged: c.onCp,
                  ),
                  const SizedBox(width: 6),
                  Container(
                    width: 52,
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: hasValue
                          ? const Color(0xFF1D4ED8)
                          : const Color(0xFFF3F4F6),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: HelmPalette.borderLight),
                    ),
                    child: Text(
                      hasValue
                          ? 'Total ${(c.edit.cm ?? c.row.cm ?? 0) + (c.edit.cp ?? c.row.cp ?? 0)}'
                          : 'Total —',
                      style: TextStyle(
                        fontSize: 8.5,
                        fontWeight: FontWeight.w800,
                        color: hasValue ? Colors.white : HelmPalette.graphite500,
                      ),
                    ),
                  ),
                ]
                else
                  // ⭐ Secondaire / piste EN : note /barème.
                  SizedBox(
                    width: 76,
                    child: TextField(
                      controller: c.scoreCtrl,
                      enabled: !readOnly,
                      keyboardType: const TextInputType.numberWithOptions(
                          decimal: true, signed: false),
                      inputFormatters: <TextInputFormatter>[
                        FilteringTextInputFormatter.allow(RegExp(r'^\d{0,3}[.,]?\d{0,2}')),
                      ],
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: '--',
                        suffixText:
                            '/${c.maxScore % 1 == 0 ? c.maxScore.toInt() : c.maxScore}',
                        suffixStyle: const TextStyle(
                            fontSize: 9, color: HelmPalette.graphite500),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(9)),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 9),
                      ),
                      onChanged: c.onScore,
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: changed
            ? const Color(0xFFEFF6FF) // blue-50 — modifié
            : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: changed
              ? HelmPalette.blue500.withValues(alpha: 0.5)
              : HelmPalette.borderLight,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            studentName,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: _studentAway
                                  ? HelmPalette.graphite500
                                  : HelmPalette.graphite900,
                              decoration: _studentAway
                                  ? TextDecoration.lineThrough
                                  : null,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        // ⭐ Crayon « Corriger la fiche élève » (miroir saisie
                        //    des notes) : corrige une erreur de nom/prénom
                        //    repérée pendant la saisie du rattrapage.
                        Tooltip(
                          message: 'Corriger la fiche (nom, sexe, téléphone parent)',
                          child: InkWell(
                            onTap: onEditRecord,
                            borderRadius: BorderRadius.circular(HelmRadius.chip),
                            child: const Padding(
                              padding: EdgeInsets.all(3),
                              child: Icon(Icons.edit_outlined,
                                  size: 13, color: HelmPalette.graphite500),
                            ),
                          ),
                        ),
                        // ⭐ Santé & Sport : repère « INAPTE » rouge en tête
                        //    de carte quand une matière EPS est verrouillée.
                        if (hasInapteEps) ...<Widget>[
                          const SizedBox(width: 2),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 5, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFE4E6),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: const Text('INAPTE',
                                style: TextStyle(
                                    fontSize: 7.5,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 0.4,
                                    color: Color(0xFF9F1239))),
                          ),
                        ],
                      ],
                    ),
                    Text(
                      identityLine,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 9.5, color: HelmPalette.graphite500),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // ⭐ Groupe de présence UNIFORME [P][A][M][D] — s'applique à
              //    TOUTES les matières (miroir setRetakeAll web).
              ExamPresenceButtonGroup(
                status: studentStatus,
                locked: readOnly,
                tooltipPresent: 'Présent au rattrapage (toutes les matières)',
                tooltipAbsent: 'Absent au rattrapage (toutes les matières)',
                tooltipSick: 'Malade au rattrapage (toutes les matières)',
                tooltipPresence: 'Détailler la présence par matière',
                onPresent: onPresent,
                onAbsent: onAbsent,
                onSick: onSick,
                onOpenPresence: onOpenPresence,
              ),
            ],
          ),
          // ── Une sous-ligne par matière éligible (miroir colonnes web) ──
          for (final _RetakeSubjectCell c in subjects) _subjectRow(c),
          // ⭐ Bandeau quand TOUTES les matières sont en absence (miroir
          //    ligne « MALADE »/« ABSENT » de la saisie des notes).
          if (_studentAway) ...<Widget>[
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 7),
              decoration: BoxDecoration(
                color: studentStatus == 'SICK'
                    ? const Color(0xFF7C3AED)
                    : const Color(0xFFB91C1C),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                studentStatus == 'SICK' ? 'MALADE' : 'ABSENT',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 2.2,
                  color: Colors.white.withValues(alpha: 0.96),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bouton qualitatif TS / S / PS (maternelle) — même gabarit que les boutons
// lettre du groupe de présence (34×32, rayon 8, actif = couleur pleine).
// ─────────────────────────────────────────────────────────────────────────────
class _QualButton extends StatelessWidget {
  final String code;
  final String tooltip;
  final Color color;
  final bool active;
  final bool disabled;
  final VoidCallback onTap;

  const _QualButton({
    required this.code,
    required this.tooltip,
    required this.color,
    required this.active,
    required this.disabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: disabled ? null : onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 34,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? color : const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: active ? color : const Color(0xFFE2E8F0)),
          ),
          child: Text(
            code,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: active ? Colors.white : HelmPalette.graphite500,
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ⭐ 2026-12-13 (EXAMS-C) — Pastille « rattrapages en attente » (miroir EXACT
// de RetakeEligibleBadge web : fond violet-100, texte violet-700, icône de
// reprise, masquée si le compte est nul).
// ─────────────────────────────────────────────────────────────────────────────
class _RetakeBadge extends StatelessWidget {
  const _RetakeBadge({required this.count, required this.isEN});

  final int count;
  final bool isEN;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFFF5F3FF),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: const Color(0xFFDDD6FE)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(Icons.restart_alt, size: 11, color: Color(0xFF6D28D9)),
          const SizedBox(width: 4),
          Text(
            isEN
                ? '$count make-up${count > 1 ? 's' : ''}'
                : '$count rattrapage${count > 1 ? 's' : ''}',
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              color: Color(0xFF6D28D9),
            ),
          ),
        ],
      ),
    );
  }
}
