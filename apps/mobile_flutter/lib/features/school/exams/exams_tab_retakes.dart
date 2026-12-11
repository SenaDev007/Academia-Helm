import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_repository.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — ONGLET « RATTRAPAGE » (absence / maladie) — lot 2026-12-12.
// Nouvel onglet JUSTE APRÈS « Déverrouillage », organisé comme la Saisie des
// notes (miroir exams_tab_grades.dart) :
//   1. Sélecteurs Classe → Période → Évaluation
//   2. Fiche de rattrapage : SEULS les élèves marqués ABSENT/SICK en session
//      normale (éligibilité serveur GET /institutional-exams/retakes/…)
//   3. Saisie ADAPTÉE AU NIVEAU :
//        · Maternelle  : TS / S / PS (qualitatif)
//        · Primaire    : CM (/18) + CP (/2) — CP éditable si CM ≥ 10
//        · Secondaire  : note /maxScore (1er cycle 6e→3e, 2nd cycle 2nde→Tle)
//      Piste anglophone : Nursery/Primary → mêmes barèmes EN.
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
  ExamEvaluation? _selectedEval;

  RetakeSheetData? _sheet;
  bool _sheetLoading = false;
  String? _sheetError;
  bool _saving = false;
  bool _validating = false;
  bool _adminEdit = false;

  /// Modifications locales : studentId → note de rattrapage en cours de saisie.
  final Map<String, RetakeEdit> _edits = <String, RetakeEdit>{};
  /// Contrôleurs de saisie (recréés au chargement, disposés au reset).
  final Map<String, TextEditingController> _scoreCtrls = <String, TextEditingController>{};
  final Map<String, TextEditingController> _cmCtrls = <String, TextEditingController>{};
  final Map<String, TextEditingController> _cpCtrls = <String, TextEditingController>{};

  @override
  void initState() {
    super.initState();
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
    final String n =
        '${_selectedEval?.className ?? ''} ${_classes.where((Map<String, dynamic> c) => '${c['id']}' == _classId).map((Map<String, dynamic> c) => '${c['name'] ?? ''}').join(' ')}'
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
  bool get _validated => _sheet?.allValidated ?? false;
  bool get _canEdit => !_validated || _adminEdit;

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
        _repo!.classes(year),
        _repo!.periods(year),
        // Toutes les évaluations NON annulées : le rattrapage concerne surtout
        // les sessions saisies/verrouillées (SUBMITTED/VALIDATED/LOCKED) mais
        // aussi les fiches en cours (OPEN_FOR_GRADING, DRAFT avec absences).
        _repo!.evaluations(year,
            status: 'OPEN_FOR_GRADING,SUBMITTED,PLANNED,DRAFT,VALIDATED,LOCKED'),
      ]);
      if (!mounted) return;
      setState(() {
        _classes = res[0] as List<Map<String, dynamic>>;
        _periods = res[1] as List<ExamPeriod>;
        _evaluations = res[2] as List<ExamEvaluation>;
        if (_classId == null && _classes.isNotEmpty) _classId = '${_classes.first['id']}';
        if (_periodId == null && _periods.isNotEmpty) _periodId = _periods.first.id;
        _loading = false;
        if (_classes.isEmpty && _evaluations.isEmpty) {
          _error = 'Impossible de charger le rattrapage — vérifiez la connexion puis réessayez.';
        }
      });
      await _loadSheet();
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

  Future<void> _loadSheet() async {
    final ExamEvaluation? ev = _selectedEval;
    if (ev == null || _repo == null) {
      _disposeCtrls();
      setState(() => _sheet = null);
      return;
    }
    setState(() => _sheetLoading = true);
    final Map<String, RetakeSheetData>? sheets = await _repo!.retakeSheets(<String>[ev.id]);
    if (!mounted) return;
    if (sheets == null) {
      setState(() {
        _sheetError = 'Impossible de charger la fiche de rattrapage — vérifiez la connexion puis réessayez.';
        _sheet = null;
        _sheetLoading = false;
      });
      return;
    }
    _disposeCtrls();
    final RetakeSheetData data = sheets[ev.id] ??
        RetakeSheetData(evaluationId: ev.id, maxScore: ev.maxScore, rows: const <RetakeRow>[]);
    for (final RetakeRow r in data.rows) {
      _scoreCtrls[r.studentId] = TextEditingController(
          text: r.score == null ? '' : (r.score! % 1 == 0 ? r.score!.toInt().toString() : '${r.score}'));
      _cmCtrls[r.studentId] = TextEditingController(
          text: r.cm == null ? '' : (r.cm! % 1 == 0 ? r.cm!.toInt().toString() : '${r.cm}'));
      _cpCtrls[r.studentId] = TextEditingController(
          text: r.cp == null ? '' : (r.cp! % 1 == 0 ? r.cp!.toInt().toString() : '${r.cp}'));
    }
    setState(() {
      _sheet = data;
      _sheetError = null;
      _sheetLoading = false;
      _edits.clear();
      _adminEdit = false;
    });
  }

  // ── Édition ──
  RetakeEdit _editFor(RetakeRow row) => _edits[row.studentId] ?? _baseEdit(row);

  void _editScore(RetakeRow row, String raw) {
    final String cleaned = raw.trim().replaceAll(',', '.');
    final num max = _sheet?.maxScore ?? _selectedEval?.maxScore ?? 20;
    final RetakeEdit cur = _editFor(row);
    if (cleaned.isEmpty) {
      setState(() => _edits[row.studentId] = RetakeEdit(
          score: null, cm: cur.cm, cp: cur.cp, qualitative: cur.qualitative, absent: cur.absent));
      return;
    }
    final num? v = num.tryParse(cleaned);
    if (v == null) return;
    final num clamped = v > max ? max : (v < 0 ? 0 : v);
    setState(() => _edits[row.studentId] = RetakeEdit(
        score: clamped, cm: cur.cm, cp: cur.cp, qualitative: cur.qualitative, absent: null));
  }

  void _editCm(RetakeRow row, String raw) {
    final String cleaned = raw.trim().replaceAll(',', '.');
    final num? v = cleaned.isEmpty ? null : num.tryParse(cleaned);
    if (cleaned.isNotEmpty && v == null) return;
    final num clamped = v == null ? 0 : (v > 18 ? 18 : (v < 0 ? 0 : v));
    final RetakeEdit cur = _editFor(row);
    setState(() => _edits[row.studentId] = RetakeEdit(
        score: cur.score,
        cm: clamped,
        // ⭐ Parité web : CP éditable seulement si CM ≥ 10 — si CM retombe
        //    sous 10, la valeur CP en cours est effacée (champ + édition).
        cp: clamped < 10 ? null : cur.cp,
        qualitative: cur.qualitative,
        absent: null));
    if (clamped < 10) {
      final TextEditingController? cpCtrl = _cpCtrls[row.studentId];
      if (cpCtrl != null && cpCtrl.text.isNotEmpty) cpCtrl.clear();
    }
  }

  void _editCp(RetakeRow row, String raw) {
    final String cleaned = raw.trim().replaceAll(',', '.');
    final num? v = cleaned.isEmpty ? null : num.tryParse(cleaned);
    if (cleaned.isNotEmpty && v == null) return;
    final num clamped = v == null ? 0 : (v > 2 ? 2 : (v < 0 ? 0 : v));
    final RetakeEdit cur = _editFor(row);
    setState(() => _edits[row.studentId] = RetakeEdit(
        score: cur.score, cm: cur.cm, cp: clamped, qualitative: cur.qualitative, absent: null));
  }

  void _setQualitative(RetakeRow row, String code) {
    final RetakeEdit cur = _editFor(row);
    setState(() => _edits[row.studentId] = RetakeEdit(
        score: cur.score, cm: cur.cm, cp: cur.cp, qualitative: code, absent: null));
  }

  /// Bascule A/M — l'élève est encore absent/malade AU rattrapage : le Grade
  /// original reste en absence (trace conservée). Re-cliquer remet à vide.
  void _toggleRetakeAbsent(RetakeRow row, String type) {
    final RetakeEdit cur = _editFor(row);
    final String? next = cur.absent == type ? null : type;
    setState(() => _edits[row.studentId] = RetakeEdit(
        score: next != null ? null : cur.score,
        cm: next != null ? null : cur.cm,
        cp: next != null ? null : cur.cp,
        qualitative: next != null ? null : cur.qualitative,
        absent: next));
    final TextEditingController? ctrl = _scoreCtrls[row.studentId];
    if (ctrl != null && next != null && ctrl.text.isNotEmpty) ctrl.clear();
  }

  RetakeEdit _baseEdit(RetakeRow row) => RetakeEdit(
        score: row.score,
        cm: row.cm,
        cp: row.cp,
        qualitative: row.qualitativeCode,
        absent: row.retakeAbsent ? (row.retakeAbsenceType ?? 'ABSENT') : null,
      );

  // ── Enregistrement / validation ──
  List<Map<String, dynamic>> _buildPayload() {
    final ExamEvaluation? ev = _selectedEval;
    if (ev == null) return const <Map<String, dynamic>>[];
    final List<Map<String, dynamic>> payload = <Map<String, dynamic>>[];
    _edits.forEach((String studentId, RetakeEdit e) {
      final bool hasValue = e.absent != null ||
          e.score != null ||
          e.qualitative != null ||
          (_useCmCp && (e.cm != null || e.cp != null));
      if (!hasValue) return;
      payload.add(<String, dynamic>{
        'studentId': studentId,
        // ⭐ isAbsent=true pour ABSENT et SICK (miroir saisie normale/web).
        'isAbsent': e.absent != null,
        'absenceType': e.absent,
        if (_isMaternelle)
          'qualitativeCode': e.absent != null ? null : e.qualitative
        else ...<String, dynamic>{
          // ⭐ 2026-12-12 — CM/CP obligatoires pour le PRIMAIRE piste FR
          //    (miroir web RetakeSheet) ; piste EN → saisie numérique.
          if (_useCmCp) ...<String, dynamic>{
            'cm': e.absent != null ? null : e.cm,
            'cp': e.absent != null ? null : e.cp,
            // Primaire : score = CM + CP (miroir web GradingSheet).
            'score': e.absent != null ? null : ((e.cm ?? 0) + (e.cp ?? 0)),
          } else
            'score': e.absent != null ? null : e.score,
        },
        'maxScore': ev.maxScore,
        'comment': '',
      });
    });
    return payload;
  }

  Future<void> _save() async {
    final ExamEvaluation? ev = _selectedEval;
    if (ev == null || _repo == null || _saving) return;
    final List<Map<String, dynamic>> payload = _buildPayload();
    if (payload.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Rien à enregistrer — saisissez au moins une note de rattrapage.'),
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    setState(() => _saving = true);
    // ⭐ Après validation : l'ADMINISTRATION seule peut modifier — le passage
    //    se fait par admin-update qui RÉAPPLIQUE immédiatement au Grade
    //    original (registre/bulletins à jour).
    final String? error = _validated
        ? await _repo!.adminUpdateRetakes(ev.id, payload)
        : (await _repo!.saveRetakes(ev.id, payload) ? null : 'Enregistrement impossible — vérifiez la connexion puis réessayez.');
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(error ??
          (_validated
              ? '${payload.length} note(s) corrigée(s) par l\u2019administration — registre/bulletins mis à jour.'
              : '${payload.length} note(s) de rattrapage enregistrée(s).')),
      backgroundColor: error != null ? HelmPalette.crimson500 : HelmPalette.emeraldDeep,
      behavior: SnackBarBehavior.floating,
    ));
    if (error == null) await _loadSheet();
  }

  Future<void> _validate() async {
    final ExamEvaluation? ev = _selectedEval;
    if (ev == null || _repo == null || _validating) return;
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
    // ⭐ Enregistrer d'abord les saisies en cours (silencieux), puis valider.
    setState(() => _validating = true);
    final List<Map<String, dynamic>> payload = _buildPayload();
    if (payload.isNotEmpty && !_validated) {
      await _repo!.saveRetakes(ev.id, payload);
    }
    final String? error = await _repo!.validateRetakes(ev.id);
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

    final List<ExamEvaluation> selectable = _evalsForSelection;
    final num maxScore = _sheet?.maxScore ?? _selectedEval?.maxScore ?? 20;

    return Column(
      children: <Widget>[
        // ── Sélecteurs (classe / période / évaluation) — miroir saisie normale ──
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              FilterRow(
                label: 'Classe',
                options: _classes,
                selectedId: _classId,
                idOf: (dynamic c) => '${(c as Map<String, dynamic>)['id']}',
                labelOf: (dynamic c) => '${(c as Map<String, dynamic>)['name'] ?? 'Classe'}',
                onSelect: (String id) {
                  setState(() {
                    _classId = id;
                    _selectedEval = null;
                    _sheet = null;
                    _sheetError = null;
                  });
                },
              ),
              const SizedBox(height: 8),
              FilterRow(
                label: 'Période',
                options: _periods,
                selectedId: _periodId,
                idOf: (dynamic p) => (p as ExamPeriod).id,
                labelOf: (dynamic p) => (p as ExamPeriod).name,
                onSelect: (String id) {
                  setState(() {
                    _periodId = id;
                    _selectedEval = null;
                    _sheet = null;
                    _sheetError = null;
                  });
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),

        // ── Sélection de l'évaluation ──
        if (selectable.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: EmptyState(
              message:
                  'Aucune évaluation pour cette classe et cette période — le rattrapage se fait sur les évaluations existantes.',
              icon: Icons.restart_alt_outlined,
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: FilterRow(
              label: 'Évaluation à rattraper',
              options: selectable,
              selectedId: _selectedEval?.id,
              idOf: (dynamic e) => (e as ExamEvaluation).id,
              labelOf: (dynamic e) => (e as ExamEvaluation).displayTitle,
              onSelect: (String id) {
                setState(() {
                  _selectedEval =
                      selectable.firstWhere((ExamEvaluation e) => e.id == id);
                  _sheetError = null;
                });
                _loadSheet();
              },
            ),
          ),
        const SizedBox(height: 8),

        // ── Statut + actions (valider / mode admin) ──
        if (_selectedEval != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: <Widget>[
                evalStatusBadge(_selectedEval!.status),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: _validated
                        ? const Color(0xFFFEF2F2)
                        : (_sheet?.hasRetakes ?? false)
                            ? const Color(0xFFF5F3FF)
                            : const Color(0xFFF9FAFB),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                        color: _validated
                            ? const Color(0xFFFECACA)
                            : (_sheet?.hasRetakes ?? false)
                                ? const Color(0xFFDDD6FE)
                                : const Color(0xFFE5E7EB)),
                  ),
                  child: Text(
                    _validated
                        ? 'Validé · verrouillé'
                        : (_sheet?.hasRetakes ?? false)
                            ? 'Rattrapage en cours'
                            : 'Non commencé',
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      color: _validated
                          ? const Color(0xFFB91C1C)
                          : (_sheet?.hasRetakes ?? false)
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
                if (!_validated && (_sheet?.hasRetakes ?? false)) ...<Widget>[
                  MiniActionButton(
                    label: _validating ? 'Validation…' : 'Valider le rattrapage',
                    icon: Icons.verified_outlined,
                    color: const Color(0xFF7C3AED),
                    filled: true,
                    onPressed: _validating ? null : _validate,
                  ),
                ],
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
                  const Icon(Icons.lock_outline, size: 14, color: Color(0xFFB91C1C)),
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
        else if (_sheet?.hasRetakes ?? false)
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
                  Icon(Icons.verified_outlined, size: 14, color: Color(0xFF6D28D9)),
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
        Expanded(child: _buildSheet(maxScore)),

        // ── Barre d'enregistrement ──
        if (_selectedEval != null && _edits.isNotEmpty && _canEdit)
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

  Widget _buildSheet(num maxScore) {
    if (_selectedEval == null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: const <Widget>[
          EmptyState(
            message: 'Sélectionnez une évaluation pour saisir les rattrapages.',
            icon: Icons.restart_alt_outlined,
          ),
        ],
      );
    }
    if (_sheetLoading) {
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
    if (_sheetError != null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[ErrorPanel(message: _sheetError!, onRetry: _loadSheet)],
      );
    }
    final List<RetakeRow> rows = _sheet?.rows ?? const <RetakeRow>[];
    if (rows.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          EmptyState(
            message: 'Aucun élève marqué ABSENT ou MALADE en session normale '
                'pour « ${_selectedEval!.displayTitle} » — rien à rattraper.',
            icon: Icons.emoji_people_outlined,
          ),
        ],
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      itemCount: rows.length,
      itemBuilder: (BuildContext ctx, int index) {
        final RetakeRow row = rows[index];
        return _RetakeInputRow(
          row: row,
          isMaternelle: _isMaternelle,
          useCmCp: _useCmCp,
          maxScore: maxScore,
          readOnly: !_canEdit,
          edit: _edits[row.studentId] ??
              _baseEdit(row),
          scoreCtrl: _scoreCtrls[row.studentId]!,
          cmCtrl: _cmCtrls[row.studentId]!,
          cpCtrl: _cpCtrls[row.studentId]!,
          onScore: (String v) => _editScore(row, v),
          onCm: (String v) => _editCm(row, v),
          onCp: (String v) => _editCp(row, v),
          onQualitative: (String code) => _setQualitative(row, code),
          onToggleAbsent: (String type) => _toggleRetakeAbsent(row, type),
        );
      },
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

/// Ligne d'un élève éligible dans la fiche de rattrapage — adaptation niveau :
/// maternelle TS/S/PS · primaire CM/CP · secondaire note /maxScore · mini
/// boutons A/M pour « encore absent/malade au rattrapage » (miroir web).
class _RetakeInputRow extends StatelessWidget {
  final RetakeRow row;
  final bool isMaternelle;
  /// ⭐ 2026-12-12 — CM /18 + CP /2 + TOTAL : PRIMAIRE piste FR uniquement
  /// (niveau codé 'PRIMAIRE' — 'PRIMARY' = piste EN → saisie numérique).
  final bool useCmCp;
  final num maxScore;
  final bool readOnly;
  final RetakeEdit edit;
  final TextEditingController scoreCtrl;
  final TextEditingController cmCtrl;
  final TextEditingController cpCtrl;
  final ValueChanged<String> onScore;
  final ValueChanged<String> onCm;
  final ValueChanged<String> onCp;
  final ValueChanged<String> onQualitative;
  final ValueChanged<String> onToggleAbsent;

  const _RetakeInputRow({
    required this.row,
    required this.isMaternelle,
    required this.useCmCp,
    required this.maxScore,
    required this.readOnly,
    required this.edit,
    required this.scoreCtrl,
    required this.cmCtrl,
    required this.cpCtrl,
    required this.onScore,
    required this.onCm,
    required this.onCp,
    required this.onQualitative,
    required this.onToggleAbsent,
  });

  static const List<(String, String, Color)> _qualCodes = <(String, String, Color)>[
    ('TS', 'Très satisfaisant', Color(0xFF059669)),
    ('S', 'Satisfaisant', Color(0xFF2563EB)),
    ('PS', 'Peu satisfaisant', Color(0xFFF59E0B)),
  ];

  @override
  Widget build(BuildContext context) {
    final bool absentNow = edit.absent != null;
    final bool disabled = readOnly || absentNow;
    final bool originalSick = row.absenceType == 'SICK';

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: absentNow
            ? (edit.absent == 'SICK' ? const Color(0xFFF5F3FF) : const Color(0xFFFFF1F2))
            : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: absentNow
                ? (edit.absent == 'SICK' ? const Color(0xFFDDD6FE) : const Color(0xFFFECACA))
                : HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // ── Identité + absence d'origine ──
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  row.studentName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 12.5, fontWeight: FontWeight.w800, color: HelmPalette.navy900),
                ),
              ),
              if (row.matricule != null && row.matricule!.isNotEmpty)
                Text(
                  row.matricule!,
                  style: const TextStyle(
                      fontSize: 10, fontWeight: FontWeight.w600, color: HelmPalette.graphite500),
                ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: originalSick ? const Color(0xFFEDE9FE) : const Color(0xFFFFE4E6),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  originalSick ? 'MALADE (session)' : 'ABSENT (session)',
                  style: TextStyle(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w800,
                    color: originalSick ? const Color(0xFF6D28D9) : const Color(0xFF9F1239),
                  ),
                ),
              ),
              if (row.status == 'VALIDATED') ...<Widget>[
                const SizedBox(width: 6),
                const Icon(Icons.lock_outline, size: 12, color: Color(0xFFB91C1C)),
              ],
            ],
          ),
          const SizedBox(height: 8),

          // ── Saisie adaptée au niveau + A/M ──
          Row(
            children: <Widget>[
              if (absentNow) ...<Widget>[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: edit.absent == 'SICK' ? const Color(0xFF7C3AED) : const Color(0xFFDC2626),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    edit.absent == 'SICK' ? 'MALADE AU RATTRAPAGE' : 'ABSENT AU RATTRAPAGE',
                    style: const TextStyle(
                        fontSize: 9, fontWeight: FontWeight.w800, color: Colors.white),
                  ),
                ),
              ] else if (isMaternelle) ...<Widget>[
                // ⭐ Maternelle : TS / S / PS (qualitatif — miroir web)
                for (final (String, String, Color) q in _qualCodes) ...<Widget>[
                  _QualButton(
                    code: q.$1,
                    tooltip: q.$2,
                    color: q.$3,
                    active: edit.qualitative == q.$1,
                    disabled: disabled,
                    onTap: () => onQualitative(q.$1),
                  ),
                  const SizedBox(width: 6),
                ],
              ] else if (useCmCp) ...<Widget>[
                // ⭐ 2026-12-12 — Primaire piste FR : colonnes CM /18 + CP /2
                //    + TOTAL calculé (obligatoires, miroir web RetakeSheet).
                //    CP éditable si CM ≥ 10 (miroir web).
                _scoreField(
                  controller: cmCtrl,
                  enabled: !disabled,
                  max: 18,
                  label: 'CM',
                  onChanged: onCm,
                ),
                const SizedBox(width: 6),
                _scoreField(
                  controller: cpCtrl,
                  enabled: !disabled && ((edit.cm ?? row.cm ?? 0) >= 10),
                  max: 2,
                  label: 'CP',
                  onChanged: onCp,
                ),
                const SizedBox(width: 6),
                // ⭐ TOTAL = CM + CP — bleu gras (jamais de total seul).
                Container(
                  width: 52,
                  height: 32,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: (edit.cm != null || edit.cp != null ||
                            row.cm != null || row.cp != null)
                        ? const Color(0xFF1D4ED8)
                        : const Color(0xFFF3F4F6),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: HelmPalette.borderLight),
                  ),
                  child: Text(
                    (edit.cm != null || edit.cp != null ||
                            row.cm != null || row.cp != null)
                        ? 'Total ${(edit.cm ?? row.cm ?? 0) + (edit.cp ?? row.cp ?? 0)}'
                        : 'Total —',
                    style: TextStyle(
                      fontSize: 8.5,
                      fontWeight: FontWeight.w800,
                      color: (edit.cm != null || edit.cp != null ||
                              row.cm != null || row.cp != null)
                          ? Colors.white
                          : HelmPalette.graphite500,
                    ),
                  ),
                ),
              ] else ...<Widget>[
                // ⭐ Secondaire (1er/2nd cycle) + primaire piste EN : note /max
                _scoreField(
                  controller: scoreCtrl,
                  enabled: !disabled,
                  max: maxScore,
                  label: null,
                  onChanged: onScore,
                ),
              ],
              const Spacer(),
              // ⭐ Mini boutons A/M — encore absent/malade au rattrapage
              _MiniToggle(
                label: 'A',
                color: const Color(0xFFDC2626),
                active: edit.absent == 'ABSENT',
                disabled: readOnly,
                onTap: () => onToggleAbsent('ABSENT'),
              ),
              const SizedBox(width: 4),
              _MiniToggle(
                label: 'M',
                color: const Color(0xFF7C3AED),
                active: edit.absent == 'SICK',
                disabled: readOnly,
                onTap: () => onToggleAbsent('SICK'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _scoreField({
    required TextEditingController controller,
    required bool enabled,
    required num max,
    required String? label,
    required ValueChanged<String> onChanged,
  }) {
    return SizedBox(
      width: label == null ? 74 : 62,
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
          hintText: label ?? 'Note',
          suffixText: label == null ? '/$max' : null,
          suffixStyle: const TextStyle(
              fontSize: 9.5, fontWeight: FontWeight.w700, color: HelmPalette.graphite500),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          filled: !enabled,
          fillColor: enabled ? null : const Color(0xFFF3F4F6),
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: HelmPalette.borderLight)),
        ),
      ),
    );
  }
}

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
          width: 38,
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? color : Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: active ? color : HelmPalette.borderLight),
          ),
          child: Text(
            code,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: active ? Colors.white : HelmPalette.graphite700,
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniToggle extends StatelessWidget {
  final String label;
  final Color color;
  final bool active;
  final bool disabled;
  final VoidCallback onTap;

  const _MiniToggle({
    required this.label,
    required this.color,
    required this.active,
    required this.disabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label == 'A'
          ? 'Encore absent au rattrapage'
          : 'Encore malade au rattrapage',
      child: InkWell(
        onTap: disabled ? null : onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: 28,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? color : Colors.white,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: active ? color : color.withValues(alpha: 0.35)),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              color: active ? Colors.white : color,
            ),
          ),
        ),
      ),
    );
  }
}
