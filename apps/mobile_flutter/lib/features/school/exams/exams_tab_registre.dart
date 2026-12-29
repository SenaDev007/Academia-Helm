import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/auth/year_helpers.dart';
import '../../../core/api/api_client.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../../../shared/widgets/zoomable_table.dart';
import 'exams_repository.dart';
import 'exams_school_identity_header.dart';
import 'exams_scope.dart';
import 'exams_shared.dart';
import 'eps_subject.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Registre des notes » (LECTURE SEULE).
// ⭐ 2026-12-13 (EXAMS-B) — PARITÉ TOTALE avec le registre web
//    (apps/web-app/src/app/app/exams/registre/page.tsx + RegistreTable.tsx) :
//      · SÉLECTION DE CLASSE (auto-première) — inchangée ;
// ⭐ 2026-12-16 (AUDIT FINAL V) — fin des DERNIERS écarts vs web :
//      · « Vue par matière / Vue par élève » (registre/page.tsx:818-842) :
//        la vue par élève liste les MATIÈRES pour l'élève sélectionné, avec
//        pied de tableau (Total coefficients · Total notes coefficient ·
//        Moyenne générale), récap (Rang général · Moyenne générale · Moyenne
//        de la classe · Plus forte/faible) et rang général ex æquo ;
//      · Éditeur de COEFFICIENT (4e → Terminale, vue par matière) :
//        input 1..10 pas 0,5 + « Enregistrer » → PUT /subjects/:id (le web
//        lit TOUJOURS subject.coefficient — source alignée sur le web avec
//        repli class_subjects) ;
//      · SECTION IDENTITÉ ÉCOLE (SchoolIdentityHeader web, 2026-11-23) :
//        logo, nom, sigle, devise, localisation, téléphones, WhatsApp, email,
//        site web — résolu PAR NIVEAU (secondaire → profil « Identité école
//        secondaire » fusionné champ à champ) dans les 3 flux du registre.
//      · SÉLECTION DE CLASSE (auto-première) — inchangée ;
//      · SECONDAIRE — vue dédiée (miroir RegistreSecondaireView) : onglets
//        TRIMESTRE + sélecteur MATIÈRE, et le modèle de tableau à 2 lignes
//        d'en-tête — N° / Nom et prénom / INTERROGATION [IE1, IE2] /
//        Moyenne d'interrogation / DEVOIR SURVEILLÉ [DS1, DS2] /
//        Moyenne obtenue (6e-5e, sans coefficient) ou Moyenne + Coefficient
//        + Note coefficient (4e → Terminale) / Rang / Appréciation /
//        Signature du professeur. Formule officielle :
//          Moyenne d'interrogation = (IE1 + IE2) / 2
//          Moyenne = (Moy_interros + DS1 + DS2) / 3 — absents exclus
//          Note coefficient = Moyenne × Coefficient.
//        Évaluations ordonnées : Évaluation 1 (IE1) d'abord, puis 2…
//      · MATERNELLE / PRIMAIRE / EN — hiérarchie Trimestre → Type d'évaluation
//        (évaluations VALIDATED), puis la table du RegistreTable web :
//        N° / Nom et prénom / Sexe / une colonne par matière —
//        maternelle : code TS / S / PS ; primaire & EN : CM /18 | CP /2 |
//        Total — puis Total gén. / Moyenne / Rang / Seuil fixé /
//        Seuil atteint (Oui/Non) / Appréciation globale (maternelle),
//        + tableau RÉCAPITULATIF (effectif, ayant composé, seuil atteint,
//        % réussite, absents, malades — Garçons / Filles / Total).
//    Données : GET /institutional-exams/grades/evaluations?ids=… (batch)
//    via ExamsRepository.gradingSheetsRaw — aucune écriture : registre.
// ═══════════════════════════════════════════════════════════════════════════

class ExamsRegistreTab extends ConsumerStatefulWidget {
  const ExamsRegistreTab({super.key});

  @override
  ConsumerState<ExamsRegistreTab> createState() => _ExamsRegistreTabState();
}

class _ExamsRegistreTabState extends ConsumerState<ExamsRegistreTab> {
  ExamsRepository? _repo;
  bool _loading = true;
  String? _error;
  // ⭐ 2026-12-16 — échecs RÉELS distingués d'un vrai vide (miroir web).
  bool _classesFailed = false;
  bool _evalsLoading = false;
  String? _year;

  /// Portée du module (niveau sélectionné à l'ÉTAPE 1).
  ExamScope? get _scope => examScopeOf(ref);
  bool get _isEN => _scope?.isEN ?? false;
  bool get _isMaternelle => _scope?.isMaternelle ?? false;
  bool get _isSecondaire => _scope?.isSecondaire ?? false;

  List<Map<String, dynamic>> _classes = const <Map<String, dynamic>>[];
  List<ExamEvaluation> _validated = const <ExamEvaluation>[];
  /// Coefficient par matière (class_subjects — colonne Coefficient du
  /// registre secondaire 4e → Terminale).
  Map<String, num> _coefBySubject = <String, num>{};
  String? _classId;

  // ── Vue dédiée SECONDAIRE ──
  String? _regPeriodId;
  String? _regSubjectId;
  Map<String, List<Map<String, dynamic>>> _gradeCache = <String, List<Map<String, dynamic>>>{};
  bool _sheetLoading = false;
  String? _sheetError;

  // ⭐ 2026-12-16 (PARITÉ WEB — registre/page.tsx:599-600) — Deux types de
  //    visualisation : « matiere » (lignes = élèves, une matière) et « eleve »
  //    (lignes = matières, un élève, moyenne générale + rang général).
  String _secView = 'matiere';
  String? _secStudentId;
  // ⭐ Éditeur de coefficient (4e → Terminale, vue par matière — miroir web
  //    registre/page.tsx:779-802) : input 1..10 pas 0,5 + « Enregistrer » →
  //    PUT /subjects/:id. Le _coefSubjectId resynchronise le contrôleur quand
  //    la matière sélectionnée change.
  final TextEditingController _coefCtrl = TextEditingController();
  String _coefSubjectId = '';
  bool _coefSaving = false;

  // ── Détail MATERNELLE / PRIMAIRE / EN (lecture seule) ──
  String? _openGroupKey;
  List<ExamEvaluation> _openEvals = const <ExamEvaluation>[];
  List<_RegStudent> _openRows = const <_RegStudent>[];
  bool _openLoading = false;

  // Défilement horizontal synchronisé (en-tête collant + corps).
  final ScrollController _headCtrl = ScrollController();
  final ScrollController _bodyCtrl = ScrollController();
  final ScrollController _vCtrl = ScrollController();
  // ⭐ 2026-12-14 — barre de défilement visible de la PAGE secondaire
  //    (demande direction : « qu'on puisse voir la barre de scroll »).
  final ScrollController _pageCtrl = ScrollController();
  bool _syncingScroll = false;

  @override
  void initState() {
    super.initState();
    ref.listenManual<ExamScopeState>(examScopeProvider, (ExamScopeState? prev, ExamScopeState next) {
      if (prev?.scope?.levelId != next.scope?.levelId) _load();
    });
    _headCtrl.addListener(() => _syncScroll(_headCtrl, _bodyCtrl));
    _bodyCtrl.addListener(() => _syncScroll(_bodyCtrl, _headCtrl));
    _load();
  }

  @override
  void dispose() {
    _headCtrl.dispose();
    _bodyCtrl.dispose();
    _vCtrl.dispose();
    _pageCtrl.dispose();
    _coefCtrl.dispose();
    super.dispose();
  }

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
      _openGroupKey = null;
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
      _year = year;
      _repo ??= ExamsRepository(ref.read(apiClientProvider).dio);
      // ⭐ SCOPÉ niveau + piste — le registre d'un niveau ne montre QUE les
      //    notes validées de CE niveau (miroir web registre/page).
      //    ⭐ 2026-12-16 (PARITÉ WEB) — classes STRICTES + schoolLevelId en
      //    query + bypass cache : l'ancien appel avalait toute erreur HTTP
      //    (400 « School Level ID is required » comptes restreints, 403
      //    périmètre, timeout) → faux « Impossible de charger le registre —
      //    vérifiez la connexion » alors que la connexion était stable.
      List<Map<String, dynamic>>? freshClasses;
      List<ClassSubject> cs = const <ClassSubject>[];
      try {
        ApiClient.bypassCache = true;
        freshClasses =
            await _repo!.classesStrict(year, schoolLevelId: scope.levelId);
        cs = await _repo!.classSubjects(year);
      } finally {
        ApiClient.bypassCache = false;
      }
      if (!mounted) return;
      final bool classesFailed = freshClasses == null;
      // ⭐ Isolation stricte niveau + piste (miroir filterClassesForLevel web).
      final List<Map<String, dynamic>> levelClasses = classesFailed
          ? <Map<String, dynamic>>[]
          : filterClassesForLevel(
              freshClasses!,
              scope.levelId,
              scope.language,
            );
      sortClassesPedagogically(levelClasses, isEN: scope.isEN);
      final Map<String, num> coefs = <String, num>{};
      for (final ClassSubject csubj in cs) {
        if (csubj.subjectId.isNotEmpty) coefs[csubj.subjectId] = csubj.coefficient;
      }
      setState(() {
        _classes = levelClasses;
        _classesFailed = classesFailed;
        _coefBySubject = coefs;
        _regPeriodId = null;
        _regSubjectId = null;
        _openGroupKey = null;
        if ((_classId == null ||
                !_classes.any((Map<String, dynamic> c) => '${c['id']}' == _classId)) &&
            _classes.isNotEmpty) {
          _classId = '${_classes.first['id']}';
        }
        _loading = false;
      });
      // ⭐ 2026-12-16 (PARITÉ WEB STRICTE — registre/page.tsx:207-230) : les
      //    évaluations VALIDATED se chargent PAR CLASSE au changement de
      //    classe — plus « tout le niveau en 1 appel » (payload multi-Mo sans
      //    pagination côté backend → timeout 15 s → faux « vérifiez la
      //    connexion » ; c'est exactement ce que le web a corrigé par ses
      //    petits appels classId=).
      await _loadEvaluations();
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

  /// ⭐ 2026-12-16 (PARITÉ WEB — registre/page.tsx:214-222) : évaluations
  ///    VALIDATED de la classe SÉLECTIONNÉE uniquement (classId=, status=
  ///    VALIDATED, language= — PAS de schoolLevelId, le classId scope déjà) ;
  ///    strict : null = échec → message différencié, jamais un faux vide.
  Future<void> _loadEvaluations() async {
    final ExamScope? scope = _scope;
    final String? classId = _classId;
    final String? year = _year;
    if (_repo == null || scope == null || classId == null || classId.isEmpty) {
      return;
    }
    if (year == null || year.isEmpty) return;
    setState(() => _evalsLoading = true);
    List<ExamEvaluation>? fresh = null;
    try {
      ApiClient.bypassCache = true;
      fresh = await _repo!.evaluationsStrict(year,
          classId: classId,
          status: 'VALIDATED',
          language: scope.language);
    } finally {
      ApiClient.bypassCache = false;
    }
    if (!mounted) return;
    setState(() {
      _evalsLoading = false;
      if (fresh == null) {
        _error = 'Impossible de charger les évaluations — vérifiez la connexion puis réessayez.';
      } else {
        _validated = fresh;
        _error = null;
      }
    });
  }

  // ── Évaluations validées de la classe sélectionnée ──
  List<ExamEvaluation> get _classEvals =>
      _validated.where((ExamEvaluation e) => e.classId == _classId).toList();

  /// Trimestres présents dans les évaluations de la classe (triés par numéro).
  List<ExamEvaluation> get _regPeriods {
    final Map<String, ExamEvaluation> byPeriod = <String, ExamEvaluation>{};
    for (final ExamEvaluation e in _classEvals) {
      final String pid = e.periodId ?? '_no_period';
      byPeriod.putIfAbsent(pid, () => e);
    }
    final List<ExamEvaluation> out = byPeriod.values.toList()
      ..sort((ExamEvaluation a, ExamEvaluation b) {
        final int na = _intIn(a.periodName);
        final int nb = _intIn(b.periodName);
        if (na != nb) return na - nb;
        return (a.periodName ?? '').toLowerCase().compareTo((b.periodName ?? '').toLowerCase());
      });
    return out;
  }

  /// Matières présentes dans les évaluations de la classe (tri alphabétique
  /// — miroir subjects web du RegistreSecondaireView).
  List<ExamEvaluation> get _regSubjects {
    final Map<String, ExamEvaluation> bySubject = <String, ExamEvaluation>{};
    for (final ExamEvaluation e in _classEvals) {
      final String sid = e.subjectId ?? '';
      if (sid.isEmpty || bySubject.containsKey(sid)) continue;
      bySubject[sid] = e;
    }
    final List<ExamEvaluation> out = bySubject.values.toList()
      ..sort((ExamEvaluation a, ExamEvaluation b) => (a.subjectName ?? '')
          .toLowerCase()
          .compareTo((b.subjectName ?? '').toLowerCase()));
    return out;
  }

  /// Les 4 évaluations typées (INT1/INT2/DS1/DS2) de CHAQUE matière du
  /// trimestre — miroir typedEvalsBySubject web.
  Map<String, Map<String, ExamEvaluation>> _typedEvalsFor(String periodId) {
    final Map<String, Map<String, ExamEvaluation>> map =
        <String, Map<String, ExamEvaluation>>{};
    for (final ExamEvaluation ev in _classEvals) {
      final String sid = ev.subjectId ?? '';
      if (sid.isEmpty || (ev.periodId ?? '_no_period') != periodId) continue;
      final Map<String, ExamEvaluation> rec =
          map.putIfAbsent(sid, () => <String, ExamEvaluation>{});
      final String? key = secondaryNoteKey(ev.evaluationTypeCode, ev.evaluationTypeName);
      if (key != null && !rec.containsKey(key)) rec[key] = ev;
    }
    return map;
  }

  // ── Sélection classe / période / matière (vue secondaire) ──
  void _selectClass(String id) {
    setState(() {
      _classId = id;
      _regPeriodId = null;
      _regSubjectId = null;
      _openGroupKey = null;
      _openRows = const <_RegStudent>[];
    });
    // ⭐ 2026-12-16 (PARITÉ WEB) — les évaluations VALIDATED se rechargent
    //    pour la classe sélectionnée (1 requête classId= — page.tsx:207-230).
    _loadEvaluations();
  }

  void _selectPeriod(String pid) {
    setState(() {
      _regPeriodId = pid;
      _regSubjectId = null;
    });
    _loadSecondaryGrades();
  }

  void _selectSubject(String sid) => setState(() => _regSubjectId = sid);

  /// ⭐ Notes du trimestre : UN appel batché pour toutes les évaluations
  /// typées de toutes les matières (miroir getGradingSheetsBatch web).
  Future<void> _loadSecondaryGrades() async {
    final String pid = _regPeriodId ?? '';
    if (pid.isEmpty || _repo == null) return;
    final Map<String, Map<String, ExamEvaluation>> typed = _typedEvalsFor(pid);
    final List<String> ids = <String>[];
    typed.forEach((String _, Map<String, ExamEvaluation> rec) {
      rec.forEach((String __, ExamEvaluation ev) => ids.add(ev.id));
    });
    if (ids.isEmpty) {
      setState(() {
        _gradeCache = <String, List<Map<String, dynamic>>>{};
        _sheetLoading = false;
      });
      return;
    }
    setState(() => _sheetLoading = true);
    final Map<String, List<Map<String, dynamic>>>? raw =
        await _repo!.gradingSheetsRaw(ids);
    if (!mounted) return;
    setState(() {
      _gradeCache = raw ?? const <String, List<Map<String, dynamic>>>{};
      _sheetLoading = false;
      if (raw == null) {
        _sheetError = 'Impossible de charger les notes — vérifiez la connexion puis réessayez.';
      } else {
        _sheetError = null;
      }
    });
  }

