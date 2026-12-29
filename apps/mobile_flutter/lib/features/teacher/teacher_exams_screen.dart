import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/auth/academic_year_controller.dart';
import '../../core/auth/user_scope.dart';
import '../../core/auth/year_helpers.dart';
import '../../core/models/models.dart';
import '../../core/theme/helm_motion.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import '../../shared/widgets/presence_by_subject_dialog.dart';
import '../../shared/widgets/student_record_edit_dialog.dart';
// ⭐ 2026-12-12 — mode Rattrapage : modèles partagés avec le module école
import '../school/exams/exams_repository.dart' show RetakeRow, RetakeSheetData;
// ⭐ 2026-12-29 — Santé & Sport : détection matière EPS + aptitude INAPTE.
import '../school/exams/eps_subject.dart';
import 'teacher_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Examens & Notes enseignant — réplique de `/app/teacher/exams/page.tsx` :
//   • MES évaluations : GET /institutional-exams/evaluations?academicYearId&teacherId
//     (teacherId = périmètre autoritaire — miroir lot 222, pas de schoolLevelId) ;
//   • présentation « cartes par classe » → sessions groupées
//     (classe × type × période) → fiche de saisie ;
//   • fiche de saisie : GET /institutional-exams/grades/evaluation/:id,
//     POST /institutional-exams/grades/evaluation/:id/bulk (status DRAFT),
//     POST /institutional-exams/evaluations/:id/open (validation) ;
//   • Maternelle : saisie qualitative TS/S/PS.
// ═══════════════════════════════════════════════════════════════════════════

// ═══════════════════════════════════════════════════════════════════════════
// ⭐ 2026-12-11 — ORDRE D'AFFICHAGE DES MATIÈRES (parité web, demande
// promoteur : « au primaire ça commence par la dictée ») — port Dart exact de
// `getSubjectOrderIndex` (apps/web-app/src/components/exams/GradingSheet.tsx) :
//   · Primaire FR : Communication orale → Dictée → Production d'écrits →
//     Lecture → Mathématiques → Éducation scientifique → Éducation sociale →
//     Arts plastiques → Arts vivants → EPS ;
//   · Maternelle : Santé → Langage/Poésie/Chant… → Corporel → Plastique →
//     Éveil scientifique → Pré-lecture → Pré-math → Pré-écriture ;
//   · Secondaire / hors gabarit : ordre d'origine conservé (index = longueur).
// Correspondance comme le web : égalité stricte OU contient (en majuscules).
// ═══════════════════════════════════════════════════════════════════════════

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
  "EDUCATION POUR LA SANTE", 'ÉDUCATION POUR LA SANTÉ', "EDUCATION POUR LA SANTE ET L'ENVIRONNEMENT",
  'EDUCATION A DES REFLEXES DE SANTE', 'ÉDUCATION À DES RÉFLEXES DE SANTÉ',
  'EXPRESSION ORALE', 'LANGAGE', 'POESIE', 'CHANT', 'COMPTINE', 'CONTE',
  'EXPRESSION CORPORELLE',
  'EXPRESSION PLASTIQUE', 'DESSIN', 'PEINTURE', 'COLORIAGE',
  'EVEIL SCIENTIFIQUE', 'ÉVEIL SCIENTIFIQUE', 'EVEIL SCIENTIFIQUE ET TECHNOLOGIQUE',
  'PRE-LECTURE', 'PRÉ-LECTURE', 'PRELECTURE', 'PRÉLECTURE',
  'PRE-MATHEMATIQUE', 'PRÉ-MATHÉMATIQUE', 'PREMATHEMATIQUE', 'PRÉMATHÉMATIQUE',
  'PRE-ECRITURE', 'PRÉ-ÉCRITURE', 'PREECRITURE', 'PRÉÉCRITURE',
];

/// Index de gabarit d'une matière (port du web) — longueur du gabarit si
/// hors liste (= en fin de tableau, ordre d'origine conservé).
int subjectOrderIndex(String name, {required bool maternelle, required bool primaire}) {
  final String upper = (name).toUpperCase().trim();
  final List<String> order = maternelle
      ? kMaternelleSubjectOrder
      : primaire
          ? kPrimaireSubjectOrder
          : const <String>[];
  for (int i = 0; i < order.length; i++) {
    if (upper == order[i] || upper.contains(order[i])) return i;
  }
  return order.length;
}

class TeacherExamsScreen extends ConsumerStatefulWidget {
  const TeacherExamsScreen({super.key});

  @override
  ConsumerState<TeacherExamsScreen> createState() => _TeacherExamsScreenState();
}

class _TeacherExamsScreenState extends ConsumerState<TeacherExamsScreen> {

  /// Enseignant mono-piste EN (scope serveur) → libellés EN (parité web).
  bool get _isEnglishTrack {
    final UserScope? scope = ref.watch(userScopeProvider);
    return scope != null && scope.isMonoTrack && scope.trackCodes.first == 'EN';
  }

  TeacherRepository? _repo;
  bool _loading = true;
  String? _error;
  List<TeacherExamEvaluation> _evaluations = const <TeacherExamEvaluation>[];

  /// ⭐ 2026-12-12 — MODE RATTRAPAGE (absence/maladie) : bascule en tête de
  /// l'écran (miroir de l'onglet Rattrapage web + module école). En mode
  /// rattrapage, la fiche n'affiche QUE les élèves marqués ABSENT/SICK en
  /// session normale, enregistre via /retakes/…/bulk et VALIDE SANS demande
  /// de déverrouillage (verrouillage ensuite — administration seule).
  bool _retakeMode = false;

  /// ⭐ 2026-12-14 — sous-onglets (miroir web :127 « Mes évaluations |
  ///    Bulletins ») : 'evaluations' | 'bulletins'.
  /// ⭐ 2026-12-17 — « BULLETIN TOUT COURT » (lecture seule) : avec la
  ///    signature automatique (signature enregistrée apposée côté serveur),
  ///    l'enseignant ne signe plus — l'onglet liste les bulletins.
  String _tab = 'evaluations';

  void _toggleRetakeMode() {
    setState(() {
      _retakeMode = !_retakeMode;
      _selectedClass = null;
      _selectedSession = null;
    });
  }

  /// Navigation 3 niveaux (miroir web) : classe → session → fiche de saisie.
  _ClassCard? _selectedClass;
  _SessionGroup? _selectedSession;

