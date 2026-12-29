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
import '../../../shared/widgets/zoomable_table.dart';
import 'exams_repository.dart';
import 'exams_scope.dart';
import 'exams_shared.dart';
import 'eps_subject.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Saisie des notes ».
// ⭐ 2026-12-13 (EXAMS-B) — PARITÉ TOTALE avec la GradingSheet web
//    (apps/web-app/src/components/exams/GradingSheet.tsx) : une SESSION
//    (classe × type × période × dates) ouvre UNE SEULE table GLOBALE —
//    lignes = élèves de la classe, colonnes = matières de la session :
//      · EN (piste anglophone) — broadsheet « Examination Results » :
//        No / NAMES OF SCHOLARS / ATTENDANCE / une colonne par matière
//        (/barème du type : First & Second CA /20, Examination /60) /
//        AVERAGE / POSITION / TOTAL + lignes MARKS OBTAINABLE (barème) et
//        MARKS OBTAINED (meilleure note de la classe) AVANT les élèves ;
//        page 2 « HEAD TEACHER'S REPORT » : commentaires par matière
//        (+ EXTRA SUBJECT) via /evaluations/broadsheet-remarks.
//      · SECONDAIRE (FR) — N° / Nom et prénom / PRÉSENCE / NOTES OBTENUES
//        (une colonne par matière /20) / Seuil atteint / Rang / Appréciation.
//      · MATERNELLE (FR) — N° / Nom / Sexe / Présence / une colonne par
//        domaine en code QUALITATIF TS / S / PS / Rang / Seuil fixé /
//        Seuil atteint (Oui/Non) / Appréciation globale / Observation.
//      · PRIMAIRE (FR) — N° / Nom / Sexe / Présence / par matière
//        CM /18 + CP /2 + Total (CP éditable UNIQUEMENT si CM ≥ 10) /
//        Total gén. / Moyenne / Rang / Seuil fixé / Seuil atteint / Observation.
//    Navigation par ÉTAPES (miroir web grades/page.tsx) :
//      ÉTAPE 1 — grille des TRIMESTRES ;
//      ÉTAPE 2 — CLASSES du trimestre (toutes, recherche, effectifs —
//                filterClassesForLevel) ;
//      ÉTAPE 3 — FICHE de la classe : sessions groupées → choix de
//                l'ÉVALUATION (session) → la table globale ci-dessus.
//    Enregistrement EN MASSE par évaluation : POST /institutional-exams/
//    grades/evaluation/:id/bulk (corps = tableau brut, payload adapté au
//    niveau : score/cm/cp/qualitativeCode/isAbsent/absenceType/comment).
//    « Soumettre » — POST bulk puis PATCH /institutional-exams/evaluations/
//    :id/submit pour CHAQUE évaluation de la session (→ direction).
//    Évaluations VERROUILLÉES (SUBMITTED/VALIDATED/LOCKED) : bandeau amber +
//    « Demander un déverrouillage » (POST …/evaluations/:id/unlock-request) —
//    saisie désactivée tant que la direction n'a pas approuvé.
// ⭐ ISOLATION STRICTE : requêtes scopées schoolLevelId + language + classes
//    filtrées côté client (miroir filterClassesForLevel web).
// ═══════════════════════════════════════════════════════════════════════════

class ExamsGradesTab extends ConsumerStatefulWidget {
  const ExamsGradesTab({super.key});

  @override
  ConsumerState<ExamsGradesTab> createState() => _ExamsGradesTabState();
}

class _ExamsGradesTabState extends ConsumerState<ExamsGradesTab> {
  ExamsRepository? _repo;

  bool _loading = true;
  String? _error;

  List<Map<String, dynamic>> _classes = const <Map<String, dynamic>>[];
  List<ExamPeriod> _periods = const <ExamPeriod>[];
  List<ExamEvaluation> _evaluations = const <ExamEvaluation>[];

  // ⭐ NAVIGATION PAR ÉTAPES (miroir web grades/page.tsx) :
  //   Étape 1 = _selectedPeriodId null ; Étape 2 = trimestre sélectionné ;
  //   Étape 3 = classe ouverte (_openClassId) → sessions groupées ;
  //   Étape 3a = SESSION choisie (_groupEvals) → table GLOBALE de saisie.
  String? _selectedPeriodId;
  String? _openClassId;
  List<ExamEvaluation> _groupEvals = const <ExamEvaluation>[];
  String _searchQuery = '';
  String _studentQuery = '';

  // ── Piste / niveau (miroir scope web) ──
  ExamScope? get _scope => examScopeOf(ref);
  bool get _isEN => _scope?.isEN ?? false;
  bool get _isMaternelle => _scope?.isMaternelle ?? false;
  bool get _isPrimaire => _scope?.isPrimaire ?? false;
  bool get _isSecondaire => _scope?.isSecondaire ?? false;

  // ── Données de la fiche ──
  List<_GradeStudent> _rows = const <_GradeStudent>[];
  bool _gradesLoading = false;
  String? _gradesError;
  bool _saving = false;
  bool _submitting = false;
  bool _requestingUnlock = false;

  // ⭐ V10f — Broadshiit EN : page 1 « Examination Results » / page 2
  //    « Head Teacher's Report » (commentaires par matière).
  String _broadsheetPage = 'exam'; // 'exam' | 'report'
  Map<String, String> _subjectRemarks = <String, String>{};
  String _extraRemarkName = '';
  String _extraRemarkComment = '';
  bool _remarksLoaded = false;
  bool _remarksLoading = false;
  bool _remarksSaving = false;

  // Contrôleurs de saisie (créés au chargement, disposés au reset — évite la
  // recréation à chaque rebuild qui ferait perdre la saisie en cours).
  final Map<String, TextEditingController> _ctrls = <String, TextEditingController>{};

  // Défilement horizontal synchronisé : en-tête collant (sticky-feel) + corps.
  final ScrollController _headCtrl = ScrollController();
  final ScrollController _bodyCtrl = ScrollController();
  final ScrollController _vCtrl = ScrollController();
  bool _syncingScroll = false;

  @override
  void initState() {
    super.initState();
    ref.listenManual<ExamScopeState>(examScopeProvider, (ExamScopeState? prev, ExamScopeState next) {
      if (prev?.scope?.levelId != next.scope?.levelId) {
        _selectedPeriodId = null;
        _openClassId = null;
        _closeGroup();
        _load();
      }
    });
    _headCtrl.addListener(() => _syncScroll(_headCtrl, _bodyCtrl));
    _bodyCtrl.addListener(() => _syncScroll(_bodyCtrl, _headCtrl));
    _load();
  }

  @override
  void dispose() {
    _disposeCtrls();
    _headCtrl.dispose();
    _bodyCtrl.dispose();
    _vCtrl.dispose();
    super.dispose();
  }

  /// Synchronise le défilement horizontal de l'en-tête collant et du corps
  /// (une seule position pilote l'autre — garde anti-récursion).
  void _syncScroll(ScrollController from, ScrollController to) {
    if (_syncingScroll || !from.hasClients || !to.hasClients) return;
    if (from.offset == to.offset) return;
    _syncingScroll = true;
    to.jumpTo(from.offset.clamp(0.0, to.position.maxScrollExtent).toDouble());
    _syncingScroll = false;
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
      // ⭐ 2026-12-16 (PARITÉ WEB) — bypass du cache GET 5 min pendant le
      //    chargement explicite (miroir web : TTL 45 s + invalidation après
      //    chaque mutation). Sans lui, une liste vide catchée masquait les
      //    évaluations programmées entre-temps (web ou autre poste).
      //    ⭐ VALIDATED/LOCKED inclus : l'enseignant doit voir ses évaluations
      //    verrouillées pour pouvoir y demander un déverrouillage. SCOPÉ
      //    niveau + piste — plus aucun mélange de données.
      List<Map<String, dynamic>>? freshClasses;
      List<ExamPeriod> freshPeriods = const <ExamPeriod>[];
      List<ExamEvaluation>? freshEvalsStrict;
      bool evalsFailed = false;
      try {
        freshClasses =
            await _repo!.classesStrict(year, schoolLevelId: scope.levelId);
        freshPeriods = await _repo!.periods(year);
        // ⭐ VALIDATED/LOCKED inclus : l'enseignant doit voir ses évaluations
        //    verrouillées pour pouvoir y demander un déverrouillage. SCOPÉ
        //    niveau + piste — plus aucun mélange de données. STRICT :
        //    null = échec réseau/serveur (jamais confondu avec « rien »).
        freshEvalsStrict = await _repo!.evaluationsStrict(year,
            status: 'OPEN_FOR_GRADING,SUBMITTED,PLANNED,DRAFT,VALIDATED,LOCKED',
            schoolLevelId: scope.levelId, language: scope.language);
      } finally {
        ApiClient.bypassCache = false;
      }
      final List<ExamEvaluation> freshEvals =
          freshEvalsStrict ?? const <ExamEvaluation>[];
      if (freshEvalsStrict == null) evalsFailed = true;
      // Rafraîchit la session ouverte (statuts à jour après soumission).
      if (_groupEvals.isNotEmpty) {
        final List<ExamEvaluation> refreshed = <ExamEvaluation>[];
        for (final ExamEvaluation old in _groupEvals) {
          for (final ExamEvaluation e in freshEvals) {
            if (e.id == old.id) {
              refreshed.add(e);
              break;
            }
          }
        }
        if (refreshed.isNotEmpty) _groupEvals = refreshed;
      }
      // ⭐ Isolation stricte niveau + piste (miroir filterClassesForLevel web)
      //    puis tri pédagogique. Échec du chargement des classes → erreur
      //    honnête (jamais un faux « aucune classe »).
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
      if (!mounted) return;
      setState(() {
        _classes = levelClasses;
        _periods = sortedPeriods;
        _evaluations = freshEvals;
        _loading = false;
        if (freshClasses == null) {
          // ⭐ Échec RÉEL du chargement des classes (403 périmètre / 400
          //    niveau / 500 / réseau) : message honnête au lieu du faux
          //    « aucune classe ne correspond à la recherche ».
          _error = 'Impossible de charger les classes — vérifiez la connexion puis réessayez.';
        } else if (evalsFailed) {
          _error = 'Impossible de charger les évaluations — vérifiez la connexion puis réessayez.';
        } else if (_classes.isEmpty && _evaluations.isEmpty) {
          _error = 'Aucune classe ni évaluation pour ce niveau — vérifiez le niveau actif puis réessayez.';
        }
      });
      if (_groupEvals.isNotEmpty) await _loadGrades();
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
          e.classId == _openClassId &&
          (_selectedPeriodId == null || e.periodId == _selectedPeriodId) &&
          // ⭐ 2026-12-16 (PARITÉ WEB STRICTE) — PLANNED + DRAFT inclus : le
          //    backend crée les évaluations en statut PLANNED
          //    (evaluations.service.ts:616,953) et le web les saisit
          //    IMMÉDIATEMENT (page.tsx:297 ne saute que CANCELLED ; isLocked
          //    web = SUBMITTED|VALIDATED|LOCKED — GradingSheet.tsx:375 ;
          //    bulkSave accepte PLANNED/DRAFT — grades.service.ts:110-115).
          //    L'ancienne whitelist les EXCLUAIT → le blocage exact
          //    « aucune évaluation à saisir pour cette classe et ce
          //    trimestre » alors que la programmation venait d'être faite.
          //    les évaluations verrouillées restent sélectionnables (lecture
          //    seule + demande de déverrouillage), comme le web.
          <String>[
            'PLANNED',
            'DRAFT',
            'OPEN_FOR_GRADING',
            'SUBMITTED',
            'VALIDATED',
            'LOCKED',
          ].contains(e.status))
      .toList();

  /// ⭐ Session verrouillée : notes soumises/validées — l'enseignant ne peut
  /// plus les modifier sans demande de déverrouillage (miroir isLocked web :
  /// statuses.some(SUBMITTED | VALIDATED | LOCKED)).
  bool get _lockedSession => _groupEvals.any((ExamEvaluation e) =>
      <String>['SUBMITTED', 'VALIDATED', 'LOCKED'].contains(e.status));

  bool get _canEdit => !_lockedSession;

  /// Barème global de la session (miroir web) : maxScore de l'évaluation si
  /// configuré, sinon le barème du type pour la piste EN, sinon /20.
  num get _maxScore {
    for (final ExamEvaluation e in _groupEvals) {
      if (e.maxScore > 0) return e.maxScore;
    }
    if (_isEN) return _maxScoreForType(_groupEvals.firstOrNull?.evaluationTypeCode);
    return 20;
  }

  /// Matières de la session (dédoublonnées par subjectId, ordre pédagogique
  /// du niveau — miroir sortedSubjects web).
  List<ExamEvaluation> get _sessionSubjects {
    final Map<String, ExamEvaluation> bySubject = <String, ExamEvaluation>{};
    for (final ExamEvaluation e in _groupEvals) {
      final String sid = e.subjectId ?? '';
      if (sid.isEmpty || bySubject.containsKey(sid)) continue;
      bySubject[sid] = e;
    }
    final List<ExamEvaluation> out = bySubject.values.toList()
      ..sort((ExamEvaluation a, ExamEvaluation b) =>
          _subjectOrderIndex(a.subjectName, _isMaternelle, _isPrimaire)
              .compareTo(_subjectOrderIndex(b.subjectName, _isMaternelle, _isPrimaire)));
    return out;
  }

  String get _groupTitle {
    if (_groupEvals.isEmpty) return 'Évaluation';
    final ExamEvaluation first = _groupEvals.first;
    return evalTypeFullName(first.evaluationTypeCode, first.evaluationTypeName);
  }

  String? get _classNameOfOpen {
    for (final Map<String, dynamic> c in _classes) {
      if ('${c['id']}' == (_groupEvals.firstOrNull?.classId ?? '')) {
        return classNameForScope(c, isEN: _isEN);
      }
    }
    return null;
  }

  // ── Ouverture / fermeture de la fiche (session) ──
  void _openGroup(List<ExamEvaluation> evs) {
    setState(() {
      _groupEvals = evs;
      _broadsheetPage = 'exam';
      _studentQuery = '';
      _remarksLoaded = false;
      _subjectRemarks = <String, String>{};
      _extraRemarkName = '';
      _extraRemarkComment = '';
      _gradesError = null;
    });
    _loadGrades();
  }

  /// Retour à la fiche classe (l'étape 2 — trimestre conservé, miroir web
  /// « Retour à la liste »).
  void _exitToClassSheet() {
    _disposeCtrls();
    setState(() {
      _openClassId = null;
      _groupEvals = const <ExamEvaluation>[];
      _rows = const <_GradeStudent>[];
      _gradesError = null;
      _gradesLoading = false;
      _studentQuery = '';
      _broadsheetPage = 'exam';
      _remarksLoaded = false;
    });
  }

  void _closeGroup() {
    _disposeCtrls();
    _groupEvals = const <ExamEvaluation>[];
    _rows = const <_GradeStudent>[];
    _gradesError = null;
    _gradesLoading = false;
    _studentQuery = '';
    _broadsheetPage = 'exam';
    _remarksLoaded = false;
  }

  void _disposeCtrls() {
    _ctrls.forEach((_, TextEditingController c) => c.dispose());
    _ctrls.clear();
  }