  // ── Détail MATERNELLE / PRIMAIRE / EN ──
  /// Évaluations validées de la classe — groupées par période puis type.
  Map<String, List<ExamEvaluation>> get _groupedByPeriod {
    final Map<String, List<ExamEvaluation>> out = <String, List<ExamEvaluation>>{};
    for (final ExamEvaluation e in _classEvals) {
      final String key = e.periodId ?? '—';
      out.putIfAbsent(key, () => <ExamEvaluation>[]).add(e);
    }
    return out;
  }

  void _open(List<ExamEvaluation> evs) {
    final ExamEvaluation first = evs.first;
    final String key = '${first.periodId ?? ''}|${first.evaluationTypeId ?? ''}';
    _headCtrl.jumpTo(0);
    _bodyCtrl.jumpTo(0);
    setState(() {
      _openGroupKey = key;
      _openEvals = evs;
      _openRows = const <_RegStudent>[];
      _openLoading = true;
    });
    _loadDetailRows();
  }

  Future<void> _loadDetailRows() async {
    final List<String> ids =
        _openEvals.map((ExamEvaluation e) => e.id).where((String s) => s.isNotEmpty).toList();
    if (ids.isEmpty || _repo == null) {
      setState(() {
        _openRows = const <_RegStudent>[];
        _openLoading = false;
      });
      return;
    }
    final Map<String, List<Map<String, dynamic>>>? raw =
        await _repo!.gradingSheetsRaw(ids);
    if (!mounted) return;
    if (raw == null) {
      setState(() {
        _openRows = const <_RegStudent>[];
        _openLoading = false;
        _sheetError = 'Impossible de charger les notes — vérifiez la connexion puis réessayez.';
      });
      return;
    }
    final List<_RegStudent> rows = _buildRegStudents(_openEvals, raw);
    setState(() {
      _openRows = rows;
      _openLoading = false;
      _sheetError = null;
    });
  }