  /// ⭐ DOUBLE CASQUETTE / parité web (`user?.teacherId || user.id`) — le
  ///    PROFIL Teacher prime sur l'id du compte User : le backend filtre
  ///    les évaluations par Teacher.id, or un secrétaire-comptable basculé
  ///    en UI enseignant a un user.id ≠ Teacher.id (→ aucune évaluation).
  String get _teacherId {
    final UserModel? user = ref.read(authControllerProvider).user;
    return user?.teacherId ?? user?.id ?? '';
  }
  String? get _yearId => academicYearIdFrom(ref);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // ⭐ FIX « année scolaire introuvable » : attente de la résolution du
    //    contexte global (miroir AcademicYearContext web qui bloque le
    //    layout teacher) — avant, la lecture synchrone au premier montage
    //    tombait sur yearId null → écran vide sans retry.
    final AcademicYearState ys = await ensureAcademicYearFrom(ref);
    final String? yearId = ys.yearId ?? academicYearIdFrom(ref);
    if (yearId == null || yearId.isEmpty) {
      setState(() {
        _loading = false;
        _error = 'Année scolaire introuvable — reconnectez-vous.';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    _repo ??= TeacherRepository(ref.read(apiClientProvider).dio);
    try {
      final List<TeacherExamEvaluation> list = await _repo!.evaluations(
        academicYearId: yearId,
        teacherId: _teacherId,
      );
      if (!mounted) return;
      setState(() {
        _evaluations = list;
        _selectedClass = null;
        _selectedSession = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  /// Regroupement web : classId|typeId|periodId|startDate|endDate.
  List<_SessionGroup> get _groups {
    final Map<String, _SessionGroup> map = <String, _SessionGroup>{};
    for (final TeacherExamEvaluation ev in _evaluations) {
      // ⭐ 2026-12-17 — miroir direction : ignorer les évaluations CANCELLED
      //    (soft-cancel d'une reprogrammation) — la fiche de saisie ne liste
      //    que les matières réellement programmées par l'administration.
      if (ev.status == 'CANCELLED') continue;
      final String classId = ev.classId ?? '_no_class';
      final String typeId = ev.evaluationTypeId ?? '_no_type';
      final String periodId = ev.periodId ?? '_no_period';
      final String sd = ev.startDate ?? ev.evaluationDate ?? '';
      final String ed = ev.endDate ?? ev.startDate ?? ev.evaluationDate ?? '';
      final String key = '$classId|$typeId|$periodId|$sd|$ed';
      final _SessionGroup g = map.putIfAbsent(
        key,
        () => _SessionGroup(
          classId: classId,
          className: ev.className ?? 'Sans classe',
          evaluationTypeId: typeId,
          evaluationTypeName: ev.evaluationTypeName ?? 'Évaluation',
          periodId: periodId,
          periodName: ev.periodName ?? '',
          startDate: ev.startDate,
          endDate: ev.endDate,
          firstEvaluation: ev,
        ),
      );
      if (ev.subjectId != null &&
          ev.subjectName != null &&
          !g.subjects.any((({String? id, String name}) s) => s.id == ev.subjectId)) {
        g.subjects.add((id: ev.subjectId, name: ev.subjectName!));
      }
      // ⭐ Santé & Sport : recense les matières EPS du groupe.
      if (ev.subjectId != null &&
          isEpsSubject(
            code: ev.subjectCode,
            name: ev.subjectName,
            abbreviation: ev.subjectAbbreviation,
          )) {
        g.epsSubjectIds.add(ev.subjectId!);
      }
      g.evaluationIds.add(ev.id);
      g.subjectByEvalId[ev.id] = ev.subjectId;
      g.statuses.add(ev.status);
    }
    final List<_SessionGroup> groups = map.values.toList();
    // ⭐ 2026-12-11 — colonnes matières dans l'ordre du GABARIT WEB (Dictée
    //    d'abord au primaire, etc.), fiche normale ET mode Rattrapage : le
    //    tri est fait à la source (g.subjects) pour que les colonnes de la
    //    fiche et le dialogue « Présence par matière » héritent du même ordre.
    for (final _SessionGroup g in groups) {
      _sortSubjectsWebOrder(g);
    }
    return groups;
  }

  /// ⭐ 2026-12-11 — tri STABLE des matières d'un groupe selon le gabarit web
  ///    (index gabarit, puis position d'origine) — même résultat que le sort
  ///    JS de la GradingSheet (stable) : les matières hors gabarit gardent
  ///    leur ordre d'arrivée en fin de tableau.
  void _sortSubjectsWebOrder(_SessionGroup g) {
    final bool mat = _isMaternelle(g);
    final bool pri = _isPrimaireFr(g);
    final int n = g.subjects.length;
    if (n < 2) return;
    final List<({String? id, String name})> original =
        List<({String? id, String name})>.from(g.subjects);
    final List<int> order = List<int>.generate(n, (int i) => i);
    order.sort((int a, int b) {
      final int oa = subjectOrderIndex(original[a].name,
          maternelle: mat, primaire: pri);
      final int ob = subjectOrderIndex(original[b].name,
          maternelle: mat, primaire: pri);
      if (oa != ob) return oa.compareTo(ob);
      return a.compareTo(b);
    });
    g.subjects
      ..clear()
      ..addAll(<({String? id, String name})>[
        for (final int i in order) original[i],
      ]);
  }

  List<_ClassCard> get _classCards {
    final Map<String, _ClassCard> map = <String, _ClassCard>{};
    for (final _SessionGroup g in _groups) {
      final _ClassCard card = map.putIfAbsent(
        g.classId,
        () => _ClassCard(
            classId: g.classId, className: g.className, groups: <_SessionGroup>[]),
      );
      card.groups.add(g);
    }
    return map.values.toList();
  }

  bool _isMaternelle(_SessionGroup group) {
    final String code = (group.firstEvaluation.classLevelCode ?? '').toUpperCase();
    if (code.contains('MATERN')) return true;
    // ⭐ FIX « enseignant primaire affiché maternel » (retour direction
    //    2026-12-12) : l'ancien fallback « UNE seule évaluation maternelle
    //    dans la liste ⇒ tous les groupes rendus en maternelle » était FAUX
    //    (le niveau dépend de la CLASSE du groupe, jamais des autres
    //    évaluations — parité GradingSheet web l.143-168). Fallback doux :
    //    nom de classe maternelle (PS/MS/GS/TPS) quand le code est absent.
    final String name = (group.firstEvaluation.className ?? '').toUpperCase();
    if (name.contains('MATERN')) return true;
    final RegExp maternelleNames = RegExp(r'\b(TPS|PS|MS|GS)\b');
    return maternelleNames.hasMatch(name.trim());
  }

  /// ⭐ 2026-12-12 — PRIMAIRE piste FR : niveau codé 'PRIMAIRE' (les écoles
  ///    anglophones codent 'PRIMARY' → barèmes numériques EN, pas CM/CP).
  bool _isPrimaireFr(_SessionGroup group) {
    final String code = (group.firstEvaluation.classLevelCode ?? '').toUpperCase();
    if (code.contains('PRIMAIRE')) return true;
    // Fallback nom de classe : CI/CP/CE1/CE2/CM1/CM2 (pas 'PRIMARY').
    final String name = (group.firstEvaluation.className ?? '').toUpperCase();
    if (name.contains('PRIMAIRE') || name.contains('PRIMARY')) {
      return name.contains('PRIMAIRE');
    }
    final RegExp primaireFr = RegExp(r'^(CI|CP|CE1|CE2|CM1|CM2)\b');
    return primaireFr.hasMatch(name.trim());
  }

  /// ⭐ FIX « saisie terminée » à tort (retour terrain 2026-12-14) — parité
  ///    web TeacherGradingSheet l.691-693 : la fiche n'est verrouillée que si
  ///    une évaluation du groupe est SUBMITTED / VALIDATED / LOCKED.
  ///    OPEN_FOR_GRADING = saisie OUVERTE (modifiable) ; PLANNED / DRAFT =
  ///    saisissable aussi. L'ancienne condition
  ///    `!active.every(PLANNED|DRAFT)` verrouillait dès qu'une évaluation
  ///    passait en OPEN_FOR_GRADING → « les notes ne sont plus modifiables »
  ///    alors qu'aucune validation direction n'avait eu lieu.
  bool _isReadOnly(_SessionGroup group) {
    final List<String> active = group.statuses
        .where((String s) => s != 'CANCELLED')
        .toList();
    final bool locked = active
        .any((String s) => s == 'SUBMITTED' || s == 'VALIDATED' || s == 'LOCKED');
    return locked || active.isEmpty;
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (_tab == 'bulletins' && _selectedSession == null) {
      // ⭐ Onglet « Bulletins » (lecture seule — signature automatique).
      body = _TeacherBulletinsView(
        repo: _repo,
        isEnglishTrack: _isEnglishTrack,
      );
    } else if (_selectedSession != null) {
      body = TeacherGradingSheetView(
        repo: _repo,
        group: _selectedSession!,
        isMaternelle: _isMaternelle(_selectedSession!),
        isReadOnly: _isReadOnly(_selectedSession!),
        onBack: () => setState(() => _selectedSession = null),
        onChanged: _load,
        // ⭐ Piste du profil serveur — miroir `language={currentTrack}` web.
        isEnglishTrack: _isEnglishTrack,
        // ⭐ 2026-12-12 — mode Rattrapage (élèves ABSENT/SICK uniquement).
        retakeMode: _retakeMode,
        // ⭐ 2026-12-12 — primaire piste FR → CM/CP/TOTAL en rattrapage.
        isPrimaireFr: _isPrimaireFr(_selectedSession!),
      );
    } else if (_selectedClass != null) {
      body = _ClassGroupsView(
        card: _selectedClass!,
        isEnglishTrack: _isEnglishTrack,
        retakeMode: _retakeMode,
        onBack: () => setState(() => _selectedClass = null),
        onOpenSession: (_SessionGroup g) =>
            setState(() => _selectedSession = g),
      );
    } else {
      body = _ClassCardsView(
        loading: _loading,
        error: _error,
        cards: _classCards,
        retakeMode: _retakeMode,
        onToggleRetakeMode: _toggleRetakeMode,
        onRetry: _load,
        onOpen: (_ClassCard c) => setState(() => _selectedClass = c),
      );
    }

    return AnimatedSwitcher(
      duration: HelmMotion.normal,
      switchInCurve: HelmMotion.entrance,
      transitionBuilder: HelmMotion.switcherTransition,
      child: KeyedSubtree(
        key: ValueKey<String>(
            'exams|$_tab|${_retakeMode ? 'retake' : 'normal'}|${_selectedClass?.classId ?? ''}|${_selectedSession?.classId ?? ''}|${_selectedSession?.evaluationTypeId ?? ''}'),
        child: (_selectedClass == null && _selectedSession == null)
            ? Column(
                children: <Widget>[
                  // ⭐ Sous-onglets « Mes évaluations | Bulletins »
                  //    (miroir web :1440 TABS HEADER) — visibles à la racine.
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: HelmPalette.mist,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: _ModeSegment(
                              label: _tEn(_isEnglishTrack, 'Mes évaluations',
                                  'My evaluations'),
                              icon: Icons.edit_note_outlined,
                              active: _tab == 'evaluations',
                              onTap: () => setState(() => _tab = 'evaluations'),
                            ),
                          ),
                          Expanded(
                            child: _ModeSegment(
                              label: _tEn(_isEnglishTrack,
                                  'Bulletins', 'Report Cards'),
                              icon: Icons.fact_check_outlined,
                              active: _tab == 'bulletins',
                              onTap: () => setState(() => _tab = 'bulletins'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Expanded(child: body),
                ],
              )
            : body,
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Modèles de navigation
// ─────────────────────────────────────────────────────────────────────────────

/// ⭐ 2026-12-12 — segment de la bascule « Notes normales | Rattrapage ».
class _ModeSegment extends StatelessWidget {
  const _ModeSegment({
    required this.label,
    required this.icon,
    required this.active,
    this.activeColor = HelmPalette.navy700,
    this.onTap,
  });

  final String label;
  final IconData icon;
  final bool active;
  final Color activeColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(HelmRadius.field),
      child: Container(
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active ? activeColor : Colors.transparent,
          borderRadius: BorderRadius.circular(HelmRadius.field),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(icon,
                size: 15, color: active ? Colors.white : HelmPalette.graphite500),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: active ? Colors.white : HelmPalette.graphite700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ClassCard {
  const _ClassCard({
    required this.classId,
    required this.className,
    required this.groups,
  });

  final String classId;
  final String className;
  final List<_SessionGroup> groups;
}

class _SessionGroup {
  _SessionGroup({
    required this.classId,
    required this.className,
    required this.evaluationTypeId,
    required this.evaluationTypeName,
    required this.periodId,
    required this.periodName,
    required this.startDate,
    required this.endDate,
    required this.firstEvaluation,
  });

  final String classId;
  final String className;
  final String evaluationTypeId;
  final String evaluationTypeName;
  final String periodId;
  final String periodName;
  final String? startDate;
  final String? endDate;
  final TeacherExamEvaluation firstEvaluation;
  final List<({String? id, String name})> subjects =
      <({String? id, String name})>[];
  final List<String> evaluationIds = <String>[];
  final Map<String, String?> subjectByEvalId = <String, String?>{};
  /// ⭐ 2026-12-29 — Santé & Sport : ids des matières EPS du groupe
  /// (détection isEpsSubject sur code/abréviation/nom de l'évaluation).
  final Set<String> epsSubjectIds = <String>{};
  final List<String> statuses = <String>[];
}

// ─────────────────────────────────────────────────────────────────────────────
// Niveau 1 — cartes par classe
// ─────────────────────────────────────────────────────────────────────────────

class _ClassCardsView extends StatelessWidget {
  const _ClassCardsView({
    required this.loading,
    required this.error,
    required this.cards,
    required this.onRetry,
    required this.onOpen,
    this.retakeMode = false,
    this.onToggleRetakeMode,
  });

  final bool loading;
  final String? error;
  final List<_ClassCard> cards;
  final VoidCallback onRetry;
  final ValueChanged<_ClassCard> onOpen;

  /// ⭐ 2026-12-12 — bascule « Notes normales | Rattrapage » (absence/maladie).
  final bool retakeMode;
  final VoidCallback? onToggleRetakeMode;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'Examens & Notes',
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 3),
              const Text(
                'Mes évaluations et saisie de notes',
                style: TextStyle(fontSize: 11.5, color: HelmPalette.graphite500),
              ),
              const SizedBox(height: 10),
              // ── ⭐ 2026-12-12 — Bascule Notes normales / Rattrapage ──
              // (miroir de l'onglet Rattrapage web + module école : les
              // élèves ABSENT/SICK de la session normale passent leur
              // rattrapage ici, validation directe, sans déverrouillage).
              Container(
                decoration: BoxDecoration(
                  color: HelmPalette.mist,
                  borderRadius: BorderRadius.circular(HelmRadius.field),
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: _ModeSegment(
                        label: 'Notes normales',
                        icon: Icons.edit_note_outlined,
                        active: !retakeMode,
                        onTap: retakeMode ? onToggleRetakeMode : null,
                      ),
                    ),
                    Expanded(
                      child: _ModeSegment(
                        label: 'Rattrapage',
                        icon: Icons.restart_alt_outlined,
                        active: retakeMode,
                        activeColor: const Color(0xFF7C3AED),
                        onTap: !retakeMode ? onToggleRetakeMode : null,
                      ),
                    ),
                  ],
                ),
              ),
              if (retakeMode) ...<Widget>[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF5F3FF),
                    borderRadius: BorderRadius.circular(HelmRadius.field),
                    border: Border.all(color: const Color(0xFFDDD6FE)),
                  ),
                  child: const Text(
                    'Mode RATTRAPAGE — seuls les élèves marqués ABSENT ou '
                    'MALADE en session normale apparaissent. La validation '
                    'reporte la note dans le registre et les bulletins '
                    'AUTOMATIQUEMENT, sans demande de déverrouillage, puis '
                    'verrouille la fiche (administration seule).',
                    style: TextStyle(
                      fontSize: 10.5,
                      color: Color(0xFF6D28D9),
                      height: 1.4,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (loading)
          const HelmCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                ShimmerBox(width: 170, height: 14),
                SizedBox(height: 10),
                ShimmerBox(height: 56, radius: HelmRadius.field),
                SizedBox(height: 8),
                ShimmerBox(height: 56, radius: HelmRadius.field),
              ],
            ),
          )
        else if (error != null)
          ErrorPanel(message: 'Chargement impossible : $error', onRetry: onRetry)
        else if (cards.isEmpty)
          HelmCard(
            padding: const EdgeInsets.all(28),
            child: Column(
              children: <Widget>[
                const Icon(Icons.edit_note_outlined,
                    size: 38, color: HelmPalette.borderInput),
                const SizedBox(height: 10),
                const Text(
                  'Aucune évaluation programmée pour vos classes',
                  textAlign: TextAlign.center,
                  style:
                      TextStyle(fontSize: 13.5, color: HelmPalette.graphite700),
                ),
                const SizedBox(height: 4),
                Text(
                  'Les évaluations programmées par la direction apparaîtront ici.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 12,
                      color: HelmPalette.graphite500.withValues(alpha: 0.85)),
                ),
              ],
            ),
          )
        else
          LayoutBuilder(
            builder: (BuildContext context, BoxConstraints c) {
              final bool wide = c.maxWidth >= 600;
              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: wide ? 2 : 1,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: wide ? 2.8 : 2.6,
                ),
                itemCount: cards.length,
                itemBuilder: (BuildContext context, int i) {
                  final _ClassCard card = cards[i];
                  final int sessionCount = card.groups.length;
                  final Set<String> subjectNames = <String>{
                    for (final _SessionGroup g in card.groups)
                      ...g.subjects.map((({String? id, String name}) s) => s.name),
                  };
                  final Set<String> typeNames = <String>{
                    for (final _SessionGroup g in card.groups) g.evaluationTypeName,
                  };
                  return FadeSlideIn(
                    delay: Duration(milliseconds: i * 40),
                    child: HelmCard(
                      onTap: () => onOpen(card),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              const Icon(Icons.class_outlined,
                                  size: 18, color: HelmPalette.navy700),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  card.className,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: HelmPalette.navy900,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const Icon(Icons.chevron_right,
                                  size: 16, color: HelmPalette.borderInput),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '$sessionCount session(s) programmée(s)',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: HelmPalette.graphite700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Matières : ${subjectNames.isEmpty ? '—' : subjectNames.join(', ')}',
                            style: TextStyle(
                              fontSize: 10.5,
                              color: HelmPalette.graphite500.withValues(alpha: 0.9),
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (typeNames.isNotEmpty) ...<Widget>[
                            const SizedBox(height: 4),
                            Text(
                              'Types : ${typeNames.join(', ')}',
                              style: TextStyle(
                                fontSize: 10.5,
                                color: HelmPalette.graphite500.withValues(alpha: 0.9),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Niveau 2 — sessions de la classe
// ─────────────────────────────────────────────────────────────────────────────

// ── Bilingue fiche enseignant — FR par défaut, EN si piste anglophone
// (miroir du prop `language={currentTrack}` de GradingSheet web).
String _tEn(bool trackEn, String fr, String en) => trackEn ? en : fr;

class _ClassGroupsView extends StatelessWidget {
  const _ClassGroupsView({
    required this.card,
    required this.onBack,
    required this.onOpenSession,
    this.isEnglishTrack = false,
    this.retakeMode = false,
  });

  final _ClassCard card;
  final VoidCallback onBack;
  final ValueChanged<_SessionGroup> onOpenSession;

  /// Piste EN (scope serveur) — libellés anglais.
  final bool isEnglishTrack;

  /// ⭐ 2026-12-12 — mode Rattrapage (bandeau violet + badge session).
  final bool retakeMode;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: <Widget>[
        HelmCard(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: <Widget>[
              IconButton(
                onPressed: onBack,
                icon: const Icon(Icons.arrow_back, size: 20),
                color: HelmPalette.navy700,
                tooltip: _tEn(isEnglishTrack, 'Retour aux classes', 'Back to classes'),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      card.className,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _tEn(isEnglishTrack,
                          '${card.groups.length} session(s) d\u2019évaluation',
                          '${card.groups.length} assessment session(s)'),
                      style: const TextStyle(
                          fontSize: 11.5, color: HelmPalette.graphite500),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (retakeMode)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFF5F3FF),
              borderRadius: BorderRadius.circular(HelmRadius.field),
              border: Border.all(color: const Color(0xFFDDD6FE)),
            ),
            child: const Text(
              'RATTRAPAGE — ouvrez une session : seuls les élèves ABSENT/MALADE '
              'de la session normale apparaissent. « Valider le rattrapage » '
              'reporte la note dans le registre/bulletins et verrouille la fiche.',
              style: TextStyle(
                fontSize: 10.5,
                color: Color(0xFF6D28D9),
                height: 1.4,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ...card.groups.asMap().entries.map((MapEntry<int, _SessionGroup> e) {
          final _SessionGroup g = e.value;
          final bool readonly =
              g.statuses.where((String s) => s != 'CANCELLED').isNotEmpty &&
                  !g.statuses
                      .where((String s) => s != 'CANCELLED')
                      .every((String s) => s == 'PLANNED' || s == 'DRAFT');
          return FadeSlideIn(
            delay: Duration(milliseconds: (e.key * 40).clamp(0, 240)),
            child: HelmCard(
              margin: const EdgeInsets.only(bottom: 10),
              onTap: () => onOpenSession(g),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          g.evaluationTypeName,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.navy900,
                          ),
                        ),
                      ),
                      Container(
                        padding:
                            const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: readonly
                              ? HelmPalette.emerald.withValues(alpha: 0.10)
                              : HelmPalette.gold500.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(HelmRadius.chip),
                        ),
                        child: Text(
                          readonly
                              ? _tEn(isEnglishTrack, 'Saisie termin\u00e9e', 'Grading completed')
                              : _tEn(isEnglishTrack, '\u00c0 saisir', 'To enter'),
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: readonly
                                ? HelmPalette.emeraldDeep
                                : HelmPalette.goldText,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${g.periodName.isNotEmpty ? '${g.periodName} · ' : ''}'
                    '${_dateFR(g.startDate)} → ${_dateFR(g.endDate ?? g.startDate)}',
                    style: const TextStyle(
                        fontSize: 11.5, color: HelmPalette.graphite500),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: g.subjects
                        .map((({String? id, String name}) s) => Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: HelmPalette.mist,
                                borderRadius:
                                    BorderRadius.circular(HelmRadius.chip),
                              ),
                              child: Text(
                                s.name,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: HelmPalette.graphite700,
                                ),
                              ),
                            ))
                        .toList(),
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  static String _dateFR(String? iso) {
    if (iso == null || iso.isEmpty) return '—';
    final DateTime? d = DateTime.tryParse(iso);
    if (d == null) return iso;
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Niveau 3 — fiche de saisie des notes (grille élèves)
// ─────────────────────────────────────────────────────────────────────────────

class TeacherGradingSheetView extends ConsumerStatefulWidget {
  const TeacherGradingSheetView({
    super.key,
    required this.repo,
    required this.group,
    required this.isMaternelle,
    required this.isReadOnly,
    required this.onBack,
    required this.onChanged,
    this.isEnglishTrack = false,
    this.retakeMode = false,
    this.isPrimaireFr = false,
  });

  final TeacherRepository? repo;
  final _SessionGroup group;
  final bool isMaternelle;
  final bool isReadOnly;
  final VoidCallback onBack;
  final VoidCallback onChanged;

  /// ⭐ Parité web (`language={currentTrack}` de GradingSheet) : enseignant
  ///    mono-piste anglophone → libellés EN (piste du périmètre serveur).
  final bool isEnglishTrack;

  /// ⭐ 2026-12-12 — mode Rattrapage : la fiche charge les ÉLIGIBLES uniquement
  ///    (ABSENT/SICK en session normale) via /retakes/evaluations, enregistre
  ///    via /retakes/…/bulk et VALIDE SANS demande de déverrouillage
  ///    (validation → report auto registre/bulletins + verrouillage admin).
  final bool retakeMode;

  /// ⭐ 2026-12-12 — PRIMAIRE piste FR (classe codée 'PRIMAIRE', pas 'PRIMARY')
  ///    : en rattrapage, saisie CM /18 + CP /2 + total (miroir web RetakeSheet).
  final bool isPrimaireFr;

  /// Helper bilingue local (fr par défaut).
  String _l(String fr, String en) => isEnglishTrack ? en : fr;

  @override
  ConsumerState<TeacherGradingSheetView> createState() =>
      _TeacherGradingSheetViewState();
}

class _TeacherGradingSheetViewState extends ConsumerState<TeacherGradingSheetView> {
  bool _loading = true;
  String? _error;
  List<_GradeRow> _rows = <_GradeRow>[];
  bool _saving = false;
  String? _actionError;

  // ⭐ 2026-12-23 (demande promoteur) — SAUVEGARDE AUTOMATIQUE toutes les
  //    10 secondes pendant la saisie des notes : dès qu'une modification est
  //    détectée (frappe, bascule absence, statut par matière), un enregistrement
  //    DRAFT silencieux part vers le serveur — même chaîne que le bouton
  //    « Enregistrer » (bulk par évaluation), sans SnackBar ni rechargement
  //    (le focus de saisie est préservé). Le résultat est affiché en barre
  //    épinglée (« Sauvegarde auto · 14:32:05 »). L'utilisateur garde la main :
  //    le bouton Enregistrer / Valider fonctionnent comme avant.
  Timer? _autoSaveTimer;
  bool _dirty = false;
  String? _autoSavedAtLabel; // « 14:32:05 » du dernier enregistrement auto réussi
  String? _autoSaveError; // erreur du dernier tick auto (affichée discrètement)

  bool get _autoSaveEnabled => !widget.isReadOnly && widget.repo != null;

  // ⭐ Mode rattrapage : état de verrouillage dérivé des retakes chargés.
  bool _retakeHasRecords = false;
  bool _retakeAllValidated = true;
  final Set<String> _retakeEvalsWithRecords = <String>{};

  bool get _retakeLocked =>
      widget.retakeMode && _retakeHasRecords && _retakeAllValidated;

  void _markDirty() {
    // Sans setState : la frappe ne re-dessine PAS la carte (focus conservé),
    // le Timer périodique s'occupe de l'enregistrement.
    _dirty = true;
  }

  void _startAutoSaveTimer() {
    if (!_autoSaveEnabled) return;
    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer.periodic(const Duration(seconds: 10), (_) => _tickAutoSave());
  }

  void _tickAutoSave() {
    if (!mounted) return;
    if (!_dirty || _saving || _loading || _error != null) return;
    if (widget.isReadOnly || widget.repo == null) return;
    // Fiche verrouillée (rattrapage entièrement validé) : rien à sauver.
    if (_retakeLocked) return;
    _save(submit: false, silent: true);
  }

  @override
  void initState() {
    super.initState();
    _load();
    _startAutoSaveTimer();
  }

  @override
  void dispose() {
    _autoSaveTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (widget.retakeMode) {
        // ── ⭐ MODE RATTRAPAGE : UN SEUL appel batch — les élèves éligibles
        //    (ABSENT/SICK en session normale) avec leur note de rattrapage
        //    éventuelle. Une ligne par élève, cellules UNIQUEMENT pour les
        //    matières où il était absent/malade.
        final Map<String, RetakeSheetData>? batch =
            await widget.repo!.retakeSheetsBatch(widget.group.evaluationIds);
        if (batch == null) {
          throw Exception('Fiches de rattrapage indisponibles (serveur injoignable)');
        }
        // ⭐ reset de l'état de verrouillage (recharge après save/validate).
        _retakeEvalsWithRecords.clear();
        _retakeAllValidated = true;
        final Map<String, _GradeRow> byStudent = <String, _GradeRow>{};
        for (final String evId in widget.group.evaluationIds) {
          final String? subjectId = widget.group.subjectByEvalId[evId];
          final RetakeSheetData? sheet = batch[evId];
          if (subjectId == null || sheet == null) continue;
          if (sheet.hasRetakes) {
            _retakeEvalsWithRecords.add(evId);
            if (!sheet.allValidated) _retakeAllValidated = false;
          }
          for (final RetakeRow r in sheet.rows) {
            final _GradeRow row = byStudent.putIfAbsent(
              r.studentId,
              () => _GradeRow(
                studentId: r.studentId,
                studentName: r.studentName,
                matricule: r.matricule,
              ),
            );
            // ⭐ 2026-12-29 — Santé & Sport : élève INAPTE en EPS → aucune
            // cellule saisissable (défensif — le serveur exclut déjà les
            // inaptes des fiches de rattrapage).
            if (subjectId != null &&
                widget.group.epsSubjectIds.contains(subjectId) &&
                isSportInapte(r.sportAptitude)) {
              row.inapteSubjectIds.add(subjectId);
              continue;
            }
            row.scores[subjectId] = (
              score: r.score,
              qualitative: r.qualitativeCode,
              // ⭐ en rattrapage, « absent » = encore absent/malade AU
              //    rattrapage (le Grade original reste alors en absence).
              absent: r.retakeAbsent,
              absenceType: r.retakeAbsenceType ?? (r.retakeAbsent ? 'ABSENT' : null),
              // ⭐ composantes primaire FR : CM /18 + CP /2 (miroir web)
              cm: r.cm,
              cp: r.cp,
            );
          }
        }
        _retakeHasRecords = _retakeEvalsWithRecords.isNotEmpty;
        if (!_retakeHasRecords) _retakeAllValidated = true;
        final List<_GradeRow> rows = byStudent.values.toList()
          ..sort((a, b) => a.studentName.compareTo(b.studentName));
        if (!mounted) return;
        setState(() {
          _rows = rows;
          _loading = false;
        });
        return;
      }
      // Une fiche de notes PAR évaluation du groupe (chaque évaluation = une matière).
      final Map<String, List<GradeStudentRow>> sheets = <String, List<GradeStudentRow>>{};
      for (final String evId in widget.group.evaluationIds) {
        try {
          sheets[evId] = await widget.repo!.gradingSheet(evId);
        } catch (_) {
          sheets[evId] = const <GradeStudentRow>[];
        }
      }
      // Fusion : une ligne par élève, notes par matière.
      final Map<String, _GradeRow> byStudent = <String, _GradeRow>{};
      for (final String evId in widget.group.evaluationIds) {
        final String? subjectId = widget.group.subjectByEvalId[evId];
        if (subjectId == null) continue;
        for (final GradeStudentRow g in sheets[evId] ?? const <GradeStudentRow>[]) {
          final _GradeRow row = byStudent.putIfAbsent(
            g.studentId,
            () => _GradeRow(
              studentId: g.studentId,
              studentName: g.studentName,
              matricule: g.matricule,
            ),
          );
          // ⭐ 2026-12-29 — Santé & Sport : élève INAPTE en EPS → cellule
          //    « INAPTE » rouge, NON saisissable (aucune entrée dans scores →
          //    aucune sauvegarde, et l'EPS est exclue de ses moyennes).
          if (widget.group.epsSubjectIds.contains(subjectId) &&
              isSportInapte(g.sportAptitude)) {
            row.inapteSubjectIds.add(subjectId);
            continue;
          }
          row.scores[subjectId] = (
            score: g.score,
            qualitative: g.qualitativeCode,
            absent: g.isAbsent,
            // ⭐ 2026-12-12 — Cas de maladie (parité web/school) : ABSENT/SICK.
            absenceType: g.absenceType ?? (g.isAbsent ? 'ABSENT' : null),
            // ⭐ FIX fiche normale primaire : CM/CP PRÉ-REMPLIS depuis l'API
            //    (miroir web GradingSheet — la fiche normale du primaire FR a
            //    les mêmes colonnes CM/CP que le rattrapage ; avant, elles
            //    restaient vides même avec des notes enregistrées).
            cm: g.cm,
            cp: g.cp,
          );
        }
      }
      final List<_GradeRow> rows = byStudent.values.toList()
        ..sort((a, b) => a.studentName.compareTo(b.studentName));
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  /// Heure locale « HH:MM:SS » pour l'indicateur de sauvegarde automatique.
  String _nowLabel() {
    final DateTime n = DateTime.now();
    return '${n.hour.toString().padLeft(2, '0')}'
        ':${n.minute.toString().padLeft(2, '0')}'
        ':${n.second.toString().padLeft(2, '0')}';
  }

  /// Enregistrement de la fiche. ⭐ 2026-12-23 — `silent: true` = SAUVEGARDE
  /// AUTOMATIQUE (Timer 10 s) : mêmes requêtes bulk que le bouton, mais
  /// SANS SnackBar, SANS rechargement (le focus de saisie est préservé) et
  /// avec un retour discret dans la barre épinglée (heure du dernier
  /// enregistrement auto, ou l'erreur du tick).
  Future<void> _save({required bool submit, bool silent = false}) async {
    if (_saving) return;
    if (submit) {
      final bool? yes = await showDialog<bool>(
        context: context,
        builder: (BuildContext ctx) => AlertDialog(
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(HelmRadius.dialog)),
          title: Text(
            widget.retakeMode
                ? _tEn(widget.isEnglishTrack,
                    'Valider le rattrapage de ${widget.group.className} ?',
                    'Validate the make-up session for ${widget.group.className} ?')
                : _tEn(widget.isEnglishTrack,
                    'Valider la saisie des notes de ${widget.group.className} ?',
                    'Submit grades for ${widget.group.className} ?'),
            style: const TextStyle(fontSize: 16),
          ),
          content: Text(
            widget.retakeMode
                ? _tEn(widget.isEnglishTrack,
                    'Les notes de rattrapage seront reportées dans les notes '
                    'originales — le registre des notes et les bulletins se '
                    'mettent à jour AUTOMATIQUEMENT. Aucune demande de '
                    'déverrouillage n\u2019est nécessaire : la fiche sera '
                    'verrouillée et seule l\u2019administration pourra la modifier.',
                    'Make-up marks will be written to the original grades — '
                    'the register and report cards update AUTOMATICALLY. No '
                    'unlock request is needed: the sheet will be locked and '
                    'only the administration can edit it.')
                : _tEn(widget.isEnglishTrack,
                    'Les notes seront transmises \u00e0 l\u2019Espace P\u00e9dagogique pour signature '
                    'et soumission au directeur. Vous ne pourrez plus les modifier.',
                    'Grades will be sent to the Pedagogical Space for signature '
                    'and submitted to the Head teacher. You will not be able to edit them anymore.'),
            style: TextStyle(fontSize: 13, height: 1.4),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(_tEn(widget.isEnglishTrack, 'Annuler', 'Cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(
                  widget.retakeMode
                      ? _tEn(widget.isEnglishTrack, 'Valider le rattrapage', 'Validate make-up')
                      : _tEn(widget.isEnglishTrack, 'Valider', 'Submit'),
                  style: TextStyle(color: HelmPalette.navy700)),
            ),
          ],
        ),
      );
      if (yes != true) return;
    }
    setState(() {
      _saving = true;
      if (silent) {
        _autoSaveError = null;
      } else {
        _actionError = null;
      }
    });
    try {
      if (widget.retakeMode) {
        // ── ⭐ MODE RATTRAPAGE : enregistrement via /retakes/…/bulk puis
        //    VALIDATION DIRECTE (aucune demande de déverrouillage) — le
        //    backend reporte la note dans le Grade original (registre /
        //    bulletins auto) et verrouille la fiche (administration seule).
        final bool useCmCp =
            widget.isPrimaireFr && !widget.isEnglishTrack;
        for (final String evId in widget.group.evaluationIds) {
          final String? subjectId = widget.group.subjectByEvalId[evId];
          if (subjectId == null) continue;
          final List<Map<String, dynamic>> retakes = <Map<String, dynamic>>[];
          for (final _GradeRow row in _rows) {
            final GradeCell? cell = row.scores[subjectId];
            if (cell == null) continue;
            // ⭐ Santé & Sport : EPS d'un élève INAPTE → jamais sauvegardée.
            if (row.inapteSubjectIds.contains(subjectId)) continue;
            if (cell.score == null && cell.qualitative == null && !cell.absent
                && cell.cm == null && cell.cp == null) {
              continue;
            }
            // ⭐ primaire FR : score = CM + CP (les colonnes CM/CP sont
            //    obligatoires à la saisie — miroir web RetakeSheet).
            final num? effectiveScore = cell.absent
                ? null
                : (useCmCp && (cell.cm != null || cell.cp != null)
                    ? (cell.cm ?? 0) + (cell.cp ?? 0)
                    : cell.score);
            retakes.add(<String, dynamic>{
              'studentId': row.studentId,
              // ⭐ en rattrapage : absent = encore ABSENT/MALADE à la séance.
              'score': effectiveScore,
              'qualitativeCode': cell.absent ? null : cell.qualitative,
              'isAbsent': cell.absent,
              'absenceType': cell.absent ? (cell.absenceType ?? 'ABSENT') : null,
              if (useCmCp) ...<String, dynamic>{
                'cm': cell.absent ? null : cell.cm,
                'cp': cell.absent ? null : cell.cp,
              },
              'maxScore': widget.group.firstEvaluation.maxScore,
              'comment': '',
            });
          }
          if (retakes.isNotEmpty) {
            await widget.repo!.saveRetakesBulk(evId, retakes);
          }
        }
        if (submit) {
          // Valider TOUTES les évaluations du groupe qui portent des notes de
          // rattrapage (y compris celles enregistrées lors de visites
          // précédentes — le backend convertit tous les DRAFT en VALIDATED).
          final Set<String> targets = _retakeEvalsWithRecords.isNotEmpty
              ? _retakeEvalsWithRecords
              : widget.group.evaluationIds.toSet();
          for (final String evId in targets) {
            await widget.repo!.validateRetakes(evId);
          }
        }
        if (!mounted) return;
        setState(() => _saving = false);
        if (silent) {
          // Sauvegarde automatique réussie (rattrapage) — retour discret.
          setState(() {
            _dirty = false;
            _autoSavedAtLabel = _nowLabel();
          });
          return;
        }
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            submit
                ? 'Rattrapage validé — registre et bulletins mis à jour '
                    'automatiquement, fiche verrouillée'
                : 'Rattrapage enregistré',
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
          backgroundColor: HelmPalette.navy900,
        ));
        if (submit) {
          widget.onChanged();
          widget.onBack();
        } else {
          _load();
        }
        return;
      }
      for (final String evId in widget.group.evaluationIds) {
        final String? subjectId = widget.group.subjectByEvalId[evId];
        if (subjectId == null) continue;
        // ⭐ 2026-12-12 — ADAPTATION PAR NIVEAU (miroir web GradingSheet) :
        //    primaire piste FR → CM/CP obligatoires, score = CM + CP ;
        //    maternelle → qualitativeCode TS/S/PS ; secondaire / EN → score.
        final bool useCmCp =
            widget.isPrimaireFr && !widget.isEnglishTrack;
        final List<Map<String, dynamic>> grades = <Map<String, dynamic>>[];
        for (final _GradeRow row in _rows) {
          final GradeCell? cell = row.scores[subjectId];
          if (cell == null) continue;
          // ⭐ Santé & Sport : EPS d'un élève INAPTE → jamais sauvegardée.
          if (row.inapteSubjectIds.contains(subjectId)) continue;
          if (cell.score == null && cell.qualitative == null && !cell.absent
              && !(useCmCp && (cell.cm != null || cell.cp != null))) {
            continue;
          }
          grades.add(<String, dynamic>{
            'studentId': row.studentId,
            'subjectId': subjectId,
            if (useCmCp) ...<String, dynamic>{
              'cm': cell.absent ? null : cell.cm,
              'cp': cell.absent ? null : cell.cp,
              // Primaire : score = CM + CP (miroir web).
              'score': cell.absent
                  ? null
                  : ((cell.cm ?? 0) + (cell.cp ?? 0)),
            }
            else
              'score': cell.score,
            'qualitativeCode': cell.qualitative,
            // ⭐ 2026-12-12 — isAbsent=true pour ABSENT et SICK, absenceType
            //    distingue les deux (mêmes règles que le web / module école).
            'isAbsent': cell.absent,
            'absenceType': cell.absent ? (cell.absenceType ?? 'ABSENT') : null,
            'comment': '',
            'status': 'DRAFT',
          });
        }
        if (grades.isEmpty) continue;
        await widget.repo!.saveGradesBulk(evId, grades);
      }
      if (submit) {
        for (final String evId in widget.group.evaluationIds) {
          try {
            await widget.repo!.openEvaluation(evId);
          } catch (_) {
            // Idempotent côté web : déjà ouverte → ignoré.
          }
        }
      }
      if (!mounted) return;
      setState(() => _saving = false);
      if (silent) {
        // ⭐ Sauvegarde automatique réussie : on marque le tick comme propre
        //    et on affiche l'heure — AUCUN rechargement (les _rows courants
        //    restent la source de la saisie en cours, le focus est préservé).
        setState(() {
          _dirty = false;
          _autoSavedAtLabel = _nowLabel();
        });
        return;
      }
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(
          submit ? 'Notes validées' : 'Notes enregistrées',
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
        ),
        backgroundColor: HelmPalette.navy900,
      ));
      if (submit) {
        widget.onChanged();
        widget.onBack();
      } else {
        _load();
      }
    } catch (e) {
      if (!mounted) return;
      if (silent) {
        // Échec de la sauvegarde auto : discret (barre épinglée), la saisie
        // n'est PAS interrompue — le tick suivant réessaiera (toujours dirty).
        setState(() {
          _saving = false;
          _autoSaveError = e.toString();
        });
        return;
      }
      setState(() {
        _saving = false;
        _actionError = e.toString();
      });
    }
  }

  /// ⭐ 2026-12-11 — Modal paysage « Corriger la fiche élève » (miroir du
  /// StudentNameEditModal web / GradingSheet) : erreur de nom repérée pendant
  /// la saisie → correction immédiate (nom, sexe, téléphone parent),
  /// persistée en base et propagée partout (fiches, registre, bulletins…).
  /// Disponible quel que soit le mode, même lecture seule — c'est une
  /// correction de la FICHE élève, pas une saisie de notes.
  Future<void> _editStudentRecord(_GradeRow row) async {
    final StudentRecordEditResult? result = await showStudentRecordEditDialog(
      context,
      ref: ref,
      studentId: row.studentId,
      studentName: row.studentName,
      matricule: row.matricule,
    );
    if (result == null) return;
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      content: Text(
        'Fiche de l\'élève mise à jour — effectif partout'
        '${result.savedPhones > 0 ? ' · ${result.savedPhones} téléphone(s) parent enregistré(s)' : ''}'
        '${result.createdGuardian ? ' · 1 parent ajouté' : ''}',
        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
      ),
      backgroundColor: HelmPalette.navy900,
    ));
    // Le nom est recalculé côté serveur (« NOM Prénom ») — recharge la fiche.
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final _SessionGroup group = widget.group;
    final String dates = group.startDate != null && group.startDate!.isNotEmpty
        ? ' · ${_dateFR(group.startDate)} → ${_dateFR(group.endDate ?? group.startDate)}'
        : '';
    // ⭐ Mode rattrapage : verrouillage dérivé des retakes (validés) ; mode
    //    normal : verrouillage par statut d'évaluation (comportement inchangé).
    final bool readOnly =
        widget.retakeMode ? _retakeLocked : widget.isReadOnly;
    // ⭐ FIX demande direction (2026-12-14) : « Enregistrer / Valider la
    //    saisie » doit rester VISIBLE sans scroller jusqu'en bas de la fiche
    //    (classes de 40+ élèves). La liste défile, la barre d'actions est
    //    épinglée sous la fiche (comportement demandé, UX web).
    final Widget list = ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: <Widget>[
        HelmCard(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: <Widget>[
              IconButton(
                onPressed: widget.onBack,
                icon: const Icon(Icons.arrow_back, size: 20),
                color: HelmPalette.navy700,
                tooltip: 'Retour aux sessions',
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      widget.retakeMode
                          ? 'Rattrapage — ${group.className} · ${group.evaluationTypeName}'
                          : '${group.className} · ${group.evaluationTypeName}',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${group.periodName.isNotEmpty ? '${group.periodName}$dates' : dates.isNotEmpty ? dates.substring(3) : ''}'
                      ' · ${group.subjects.length} matière(s) · ${_rows.length} ${widget.retakeMode ? 'élève(s) concerné(s)' : 'élève(s)'}',
                      style: const TextStyle(
                          fontSize: 11, color: HelmPalette.graphite500),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (widget.retakeMode) ...<Widget>[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: readOnly
                  ? const Color(0xFFFEF2F2)
                  : const Color(0xFFF5F3FF),
              border: Border.all(
                  color: readOnly
                      ? const Color(0xFFFECACA)
                      : const Color(0xFFDDD6FE)),
              borderRadius: BorderRadius.circular(HelmRadius.field),
            ),
            child: Text(
              readOnly
                  ? _tEn(widget.isEnglishTrack,
                      'Rattrapage validé et verrouillé — la note a été reportée '
                      'dans le registre des notes et les bulletins '
                      'automatiquement. Seule l\u2019administration peut modifier.',
                      'Make-up validated & locked — marks automatically applied '
                      'to the register and report cards. Only the administration '
                      'can edit.')
                  : _tEn(widget.isEnglishTrack,
                      'Mode RATTRAPAGE — seuls les élèves marqués ABSENT/MALADE '
                      'en session normale apparaissent. « Valider le rattrapage » '
                      'reporte la note dans le registre/bulletins AUTOMATIQUEMENT, '
                      'sans demande de déverrouillage.',
                      'MAKE-UP MODE — only pupils marked ABSENT/SICK in the '
                      'normal session appear. « Validate make-up » writes the '
                      'mark to the register/report cards AUTOMATICALLY — no '
                      'unlock request needed.'),
              style: TextStyle(
                  fontSize: 11.5,
                  height: 1.4,
                  color: readOnly
                      ? const Color(0xFFB91C1C)
                      : const Color(0xFF6D28D9)),
            ),
          ),
        ]
        else if (widget.isReadOnly) ...<Widget>[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: HelmPalette.emerald.withValues(alpha: 0.08),
              border:
                  Border.all(color: HelmPalette.emerald.withValues(alpha: 0.35)),
              borderRadius: BorderRadius.circular(HelmRadius.field),
            ),
            child: Text(
              _tEn(widget.isEnglishTrack,
                  'Saisie termin\u00e9e \u2014 les notes ne sont plus modifiables (\u00e9valuation d\u00e9j\u00e0 valid\u00e9e).',
                  'Grading completed \u2014 grades are locked (evaluation already validated).'),
              style: TextStyle(
                  fontSize: 11.5, height: 1.4, color: HelmPalette.emeraldDeep),
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (_loading)
          const HelmCard(
            child: Column(
              children: <Widget>[
                ShimmerBox(height: 44, radius: HelmRadius.field),
                SizedBox(height: 8),
                ShimmerBox(height: 44, radius: HelmRadius.field),
                SizedBox(height: 8),
                ShimmerBox(height: 44, radius: HelmRadius.field),
              ],
            ),
          )
        else if (_error != null)
          ErrorPanel(message: _tEn(widget.isEnglishTrack, 'Chargement impossible : $_error', 'Could not load: $_error'), onRetry: _load)
        else if (_rows.isEmpty)
          HelmCard(
            padding: const EdgeInsets.all(28),
            child: Column(
              children: <Widget>[
                const Icon(Icons.people_outline,
                    size: 38, color: HelmPalette.borderInput),
                const SizedBox(height: 10),
                Text(
                  widget.retakeMode
                      ? _tEn(widget.isEnglishTrack,
                          'Aucun élève marqué ABSENT ou MALADE en session normale '
                          'pour cette évaluation — rien à rattraper.',
                          'No pupil marked ABSENT/SICK in the normal session for '
                          'this assessment — nothing to make up.')
                      : _tEn(widget.isEnglishTrack,
                          'Aucun \u00e9l\u00e8ve inscrit dans cette classe',
                          'No student enrolled in this class'),
                  textAlign: TextAlign.center,
                  style:
                      TextStyle(fontSize: 13.5, color: HelmPalette.graphite700),
                ),
              ],
            ),
          )
        else ...<Widget>[
          ..._rows.asMap().entries.map((MapEntry<int, _GradeRow> e) {
            final _GradeRow row = e.value;
            return FadeSlideIn(
              delay: Duration(milliseconds: (e.key * 30).clamp(0, 240)),
              child: _StudentGradeCard(
                row: row,
                subjects: group.subjects,
                isMaternelle: widget.isMaternelle,
                isEnglishTrack: widget.isEnglishTrack,
                isReadOnly: readOnly,
                // ⭐ 2026-12-12 — PRIMAIRE FR : colonnes CM/CP/TOTAL en mode
                //    NORMAL comme en rattrapage (miroir web GradingSheet — le
                //    niveau commande la fiche, pas le mode).
                useCmCp: widget.isPrimaireFr && !widget.isEnglishTrack,
                // ⭐ Barème dynamique de l'évaluation (hint « /max »).
                maxScore: widget.group.firstEvaluation.maxScore,
                // ⭐ 2026-12-11 — crayon « Corriger la fiche élève » (parité
                //    web StudentNameCell) — disponible même en lecture seule.
                onEditRecord: () => _editStudentRecord(row),
                // ⭐ 2026-12-23 — chaque frappe arme la sauvegarde auto 10 s.
                onDirty: _markDirty,
              ),
            );
          }),
        ],
      ],
    );
    // ⭐ Barre d'actions ÉPINGLÉE — visible en permanence pendant la saisie
    //    (plus besoin de défiler jusqu'au bas de la fiche). Masquée pendant
    //    le chargement, en erreur, ou s'il n'y a aucun élève.
    return Column(
      children: <Widget>[
        Expanded(child: list),
        if (!readOnly &&
            !_loading &&
            _error == null &&
            _rows.isNotEmpty)
          _pinnedActions(),
      ],
    );
  }

  /// Barre d'actions bas de fiche — « Enregistrer » + « Valider la saisie »
  /// (ou leurs équivalents rattrapage), fond blanc + ombre, SafeArea.
  Widget _pinnedActions() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 10,
            offset: const Offset(0, -3),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (_actionError != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    _tEn(widget.isEnglishTrack,
                        'Enregistrement impossible : $_actionError',
                        'Could not save: $_actionError'),
                    style: const TextStyle(
                        fontSize: 11.5, color: HelmPalette.crimson500),
                  ),
                ),
              // ⭐ 2026-12-23 (demande promoteur) — indicateur de SAUVEGARDE
              //    AUTOMATIQUE (10 s) : discret, sous les boutons — l'enseignant
              //    voit quand ses notes ont été enregistrées en base.
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: <Widget>[
                    Icon(
                      _autoSaveError != null
                          ? Icons.error_outline
                          : (_dirty || _saving
                              ? Icons.cloud_sync_outlined
                              : Icons.cloud_done_outlined),
                      size: 13,
                      color: _autoSaveError != null
                          ? HelmPalette.crimson500
                          : (_dirty || _saving
                              ? const Color(0xFFB45309)
                              : const Color(0xFF047857)),
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        _autoSaveError != null
                            ? _tEn(widget.isEnglishTrack,
                                'Sauvegarde auto impossible — réessai toutes les 10 s : $_autoSaveError',
                                'Auto-save failed — retry every 10 s: $_autoSaveError')
                            : (_dirty || _saving
                                ? _tEn(widget.isEnglishTrack,
                                    'Sauvegarde automatique en cours (toutes les 10 s)…',
                                    'Auto-saving (every 10 s)…')
                                : (_autoSavedAtLabel != null
                                    ? _tEn(widget.isEnglishTrack,
                                        'Sauvegarde automatique active — dernières notes enregistrées à $_autoSavedAtLabel',
                                        'Auto-save on — last saved at $_autoSavedAtLabel')
                                    : _tEn(widget.isEnglishTrack,
                                        'Sauvegarde automatique active toutes les 10 secondes',
                                        'Auto-save every 10 seconds'))),
                        style: TextStyle(
                            fontSize: 10.5,
                            color: _autoSaveError != null
                                ? HelmPalette.crimson500
                                : (_dirty || _saving
                                    ? const Color(0xFFB45309)
                                    : const Color(0xFF047857))),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              Row(
                children: <Widget>[
                  Expanded(
                    child: GradientButton(
                      label: widget.retakeMode
                          ? _tEn(widget.isEnglishTrack, 'Enregistrer le rattrapage', 'Save make-up')
                          : _tEn(widget.isEnglishTrack, 'Enregistrer', 'Save'),
                      icon: Icons.save_outlined,
                      loading: _saving,
                      onPressed: () => _save(submit: false),
                      height: 44,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: GradientButton(
                      label: widget.retakeMode
                          ? _tEn(widget.isEnglishTrack, 'Valider le rattrapage', 'Validate make-up')
                          : _tEn(widget.isEnglishTrack, 'Valider la saisie', 'Submit grades'),
                      icon: widget.retakeMode
                          ? Icons.verified_outlined
                          : Icons.check_circle_outline,
                      loading: _saving,
                      gradient: widget.retakeMode
                          ? const LinearGradient(
                              colors: <Color>[Color(0xFF8B5CF6), Color(0xFF6D28D9)],
                            )
                          : const LinearGradient(
                              colors: <Color>[HelmPalette.emerald, HelmPalette.emeraldDeep],
                            ),
                      onPressed: () => _save(submit: true),
                      height: 44,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _dateFR(String? iso) {
    if (iso == null || iso.isEmpty) return '—';
    final DateTime? d = DateTime.tryParse(iso);
    if (d == null) return iso;
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  }
}

/// Cellule de note d'une matière — ⭐ 2026-12-12 : cm/cp ajoutés pour la
/// saisie PRIMAIRE FR du RATTRAPAGE (CM /18 + CP /2 + total, miroir web
/// RetakeSheet ; piste EN → saisie numérique simple).
typedef GradeCell = ({
  num? score,
  String? qualitative,
  bool absent,
  String? absenceType,
  num? cm,
  num? cp,
});

class _GradeRow {
  _GradeRow({
    required this.studentId,
    required this.studentName,
    this.matricule,
  });

  final String studentId;
  final String studentName;
  final String? matricule;
  final Map<String, GradeCell> scores = <String, GradeCell>{};
  /// ⭐ 2026-12-29 — Santé & Sport : matières EPS où cet élève est INAPTE →
  /// cellule « INAPTE » rouge non saisissable, aucune sauvegarde (aucune
  /// entrée dans [scores] pour ces matières).
  final Set<String> inapteSubjectIds = <String>{};
}

class _StudentGradeCard extends ConsumerStatefulWidget {
  const _StudentGradeCard({
    required this.row,
    required this.subjects,
    required this.isMaternelle,
    required this.isEnglishTrack,
    required this.isReadOnly,
    required this.onEditRecord,
    this.useCmCp = false,
    this.maxScore = 20,
    this.onDirty,
  });

  final _GradeRow row;
  final List<({String? id, String name})> subjects;
  final bool isMaternelle;

  /// ⭐ 2026-12-11 — piste anglophone : libellés EN des boutons d'en-tête
  /// (crayon « Corriger la fiche », D « Détailler la présence »). Le champ
  /// manquait → build release 1.0.39+47 cassé (getter undefined).
  final bool isEnglishTrack;

  final bool isReadOnly;

  /// ⭐ 2026-12-12 — PRIMAIRE piste FR : colonnes CM /18 + CP /2 + TOTAL
  /// calculé — en mode NORMAL comme en rattrapage (miroir web GradingSheet,
  /// où la fiche primaire a toujours les colonnes CM/CP).
  final bool useCmCp;

  /// ⭐ Barème de l'évaluation (hint du champ numérique — miroir web).
  final num maxScore;

  /// ⭐ 2026-12-11 — crayon « Corriger la fiche élève » (parité web).
  final VoidCallback onEditRecord;

  /// ⭐ 2026-12-23 (demande promoteur) — signalé à CHAQUE modification de la
  ///    saisie (frappe, CM/CP, bascule absence, statut par matière) pour
  ///    armer la sauvegarde automatique des notes (Timer 10 s du parent).
  final VoidCallback? onDirty;

  @override
  ConsumerState<_StudentGradeCard> createState() => _StudentGradeCardState();
}

class _StudentGradeCardState extends ConsumerState<_StudentGradeCard> {
  /// Contrôleurs de saisie par matière — instables à chaque rebuild sinon
  /// (perte du focus au clavier numérique pendant la frappe).
  final Map<String, TextEditingController> _ctrls =
      <String, TextEditingController>{};

  /// ⭐ 2026-12-12 — composantes CM / CP du rattrapage primaire FR.
  final Map<String, TextEditingController> _cmCtrls =
      <String, TextEditingController>{};
  final Map<String, TextEditingController> _cpCtrls =
      <String, TextEditingController>{};

  @override
  void didUpdateWidget(covariant _StudentGradeCard old) {
    super.didUpdateWidget(old);
    if (!identical(old.row, widget.row)) {
      // Rechargement après enregistrement : on resynchronise les champs.
      for (final ({String? id, String name}) subject in widget.subjects) {
        final String subjectId = subject.id ?? '';
        final TextEditingController? c = _ctrls[subjectId];
        if (c == null) continue;
        final GradeCell? cell =
            widget.row.scores[subjectId];
        final String text = cell == null || cell.score == null
            ? ''
            : _fmt(cell.score!);
        if (c.text != text) c.text = text;
        final TextEditingController? cmC = _cmCtrls[subjectId];
        if (cmC != null) {
          final String cmText = cell == null || cell.cm == null ? '' : _fmt(cell.cm!);
          if (cmC.text != cmText) cmC.text = cmText;
        }
        final TextEditingController? cpC = _cpCtrls[subjectId];
        if (cpC != null) {
          final String cpText = cell == null || cell.cp == null ? '' : _fmt(cell.cp!);
          if (cpC.text != cpText) cpC.text = cpText;
        }
      }
    }
  }

  @override
  void dispose() {
    for (final TextEditingController c in _ctrls.values) {
      c.dispose();
    }
    for (final TextEditingController c in _cmCtrls.values) {
      c.dispose();
    }
    for (final TextEditingController c in _cpCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _ctrlFor(String subjectId) {
    return _ctrls.putIfAbsent(subjectId, () {
      final GradeCell? cell =
          widget.row.scores[subjectId];
      return TextEditingController(
        text: cell == null || cell.score == null ? '' : _fmt(cell.score!),
      );
    });
  }

  TextEditingController _cmCtrlFor(String subjectId) {
    return _cmCtrls.putIfAbsent(subjectId, () {
      final GradeCell? cell =
          widget.row.scores[subjectId];
      return TextEditingController(
        text: cell == null || cell.cm == null ? '' : _fmt(cell.cm!),
      );
    });
  }

  TextEditingController _cpCtrlFor(String subjectId) {
    return _cpCtrls.putIfAbsent(subjectId, () {
      final GradeCell? cell =
          widget.row.scores[subjectId];
      return TextEditingController(
        text: cell == null || cell.cp == null ? '' : _fmt(cell.cp!),
      );
    });
  }

  /// ⭐ 2026-12-14 — D « Détailler la présence par matière » (parité web
  /// PresenceModal) : dialogue paysage listant TOUTES les matières de
  /// l'élève avec leur statut courant, compteurs présents/absents/malades
  /// et actions « Tout présent / Tout absent / Tout malade ». Chaque
  /// changement est appliqué à la cellule réelle (même mutation que les
  /// bascules A / M de la ligne).
  Future<void> _openPresenceBySubject() async {
    final List<PresenceSubject> subjects = widget.subjects
        // ⭐ Santé & Sport : EPS d'un inapte exclue du dialogue (non saisissable).
        .where((({String? id, String name}) s) =>
            !widget.row.inapteSubjectIds.contains(s.id ?? ''))
        .map((({String? id, String name}) s) {
      final String subjectId = s.id ?? '';
      final GradeCell? cell =
          widget.row.scores[subjectId];
      final String status = (cell != null && cell.absent)
          ? (cell.absenceType == 'SICK' ? 'SICK' : 'ABSENT')
          : 'PRESENT';
      return PresenceSubject(id: subjectId, name: s.name, status: status);
    }).toList();
    await showPresenceBySubjectDialog(
      context,
      studentName: widget.row.studentName,
      readOnly: widget.isReadOnly,
      subjects: subjects,
      onSet: _setSubjectStatus,
    );
  }

  /// Applique un statut de présence ('PRESENT' | 'ABSENT' | 'SICK') à une
  /// matière — cellule réinitialisée (note + appréciation qualitative) dès
  /// que l'élève n'est plus présent, parité web onUpdate du PresenceModal.
  void _setSubjectStatus(String subjectId, String status) {
    if (widget.isReadOnly) return;
    // ⭐ Santé & Sport : EPS d'un élève INAPTE → jamais modifiable.
    if (widget.row.inapteSubjectIds.contains(subjectId)) return;
    final GradeCell? cell =
        widget.row.scores[subjectId];
    final bool present = status == 'PRESENT';
    setState(() {
      widget.row.scores[subjectId] = (
        score: present ? cell?.score : null,
        qualitative: present ? cell?.qualitative : null,
        absent: !present,
        absenceType: present ? null : status,
        cm: present ? cell?.cm : null,
        cp: present ? cell?.cp : null,
      );
      if (!present) {
        final TextEditingController? c = _ctrls[subjectId];
        if (c != null && c.text.isNotEmpty) c.text = '';
        final TextEditingController? cmC = _cmCtrls[subjectId];
        if (cmC != null && cmC.text.isNotEmpty) cmC.text = '';
        final TextEditingController? cpC = _cpCtrls[subjectId];
        if (cpC != null && cpC.text.isNotEmpty) cpC.text = '';
      }
    });
    // ⭐ Sauvegarde automatique : la bascule de présence est une modification.
    widget.onDirty?.call();
  }


  @override
  Widget build(BuildContext context) {
    final _GradeRow row = widget.row;
    return HelmCard(
      margin: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  row.studentName,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              // ⭐ 2026-12-11 — crayon « Corriger la fiche élève » (parité web
              //    StudentNameCell) : correction nom/sexe/téléphone parent
              //    depuis la fiche de saisie, même en lecture seule.
              //    ⭐ Même style encadré que le bouton D à sa droite (lisibilité).
              Tooltip(
                message: widget.isEnglishTrack
                    ? 'Correct pupil record (name, sex, parent phone)'
                    : 'Corriger la fiche (nom, sexe, téléphone parent)',
                child: InkWell(
                  onTap: widget.onEditRecord,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    width: 34,
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: const Icon(
                      Icons.edit_outlined,
                      size: 16,
                      color: HelmPalette.graphite700,
                    ),
                  ),
                ),
              ),
              // ⭐ 2026-12-14 — « D » « Détailler la présence par matière »
              //    (parité web PresenceModal) : statut par matière, compteurs
              //    et actions globales dans un dialogue paysage — le même
              //    bouton que la colonne Présence du web.
              //    ⭐ Retour promoteur : avant, engrenage SANS libellé (gris
              //    sur gris — « on ne sait même pas qu'il y a un bouton »).
              //    Désormais MÊME style que le groupe école [P][A][M][D]
              //    (ExamPresenceButtonGroup) : boîte slate + lettre D bold,
              //    miroir exact du bouton « D » web (FIX 2026-12-14).
              Tooltip(
                message: widget.isEnglishTrack
                    ? 'Detail attendance by subject (D)'
                    : 'Détailler la présence par matière (D)',
                child: InkWell(
                  onTap: _openPresenceBySubject,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    width: 34,
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFFE2E8F0), // slate-200 — visible
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF94A3B8)),
                    ),
                    child: const Text(
                      'D',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                  ),
                ),
              ),
              if (row.matricule != null && row.matricule!.isNotEmpty)
                Text(
                  row.matricule!,
                  style: const TextStyle(
                      fontSize: 10.5, color: HelmPalette.graphite500),
                ),
            ],
          ),
          const SizedBox(height: 8),
          ...widget.subjects.map((({String? id, String name}) subject) {
            final String subjectId = subject.id ?? '';
            final GradeCell cell =
                row.scores[subjectId] ??
                    (score: null, qualitative: null, absent: false, absenceType: null, cm: null, cp: null);
            // ⭐ 2026-12-29 — Santé & Sport : matière EPS où l'élève est
            //    INAPTE → cellule « INAPTE » EN ROUGE (crimson600), AUCUNE
            //    saisie (qualitatif, note, CM/CP, présence) et aucune
            //    sauvegarde (cf. _save — inapteSubjectIds).
            final bool inapteEps = row.inapteSubjectIds.contains(subjectId);
            void update(
                {num? score,
                String? qualitative,
                bool? absent,
                String? absenceType,
                num? cm,
                num? cp,
                bool clearScore = false,
                bool clearCmCp = false,
                bool repaint = false}) {
              if (inapteEps) return; // Santé & Sport : EPS non saisissable
              final void Function() apply = () {
                row.scores[subjectId] = (
                  score: clearScore ? null : (score ?? cell.score),
                  qualitative: qualitative ?? cell.qualitative,
                  absent: absent ?? cell.absent,
                  absenceType: (absent ?? cell.absent)
                      ? (absenceType ?? cell.absenceType)
                      : null,
                  cm: clearCmCp ? null : (cm ?? cell.cm),
                  cp: clearCmCp ? null : (cp ?? cell.cp),
                );
              };
              // La frappe au clavier ne re-dessine PAS la carte (sinon perte
              // du focus) ; la bascule absent/représent oui.
              if (repaint) {
                setState(apply);
              } else {
                apply();
              }
              // ⭐ 2026-12-23 — sauvegarde automatique : chaque modification
              //    (note, CM/CP, appréciation, absence) arme le Timer 10 s.
              widget.onDirty?.call();
            }

            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  SizedBox(
                    width: 96,
                    child: Text(
                      subject.name,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: HelmPalette.graphite700,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Expanded(
                    child: inapteEps
                        // ⭐ Santé & Sport — badge « INAPTE » rouge à la place
                        //    du champ de saisie (aucun champ éditable).
                        ? Container(
                            height: 36,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFF1F2),
                              borderRadius:
                                  BorderRadius.circular(HelmRadius.field),
                              border: Border.all(color: const Color(0xFFFECDD3)),
                            ),
                            child: const Text(
                              'INAPTE',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 0.6,
                                color: HelmPalette.crimson600,
                              ),
                            ),
                          )
                        : widget.isMaternelle
                            ? _QualitativePicker(
                                value: cell.qualitative,
                                readOnly: widget.isReadOnly || inapteEps,
                                onChanged: (String? v) =>
                                    update(qualitative: v, clearScore: true, repaint: true),
                              )
                            : widget.useCmCp
                                // ⭐ 2026-12-12 — PRIMAIRE FR : colonnes CM /18 +
                                //    CP /2 + TOTAL en mode NORMAL aussi (miroir
                                //    web GradingSheet : la fiche normale du primaire
                                //    a les mêmes colonnes que le rattrapage — avant,
                                //    CM/CP n'apparaissaient qu'en rattrapage).
                                ? Row(
                                children: <Widget>[
                                  Expanded(
                                    flex: 2,
                                    child: TextField(
                                      enabled: !widget.isReadOnly && !cell.absent,
                                      keyboardType: const TextInputType
                                          .numberWithOptions(decimal: true),
                                      controller: _cmCtrlFor(subjectId),
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700),
                                      decoration: InputDecoration(
                                        isDense: true,
                                        hintText: 'CM',
                                        suffixText: '/18',
                                        suffixStyle: const TextStyle(
                                            fontSize: 9,
                                            fontWeight: FontWeight.w700,
                                            color: HelmPalette.graphite500),
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                                horizontal: 8, vertical: 9),
                                        filled: true,
                                        fillColor: cell.absent
                                            ? (cell.absenceType == 'SICK'
                                                ? const Color(0xFFEDE9FE)
                                                : HelmPalette.mist)
                                            : HelmPalette.cloud,
                                        border: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(
                                              HelmRadius.field),
                                          borderSide: const BorderSide(
                                              color: HelmPalette.borderInput),
                                        ),
                                      ),
                                      onChanged: (String v) {
                                        final num? parsed =
                                            num.tryParse(v.replaceAll(',', '.'));
                                        final num cm = parsed == null
                                            ? 0
                                            : (parsed > 18 ? 18 : (parsed < 0 ? 0 : parsed));
                                        // ⭐ parité web : CP éditable si CM ≥ 10
                                        if (cm < 10) {
                                          final TextEditingController? cpC =
                                              _cpCtrls[subjectId];
                                          if (cpC != null && cpC.text.isNotEmpty) {
                                            cpC.clear();
                                          }
                                          // ⭐ FIX 2026-12-16 — cp: null voulait dire
                                          //    « garder l'ancien » (update fait
                                          //    cp ?? cell.cp) → l'ancienne CP
                                          //    ressuscitait sous 10. CP remis à 0
                                          //    comme le web (handleCmChange :
                                          //    cp = cm >= 10 ? existing.cp : 0).
                                          update(cm: cm, cp: 0, repaint: true);
                                        } else {
                                          // ⭐ FIX « CP grisé » (retour enseignants :
                                          //    « lorsque on saisit la note CM
                                          //    supérieure à 10, le champ CP demeure
                                          //    toujours grisé ») — sans repaint, la
                                          //    condition enabled du champ CP
                                          //    ((cell.cm ?? 0) >= 10) restait évaluée
                                          //    sur l'ANCIENNE cellule et le clavier
                                          //    ne déverrouillait jamais CP. Les
                                          //    contrôleurs sont stables (map
                                          //    _cmCtrls/_cpCtrls) → setState à chaque
                                          //    frappe ne perd ni focus ni curseur
                                          //    (miroir web : re-render React à chaque
                                          //    frappe, CP actif + Total live).
                                          update(cm: cm, repaint: true);
                                        }
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Expanded(
                                    flex: 2,
                                    child: TextField(
                                      enabled: !widget.isReadOnly &&
                                          !cell.absent &&
                                          (cell.cm ?? 0) >= 10,
                                      keyboardType: const TextInputType
                                          .numberWithOptions(decimal: true),
                                      controller: _cpCtrlFor(subjectId),
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700),
                                      decoration: InputDecoration(
                                        isDense: true,
                                        hintText: 'CP',
                                        suffixText: '/2',
                                        suffixStyle: const TextStyle(
                                            fontSize: 9,
                                            fontWeight: FontWeight.w700,
                                            color: HelmPalette.graphite500),
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                                horizontal: 8, vertical: 9),
                                        filled: true,
                                        fillColor: cell.absent
                                            ? (cell.absenceType == 'SICK'
                                                ? const Color(0xFFEDE9FE)
                                                : HelmPalette.mist)
                                            : HelmPalette.cloud,
                                        border: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(
                                              HelmRadius.field),
                                          borderSide: const BorderSide(
                                              color: HelmPalette.borderInput),
                                        ),
                                      ),
                                      onChanged: (String v) {
                                        final num? parsed =
                                            num.tryParse(v.replaceAll(',', '.'));
                                        final num cp = parsed == null
                                            ? 0
                                            : (parsed > 2 ? 2 : (parsed < 0 ? 0 : parsed));
                                        // ⭐ FIX 2026-12-16 — repaint pour que le
                                        //    TOTAL (CM + CP) se mette à jour en live
                                        //    pendant la frappe (miroir web :
                                        //    onChange → re-render → totalValue).
                                        update(cp: cp, repaint: true);
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  // ⭐ TOTAL calculé (CM + CP) — bleu gras
                                  Container(
                                    width: 46,
                                    height: 36,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: (cell.cm != null || cell.cp != null)
                                          ? const Color(0xFF1D4ED8)
                                          : HelmPalette.cloud,
                                      borderRadius: BorderRadius.circular(
                                          HelmRadius.field),
                                      border: Border.all(
                                          color: HelmPalette.borderInput),
                                    ),
                                    child: Text(
                                      (cell.cm != null || cell.cp != null)
                                          ? _fmt((cell.cm ?? 0) + (cell.cp ?? 0))
                                          : '—',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w800,
                                        color: (cell.cm != null || cell.cp != null)
                                            ? Colors.white
                                            : HelmPalette.graphite500,
                                      ),
                                    ),
                                  ),
                                ],
                              )
                            : TextField(
                            enabled: !widget.isReadOnly && !cell.absent,
                            keyboardType:
                                const TextInputType.numberWithOptions(decimal: true),
                            controller: _ctrlFor(subjectId),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w700),
                            decoration: InputDecoration(
                              isDense: true,
                              // ⭐ Barème DYNAMIQUE (miroir web « {matière} /20 »
                              //    utilise ev.maxScore — plus de « /20 » codé en
                              //    dur qui mentait pour les barèmes /10, /50…).
                              hintText:
                                  '/${_fmt(widget.maxScore)}',
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 9),
                              filled: true,
                              // Absent → gris ; Malade → violet (parité web)
                              fillColor: cell.absent
                                  ? (cell.absenceType == 'SICK'
                                      ? const Color(0xFFEDE9FE)
                                      : HelmPalette.mist)
                                  : HelmPalette.cloud,
                              border: OutlineInputBorder(
                                borderRadius:
                                    BorderRadius.circular(HelmRadius.field),
                                borderSide:
                                    const BorderSide(color: HelmPalette.borderInput),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius:
                                    BorderRadius.circular(HelmRadius.field),
                                borderSide: BorderSide(
                                    color: HelmPalette.borderInput
                                        .withValues(alpha: 0.7)),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius:
                                    BorderRadius.circular(HelmRadius.field),
                                borderSide:
                                    const BorderSide(color: HelmPalette.navy700),
                              ),
                            ),
                            onChanged: (String v) {
                              final num? parsed = num.tryParse(v.replaceAll(',', '.'));
                              update(score: parsed, clearScore: v.isEmpty);
                            },
                          ),
                  ),
                  const SizedBox(width: 8),
                  _AbsenceButtons(
                    status: cell.absent
                        ? (cell.absenceType == 'SICK' ? 'SICK' : 'ABSENT')
                        : 'PRESENT',
                    // ⭐ Santé & Sport : présence désactivée pour une EPS d'inapte.
                    readOnly: widget.isReadOnly || inapteEps,
                    onToggleAbsent: () => update(
                        absent: !cell.absent || cell.absenceType != 'ABSENT',
                        absenceType: cell.absent && cell.absenceType == 'ABSENT'
                            ? null
                            : 'ABSENT',
                        clearScore: !(cell.absent && cell.absenceType == 'ABSENT'),
                        repaint: true),
                    onToggleSick: () => update(
                        absent: !(cell.absent && cell.absenceType == 'SICK'),
                        absenceType: cell.absent && cell.absenceType == 'SICK'
                            ? null
                            : 'SICK',
                        clearScore:
                            !(cell.absent && cell.absenceType == 'SICK'),
                        repaint: true),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  static String _fmt(num v) =>
      v % 1 == 0 ? v.toInt().toString() : v.toString();
}

class _QualitativePicker extends StatelessWidget {
  const _QualitativePicker({
    required this.value,
    required this.readOnly,
    required this.onChanged,
  });

  final String? value;
  final bool readOnly;
  final ValueChanged<String?> onChanged;

  static const List<({String code, String label, Color color})> _options =
      <({String code, String label, Color color})>[
    (code: 'TS', label: 'Très Satisfaisant', color: HelmPalette.emeraldDeep),
    (code: 'S', label: 'Satisfaisant', color: HelmPalette.navy700),
    (code: 'PS', label: 'Peu Satisfaisant', color: HelmPalette.crimson500),
  ];

  @override
  Widget build(BuildContext context) {
    return Row(
      children: _options.map((({String code, String label, Color color}) opt) {
        final bool selected = value == opt.code;
        return Expanded(
          child: Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Material(
              color: selected ? opt.color : Colors.white,
              borderRadius: BorderRadius.circular(HelmRadius.chip),
              child: InkWell(
                onTap: readOnly ? null : () => onChanged(selected ? null : opt.code),
                borderRadius: BorderRadius.circular(HelmRadius.chip),
                child: Container(
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(HelmRadius.chip),
                    border: Border.all(
                      color: selected
                          ? opt.color
                          : HelmPalette.borderInput.withValues(alpha: 0.7),
                    ),
                  ),
                  child: Text(
                    opt.code,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: selected ? Colors.white : HelmPalette.graphite700,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}

/// ⭐ 2026-12-12 (audit parité web↔mobile) — Deux bascules « Absent (A) » et
/// « Malade (M) » au lieu d'un simple toggle présent/absent : le web
/// (GradingSheet) permet de marquer un élève MALADE (absence pour raison de
/// santé, absenceType 'SICK', bandeau violet) — depuis le mobile enseignant
/// c'était impossible et l'absence était persistée SANS type (dégradée en
/// ABSENT). Miroir du module école (exams_tab_grades.dart) : re-cliquer le
/// même statut remet l'élève à Présent.
class _AbsenceButtons extends StatelessWidget {
  const _AbsenceButtons({
    required this.status,
    required this.readOnly,
    required this.onToggleAbsent,
    required this.onToggleSick,
  });

  /// 'PRESENT' · 'ABSENT' · 'SICK' (malade)
  final String status;
  final bool readOnly;
  final VoidCallback onToggleAbsent;
  final VoidCallback onToggleSick;

  @override
  Widget build(BuildContext context) {
    final bool isAbsent = status == 'ABSENT';
    final bool isSick = status == 'SICK';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        // ── Bascule Absent (A) ──
        Tooltip(
          message: isAbsent ? 'Marquer présent' : 'Marquer absent',
          child: InkWell(
            onTap: readOnly ? null : onToggleAbsent,
            borderRadius: BorderRadius.circular(HelmRadius.chip),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
              decoration: BoxDecoration(
                color: isAbsent
                    ? HelmPalette.crimson500.withValues(alpha: 0.12)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(HelmRadius.chip),
                border: Border.all(
                  color: isAbsent
                      ? HelmPalette.crimson500
                      : HelmPalette.borderInput.withValues(alpha: 0.7),
                ),
              ),
              child: Icon(
                isAbsent ? Icons.person_off_outlined : Icons.person_outline,
                size: 15,
                color: isAbsent
                    ? HelmPalette.crimson500
                    : HelmPalette.graphite500,
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        // ── Bascule Malade (M) — cas de maladie, parité web ──
        Tooltip(
          message: isSick ? 'Marquer présent' : 'Marquer malade',
          child: InkWell(
            onTap: readOnly ? null : onToggleSick,
            borderRadius: BorderRadius.circular(HelmRadius.chip),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
              decoration: BoxDecoration(
                color: isSick
                    ? const Color(0xFF7C3AED).withValues(alpha: 0.14)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(HelmRadius.chip),
                border: Border.all(
                  color: isSick
                      ? const Color(0xFF7C3AED)
                      : HelmPalette.borderInput.withValues(alpha: 0.7),
                ),
              ),
              child: Icon(
                Icons.medical_services_outlined,
                size: 15,
                color: isSick
                    ? const Color(0xFF7C3AED)
                    : HelmPalette.graphite500,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ⭐ 2026-12-14 — SOUS-ONGLET « BULLETINS » (parité web
// teacher/exams/page.tsx, FR et piste anglophone) :
//   • GET  /institutional-exams/bulletins/teacher-bulletins?periodId=X
//     (le serveur filtre par piste via assignedLanguages)
// ⭐ 2026-12-17 — « BULLETIN TOUT COURT » (LECTURE SEULE) : avec la signature
//   automatique (signature numérique enregistrée apposée côté serveur —
//   LOT 217), l'enseignant ne signe plus et ne renvoie plus : l'onglet
//   affiche simplement les bulletins des évaluations produits par la
//   direction, en lecture seule.
// ─────────────────────────────────────────────────────────────────────────────

class _TeacherBulletinsView extends ConsumerStatefulWidget {
  const _TeacherBulletinsView({required this.repo, required this.isEnglishTrack});

  final TeacherRepository? repo;
  final bool isEnglishTrack;

  @override
  ConsumerState<_TeacherBulletinsView> createState() =>
      _TeacherBulletinsViewState();
}

class _TeacherBulletinsViewState extends ConsumerState<_TeacherBulletinsView> {
  bool _loading = true;
  String? _error;
  List<(String, String)> _periods = const <(String, String)>[];
  String? _periodId;
  List<TeacherBulletinClass> _classes = const <TeacherBulletinClass>[];

  String _t(String fr, String en) =>
      widget.isEnglishTrack ? en : fr;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.repo == null) {
      setState(() => _loading = false);
      return;
    }
    setState(() => _loading = true);
    try {
      final AcademicYearState ys = await ensureAcademicYearFrom(ref);
      final String? yearId = ys.yearId ?? academicYearIdFrom(ref);
      if (yearId == null || yearId.isEmpty) {
        setState(() {
          _error = _t('Année scolaire introuvable.', 'Academic year not found.');
          _loading = false;
        });
        return;
      }
      final List<(String, String)> periods =
          await widget.repo!.academicPeriods(yearId);
      final String? pid = _periodId ??
          (periods.isNotEmpty ? periods.first.$1 : null);
      List<TeacherBulletinClass> rows = const <TeacherBulletinClass>[];
      if (pid != null) {
        rows = await widget.repo!.teacherBulletins(periodId: pid);
      }
      if (!mounted) return;
      setState(() {
        _periods = periods;
        _periodId = pid;
        _classes = rows;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  /// ⭐ 2026-12-17 — libellé + couleurs du statut courant du groupe de
  ///    bulletins (vue lecture seule — plus de compteur « à signer »).
  (String, Color, Color) _statusBadge(TeacherBulletinClass c) {
    switch (c.currentStatus) {
      case 'DIRECTOR_SIGNED':
        return (
          _t('Validé par la direction', 'Validated by the school'),
          const Color(0xFFDBEAFE),
          const Color(0xFF1D4ED8),
        );
      case 'TEACHER_DISTRIBUTED':
        return (
          _t('Distribué', 'Distributed'),
          const Color(0xFFFEF3C7),
          const Color(0xFF92400E),
        );
      case 'TEACHER_SIGNED':
        return (
          _t('Signé', 'Signed'),
          const Color(0xFFE0E7FF),
          const Color(0xFF4338CA),
        );
      case 'TEACHER_RETURNED':
        return (
          _t('Renvoyé au directeur', 'Returned to the school'),
          const Color(0xFFF3E8FF),
          const Color(0xFF7E22CE),
        );
      case 'PARENT_SENT':
        return (
          _t('Envoyé aux parents', 'Sent to parents'),
          const Color(0xFFD1FAE5),
          const Color(0xFF047857),
        );
      case 'BLOCKED':
        return (
          _t('Bloqué (scolarité)', 'Blocked (fees)'),
          const Color(0xFFFEE2E2),
          const Color(0xFFB91C1C),
        );
      default:
        return (
          _t('En attente', 'Pending'),
          const Color(0xFFF1F5F9),
          const Color(0xFF475569),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: <Widget>[
          Text(
            _t('Bulletins', 'Report Cards'),
            style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w900,
                color: HelmPalette.graphite900),
          ),
          const SizedBox(height: 4),
          Text(
            _t(
                'Bulletins des évaluations produits par la direction — '
                'consultation en lecture seule. Votre signature est apposée '
                'automatiquement.',
                'Report cards produced by the school — read-only view. Your '
                'signature is applied automatically.'),
            style: const TextStyle(
                fontSize: 11.5, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 12),
          if (_periods.isNotEmpty)
            SizedBox(
              height: 38,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _periods.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (BuildContext ctx, int i) {
                  final bool active = _periods[i].$1 == _periodId;
                  return GestureDetector(
                    onTap: () =>
                        setState(() => _periodId = _periods[i].$1),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: active
                            ? HelmPalette.navy700
                            : Colors.white,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                            color: active
                                ? HelmPalette.navy700
                                : HelmPalette.borderLight),
                      ),
                      child: Text(
                        _periods[i].$2,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: active
                              ? Colors.white
                              : HelmPalette.graphite700,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          const SizedBox(height: 12),
          if (_loading)
            const Center(
                child: Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: CircularProgressIndicator(strokeWidth: 2),
            ))
          else if (_error != null)
            HelmCard(
              child: Text(
                '${_t('Chargement impossible', 'Failed to load')} : $_error',
                style: const TextStyle(fontSize: 12),
              ),
            )
          else if (_classes.isEmpty)
            HelmCard(
              child: SizedBox(
                width: double.infinity,
                child: Column(
                  children: <Widget>[
                    const Icon(Icons.verified_outlined,
                        color: HelmPalette.borderInput, size: 34),
                    const SizedBox(height: 8),
                    Text(
                      _t(
                          'Aucun bulletin pour cette période — tout est à '
                          'jour.',
                          'No report card for this period — everything is up '
                          'to date.'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 12.5, color: HelmPalette.graphite500),
                    ),
                  ],
                ),
              ),
            )
          else
            for (int i = 0; i < _classes.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Builder(builder: (BuildContext ctx) {
                  final (String, Color, Color) badge =
                      _statusBadge(_classes[i]);
                  return HelmCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          const Icon(Icons.class_outlined,
                              size: 16, color: HelmPalette.navy700),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${_classes[i].className}'
                              '${_classes[i].evaluationTypeName != 'Bulletin' ? ' — ${_classes[i].evaluationTypeName}' : ''}',
                              style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: HelmPalette.graphite900),
                            ),
                          ),
                          // ⭐ 2026-12-17 — lecture seule : statut courant du
                          //    groupe de bulletins (plus de compteur « à signer »).
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: badge.$2,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              badge.$1,
                              style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: badge.$3),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      // ⭐ 2026-12-17 — LECTURE SEULE : plus de boutons
                      //    « Signer » / « Renvoyer » — la signature enseignante
                      //    est apposée automatiquement côté serveur.
                      Row(
                        children: <Widget>[
                          const Icon(Icons.visibility_outlined,
                              size: 13, color: HelmPalette.graphite500),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _t(
                                  '${_classes[i].total} bulletin(s) · Lecture '
                                  'seule — signature apposée automatiquement.',
                                  '${_classes[i].total} report card(s) · '
                                  'Read-only — signature applied '
                                  'automatically.'),
                              style: const TextStyle(
                                  fontSize: 10.5,
                                  color: HelmPalette.graphite500),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
                }),
              ),
        ],
      ),
    );
  }
}