  TextEditingController _ctrl(String key, [String initial = '']) {
    return _ctrls.putIfAbsent(key, () => TextEditingController(text: initial));
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Chargement des notes de la session (un appel batché — gradingSheetsRaw)
  // puis fusion par élève × matière (miroir loadSheet web : première valeur
  // non vide gagne en cas de doublon de session).
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> _loadGrades() async {
    if (_groupEvals.isEmpty || _repo == null) return;
    setState(() => _gradesLoading = true);
    final List<String> ids = _groupEvals.map((ExamEvaluation e) => e.id).toList();
    final Map<String, List<Map<String, dynamic>>>? raw =
        await _repo!.gradingSheetsRaw(ids);
    if (!mounted) return;
    if (raw == null) {
      setState(() {
        _gradesError = 'Impossible de charger les élèves — vérifiez la connexion puis réessayez.';
        _rows = const <_GradeStudent>[];
        _gradesLoading = false;
      });
      return;
    }
    final Map<String, _GradeStudent> byId = <String, _GradeStudent>{};
    for (final ExamEvaluation ev in _groupEvals) {
      final String sid = ev.subjectId ?? '';
      if (sid.isEmpty) continue;
      for (final Map<String, dynamic> g in raw[ev.id] ?? const <Map<String, dynamic>>[]) {
        final String studentId = '${g['studentId'] ?? ''}';
        if (studentId.isEmpty) continue;
        final _GradeStudent st = byId.putIfAbsent(
          studentId,
          () => _GradeStudent(
            id: studentId,
            name: '${g['studentName'] ?? g['fullName'] ?? 'Élève'}',
            matricule: g['matricule']?.toString(),
            gender: g['gender']?.toString(),
            // ⭐ Santé & Sport : aptitude sportive ('APTE'|'INAPTE'|null) —
            //    un élève INAPTE ne peut pas être noté en EPS.
            sportAptitude: g['sportAptitude']?.toString(),
          ),
        );
        final bool absent = g['isAbsent'] == true;
        final _GradeCell incoming = _GradeCell(
          score: _numOrNull(g['score']),
          cm: _numOrNull(g['cm']),
          cp: _numOrNull(g['cp']),
          qualitative: g['qualitativeCode']?.toString(),
          absent: absent,
          absenceType: '${g['absenceType'] ?? ''}'.isNotEmpty
              ? g['absenceType'].toString()
              : (absent ? 'ABSENT' : null),
          comment: '${g['comment'] ?? ''}',
        );
        final _GradeCell? existing = st.cells[sid];
        // ⭐ Doublons de session : une valeur vide n'écrase jamais une valeur
        // déjà saisie (première valeur non vide gagne — miroir web V10d).
        if (existing == null || (!existing.hasValue && incoming.hasValue)) {
          st.cells[sid] = incoming;
        }
      }
    }
    final List<_GradeStudent> students = byId.values.toList()
      ..sort((_GradeStudent a, _GradeStudent b) =>
          a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    _disposeCtrls();
    for (final _GradeStudent st in students) {
      for (final ExamEvaluation ev in _sessionSubjects) {
        final String sid = ev.subjectId ?? '';
        final _GradeCell? c = st.cells[sid];
        if (c == null || c.absent) continue;
        if (c.score != null) _ctrl('${st.id}|$sid|score', _fmtIn(c.score!));
        if (_isPrimaire) {
          if (c.cm != null) _ctrl('${st.id}|$sid|cm', _fmtIn(c.cm!));
          if (c.cp != null) _ctrl('${st.id}|$sid|cp', _fmtIn(c.cp!));
        }
      }
      if (_isMaternelle || _isPrimaire) {
        _ctrl('${st.id}|__obs__', st.cells[_obsSubjectId]?.comment ?? '');
      }
    }
    setState(() {
      _rows = students;
      _gradesError = null;
      _gradesLoading = false;
    });
  }

  /// Observation (FR maternelle/primaire) : commentaire stocké sur la cellule
  /// de la PREMIÈRE matière (miroir web sortedSubjects[0].comment).
  String get _obsSubjectId => _sessionSubjects.firstOrNull?.subjectId ?? '';

  // ─────────────────────────────────────────────────────────────────────────
  // Édition des cellules (miroir handleScoreChange / handleCmChange /
  // handleCpChange web — clamp au barème, CP conditionné au CM ≥ 10).
  // ─────────────────────────────────────────────────────────────────────────
  _GradeCell _cellOf(_GradeStudent st, String subjectId) =>
      st.cells.putIfAbsent(subjectId, () => _GradeCell());

  // ── ⭐ 2026-12-29 — Santé & Sport : EPS verrouillée pour les élèves INAPTE ──
  /// La matière de cette évaluation est l'EPS (isEpsSubject — code /
  /// abréviation / nom normalisé, eps_subject.dart).
  bool _isEpsEval(ExamEvaluation ev) => isEpsSubject(
      code: ev.subjectCode,
      name: ev.subjectName,
      abbreviation: ev.subjectAbbreviation);

  /// Cellule EPS d'un élève INAPTE : verrouillée — badge « INAPTE » rouge,
  /// aucune saisie, et EPS exclue de ses moyennes/totaux/rangs (même pattern
  /// que isAbsent).
  bool _inapteEps(_GradeStudent st, String subjectId) {
    if (!isSportInapte(st.sportAptitude)) return false;
    for (final ExamEvaluation ev in _sessionSubjects) {
      if ((ev.subjectId ?? '') == subjectId) return _isEpsEval(ev);
    }
    return false;
  }

  /// Cellule « INAPTE » rouge (miroir _absentChip — Text w900 crimson600).
  Widget _inapteChip() => Text(
        'INAPTE',
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 8.5,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.5,
          color: HelmPalette.crimson600,
        ),
      );

  /// Ligne 100 % EPS (toutes les matières de la session sont EPS) d'un élève
  /// inapte → repère « INAPTE » en tête de ligne (badge rouge).
  bool _allEpsInapte(_GradeStudent st) =>
      _subjectIds.isNotEmpty &&
      _subjectIds.every((String sid) => _inapteEps(st, sid));

  void _onScore(String studentId, String subjectId, String raw, num max) {
    final _GradeStudent? st = _studentById(studentId);
    if (st == null) return;
    if (_inapteEps(st, subjectId)) return; // ⭐ EPS inapte — saisie bloquée
    final String cleaned = raw.trim().replaceAll(',', '.');
    num? v = cleaned.isEmpty ? null : num.tryParse(cleaned);
    if (v != null) {
      final num checked = v;
      v = checked > max ? max : (checked < 0 ? 0 : checked);
    }
    setState(() {
      final _GradeCell c = _cellOf(st, subjectId);
      c.score = v;
      if (v != null) {
        c.absent = false;
        c.absenceType = null;
      }
    });
  }

  void _onCm(String studentId, String subjectId, String raw) {
    final _GradeStudent? st = _studentById(studentId);
    if (st == null) return;
    if (_inapteEps(st, subjectId)) return; // ⭐ EPS inapte — saisie bloquée
    final String cleaned = raw.trim().replaceAll(',', '.');
    num? cm = cleaned.isEmpty ? null : num.tryParse(cleaned);
    if (cm != null) cm = cm.clamp(0, 18);
    setState(() {
      final _GradeCell c = _cellOf(st, subjectId);
      // ⭐ CP disponible UNIQUEMENT si CM ≥ 10 — sinon remis à 0 (miroir web).
      final num cp = (cm != null && cm >= 10) ? (c.cp ?? 0) : 0;
      c.cm = cm;
      c.cp = cp;
      c.score = (cm ?? 0) + cp;
      c.absent = false;
      c.absenceType = null;
      final TextEditingController? cpCtrl = _ctrls['$studentId|$subjectId|cp'];
      if (cpCtrl != null) cpCtrl.text = _fmtIn(cp);
    });
  }

  void _onCp(String studentId, String subjectId, String raw) {
    final _GradeStudent? st = _studentById(studentId);
    if (st == null) return;
    if (_inapteEps(st, subjectId)) return; // ⭐ EPS inapte — saisie bloquée
    final _GradeCell c = _cellOf(st, subjectId);
    if (c.cm == null || c.cm! < 10) return; // CP verrouillé si CM < 10
    final String cleaned = raw.trim().replaceAll(',', '.');
    num? cp = cleaned.isEmpty ? null : num.tryParse(cleaned);
    if (cp != null) cp = cp.clamp(0, 2);
    setState(() {
      c.cp = cp;
      c.score = (c.cm ?? 0) + (cp ?? 0);
    });
  }

  void _onQual(String studentId, String subjectId, String code) {
    final _GradeStudent? st = _studentById(studentId);
    if (st == null) return;
    if (_inapteEps(st, subjectId)) return; // ⭐ EPS inapte — saisie bloquée
    setState(() {
      final _GradeCell c = _cellOf(st, subjectId);
      c.qualitative = c.qualitative == code ? null : code;
      if (c.qualitative != null) {
        c.absent = false;
        c.absenceType = null;
      }
    });
  }

  void _onObs(String studentId, String raw) {
    final _GradeStudent? st = _studentById(studentId);
    if (st == null || _obsSubjectId.isEmpty) return;
    // ⭐ Santé & Sport : observation portée par la première matière — si cette
    //    matière est EPS-inapte pour l'élève, l'observation est verrouillée.
    if (_inapteEps(st, _obsSubjectId)) return;
    setState(() {
      _cellOf(st, _obsSubjectId).comment = raw;
    });
  }

  _GradeStudent? _studentById(String id) {
    for (final _GradeStudent st in _rows) {
      if (st.id == id) return st;
    }
    return null;
  }

  // ── Présence (miroir colonne Attendance/Présence web : P / A / M partout,
  //    détail par matière via D) ──
  List<String> get _subjectIds => _sessionSubjects
      .map((ExamEvaluation e) => e.subjectId ?? '')
      .where((String s) => s.isNotEmpty)
      .toList();

  String _rowPresence(_GradeStudent st) {
    // ⭐ Santé & Sport : cellules EPS d'un élève INAPTE hors présence
    //    (verrouillées — ni présentes ni absentes).
    final List<String> ids =
        _subjectIds.where((String s) => !_inapteEps(st, s)).toList();
    if (ids.isEmpty) return 'PRESENT';
    final bool allAbsent = ids.every((String s) => st.cells[s]?.absent ?? false);
    final bool allSick = ids.every((String s) =>
        (st.cells[s]?.absent ?? false) && st.cells[s]?.absenceType == 'SICK');
    if (allSick) return 'SICK';
    if (allAbsent) return 'ABSENT';
    final bool allPresent = ids.every((String s) => !(st.cells[s]?.absent ?? false));
    if (allPresent) return 'PRESENT';
    return 'MIXED';
  }

  void _setAllPresence(_GradeStudent st, String target) {
    setState(() {
      for (final String sid in _subjectIds) {
        // ⭐ Santé & Sport : les cellules EPS d'un élève INAPTE ne sont JAMAIS
        //    écrasées par « tout présent/absent/malade » — laissées intactes.
        if (_inapteEps(st, sid)) continue;
        final _GradeCell c = _cellOf(st, sid);
        if (target == 'PRESENT') {
          c.absent = false;
          c.absenceType = null;
        } else {
          c.absent = true;
          c.absenceType = target;
          c.score = null;
          c.cm = null;
          c.cp = null;
          c.qualitative = null;
        }
        // Synchronise les champs texte (démontés quand absent/malade).
        final TextEditingController? sc = _ctrls['${st.id}|$sid|score'];
        if (sc != null) sc.text = c.absent ? '' : (c.score == null ? '' : _fmtIn(c.score!));
        if (_isPrimaire) {
          final TextEditingController? cmC = _ctrls['${st.id}|$sid|cm'];
          if (cmC != null) cmC.text = c.absent ? '' : (c.cm == null ? '' : _fmtIn(c.cm!));
          final TextEditingController? cpC = _ctrls['${st.id}|$sid|cp'];
          if (cpC != null) cpC.text = c.absent ? '' : (c.cp == null ? '' : _fmtIn(c.cp!));
        }
      }
    });
  }

  void _markPresent(_GradeStudent st) {
    if (_rowPresence(st) == 'PRESENT') return;
    _setAllPresence(st, 'PRESENT');
  }

  void _toggleStatus(_GradeStudent st, String target) {
    if (_rowPresence(st) == target) {
      _setAllPresence(st, 'PRESENT');
    } else {
      _setAllPresence(st, target);
    }
  }

  /// D « Détailler la présence par matière » (miroir PresenceModal web) :
  /// statut par matière de l'élève pour TOUTES les matières de la session.
  Future<void> _openPresenceBySubject(_GradeStudent st) async {
    final List<PresenceSubject> subjects = <PresenceSubject>[];
    for (final ExamEvaluation ev in _sessionSubjects) {
      final String sid = ev.subjectId ?? '';
      if (sid.isEmpty) continue;
      // ⭐ Santé & Sport : EPS d'un élève INAPTE — cellule verrouillée, hors
      //    détail de présence (le statut P/A/M ne s'applique pas).
      if (_inapteEps(st, sid)) continue;
      final _GradeCell? c = st.cells[sid];
      final String status = (c == null || !c.absent)
          ? 'PRESENT'
          : (c.absenceType == 'SICK' ? 'SICK' : 'ABSENT');
      subjects.add(PresenceSubject(
        id: sid,
        name: ev.subjectName ?? 'Matière',
        status: status,
      ));
    }
    await showPresenceBySubjectDialog(
      context,
      studentName: st.name,
      readOnly: !_canEdit,
      subjects: subjects,
      onSet: (String subjectId, String newStatus) {
        final _GradeStudent? target = _studentById(st.id);
        if (target == null) return;
        if (_inapteEps(target, subjectId)) return; // ⭐ EPS inapte — garde
        setState(() {
          final _GradeCell c = _cellOf(target, subjectId);
          if (newStatus == 'PRESENT') {
            c.absent = false;
            c.absenceType = null;
          } else {
            c.absent = true;
            c.absenceType = newStatus;
            c.score = null;
            c.cm = null;
            c.cp = null;
            c.qualitative = null;
          }
          final TextEditingController? sc = _ctrls['${st.id}|$subjectId|score'];
          if (sc != null) {
            sc.text = c.absent ? '' : (c.score == null ? '' : _fmtIn(c.score!));
          }
        });
      },
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // ENREGISTREMENT EN MASSE (miroir handleSave web) : pour CHAQUE évaluation
  // de la session, le lot complet des élèves avec les champs du niveau.
  // ⭐ Le corps est le tableau brut attendu par le contrôleur NestJS
  //    (@Body() grades: any[] — même règle que le web).
  // ─────────────────────────────────────────────────────────────────────────
  Future<bool> _save({bool submit = false}) async {
    if (_groupEvals.isEmpty || _repo == null || _saving) return false;
    // ⭐ Validation web : notes > barème refusées (hors maternelle).
    if (!_isMaternelle) {
      int violations = 0;
      for (final _GradeStudent st in _rows) {
        for (final String sid in _subjectIds) {
          final _GradeCell? c = st.cells[sid];
          if (c == null || c.absent) continue;
          // ⭐ Santé & Sport : cellules EPS d'un élève INAPTE non saisissables
          //    — jamais comptées comme hors barème (sinon blocage irrémédiable).
          if (_inapteEps(st, sid)) continue;
          final num? sc = c.score;
          if (sc != null && sc > _maxScore) violations++;
        }
      }
      if (violations > 0) {
        if (!submit) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('$violations note(s) dépassent le barème (/$_maxScore) '
                '— corrigez avant d\u2019enregistrer.'),
            backgroundColor: HelmPalette.crimson500,
            behavior: SnackBarBehavior.floating,
          ));
        }
        return false;
      }
    }
    setState(() => _saving = true);
    // ⭐ Piste EN : commentaires du Head Teacher enregistrés avec les notes
    // (seulement si la page 2 a été ouverte — jamais d'écrasement à vide).
    if (_isEN && _remarksLoaded) {
      await _saveRemarks(silent: true);
    }
    bool ok = true;
    for (final ExamEvaluation ev in _groupEvals) {
      final String sid = ev.subjectId ?? '';
      if (sid.isEmpty) continue;
      final List<Map<String, dynamic>> payload = <Map<String, dynamic>>[];
      for (final _GradeStudent st in _rows) {
        // ⭐ Santé & Sport : les cellules EPS d'un élève INAPTE ne partent
        //    JAMAIS dans le payload bulk (même filtre que les cellules vides).
        if (_inapteEps(st, sid)) continue;
        final _GradeCell? c = st.cells[sid];
        if (c == null) continue;
        payload.add(<String, dynamic>{
          'studentId': st.id,
          'subjectId': sid,
          'score': c.absent ? null : c.score,
          'cm': c.absent ? null : c.cm,
          'cp': c.absent ? null : c.cp,
          'qualitativeCode': c.absent ? null : c.qualitative,
          'isAbsent': c.absent,
          'absenceType': c.absent ? (c.absenceType ?? 'ABSENT') : null,
          'comment': c.comment,
          'status': submit ? 'SUBMITTED' : 'DRAFT',
        });
      }
      if (payload.isEmpty) continue;
      final bool okEval = await _repo!.saveGrades(ev.id, payload);
      if (!okEval) {
        ok = false;
        break;
      }
    }
    if (!mounted) return ok;
    setState(() => _saving = false);
    if (submit) return ok; // message + rechargement gérés par _submitGrades
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? '${_rows.length} élève(s) · ${_sessionSubjects.length} matière(s) — notes enregistrées.'
          : 'Enregistrement impossible — vérifiez la connexion puis réessayez.'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
    ));
    if (ok) await _loadGrades();
    return ok;
  }

  /// Soumission de la session à la direction (POST bulk puis PATCH
  /// …/evaluations/:id/submit pour CHAQUE évaluation — miroir
  /// handleSave(submit=true) web).
  Future<void> _submitGrades() async {
    if (_groupEvals.isEmpty || _repo == null || _submitting) return;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Soumettre l\u2019évaluation',
          style: TextStyle(
              fontSize: 15, fontWeight: FontWeight.w800, color: HelmPalette.navy900),
        ),
        content: Text(
          'Les notes de ${_rows.length} élève(s) × ${_sessionSubjects.length} '
          'matière(s) seront envoyées à la direction pour validation. '
          'Cette action est enregistrée dans l\u2019audit du module.',
          style: const TextStyle(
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
            child: const Text('Soumettre',
                style: TextStyle(
                    color: HelmPalette.navySite, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    // Sauvegarde d'abord (miroir web : handleSave(true) sauvegarde PUIS soumet).
    final bool saved = await _save(submit: true);
    if (!mounted || !saved) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Soumission impossible — enregistrement des notes en échec, '
              'vérifiez la connexion puis réessayez.'),
          backgroundColor: HelmPalette.crimson500,
          behavior: SnackBarBehavior.floating,
        ));
      }
      return;
    }
    setState(() => _submitting = true);
    int failed = 0;
    for (final ExamEvaluation ev in _groupEvals) {
      final bool ok = await _repo!.submitEvaluation(ev.id);
      if (!ok) failed++;
    }
    if (!mounted) return;
    setState(() => _submitting = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(failed == 0
          ? 'Évaluation « ${_groupTitle} » soumise à la direction pour validation.'
          : 'Soumission impossible pour $failed évaluation(s) — vérifiez la connexion puis réessayez.'),
      backgroundColor: failed == 0 ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
    ));
    if (failed == 0) await _load();
  }

  /// ⭐ Demande de déverrouillage (miroir du modal web UnlockRequestModal) :
  /// motif obligatoire (≥ 10 caractères, règle backend), puis POST
  /// …/evaluations/:id/unlock-request sur la première évaluation de la
  /// session. La demande apparaît ensuite dans l'onglet « Déverrouillage »
  /// du directeur ; après approbation, la saisie se rouvre automatiquement.
  Future<void> _requestUnlock() async {
    final ExamEvaluation? first =
        _groupEvals.isNotEmpty ? _groupEvals.first : null;
    if (first == null || _repo == null || _requestingUnlock) return;
    final String? reason = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) {
        final TextEditingController ctrl = TextEditingController();
        return StatefulBuilder(
          builder: (BuildContext ctx, void Function(VoidCallback) setDialog) {
            final bool valid = ctrl.text.trim().length >= 10;
            return AlertDialog(
              backgroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
              title: const Text(
                'Demande de déverrouillage',
                style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Les notes de « ${_groupTitle} » sont verrouillées. '
                    'Expliquez à la direction pourquoi vous devez les '
                    'corriger (minimum 10 caractères). La demande sera '
                    'visible dans l\'onglet Déverrouillage du directeur.',
                    style: const TextStyle(
                        fontSize: 12,
                        color: HelmPalette.graphite700,
                        height: 1.45),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: ctrl,
                    maxLines: 4,
                    autofocus: true,
                    onChanged: (_) => setDialog(() {}),
                    decoration: InputDecoration(
                      hintText: 'Ex : Erreur de saisie sur la note de '
                          'mathématiques de l\'élève X…',
                      hintStyle: const TextStyle(
                          fontSize: 11, color: HelmPalette.graphite500),
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10)),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${ctrl.text.trim().length}/10 caractères minimum',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: valid
                          ? HelmPalette.emeraldDeep
                          : HelmPalette.amber,
                    ),
                  ),
                ],
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Annuler',
                      style: TextStyle(color: HelmPalette.graphite700)),
                ),
                TextButton(
                  onPressed: valid
                      ? () => Navigator.of(ctx).pop(ctrl.text.trim())
                      : null,
                  child: Text('Envoyer la demande',
                      style: TextStyle(
                          color: valid
                              ? HelmPalette.navySite
                              : HelmPalette.borderInput,
                          fontWeight: FontWeight.w800)),
                ),
              ],
            );
          },
        );
      },
    );
    if (reason == null) return;
    setState(() => _requestingUnlock = true);
    final List<String> subjectIds = _subjectIds;
    final String? error = await _repo!.requestUnlock(
      first.id,
      reason,
      subjectIds: subjectIds,
      subjectNames: _sessionSubjects
          .map((ExamEvaluation e) => e.subjectName ?? '')
          .where((String s) => s.isNotEmpty)
          .join(', '),
    );
    if (!mounted) return;
    setState(() => _requestingUnlock = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(error ??
          'Demande envoyée à la direction — vous pourrez corriger dès '
          'approbation.'),
      backgroundColor:
          error != null ? HelmPalette.crimson500 : HelmPalette.emeraldDeep,
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 4),
    ));
  }

  /// ⭐ Modal paysage « Corriger la fiche élève » (miroir du
  /// StudentNameEditModal web) : erreur de nom/prénom repérée PENDANT la
  /// saisie — persistée en base et propagée partout.
  Future<void> _editStudentRecord(_GradeStudent st) async {
    final StudentRecordEditResult? result = await showStudentRecordEditDialog(
      context,
      ref: ref,
      studentId: st.id,
      studentName: st.name,
      matricule: st.matricule,
    );
    if (result == null) return;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(
          'Fiche de l\'élève mise à jour — effectif partout'
          '${result.savedPhones > 0 ? ' · ${result.savedPhones} téléphone(s) parent enregistré(s)' : ''}'
          '${result.createdGuardian ? ' · 1 parent ajouté' : ''}'
          '${result.newSportAptitude != null ? ' · Santé sport : ${result.newSportAptitude}' : ''}.'),
      backgroundColor: HelmPalette.emeraldDeep,
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 3),
    ));
    await _loadGrades();
  }

  // ─────────────────────────────────────────────────────────────────────────
  // ⭐ V10f — Broadshiit EN page 2 : Head Teacher's Report (commentaires par
  //    matière + EXTRA SUBJECT) — /evaluations/broadsheet-remarks.
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> _ensureRemarks() async {
    if (!_isEN || _remarksLoaded || _remarksLoading || _repo == null) return;
    final ExamEvaluation? first = _groupEvals.firstOrNull;
    final String classId = first?.classId ?? '';
    final String periodId = first?.periodId ?? '';
    final String typeId = first?.evaluationTypeId ?? '';
    if (classId.isEmpty || periodId.isEmpty || typeId.isEmpty) return;
    setState(() => _remarksLoading = true);
    final Map<String, dynamic>? remarks =
        await _repo!.broadsheetRemarks(classId, periodId, typeId);
    if (!mounted) return;
    setState(() {
      _remarksLoading = false;
      if (remarks != null) {
        _subjectRemarks = <String, String>{
          for (final MapEntry<String, dynamic> e in remarks.entries)
            if (e.key != '__extra__' && e.value is String) e.key: e.value as String,
        };
        final dynamic extra = remarks['__extra__'];
        if (extra is Map) {
          _extraRemarkName = '${extra['name'] ?? ''}';
          _extraRemarkComment = '${extra['comment'] ?? ''}';
        }
      }
      _remarksLoaded = true;
    });
  }

  Map<String, dynamic> _remarksPayload() {
    final Map<String, dynamic> payload = <String, dynamic>{
      for (final MapEntry<String, String> e in _subjectRemarks.entries) e.key: e.value,
    };
    if (_extraRemarkName.trim().isNotEmpty || _extraRemarkComment.trim().isNotEmpty) {
      payload['__extra__'] = <String, dynamic>{
        'name': _extraRemarkName,
        'comment': _extraRemarkComment,
      };
    }
    return payload;
  }

  Future<bool> _saveRemarks({bool silent = false}) async {
    final ExamEvaluation? first = _groupEvals.firstOrNull;
    final String classId = first?.classId ?? '';
    final String periodId = first?.periodId ?? '';
    final String typeId = first?.evaluationTypeId ?? '';
    if (classId.isEmpty || periodId.isEmpty || typeId.isEmpty || _repo == null) {
      return false;
    }
    setState(() => _remarksSaving = true);
    final bool ok =
        await _repo!.saveBroadsheetRemarks(classId, periodId, typeId, _remarksPayload());
    if (!mounted) return ok;
    setState(() => _remarksSaving = false);
    if (!silent) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ok
            ? 'Commentaires du Head Teacher enregistrés.'
            : 'Enregistrement des commentaires impossible — vérifiez la connexion puis réessayez.'),
        backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
      ));
    }
    return ok;
  }

  // ─────────────────────────────────────────────────────────────────────────
  // BUILD — navigation par étapes (miroir web).
  // ─────────────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: const <Widget>[
          ShimmerBox(width: double.infinity, height: 44, radius: 14),
          SizedBox(height: 12),
          ShimmerBox(width: double.infinity, height: 180, radius: 16),
        ],
      );
    }
    if (_error != null && _classes.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[ErrorPanel(message: _error!, onRetry: _load)],
      );
    }

    // ── NAVIGATION PAR ÉTAPES (miroir web) ──
    // Étape 3a : session choisie → table GLOBALE de saisie ;
    // Étape 3  : classe ouverte, pas de session choisie → sessions groupées ;
    // Étape 2  : trimestre sélectionné → classes du niveau ;
    // Étape 1  : grille des trimestres.
    if (_groupEvals.isNotEmpty) {
      return _buildGradingStep(); // Étape 3a — fiche de saisie globale
    }
    if (_openClassId != null) {
      return _buildClassSheetStep(); // Étape 3 — sessions de la classe
    }
    if (_selectedPeriodId != null) {
      return _buildClassStep(); // Étape 2 — classes du trimestre
    }
    return _buildPeriodStep(); // Étape 1 — trimestres
  }

  // ─────────────────────────────────────────────────────────────────────────
  // ÉTAPE 1 — Trimestres (miroir web : liste des périodes + compteurs).
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildPeriodStep() {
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
            L['periodsSubtitle']!,
            style: const TextStyle(fontSize: 11, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 10),
          for (int i = 0; i < _periods.length; i++)
            GradingPeriodCard(
              period: _periods[i],
              index: i + 1,
              isEN: _isEN,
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
              onOpen: () => setState(() => _selectedPeriodId = _periods[i].id),
            ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // ÉTAPE 2 — Classes du trimestre (TOUTES les classes du niveau, grisées si
  // aucune session — miroir web « celles sans évaluation sont grisées »).
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildClassStep() {
    final Map<String, String> L = examLabels(_scope?.language);
    final ExamPeriod period =
        _periods.firstWhere((ExamPeriod p) => p.id == _selectedPeriodId,
            orElse: () => _periods.first);
    final String periodName = translatePeriodName(period.name, _scope?.language);
    final String q = _searchQuery.trim().toLowerCase();
    final List<Map<String, dynamic>> visible = q.isEmpty
        ? _classes
        : _classes
            .where((Map<String, dynamic> c) =>
                classNameForScope(c, isEN: _isEN).toLowerCase().contains(q))
            .toList();

    return Column(
      children: <Widget>[
        // Fil d'Ariane (miroir web : Retour aux trimestres / trimestre).
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Row(
            children: <Widget>[
              MiniActionButton(
                label: L['backToPeriods'] ?? 'Retour aux trimestres',
                icon: Icons.arrow_back,
                onPressed: () => setState(() => _selectedPeriodId = null),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${L['grades']} — $periodName',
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
        // Recherche (miroir web input searchQuery).
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            onChanged: (String v) => setState(() => _searchQuery = v),
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: const Icon(Icons.search, size: 16),
              hintText: L['searchPlaceholderGrading'] ?? 'Rechercher une classe…',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: visible.isEmpty
                ? ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    children: const <Widget>[
                      EmptyState(
                        message: 'Aucune classe ne correspond à la recherche.',
                        icon: Icons.search_off,
                      ),
                    ],
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    children: <Widget>[
                      for (final Map<String, dynamic> cls in visible)
                        GradingClassCard(
                          className: classNameForScope(cls, isEN: _isEN),
                          studentCount: _studentCountOf(cls),
                          sessions: _evaluations
                              .where((ExamEvaluation e) =>
                                  e.classId == '${cls['id']}' &&
                                  e.periodId == _selectedPeriodId &&
                                  e.status != 'CANCELLED')
                              .length,
                          onOpen: () => setState(() => _openClassId = '${cls['id']}'),
                        ),
                    ],
                  ),
          ),
        ),
      ],
    );
  }

  int _studentCountOf(Map<String, dynamic> cls) {
    final dynamic sc = cls['studentCount'] ?? cls['_count'];
    if (sc is num) return sc.toInt();
    if (sc is Map) return ((sc['students'] ?? sc['studentCount'] ?? 0) as num).toInt();
    return 0;
  }

  // ─────────────────────────────────────────────────────────────────────────
  // ÉTAPE 3 — Fiche de la classe : sessions groupées (classe × type × période
  // × dates) avec leurs matières ; clic → TABLE GLOBALE de la session.
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildClassSheetStep() {
    final Map<String, String> L = examLabels(_scope?.language);
    final List<ExamEvaluation> selectable = _evalsForSelection;
    final Map<String, dynamic> cls =
        _classes.firstWhere((Map<String, dynamic> c) => '${c['id']}' == _openClassId,
            orElse: () => <String, dynamic>{'id': _openClassId, 'name': 'Classe'});
    final String className = classNameForScope(cls, isEN: _isEN);
    ExamPeriod? period;
    for (final ExamPeriod p in _periods) {
      if (p.id == _selectedPeriodId) {
        period = p;
        break;
      }
    }
    final String periodName =
        period != null ? translatePeriodName(period.name, _scope?.language) : '';

    // Sessions groupées par (type × dates) — miroir GroupedEvaluation web.
    final Map<String, List<ExamEvaluation>> sessions = <String, List<ExamEvaluation>>{};
    for (final ExamEvaluation e in selectable) {
      final String sd = e.startDate ?? e.evaluationDate;
      final String ed = e.endDate ?? e.startDate ?? e.evaluationDate;
      final String key = '${e.evaluationTypeId ?? '_no_type'}|$sd|$ed';
      sessions.putIfAbsent(key, () => <ExamEvaluation>[]).add(e);
    }
    final List<List<ExamEvaluation>> sessionList = sessions.values.toList()
      ..sort((List<ExamEvaluation> a, List<ExamEvaluation> b) {
        final DateTime da =
            DateTime.tryParse(a.first.startDate ?? a.first.evaluationDate) ?? DateTime(2000);
        final DateTime db =
            DateTime.tryParse(b.first.startDate ?? b.first.evaluationDate) ?? DateTime(2000);
        return da.compareTo(db);
      });

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // En-tête classe (miroir ClassDetailHeader web).
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: HelmPalette.borderLight),
              boxShadow: HelmPalette.cardShadow,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    MiniActionButton(
                      label: L['backToClasses'] ?? 'Toutes les classes',
                      icon: Icons.arrow_back,
                      onPressed: _exitToClassSheet,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '$className${periodName.isEmpty ? '' : ' · $periodName'}',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w900,
                          color: HelmPalette.navy900,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${_studentCountOf(cls)} ${L['studentsLabel']} · '
                  '${selectable.length} ${_isEN ? 'assessment(s)' : 'évaluation(s)'}',
                  style: const TextStyle(
                      fontSize: 10.5, color: Color(0xFF64748B)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SectionHeader(
            title: _isEN ? 'Sessions to grade' : 'Sessions à saisir',
          ),
          if (sessionList.isEmpty)
            EmptyState(
              message:
                  'Aucune évaluation à saisir pour cette classe et ce trimestre — programmez-en dans l\u2019onglet Évaluations.',
              icon: Icons.lock_outline,
            )
          else
            ...sessionList.map((List<ExamEvaluation> evs) {
              final ExamEvaluation first = evs.first;
              return GradingSessionCard(
                typeName: evalTypeFullName(first.evaluationTypeCode, first.evaluationTypeName),
                subjectEvaluations: evs,
                isEN: _isEN,
                isMaternelle: _isMaternelle,
                statusOf: (String s) => s,
                // ⭐ 2026-12-16 — FIX (retour direction) : « le clic ne devait
                //    pas être sur chaque matière, le clic devrait être sur la
                //    carte de l'évaluation en global, exactement comme au
                //    niveau web » — la carte ENTIÈRE ouvre la table de saisie
                //    de la session (toutes les matières en colonnes, miroir
                //    handleOpenGroup web), les puces matières ouvrent la même
                //    session.
                onOpen: () => _openGroup(evs),
                onOpenSubject: (ExamEvaluation ev) => _openGroup(evs),
              );
            }),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // ÉTAPE 3a — FICHE DE SAISIE GLOBALE (miroir GradingSheet web).
  // ─────────────────────────────────────────────────────────────────────────
  List<_GradeStudent> get _visibleRows {
    final String q = _studentQuery.trim().toLowerCase();
    if (q.isEmpty) return _rows;
    return _rows
        .where((_GradeStudent r) =>
            r.name.toLowerCase().contains(q) ||
            (r.matricule ?? '').toLowerCase().contains(q))
        .toList();
  }

  Widget _buildGradingStep() {
    final Map<String, String> L = examLabels(_scope?.language);
    final bool canSubmitNow = _groupEvals.isNotEmpty &&
        _groupEvals.any((ExamEvaluation e) =>
            e.status == 'OPEN_FOR_GRADING' || e.status == 'PLANNED');
    return Column(
      children: <Widget>[
        // ── Fil d'Ariane : retour à la fiche classe (MÊME trimestre) ──
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Row(
            children: <Widget>[
              MiniActionButton(
                label: 'Retour à la liste',
                icon: Icons.arrow_back,
                onPressed: _exitToClassSheet,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${_groupTitle} — ${_classNameOfOpen ?? ''}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                ),
              ),
              evalStatusBadge(_groupEvals.first.status),
            ],
          ),
        ),
        const SizedBox(height: 8),

        // ── ⭐ Bandeau verrouillage + demande de déverrouillage ──
        if (_lockedSession) ...<Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB), // amber-50
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.lock_outline,
                      size: 14, color: Color(0xFFB45309)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Notes verrouillées — pour les corriger, demandez un '
                      'déverrouillage à la direction. Dès l\'approbation, '
                      'la saisie se rouvre ici automatiquement.',
                      style: const TextStyle(
                        fontSize: 10.5,
                        color: Color(0xFF92400E),
                        height: 1.4,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  MiniActionButton(
                    label: _requestingUnlock
                        ? 'Envoi…'
                        : (_isEN ? 'Request unlock' : 'Déverrouillage'),
                    icon: Icons.lock_open_outlined,
                    color: HelmPalette.amber,
                    filled: true,
                    onPressed: _requestingUnlock ? null : _requestUnlock,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],

        // ── Bandeau saisie ouverte (flux normal post-« Valider » OU
        //    réouverture après DÉVERROUILLAGE par la direction) ──
        if (!_lockedSession &&
            _groupEvals.isNotEmpty &&
            _groupEvals.first.status == 'OPEN_FOR_GRADING' &&
            _groupEvals.any((ExamEvaluation e) => e.gradesCount > 0))
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF), // blue-50
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFBFDBFE)),
              ),
              child: const Row(
                children: <Widget>[
                  Icon(Icons.lock_open_outlined,
                      size: 14, color: Color(0xFF1D4ED8)),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Saisie ouverte — vous pouvez corriger les notes, '
                      'puis les soumettre à la direction. Si cette '
                      'évaluation était verrouillée, la direction vient '
                      'de la déverrouiller.',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: Color(0xFF1E40AF),
                        height: 1.4,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

        // ── ⭐ V10f — Broadshiit EN : switcher de pages ──
        if (_isEN) ...<Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _broadsheetSwitcher(),
          ),
          const SizedBox(height: 8),
        ],

        // ── Bandeau de stats rapides (miroir web : notes saisies, taux,
        //    absents, malades) ──
        if (!_gradesLoading && _rows.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _statsStrip(),
          ),
        const SizedBox(height: 8),

        // ── Recherche d'élève (page 1 uniquement — la page 2 n'affiche pas
        //    d'élèves, miroir web) ──
        if (!(_isEN && _broadsheetPage == 'report'))
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              onChanged: (String v) => setState(() => _studentQuery = v),
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search, size: 16),
                hintText: _isEN ? 'Search a pupil…' : 'Rechercher un élève…',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
        const SizedBox(height: 8),

        // ── Table globale (en-tête collant + corps défilants) ──
        Expanded(child: _buildSheetBody()),

        // ── Barre d'enregistrement + soumission (masquée si verrouillé) ──
        if (!_lockedSession)
          Container(
            padding: EdgeInsets.fromLTRB(
                16, 10, 16, 10 + MediaQuery.of(context).padding.bottom * 0.3),
            decoration: BoxDecoration(
              color: Colors.white,
              border: const Border(top: BorderSide(width: 0.6, color: HelmPalette.borderLight)),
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
                    '${_rows.length} ${_isEN ? 'pupil(s)' : 'élève(s)'} · '
                    '${_sessionSubjects.length} ${_isEN ? 'subject(s)' : 'matière(s)'} · '
                    '${_maxScore % 1 == 0 ? _maxScore.toInt() : _maxScore} pts max',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.graphite700,
                    ),
                  ),
                ),
                if (canSubmitNow) ...<Widget>[
                  MiniActionButton(
                    label: L['submit'] ?? 'Soumettre',
                    icon: Icons.send,
                    filled: true,
                    onPressed: _saving || _submitting ? null : _submitGrades,
                  ),
                  const SizedBox(width: 8),
                ],
                if (_isEN && _broadsheetPage == 'report')
                  MiniActionButton(
                    label: _remarksSaving
                        ? 'Envoi…'
                        : (_isEN ? 'Save Remarks' : 'Enregistrer les commentaires'),
                    icon: Icons.save_outlined,
                    onPressed: _remarksSaving ? null : () => _saveRemarks(),
                  )
                else
                  GradientButton(
                    label: _isEN ? 'Save' : 'Enregistrer',
                    icon: Icons.save,
                    loading: _saving,
                    height: 42,
                    onPressed: _saving ? null : () => _save(),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _broadsheetSwitcher() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: _switcherButton(
              label: 'Examination Results',
              icon: Icons.fact_check_outlined,
              active: _broadsheetPage == 'exam',
              onTap: () => setState(() => _broadsheetPage = 'exam'),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: _switcherButton(
              label: 'Head Teacher\u2019s Report',
              icon: Icons.reviews_outlined,
              active: _broadsheetPage == 'report',
              onTap: () {
                setState(() => _broadsheetPage = 'report');
                _ensureRemarks();
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _switcherButton({
    required String label,
    required IconData icon,
    required bool active,
    required VoidCallback onTap,
  }) {
    return Material(
      color: active ? HelmPalette.navySite : const Color(0xFFF1F5F9),
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(icon,
                  size: 15,
                  color: active ? Colors.white : HelmPalette.graphite700),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: active ? Colors.white : HelmPalette.graphite700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Bandeau de stats rapides (miroir web : Notes saisies / taux / absents /
  /// malades) — une seule ligne compacte de chips.
  Widget _statsStrip() {
    int filled = 0;
    int total = 0;
    int absentStudents = 0;
    int sickStudents = 0;
    final List<String> ids = _subjectIds;
    for (final _GradeStudent st in _rows) {
      // ⭐ Santé & Sport : cellules EPS d'un élève INAPTE hors stats.
      final List<String> effIds =
          ids.where((String sid) => !_inapteEps(st, sid)).toList();
      bool anyAbsent = false;
      bool allSick = effIds.isNotEmpty;
      for (final String sid in effIds) {
        final _GradeCell? c = st.cells[sid];
        total++;
        if (c == null || !c.absent) {
          allSick = false;
          if (c != null &&
              (_isMaternelle ? (c.qualitative != null) : (c.score != null || c.cm != null))) {
            filled++;
          }
          continue;
        }
        anyAbsent = true;
        if (c.absenceType != 'SICK') allSick = false;
      }
      if (anyAbsent) absentStudents++;
      if (allSick && effIds.isNotEmpty) sickStudents++;
    }
    final int pct = total > 0 ? ((filled / total) * 100).round() : 0;
    Widget chip(String label, Color bg, Color fg) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            label,
            style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: fg),
          ),
        );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: <Widget>[
          chip(
              '${_isEN ? 'Grades' : 'Notes saisies'} $filled/$total',
              const Color(0xFFDBEAFE), const Color(0xFF1D4ED8)),
          chip('$pct %', const Color(0xFFDCFCE7), const Color(0xFF15803D)),
          if (absentStudents > 0)
            chip('${_isEN ? 'Absent' : 'Absents'} $absentStudents',
                const Color(0xFFFFE4E6), const Color(0xFF9F1239)),
          if (sickStudents > 0)
            chip('${_isEN ? 'Sick' : 'Malades'} $sickStudents',
                const Color(0xFFEDE9FE), const Color(0xFF6D28D9)),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // CORPS DE LA FICHE — états puis table par variante de niveau.
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildSheetBody() {
    if (_gradesLoading) {
      // ⭐ FIX « zone grise à l'infini » : chargement EXPLICITE (spinner +
      //    libellé) au lieu de squelettes muets — l'utilisateur sait ce qui
      //    charge, et le panneau d'erreur prend le relais au timeout.
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 40, 16, 24),
        children: <Widget>[
          const Center(child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(height: 14),
          const Center(
            child: Text(
              'Chargement des notes de la classe…',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite700),
            ),
          ),
          const SizedBox(height: 20),
          for (int i = 0; i < 4; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 44, radius: 10),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    if (_gradesError != null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[ErrorPanel(message: _gradesError!, onRetry: _loadGrades)],
      );
    }
    if (_rows.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: const <Widget>[
          EmptyState(
            message:
                'Aucun élève trouvé pour cette évaluation — vérifiez les affectations de la classe.',
            icon: Icons.people_outline,
          ),
        ],
      );
    }
    if (_sessionSubjects.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: const <Widget>[
          EmptyState(
            message: 'Aucune matière rattachée à cette session de saisie.',
            icon: Icons.menu_book_outlined,
          ),
        ],
      );
    }
    // ⭐ EN page 2 — « Head Teacher's Report » : PAS de tableau, une zone de
    //    commentaires par matière (+ EXTRA SUBJECT) — miroir web V10f.
    if (_isEN && _broadsheetPage == 'report') {
      return _buildRemarksPage();
    }
    if (_isEN) return _buildEnSheet();
    if (_isSecondaire) return _buildSecondaireSheet();
    if (_isMaternelle) return _buildMaternelleSheet();
    return _buildPrimaireSheet();
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Moteur de grille — lignes de conteneurs à largeur FIXE (bordures 1 px,
  // fusion colSpan/rowSpan émulée par largeurs cumulées et bordures omises),
  // défilement horizontal synchronisé en-tête ↔ corps (en-tête collant).
  // ─────────────────────────────────────────────────────────────────────────
  static const Color kGrid = Color(0xFFCBD5E1); // slate-300
  static const Color kHeadBg = Color(0xFFF1F5F9); // slate-100
  static const Color kHeadBg2 = Color(0xFFF8FAFC); // slate-50

  Widget _gc(
    double w,
    Widget child, {
    required bool lastCol,
    bool top = true,
    bool bottom = false,
    Color bg = Colors.white,
    Alignment align = Alignment.center,
    EdgeInsets padding = const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
  }) {
    return Container(
      width: w,
      alignment: align,
      padding: padding,
      decoration: BoxDecoration(
        color: bg,
        border: Border(
          left: BorderSide(color: kGrid, width: 1),
          top: top ? BorderSide(color: kGrid, width: 1) : BorderSide.none,
          right: lastCol ? BorderSide(color: kGrid, width: 1) : BorderSide.none,
          bottom: bottom ? BorderSide(color: kGrid, width: 1) : BorderSide.none,
        ),
      ),
      child: child,
    );
  }

  /// Fusion horizontale (colSpan) : conteneur de largeur cumulée.
  Widget _gcSpan(
    double w,
    Widget child, {
    required bool lastCol,
    bool top = true,
    bool bottom = false,
    Color bg = Colors.white,
    Alignment align = Alignment.center,
    EdgeInsets padding = const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
  }) =>
      _gc(w, child,
          lastCol: lastCol,
          top: top,
          bottom: bottom,
          bg: bg,
          align: align,
          padding: padding);

  /// Ligne de grille — les cellules s'étirent sur toute la hauteur (bordures
  /// alignées), hauteur fixe optionnelle.
  Widget _grow(List<Widget> cells, {double? height}) {
    final Widget row = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: cells,
    );
    // ⭐ Ligne sans hauteur fixe : IntrinsicHeight obligatoire — Row.stretch
    //    sous hauteur non bornée (SingleChildScrollView vertical) force les
    //    cellules à height = ∞ en release → page blanche. Hauteur = cellule
    //    la plus haute (bordures alignées, même rendu que le web).
    if (height == null) return IntrinsicHeight(child: row);
    return SizedBox(height: height, child: row);
  }

  Widget _headLabel(String text, {double fontSize = 8.5, Color fg = const Color(0xFF334155)}) {
    return Text(
      text.toUpperCase(),
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: fontSize,
        fontWeight: FontWeight.w900,
        letterSpacing: 0.3,
        color: fg,
      ),
    );
  }

  Widget _headCell(String text, {String? sub, double fontSize = 8.5}) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        Flexible(
          child: Text(
            text.toUpperCase(),
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.3,
              color: const Color(0xFF334155),
            ),
          ),
        ),
        if (sub != null)
          Text(
            sub,
            style: const TextStyle(
              fontSize: 8,
              fontWeight: FontWeight.w600,
              color: Color(0xFF94A3B8),
            ),
          ),
      ],
    );
  }

  // ── Cellules de données réutilisables ──

  /// N° + Nom + crayon « Corriger la fiche élève » (miroir StudentNameCell).
  Widget _nameCell(_GradeStudent st, double w, {required bool lastCol, Color bg = Colors.white}) {
    // ⭐ Santé & Sport : ligne 100 % EPS d'un élève inapte — repère « INAPTE »
    //    rouge en tête de ligne (badge, même motif que le badge ABSENT).
    final bool inapteRow = _allEpsInapte(st);
    return _gc(
      w,
      Row(
        children: <Widget>[
          Expanded(
            child: Text(
              st.name,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: st.presence == 'PRESENT'
                    ? HelmPalette.graphite900
                    : HelmPalette.graphite500,
              ),
            ),
          ),
          if (inapteRow) ...<Widget>[
            const SizedBox(width: 4),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              decoration: BoxDecoration(
                color: const Color(0xFFFFE4E6),
                borderRadius: BorderRadius.circular(999),
              ),
              child: const Text('INAPTE',
                  style: TextStyle(
                      fontSize: 7,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.4,
                      color: Color(0xFF9F1239))),
            ),
          ],
          GestureDetector(
            onTap: () => _editStudentRecord(st),
            child: const Padding(
              padding: EdgeInsets.all(2),
              child: Icon(Icons.edit_outlined, size: 12, color: Color(0xFF94A3B8)),
            ),
          ),
        ],
      ),
      lastCol: lastCol,
      bg: bg,
      align: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
    );
  }

  /// Colonne Attendance / Présence : groupe UNIFORME [P][A][M][D] — même
  /// widget que la saisie historique (ExamPresenceButtonGroup).
  Widget _attendanceCell(_GradeStudent st, double w, {required bool lastCol}) {
    return _gc(
      w,
      ExamPresenceButtonGroup(
        status: st.presence,
        locked: !_canEdit,
        onPresent: () => _markPresent(st),
        onAbsent: () => _toggleStatus(st, 'ABSENT'),
        onSick: () => _toggleStatus(st, 'SICK'),
        onOpenPresence: () => _openPresenceBySubject(st),
      ),
      lastCol: lastCol,
      bg: const Color(0xFFFFFBEB), // amber-50 — colonne repère web
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
    );
  }

  /// Cellule ABSENT / MALADE (écrite sur la ligne de l'élève, cellules
  /// verrouillées — miroir web : violet = malade, rouge = absent).
  Widget _absentChip(_GradeCell c) {
    final bool sick = c.absenceType == 'SICK';
    return Text(
      sick ? (_isEN ? 'SICK' : 'MALADE') : 'ABSENT',
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: 8.5,
        fontWeight: FontWeight.w900,
        letterSpacing: 0.5,
        color: sick ? const Color(0xFF6D28D9) : const Color(0xFFBE123C),
      ),
    );
  }

  Color _absentBg(_GradeCell c) =>
      c.absenceType == 'SICK' ? const Color(0xFFF5F3FF) : const Color(0xFFFFF1F2);

  /// Cellule numérique simple (EN broadsheet + secondaire /20).
  Widget _scoreCell(_GradeStudent st, ExamEvaluation ev, double w,
      {required bool lastCol, required num max}) {
    final String sid = ev.subjectId ?? '';
    final _GradeCell? c = st.cells[sid];
    // ⭐ Santé & Sport : EPS d'un élève INAPTE — badge « INAPTE » rouge à la
    //    place du champ de saisie (aucune édition possible).
    if (_inapteEps(st, sid)) {
      return _gc(w, _inapteChip(), lastCol: lastCol, bg: const Color(0xFFFFF1F2));
    }
    if (c != null && c.absent) {
      return _gc(w, _absentChip(c), lastCol: lastCol, bg: _absentBg(c));
    }
    return _gc(
      w,
      _GradeNumField(
        controller: _ctrl('${st.id}|$sid|score'),
        enabled: _canEdit,
        max: max,
        onChanged: (String raw) => _onScore(st.id, sid, raw, max),
      ),
      lastCol: lastCol,
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
    );
  }

  /// Paire CM (/18) + CP (/2) + Total — variante PRIMAIRE (CP éditable
  /// uniquement si CM ≥ 10, miroir handleCmChange/handleCpChange web).
  List<Widget> _cmCpCells(
      _GradeStudent st, ExamEvaluation ev, double cmW, double cpW, double totW,
      {required bool lastCol}) {
    final String sid = ev.subjectId ?? '';
    final _GradeCell? c = st.cells[sid];
    // ⭐ Santé & Sport : EPS d'un élève INAPTE — CM/CP masqués (badge rouge
    //    sur la cellule CM, tirets sur CP/Total).
    if (_inapteEps(st, sid)) {
      return <Widget>[
        _gc(cmW, _inapteChip(), lastCol: false, bg: const Color(0xFFFFF1F2)),
        _gc(cpW,
            const Text('—', style: TextStyle(fontSize: 9, color: Color(0xFF94A3B8))),
            lastCol: false, bg: const Color(0xFFFFF8F9)),
        _gc(totW,
            const Text('—', style: TextStyle(fontSize: 9, color: Color(0xFF94A3B8))),
            lastCol: lastCol, bg: const Color(0xFFFFF8F9)),
      ];
    }
    if (c != null && c.absent) {
      final bool sick = c.absenceType == 'SICK';
      final Color bgFaded = sick ? const Color(0xFFFAF5FF) : const Color(0xFFFFF8F9);
      return <Widget>[
        _gc(cmW, _absentChip(c), lastCol: false, bg: _absentBg(c)),
        _gc(cpW,
            const Text('—', style: TextStyle(fontSize: 9, color: Color(0xFF94A3B8))),
            lastCol: false, bg: bgFaded),
        _gc(totW,
            const Text('—', style: TextStyle(fontSize: 9, color: Color(0xFF94A3B8))),
            lastCol: lastCol, bg: bgFaded),
      ];
    }
    final bool cpEnabled = c != null && c.cm != null && c.cm! >= 10;
    return <Widget>[
      _gc(
        cmW,
        _GradeNumField(
          controller: _ctrl('${st.id}|$sid|cm'),
          enabled: _canEdit,
          max: 18,
          onChanged: (String raw) => _onCm(st.id, sid, raw),
        ),
        lastCol: false,
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
      ),
      _gc(
        cpW,
        _GradeNumField(
          controller: _ctrl('${st.id}|$sid|cp'),
          enabled: _canEdit && cpEnabled,
          max: 2,
          onChanged: (String raw) => _onCp(st.id, sid, raw),
        ),
        lastCol: false,
        bg: cpEnabled ? Colors.white : const Color(0xFFF8FAFC),
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
      ),
      _gc(
        totW,
        Text(
          (c != null && (c.cm != null || c.cp != null))
              ? _fmt2(c.score ?? ((c.cm ?? 0) + (c.cp ?? 0)))
              : '—',
          style: const TextStyle(
              fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF334155)),
        ),
        lastCol: lastCol,
        bg: kHeadBg2,
      ),
    ];
  }

  /// Sélecteur qualitatif TS / S / PS — variante MATERNELLE (segmenté, sans
  /// barème numérique — miroir handleScoreChange isMaternelle web).
  Widget _qualCell(_GradeStudent st, ExamEvaluation ev, double w,
      {required bool lastCol}) {
    final String sid = ev.subjectId ?? '';
    final _GradeCell? c = st.cells[sid];
    // ⭐ Santé & Sport : EPS d'un élève INAPTE — badge « INAPTE » rouge à la
    //    place du sélecteur TS/S/PS.
    if (_inapteEps(st, sid)) {
      return _gc(w, _inapteChip(), lastCol: lastCol, bg: const Color(0xFFFFF1F2));
    }
    if (c != null && c.absent) {
      return _gc(w, _absentChip(c), lastCol: lastCol, bg: _absentBg(c));
    }
    final String current = c?.qualitative ?? '';
    const Map<String, Color> activeColors = <String, Color>{
      'TS': Color(0xFF059669),
      'S': Color(0xFF2563EB),
      'PS': Color(0xFFD97706),
    };
    return _gc(
      w,
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          for (final String opt in const <String>['TS', 'S', 'PS'])
            Flexible(
              child: GestureDetector(
                onTap: _canEdit ? () => _onQual(st.id, sid, opt) : null,
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 1),
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
                  decoration: BoxDecoration(
                    color: current == opt
                        ? activeColors[opt]
                        : const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: current == opt
                          ? activeColors[opt]!
                          : const Color(0xFFE2E8F0),
                    ),
                  ),
                  child: Text(
                    opt,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 8.5,
                      fontWeight: FontWeight.w900,
                      color: current == opt ? Colors.white : const Color(0xFF475569),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      lastCol: lastCol,
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
    );
  }

  /// Observation (FR maternelle/primaire) — commentaire de la première
  /// matière (miroir web Observation input).
  Widget _obsCell(_GradeStudent st, double w, {required bool lastCol}) {
    // ⭐ Santé & Sport : observation portée par la première matière — si
    //    celle-ci est EPS-inapte pour l'élève, l'édition est verrouillée.
    final bool obsLocked = _inapteEps(st, _obsSubjectId);
    return _gc(
      w,
      TextField(
        controller: _ctrl('${st.id}|__obs__'),
        enabled: _canEdit && !obsLocked,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 10, color: HelmPalette.graphite900),
        decoration: const InputDecoration(
          isDense: true,
          hintText: '—',
          hintStyle: TextStyle(fontSize: 9, color: Color(0xFFCBD5E1)),
          border: InputBorder.none,
          contentPadding: EdgeInsets.symmetric(horizontal: 2, vertical: 6),
        ),
        onChanged: (String raw) => _onObs(st.id, raw),
      ),
      lastCol: lastCol,
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
    );
  }

  /// Teinte de ligne élève (miroir web : violet si malade partout, rouge si
  /// absent) — appliquée aux cellules identité de la ligne.
  Color? _rowTint(_GradeStudent st) {
    final String presence = _rowPresence(st);
    if (presence == 'SICK') return const Color(0xFFF5F3FF);
    if (presence != 'PRESENT') return const Color(0xFFFFF1F2);
    return null;
  }

  // ─────────────────────────────────────────────────────────────────────────
  // VARIANTE EN — Broadsheet « Examination Results » (Nursery & Primary).
  // ─────────────────────────────────────────────────────────────────────────
  static const double _kEnNo = 34;
  static const double _kEnName = 168;
  static const double _kEnAtt = 152;
  static const double _kEnSubject = 76;
  static const double _kEnAvg = 56;
  static const double _kEnPos = 58;
  static const double _kEnTotal = 58;

  // TOTAL / AVERAGE / POSITION (miroir enTotalOf / enAverageOf / enRankMap).
  num _enTotalOf(_GradeStudent st) {
    num sum = 0;
    for (final ExamEvaluation ev in _sessionSubjects) {
      // ⭐ Santé & Sport : EPS d'un élève INAPTE exclue du total.
      if (_inapteEps(st, ev.subjectId ?? '')) continue;
      final _GradeCell? c = st.cells[ev.subjectId ?? ''];
      if (c != null && !c.absent && c.score != null) sum += c.score!;
    }
    return sum;
  }

  num? _enAverageOf(_GradeStudent st) {
    // ⭐ Santé & Sport : le dénominateur ne compte QUE les matières réellement
    //    notées — l'EPS d'un élève INAPTE est exclue (pattern isAbsent).
    int n = 0;
    bool hasAny = false;
    for (final ExamEvaluation ev in _sessionSubjects) {
      if (_inapteEps(st, ev.subjectId ?? '')) continue;
      n++;
      final _GradeCell? c = st.cells[ev.subjectId ?? ''];
      if (c != null && c.score != null) hasAny = true;
    }
    if (n == 0) return null;
    if (!hasAny) return null;
    return _enTotalOf(st) / n;
  }

  /// Meilleure note de la classe par matière (miroir enSubjectMaxOf — ligne
  /// MARKS OBTAINED du broadsheet).
  num? _marksObtainedOf(String subjectId) {
    num? max;
    for (final _GradeStudent st in _rows) {
      // ⭐ Santé & Sport : EPS d'un élève INAPTE — hors « Marks Obtained ».
      if (_inapteEps(st, subjectId)) continue;
      final _GradeCell? c = st.cells[subjectId];
      if (c == null || c.absent || c.score == null) continue;
      if (max == null || c.score! > max) max = c.score!;
    }
    return max;
  }

  Widget _buildEnSheet() {
    final int n = _sessionSubjects.length;
    final double totalW =
        _kEnNo + _kEnName + _kEnAtt + _kEnSubject * n + _kEnAvg + _kEnPos + _kEnTotal;
    final Map<String, int> ranks = _rankMapOf(_enAverageOf);

    // ── En-tête collant (1 ligne — miroir thead web) ──
    final List<Widget> headCells = <Widget>[
      _gc(_kEnNo, _headLabel('No', fontSize: 8), lastCol: false),
      _gc(_kEnName, _headLabel('Names of Scholars', fontSize: 8),
          lastCol: false, align: Alignment.centerLeft),
      _gc(_kEnAtt, _headLabel('Attendance', fontSize: 8), lastCol: false,
          bg: const Color(0xFFFFFBEB)),
      for (int i = 0; i < n; i++)
        _gc(
          _kEnSubject,
          _headCell(_sessionSubjects[i].subjectName ?? '—', sub: '/$_maxScore'),
          lastCol: i == n - 1,
        ),
      _gc(_kEnAvg, _headLabel('Average', fontSize: 8), lastCol: false,
          bg: const Color(0xFFEFF6FF)),
      _gc(_kEnPos, _headLabel('Position', fontSize: 8), lastCol: false,
          bg: const Color(0xFFF5F3FF)),
      _gc(_kEnTotal, _headLabel('Total', fontSize: 8), lastCol: true,
          bg: const Color(0xFFDCFCE7)),
    ];

    final List<Widget> body = <Widget>[];

    // ⭐ MARKS OBTAINABLE — barème par matière — AVANT la liste des élèves.
    body.add(_grow(<Widget>[
      _gcSpan(_kEnNo + _kEnName, _headLabel('Marks Obtainable', fontSize: 8),
          lastCol: false, bg: kHeadBg, align: Alignment.centerRight),
      _gc(_kEnAtt, const Text('—', style: TextStyle(fontSize: 9, color: Color(0xFF94A3B8))),
          lastCol: false, bg: const Color(0xFFFFFBEB)),
      for (int i = 0; i < n; i++)
        _gc(_kEnSubject, Text(_fmtPlain(_maxScore),
            style: const TextStyle(
                fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF475569))),
            lastCol: i == n - 1, bg: kHeadBg),
      _gc(_kEnAvg, Text(_fmtPlain(_maxScore),
          style: const TextStyle(
              fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF475569))),
          lastCol: false, bg: const Color(0xFFEFF6FF)),
      _gc(_kEnPos, const Text('—', style: TextStyle(fontSize: 9, color: Color(0xFF94A3B8))),
          lastCol: false, bg: const Color(0xFFF5F3FF)),
      _gc(_kEnTotal, Text(_fmtPlain(_maxScore * n),
          style: const TextStyle(
              fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF475569))),
          lastCol: true, bg: const Color(0xFFDCFCE7)),
    ], height: 24));

    // ⭐ MARKS OBTAINED — meilleure note de la classe par matière.
    final List<num?> maxes = <num?>[
      for (final ExamEvaluation ev in _sessionSubjects) _marksObtainedOf(ev.subjectId ?? '')
    ];
    final List<num> presentMaxes = <num>[
      for (final num? m in maxes)
        if (m != null) m
    ];
    final num sumMax = presentMaxes.fold<num>(0, (num a, num b) => a + b);
    final num? avgMax = presentMaxes.isNotEmpty ? sumMax / presentMaxes.length : null;
    body.add(_grow(<Widget>[
      _gcSpan(_kEnNo + _kEnName, _headLabel('Marks Obtained', fontSize: 8),
          lastCol: false, bg: kHeadBg2, align: Alignment.centerRight),
      _gc(_kEnAtt, const Text('—', style: TextStyle(fontSize: 9, color: Color(0xFF94A3B8))),
          lastCol: false, bg: const Color(0xFFFFFBEB)),
      for (int i = 0; i < n; i++)
        _gc(_kEnSubject,
            Text(maxes[i] != null ? _fmt2(maxes[i]!) : '—',
                style: const TextStyle(
                    fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF334155))),
            lastCol: i == n - 1, bg: kHeadBg2),
      _gc(_kEnAvg, Text(avgMax != null ? _fmt2(avgMax) : '—',
          style: const TextStyle(
              fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF1D4ED8))),
          lastCol: false, bg: const Color(0xFFEFF6FF)),
      _gc(_kEnPos, const Text('—', style: TextStyle(fontSize: 9, color: Color(0xFF94A3B8))),
          lastCol: false, bg: const Color(0xFFF5F3FF)),
      _gc(_kEnTotal, Text(presentMaxes.isNotEmpty ? _fmt2(sumMax) : '—',
          style: const TextStyle(
              fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF047857))),
          lastCol: true, bg: const Color(0xFFDCFCE7)),
    ], height: 24));

    // ── Élèves ──
    final List<_GradeStudent> visible = _visibleRows;
    for (int r = 0; r < visible.length; r++) {
      final _GradeStudent st = visible[r];
      final bool lastRow = r == visible.length - 1;
      final num? avg = _enAverageOf(st);
      final int rank = ranks[st.id] ?? 0;
      body.add(_grow(<Widget>[
        _gc(_kEnNo, Text('${r + 1}',
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
            lastCol: false, bottom: lastRow),
        _nameCell(st, _kEnName, lastCol: false),
        _attendanceCell(st, _kEnAtt, lastCol: false),
        for (int i = 0; i < n; i++)
          _scoreCell(st, _sessionSubjects[i], _kEnSubject,
              lastCol: i == n - 1, max: _maxScore),
        _gc(_kEnAvg, Text(avg != null ? _fmt2(avg) : '—',
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF1D4ED8))),
            lastCol: false, bottom: lastRow, bg: const Color(0xFFEFF6FF)),
        _gc(_kEnPos, Text(rank > 0 ? _ordinalEn(rank) : '—',
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF6D28D9))),
            lastCol: false, bottom: lastRow, bg: const Color(0xFFF5F3FF)),
        _gc(_kEnTotal, Text(avg != null ? _fmt2(_enTotalOf(st)) : '—',
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF047857))),
            lastCol: true, bottom: lastRow, bg: const Color(0xFFDCFCE7)),
      ], height: 38));
    }

    return _sheetScroll(totalW, <Widget>[_grow(headCells, height: 32)], body);
  }

  // ─────────────────────────────────────────────────────────────────────────
  // VARIANTE SECONDAIRE (FR) — N° / Nom / Présence / Notes obtenues (une
  // colonne par matière /20) / Seuil atteint / Rang / Appréciation.
  // ─────────────────────────────────────────────────────────────────────────
  static const double _kSecNo = 34;
  static const double _kSecName = 168;
  static const double _kSecAtt = 152;
  static const double _kSecSubject = 74;
  static const double _kSecSeuil = 56;
  static const double _kSecRank = 46;
  static const double _kSecAppr = 92;

  /// Moyenne secondaire = moyenne des notes présentes (hors absents) —
  /// miroir secAverageMap web.
  num? _secAverageOf(_GradeStudent st) {
    final List<num> vals = <num>[];
    for (final ExamEvaluation ev in _sessionSubjects) {
      // ⭐ Santé & Sport : EPS d'un élève INAPTE exclue de la moyenne.
      if (_inapteEps(st, ev.subjectId ?? '')) continue;
      final _GradeCell? c = st.cells[ev.subjectId ?? ''];
      if (c != null && !c.absent && c.score != null) vals.add(c.score!);
    }
    if (vals.isEmpty) return null;
    num sum = 0;
    for (final num v in vals) {
      sum += v;
    }
    return sum / vals.length;
  }

  /// Mention automatique (miroir computeAppreciationSecondaire web).
  static String _appreciationSecondaire(num? avg) {
    if (avg == null) return '—';
    if (avg >= 16) return 'Très Bien';
    if (avg >= 14) return 'Bien';
    if (avg >= 12) return 'Assez Bien';
    if (avg >= 10) return 'Passable';
    if (avg >= 8) return 'Insuffisant';
    return 'Faible';
  }

  static Color _appreciationColor(String a) {
    switch (a) {
      case 'Très Bien':
        return const Color(0xFF059669);
      case 'Bien':
        return const Color(0xFF047857);
      case 'Assez Bien':
        return const Color(0xFF2563EB);
      case 'Passable':
        return const Color(0xFF475569);
      case 'Insuffisant':
        return const Color(0xFFD97706);
      case 'Faible':
        return const Color(0xFFBE123C);
      default:
        return const Color(0xFFCBD5E1);
    }
  }

  Widget _buildSecondaireSheet() {
    final int n = _sessionSubjects.length;
    final double totalW = _kSecNo + _kSecName + _kSecAtt + _kSecSubject * n +
        _kSecSeuil + _kSecRank + _kSecAppr;
    final Map<String, int> ranks = _rankMapOf(_secAverageOf);

    // En-tête 2 lignes (miroir thead web) : ligne 1 = libellés fusionnés
    // (rowSpan sans bordure basse), ligne 2 = noms des matières.
    final List<Widget> headRow1 = <Widget>[
      _gcSpan(_kSecNo, _headLabel('N°', fontSize: 8), lastCol: false),
      _gcSpan(_kSecName, _headLabel('Nom et prénom', fontSize: 8),
          lastCol: false, align: Alignment.centerLeft),
      _gcSpan(_kSecAtt, _headLabel('Présence', fontSize: 8), lastCol: false),
      _gcSpan(_kSecSubject * n, _headLabel('Notes obtenues', fontSize: 8),
          lastCol: false, bottom: true, bg: const Color(0xFFEFF6FF)),
      _gcSpan(_kSecSeuil, _headLabel('Seuil atteint', fontSize: 7.5),
          lastCol: false, bg: const Color(0xFFDCFCE7)),
      _gcSpan(_kSecRank, _headLabel('Rang', fontSize: 8), lastCol: false,
          bg: const Color(0xFFF5F3FF)),
      _gcSpan(_kSecAppr, _headLabel('Appréciation', fontSize: 7.5), lastCol: true,
          bg: const Color(0xFFFFFBEB)),
    ];
    final List<Widget> headRow2 = <Widget>[
      _gcSpan(_kSecNo, const SizedBox(), lastCol: false, top: false),
      _gcSpan(_kSecName, const SizedBox(), lastCol: false, top: false),
      _gcSpan(_kSecAtt, const SizedBox(), lastCol: false, top: false),
      for (int i = 0; i < n; i++)
        _gc(_kSecSubject,
            _headCell(_sessionSubjects[i].subjectName ?? '—', sub: '/20', fontSize: 7.5),
            lastCol: i == n - 1, top: false, bg: kHeadBg2),
      _gcSpan(_kSecSeuil, const SizedBox(), lastCol: false, top: false,
          bg: const Color(0xFFDCFCE7)),
      _gcSpan(_kSecRank, const SizedBox(), lastCol: false, top: false,
          bg: const Color(0xFFF5F3FF)),
      _gcSpan(_kSecAppr, const SizedBox(), lastCol: true, top: false,
          bg: const Color(0xFFFFFBEB)),
    ];

    final List<Widget> body = <Widget>[];
    final List<_GradeStudent> visible = _visibleRows;
    for (int r = 0; r < visible.length; r++) {
      final _GradeStudent st = visible[r];
      final bool lastRow = r == visible.length - 1;
      final num? avg = _secAverageOf(st);
      final int rank = ranks[st.id] ?? 0;
      final String appreciation = _appreciationSecondaire(avg);
      final Color? tint = _rowTint(st);
      body.add(_grow(<Widget>[
        _gc(_kSecNo, Text('${r + 1}',
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
            lastCol: false, bottom: lastRow, bg: tint ?? Colors.white),
        _nameCell(st, _kSecName, lastCol: false, bg: tint ?? Colors.white),
        _attendanceCell(st, _kSecAtt, lastCol: false),
        for (int i = 0; i < n; i++)
          _scoreCell(st, _sessionSubjects[i], _kSecSubject, lastCol: i == n - 1, max: 20),
        _gc(_kSecSeuil,
            Text(avg == null ? '—' : (avg >= 10 ? 'Oui' : 'Non'),
                style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    color: avg == null
                        ? const Color(0xFFCBD5E1)
                        : (avg >= 10 ? const Color(0xFF059669) : const Color(0xFFBE123C)))),
            lastCol: false, bottom: lastRow, bg: const Color(0xFFDCFCE7)),
        _gc(_kSecRank, Text(rank > 0 ? formatRang(rank, st.gender) : '—',
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF334155))),
            lastCol: false, bottom: lastRow, bg: const Color(0xFFF5F3FF)),
        _gc(_kSecAppr, Text(appreciation,
            style: TextStyle(
                fontSize: 10, fontWeight: FontWeight.w800, color: _appreciationColor(appreciation))),
            lastCol: true, bottom: lastRow, bg: const Color(0xFFFFFBEB)),
      ], height: 38));
    }

    return _sheetScroll(totalW, <Widget>[
      _grow(headRow1, height: 26),
      _grow(headRow2, height: 26),
    ], body);
  }

  // ─────────────────────────────────────────────────────────────────────────
  // VARIANTE MATERNELLE (FR) — code qualitatif TS / S / PS par domaine.
  // ─────────────────────────────────────────────────────────────────────────
  static const double _kMatNo = 34;
  static const double _kMatName = 150;
  static const double _kMatSex = 36;
  static const double _kMatAtt = 152;
  static const double _kMatSubject = 122;
  static const double _kMatRank = 46;
  static const double _kMatSeuil = 52;
  static const double _kMatOuiNon = 34;
  static const double _kMatAppr = 96;
  static const double _kMatObs = 110;

  /// Total qualitatif d'un élève : TS=3, S=2, PS=1 (miroir rang maternelle
  /// web). Absent/malade = 0.
  num _qualPointsOf(_GradeStudent st) {
    num sum = 0;
    for (final ExamEvaluation ev in _sessionSubjects) {
      // ⭐ Santé & Sport : EPS d'un élève INAPTE exclue du total qualitatif.
      if (_inapteEps(st, ev.subjectId ?? '')) continue;
      final _GradeCell? c = st.cells[ev.subjectId ?? ''];
      if (c == null || c.absent) continue;
      if (c.qualitative == 'TS') sum += 3;
      if (c.qualitative == 'S') sum += 2;
      if (c.qualitative == 'PS') sum += 1;
    }
    return sum;
  }

  /// Appréciation globale automatique (miroir computeAppreciationGlobale) :
  /// majorité TS → Très Satisfaisant ; (TS + S) ≥ moitié → Satisfaisant ;
  /// sinon Peu Satisfaisant.
  String _appreciationGlobaleOf(_GradeStudent st) {
    int ts = 0, s = 0, ps = 0, total = 0;
    for (final ExamEvaluation ev in _sessionSubjects) {
      // ⭐ Santé & Sport : EPS d'un élève INAPTE exclue de l'appréciation.
      if (_inapteEps(st, ev.subjectId ?? '')) continue;
      final _GradeCell? c = st.cells[ev.subjectId ?? ''];
      if (c == null || c.absent || c.qualitative == null) continue;
      total++;
      if (c.qualitative == 'TS') ts++;
      if (c.qualitative == 'S') s++;
      if (c.qualitative == 'PS') ps++;
    }
    if (total == 0) return '—';
    if (ts > total / 2) return 'Très Satisfaisant';
    if ((ts + s) >= total / 2) return 'Satisfaisant';
    return 'Peu Satisfaisant';
  }

  Widget _buildMaternelleSheet() {
    final int n = _sessionSubjects.length;
    final double totalW = _kMatNo + _kMatName + _kMatSex + _kMatAtt +
        _kMatSubject * n + _kMatRank + _kMatSeuil + _kMatOuiNon * 2 +
        _kMatAppr + _kMatObs;
    final Map<String, int> ranks = _rankMapOf(_qualPointsOf);

    // En-tête 2 lignes : matières fusionnées sur les 2 lignes (rowSpan,
    // sous-titre TS / S / PS — miroir web), Oui/Non en ligne 2.
    final List<Widget> headRow1 = <Widget>[
      _gcSpan(_kMatNo, _headLabel('N°', fontSize: 8), lastCol: false),
      _gcSpan(_kMatName, _headLabel('Nom et prénom', fontSize: 8),
          lastCol: false, align: Alignment.centerLeft),
      _gcSpan(_kMatSex, _headLabel('Sexe', fontSize: 8), lastCol: false),
      _gcSpan(_kMatAtt, _headLabel('Présence', fontSize: 8), lastCol: false),
      for (int i = 0; i < n; i++)
        _gcSpan(_kMatSubject,
            _headCell(_sessionSubjects[i].subjectName ?? '—', sub: 'TS / S / PS', fontSize: 7.5),
            lastCol: i == n - 1, bg: const Color(0xFFEFF6FF)),
      _gcSpan(_kMatRank, _headLabel('Rang', fontSize: 8), lastCol: false,
          bg: const Color(0xFFF5F3FF)),
      _gcSpan(_kMatSeuil, _headLabel('Seuil fixé', fontSize: 7.5), lastCol: false),
      _gcSpan(_kMatOuiNon * 2, _headLabel('Seuil atteint', fontSize: 7.5),
          lastCol: false, bottom: true, bg: const Color(0xFFDCFCE7)),
      _gcSpan(_kMatAppr, _headLabel('Appréciation globale', fontSize: 7.5),
          lastCol: false, bg: const Color(0xFFFFFBEB)),
      _gcSpan(_kMatObs, _headLabel('Observation', fontSize: 7.5), lastCol: true),
    ];
    final List<Widget> headRow2 = <Widget>[
      _gcSpan(_kMatNo, const SizedBox(), lastCol: false, top: false),
      _gcSpan(_kMatName, const SizedBox(), lastCol: false, top: false),
      _gcSpan(_kMatSex, const SizedBox(), lastCol: false, top: false),
      _gcSpan(_kMatAtt, const SizedBox(), lastCol: false, top: false),
      for (int i = 0; i < n; i++)
        _gcSpan(_kMatSubject, const SizedBox(),
            lastCol: i == n - 1, top: false, bg: const Color(0xFFEFF6FF)),
      _gcSpan(_kMatRank, const SizedBox(), lastCol: false, top: false,
          bg: const Color(0xFFF5F3FF)),
      _gcSpan(_kMatSeuil, const SizedBox(), lastCol: false, top: false),
      _gc(_kMatOuiNon, _headLabel('Oui', fontSize: 7.5), lastCol: false,
          top: false, bg: const Color(0xFFDCFCE7)),
      _gc(_kMatOuiNon, _headLabel('Non', fontSize: 7.5), lastCol: false,
          top: false, bg: const Color(0xFFDCFCE7)),
      _gcSpan(_kMatAppr, const SizedBox(), lastCol: false, top: false,
          bg: const Color(0xFFFFFBEB)),
      _gcSpan(_kMatObs, const SizedBox(), lastCol: true, top: false),
    ];

    final List<Widget> body = <Widget>[];
    final List<_GradeStudent> visible = _visibleRows;
    for (int r = 0; r < visible.length; r++) {
      final _GradeStudent st = visible[r];
      final bool lastRow = r == visible.length - 1;
      final int rank = ranks[st.id] ?? 0;
      final String appr = _appreciationGlobaleOf(st);
      final bool reached = appr == 'Très Satisfaisant' || appr == 'Satisfaisant';
      final bool failed = appr == 'Peu Satisfaisant';
      final Color apprColor = appr == 'Très Satisfaisant'
          ? const Color(0xFF059669)
          : appr == 'Satisfaisant'
              ? const Color(0xFF2563EB)
              : const Color(0xFFD97706);
      final Color? tint = _rowTint(st);
      body.add(_grow(<Widget>[
        _gc(_kMatNo, Text('${r + 1}',
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
            lastCol: false, bottom: lastRow, bg: tint ?? Colors.white),
        _nameCell(st, _kMatName, lastCol: false, bg: tint ?? Colors.white),
        _gc(_kMatSex,
            Text(st.gender == 'M' || st.gender == 'F' ? st.gender! : '—',
                style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w900,
                    color: st.gender == 'M'
                        ? const Color(0xFF0E7490)
                        : (st.gender == 'F'
                            ? const Color(0xFFDB2777)
                            : const Color(0xFFCBD5E1)))),
            lastCol: false, bottom: lastRow, bg: tint ?? Colors.white),
        _attendanceCell(st, _kMatAtt, lastCol: false),
        for (int i = 0; i < n; i++)
          _qualCell(st, _sessionSubjects[i], _kMatSubject, lastCol: i == n - 1),
        _gc(_kMatRank, Text(rank > 0 ? formatRang(rank, st.gender) : '—',
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF334155))),
            lastCol: false, bottom: lastRow, bg: const Color(0xFFF5F3FF)),
        _gc(_kMatSeuil, const Text('S',
            style: TextStyle(
                fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF475569))),
            lastCol: false, bottom: lastRow),
        _gc(_kMatOuiNon, Text(reached ? '✓' : '',
            style: const TextStyle(
                fontSize: 11, fontWeight: FontWeight.w900, color: Color(0xFF059669))),
            lastCol: false, bottom: lastRow, bg: const Color(0xFFDCFCE7)),
        _gc(_kMatOuiNon, Text(failed ? '✓' : '',
            style: const TextStyle(
                fontSize: 11, fontWeight: FontWeight.w900, color: Color(0xFFBE123C))),
            lastCol: false, bottom: lastRow, bg: const Color(0xFFDCFCE7)),
        _gc(_kMatAppr, Text(appr, overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 9.5, fontWeight: FontWeight.w900, color: apprColor)),
            lastCol: false, bottom: lastRow, bg: const Color(0xFFFFFBEB)),
        _obsCell(st, _kMatObs, lastCol: true),
      ], height: 42));
    }

    return _sheetScroll(totalW, <Widget>[
      _grow(headRow1, height: 30),
      _grow(headRow2, height: 20),
    ], body);
  }

  // ─────────────────────────────────────────────────────────────────────────
  // VARIANTE PRIMAIRE (FR) — CM /18 + CP /2 + Total par matière.
  // ─────────────────────────────────────────────────────────────────────────
  static const double _kPriNo = 34;
  static const double _kPriName = 150;
  static const double _kPriSex = 36;
  static const double _kPriAtt = 152;
  static const double _kPriCm = 54;
  static const double _kPriCp = 46;
  static const double _kPriTot = 54;
  static const double _kPriTotal = 58;
  static const double _kPriMoy = 58;
  static const double _kPriRank = 46;
  static const double _kPriSeuil = 52;
  static const double _kPriOuiNon = 34;
  static const double _kPriObs = 110;

  /// Total général (CM + CP sur toutes les matières, hors absents) — miroir
  /// totalGeneral web.
  num? _priTotalOf(_GradeStudent st) {
    num sum = 0;
    bool hasAny = false;
    for (final ExamEvaluation ev in _sessionSubjects) {
      // ⭐ Santé & Sport : EPS d'un élève INAPTE exclue du total général.
      if (_inapteEps(st, ev.subjectId ?? '')) continue;
      final _GradeCell? c = st.cells[ev.subjectId ?? ''];
      if (c == null || c.absent) continue;
      if (c.score != null || c.cm != null || c.cp != null) hasAny = true;
      sum += c.score ?? ((c.cm ?? 0) + (c.cp ?? 0));
    }
    return hasAny ? sum : null;
  }

  /// Moyenne = total / nombre de matières évaluées (miroir web).
  num? _priAverageOf(_GradeStudent st) {
    final num? total = _priTotalOf(st);
    if (total == null) return null;
    int scored = 0;
    for (final ExamEvaluation ev in _sessionSubjects) {
      // ⭐ Santé & Sport : EPS d'un élève INAPTE hors dénominateur.
      if (_inapteEps(st, ev.subjectId ?? '')) continue;
      final _GradeCell? c = st.cells[ev.subjectId ?? ''];
      if (c != null && !c.absent && c.score != null) scored++;
    }
    return scored > 0 ? total / scored : null;
  }

  Widget _buildPrimaireSheet() {
    final int n = _sessionSubjects.length;
    final double subjectW = _kPriCm + _kPriCp + _kPriTot;
    final double totalW = _kPriNo + _kPriName + _kPriSex + _kPriAtt +
        subjectW * n + _kPriTotal + _kPriMoy + _kPriRank + _kPriSeuil +
        _kPriOuiNon * 2 + _kPriObs;
    final Map<String, int> ranks = _rankMapOf(_priTotalOf);

    // En-tête 2 lignes (miroir web) : ligne 1 = nom de la matière (colSpan 3
    // sur CM/CP/Total), ligne 2 = CM /18 · CP /2 · Total par matière.
    final List<Widget> headRow1 = <Widget>[
      _gcSpan(_kPriNo, _headLabel('N°', fontSize: 8), lastCol: false),
      _gcSpan(_kPriName, _headLabel('Nom et prénom', fontSize: 8),
          lastCol: false, align: Alignment.centerLeft),
      _gcSpan(_kPriSex, _headLabel('Sexe', fontSize: 8), lastCol: false),
      _gcSpan(_kPriAtt, _headLabel('Présence', fontSize: 8), lastCol: false),
      for (int i = 0; i < n; i++)
        _gcSpan(subjectW,
            _headCell(_sessionSubjects[i].subjectName ?? '—', fontSize: 7.5),
            lastCol: i == n - 1, bottom: true, bg: const Color(0xFFEFF6FF)),
      _gcSpan(_kPriTotal, _headLabel('Total gén.', fontSize: 7.5), lastCol: false,
          bg: const Color(0xFFEFF6FF)),
      _gcSpan(_kPriMoy, _headLabel('Moyenne', fontSize: 8), lastCol: false,
          bg: const Color(0xFFEEF2FF)),
      _gcSpan(_kPriRank, _headLabel('Rang', fontSize: 8), lastCol: false,
          bg: const Color(0xFFF5F3FF)),
      _gcSpan(_kPriSeuil, _headLabel('Seuil fixé', fontSize: 7.5), lastCol: false),
      _gcSpan(_kPriOuiNon * 2, _headLabel('Seuil atteint', fontSize: 7.5),
          lastCol: false, bottom: true, bg: const Color(0xFFDCFCE7)),
      _gcSpan(_kPriObs, _headLabel('Observation', fontSize: 7.5), lastCol: true),
    ];
    final List<Widget> headRow2 = <Widget>[
      _gcSpan(_kPriNo, const SizedBox(), lastCol: false, top: false),
      _gcSpan(_kPriName, const SizedBox(), lastCol: false, top: false),
      _gcSpan(_kPriSex, const SizedBox(), lastCol: false, top: false),
      _gcSpan(_kPriAtt, const SizedBox(), lastCol: false, top: false),
      for (int i = 0; i < n; i++) ...<Widget>[
        _gc(_kPriCm, _headLabel('CM /18', fontSize: 7.5), lastCol: false,
            top: false, bg: kHeadBg2),
        _gc(_kPriCp, _headLabel('CP /2', fontSize: 7.5), lastCol: false,
            top: false, bg: kHeadBg2),
        _gc(_kPriTot, _headLabel('Total', fontSize: 7.5), lastCol: i == n - 1,
            top: false, bg: kHeadBg2),
      ],
      _gcSpan(_kPriTotal, const SizedBox(), lastCol: false, top: false,
          bg: const Color(0xFFEFF6FF)),
      _gcSpan(_kPriMoy, const SizedBox(), lastCol: false, top: false,
          bg: const Color(0xFFEEF2FF)),
      _gcSpan(_kPriRank, const SizedBox(), lastCol: false, top: false,
          bg: const Color(0xFFF5F3FF)),
      _gcSpan(_kPriSeuil, const SizedBox(), lastCol: false, top: false),
      _gc(_kPriOuiNon, _headLabel('Oui', fontSize: 7.5), lastCol: false,
          top: false, bg: const Color(0xFFDCFCE7)),
      _gc(_kPriOuiNon, _headLabel('Non', fontSize: 7.5), lastCol: false,
          top: false, bg: const Color(0xFFDCFCE7)),
      _gcSpan(_kPriObs, const SizedBox(), lastCol: true, top: false),
    ];

    final List<Widget> body = <Widget>[];
    final List<_GradeStudent> visible = _visibleRows;
    for (int r = 0; r < visible.length; r++) {
      final _GradeStudent st = visible[r];
      final bool lastRow = r == visible.length - 1;
      final num? totalGen = _priTotalOf(st);
      final num? moyenne = _priAverageOf(st);
      final int rank = ranks[st.id] ?? 0;
      // ⭐ Miroir web : seuil FR = total ≥ 10 × matières × 0.5 —
      //    ⭐ Santé & Sport : seuil ramené aux matières réellement notées
      //    (EPS de l'élève INAPTE exclue — pattern isAbsent).
      final int effN =
          _subjectIds.where((String sid) => !_inapteEps(st, sid)).length;
      final num seuil = 10 * effN * 0.5;
      final bool reached = totalGen != null && totalGen >= seuil;
      final Color? tint = _rowTint(st);
      body.add(_grow(<Widget>[
        _gc(_kPriNo, Text('${r + 1}',
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
            lastCol: false, bottom: lastRow, bg: tint ?? Colors.white),
        _nameCell(st, _kPriName, lastCol: false, bg: tint ?? Colors.white),
        _gc(_kPriSex,
            Text(st.gender == 'M' || st.gender == 'F' ? st.gender! : '—',
                style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w900,
                    color: st.gender == 'M'
                        ? const Color(0xFF0E7490)
                        : (st.gender == 'F'
                            ? const Color(0xFFDB2777)
                            : const Color(0xFFCBD5E1)))),
            lastCol: false, bottom: lastRow, bg: tint ?? Colors.white),
        _attendanceCell(st, _kPriAtt, lastCol: false),
        for (int i = 0; i < n; i++)
          ..._cmCpCells(st, _sessionSubjects[i], _kPriCm, _kPriCp, _kPriTot,
              lastCol: i == n - 1),
        _gc(_kPriTotal, Text(totalGen != null ? _fmt2(totalGen) : '—',
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF1D4ED8))),
            lastCol: false, bottom: lastRow, bg: const Color(0xFFEFF6FF)),
        _gc(_kPriMoy, Text(moyenne != null ? _fmt2(moyenne) : '—',
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF4338CA))),
            lastCol: false, bottom: lastRow, bg: const Color(0xFFEEF2FF)),
        _gc(_kPriRank, Text(rank > 0 ? formatRang(rank, st.gender) : '—',
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF334155))),
            lastCol: false, bottom: lastRow, bg: const Color(0xFFF5F3FF)),
        _gc(_kPriSeuil, const Text('10',
            style: TextStyle(
                fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF475569))),
            lastCol: false, bottom: lastRow),
        _gc(_kPriOuiNon, Text(reached ? '✓' : '',
            style: const TextStyle(
                fontSize: 11, fontWeight: FontWeight.w900, color: Color(0xFF059669))),
            lastCol: false, bottom: lastRow, bg: const Color(0xFFDCFCE7)),
        _gc(_kPriOuiNon,
            Text(!reached && totalGen != null ? '✓' : '',
                style: const TextStyle(
                    fontSize: 11, fontWeight: FontWeight.w900, color: Color(0xFFBE123C))),
            lastCol: false, bottom: lastRow, bg: const Color(0xFFDCFCE7)),
        _obsCell(st, _kPriObs, lastCol: true),
      ], height: 40));
    }

    return _sheetScroll(totalW, <Widget>[
      _grow(headRow1, height: 26),
      _grow(headRow2, height: 24),
    ], body);
  }

  /// Rang par score/moyenne décroissante sur les lignes visibles — ex æquo =
  /// même rang (miroir enRankMap / secRankMap web).
  Map<String, int> _rankMapOf(num? Function(_GradeStudent) scoreOf) =>
      rankMapFor(_visibleRows, scoreOf);

  // ── Défilement : en-tête collant + corps vertical, largeur fixe totale ──
  Widget _sheetScroll(double totalW, List<Widget> headRows, List<Widget> bodyRows) {
    // ⭐ PINCH-TO-ZOOM local de la fiche (ZoomableTable) — à ×1 les scrolls
    //    synchronisés en-tête/corps fonctionnent à l'identique.
    return ZoomableTable(
      child: Column(
      children: <Widget>[
        // En-tête collant (défilement horizontal synchronisé).
        SingleChildScrollView(
          controller: _headCtrl,
          scrollDirection: Axis.horizontal,
          child: SizedBox(width: totalW, child: Column(children: headRows)),
        ),
        Expanded(
          child: SingleChildScrollView(
            controller: _vCtrl,
            child: SingleChildScrollView(
              controller: _bodyCtrl,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: totalW,
                child: Column(children: bodyRows),
              ),
            ),
          ),
        ),
      ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // ⭐ V10f — EN page 2 : « Head Teacher's Report » — une zone de
  //    commentaires par matière (≈ 6 lignes, miroir PDF nigérian) + zone
  //    EXTRA SUBJECT ; persistance /evaluations/broadsheet-remarks.
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildRemarksPage() {
    if (_remarksLoading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: const <Widget>[
          ShimmerBox(width: double.infinity, height: 120, radius: 12),
          SizedBox(height: 10),
          ShimmerBox(width: double.infinity, height: 120, radius: 12),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: <Widget>[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: const BoxDecoration(
            color: Color(0xFF1E293B), // slate-800 — bandeau web
            borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'HEAD TEACHER\u2019S REPORT',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.2,
                    color: Colors.white.withValues(alpha: 0.96),
                  ),
                ),
              ),
              Text(
                '${_sessionSubjects.length} subject(s)',
                style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: Colors.white.withValues(alpha: 0.7)),
              ),
            ],
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: const Color(0xFF1E293B), width: 1.2),
            borderRadius: const BorderRadius.vertical(bottom: Radius.circular(12)),
          ),
          child: Column(
            children: <Widget>[
              for (int i = 0; i < _sessionSubjects.length; i++) ...<Widget>[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  color: const Color(0xFFF1F5F9),
                  child: Text(
                    '${i + 1}. ${_sessionSubjects[i].subjectName ?? 'Matière'}',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.4,
                      color: Color(0xFF334155),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
                  child: TextField(
                    controller: _ctrl('remark|${_sessionSubjects[i].subjectId ?? ''}',
                        _subjectRemarks[_sessionSubjects[i].subjectId ?? ''] ?? ''),
                    enabled: _canEdit,
                    minLines: 4,
                    maxLines: 6,
                    style: const TextStyle(
                        fontSize: 12, height: 1.6, color: Color(0xFF0F172A)),
                    decoration: InputDecoration(
                      hintText: _canEdit
                          ? 'Write the head teacher\u2019s remarks for this subject…'
                          : 'Locked — request an unlock to edit remarks',
                      hintStyle:
                          const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8)),
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    ),
                    onChanged: (String v) =>
                        _subjectRemarks[_sessionSubjects[i].subjectId ?? ''] = v,
                  ),
                ),
              ],
              // ⭐ EXTRA SUBJECT (présente sur le modèle PDF).
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                color: const Color(0xFFFFFBEB),
                child: Row(
                  children: <Widget>[
                    const Text(
                      'EXTRA SUBJECT',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.6,
                        color: Color(0xFFB45309),
                      ),
                    ),
                    const Spacer(),
                    SizedBox(
                      width: 180,
                      child: TextField(
                        controller: _ctrl('remark|__extra__name', _extraRemarkName),
                        enabled: _canEdit,
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF92400E)),
                        decoration: const InputDecoration(
                          isDense: true,
                          hintText: 'Optional subject name…',
                          hintStyle: TextStyle(fontSize: 10, color: Color(0xFFCBD5E1)),
                          border: InputBorder.none,
                        ),
                        onChanged: (String v) => _extraRemarkName = v,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
                child: TextField(
                  controller: _ctrl('remark|__extra__comment', _extraRemarkComment),
                  enabled: _canEdit,
                  minLines: 4,
                  maxLines: 6,
                  style: const TextStyle(
                      fontSize: 12, height: 1.6, color: Color(0xFF0F172A)),
                  decoration: const InputDecoration(
                    hintText: 'Remarks for the extra subject…',
                    hintStyle: TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.all(Radius.circular(8))),
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  onChanged: (String v) => _extraRemarkComment = v,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        const Text(
          'Page 2 « Head Teacher\u2019s Report » — un commentaire par matière '
          '(+ matière facultative), enregistré avec le bouton « Enregistrer '
          'les commentaires ».',
          style: TextStyle(fontSize: 10, color: HelmPalette.graphite500, height: 1.45),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Modèles locaux de la fiche de saisie (élève + cellule par matière) et
// champ numérique compact.
// ─────────────────────────────────────────────────────────────────────────────

/// Cellule d'une matière pour un élève — champs du niveau : score (EN,
/// secondaire), cm+cp (primaire), code qualitatif TS/S/PS (maternelle),
/// présence ABSENT/SICK et commentaire (Observation / remarques).
class _GradeCell {
  _GradeCell({this.score, this.cm, this.cp, this.qualitative, this.absent = false,
      this.absenceType, this.comment = ''});

  num? score;
  num? cm;
  num? cp;
  String? qualitative;
  bool absent = false;
  String? absenceType;
  String comment = '';

  bool get hasValue =>
      qualitative != null || score != null || cm != null || cp != null || absent;
}

/// Ligne élève de la fiche de saisie (miroir GradeRow web).
class _GradeStudent {
  _GradeStudent({
    required this.id,
    required this.name,
    this.matricule,
    this.gender,
    this.sportAptitude,
  });

  final String id;
  final String name;
  final String? matricule;
  final String? gender;
  /// ⭐ 2026-12-29 — Santé & Sport : aptitude sportive de l'élève
  /// ('APTE'|'INAPTE'|null) — un élève INAPTE ne peut pas être noté en EPS
  /// (cellule verrouillée, EPS exclue de ses moyennes/totaux/rangs).
  final String? sportAptitude;
  final Map<String, _GradeCell> cells = <String, _GradeCell>{};

  /// Présence agrégée de la ligne (miroir rowPresenceState web).
  String get presence {
    if (cells.isEmpty) return 'PRESENT';
    final bool allAbsent = cells.values.every((_GradeCell c) => c.absent);
    final bool allSick =
        cells.values.every((_GradeCell c) => c.absent && c.absenceType == 'SICK');
    if (allSick) return 'SICK';
    if (allAbsent) return 'ABSENT';
    final bool allPresent = cells.values.every((_GradeCell c) => !c.absent);
    if (allPresent) return 'PRESENT';
    return 'MIXED';
  }
}

/// Champ numérique compact d'une cellule (clavier chiffres, clamp au barème
/// fait par le parent à l'édition — miroir input number web). La couleur de
/// la valeur suit la règle web : < moitié du barème = rouge, ≥ 70 % = vert.
class _GradeNumField extends StatelessWidget {
  const _GradeNumField({
    required this.controller,
    required this.enabled,
    required this.max,
    required this.onChanged,
  });

  final TextEditingController controller;
  final bool enabled;
  final num max;
  final ValueChanged<String> onChanged;

  Color? _colorFor(String text) {
    final String cleaned = text.trim().replaceAll(',', '.');
    final num? v = cleaned.isEmpty ? null : num.tryParse(cleaned);
    if (v == null || !enabled) return null;
    if (v < max * 0.5) return const Color(0xFFBE123C); // rose-600 — échec
    if (v >= max * 0.7) return const Color(0xFF047857); // emerald-700
    return HelmPalette.graphite900;
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (BuildContext context, TextEditingValue value, _) {
        final Color? color = _colorFor(value.text);
        return TextField(
          controller: controller,
          enabled: enabled,
          keyboardType:
              const TextInputType.numberWithOptions(decimal: true, signed: false),
          inputFormatters: <TextInputFormatter>[
            FilteringTextInputFormatter.allow(RegExp(r'^\d{0,3}[.,]?\d{0,2}')),
          ],
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w900,
            color: color ?? HelmPalette.graphite700,
          ),
          decoration: InputDecoration(
            isDense: true,
            hintText: '—',
            hintStyle: const TextStyle(fontSize: 9, color: Color(0xFFCBD5E1)),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: const BorderSide(color: HelmPalette.blue500),
            ),
            filled: !enabled,
            fillColor: const Color(0xFFF8FAFC),
            contentPadding: const EdgeInsets.symmetric(horizontal: 3, vertical: 7),
          ),
          onChanged: onChanged,
        );
      },
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Helpers partagés de la fiche (miroir des helpers web GradingSheet).
// ─────────────────────────────────────────────────────────────────────────────

num? _numOrNull(dynamic v) {
  if (v == null) return null;
  if (v is num) return v;
  return num.tryParse('$v'.replaceAll(',', '.'));
}

/// 15 → « 15 » · 12.5 → « 12.5 » (saisie/affichage compact).
String _fmtIn(num v) => v % 1 == 0 ? v.toInt().toString() : v.toString();

/// toFixed(2) tronqué des zéros — miroir Number(n).toFixed(2).replace(/\.00$/,'').
String _fmt2(num v) {
  final String s = v.toStringAsFixed(2);
  if (s.endsWith('.00')) return s.substring(0, s.length - 3);
  if (s.endsWith('0')) return s.substring(0, s.length - 1);
  return s;
}

/// Valeur « Marks Obtainable » — 60 · 20 · 18 (entiers sans décimales).
String _fmtPlain(num v) => _fmtIn(v);

/// Rang avec suffixe français (miroir formatRang web).
String formatRang(int rank, String? gender) {
  if (rank <= 0) return '—';
  if (rank == 1) return gender == 'F' ? '1ère' : '1er';
  return '${rank}ème';
}

/// Suffixe ordinal anglais : 1st, 2nd, 3rd… (miroir formatOrdinalEn web).
String _ordinalEn(int n) {
  if (n <= 0) return '—';
  const List<String> suffixes = <String>['th', 'st', 'nd', 'rd'];
  final int v = n % 100;
  final int idx = (v - 20) % 10; // Dart % : toujours ≥ 0
  final String suffix = (idx >= 0 && idx < suffixes.length)
      ? suffixes[idx]
      : (v < suffixes.length ? suffixes[v] : suffixes[0]);
  return '$n$suffix';
}

/// Barème par défaut du type d'évaluation — piste EN (miroir
/// getMaxScoreForType / enComponentForCode web) : First & Second CA /20,
/// Examination /60, types inconnus /20.
num _maxScoreForType(String? code) {
  final String c = (code ?? '').toUpperCase().trim();
  if (c == 'FIRST_CA' || c == 'FCA') return 20;
  if (c == 'SECOND_CA' || c == 'SCA') return 20;
  if (c == 'EXAM' || c == 'EXAMINATION') return 60;
  return 20;
}

/// Rang par score/moyenne décroissante — ex æquo = même rang (miroir
/// enRankMap / secRankMap web). Appliqué aux lignes fournies.
Map<String, int> rankMapFor(List<_GradeStudent> rows, num? Function(_GradeStudent) scoreOf) {
  final List<MapEntry<String, num>> entries = <MapEntry<String, num>>[];
  for (final _GradeStudent st in rows) {
    final num? v = scoreOf(st);
    if (v != null) entries.add(MapEntry<String, num>(st.id, v));
  }
  entries
      .sort((MapEntry<String, num> a, MapEntry<String, num> b) => b.value.compareTo(a.value));
  final Map<String, int> out = <String, int>{};
  num? last;
  int lastRank = 0;
  for (int i = 0; i < entries.length; i++) {
    final num v = entries[i].value;
    final int rank = (last != null && v == last) ? lastRank : i + 1;
    out[entries[i].key] = rank;
    last = v;
    lastRank = rank;
  }
  return out;
}

// Ordres pédagogiques des matières (miroir PRIMAIRE_SUBJECT_ORDER /
// MATERNELLE_SUBJECT_ORDER web — le tri suit l'ordre officiel des programmes).
const List<String> kPrimaireSubjectOrder = <String>[
  'COMMUNICATION ORALE',
  'DICTEE', 'DICTÉE',
  "PRODUCTION D'ECRITS", "PRODUCTION D'ÉCRITS", 'EXPRESSION ECRITE', 'EXPRESSION ÉCRITE',
  'LECTURE', "COMPREHENSION DE L'ECRIT", "COMPRÉHENSION DE L'ÉCRIT",
  'MATHEMATIQUES', 'MATHÉMATIQUES', 'MATH',
  'EDUCATION SCIENTIFIQUE ET TECHNOLOGIQUE', 'ÉDUCATION SCIENTIFIQUE ET TECHNOLOGIQUE',
  'EDUCATION SOCIALE', 'ÉDUCATION SOCIALE',
  'EDUCATION ARTISTIQUE ARTS PLASTIQUES', 'ÉDUCATION ARTISTIQUE ARTS PLASTIQUES', 'EA PLASTIQUE',
  'EDUCATION ARTISTIQUE ARTS VIVANTS', 'ÉDUCATION ARTISTIQUE ARTS VIVANTS', 'EA VIVANT',
  'EDUCATION PHYSIQUE ET SPORTIVE', 'ÉDUCATION PHYSIQUE ET SPORTIVE', 'EPS',
];

const List<String> kMaternelleSubjectOrder = <String>[
  'EDUCATION POUR LA SANTE', 'ÉDUCATION POUR LA SANTÉ',
  "EDUCATION POUR LA SANTE ET L'ENVIRONNEMENT",
  'EDUCATION A DES REFLEXES DE SANTE', 'ÉDUCATION À DES RÉFLEXES DE SANTÉ',
  'EXPRESSION ORALE', 'LANGAGE', 'POESIE', 'CHANT', 'COMPTINE', 'CONTE',
  'EXPRESSION CORPORELLE',
  'EXPRESSION PLASTIQUE', 'DESSIN', 'PEINTURE', 'COLORIAGE',
  'EVEIL SCIENTIFIQUE', 'ÉVEIL SCIENTIFIQUE', 'EVEIL SCIENTIFIQUE ET TECHNOLOGIQUE',
  'PRE-LECTURE', 'PRÉ-LECTURE', 'PRELECTURE', 'PRÉLECTURE',
  'PRE-MATHEMATIQUE', 'PRÉ-MATHÉMATIQUE', 'PREMATHEMATIQUE', 'PRÉMATHÉMATIQUE',
  'PRE-ECRITURE', 'PRÉ-ÉCRITURE', 'PREECRITURE', 'PRÉÉCRITURE',
];

int _subjectOrderIndex(String? name, bool isMaternelle, bool isPrimaire) {
  final String upper = (name ?? '').toUpperCase().trim();
  final List<String> order = isMaternelle
      ? kMaternelleSubjectOrder
      : (isPrimaire ? kPrimaireSubjectOrder : const <String>[]);
  for (int i = 0; i < order.length; i++) {
    if (upper == order[i] || upper.contains(order[i])) return i;
  }
  return order.length;
}