  /// Fusion des grilles batchées par élève × matière (miroir loadSheet web :
  /// première valeur non vide gagne en cas de doublon de session).
  List<_RegStudent> _buildRegStudents(
      List<ExamEvaluation> evals, Map<String, List<Map<String, dynamic>>> raw) {
    final Map<String, _RegStudent> byId = <String, _RegStudent>{};
    for (final ExamEvaluation ev in evals) {
      final String sid = ev.subjectId ?? '';
      if (sid.isEmpty) continue;
      for (final Map<String, dynamic> g in raw[ev.id] ?? const <Map<String, dynamic>>[]) {
        final String studentId = '${g['studentId'] ?? ''}';
        if (studentId.isEmpty) continue;
        final _RegStudent st = byId.putIfAbsent(
          studentId,
          () => _RegStudent(
            id: studentId,
            name: '${g['studentName'] ?? g['fullName'] ?? 'Élève'}',
            gender: g['gender']?.toString(),
            // ⭐ Santé & Sport : aptitude sportive ('APTE'|'INAPTE'|null).
            sportAptitude: g['sportAptitude']?.toString(),
          ),
        );
        final bool absent = g['isAbsent'] == true;
        final _RegCell incoming = _RegCell(
          score: _numOrNull(g['score']),
          cm: _numOrNull(g['cm']),
          cp: _numOrNull(g['cp']),
          qualitative: g['qualitativeCode']?.toString(),
          absent: absent,
          absenceType: '${g['absenceType'] ?? ''}'.isNotEmpty
              ? g['absenceType'].toString()
              : (absent ? 'ABSENT' : null),
        );
        final _RegCell? existing = st.cells[sid];
        if (existing == null || (!existing.hasValue && incoming.hasValue)) {
          st.cells[sid] = incoming;
        }
      }
    }
    final List<_RegStudent> rows = byId.values.toList()
      ..sort((_RegStudent a, _RegStudent b) =>
          a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    for (final _RegStudent st in rows) {
      for (final ExamEvaluation ev in evals) {
        st.cells.putIfAbsent(ev.subjectId ?? '', () => _RegCell());
      }
    }
    return rows;
  }

  // ── Matières du détail (ordre pédagogique du niveau — miroir
  //    sortedSubjects web) ──
  List<ExamEvaluation> get _openSubjects {
    final Map<String, ExamEvaluation> bySubject = <String, ExamEvaluation>{};
    for (final ExamEvaluation e in _openEvals) {
      final String sid = e.subjectId ?? '';
      if (sid.isEmpty || bySubject.containsKey(sid)) continue;
      bySubject[sid] = e;
    }
    final List<ExamEvaluation> out = bySubject.values.toList()
      ..sort((ExamEvaluation a, ExamEvaluation b) =>
          _subjectOrderIndex(a.subjectName, _isMaternelle, !_isMaternelle && !_isSecondaire)
              .compareTo(_subjectOrderIndex(b.subjectName, _isMaternelle, !_isMaternelle && !_isSecondaire)));
    return out;
  }

  // ═══════════════════════════════════════════════════════════════════════
  // BUILD
  // ═══════════════════════════════════════════════════════════════════════

  // ── ⭐ 2026-12-29 — Santé & Sport : EPS des élèves INAPTE (lecture seule) ──
  /// La matière de cette évaluation est l'EPS (isEpsSubject — code /
  /// abréviation / nom normalisé, eps_subject.dart).
  bool _isEpsEval(ExamEvaluation ev) => isEpsSubject(
      code: ev.subjectCode,
      name: ev.subjectName,
      abbreviation: ev.subjectAbbreviation);

  /// Row EPS d'un élève INAPTE : badge « INAPTE » rouge à la place de la
  /// note (tous formats) et notes exclues des totaux/moyennes (pattern
  /// isAbsent).
  bool _inapteEpsReg(_RegStudent st, ExamEvaluation ev) =>
      isSportInapte(st.sportAptitude) && _isEpsEval(ev);

  /// Matières effectivement notées d'un élève (EPS de l'élève INAPTE exclue).
  List<ExamEvaluation> _effSubjectsOf(_RegStudent st,
          List<ExamEvaluation> subjects) =>
      subjects.where((ExamEvaluation s) => !_inapteEpsReg(st, s)).toList();

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: const <Widget>[
          ShimmerBox(width: double.infinity, height: 44, radius: 14),
          SizedBox(height: 12),
          ShimmerBox(width: double.infinity, height: 200, radius: 16),
        ],
      );
    }
    if (_error != null && _classes.isEmpty) {
      // ⭐ 2026-12-16 — échec du chargement des classes (ou évaluations quand
      //    aucune classe n'est affichable) : panneau d'erreur honnête + Retry
      //    — jamais un faux vide ni un mensonge « vérifiez la connexion »
      //    déclenché par un 403/500 silencieux.
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[ErrorPanel(message: _error!, onRetry: _load)],
      );
    }
    if (_classesFailed && _classes.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[
          ErrorPanel(
            message: 'Impossible de charger le registre — vérifiez la connexion puis réessayez.',
            onRetry: _load,
          ),
        ],
      );
    }

    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: FilterRow(
            label: 'Classe',
            options: _classes,
            selectedId: _classId,
            idOf: (dynamic c) => '${(c as Map<String, dynamic>)['id']}',
            labelOf: (dynamic c) => classNameForScope(c as Map<String, dynamic>,
                isEN: _scope?.isEN ?? false),
            onSelect: _selectClass,
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: _isSecondaire
              ? _buildSecondaryView() // ⭐ vue dédiée (miroir web)
              : (_openGroupKey != null
                  ? _buildDetail()
                  : _buildHierarchy()),
        ),
      ],
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // VUE SECONDAIRE — RegistreSecondaireView web (une matière × un trimestre).
  // ═══════════════════════════════════════════════════════════════════════
  String get _selectedClassName {
    for (final Map<String, dynamic> c in _classes) {
      if ('${c['id']}' == (_classId ?? '')) return '${c['name']}';
    }
    return 'Classe';
  }

  /// 6e / 5e = 1er cycle « junior » (SANS coefficient) ; 4e → Terminale =
  /// « senior » (AVEC coefficient + note coefficient) — miroir
  /// isJuniorSecondaryClass web.
  bool get _isJunior {
    final RegExpMatch? m =
        RegExp(r'(\d+)').firstMatch(_selectedClassName.toUpperCase().trim());
    final String? d = m?.group(1);
    return d == '6' || d == '5';
  }

  List<ExamEvaluation> get _selectedPeriodEvals {
    final String pid = _regPeriodId ?? '';
    return _classEvals.where((ExamEvaluation e) => (e.periodId ?? '_no_period') == pid).toList();
  }

  Widget _buildSecondaryView() {
    final List<ExamEvaluation> periods = _regPeriods;
    // Auto-sélection trimestre / matière (garde-fou si la sélection disparaît).
    if (periods.isNotEmpty && (periods.any((ExamEvaluation p) => p.periodId == _regPeriodId) == false)) {
      _regPeriodId = periods.first.periodId;
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadSecondaryGrades());
    }
    final Map<String, Map<String, ExamEvaluation>> typed =
        _typedEvalsFor(_regPeriodId ?? '');
    // ⭐ 2026-12-16 (PARITÉ WEB STRICTE — registre/page.tsx:552-564,863-865) :
    //    le sélecteur liste TOUS les sujets vus dans les évaluations validées
    //    de la classe (plus de filtre « a au moins une éval typée »). Un sujet
    //    sans éval typée au trimestre choisi affiche le bandeau ambre web
    //    (page.tsx:972-980) au lieu de disparaître — c'était la cause exacte
    //    du « une seule évaluation/matière visible » sur certaines classes.
    final List<ExamEvaluation> subjects = _regSubjects;
    if (subjects.isNotEmpty && !subjects.any((ExamEvaluation s) => s.subjectId == _regSubjectId)) {
      _regSubjectId = subjects.first.subjectId;
    }
    ExamEvaluation? selectedSubject;
    for (final ExamEvaluation s in subjects) {
      if (s.subjectId == _regSubjectId) {
        selectedSubject = s;
        break;
      }
    }

    return RefreshIndicator(
      onRefresh: _load,
      // ⭐ 2026-12-14 — Scrollbar visible sur la page secondaire aussi.
      child: Scrollbar(
        controller: _pageCtrl,
        thumbVisibility: true,
        child: ListView(
          controller: _pageCtrl,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: <Widget>[
            // ── Onglets trimestre (miroir web) ──
          if (periods.isEmpty && _evalsLoading)
            // ⭐ 2026-12-16 — shimmer pendant le fetch par classe (miroir du
            //    chargement web) au lieu du faux « aucune note VALIDÉE ».
            const ShimmerBox(width: double.infinity, height: 220, radius: 12)
          else if (periods.isEmpty)
            const EmptyState(
              message:
                  'Aucune note VALIDÉE pour cette classe — validez des évaluations dans l\u2019onglet Validation.',
              icon: Icons.assignment_outlined,
            )
          else ...<Widget>[
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final ExamEvaluation p in periods)
                    _periodChip(p),
                ],
              ),
            ),
            const SizedBox(height: 10),

            // ── ⭐ 2026-12-16 (PARITÉ WEB) — SECTION IDENTITÉ ÉCOLE : « juste
            //    avant la section du tableau, toutes les informations de
            //    l'école » (exigence promoteur — registre/page.tsx:953-960,
            //    SchoolIdentityHeader.tsx) : logo, nom, sigle, devise,
            //    localisation, téléphones, WhatsApp, email, site web —
            //    identité du SECONDAIRE quand Paramètres → Identité en définit
            //    une. ──
            ExamSchoolIdentityHeader(
                levelCode: _scope?.levelCode ?? '', isEN: _isEN),

            // ── ⭐ 2026-12-16 (PARITÉ WEB — registre/page.tsx:818-842) —
            //    Deux types de visualisation : « Vue par matière » (lignes =
            //    élèves) et « Vue par élève » (lignes = matières, moyenne
            //    générale + rang général). ──
            _secViewToggle(),
            const SizedBox(height: 8),

            if (_secView == 'matiere')
              ..._secMatiereSection(typed, selectedSubject)
            else
              ..._secEleveSection(),
          ],
        ],
      ),
        ),
    );
  }

  // ── Toggle « Vue par matière / Vue par élève » (miroir web 818-842) ──
  Widget _secViewToggle() {
    Widget chip(String mode, String label, IconData icon) {
      final bool active = _secView == mode;
      return Material(
        color: active ? Colors.white : Colors.transparent,
        borderRadius: BorderRadius.circular(7),
        child: InkWell(
          onTap: () => setState(() => _secView = mode),
          borderRadius: BorderRadius.circular(7),
          child: Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                  color: active
                      ? const Color(0xFFBFDBFE)
                      : Colors.transparent),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(icon,
                    size: 13,
                    color: active
                        ? const Color(0xFF1D4ED8)
                        : const Color(0xFF64748B)),
                const SizedBox(width: 5),
                Text(label,
                    style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: active
                            ? const Color(0xFF1D4ED8)
                            : const Color(0xFF64748B))),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9), // slate-100
        borderRadius: BorderRadius.circular(9),
      ),
      child: Wrap(
        spacing: 2,
        children: <Widget>[
          chip('matiere', 'Vue par matière', Icons.menu_book_outlined),
          chip('eleve', 'Vue par élève', Icons.group_outlined),
        ],
      ),
    );
  }

  // ── Carte « titre du document » (miroir web 957-971) ──
  Widget _secDocumentTitle({
    required bool isEleve,
    required String name,
    required String periodName,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF1E293B), width: 2),
      ),
      child: Column(
        children: <Widget>[
          Text(
            'REGISTRE DES NOTES — $name',
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w900,
                color: Color(0xFF0F172A)),
          ),
          const SizedBox(height: 4),
          Text(
            'Vue par ${isEleve ? 'élève' : 'matière'} · '
            'Classe : $_selectedClassName · $periodName · '
            '${_isJunior ? '1er cycle (sans coefficient)' : 'Coefficient appliqué'}',
            textAlign: TextAlign.center,
            style: const TextStyle(
                fontSize: 10.5, color: HelmPalette.graphite500),
          ),
        ],
      ),
    );
  }

  // ── Éditeur de coefficient (4e → Terminale, vue par matière — miroir web
  //    registre/page.tsx:902-920) : input 1..10 pas 0,5 + « Enregistrer » →
  //    PUT /subjects/:id. ──
  Widget _coefEditor(ExamEvaluation subject) {
    final String subjId = subject.subjectId ?? '';
    final num serverCoef =
        subject.subjectCoefficient ?? _coefBySubject[subjId] ?? 1;
    // Resynchronisation quand la matière sélectionnée change (pas de setState
    // — simple synchronisation de contrôleur, miroir useEffect web).
    if (_coefSubjectId != subjId) {
      _coefSubjectId = subjId;
      _coefCtrl.text = _fmtPlain(serverCoef);
    }
    final num? parsed =
        num.tryParse(_coefCtrl.text.replaceAll(',', '.').trim());
    final bool canSave = !_coefSaving &&
        parsed != null &&
        parsed >= 1 &&
        parsed <= 10 &&
        parsed != serverCoef;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              'Coefficient de ${subject.subjectName ?? 'la matière'} :',
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: HelmPalette.graphite700),
            ),
          ),
          SizedBox(
            width: 64,
            child: TextField(
              controller: _coefCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 12, fontWeight: FontWeight.w800),
              decoration: const InputDecoration(
                isDense: true,
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                border: OutlineInputBorder(),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Material(
            color: canSave
                ? const Color(0xFFEFF6FF)
                : const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              onTap: canSave
                  ? () => _saveCoefficient(subject, parsed!)
                  : null,
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 8),
                child: Text(
                  _coefSaving ? '…' : 'Enregistrer',
                  style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: canSave
                          ? const Color(0xFF1D4ED8)
                          : const Color(0xFF94A3B8)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Enregistrement du coefficient — miroir saveCoefficient web
  /// (page.tsx:785-802) : PUT /subjects/:id puis rechargement des évaluations
  /// (onRefresh) pour refléter subject.coefficient à jour + toasts succès /
  /// erreur avec le message serveur exact.
  Future<void> _saveCoefficient(ExamEvaluation subject, num value) async {
    if (_repo == null) return;
    final num clamped = value.clamp(1, 10).toDouble();
    setState(() => _coefSaving = true);
    final String? err = await _repo!
        .updateSubjectCoefficient(subject.subjectId ?? '', clamped);
    if (!mounted) return;
    setState(() => _coefSaving = false);
    if (err == null) {
      _coefSubjectId = ''; // resync contrôleur depuis la donnée rechargée
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            'Coefficient enregistré — ${subject.subjectName ?? 'Matière'} · '
            'coefficient ${_fmtPlain(clamped)}'),
        backgroundColor: HelmPalette.emeraldDeep,
        behavior: SnackBarBehavior.floating,
      ));
      // Miroir onRefresh() web : les évaluations rechargées portent le
      // subject.coefficient mis à jour (tables + vue par élève).
      await _loadEvaluations();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const Text('Erreur d\u2019enregistrement du coefficient'),
        backgroundColor: HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  // ── SECTION VUE PAR MATIÈRE (lignes = élèves) ──
  List<Widget> _secMatiereSection(
      Map<String, Map<String, ExamEvaluation>> typed,
      ExamEvaluation? selectedSubject) {
    return <Widget>[
      // ── Sélecteur matière ──
      FilterRow(
        label: 'Matière',
        options: _regSubjects,
        selectedId: _regSubjectId,
        idOf: (dynamic s) => (s as ExamEvaluation).subjectId ?? '',
        labelOf: (dynamic s) => (s as ExamEvaluation).subjectName ?? 'Matière',
        onSelect: _selectSubject,
      ),
      const SizedBox(height: 6),
      _secDocumentTitle(
        isEleve: false,
        name: selectedSubject?.subjectName ?? 'Matière',
        periodName: selectedSubject?.periodName ?? 'Trimestre',
      ),
      const SizedBox(height: 10),

      // ── Tableau du registre (lecture seule) ──
      if (_sheetError != null)
        ErrorPanel(message: _sheetError!, onRetry: _loadSecondaryGrades)
      else if (_sheetLoading)
        const ShimmerBox(width: double.infinity, height: 220, radius: 12)
      else if (selectedSubject == null)
        const EmptyState(
          message: 'Aucune matière avec des notes validées pour ce trimestre.',
          icon: Icons.menu_book_outlined,
        )
      else if ((typed[selectedSubject.subjectId]?.isEmpty ?? true))
        // ⭐ 2026-12-16 (PARITÉ WEB — registre/page.tsx:972-980) :
        //    bandeau ambre au lieu de vider le sélecteur — le sujet reste
        //    sélectionnable et consultable pour les autres trimestres.
        Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFFFFBEB),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFFDE68A)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Icon(Icons.info_outline,
                  size: 16, color: Color(0xFFB45309)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Aucune note validée pour ${selectedSubject.subjectName ?? 'cette matière'} '
                  'au ${selectedSubject.periodName ?? 'trimestre sélectionné'}. Le registre se remplit '
                  'dès qu\'une Interrogation (1 ou 2) ou un Devoir surveillé (1 ou 2) '
                  'est validé pour cette matière.',
                  style: const TextStyle(
                      fontSize: 11.5, height: 1.5, color: Color(0xFF92400E)),
                ),
              ),
            ],
          ),
        )
      else ...<Widget>[
        // ⭐ 2026-12-16 (PARITÉ WEB — page.tsx:902) — éditeur de coefficient
        //    pour 4e → Terminale UNIQUEMENT (le 1er cycle 6e/5e n'a pas de
        //    coefficient).
        if (!_isJunior) _coefEditor(selectedSubject),
        _buildSecondaryTable(selectedSubject),
      ],
    ];
  }

  // ── SECTION VUE PAR ÉLÈVE (lignes = matières — miroir web 679-767) ──
  List<Widget> _secEleveSection() {
    final _SecEleveData? data = _eleveData();
    String periodName = 'Trimestre';
    for (final ExamEvaluation p in _regPeriods) {
      if (p.periodId == _regPeriodId) {
        periodName = p.periodName ?? 'Trimestre';
        break;
      }
    }
    return <Widget>[
      // ── Sélecteur élève (miroir web select « — Élève — » 867-873) ──
      if (data != null) ...<Widget>[
        FilterRow(
          label: 'Élève',
          options: data.students,
          selectedId: _secStudentId,
          idOf: (dynamic s) => (s as _SecRow).id,
          labelOf: (dynamic s) => (s as _SecRow).name,
          onSelect: (String id) => setState(() => _secStudentId = id),
        ),
        const SizedBox(height: 6),
      ],
      _secDocumentTitle(
        isEleve: true,
        name: data?.selected?.name ?? 'Élève',
        periodName: periodName,
      ),
      const SizedBox(height: 10),

      if (_sheetError != null)
        ErrorPanel(message: _sheetError!, onRetry: _loadSecondaryGrades)
      else if (_sheetLoading)
        const ShimmerBox(width: double.infinity, height: 220, radius: 12)
      else if (data == null)
        // Miroir web 981-990 : bandeau ambre du trimestre vide (vue par élève).
        Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFFFFBEB),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFFDE68A)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Icon(Icons.info_outline,
                  size: 16, color: Color(0xFFB45309)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Aucune note validée au $periodName. Le registre par élève '
                  'se remplit dès qu\u2019une Interrogation (1 ou 2) ou un Devoir '
                  'surveillé (1 ou 2) est validé pour une matière de la classe.',
                  style: const TextStyle(
                      fontSize: 11.5, height: 1.5, color: Color(0xFF92400E)),
                ),
              ),
            ],
          ),
        )
      else
        _buildSecondaryStudentTable(data),
    ];
  }

  // ── Données pré-calculées de la VUE PAR ÉLÈVE (miroir web 679-776) ──
  _SecEleveData? _eleveData() {
    final String pid = _regPeriodId ?? '';
    final Map<String, Map<String, ExamEvaluation>> typed =
        _typedEvalsFor(pid);
    // Matières du trimestre ayant AU MOINS une évaluation typée (miroir
    // subjectsWithNotes web 656-661).
    final List<ExamEvaluation> subjectsWithNotes = _regSubjects
        .where((ExamEvaluation s) =>
            (typed[s.subjectId ?? '']?.isNotEmpty ?? false))
        .toList();
    if (subjectsWithNotes.isEmpty) return null;
    final bool junior = _isJunior;
    final Map<String, ({List<_SecRow> perStudent, Map<String, int> rankMap})>
        models = <String,
            ({List<_SecRow> perStudent, Map<String, int> rankMap})>{};
    for (final ExamEvaluation s in subjectsWithNotes) {
      models[s.subjectId ?? ''] = _subjectModel(typed[s.subjectId ?? '']!, s);
    }
    // Élèves du trimestre = union des matières (miroir periodStudents web
    // 680-690), triés par nom.
    final Map<String, _SecRow> byId = <String, _SecRow>{};
    models.forEach((String _, ({List<_SecRow> perStudent, Map<String, int> rankMap}) m) {
      for (final _SecRow p in m.perStudent) {
        byId.putIfAbsent(p.id, () => p);
      }
    });
    final List<_SecRow> students = byId.values.toList()
      ..sort((_SecRow a, _SecRow b) =>
          a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    if (students.isEmpty) return null;
    // Auto-sélection de l'élève (miroir useEffect web 693-697).
    if (_secStudentId == null ||
        !students.any((_SecRow s) => s.id == _secStudentId)) {
      _secStudentId = students.first.id;
    }
    final String sid = _secStudentId!;
    _SecRow? selected;
    for (final _SecRow s in students) {
      if (s.id == sid) {
        selected = s;
        break;
      }
    }
    // Une ligne par matière pour l'élève sélectionné (miroir studentRows web
    // 733-750) + totaux du pied de tableau (studentTotals web 753-767).
    num sumCoef = 0, sumNoteCoef = 0, sumMoy = 0;
    int countMoy = 0;
    final List<_SecEleveRow> rows = <_SecEleveRow>[];
    for (final ExamEvaluation s in subjectsWithNotes) {
      final ({List<_SecRow> perStudent, Map<String, int> rankMap}) m =
          models[s.subjectId ?? '']!;
      final num coef =
          s.subjectCoefficient ?? _coefBySubject[s.subjectId ?? ''] ?? 1;
      _SecRow? p;
      for (final _SecRow x in m.perStudent) {
        if (x.id == sid) {
          p = x;
          break;
        }
      }
      final num? moyenne = p?.moyenne;
      final num? noteCoef =
          (!junior && moyenne != null) ? moyenne * coef : null;
      final int rang = p != null ? (m.rankMap[p.id] ?? 0) : 0;
      rows.add(_SecEleveRow(
          subject: s,
          row: p,
          moyInter: p?.moyInter,
          moyenne: moyenne,
          noteCoef: noteCoef,
          rang: rang,
          coef: coef));
      if (moyenne != null) {
        if (junior) {
          sumMoy += moyenne;
          countMoy++;
        } else {
          sumCoef += coef;
          sumNoteCoef += noteCoef ?? 0;
        }
      }
    }
    // Moyennes générales : 6e/5e = moyenne simple des matières ;
    // 4e → T = Σ(note coefficient) / Σ(coefficients) (miroir generalAverages
    // web 702-717) + rang général ex æquo (generalRankMap web 719-730).
    final Map<String, num?> genAvg = <String, num?>{};
    for (final _SecRow st in students) {
      num sc = 0, snc = 0, sm = 0;
      int cm = 0;
      for (final ExamEvaluation s in subjectsWithNotes) {
        final ({List<_SecRow> perStudent, Map<String, int> rankMap}) m =
            models[s.subjectId ?? '']!;
        _SecRow? p;
        for (final _SecRow x in m.perStudent) {
          if (x.id == st.id) {
            p = x;
            break;
          }
        }
        final num? moy = p?.moyenne;
        if (p == null || moy == null) continue;
        final num coef =
            s.subjectCoefficient ?? _coefBySubject[s.subjectId ?? ''] ?? 1;
        if (junior) {
          sm += moy;
          cm++;
        } else {
          sc += coef;
          snc += moy * coef;
        }
      }
      genAvg[st.id] = junior
          ? (cm > 0 ? sm / cm : null)
          : (sc > 0 ? snc / sc : null);
    }
    final List<MapEntry<String, num>> ranked = genAvg.entries
        .where((MapEntry<String, num?> e) => e.value != null)
        .map((MapEntry<String, num?> e) => MapEntry(e.key, e.value!))
        .toList()
      ..sort((MapEntry<String, num> a, MapEntry<String, num> b) =>
          b.value.compareTo(a.value));
    final Map<String, int> generalRank = <String, int>{};
    for (int i = 0; i < ranked.length; i++) {
      if (i > 0 && ranked[i].value == ranked[i - 1].value) {
        generalRank[ranked[i].key] = generalRank[ranked[i - 1].key]!;
      } else {
        generalRank[ranked[i].key] = i + 1;
      }
    }
    // Stats de classe (miroir generalValues/classGeneralAverage web 769-776).
    final List<num> genVals = ranked
        .map((MapEntry<String, num> e) => e.value)
        .toList();
    final num? classAvg = genVals.isNotEmpty
        ? genVals.fold<num>(0, (num a, num b) => a + b) / genVals.length
        : null;
    return _SecEleveData(
      students: students,
      rows: rows,
      selected: selected,
      totalCoef: junior ? null : sumCoef,
      totalNoteCoef: junior ? null : sumNoteCoef,
      moyenneGenerale: junior
          ? (countMoy > 0 ? sumMoy / countMoy : null)
          : (sumCoef > 0 ? sumNoteCoef / sumCoef : null),
      rangGeneral: generalRank[sid] ?? 0,
      classAverage: classAvg,
      best: genVals.isNotEmpty
          ? genVals.reduce((num a, num b) => a > b ? a : b)
          : null,
      worst: genVals.isNotEmpty
          ? genVals.reduce((num a, num b) => a < b ? a : b)
          : null,
    );
  }

  // ── Légende du registre secondaire (miroir web 1355-1367 — le Rang et la
  //    Moyenne générale dépendent de la vue : matière = moyenne obtenue dans
  //    la matière ; élève = moyenne générale de l'élève). ──
  String _secLegend(bool junior, bool isEleve) {
    final StringBuffer b = StringBuffer(
        'Légende — Registre des notes (Secondaire) · '
        '${isEleve ? 'vue par élève' : 'vue par matière'} · '
        'Moyenne d\u2019interrogation = (IE1 + IE2) / 2 · '
        'Moyenne = (Moyenne d\u2019interrogation + DS1 + DS2) / 3 (absents exclus)');
    if (!junior) {
      b.write(' · Note coefficient = Moyenne × Coefficient · '
          'Moyenne générale = Σ(notes coefficient) / Σ(coefficients)');
    }
    b.write(' · Rang = classement par moyenne '
        '${isEleve ? 'générale de l\u2019élève' : 'obtenue dans la matière'} '
        '(ex æquo gérés) · Appréciation : ≥16 Très Bien · 14-16 Bien · '
        '12-14 Assez Bien · 10-12 Passable · 8-10 Insuffisant · <8 Faible.');
    return b.toString();
  }

  // ── Carte récapitulative réutilisable (vue matière + vue élève) ──
  Widget _secCard(String label, String value, Color color) => Expanded(
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Column(
            children: <Widget>[
              Text(label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 8.5,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.4,
                      color: HelmPalette.graphite500)),
              const SizedBox(height: 4),
              Text(value,
                  style: TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w900, color: color)),
            ],
          ),
        ),
      );

  // ── TABLEAU VUE PAR ÉLÈVE — une ligne par matière (miroir web 1145-1295) :
  //    mêmes colonnes que la vue par matière (« Nom et prénom » devient
  //    « Matière »), + PIED de tableau (Total coefficients / Total notes
  //    coefficient / Moyenne générale) uniquement en vue par élève. ──
  Widget _buildSecondaryStudentTable(_SecEleveData data) {
    final bool junior = _isJunior;
    final double totalW = _kSNo + _kSName + _kSNote * 2 + _kSMoyInter +
        _kSNote * 2 +
        (junior ? _kSMoy : (_kSMoy + _kSCoef + _kSMoy)) +
        _kSRank + _kSAppr + _kSSign;
    // Largeur des 7 premières colonnes (N°, Matière, IE1, IE2, MoyInt, DS1,
    // DS2) — libellés de pied de tableau fusionnés dessus (colSpan=7 web).
    final double labelW = _kSNo + _kSName + _kSNote * 4 + _kSMoyInter;

    // En-tête 2 lignes — identique à la vue par matière, « Nom et prénom » →
    // « Matière » (miroir web 1007-1008).
    final List<Widget> headRow1 = <Widget>[
      _gcSpan(_kSNo, _headLabel('N°'), lastCol: false),
      _gcSpan(_kSName, _headLabel('Matière'), lastCol: false,
          align: Alignment.centerLeft),
      _gcSpan(_kSNote * 2, _headLabel('Interrogation'), lastCol: false,
          bottom: true, bg: const Color(0xFFEFF6FF)),
      _gcSpan(_kSMoyInter, _headLabel('Moyenne d\u2019interrogation', fontSize: 7.5),
          lastCol: false, bg: const Color(0xFFEFF6FF)),
      _gcSpan(_kSNote * 2, _headLabel('Devoir surveillé'), lastCol: false,
          bottom: true, bg: const Color(0xFFEEF2FF)),
      if (junior)
        _gcSpan(_kSMoy, _headLabel('Moyenne obtenue', fontSize: 7.5), lastCol: false,
            bg: const Color(0xFFDCFCE7))
      else ...<Widget>[
        _gcSpan(_kSMoy, _headLabel('Moyenne', fontSize: 8), lastCol: false,
            bg: const Color(0xFFDCFCE7)),
        _gcSpan(_kSCoef, _headLabel('Coefficient', fontSize: 7.5), lastCol: false,
            bg: const Color(0xFFFFFBEB)),
        _gcSpan(_kSMoy, _headLabel('Note coefficient', fontSize: 7.5), lastCol: false,
            bg: const Color(0xFFDCFCE7)),
      ],
      _gcSpan(_kSRank, _headLabel('Rang'), lastCol: false,
          bg: const Color(0xFFF5F3FF)),
      _gcSpan(_kSAppr, _headLabel('Appréciation', fontSize: 7.5), lastCol: false),
      _gcSpan(_kSSign, _headLabel('Signature du professeur', fontSize: 7.5),
          lastCol: true),
    ];
    final List<Widget> headRow2 = <Widget>[
      _gcSpan(_kSNo, const SizedBox(), lastCol: false, top: false),
      _gcSpan(_kSName, const SizedBox(), lastCol: false, top: false),
      _gc(_kSNote, _headLabel('IE1', fontSize: 8), lastCol: false, top: false,
          bg: kHeadBg2),
      _gc(_kSNote, _headLabel('IE2', fontSize: 8), lastCol: false, top: false,
          bg: kHeadBg2),
      _gcSpan(_kSMoyInter, const SizedBox(), lastCol: false, top: false,
          bg: const Color(0xFFEFF6FF)),
      _gc(_kSNote, _headLabel('DS1', fontSize: 8), lastCol: false, top: false,
          bg: kHeadBg2),
      _gc(_kSNote, _headLabel('DS2', fontSize: 8), lastCol: false, top: false,
          bg: kHeadBg2),
      if (junior)
        _gcSpan(_kSMoy, const SizedBox(), lastCol: false, top: false,
            bg: const Color(0xFFDCFCE7))
      else ...<Widget>[
        _gcSpan(_kSMoy, const SizedBox(), lastCol: false, top: false,
            bg: const Color(0xFFDCFCE7)),
        _gcSpan(_kSCoef, const SizedBox(), lastCol: false, top: false,
            bg: const Color(0xFFFFFBEB)),
        _gcSpan(_kSMoy, const SizedBox(), lastCol: false, top: false,
            bg: const Color(0xFFDCFCE7)),
      ],
      _gcSpan(_kSRank, const SizedBox(), lastCol: false, top: false,
          bg: const Color(0xFFF5F3FF)),
      _gcSpan(_kSAppr, const SizedBox(), lastCol: false, top: false),
      _gcSpan(_kSSign, const SizedBox(), lastCol: true, top: false),
    ];

    // Corps : une ligne par matière (miroir web studentRows.map 1146-1248).
    final List<Widget> body = <Widget>[];
    final List<_SecEleveRow> rows = data.rows;
    // Le pied de tableau suit immédiatement quand il y a des lignes — la
    // dernière ligne du corps ne trace PAS sa bordure basse (le haut du pied
    // continue la grille — sinon double trait), et la DERNIÈRE ligne du pied
    // ferme le tableau (bottom: true).
    final bool hasFooter = rows.isNotEmpty;
    for (int r = 0; r < rows.length; r++) {
      final _SecEleveRow row = rows[r];
      final bool lastRow = r == rows.length - 1;
      final bool bottom = lastRow && !hasFooter;
      final num? moyenne = row.moyenne;
      final String appreciation = _appreciationSecondaire(moyenne);
      final _SecRow? st = row.row;
      // ⭐ Santé & Sport : ligne EPS d'un élève INAPTE (vue par élève) —
      //    badge « INAPTE » rouge à la place des notes/moyennes (la ligne
      //    matière peut n'avoir aucune donnée : row null → selected).
      final bool epsInapte = _isEpsEval(row.subject) &&
          isSportInapte(st?.sportAptitude ?? data.selected?.sportAptitude);
      // Teinte de ligne (miroir secondaryRowPresence web 1148-1155).
      final Color? tint = st != null ? _secRowTint(st) : null;
      final String? presence = st?.presence;
      body.add(_grow(<Widget>[
        _gc(_kSNo, Text('${r + 1}',
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
            lastCol: false, bottom: bottom, bg: tint ?? Colors.white),
        _gc(_kSName,
            Row(children: <Widget>[
              Flexible(
                child: Text(row.subject.subjectName ?? 'Matière',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: HelmPalette.graphite900)),
              ),
              if (presence == 'SICK' || presence == 'ABSENT') ...<Widget>[
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(
                    color: presence == 'SICK'
                        ? const Color(0xFFEDE9FE)
                        : const Color(0xFFFFE4E6),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(presence == 'SICK' ? 'MALADE' : 'ABSENT',
                      style: TextStyle(
                          fontSize: 7,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.4,
                          color: presence == 'SICK'
                              ? const Color(0xFF6D28D9)
                              : const Color(0xFF9F1239))),
                ),
              ],
            ]),
            lastCol: false, bottom: bottom, align: Alignment.centerLeft,
            bg: tint ?? Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3)),
        epsInapte
            ? _secInapteCell(_kSNote, bottom: bottom, lastCol: false)
            : _secNoteCellN(st?.notes['INT1'], _kSNote,
                lastCol: false, bottom: bottom),
        epsInapte
            ? _secInapteCell(_kSNote, bottom: bottom, lastCol: false)
            : _secNoteCellN(st?.notes['INT2'], _kSNote,
                lastCol: false, bottom: bottom),
        _gc(_kSMoyInter,
            Text(epsInapte
                ? 'INAPTE'
                : (row.moyInter != null ? _fmt2(row.moyInter!) : '—'),
            style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w900,
                color: epsInapte
                    ? HelmPalette.crimson600
                    : const Color(0xFF1D4ED8))),
            lastCol: false, bottom: bottom, bg: const Color(0xFFEFF6FF)),
        epsInapte
            ? _secInapteCell(_kSNote, bottom: bottom, lastCol: false)
            : _secNoteCellN(st?.notes['DS1'], _kSNote,
                lastCol: false, bottom: bottom),
        epsInapte
            ? _secInapteCell(_kSNote, bottom: bottom, lastCol: false)
            : _secNoteCellN(st?.notes['DS2'], _kSNote,
                lastCol: false, bottom: bottom),
        if (junior)
          _gc(_kSMoy,
              Text(epsInapte
                  ? 'INAPTE'
                  : (moyenne != null ? _fmt2(moyenne) : '—'),
              style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  color: epsInapte
                      ? HelmPalette.crimson600
                      : moyenne != null && moyenne >= 10
                          ? const Color(0xFF047857)
                          : const Color(0xFFBE123C))),
              lastCol: false, bottom: bottom, bg: const Color(0xFFDCFCE7))
        else ...<Widget>[
          _gc(_kSMoy,
              Text(epsInapte
                  ? 'INAPTE'
                  : (moyenne != null ? _fmt2(moyenne) : '—'),
              style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  color: epsInapte
                      ? HelmPalette.crimson600
                      : moyenne != null && moyenne >= 10
                          ? const Color(0xFF047857)
                          : const Color(0xFFBE123C))),
              lastCol: false, bottom: bottom, bg: const Color(0xFFDCFCE7)),
          _gc(_kSCoef, Text(_fmtPlain(row.coef),
              style: const TextStyle(
                  fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFFB45309))),
              lastCol: false, bottom: bottom, bg: const Color(0xFFFFFBEB)),
          _gc(_kSMoy,
              Text(epsInapte
                  ? 'INAPTE'
                  : (row.noteCoef != null ? _fmt2(row.noteCoef!) : '—'),
              style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  color: epsInapte
                      ? HelmPalette.crimson600
                      : row.noteCoef != null && row.noteCoef! >= 10
                          ? const Color(0xFF047857)
                          : const Color(0xFFBE123C))),
              lastCol: false, bottom: bottom, bg: const Color(0xFFDCFCE7)),
        ],
        // Rang de l'élève DANS la matière (genre de l'élève sélectionné —
        // miroir web 1234-1237).
        _gc(_kSRank, Text(row.rang > 0 ? formatRang(row.rang, data.selected?.gender) : '—',
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF334155))),
            lastCol: false, bottom: bottom, bg: const Color(0xFFF5F3FF)),
        _gc(_kSAppr, Text(appreciation,
            style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: _appreciationColor(appreciation))),
            lastCol: false, bottom: bottom),
        _gc(_kSSign, const SizedBox(), lastCol: true, bottom: bottom),
      ], height: 34));
    }

    // Pied de tableau (vue par élève UNIQUEMENT — miroir tfoot web 1266-1295) :
    // Total des coefficients / Total des notes coefficient (4e → Terminale),
    // puis Moyenne générale.
    if (rows.isNotEmpty) {
      if (!junior) {
        body.add(_grow(<Widget>[
          _gcSpan(labelW,
              _headLabel('Total des coefficients'), lastCol: false,
              align: Alignment.centerRight, bg: const Color(0xFFF1F5F9)),
          _gcSpan(_kSMoy, const SizedBox(), lastCol: false,
              bg: const Color(0xFFF1F5F9)),
          _gcSpan(_kSCoef, Text(_fmtPlain(data.totalCoef ?? 0),
              style: const TextStyle(
                  fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFFB45309))),
              lastCol: false, bg: const Color(0xFFF1F5F9)),
          _gcSpan(_kSMoy + _kSRank + _kSAppr + _kSSign, const SizedBox(),
              lastCol: true, bg: const Color(0xFFF1F5F9)),
        ], height: 30));
        body.add(_grow(<Widget>[
          _gcSpan(labelW,
              _headLabel('Total des notes coefficient'), lastCol: false,
              align: Alignment.centerRight, bg: const Color(0xFFF1F5F9)),
          _gcSpan(_kSMoy + _kSCoef, const SizedBox(), lastCol: false,
              bg: const Color(0xFFF1F5F9)),
          _gcSpan(_kSMoy, Text(data.totalNoteCoef != null ? _fmt2(data.totalNoteCoef!) : '—',
              style: const TextStyle(
                  fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF047857))),
              lastCol: false, bg: const Color(0xFFF1F5F9)),
          _gcSpan(_kSRank + _kSAppr + _kSSign, const SizedBox(),
              lastCol: true, bg: const Color(0xFFF1F5F9)),
        ], height: 30));
      }
      body.add(_grow(<Widget>[
        _gcSpan(labelW,
            _headLabel('Moyenne générale'), lastCol: false,
            align: Alignment.centerRight, bg: const Color(0xFFE2E8F0),
            bottom: true),
        _gcSpan(_kSMoy, Text(
            data.moyenneGenerale != null ? _fmt2(data.moyenneGenerale!) : '—',
            style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w900,
                color: data.moyenneGenerale != null && data.moyenneGenerale! >= 10
                    ? const Color(0xFF047857)
                    : const Color(0xFFBE123C))),
            lastCol: false, bg: const Color(0xFFE2E8F0), bottom: true),
        _gcSpan(junior
                ? (_kSRank + _kSAppr + _kSSign)
                : (_kSCoef + _kSRank + _kSAppr + _kSSign),
            const SizedBox(), lastCol: true, bg: const Color(0xFFE2E8F0),
            bottom: true),
      ], height: 30));
    }

    // Récapitulatif vue par élève (miroir web 1321-1352) : Rang général /
    // Moyenne générale / Moyenne de la classe / Plus forte / plus faible.
    final Widget recap = Row(
      children: <Widget>[
        _secCard(
            'Rang général',
            data.rangGeneral > 0 ? formatRang(data.rangGeneral, data.selected?.gender) : '—',
            const Color(0xFF6D28D9)),
        const SizedBox(width: 6),
        _secCard(
            'Moyenne générale',
            data.moyenneGenerale != null
                ? '${_fmt2(data.moyenneGenerale!)}/20'
                : '—',
            data.moyenneGenerale != null && data.moyenneGenerale! >= 10
                ? const Color(0xFF047857)
                : const Color(0xFFBE123C)),
        const SizedBox(width: 6),
        _secCard('Moyenne de la classe',
            data.classAverage != null ? '${_fmt2(data.classAverage!)}/20' : '—',
            const Color(0xFF1D4ED8)),
        const SizedBox(width: 6),
        _secCard('Plus forte / plus faible',
            data.best != null ? '${_fmt2(data.best!)} / ${_fmt2(data.worst!)}' : '—',
            HelmPalette.graphite900),
      ],
    );

    return Column(
      children: <Widget>[
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFFEFF6FF),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFBFDBFE)),
          ),
          child: const Row(
            children: <Widget>[
              Icon(Icons.lock, size: 13, color: Color(0xFF1D4ED8)),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Registre des notes validées — lecture seule',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF1E40AF)),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 420,
          child: _sheetScroll(totalW, <Widget>[
            _grow(headRow1, height: 28),
            _grow(headRow2, height: 24),
          ], body),
        ),
        const SizedBox(height: 10),
        recap,
        const SizedBox(height: 10),
        Text(
          _secLegend(junior, true),
          style: const TextStyle(
              fontSize: 10, color: HelmPalette.graphite500, height: 1.5),
        ),
      ],
    );
  }

  Widget _periodChip(ExamEvaluation p) {
    final bool active = p.periodId == _regPeriodId;
    return Material(
      color: active ? HelmPalette.navySite : const Color(0xFFF1F5F9),
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: () => _selectPeriod(p.periodId ?? ''),
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Text(
            p.periodName ?? 'Période',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              color: active ? Colors.white : HelmPalette.graphite700,
            ),
          ),
        ),
      ),
    );
  }

  // ── Modèle d'une matière : notes + moyennes + rangs (miroir
  //    computeSubjectModel web) ──
  ({List<_SecRow> perStudent, Map<String, int> rankMap}) _subjectModel(
      Map<String, ExamEvaluation> rec,
      ExamEvaluation subject) {
    // ⭐ Santé & Sport : si la matière est l'EPS, les élèves INAPTE sont
    //    exclus des notes/moyennes/rangs (pattern isAbsent).
    final bool epsLocked = _isEpsEval(subject);
    final Map<String, _SecRow> byId = <String, _SecRow>{};
    rec.forEach((String key, ExamEvaluation ev) {
      for (final Map<String, dynamic> g
          in _gradeCache[ev.id] ?? const <Map<String, dynamic>>[]) {
        final String studentId = '${g['studentId'] ?? ''}';
        if (studentId.isEmpty) continue;
        final _SecRow row = byId.putIfAbsent(
          studentId,
          () => _SecRow(
            id: studentId,
            name: '${g['studentName'] ?? 'Élève'}',
            gender: g['gender']?.toString(),
          ),
        );
        if (row.sportAptitude == null) {
          // ⭐ Santé & Sport : aptitude sportive ('APTE'|'INAPTE'|null).
          row.sportAptitude = g['sportAptitude']?.toString();
        }
        // ⭐ Santé & Sport : EPS d'un élève INAPTE — notes ignorées (moyenne
        //    null → hors rang / hors moyennes, badge « INAPTE » au rendu).
        if (epsLocked && isSportInapte(row.sportAptitude)) continue;
        final bool absent = g['isAbsent'] == true;
        row.notes[key] = (
          score: _numOrNull(g['score']),
          absent: absent,
          absenceType: '${g['absenceType'] ?? ''}'.isNotEmpty
              ? g['absenceType'].toString()
              : (absent ? 'ABSENT' : null),
        );
      }
    });
    final List<_SecRow> perStudent = byId.values.toList()
      ..sort((_SecRow a, _SecRow b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    for (final _SecRow row in perStudent) {
      List<num> presentValues(List<String> keys) {
        final List<num> vals = <num>[];
        for (final String k in keys) {
          final ({num? score, bool absent, String? absenceType})? n = row.notes[k];
          if (n != null && !n.absent && n.score != null) vals.add(n.score!);
        }
        return vals;
      }

      final List<num> interVals = presentValues(<String>['INT1', 'INT2']);
      final List<num> dsVals = presentValues(<String>['DS1', 'DS2']);
      num? moyInter;
      if (interVals.isNotEmpty) {
        num s = 0;
        for (final num v in interVals) {
          s += v;
        }
        moyInter = s / interVals.length;
      }
      row.moyInter = moyInter;
      // Formule officielle : (Moy_interros + DS1 + DS2) / 3 — chaque partie
      // disponible compte pour 1 (élève absent à une évaluation exclu).
      final List<num> parts = <num>[];
      if (moyInter != null) parts.add(moyInter);
      parts.addAll(dsVals);
      if (parts.isNotEmpty) {
        num s = 0;
        for (final num v in parts) {
          s += v;
        }
        row.moyenne = s / parts.length;
      } else {
        row.moyenne = null;
      }
    }
    // Rang dense par moyenne obtenue (ex æquo gérés — miroir web).
    final Map<String, int> rankMap = <String, int>{};
    final List<_SecRow> ranked = perStudent
        .where((_SecRow p) => p.moyenne != null)
        .toList()
      ..sort((_SecRow a, _SecRow b) => b.moyenne!.compareTo(a.moyenne!));
    for (int i = 0; i < ranked.length; i++) {
      if (i > 0 && ranked[i].moyenne == ranked[i - 1].moyenne) {
        rankMap[ranked[i].id] = rankMap[ranked[i - 1].id]!;
      } else {
        rankMap[ranked[i].id] = i + 1;
      }
    }
    return (perStudent: perStudent, rankMap: rankMap);
  }

  static const double _kSNo = 34;
  static const double _kSName = 170;
  static const double _kSNote = 56;
  static const double _kSMoyInter = 66;
  static const double _kSMoy = 64;
  static const double _kSCoef = 56;
  static const double _kSRank = 46;
  static const double _kSAppr = 92;
  static const double _kSSign = 110;

  // ── En-tête de grille local (registre) — mêmes règles que la saisie ──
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

  Widget _gcSpan(
    double w,
    Widget child, {
    required bool lastCol,
    bool top = true,
    bool bottom = false,
    Color bg = Colors.white,
    Alignment align = Alignment.center,
  }) =>
      _gc(w, child, lastCol: lastCol, top: top, bottom: bottom, bg: bg, align: align);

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

  Widget _headLabel(String text, {double fontSize = 8.5}) {
    return Text(
      text.toUpperCase(),
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: fontSize,
        fontWeight: FontWeight.w900,
        letterSpacing: 0.3,
        color: const Color(0xFF334155),
      ),
    );
  }

  Widget _sheetScroll(double totalW, List<Widget> headRows, List<Widget> bodyRows) {
    // ⭐ PINCH-TO-ZOOM local du registre (ZoomableTable).
    return ZoomableTable(
      child: Column(
      children: <Widget>[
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

  Widget _buildSecondaryTable(ExamEvaluation subject) {
    final Map<String, Map<String, ExamEvaluation>> typed =
        _typedEvalsFor(_regPeriodId ?? '');
    final Map<String, ExamEvaluation> rec =
        typed[subject.subjectId ?? ''] ?? const <String, ExamEvaluation>{};
    final ({List<_SecRow> perStudent, Map<String, int> rankMap}) model =
        _subjectModel(rec, subject);
    // ⭐ 2026-12-16 (PARITÉ WEB — registre/page.tsx:540-546,779-783) : le
    //    coefficient affiché = subject.coefficient de l'évaluation (le web lit
    //    TOUJOURS la matière embarquée, jamais class_subjects) — repli
    //    class_subjects puis 1 si absent du payload.
    final num coef = subject.subjectCoefficient ??
        _coefBySubject[subject.subjectId ?? ''] ??
        1;
    final bool junior = _isJunior;

    final double totalW = _kSNo + _kSName + _kSNote * 2 + _kSMoyInter +
        _kSNote * 2 +
        (junior ? _kSMoy : (_kSMoy + _kSCoef + _kSMoy)) +
        _kSRank + _kSAppr + _kSSign;

    // ── En-tête 2 lignes (miroir thead web :1006-1031) — évaluations
    //    ORDONNÉES : IE1 puis IE2 (Interrogation), DS1 puis DS2 (Devoir
    //    surveillé). ──
    final List<Widget> headRow1 = <Widget>[
      _gcSpan(_kSNo, _headLabel('N°'), lastCol: false),
      _gcSpan(_kSName, _headLabel('Nom et prénom'), lastCol: false,
          align: Alignment.centerLeft),
      _gcSpan(_kSNote * 2, _headLabel('Interrogation'), lastCol: false,
          bottom: true, bg: const Color(0xFFEFF6FF)),
      _gcSpan(_kSMoyInter, _headLabel('Moyenne d\u2019interrogation', fontSize: 7.5),
          lastCol: false, bg: const Color(0xFFEFF6FF)),
      _gcSpan(_kSNote * 2, _headLabel('Devoir surveillé'), lastCol: false,
          bottom: true, bg: const Color(0xFFEEF2FF)),
      if (junior)
        _gcSpan(_kSMoy, _headLabel('Moyenne obtenue', fontSize: 7.5), lastCol: false,
            bg: const Color(0xFFDCFCE7))
      else ...<Widget>[
        _gcSpan(_kSMoy, _headLabel('Moyenne', fontSize: 8), lastCol: false,
            bg: const Color(0xFFDCFCE7)),
        _gcSpan(_kSCoef, _headLabel('Coefficient', fontSize: 7.5), lastCol: false,
            bg: const Color(0xFFFFFBEB)),
        _gcSpan(_kSMoy, _headLabel('Note coefficient', fontSize: 7.5), lastCol: false,
            bg: const Color(0xFFDCFCE7)),
      ],
      _gcSpan(_kSRank, _headLabel('Rang'), lastCol: false,
          bg: const Color(0xFFF5F3FF)),
      _gcSpan(_kSAppr, _headLabel('Appréciation', fontSize: 7.5), lastCol: false),
      _gcSpan(_kSSign, _headLabel('Signature du professeur', fontSize: 7.5),
          lastCol: true),
    ];
    final List<Widget> headRow2 = <Widget>[
      _gcSpan(_kSNo, const SizedBox(), lastCol: false, top: false),
      _gcSpan(_kSName, const SizedBox(), lastCol: false, top: false),
      _gc(_kSNote, _headLabel('IE1', fontSize: 8), lastCol: false, top: false,
          bg: kHeadBg2),
      _gc(_kSNote, _headLabel('IE2', fontSize: 8), lastCol: false, top: false,
          bg: kHeadBg2),
      _gcSpan(_kSMoyInter, const SizedBox(), lastCol: false, top: false,
          bg: const Color(0xFFEFF6FF)),
      _gc(_kSNote, _headLabel('DS1', fontSize: 8), lastCol: false, top: false,
          bg: kHeadBg2),
      _gc(_kSNote, _headLabel('DS2', fontSize: 8), lastCol: false, top: false,
          bg: kHeadBg2),
      if (junior)
        _gcSpan(_kSMoy, const SizedBox(), lastCol: false, top: false,
            bg: const Color(0xFFDCFCE7))
      else ...<Widget>[
        _gcSpan(_kSMoy, const SizedBox(), lastCol: false, top: false,
            bg: const Color(0xFFDCFCE7)),
        _gcSpan(_kSCoef, const SizedBox(), lastCol: false, top: false,
            bg: const Color(0xFFFFFBEB)),
        _gcSpan(_kSMoy, const SizedBox(), lastCol: false, top: false,
            bg: const Color(0xFFDCFCE7)),
      ],
      _gcSpan(_kSRank, const SizedBox(), lastCol: false, top: false,
          bg: const Color(0xFFF5F3FF)),
      _gcSpan(_kSAppr, const SizedBox(), lastCol: false, top: false),
      _gcSpan(_kSSign, const SizedBox(), lastCol: true, top: false),
    ];

    final List<Widget> body = <Widget>[];
    final List<_SecRow> students = model.perStudent;
    for (int r = 0; r < students.length; r++) {
      final _SecRow st = students[r];
      final bool lastRow = r == students.length - 1;
      final num? moyenne = st.moyenne;
      final num? noteCoef = !junior && moyenne != null ? moyenne * coef : null;
      final int rank = model.rankMap[st.id] ?? 0;
      final String appreciation = _appreciationSecondaire(moyenne);
      // ⭐ Santé & Sport : EPS d'un élève INAPTE — badge « INAPTE » rouge à
      //    la place des notes, moyenne/moyenne d'interros exclues (null).
      final bool epsInapte =
          _isEpsEval(subject) && isSportInapte(st.sportAptitude);
      // Teinte de ligne (miroir secondaryRowPresence web) : violet malade
      // partout, rouge absent partout.
      final Color? tint = _secRowTint(st);
      body.add(_grow(<Widget>[
        _gc(_kSNo, Text('${r + 1}',
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
            lastCol: false, bottom: lastRow, bg: tint ?? Colors.white),
        _gc(_kSName,
            Row(children: <Widget>[
              Flexible(
                child: Text(st.name, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: HelmPalette.graphite900)),
              ),
              if (st.presence == 'SICK' || st.presence == 'ABSENT') ...<Widget>[
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(
                    color: st.presence == 'SICK'
                        ? const Color(0xFFEDE9FE)
                        : const Color(0xFFFFE4E6),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(st.presence == 'SICK' ? 'MALADE' : 'ABSENT',
                      style: TextStyle(
                          fontSize: 7,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.4,
                          color: st.presence == 'SICK'
                              ? const Color(0xFF6D28D9)
                              : const Color(0xFF9F1239))),
                ),
              ],
            ]),
            lastCol: false, bottom: lastRow, align: Alignment.centerLeft,
            bg: tint ?? Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3)),
        epsInapte
            ? _secInapteCell(_kSNote, bottom: lastRow, lastCol: false)
            : _secNoteCell(st, 'INT1', _kSNote, lastCol: false, bottom: lastRow),
        epsInapte
            ? _secInapteCell(_kSNote, bottom: lastRow, lastCol: false)
            : _secNoteCell(st, 'INT2', _kSNote, lastCol: false, bottom: lastRow),
        _gc(_kSMoyInter,
            Text(epsInapte
                ? 'INAPTE'
                : (st.moyInter != null ? _fmt2(st.moyInter!) : '—'),
            style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w900,
                color: epsInapte
                    ? HelmPalette.crimson600
                    : const Color(0xFF1D4ED8))),
            lastCol: false, bottom: lastRow, bg: const Color(0xFFEFF6FF)),
        epsInapte
            ? _secInapteCell(_kSNote, bottom: lastRow, lastCol: false)
            : _secNoteCell(st, 'DS1', _kSNote, lastCol: false, bottom: lastRow),
        epsInapte
            ? _secInapteCell(_kSNote, bottom: lastRow, lastCol: false)
            : _secNoteCell(st, 'DS2', _kSNote, lastCol: false, bottom: lastRow),
        if (junior)
          _gc(_kSMoy,
              Text(epsInapte
                  ? 'INAPTE'
                  : (moyenne != null ? _fmt2(moyenne) : '—'),
              style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  color: epsInapte
                      ? HelmPalette.crimson600
                      : moyenne != null && moyenne >= 10
                          ? const Color(0xFF047857)
                          : const Color(0xFFBE123C))),
              lastCol: false, bottom: lastRow, bg: const Color(0xFFDCFCE7))
        else ...<Widget>[
          _gc(_kSMoy,
              Text(epsInapte
                  ? 'INAPTE'
                  : (moyenne != null ? _fmt2(moyenne) : '—'),
              style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  color: epsInapte
                      ? HelmPalette.crimson600
                      : moyenne != null && moyenne >= 10
                          ? const Color(0xFF047857)
                          : const Color(0xFFBE123C))),
              lastCol: false, bottom: lastRow, bg: const Color(0xFFDCFCE7)),
          _gc(_kSCoef, Text(_fmtPlain(coef),
              style: const TextStyle(
                  fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFFB45309))),
              lastCol: false, bottom: lastRow, bg: const Color(0xFFFFFBEB)),
          _gc(_kSMoy,
              Text(epsInapte
                  ? 'INAPTE'
                  : (noteCoef != null ? _fmt2(noteCoef) : '—'),
              style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  color: epsInapte
                      ? HelmPalette.crimson600
                      : noteCoef != null && noteCoef >= 10
                          ? const Color(0xFF047857)
                          : const Color(0xFFBE123C))),
              lastCol: false, bottom: lastRow, bg: const Color(0xFFDCFCE7)),
        ],
        _gc(_kSRank, Text(rank > 0 ? formatRang(rank, st.gender) : '—',
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF334155))),
            lastCol: false, bottom: lastRow, bg: const Color(0xFFF5F3FF)),
        _gc(_kSAppr, Text(appreciation,
            style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: _appreciationColor(appreciation))),
            lastCol: false, bottom: lastRow),
        // Signature du professeur (vide — signature manuscrite).
        _gc(_kSSign, const SizedBox(), lastCol: true, bottom: lastRow),
      ], height: 34));
    }

    return Column(
      children: <Widget>[
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFFEFF6FF),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFBFDBFE)),
          ),
          child: Row(
            children: <Widget>[
              const Icon(Icons.lock, size: 13, color: Color(0xFF1D4ED8)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Registre des notes validées — lecture seule · ${subject.subjectName ?? 'Matière'}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF1E40AF)),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 420,
          child: _sheetScroll(totalW, <Widget>[
            _grow(headRow1, height: 28),
            _grow(headRow2, height: 24),
          ], body),
        ),
        const SizedBox(height: 10),
        _secondaryRecap(model, junior),
        const SizedBox(height: 10),
        Text(
          _secLegend(junior, false),
          style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500, height: 1.5),
        ),
      ],
    );
  }

  /// Cellule de note secondaire IE1/IE2/DS1/DS2 (lecture seule) —
  /// ABSENT/MALADE écrit dans la cellule (miroir web).
  Widget _secNoteCell(_SecRow st, String key, double w,
      {required bool lastCol, required bool bottom}) {
    return _secNoteCellN(st.notes[key], w, lastCol: lastCol, bottom: bottom);
  }

  /// ⭐ Santé & Sport — Cellule « INAPTE » d'une note secondaire (élève
  /// INAPTE en EPS) : badge rouge gras à la place de la note.
  Widget _secInapteCell(double w,
      {required bool bottom, bool big = false, required bool lastCol}) {
    return _gc(w,
        Text('INAPTE',
            style: TextStyle(
                fontSize: big ? 10 : 8,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.4,
                color: HelmPalette.crimson600)),
        lastCol: lastCol, bottom: bottom, bg: const Color(0xFFFFF1F2));
  }

  /// Variante par NOTE (vue par élève — la ligne matière peut n'avoir aucune
  /// donnée pour l'élève : row null → toutes cellules « — »).
  Widget _secNoteCellN(
      ({num? score, bool absent, String? absenceType})? n, double w,
      {required bool lastCol, required bool bottom}) {
    if (n != null && n.absent) {
      final bool sick = n.absenceType == 'SICK';
      return _gc(w,
          Text(sick ? 'MALADE' : 'ABSENT',
              style: TextStyle(
                  fontSize: 8,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.4,
                  color: sick ? const Color(0xFF6D28D9) : const Color(0xFFBE123C))),
          lastCol: lastCol, bottom: bottom,
          bg: sick ? const Color(0xFFF5F3FF) : const Color(0xFFFFF1F2));
    }
    return _gc(w,
        Text(n?.score != null ? _fmt2(n!.score!) : '—',
            style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w900,
                color: n?.score != null && n!.score! < 10
                    ? const Color(0xFFBE123C)
                    : HelmPalette.graphite900)),
        lastCol: lastCol, bottom: bottom);
  }

  /// Présence agrégée d'une ligne secondaire (INT1/INT2/DS1/DS2).
  Color? _secRowTint(_SecRow st) {
    final List<String> keys = <String>['INT1', 'INT2', 'DS1', 'DS2'];
    int present = 0, sick = 0, away = 0;
    for (final String k in keys) {
      final ({num? score, bool absent, String? absenceType})? n = st.notes[k];
      if (n == null || !n.absent) {
        present++;
      } else if (n.absenceType == 'SICK') {
        sick++;
      } else {
        away++;
      }
    }
    if (sick == keys.length) return const Color(0xFFF5F3FF);
    if (sick + away == keys.length) return const Color(0xFFFFF1F2);
    if (present == keys.length) return null;
    return null; // MIXED — pas de teinte (miroir web)
  }

  /// Récapitulatif de la matière (miroir web vue par matière).
  Widget _secondaryRecap(
      ({List<_SecRow> perStudent, Map<String, int> rankMap}) model, bool junior) {
    final int composed =
        model.perStudent.where((_SecRow p) => p.moyenne != null).length;
    final int reached = model.perStudent
        .where((_SecRow p) => p.moyenne != null && p.moyenne! >= 10)
        .length;
    final double pct = composed > 0 ? (reached / composed) * 100 : 0;
    return Row(
      children: <Widget>[
        _secCard('Effectif inscrit', '${model.perStudent.length}', HelmPalette.graphite900),
        const SizedBox(width: 6),
        _secCard('Ayant composé', '$composed', const Color(0xFF1D4ED8)),
        const SizedBox(width: 6),
        _secCard('Ont atteint le seuil', '$reached', const Color(0xFF047857)),
        const SizedBox(width: 6),
        _secCard('% de réussite',
            composed > 0 ? '${pct.toStringAsFixed(1)} %' : '—',
            const Color(0xFF6D28D9)),
      ],
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // HIÉRARCHIE — MATERNELLE / PRIMAIRE / EN : Trimestre → Type d'évaluation.
  // ═══════════════════════════════════════════════════════════════════════

  /// ⭐ 2026-12-16 (PARITÉ WEB) — libellé de plage de dates d'une session
  ///    (miroir HierarchicalEvaluationList web : dates affichées sur chaque
  ///    carte). Vide si aucune date exploitable.
  String _sessionDateRangeLabel(List<ExamEvaluation> evals) {
    if (evals.isEmpty) return '';
    final ExamEvaluation first = evals.first;
    final String sd = first.startDate ?? first.evaluationDate;
    final String ed = first.endDate ?? first.startDate ?? first.evaluationDate;
    if (sd.isEmpty) return '';
    final DateTime? d1 = DateTime.tryParse(sd);
    final DateTime? d2 = DateTime.tryParse(ed);
    if (d1 == null) return '';
    // 2026-12-16 — une fonction locale ne peut PAS porter `final`
    //    (erreur « Can't have modifier 'final' here » en release).
    String fmt(DateTime d) =>
        '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
    if (d2 == null || d2 == d1) return ' · ${fmt(d1)}';
    return ' · ${fmt(d1)} → ${fmt(d2)}';
  }

  Widget _buildHierarchy() {
    final Map<String, List<ExamEvaluation>> groups = _groupedByPeriod;
    final String className = _selectedClassName;

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ⭐ 2026-12-16 (PARITÉ WEB — registre/page.tsx:318-320) — SECTION
          //    IDENTITÉ ÉCOLE en tête du registre maternelle/primaire/EN
          //    (exigence promoteur 2026-11-23 : TOUTES les informations de
          //    l'école avant la section du tableau).
          ExamSchoolIdentityHeader(
              levelCode: _scope?.levelCode ?? '', isEN: _isEN),
          SectionHeader(title: 'Registre des notes — $className (notes validées)'),
          if (groups.isEmpty && _evalsLoading)
            // ⭐ 2026-12-16 — chargement par classe en cours : shimmer plutôt
            //    qu'un faux « Aucune note VALIDÉE » pendant le fetch.
            const ShimmerBox(width: double.infinity, height: 220, radius: 12)
          else if (groups.isEmpty)
            const EmptyState(
              message:
                  'Aucune note VALIDÉE pour cette classe — validez des évaluations dans l\u2019onglet Validation.',
              icon: Icons.assignment_outlined,
            )
          else
            ...groups.entries.map((MapEntry<String, List<ExamEvaluation>> entry) {
              final List<ExamEvaluation> evals = entry.value;
              final String periodName = evals.first.periodName ?? 'Période';
              // Sous-groupement par TYPE × DATES DE SESSION (miroir EXACT
              // HierarchicalEvaluationList web — registre/page.tsx:236-274 :
              // clé = type|periodId|startDate|endDate). ⭐ 2026-12-16 : la clé
              // historique « type seul » FUSIONNAIT les sessions du même type
              // créées matière par matière à des dates différentes — les
              // classes programmées évaluation par évaluation n'affichaient
              // qu'UNE tuile au lieu de N cartes comme le web.
              final Map<String, List<ExamEvaluation>> byType =
                  <String, List<ExamEvaluation>>{};
              for (final ExamEvaluation e in evals) {
                final String t = e.evaluationTypeId ?? e.evaluationTypeName ?? '—';
                final String sd = e.startDate ?? e.evaluationDate;
                final String ed = e.endDate ?? e.startDate ?? e.evaluationDate;
                byType.putIfAbsent('$t|$sd|$ed', () => <ExamEvaluation>[]).add(e);
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    margin: const EdgeInsets.only(top: 8, bottom: 6),
                    decoration: BoxDecoration(
                      color: HelmPalette.navySite.withValues(alpha: 0.07),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      periodName,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navySite,
                      ),
                    ),
                  ),
                  ...byType.entries.expand((MapEntry<String, List<ExamEvaluation>> t) => <Widget>[
                        Padding(
                          padding: const EdgeInsets.only(left: 8, top: 4, bottom: 4),
                          child: Text(
                            '${evalTypeFullName(t.value.first.evaluationTypeCode, t.value.first.evaluationTypeName)}'
                            '${_sessionDateRangeLabel(t.value)}',
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.graphite500,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                        _EvalTile(evals: t.value, onOpen: () => _open(t.value)),
                      ]),
                  const SizedBox(height: 6),
                ],
              );
            }),
        ],
      ),
    );
  }

  Widget _EvalTile({required List<ExamEvaluation> evals, required VoidCallback onOpen}) {
    final ExamEvaluation first = evals.first;
    final List<String> subjects = <String>[
      for (final ExamEvaluation e in evals)
        if (e.subjectName != null) e.subjectName!
    ];
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onOpen,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.12)),
            ),
            child: Row(
              children: <Widget>[
                const Icon(Icons.lock, size: 14, color: HelmPalette.emeraldDeep),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        first.displayTitle,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite900,
                        ),
                      ),
                      Text(
                        '${subjects.length} matière(s) · '
                        '${evals.fold<int>(0, (int n, ExamEvaluation e) => n + e.gradesCount)} note(s)',
                        style: const TextStyle(
                            fontSize: 10, color: HelmPalette.graphite500),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, size: 16, color: HelmPalette.graphite500),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // DÉTAIL LECTURE SEULE — table RegistreTable web (maternelle/primaire/EN).
  // ═══════════════════════════════════════════════════════════════════════
  static const double _kRNo = 34;
  static const double _kRName = 168;
  static const double _kRSex = 38;
  static const double _kRQual = 86; // colonne TS / S / PS (maternelle)
  static const double _kRCm = 56;
  static const double _kRCp = 46;
  static const double _kRTot = 56;
  static const double _kRTotal = 62;
  static const double _kRMoy = 62;
  static const double _kRRank = 46;
  static const double _kRSeuil = 56;
  static const double _kROuiNon = 36;
  static const double _kRAppr = 100;

  Widget _buildDetail() {
    final List<ExamEvaluation> subjects = _openSubjects;
    final ExamEvaluation first = _openEvals.first;
    if (_openLoading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 6; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 44, radius: 10),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    if (_sheetError != null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[ErrorPanel(message: _sheetError!, onRetry: _loadDetailRows)],
      );
    }
    if (subjects.isEmpty || _openRows.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // Fil d'Ariane retour.
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: MiniActionButton(
                label: 'Retour à la liste',
                icon: Icons.arrow_back,
                onPressed: () => setState(() => _openGroupKey = null),
              ),
            ),
          ),
          const EmptyState(
            message: 'Aucune note enregistrée pour cette évaluation.',
            icon: Icons.grade_outlined,
          ),
        ],
      );
    }
    return Column(
      children: <Widget>[
        // ── En-tête détail (retour + titre) ──
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Row(
            children: <Widget>[
              MiniActionButton(
                label: 'Retour à la liste',
                icon: Icons.arrow_back,
                onPressed: () => setState(() => _openGroupKey = null),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${first.displayTitle} — $_selectedClassName',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                ),
              ),
              evalStatusBadge(first.status),
            ],
          ),
        ),
        const SizedBox(height: 8),
        // ── Bandeau lecture seule (miroir web showBanner) ──
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFBFDBFE)),
            ),
            child: Row(
              children: <Widget>[
                const Icon(Icons.lock, size: 13, color: Color(0xFF1D4ED8)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Registre des notes validées — lecture seule',
                    style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1E40AF)),
                  ),
                ),
              ],
            ),
          ),
        ),
        // ⭐ 2026-12-16 (PARITÉ WEB — RegistreDetailSheet page.tsx:1665-1669) —
        //    identité école complète avant le tableau du détail.
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: ExamSchoolIdentityHeader(
              levelCode: _scope?.levelCode ?? '', isEN: _isEN),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: _isMaternelle
              ? _buildDetailQualitative(subjects)
              : _buildDetailNumeric(subjects),
        ),
      ],
    );
  }

  // ── Variante MATERNELLE — une colonne TS / S / PS par matière ──
  Widget _buildDetailQualitative(List<ExamEvaluation> subjects) {
    final int n = subjects.length;
    final double totalW = _kRNo + _kRName + _kRSex + _kRQual * n +
        _kRRank + _kRSeuil + _kROuiNon * 2 + _kRAppr;
    final Map<String, int> ranks =
        _rankMapFor(_openRows, (_RegStudent st) => _qualPointsOf(st, subjects));

    final List<Widget> headRow1 = <Widget>[
      _gcSpan(_kRNo, _headLabel('N°'), lastCol: false),
      _gcSpan(_kRName, _headLabel('Nom et prénom'), lastCol: false,
          align: Alignment.centerLeft),
      _gcSpan(_kRSex, _headLabel('Sexe'), lastCol: false),
      for (int i = 0; i < n; i++)
        _gcSpan(_kRQual,
            Column(mainAxisAlignment: MainAxisAlignment.center, children: <Widget>[
              Flexible(child: _headLabel(subjects[i].subjectName ?? '—', fontSize: 7.5)),
              const Text('TS / S / PS',
                  style: TextStyle(fontSize: 8, fontWeight: FontWeight.w600, color: Color(0xFF94A3B8))),
            ]),
            lastCol: i == n - 1, bg: const Color(0xFFEFF6FF)),
      _gcSpan(_kRRank, _headLabel('Rang'), lastCol: false,
          bg: const Color(0xFFF5F3FF)),
      _gcSpan(_kRSeuil, _headLabel('Seuil fixé', fontSize: 7.5), lastCol: false),
      _gcSpan(_kROuiNon * 2, _headLabel('Seuil atteint', fontSize: 7.5),
          lastCol: false, bottom: true, bg: const Color(0xFFDCFCE7)),
      _gcSpan(_kRAppr, _headLabel('Appréciation globale', fontSize: 7.5),
          lastCol: true, bg: const Color(0xFFFFFBEB)),
    ];
    final List<Widget> headRow2 = <Widget>[
      _gcSpan(_kRNo, const SizedBox(), lastCol: false, top: false),
      _gcSpan(_kRName, const SizedBox(), lastCol: false, top: false),
      _gcSpan(_kRSex, const SizedBox(), lastCol: false, top: false),
      for (int i = 0; i < n; i++)
        _gcSpan(_kRQual, const SizedBox(), lastCol: i == n - 1, top: false,
            bg: const Color(0xFFEFF6FF)),
      _gcSpan(_kRRank, const SizedBox(), lastCol: false, top: false,
          bg: const Color(0xFFF5F3FF)),
      _gcSpan(_kRSeuil, const SizedBox(), lastCol: false, top: false),
      _gc(_kROuiNon, _headLabel('Oui', fontSize: 7.5), lastCol: false, top: false,
          bg: const Color(0xFFDCFCE7)),
      _gc(_kROuiNon, _headLabel('Non', fontSize: 7.5), lastCol: false, top: false,
          bg: const Color(0xFFDCFCE7)),
      _gcSpan(_kRAppr, const SizedBox(), lastCol: true, top: false,
          bg: const Color(0xFFFFFBEB)),
    ];

    final List<Widget> body = <Widget>[];
    for (int r = 0; r < _openRows.length; r++) {
      final _RegStudent st = _openRows[r];
      final bool lastRow = r == _openRows.length - 1;
      final int rank = ranks[st.id] ?? 0;
      final String appr = _appreciationGlobaleOf(st, subjects);
      final bool reached = appr == 'Très Satisfaisant' || appr == 'Satisfaisant';
      final bool notReached = !reached && appr != '—';
      final Color apprColor = appr == 'Très Satisfaisant'
          ? const Color(0xFF059669)
          : appr == 'Satisfaisant'
              ? const Color(0xFF2563EB)
              : const Color(0xFFD97706);
      final Color? tint = _regRowTint(st, subjects);
      body.add(_grow(<Widget>[
        _gc(_kRNo, Text('${r + 1}',
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
            lastCol: false, bottom: lastRow, bg: tint ?? Colors.white),
        _gc(_kRName, Text(st.name, overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 10.5, fontWeight: FontWeight.w700, color: HelmPalette.graphite900)),
            lastCol: false, bottom: lastRow, align: Alignment.centerLeft,
            bg: tint ?? Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3)),
        _gc(_kRSex,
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
        for (int i = 0; i < n; i++)
          _qualBadgeCell(st, subjects[i], _kRQual,
              lastCol: i == n - 1, bottom: lastRow),
        _gc(_kRRank, Text(rank > 0 ? formatRang(rank, st.gender) : '—',
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF334155))),
            lastCol: false, bottom: lastRow, bg: const Color(0xFFF5F3FF)),
        _gc(_kRSeuil, const Text('TS/S',
            style: TextStyle(
                fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF475569))),
            lastCol: false, bottom: lastRow),
        _gc(_kROuiNon, Text(reached ? '✓' : '',
            style: const TextStyle(
                fontSize: 11, fontWeight: FontWeight.w900, color: Color(0xFF059669))),
            lastCol: false, bottom: lastRow, bg: const Color(0xFFDCFCE7)),
        _gc(_kROuiNon, Text(notReached ? '✗' : '',
            style: const TextStyle(
                fontSize: 11, fontWeight: FontWeight.w900, color: Color(0xFFBE123C))),
            lastCol: false, bottom: lastRow, bg: const Color(0xFFDCFCE7)),
        _gc(_kRAppr, Text(appr, overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 9.5, fontWeight: FontWeight.w900, color: apprColor)),
            lastCol: true, bottom: lastRow, bg: const Color(0xFFFFFBEB)),
      ], height: 36));
    }

    return _registreScroll(totalW, <Widget>[
      _grow(headRow1, height: 34),
      _grow(headRow2, height: 20),
    ], body, <Widget>[_detailRecap(subjects)]);
  }

  // ── Variante PRIMAIRE / EN — CM /18 | CP /2 | Total par matière +
  //    Total gén. + Moyenne (miroir RegistreTable web) ──
  Widget _buildDetailNumeric(List<ExamEvaluation> subjects) {
    final int n = subjects.length;
    final double totalW = _kRNo + _kRName + _kRSex +
        (_kRCm + _kRCp + _kRTot) * n +
        _kRTotal + _kRMoy + _kRRank + _kRSeuil + _kROuiNon * 2;
    final Map<String, int> ranks =
        _rankMapFor(_openRows, (_RegStudent st) => _scoreTotalOf(st, subjects));

    final double subjW = _kRCm + _kRCp + _kRTot;
    final List<Widget> headRow1 = <Widget>[
      _gcSpan(_kRNo, _headLabel('N°'), lastCol: false),
      _gcSpan(_kRName, _headLabel('Nom et prénom'), lastCol: false,
          align: Alignment.centerLeft),
      _gcSpan(_kRSex, _headLabel('Sexe'), lastCol: false),
      for (int i = 0; i < n; i++)
        _gcSpan(subjW, _headLabel(subjects[i].subjectName ?? '—', fontSize: 7.5),
            lastCol: i == n - 1, bottom: true, bg: const Color(0xFFEFF6FF)),
      _gcSpan(_kRTotal, _headLabel('Total gén.', fontSize: 7.5), lastCol: false,
          bg: const Color(0xFFEFF6FF)),
      _gcSpan(_kRMoy, _headLabel('Moyenne'), lastCol: false,
          bg: const Color(0xFFEEF2FF)),
      _gcSpan(_kRRank, _headLabel('Rang'), lastCol: false,
          bg: const Color(0xFFF5F3FF)),
      _gcSpan(_kRSeuil, _headLabel('Seuil fixé', fontSize: 7.5), lastCol: false),
      _gcSpan(_kROuiNon * 2, _headLabel('Seuil atteint', fontSize: 7.5),
          lastCol: false, bottom: true, bg: const Color(0xFFDCFCE7)),
    ];
    final List<Widget> headRow2 = <Widget>[
      _gcSpan(_kRNo, const SizedBox(), lastCol: false, top: false),
      _gcSpan(_kRName, const SizedBox(), lastCol: false, top: false),
      _gcSpan(_kRSex, const SizedBox(), lastCol: false, top: false),
      for (int i = 0; i < n; i++) ...<Widget>[
        _gc(_kRCm, _headLabel('CM /18', fontSize: 7.5), lastCol: false, top: false,
            bg: kHeadBg2),
        _gc(_kRCp, _headLabel('CP /2', fontSize: 7.5), lastCol: false, top: false,
            bg: kHeadBg2),
        _gc(_kRTot, _headLabel('Total', fontSize: 7.5), lastCol: i == n - 1,
            top: false, bg: kHeadBg2),
      ],
      _gcSpan(_kRTotal, const SizedBox(), lastCol: false, top: false,
          bg: const Color(0xFFEFF6FF)),
      _gcSpan(_kRMoy, const SizedBox(), lastCol: false, top: false,
          bg: const Color(0xFFEEF2FF)),
      _gcSpan(_kRRank, const SizedBox(), lastCol: false, top: false,
          bg: const Color(0xFFF5F3FF)),
      _gcSpan(_kRSeuil, const SizedBox(), lastCol: false, top: false),
      _gc(_kROuiNon, _headLabel('Oui', fontSize: 7.5), lastCol: false, top: false,
          bg: const Color(0xFFDCFCE7)),
      _gc(_kROuiNon, _headLabel('Non', fontSize: 7.5), lastCol: false, top: false,
          bg: const Color(0xFFDCFCE7)),
    ];

    final List<Widget> body = <Widget>[];
    for (int r = 0; r < _openRows.length; r++) {
      final _RegStudent st = _openRows[r];
      final bool lastRow = r == _openRows.length - 1;
      final num? totalGen = _scoreTotalOf(st, subjects);
      final int rank = ranks[st.id] ?? 0;
      // ⭐ Miroir RegistreTable web : seuil = total ≥ 10 × matières (⇔
      // moyenne ≥ 10) — l'élève absent partout ne l'atteint jamais.
      // ⭐ Santé & Sport : matières effectivement notées (EPS de l'élève
      // INAPTE exclue du seuil et du « tout absent »).
      final List<ExamEvaluation> effSubjects = _effSubjectsOf(st, subjects);
      final bool allAbsent = effSubjects
          .every((ExamEvaluation s) => st.cells[s.subjectId ?? '']?.absent ?? false);
      final bool reached = effSubjects.isNotEmpty &&
          !allAbsent &&
          totalGen != null &&
          totalGen >= 10 * effSubjects.length;
      final Color? tint = _regRowTint(st, subjects);
      body.add(_grow(<Widget>[
        _gc(_kRNo, Text('${r + 1}',
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
            lastCol: false, bottom: lastRow, bg: tint ?? Colors.white),
        _gc(_kRName, Text(st.name, overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 10.5, fontWeight: FontWeight.w700, color: HelmPalette.graphite900)),
            lastCol: false, bottom: lastRow, align: Alignment.centerLeft,
            bg: tint ?? Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3)),
        _gc(_kRSex,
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
        for (int i = 0; i < n; i++)
          ..._detailCmCpCells(st, subjects[i], _kRCm, _kRCp, _kRTot,
              lastCol: i == n - 1, bottom: lastRow),
        _gc(_kRTotal, Text(totalGen != null ? _fmt2(totalGen) : '—',
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF1D4ED8))),
            lastCol: false, bottom: lastRow, bg: const Color(0xFFEFF6FF)),
        _gc(_kRMoy, Text(_moyenneOf(st, subjects) != null ? _fmt2(_moyenneOf(st, subjects)!) : '—',
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF4338CA))),
            lastCol: false, bottom: lastRow, bg: const Color(0xFFEEF2FF)),
        _gc(_kRRank, Text(rank > 0 ? formatRang(rank, st.gender) : '—',
            style: const TextStyle(
                fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF334155))),
            lastCol: false, bottom: lastRow, bg: const Color(0xFFF5F3FF)),
        _gc(_kRSeuil, const Text('10/20',
            style: TextStyle(
                fontSize: 9, fontWeight: FontWeight.w800, color: Color(0xFF475569))),
            lastCol: false, bottom: lastRow),
        _gc(_kROuiNon, Text(reached ? '✓' : '',
            style: const TextStyle(
                fontSize: 11, fontWeight: FontWeight.w900, color: Color(0xFF059669))),
            lastCol: false, bottom: lastRow, bg: const Color(0xFFDCFCE7)),
        _gc(_kROuiNon, Text(!reached && !allAbsent ? '✗' : '',
            style: const TextStyle(
                fontSize: 11, fontWeight: FontWeight.w900, color: Color(0xFFBE123C))),
            lastCol: false, bottom: lastRow, bg: const Color(0xFFDCFCE7)),
      ], height: 34));
    }

    return _registreScroll(totalW, <Widget>[
      _grow(headRow1, height: 30),
      _grow(headRow2, height: 22),
    ], body, <Widget>[_detailRecap(subjects)]);
  }

  /// CM | CP | Total en lecture seule (piste EN : cm/cp absents → '—',
  /// Total gén. calcule sur score — miroir RegistreTable web).
  List<Widget> _detailCmCpCells(
      _RegStudent st, ExamEvaluation ev, double cmW, double cpW, double totW,
      {required bool lastCol, required bool bottom}) {
    final _RegCell? c = st.cells[ev.subjectId ?? ''];
    // ⭐ Santé & Sport : EPS d'un élève INAPTE — « INAPTE » rouge sur CM,
    //    tirets sur CP/Total (motif absent, fond rose).
    if (_inapteEpsReg(st, ev)) {
      return <Widget>[
        _gc(cmW,
            Text('INAPTE',
                style: TextStyle(
                    fontSize: 7.5,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.3,
                    color: HelmPalette.crimson600)),
            lastCol: false, bottom: bottom, bg: const Color(0xFFFFF1F2)),
        _gc(cpW, const Text('—',
            style: TextStyle(fontSize: 9, color: Color(0xFF94A3B8))),
            lastCol: false, bottom: bottom, bg: const Color(0xFFFFF8F9)),
        _gc(totW, const Text('—',
            style: TextStyle(fontSize: 9, color: Color(0xFF94A3B8))),
            lastCol: lastCol, bottom: bottom, bg: const Color(0xFFFFF8F9)),
      ];
    }
    if (c != null && c.absent) {
      final bool sick = c.absenceType == 'SICK';
      final Color faded = sick ? const Color(0xFFFAF5FF) : const Color(0xFFFFF8F9);
      return <Widget>[
        _gc(cmW,
            Text(sick ? 'MALADE' : 'ABSENT',
                style: TextStyle(
                    fontSize: 7.5,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.3,
                    color: sick ? const Color(0xFF6D28D9) : const Color(0xFFBE123C))),
            lastCol: false, bottom: bottom, bg: faded),
        _gc(cpW, const Text('—',
            style: TextStyle(fontSize: 9, color: Color(0xFF94A3B8))),
            lastCol: false, bottom: bottom, bg: faded),
        _gc(totW, const Text('—',
            style: TextStyle(fontSize: 9, color: Color(0xFF94A3B8))),
            lastCol: lastCol, bottom: bottom, bg: faded),
      ];
    }
    return <Widget>[
      _gc(cmW, Text(c?.cm != null ? _fmtPlain(c!.cm!) : '—',
          style: const TextStyle(
              fontSize: 10, fontWeight: FontWeight.w800, color: HelmPalette.graphite900)),
          lastCol: false, bottom: bottom),
      _gc(cpW, Text(c?.cp != null ? _fmtPlain(c!.cp!) : '—',
          style: const TextStyle(
              fontSize: 10, fontWeight: FontWeight.w800, color: HelmPalette.graphite900)),
          lastCol: false, bottom: bottom),
      _gc(totW,
          Text((c != null && (c.cm != null || c.cp != null))
              ? _fmt2(c.score ?? ((c.cm ?? 0) + (c.cp ?? 0)))
              : '—',
          style: const TextStyle(
              fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF334155))),
          lastCol: lastCol, bottom: bottom, bg: kHeadBg2),
    ];
  }

  /// Badge TS / S / PS en lecture seule (maternelle) — miroir RegistreTable.
  Widget _qualBadgeCell(_RegStudent st, ExamEvaluation ev, double w,
      {required bool lastCol, required bool bottom}) {
    final _RegCell? c = st.cells[ev.subjectId ?? ''];
    // ⭐ Santé & Sport : EPS d'un élève INAPTE — badge « INAPTE » rouge à la
    //    place du code TS / S / PS.
    if (_inapteEpsReg(st, ev)) {
      return _gc(w,
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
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
          lastCol: lastCol, bottom: bottom, bg: const Color(0xFFFFF1F2));
    }
    if (c != null && c.absent) {
      final bool sick = c.absenceType == 'SICK';
      return _gc(w,
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            decoration: BoxDecoration(
              color: sick ? const Color(0xFFEDE9FE) : const Color(0xFFFFE4E6),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(sick ? 'MALADE' : 'ABSENT',
                style: TextStyle(
                    fontSize: 7.5,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.4,
                    color: sick ? const Color(0xFF6D28D9) : const Color(0xFF9F1239))),
          ),
          lastCol: lastCol, bottom: bottom);
    }
    final String code = c?.qualitative ?? '';
    const Map<String, Color> bgMap = <String, Color>{
      'TS': Color(0xFFDCFCE7),
      'S': Color(0xFFDBEAFE),
      'PS': Color(0xFFFEF3C7),
    };
    const Map<String, Color> fgMap = <String, Color>{
      'TS': Color(0xFF15803D),
      'S': Color(0xFF1D4ED8),
      'PS': Color(0xFFB45309),
    };
    return _gc(w,
        Text(code.isEmpty ? '—' : code,
            style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w900,
                color: code.isEmpty ? const Color(0xFFCBD5E1) : fgMap[code])),
        lastCol: lastCol, bottom: bottom, bg: code.isEmpty ? Colors.white : bgMap[code]!);
  }

  // ── Défilement registre : en-tête collant + corps + récapitulatif ──
  Widget _registreScroll(
      double totalW, List<Widget> headRows, List<Widget> bodyRows, List<Widget> footers) {
    // ⭐ FIX demande direction (2026-12-14) — parité web registre/page.tsx
    //    (l.2062-2117) : le « RÉCAPITULATIF DE L'ÉVALUATION » se trouve SOUS
    //    le tableau du registre, DANS la zone scrollable — il ne doit PAS
    //    rester épinglé en bas de l'écran où il comprimait/masquait le
    //    tableau. Barres de défilement visibles (vertical + horizontal) pour
    //    que l'utilisateur voie que la page défile.
    // ⭐ PINCH-TO-ZOOM local du registre (ZoomableTable).
    return ZoomableTable(
      child: Column(
      children: <Widget>[
        Scrollbar(
          controller: _headCtrl,
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: _headCtrl,
            scrollDirection: Axis.horizontal,
            child: SizedBox(width: totalW, child: Column(children: headRows)),
          ),
        ),
        Expanded(
          child: Scrollbar(
            controller: _vCtrl,
            thumbVisibility: true,
            child: SingleChildScrollView(
              controller: _vCtrl,
              child: Column(
                children: <Widget>[
                  Scrollbar(
                    controller: _bodyCtrl,
                    thumbVisibility: true,
                    child: SingleChildScrollView(
                      controller: _bodyCtrl,
                      scrollDirection: Axis.horizontal,
                      child: SizedBox(
                        width: totalW,
                        child: Column(children: bodyRows),
                      ),
                    ),
                  ),
                  // ⭐ Récap SOUS le tableau — il défile avec la page.
                  ...footers,
                  const SizedBox(height: 12),
                ],
              ),
            ),
          ),
        ),
      ],
      ),
    );
  }

  // ── Récapitulatif (miroir showRecap web — Garçons / Filles / Total) ──
  Widget _detailRecap(List<ExamEvaluation> subjects) {
    int totalBoys = 0, totalGirls = 0;
    int composedBoys = 0, composedGirls = 0;
    int reachedBoys = 0, reachedGirls = 0;
    int absentBoys = 0, absentGirls = 0;
    int sickBoys = 0, sickGirls = 0;
    for (final _RegStudent st in _openRows) {
      final bool boy = st.gender == 'M';
      final bool girl = st.gender == 'F';
      if (boy) totalBoys++;
      if (girl) totalGirls++;
      final String presence = _regPresenceOf(st, subjects);
      if (presence == 'ABSENT') {
        if (boy) absentBoys++;
        if (girl) absentGirls++;
      } else if (presence == 'SICK') {
        if (boy) sickBoys++;
        if (girl) sickGirls++;
      }
      final bool hasScore = subjects.any((ExamEvaluation s) {
        // ⭐ Santé & Sport : EPS d'un élève INAPTE — hors « ayant composé ».
        if (_inapteEpsReg(st, s)) return false;
        final _RegCell? c = st.cells[s.subjectId ?? ''];
        if (c == null || c.absent) return false;
        return _isMaternelle ? (c.qualitative != null) : (c.cm != null || c.score != null);
      });
      if (!hasScore) continue;
      if (boy) composedBoys++;
      if (girl) composedGirls++;
      bool didReach;
      if (_isMaternelle) {
        final String appr = _appreciationGlobaleOf(st, subjects);
        didReach = appr == 'Très Satisfaisant' || appr == 'Satisfaisant';
      } else {
        final num? total = _scoreTotalOf(st, subjects);
        // ⭐ Santé & Sport : seuil ramené aux matières réellement notées.
        final List<ExamEvaluation> effSubjects = _effSubjectsOf(st, subjects);
        didReach = effSubjects.isNotEmpty &&
            total != null &&
            total >= 10 * effSubjects.length;
      }
      if (didReach) {
        if (boy) reachedBoys++;
        if (girl) reachedGirls++;
      }
    }
    final int composed = composedBoys + composedGirls;
    final int reached = reachedBoys + reachedGirls;
    final double pct = composed > 0 ? (reached / composed) * 100 : 0;
    TableRow row(String label, int b, int g, int t, {Color? color, bool bold = false}) {
      return TableRow(children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Text(label,
              style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: bold ? FontWeight.w900 : FontWeight.w700,
                  color: color ?? HelmPalette.graphite700)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text('$b', textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: color ?? HelmPalette.graphite700)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text('$g', textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: color ?? HelmPalette.graphite700)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text('$t', textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w900,
                  color: color ?? HelmPalette.graphite900)),
        ),
      ]);
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFF94A3B8), width: 1.2),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              'RÉCAPITULATIF DE L\u2019ÉVALUATION',
              style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.6,
                  color: HelmPalette.graphite900),
            ),
            const SizedBox(height: 6),
            Table(
              border: TableBorder.all(color: kGrid, width: 1),
              columnWidths: const <int, TableColumnWidth>{
                0: FlexColumnWidth(4),
                1: FlexColumnWidth(1.6),
                2: FlexColumnWidth(1.6),
                3: FlexColumnWidth(1.6),
              },
              children: <TableRow>[
                TableRow(
                  decoration: const BoxDecoration(color: kHeadBg),
                  children: <Widget>[
                    _recapHeadCell('Indicateur'),
                    _recapHeadCell('Garçons'),
                    _recapHeadCell('Filles'),
                    _recapHeadCell('Total'),
                  ],
                ),
                row('Effectif total de la classe', totalBoys, totalGirls,
                    totalBoys + totalGirls),
                row('Nombre d\u2019élèves ayant composé', composedBoys,
                    composedGirls, composed),
                row('Ont atteint le seuil de réussite', reachedBoys, reachedGirls,
                    reached,
                    color: const Color(0xFF047857)),
                row('N\u2019ont pas atteint le seuil',
                    composedBoys - reachedBoys, composedGirls - reachedGirls,
                    composed - reached,
                    color: const Color(0xFFBE123C)),
                row('% de réussite',
                    composedBoys > 0
                        ? ((reachedBoys / composedBoys) * 100).round()
                        : 0,
                    composedGirls > 0
                        ? ((reachedGirls / composedGirls) * 100).round()
                        : 0,
                    pct.round(),
                    color: const Color(0xFF1D4ED8), bold: true),
                row('Élèves absents (toutes matières)', absentBoys, absentGirls,
                    absentBoys + absentGirls,
                    color: const Color(0xFFBE123C)),
                row('Élèves malades (toutes matières)', sickBoys, sickGirls,
                    sickBoys + sickGirls,
                    color: const Color(0xFF6D28D9)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _recapHeadCell(String label) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Text(
        label.toUpperCase(),
        style: const TextStyle(
            fontSize: 9,
            fontWeight: FontWeight.w900,
            letterSpacing: 0.4,
            color: Color(0xFF334155)),
      ),
    );
  }

  // ── Calculs du registre (miroir RegistreTable web) ──

  /// Rang par total décroissant — ex æquo = même rang (miroir getRang web :
  /// findIndex → les ex æquo partagent le rang du premier).
  Map<String, int> _rankMapFor(
      List<_RegStudent> rows, num? Function(_RegStudent) scoreOf) {
    final List<(_RegStudent, num)> entries = <(_RegStudent, num)>[];
    for (final _RegStudent st in rows) {
      final num? v = scoreOf(st);
      if (v != null) entries.add((st, v));
    }
    entries.sort(((_RegStudent, num) a, (_RegStudent, num) b) => b.$2.compareTo(a.$2));
    final Map<String, int> out = <String, int>{};
    num? last;
    int lastRank = 0;
    for (int i = 0; i < entries.length; i++) {
      final num v = entries[i].$2;
      final int rank = (last != null && v == last) ? lastRank : i + 1;
      out[entries[i].$1.id] = rank;
      last = v;
      lastRank = rank;
    }
    return out;
  }

  /// Total qualitatif TS=3 / S=2 / PS=1 (rang maternelle).
  num? _qualPointsOf(_RegStudent st, List<ExamEvaluation> subjects) {
    num sum = 0;
    bool hasAny = false;
    for (final ExamEvaluation s in subjects) {
      // ⭐ Santé & Sport : EPS d'un élève INAPTE exclue du total.
      if (_inapteEpsReg(st, s)) continue;
      final _RegCell? c = st.cells[s.subjectId ?? ''];
      if (c == null || c.absent) continue;
      if (c.qualitative == 'TS') { sum += 3; hasAny = true; }
      if (c.qualitative == 'S') { sum += 2; hasAny = true; }
      if (c.qualitative == 'PS') { sum += 1; hasAny = true; }
    }
    return hasAny ? sum : null;
  }

  /// Total général numérique (score ou cm+cp, absents exclus).
  num? _scoreTotalOf(_RegStudent st, List<ExamEvaluation> subjects) {
    num sum = 0;
    bool hasAny = false;
    for (final ExamEvaluation s in subjects) {
      // ⭐ Santé & Sport : EPS d'un élève INAPTE exclue du total.
      if (_inapteEpsReg(st, s)) continue;
      final _RegCell? c = st.cells[s.subjectId ?? ''];
      if (c == null || c.absent) continue;
      if (c.score != null || c.cm != null) hasAny = true;
      sum += c.score ?? ((c.cm ?? 0) + (c.cp ?? 0));
    }
    return hasAny ? sum : null;
  }

  /// Moyenne = total / nombre de matières évaluées (miroir web).
  num? _moyenneOf(_RegStudent st, List<ExamEvaluation> subjects) {
    final num? total = _scoreTotalOf(st, subjects);
    if (total == null) return null;
    int scored = 0;
    for (final ExamEvaluation s in subjects) {
      // ⭐ Santé & Sport : EPS d'un élève INAPTE hors dénominateur.
      if (_inapteEpsReg(st, s)) continue;
      final _RegCell? c = st.cells[s.subjectId ?? ''];
      if (c != null && !c.absent && c.score != null) scored++;
    }
    return scored > 0 ? total / scored : null;
  }

  /// Appréciation globale maternelle (miroir computeAppreciationGlobale).
  String _appreciationGlobaleOf(_RegStudent st, List<ExamEvaluation> subjects) {
    int ts = 0, s = 0, ps = 0, total = 0;
    for (final ExamEvaluation sub in subjects) {
      // ⭐ Santé & Sport : EPS d'un élève INAPTE exclue de l'appréciation.
      if (_inapteEpsReg(st, sub)) continue;
      final _RegCell? c = st.cells[sub.subjectId ?? ''];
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

  /// Présence agrégée d'une ligne (miroir rowPresenceState web).
  String _regPresenceOf(_RegStudent st, List<ExamEvaluation> subjects) {
    // ⭐ Santé & Sport : EPS d'un élève INAPTE hors présence (verrouillée —
    //    ni présente ni absente).
    final List<ExamEvaluation> eff = _effSubjectsOf(st, subjects);
    if (eff.isEmpty) return 'PRESENT';
    int present = 0, sick = 0, absent = 0;
    for (final ExamEvaluation s in eff) {
      final _RegCell? c = st.cells[s.subjectId ?? ''];
      if (c == null || !c.absent) {
        present++;
      } else if (c.absenceType == 'SICK') {
        sick++;
      } else {
        absent++;
      }
    }
    if (present == eff.length) return 'PRESENT';
    if (sick == eff.length) return 'SICK';
    if (sick + absent == eff.length) return 'ABSENT';
    return 'MIXED';
  }

  /// Teinte de ligne (violet malade partout, rouge absent partout).
  Color? _regRowTint(_RegStudent st, List<ExamEvaluation> subjects) {
    final String p = _regPresenceOf(st, subjects);
    if (p == 'SICK') return const Color(0xFFF5F3FF);
    if (p == 'ABSENT') return const Color(0xFFFFF1F2);
    return null;
  }

  /// Mention automatique secondaire (miroir computeAppreciationSecondaire).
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
}

// ─────────────────────────────────────────────────────────────────────────────
// Modèles locaux du registre + helpers partagés (miroir des helpers web).
// ─────────────────────────────────────────────────────────────────────────────

/// Cellule d'une matière en lecture seule (score, cm/cp, TS/S/PS, absence).
class _RegCell {
  const _RegCell({
    this.score,
    this.cm,
    this.cp,
    this.qualitative,
    this.absent = false,
    this.absenceType,
  });

  final num? score;
  final num? cm;
  final num? cp;
  final String? qualitative;
  final bool absent;
  final String? absenceType;

  bool get hasValue =>
      qualitative != null || score != null || cm != null || cp != null || absent;
}

/// Ligne élève du registre (miroir GradeRow web).
class _RegStudent {
  _RegStudent({required this.id, required this.name, this.gender, this.sportAptitude});

  final String id;
  final String name;
  final String? gender;
  /// ⭐ 2026-12-29 — Santé & Sport : aptitude sportive ('APTE'|'INAPTE'|null)
  /// — EPS de l'élève INAPTE affichée « INAPTE » et exclue des calculs.
  final String? sportAptitude;
  final Map<String, _RegCell> cells = <String, _RegCell>{};
}

/// Ligne élève du registre SECONDAIRE — notes typées INT1/INT2/DS1/DS2
/// (miroir SecondaryRegRow web) + moyennes calculées.
class _SecRow {
  _SecRow({required this.id, required this.name, this.gender});

  final String id;
  final String name;
  final String? gender;
  /// ⭐ 2026-12-29 — Santé & Sport : aptitude sportive ('APTE'|'INAPTE'|null)
  /// — EPS d'un élève INAPTE hors notes/moyennes/rangs (badge « INAPTE »).
  String? sportAptitude;
  final Map<String, ({num? score, bool absent, String? absenceType})> notes =
      <String, ({num? score, bool absent, String? absenceType})>{};
  num? moyInter;
  num? moyenne;

  /// 'PRESENT' · 'ABSENT' (aucune note composée) · 'SICK' · 'MIXED' —
  /// miroir secondaryRowPresence web.
  String get presence {
    const List<String> keys = <String>['INT1', 'INT2', 'DS1', 'DS2'];
    if (keys.isEmpty) return 'PRESENT';
    int present = 0, sick = 0, away = 0;
    for (final String k in keys) {
      final ({num? score, bool absent, String? absenceType})? n = notes[k];
      if (n == null || !n.absent) {
        present++;
      } else if (n.absenceType == 'SICK') {
        sick++;
      } else {
        away++;
      }
    }
    if (present == keys.length) return 'PRESENT';
    if (sick == keys.length) return 'SICK';
    if (sick + away == keys.length) return 'ABSENT';
    return 'MIXED';
  }
}

/// ⭐ 2026-12-16 (PARITÉ WEB — registre/page.tsx:733-750) — Une ligne de la
///    VUE PAR ÉLÈVE : la matière (avec ses notes pour l'élève sélectionné).
class _SecEleveRow {
  const _SecEleveRow({
    required this.subject,
    required this.row,
    required this.moyInter,
    required this.moyenne,
    required this.noteCoef,
    required this.rang,
    required this.coef,
  });

  final ExamEvaluation subject;
  final _SecRow? row;
  final num? moyInter;
  final num? moyenne;
  final num? noteCoef;
  final int rang;
  final num coef;
}

/// ⭐ 2026-12-16 (PARITÉ WEB — registre/page.tsx:679-776) — Données pré-calculées
///    de la VUE PAR ÉLÈVE : élèves du trimestre, lignes matières, totaux du
///    pied de tableau, rang général (ex æquo) et stats de classe.
class _SecEleveData {
  const _SecEleveData({
    required this.students,
    required this.rows,
    required this.selected,
    required this.totalCoef,
    required this.totalNoteCoef,
    required this.moyenneGenerale,
    required this.rangGeneral,
    required this.classAverage,
    required this.best,
    required this.worst,
  });

  /// Élèves du trimestre (union des matières, triés par nom).
  final List<_SecRow> students;
  final List<_SecEleveRow> rows;
  final _SecRow? selected;
  final num? totalCoef;
  final num? totalNoteCoef;
  final num? moyenneGenerale;
  final int rangGeneral;
  final num? classAverage;
  final num? best;
  final num? worst;
}

/// Mappe le type d'une évaluation vers sa clé de note secondaire
/// (INT1 / INT2 / DS1 / DS2), par code OU par libellé — miroir
/// secondaryNoteKey web (codes INT1/INT2/DS1/DS2 et libellés
/// « Interrogation 1/2 », « Devoir surveillé 1/2 »).
String? secondaryNoteKey(String? code, String? name) {
  final String c = (code ?? '').toUpperCase().trim();
  if (c == 'INT1' || c == 'IE1') return 'INT1';
  if (c == 'INT2' || c == 'IE2') return 'INT2';
  if (c == 'DS1') return 'DS1';
  if (c == 'DS2') return 'DS2';
  final String u = (name ?? '').toUpperCase().trim();
  if (u.contains('INTERROGATION') && u.contains('1')) return 'INT1';
  if (u.contains('INTERROGATION') && u.contains('2')) return 'INT2';
  if (u.contains('DEVOIR SURVEILL') && u.contains('1')) return 'DS1';
  if (u.contains('DEVOIR SURVEILL') && u.contains('2')) return 'DS2';
  return null;
}

num? _numOrNull(dynamic v) {
  if (v == null) return null;
  if (v is num) return v;
  return num.tryParse('$v'.replaceAll(',', '.'));
}

/// 15 → « 15 » · 12.5 → « 12.5 ».
String _fmtIn(num v) => v % 1 == 0 ? v.toInt().toString() : v.toString();

/// toFixed(2) tronqué — miroir fmtNote web.
String _fmt2(num v) {
  final String s = v.toStringAsFixed(2);
  if (s.endsWith('.00')) return s.substring(0, s.length - 3);
  if (s.endsWith('0')) return s.substring(0, s.length - 1);
  return s;
}

String _fmtPlain(num v) => _fmtIn(v);

/// Rang avec suffixe français (miroir formatRang web).
String formatRang(int rank, String? gender) {
  if (rank <= 0) return '—';
  if (rank == 1) return gender == 'F' ? '1ère' : '1er';
  return '${rank}ème';
}

int _intIn(String? text) {
  final RegExpMatch? m = RegExp(r'(\d+)').firstMatch(text ?? '');
  return m != null ? int.tryParse(m.group(1)!) ?? 99 : 99;
}

// Ordres pédagogiques des matières (miroir getSubjectOrderIndex web).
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
