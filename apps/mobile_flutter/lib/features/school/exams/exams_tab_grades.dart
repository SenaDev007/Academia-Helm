import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../../../shared/widgets/presence_by_subject_dialog.dart';
import '../../../shared/widgets/student_record_edit_dialog.dart';
import 'exams_repository.dart';
import 'exams_scope.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Saisie des notes ».
// Miroir de la page web /app/exams/grades (navigation par ÉTAPES) :
//   ÉTAPE 1 — grille des TRIMESTRES (sessions par période) ;
//   ÉTAPE 2 — CLASSES du trimestre (TOUTES les classes du niveau, grisées
//             si aucune session, recherche, effectifs) ;
//   ÉTAPE 3 — FICHE de la classe : sessions groupées (classe × type ×
//             période × dates) → grille de saisie des élèves (note /barème,
//             présence [P][A][M][⚙], appréciation) — GradingSheet web.
//   « Retour à la liste » (fiche) revient à l'étape 2 (MÊME trimestre) ;
//   « Retour aux trimestres » (étape 2) revient à l'étape 1.
//   1. Grille fluide des élèves : note /barème ou Absent (maternelle :
//      TS/S/PS côté registre — la saisie reste numérique via le backend)
//   2. Enregistrement EN MASSE : POST /institutional-exams/grades/evaluation/
//      :id/bulk (mêmes règles de validation que le web — ON CONFLICT update)
//   3. « Soumettre » — PATCH /institutional-exams/evaluations/:id/submit :
//      la saisie ouverte (OPEN_FOR_GRADING) part à la direction pour
//      validation (dialog de confirmation, traçé dans l'audit du module).
//   4. ⭐ 2026-12-10 — Évaluations VERROUILLÉES (SUBMITTED / VALIDATED /
//      LOCKED) : bandeau amber « Notes verrouillées » + bouton
//      « Demander un déverrouillage » (POST …/evaluations/:id/unlock-request,
//      même endpoint que le modal web UnlockRequestModal) — la demande
//      apparaît ensuite dans l'onglet Déverrouillage du directeur (web +
//      mobile). Saisie désactivée tant que la direction n'a pas approuvé.
// ⭐ ISOLATION STRICTE : requêtes scopées schoolLevelId + language (piste
//    déduite du niveau à l'ÉTAPE 1 du module) + classes filtrées côté client.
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
  //   Étape 3 = classe ouverte (_openClassId) → sessions groupées → grille.
  String? _selectedPeriodId;
  String? _openClassId;
  ExamEvaluation? _selectedEval;
  String _searchQuery = '';

  ExamScope? get _scope => examScopeOf(ref);
  bool get _isEN => _scope?.isEN ?? false;

  List<GradeRow> _grades = const <GradeRow>[];
  bool _gradesLoading = false;
  bool _saving = false;
  bool _submitting = false;
  bool _requestingUnlock = false;
  /// ⭐ 2026-12-10 — échec du chargement des élèves (réseau / auth / 500) :
  /// distinct d'une liste réellement vide → bandeau d'erreur + Réessayer au
  /// lieu du faux « Aucun élève trouvé » qui faisait croire à une classe vide
  /// après un déverrouillage.
  String? _gradesError;
  /// Modifications locales : studentId → (score, absent, absenceType)
  /// ⭐ 2026-12-10 — Cas de maladie : absenceType 'ABSENT'/'SICK' (miroir web).
  /// ⭐ 2026-12-12 — ADAPTATION PAR NIVEAU (miroir rattrapage/GradingSheet web) :
  ///   maternelle → qualitative TS/S/PS · primaire FR → cm+cp · sinon score.
  final Map<String,
      ({num? score, num? cm, num? cp, String? qualitative, bool absent,
        String? absenceType})> _edits =
      <String, ({num? score, num? cm, num? cp, String? qualitative, bool absent,
        String? absenceType})>{};
  /// Contrôleurs de saisie par élève (créés au chargement, disposés au reset —
  /// évite la recréation à chaque rebuild qui ferait perdre la saisie en cours).
  final Map<String, TextEditingController> _scoreCtrls = <String, TextEditingController>{};
  /// ⭐ Contrôleurs CM / CP (primaire piste FR) — même gestion que le score.
  final Map<String, TextEditingController> _cmCtrls = <String, TextEditingController>{};
  final Map<String, TextEditingController> _cpCtrls = <String, TextEditingController>{};

  // ── Niveau de la classe ouverte — ADAPTATION DE LA FICHE ──
  // ⭐ 2026-12-12 (retour direction : « la fiche de saisie doit être
  //    obligatoirement et strictement conforme au web selon le niveau
  //    scolaire — maternel / primaire / secondaire, PAS d'amalgame »).
  //    Miroir de la logique du rattrapage / useExamScope web : maternelle =
  //    TS/S/PS, primaire piste FR = CM /18 + CP /2, secondaire (et primaire
  //    piste EN) = note numérique /max.
  (String, bool) _resolveLevel() {
    final Map<String, dynamic>? cls = _classes
        .cast<Map<String, dynamic>?>()
        .firstWhere(
            (Map<String, dynamic>? c) =>
                c != null && '${c['id']}' == _openClassId,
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
    // Repli : heuristique sur le nom de la classe/évaluation (miroir web).
    final String n = '${_selectedEval?.className ?? ''} '
            '${cls?['name'] ?? ''}'
        .toUpperCase();
    if (n.contains('MATERN') || n.contains('NURSERY') || n.contains('SECTION')) {
      return ('MATERNELLE', n.contains('NURSERY'));
    }
    const List<String> primaire = <String>[
      'CI', 'CP ', 'CP1', 'CE1', 'CE2', 'CM1', 'CM2', 'PRIMARY', 'PRIMAIRE'
    ];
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
  /// Piste EN (niveau codé NURSERY/PRIMARY) → saisie numérique EN.
  bool get _selectedIsEn => _resolveLevel().$2;
  /// CM /18 + CP /2 + TOTAL : PRIMAIRE piste FR uniquement (miroir web).
  bool get _useCmCp => _isPrimaire && !_selectedIsEn;
  /// Secondaire (+ primaire piste EN) : champ note /max EN LIGNE.
  bool get _useScoreField => !_isMaternelle && !_useCmCp;

  @override
  void initState() {
    super.initState();
    ref.listenManual<ExamScopeState>(examScopeProvider, (ExamScopeState? prev, ExamScopeState next) {
      if (prev?.scope?.levelId != next.scope?.levelId) {
        _selectedPeriodId = null;
        _openClassId = null;
        _selectedEval = null;
        _disposeScoreCtrls();
        _load();
      }
    });
    _load();
  }

  @override
  void dispose() {
    _disposeScoreCtrls();
    super.dispose();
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
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo!.classes(year),
        _repo!.periods(year),
        // ⭐ 2026-12-10 — VALIDATED/LOCKED inclus : l'enseignant doit voir ses
        // évaluations verrouillées pour pouvoir y demander un déverrouillage.
        // ⭐ SCOPÉ niveau + piste — plus aucun mélange de données.
        _repo!.evaluations(year,
            status: 'OPEN_FOR_GRADING,SUBMITTED,PLANNED,DRAFT,VALIDATED,LOCKED',
            schoolLevelId: scope.levelId, language: scope.language),
      ]);
      final List<ExamEvaluation> freshEvals = res[2] as List<ExamEvaluation>;
      // Rafraîchit l'évaluation sélectionnée (statut à jour après soumission).
      ExamEvaluation? refreshed;
      final String? previousEvalId = _selectedEval?.id;
      if (previousEvalId != null) {
        for (final ExamEvaluation e in freshEvals) {
          if (e.id == previousEvalId) {
            refreshed = e;
            break;
          }
        }
      }
      // ⭐ Isolation stricte niveau + piste (miroir filterClassesForLevel web)
      //    puis tri pédagogique.
      final List<Map<String, dynamic>> levelClasses = filterClassesForLevel(
        res[0] as List<Map<String, dynamic>>,
        scope.levelId,
        scope.language,
      );
      sortClassesPedagogically(levelClasses, isEN: scope.isEN);
      final List<ExamPeriod> sortedPeriods = (res[1] as List<ExamPeriod>).toList()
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
        _selectedEval = refreshed;
        _loading = false;
        if (_classes.isEmpty && _evaluations.isEmpty) {
          _error = 'Impossible de charger la saisie des notes — vérifiez la connexion puis réessayez.';
        }
      });
      await _loadGrades();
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
          // ⭐ 2026-12-10 — les évaluations verrouillées restent sélectionnables
          // (lecture seule + demande de déverrouillage), comme le web.
          <String>[
            'OPEN_FOR_GRADING',
            'SUBMITTED',
            'VALIDATED',
            'LOCKED',
          ].contains(e.status))
      .toList();

  /// Évaluation verrouillée : notes soumises/validées — l'enseignant ne peut
  /// plus les modifier sans demande de déverrouillage (miroir isLocked web).
  bool get _lockedEval => _selectedEval != null &&
      <String>['SUBMITTED', 'VALIDATED', 'LOCKED']
          .contains(_selectedEval!.status);

  void _disposeScoreCtrls() {
    _scoreCtrls.forEach((_, TextEditingController c) => c.dispose());
    _scoreCtrls.clear();
    _cmCtrls.forEach((_, TextEditingController c) => c.dispose());
    _cmCtrls.clear();
    _cpCtrls.forEach((_, TextEditingController c) => c.dispose());
    _cpCtrls.clear();
  }

  Future<void> _loadGrades() async {
    final ExamEvaluation? ev = _selectedEval;
    if (ev == null || _repo == null) {
      _disposeScoreCtrls();
      setState(() => _grades = const <GradeRow>[]);
      return;
    }
    setState(() => _gradesLoading = true);
    // ⭐ 2026-12-10 — null = échec API (distinction repository) → erreur
    // explicite + Réessayer, jamais de faux « aucun élève ».
    final List<GradeRow>? rows = await _repo!.grades(ev.id);
    if (!mounted) return;
    if (rows == null) {
      setState(() {
        _gradesError = 'Impossible de charger les élèves — vérifiez la connexion puis réessayez.';
        _grades = const <GradeRow>[];
        _gradesLoading = false;
      });
      return;
    }
    _disposeScoreCtrls();
    for (final GradeRow r in rows) {
      _scoreCtrls[r.studentId] = TextEditingController();
      _cmCtrls[r.studentId] = TextEditingController();
      _cpCtrls[r.studentId] = TextEditingController();
    }
    setState(() {
      _grades = rows;
      _gradesError = null;
      _gradesLoading = false;
      _edits.clear();
    });
  }

  Future<void> _save() async {
    final ExamEvaluation? ev = _selectedEval;
    if (ev == null || _edits.isEmpty || _repo == null) return;
    setState(() => _saving = true);
    // ⭐ 2026-12-10 — Cas de maladie : isAbsent=true pour ABSENT et SICK,
    // absenceType distingue les deux (mêmes règles que le web / backend).
    final List<Map<String, dynamic>> payload = _edits.entries
        .map((MapEntry<String,
                    ({num? score, num? cm, num? cp, String? qualitative, bool absent,
                      String? absenceType})>
                e) =>
            <String, dynamic>{
              'studentId': e.key,
              // ⭐ Maternelle : code qualitatif TS/S/PS (pas de note numérique)
              if (_isMaternelle) ...<String, dynamic>{
                'qualitativeCode': e.value.absent ? null : e.value.qualitative,
                'isAbsent': e.value.absent,
                'absenceType':
                    e.value.absent ? (e.value.absenceType ?? 'ABSENT') : null,
              }
              else ...<String, dynamic>{
                // ⭐ Primaire piste FR : CM + CP, score = CM + CP (miroir
                //    GradingSheet web / rattrapage).
                if (_useCmCp) ...<String, dynamic>{
                  'cm': e.value.absent ? null : e.value.cm,
                  'cp': e.value.absent ? null : e.value.cp,
                  'score': e.value.absent
                      ? null
                      : ((e.value.cm ?? 0) + (e.value.cp ?? 0)),
                }
                else
                  // Secondaire / primaire piste EN : note numérique /max.
                  'score': e.value.absent ? null : e.value.score,
                'isAbsent': e.value.absent,
                'absenceType': e.value.absent
                    ? (e.value.absenceType ?? 'ABSENT')
                    : null,
              },
            })
        .toList();
    final bool ok = await _repo!.saveGrades(ev.id, payload);
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? '${payload.length} note(s) enregistrée(s).'
          : 'Enregistrement impossible — vérifiez la connexion puis réessayez.'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
    ));
    if (ok) await _loadGrades();
  }

  /// Soumission de l'évaluation à la direction (PATCH …/evaluations/:id/submit)
  /// — workflow réel : confirmation puis rechargement complet du tab.
  Future<void> _submitGrades() async {
    final ExamEvaluation? ev = _selectedEval;
    if (ev == null || _repo == null || _submitting) return;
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
        content: const Text(
          'Les notes seront envoyées à la direction pour validation. '
          'Cette action est enregistrée dans l\u2019audit du module.',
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
            child: const Text('Soumettre',
                style: TextStyle(
                    color: HelmPalette.navySite, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _submitting = true);
    final bool ok = await _repo!.submitEvaluation(ev.id);
    if (!mounted) return;
    setState(() => _submitting = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Évaluation « ${ev.displayTitle} » soumise à la direction pour validation.'
          : 'Soumission impossible — vérifiez la connexion puis réessayez.'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
    ));
    if (ok) await _load();
  }

  /// ⭐ 2026-12-10 — Demande de déverrouillage (miroir du modal web
  /// UnlockRequestModal) : motif obligatoire (≥ 10 caractères, règle backend),
  /// puis POST …/evaluations/:id/unlock-request. La demande apparaît ensuite
  /// dans l'onglet « Déverrouillage » du directeur (web + mobile) ; après
  /// approbation, l'évaluation repasse OPEN_FOR_GRADING et la saisie se
  /// réouvre ici automatiquement.
  Future<void> _requestUnlock() async {
    final ExamEvaluation? ev = _selectedEval;
    if (ev == null || _repo == null || _requestingUnlock) return;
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
                    'Les notes de « ${ev.displayTitle} » sont verrouillées. '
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
    final String? error = await _repo!.requestUnlock(ev.id, reason);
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

  /// ⭐ 2026-12-11 — Modal paysage « Corriger la fiche élève » (miroir du
  /// StudentNameEditModal web) : erreur de nom/prénom repérée PENDANT la
  /// saisie des notes → correction immédiate (nom, sexe, téléphone parent),
  /// persistée en base et propagée partout. Disponible quel que soit le mode
  /// (y compris fiche verrouillée : correction de la FICHE, pas des notes).
  Future<void> _editStudentRecord(GradeRow row) async {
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
          'Fiche de l\'élève mise à jour — effectif partout'
          '${result.savedPhones > 0 ? ' · ${result.savedPhones} téléphone(s) parent enregistré(s)' : ''}'
          '${result.createdGuardian ? ' · 1 parent ajouté' : ''}.'),
      backgroundColor: HelmPalette.emeraldDeep,
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 3),
    ));
    // Le nom est recalculé côté serveur — recharge la grille pour afficher
    // « NOM Prénom » à jour (parité web onSaved).
    await _loadGrades();
  }

  void _editScore(GradeRow row, String raw, num max) {
    final String cleaned = raw.trim().replaceAll(',', '.');
    final ({num? score, num? cm, num? cp, String? qualitative, bool absent,
            String? absenceType}) base =
        _edits[row.studentId] ??
            (
              score: row.score,
              cm: row.cm,
              cp: row.cp,
              qualitative: row.qualitativeCode,
              absent: row.isAbsent,
              absenceType: row.absenceType,
            );
    if (cleaned.isEmpty) {
      setState(() {
        _edits[row.studentId] = (
          score: null,
          cm: base.cm,
          cp: base.cp,
          qualitative: base.qualitative,
          absent: base.absent,
          absenceType: base.absenceType,
        );
      });
      return;
    }
    final num? v = num.tryParse(cleaned);
    if (v == null) return;
    // Clamp au barème — comme la validation web.
    final num clamped = v > max ? max : (v < 0 ? 0 : v);
    setState(() {
      _edits[row.studentId] = (
        score: clamped,
        cm: base.cm,
        cp: base.cp,
        qualitative: base.qualitative,
        absent: false,
        absenceType: null,
      );
    });
  }

  /// ⭐ 2026-12-12 — CM /18 (primaire piste FR) — clamp /18, miroir rattrapage.
  void _editCm(GradeRow row, String raw) {
    final num? v = num.tryParse(raw.trim().replaceAll(',', '.'));
    final ({num? score, num? cm, num? cp, String? qualitative, bool absent,
            String? absenceType}) base =
        _edits[row.studentId] ??
            (
              score: row.score,
              cm: row.cm,
              cp: row.cp,
              qualitative: row.qualitativeCode,
              absent: row.isAbsent,
              absenceType: row.absenceType,
            );
    if (v == null) {
      setState(() {
        _edits[row.studentId] = (
          score: base.score,
          cm: null,
          cp: base.cp,
          qualitative: base.qualitative,
          absent: base.absent,
          absenceType: base.absenceType,
        );
      });
      return;
    }
    final num clamped = v > 18 ? 18 : (v < 0 ? 0 : v);
    setState(() {
      _edits[row.studentId] = (
        score: base.score,
        cm: clamped,
        cp: base.cp,
        qualitative: base.qualitative,
        absent: false,
        absenceType: null,
      );
    });
  }

  /// ⭐ 2026-12-12 — CP /2 (primaire piste FR) — éditable si CM ≥ 10
  ///    (miroir web handleCpChange), clamp /2.
  void _editCp(GradeRow row, String raw) {
    final num? v = num.tryParse(raw.trim().replaceAll(',', '.'));
    final ({num? score, num? cm, num? cp, String? qualitative, bool absent,
            String? absenceType}) base =
        _edits[row.studentId] ??
            (
              score: row.score,
              cm: row.cm,
              cp: row.cp,
              qualitative: row.qualitativeCode,
              absent: row.isAbsent,
              absenceType: row.absenceType,
            );
    if (v == null) {
      setState(() {
        _edits[row.studentId] = (
          score: base.score,
          cm: base.cm,
          cp: null,
          qualitative: base.qualitative,
          absent: base.absent,
          absenceType: base.absenceType,
        );
      });
      return;
    }
    final num clamped = v > 2 ? 2 : (v < 0 ? 0 : v);
    setState(() {
      _edits[row.studentId] = (
        score: base.score,
        cm: base.cm,
        cp: clamped,
        qualitative: base.qualitative,
        absent: false,
        absenceType: null,
      );
    });
  }

  /// ⭐ 2026-12-12 — Maternelle : TS / S / PS (miroir web GradingSheet).
  void _editQualitative(GradeRow row, String code) {
    final ({num? score, num? cm, num? cp, String? qualitative, bool absent,
            String? absenceType}) base =
        _edits[row.studentId] ??
            (
              score: row.score,
              cm: row.cm,
              cp: row.cp,
              qualitative: row.qualitativeCode,
              absent: row.isAbsent,
              absenceType: row.absenceType,
            );
    setState(() {
      _edits[row.studentId] = (
        score: base.score,
        cm: base.cm,
        cp: base.cp,
        qualitative: code,
        absent: false,
        absenceType: null,
      );
    });
  }

  /// Statut de présence courant d'un élève (édition locale sinon données
  /// chargées) — 'PRESENT' · 'ABSENT' · 'SICK' (malade).
  String _statusOf(GradeRow row) {
    final edit = _edits[row.studentId];
    if (edit != null) {
      if (edit.absent && edit.absenceType == 'SICK') return 'SICK';
      if (edit.absent) return 'ABSENT';
      return 'PRESENT';
    }
    if (row.isAbsent) return row.absenceType == 'SICK' ? 'SICK' : 'ABSENT';
    return 'PRESENT';
  }

  /// ⭐ 2026-12-10 — Cas de maladie : bascule du statut d'un élève.
  /// Re-cliquer le même statut remet à Présent ; 'SICK' = malade (M).
  void _toggleStatus(GradeRow row, String target) {
    final String current = _statusOf(row);
    final bool backToPresent = current == target;
    final num? restoredScore =
        backToPresent ? (_edits[row.studentId]?.score ?? row.score) : null;
    setState(() {
      _edits[row.studentId] = (
        score: restoredScore,
        cm: _edits[row.studentId]?.cm ?? row.cm,
        cp: _edits[row.studentId]?.cp ?? row.cp,
        qualitative: _edits[row.studentId]?.qualitative ?? row.qualitativeCode,
        absent: !backToPresent,
        absenceType: backToPresent ? null : target,
      );
    });
    // Synchronise le champ de saisie (démonté quand absent/malade, remonté
    // sinon) : vidage à l'absence/maladie, réaffichage de la note restaurée
    // au retour — évite d'afficher une ancienne frappe non persistée.
    final TextEditingController? ctrl = _scoreCtrls[row.studentId];
    if (ctrl != null) {
      final String text = (backToPresent && restoredScore != null)
          ? (restoredScore % 1 == 0
              ? restoredScore.toInt().toString()
              : restoredScore.toString())
          : '';
      if (ctrl.text != text) ctrl.text = text;
    }
  }

  /// ⭐ 2026-12-11 — bouton P du groupe [P][A][M][⚙] (miroir web « Present
  /// (all subjects) ») : remet l'élève à Présent, restaure la note saisie.
  void _markPresent(GradeRow row) {
    final String current = _statusOf(row);
    if (current == 'PRESENT') return;
    _toggleStatus(row, current); // re-cliquer le statut courant → Présent
  }

  /// ⭐ 2026-12-11 — bouton ⚙ « Détailler la présence par matière » (miroir
  /// web PresenceModal, colonne Présence) : dialogue PAYSAGE avec le statut
  /// par matière, compteurs présents/absents/malades et actions globales —
  /// même rendu que le web. La matière ici = celle de l'évaluation en cours.
  Future<void> _openPresenceBySubject(GradeRow row) async {
    final String status = _statusOf(row);
    final String subjectId = _selectedEval?.id ?? row.studentId;
    final String subjectName =
        (_selectedEval?.subjectName?.trim().isNotEmpty ?? false)
            ? _selectedEval!.subjectName!
            : 'Évaluation';
    await showPresenceBySubjectDialog(
      context,
      studentName: row.studentName,
      readOnly: _lockedEval,
      subjects: <PresenceSubject>[
        PresenceSubject(id: subjectId, name: subjectName, status: status),
      ],
      onSet: (String _, String newStatus) {
        final String current = _statusOf(row);
        if (newStatus == 'PRESENT') {
          if (current != 'PRESENT') _toggleStatus(row, current);
        } else if (current != newStatus) {
          _toggleStatus(row, newStatus);
        }
      },
    );
  }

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
    // Étape 3a : fiche de la classe → grille de saisie d'une session ;
    // Étape 3  : classe ouverte, pas d'évaluation choisie → sessions groupées ;
    // Étape 2  : trimestre sélectionné → classes du niveau ;
    // Étape 1  : grille des trimestres.
    if (_openClassId != null) {
      if (_selectedEval != null) {
        return _buildGradingStep(); // Étape 3a — grille de saisie
      }
      return _buildClassSheetStep(); // Étape 3 — sessions de la classe
    }
    if (_selectedPeriodId != null) {
      return _buildClassStep(); // Étape 2 — classes du trimestre
    }
    return _buildPeriodStep(); // Étape 1 — trimestres
  }

  // ───────────────────────────────────────────────────────────────────────────
  // ÉTAPE 1 — Trimestres (miroir web : liste des périodes + compteurs).
  // ───────────────────────────────────────────────────────────────────────────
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

  // ───────────────────────────────────────────────────────────────────────────
  // ÉTAPE 2 — Classes du trimestre (TOUTES les classes du niveau, grisées si
  // aucune session — miroir web « celles sans évaluation sont grisées »).
  // ───────────────────────────────────────────────────────────────────────────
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

  // ───────────────────────────────────────────────────────────────────────────
  // ÉTAPE 3 — Fiche de la classe : sessions groupées (classe × type × période
  // × dates) avec leurs matières ; clic sur une matière → grille de saisie.
  // ───────────────────────────────────────────────────────────────────────────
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
                      onPressed: () => setState(() {
                        _openClassId = null;
                        _selectedEval = null;
                        _grades = const <GradeRow>[];
                        _gradesError = null;
                        _disposeScoreCtrls();
                      }),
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
                isMaternelle: _scope?.isMaternelle ?? false,
                statusOf: (String s) => s,
                onOpenSubject: (ExamEvaluation ev) {
                  setState(() {
                    _selectedEval = ev;
                    _gradesError = null;
                  });
                  _loadGrades();
                },
              );
            }),
        ],
      ),
    );
  }

  // ───────────────────────────────────────────────────────────────────────────
  // ÉTAPE 3a — Grille de saisie d'une évaluation (GradingSheet web).
  // ───────────────────────────────────────────────────────────────────────────
  Widget _buildGradingStep() {
    final num maxScore = _selectedEval?.maxScore ?? 20;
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
                onPressed: () => setState(() {
                  _selectedEval = null;
                  _grades = const <GradeRow>[];
                  _gradesError = null;
                  _disposeScoreCtrls();
                }),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _selectedEval!.displayTitle,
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

        // ── Statut + Soumettre (saisie ouverte → direction) ──
        if (_selectedEval != null && _selectedEval!.status == 'OPEN_FOR_GRADING') ...<Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: <Widget>[
                evalStatusBadge(_selectedEval!.status),
                const Spacer(),
                MiniActionButton(
                  label: 'Soumettre',
                  icon: Icons.send,
                  filled: true,
                  onPressed: _submitting ? null : _submitGrades,
                ),
              ],
            ),
          ),
          // ⭐ 2026-12-10 — OPEN_FOR_GRADING avec notes déjà saisies = flux
          // normal post-« Valider » OU réouverture après DÉVERROUILLAGE par la
          // direction (statut réécrit par l'approbation). Le bandeau informe
          // que la saisie est OUVERTE — c'est la réponse au retour « le badge
          // validé persiste, je ne peux plus rien saisir ».
          if (_selectedEval!.gradesCount > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 8),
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
          const SizedBox(height: 6),
        ],

        // ── ⭐ 2026-12-10 — Bandeau verrouillage + demande de déverrouillage
        // (miroir de la bannière isLocked de la GradingSheet web) ──
        if (_lockedEval) ...<Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: <Widget>[
                Row(
                  children: <Widget>[
                    evalStatusBadge(_selectedEval!.status),
                    const Spacer(),
                    MiniActionButton(
                      label: _requestingUnlock
                          ? 'Envoi…'
                          : 'Demander un déverrouillage',
                      icon: Icons.lock_open_outlined,
                      color: HelmPalette.amber,
                      filled: true,
                      onPressed: _requestingUnlock ? null : _requestUnlock,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 8),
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
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
        ],
        const SizedBox(height: 8),

        // ── Grille de saisie ──
        Expanded(child: _buildGradesGrid(maxScore)),

        // ── Barre d'enregistrement + soumission (masquée si verrouillé) ──
        if (_selectedEval != null &&
            !_lockedEval &&
            (_edits.isNotEmpty || _selectedEval!.status == 'OPEN_FOR_GRADING'))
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
                    _edits.isEmpty
                        ? 'Saisie ouverte — prête à être soumise à la direction'
                        : '${_edits.length} modification(s) non enregistrée(s)',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.graphite700,
                    ),
                  ),
                ),
                if (_selectedEval!.status == 'OPEN_FOR_GRADING') ...<Widget>[
                  MiniActionButton(
                    label: 'Soumettre',
                    icon: Icons.send,
                    filled: true,
                    onPressed: _submitting ? null : _submitGrades,
                  ),
                  const SizedBox(width: 8),
                ],
                if (_edits.isNotEmpty)
                  GradientButton(
                    label: 'Enregistrer',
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

  Widget _buildGradesGrid(num maxScore) {
    if (_selectedEval == null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: const <Widget>[
          EmptyState(
            message: 'Sélectionnez une évaluation pour saisir les notes.',
            icon: Icons.grade_outlined,
          ),
        ],
      );
    }
    if (_gradesLoading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 6; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 56, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    // ⭐ 2026-12-10 — échec API : bandeau d'erreur + Réessayer (le faux
    // « Aucun élève trouvé » est réservé à une liste VRAIMENT vide).
    if (_gradesError != null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          ErrorPanel(message: _gradesError!, onRetry: _loadGrades),
        ],
      );
    }
    if (_grades.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: const <Widget>[
          EmptyState(
            message: 'Aucun élève trouvé pour cette évaluation — vérifiez les affectations de la classe.',
            icon: Icons.people_outline,
          ),
        ],
      );
    }
    return RefreshIndicator(
      onRefresh: _loadGrades,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        itemCount: _grades.length,
        itemBuilder: (BuildContext context, int i) {
          final GradeRow row = _grades[i];
          final ({num? score, num? cm, num? cp, String? qualitative, bool absent,
                  String? absenceType})? edit =
              _edits[row.studentId];
          final num? score = edit?.score ?? row.score;
          final String status = _statusOf(row);
          final TextEditingController ctrl = _scoreCtrls[row.studentId] ??
              (_scoreCtrls[row.studentId] = TextEditingController());
          final TextEditingController cmCtrl = _cmCtrls[row.studentId] ??
              (_cmCtrls[row.studentId] = TextEditingController());
          final TextEditingController cpCtrl = _cpCtrls[row.studentId] ??
              (_cpCtrls[row.studentId] = TextEditingController());
          return _GradeInputRow(
            studentId: row.studentId,
            name: row.studentName,
            matricule: row.matricule,
            controller: ctrl,
            cmCtrl: cmCtrl,
            cpCtrl: cpCtrl,
            score: score,
            cm: edit?.cm ?? row.cm,
            cp: edit?.cp ?? row.cp,
            qualitative: edit?.qualitative ?? row.qualitativeCode,
            // ⭐ 2026-12-12 — ADAPTATION PAR NIVEAU (miroir web GradingSheet) :
            //    maternelle TS/S/PS · primaire FR CM/CP · secondaire /max.
            isMaternelle: _isMaternelle,
            useCmCp: _useCmCp,
            status: status,
            maxScore: maxScore,
            changed: edit != null,
            // ⭐ 2026-12-10 — saisie désactivée quand l'évaluation est
            // verrouillée (le backend refuse l'écriture de toute façon).
            locked: _lockedEval,
            onScore: (String raw) => _editScore(row, raw, maxScore),
            onCm: (String raw) => _editCm(row, raw),
            onCp: (String raw) => _editCp(row, raw),
            onQualitative: (String code) => _editQualitative(row, code),
            onPresent: () => _markPresent(row),
            onToggleAbsent: () => _toggleStatus(row, 'ABSENT'),
            onToggleSick: () => _toggleStatus(row, 'SICK'),
            // ⭐ 2026-12-11 — ⚙ « Détailler la présence par matière » (miroir
            //    web) : bouton uniforme, ouvre le dialogue Présence par matière.
            onOpenPresence: () => _openPresenceBySubject(row),
            // ⭐ 2026-12-11 — crayon « Corriger la fiche élève » (parité web
            //    StudentNameCell) : correction nom/sexe/téléphone parent depuis
            //    la saisie, disponible même sur fiche verrouillée.
            onEditRecord: () => _editStudentRecord(row),
          );
        },
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Rangée de saisie — élève + champ note + bascules Absent / Malade.
// ⭐ 2026-12-10 — Cas de maladie (miroir web) :
//   · M = malade (absence pour raison de santé) — bandeau « MALADE » écrit
//     sur toute la ligne de l'élève, teinte violette.
//   · A = absent — bandeau « ABSENT » sur toute la ligne, teinte rouge.
// ─────────────────────────────────────────────────────────────────────────────
class _GradeInputRow extends StatelessWidget {
  const _GradeInputRow({
    required this.studentId,
    required this.name,
    required this.matricule,
    required this.controller,
    required this.cmCtrl,
    required this.cpCtrl,
    required this.score,
    required this.cm,
    required this.cp,
    required this.qualitative,
    required this.isMaternelle,
    required this.useCmCp,
    required this.status,
    required this.maxScore,
    required this.changed,
    required this.onScore,
    required this.onCm,
    required this.onCp,
    required this.onQualitative,
    required this.onPresent,
    required this.onToggleAbsent,
    required this.onToggleSick,
    required this.onOpenPresence,
    required this.onEditRecord,
    this.locked = false,
  });

  final String studentId;
  final String name;
  final String? matricule;
  final TextEditingController controller;
  /// ⭐ CM / CP (primaire piste FR) — mêmes contrôleurs gérés par le parent.
  final TextEditingController cmCtrl;
  final TextEditingController cpCtrl;
  final num? score;
  final num? cm;
  final num? cp;
  final String? qualitative;
  /// ⭐ 2026-12-12 — adaptation par niveau (miroir web GradingSheet) :
  /// maternelle = TS/S/PS · primaire FR = CM+CP · sinon /max.
  final bool isMaternelle;
  final bool useCmCp;
  /// 'PRESENT' · 'ABSENT' · 'SICK' (malade)
  final String status;
  final num maxScore;
  final bool changed;
  final ValueChanged<String> onScore;

  /// ⭐ CM / CP / qualitatif (primaire FR / maternelle).
  final ValueChanged<String> onCm;
  final ValueChanged<String> onCp;
  final ValueChanged<String> onQualitative;

  /// ⭐ 2026-12-11 — bouton P (Présent) du groupe présence (miroir web).
  final VoidCallback onPresent;
  final VoidCallback onToggleAbsent;
  final VoidCallback onToggleSick;

  /// ⭐ 2026-12-11 — bouton ⚙ « Détailler la présence par matière » (miroir
  /// web PresenceModal) : ouvre le dialogue paysage par matière.
  final VoidCallback onOpenPresence;

  /// ⭐ 2026-12-11 — crayon « Corriger la fiche élève » (parité web).
  final VoidCallback onEditRecord;

  /// ⭐ 2026-12-10 — évaluation verrouillée (SUBMITTED/VALIDATED/LOCKED) :
  /// lecture seule jusqu'à l'approbation de la demande de déverrouillage.
  final bool locked;

  bool get _isAbsent => status == 'ABSENT';
  bool get _isSick => status == 'SICK';
  bool get _isAway => _isAbsent || _isSick;

  /// Secondaire (+ primaire piste EN) : champ note /max EN LIGNE — les
  /// autres niveaux utilisent la 2ᵉ ligne (TS/S/PS ou CM/CP/TOTAL).
  bool get _useScoreField => !isMaternelle && !useCmCp;

  static const List<(String, String, Color)> _qualCodes = <(String, String, Color)>[
    ('TS', 'Très satisfaisant', Color(0xFF059669)),
    ('S', 'Satisfaisant', Color(0xFF2563EB)),
    ('PS', 'Peu satisfaisant', Color(0xFFF59E0B)),
  ];

  static String _fmt(num? v) =>
      v == null ? '' : (v % 1 == 0 ? v.toInt().toString() : '$v');

  @override
  Widget build(BuildContext context) {
    // Valeur affichée initialisée UNE FOIS (contrôleur vivant dans l'état
    // parent) — jamais réécrite pendant la saisie pour ne pas écraser ce que
    // l'utilisateur tape ; la valeur clampée est fixée à l'enregistrement.
    final String expected = _isAway
        ? ''
        : (score == null ? '' : (score! % 1 == 0 ? score!.toInt().toString() : score!.toString()));
    if (controller.text.isEmpty && _useScoreField) {
      controller.text = expected;
    }
    if (!_isAway && useCmCp) {
      if (cmCtrl.text.isEmpty) cmCtrl.text = _fmt(cm);
      if (cpCtrl.text.isEmpty) cpCtrl.text = _fmt(cp);
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: changed
            ? const Color(0xFFEFF6FF)
            : _isSick
                ? const Color(0xFFF5F3FF) // violet-50 — malade
                : _isAbsent
                    ? const Color(0xFFFFF1F2) // rose-50 — absent
                    : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: changed
              ? HelmPalette.blue500.withValues(alpha: 0.5)
              : _isSick
                  ? const Color(0xFFDDD6FE)
                  : _isAbsent
                      ? const Color(0xFFFECDD3)
                      : HelmPalette.borderLight,
        ),
      ),
      child: Column(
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
                            name,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: _isAway ? HelmPalette.graphite500 : HelmPalette.graphite900,
                              decoration: _isAway ? TextDecoration.lineThrough : null,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        // ⭐ 2026-12-11 — crayon « Corriger la fiche élève » :
                        //   corrige une erreur de nom/prénom repérée PENDANT la
                        //   saisie — disponible même sur fiche verrouillée
                        //   (correction de la FICHE élève, pas des notes).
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
                      ],
                    ),
                    if (matricule != null && matricule!.isNotEmpty)
                      Text(
                        matricule!,
                        style: const TextStyle(fontSize: 9.5, color: HelmPalette.graphite500),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // ⭐ 2026-12-12 — le champ numérique n'apparaît QUE pour le
              //    secondaire / primaire piste EN ; maternelle et primaire FR
              //    saisissent sur la 2ᵉ ligne (TS/S/PS ou CM/CP/TOTAL).
              if (!_isAway && _useScoreField) ...<Widget>[
                SizedBox(
                  width: 76,
                  child: TextField(
                    controller: controller,
                    enabled: !locked,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: false),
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
                      suffixText: '/${maxScore % 1 == 0 ? maxScore.toInt() : maxScore}',
                      suffixStyle: const TextStyle(fontSize: 9, color: HelmPalette.graphite500),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(9)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                    ),
                    onChanged: onScore,
                  ),
                ),
                const SizedBox(width: 8),
              ],
              // ── ⭐ 2026-12-11 — Colonne Présence : groupe UNIFORME [P][A][M][⚙]
              //    (miroir web GradingSheet) — 4 boutons de la MÊME taille
              //    (34 px), le ⚙ « Détailler la présence par matière » est
              //    toujours visible sans troncature et ouvre le dialogue
              //    paysage « Présence par matière » (PresenceModal web).
              ExamPresenceButtonGroup(
                status: status,
                locked: locked,
                onPresent: onPresent,
                onAbsent: onToggleAbsent,
                onSick: onToggleSick,
                onOpenPresence: onOpenPresence,
              ),
            ],
          ),
          // ⭐ 2026-12-12 — 2ᵉ ligne de saisie adaptée au niveau (miroir
          //    rattrapage / GradingSheet web) : maternelle TS/S/PS · primaire
          //    FR CM /18 + CP /2 + TOTAL (CP éditable si CM ≥ 10).
          if (!_isAway && !_useScoreField) ...<Widget>[
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                if (isMaternelle)
                  for (final (String, String, Color) q in _qualCodes) ...<Widget>[
                    _QualButton(
                      code: q.$1,
                      tooltip: q.$2,
                      color: q.$3,
                      active: qualitative == q.$1,
                      disabled: locked,
                      onTap: () => onQualitative(q.$1),
                    ),
                    const SizedBox(width: 4),
                  ]
                else ...<Widget>[
                  _scoreField(
                    controller: cmCtrl,
                    enabled: !locked,
                    max: 18,
                    label: 'CM',
                    onChanged: onCm,
                  ),
                  const SizedBox(width: 6),
                  _scoreField(
                    controller: cpCtrl,
                    enabled: !locked && ((cm ?? 0) >= 10),
                    max: 2,
                    label: 'CP',
                    onChanged: onCp,
                  ),
                  const SizedBox(width: 6),
                  // TOTAL = CM + CP — bleu gras (jamais de total seul).
                  Container(
                    width: 52,
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: (cm != null || cp != null)
                          ? const Color(0xFF1D4ED8)
                          : const Color(0xFFF3F4F6),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: HelmPalette.borderLight),
                    ),
                    child: Text(
                      (cm != null || cp != null)
                          ? 'Total ${(cm ?? 0) + (cp ?? 0)}'
                          : 'Total —',
                      style: TextStyle(
                        fontSize: 8.5,
                        fontWeight: FontWeight.w800,
                        color: (cm != null || cp != null)
                            ? Colors.white
                            : HelmPalette.graphite500,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
          // ⭐ Bandeau sur TOUTE la ligne de l'élève : « MALADE » / « ABSENT »
          if (_isAway) ...<Widget>[
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 7),
              decoration: BoxDecoration(
                color: _isSick ? const Color(0xFF7C3AED) : const Color(0xFFB91C1C),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _isSick ? 'MALADE' : 'ABSENT',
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

  /// Champ CM / CP (primaire piste FR) — mêmes styles que le champ note
  /// (rayon 9, densité, suffixe du barème — miroir rattrapage).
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
          fillColor: const Color(0xFFF8FAFC),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(9)),
        ),
      ),
    );
  }
}

/// Bouton qualitatif TS / S / PS (maternelle) — même style que le
/// rattrapage (miroir web GradingSheet).
class _QualButton extends StatelessWidget {
  const _QualButton({
    required this.code,
    required this.tooltip,
    required this.color,
    required this.active,
    required this.disabled,
    required this.onTap,
  });

  final String code;
  final String tooltip;
  final Color color;
  final bool active;
  final bool disabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: disabled ? null : onTap,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          width: 44,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? color : color.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: active ? color : color.withValues(alpha: 0.35),
            ),
          ),
          child: Text(
            code,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w900,
              color: active ? Colors.white : color,
            ),
          ),
        ),
      ),
    );
  }
}
