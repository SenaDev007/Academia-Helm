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
import 'exams_scope.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Validation » (⭐ refonte 2026-12-13, miroir EXACT
// de la page web /app/exams/validation — source de vérité).
//
// Vue HIÉRARCHIQUE (fin de la liste plate) :
//   Trimestre → sessions groupées (classe × type × période × dates) →
//   fiche de détail EN LECTURE SEULE (ValidationDetailSheet web : élèves en
//   lignes × matières en colonnes : TS/S/PS maternelle · CM+CP+Total
//   primaire · note /20 secondaire · rang · seuil · appréciation).
//
// Actions (mêmes endpoints que le web) :
//   • GET   /institutional-exams/evaluations?status=SUBMITTED (scopé niveau+piste)
//   • GET   /institutional-exams/grades/evaluations?ids=a,b,c (batch, fiche brute)
//   • PATCH /institutional-exams/evaluations/:id/validate    (« Approuver tout »
//     + action secondaire par matière — erreurs serveur EXACTES affichées,
//     hotfix web 2026-11-18 répliqué : plus de faux succès)
//   • POST  /institutional-exams/evaluations/:id/cancel { reason }
//     (« Rejeter tout » + action secondaire par matière, motif obligatoire)
// Une fois VALIDATED, les notes apparaissent au registre et aux bulletins.
// ⭐ ISOLATION : requête scopée schoolLevelId + language (piste déduite du
//    niveau sélectionné à l'ÉTAPE 1 du module).
// ═══════════════════════════════════════════════════════════════════════════

class ExamsValidationTab extends ConsumerStatefulWidget {
  const ExamsValidationTab({super.key});

  @override
  ConsumerState<ExamsValidationTab> createState() => _ExamsValidationTabState();
}

class _ExamsValidationTabState extends ConsumerState<ExamsValidationTab> {
  ExamsRepository? _repo;
  bool _loading = true;
  String? _error;
  List<ExamEvaluation> _pending = const <ExamEvaluation>[];
  List<ExamPeriod> _periods = const <ExamPeriod>[];

  ExamScope? get _scope => examScopeOf(ref);
  bool get _isMaternelle => _scope?.isMaternelle ?? false;
  bool get _isPrimaire => _scope?.isPrimaire ?? false;
  bool get _isSecondaire => _scope?.isSecondaire ?? false;
  bool get _isEN => _scope?.isEN ?? false;

  @override
  void initState() {
    super.initState();
    ref.listenManual<ExamScopeState>(examScopeProvider, (ExamScopeState? prev, ExamScopeState next) {
      if (prev?.scope?.levelId != next.scope?.levelId) _load();
    });
    _load();
  }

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
      // ⭐ SCOPÉ niveau + piste (miroir getPendingValidations web).
      //    ⭐ 2026-12-16 (PARITÉ WEB) — variante STRICTE + bypass cache :
      //    `evaluations()` avalait toute erreur HTTP → _pending=[] → faux
      //    « Aucune évaluation en attente de validation ». Le web laisse
      //    remonter l'erreur (toast) — on affiche désormais le panneau
      //    d'erreur + Réessayer, jamais un faux vide.
      List<ExamEvaluation> pending = const <ExamEvaluation>[];
      List<ExamPeriod> freshPeriods = const <ExamPeriod>[];
      bool failed = false;
      try {
        ApiClient.bypassCache = true;
        final List<ExamEvaluation>? strict = await _repo!.evaluationsStrict(
            year,
            status: 'SUBMITTED',
            schoolLevelId: scope.levelId,
            language: scope.language);
        freshPeriods = await _repo!.periods(year);
        if (strict == null) {
          failed = true;
        } else {
          pending = strict;
        }
      } finally {
        ApiClient.bypassCache = false;
      }
      if (!mounted) return;
      setState(() {
        _pending = pending;
        _periods = freshPeriods;
        _loading = false;
        if (failed) {
          _error = 'Impossible de charger les validations — vérifiez la connexion puis réessayez.';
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

  // ── Regroupement (miroir EXACT du `grouped` web) ───────────────────────────
  // clé = classId | evaluationTypeId | periodId | startDate | endDate.
  List<_ValGroup> _buildGroups() {
    final Map<String, _ValGroup> map = <String, _ValGroup>{};
    for (final ExamEvaluation ev in _pending) {
      final String classId = ev.classId ?? '_no_class';
      final String typeId = ev.evaluationTypeId ?? '_no_type';
      final String periodId = ev.periodId ?? '_no_period';
      final String sd = ev.startDate ?? ev.evaluationDate;
      final String ed = ev.endDate ?? ev.startDate ?? ev.evaluationDate;
      final String key = '$classId|$typeId|$periodId|$sd|$ed';
      final _ValGroup g = map.putIfAbsent(
        key,
        () => _ValGroup(
          periodId: periodId,
          periodName: ev.periodName ?? '',
          classId: classId,
          className: ev.className ?? 'Sans classe',
          evaluationTypeId: typeId,
          evaluationTypeName: ev.evaluationTypeName ?? 'Évaluation',
          evaluationTypeCode: ev.evaluationTypeCode,
          startDate: ev.startDate,
          endDate: ev.endDate,
        ),
      );
      g.evaluations.add(ev);
      if (ev.subjectId != null &&
          ev.subjectId!.isNotEmpty &&
          !g.subjects.any((_ValSubject s) => s.id == ev.subjectId)) {
        g.subjects.add(_ValSubject(id: ev.subjectId!, name: ev.subjectName ?? 'Matière'));
      }
    }
    final List<_ValGroup> groups = map.values.toList();
    int periodOrder(String periodId) {
      final int idx = _periods.indexWhere((ExamPeriod p) => p.id == periodId);
      return idx == -1 ? 999 : idx;
    }

    groups.sort((_ValGroup a, _ValGroup b) {
      final int cmp = periodOrder(a.periodId) - periodOrder(b.periodId);
      if (cmp != 0) return cmp;
      final int cls = a.className.toLowerCase().compareTo(b.className.toLowerCase());
      if (cls != 0) return cls;
      final DateTime da = DateTime.tryParse(a.startDate ?? a.evaluations.first.evaluationDate) ?? DateTime(2000);
      final DateTime db = DateTime.tryParse(b.startDate ?? b.evaluations.first.evaluationDate) ?? DateTime(2000);
      return da.compareTo(db);
    });
    return groups;
  }

  /// Ouvre la fiche de détail EN LECTURE SEULE (miroir ValidationDetailSheet).
  Future<void> _openDetail(_ValGroup group) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (BuildContext ctx) => _ValidationDetailSheet(
        group: group,
        isMaternelle: _isMaternelle,
        isPrimaire: _isPrimaire,
        isSecondaire: _isSecondaire,
        isEN: _isEN,
        repo: _repo ?? ExamsRepository(ref.read(apiClientProvider).dio),
        onDone: () {
          Navigator.of(ctx).pop();
          _load();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      // ⭐ FIX « zone grise à l'infini » : chargement explicite (cf. grades).
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 40, 16, 24),
        children: <Widget>[
          const Center(child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(height: 14),
          const Center(
            child: Text(
              'Chargement des validations en attente…',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite700),
            ),
          ),
          const SizedBox(height: 20),
          for (int i = 0; i < 3; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 88, radius: 14),
            const SizedBox(height: 10),
          ],
        ],
      );
    }
    final List<_ValGroup> groups = _buildGroups();
    // Sessions groupées PAR TRIMESTRE (ordre des périodes).
    final Map<String, List<_ValGroup>> byPeriod = <String, List<_ValGroup>>{};
    for (final _ValGroup g in groups) {
      byPeriod.putIfAbsent(g.periodId, () => <_ValGroup>[]).add(g);
    }
    final List<String> periodIds = byPeriod.keys.toList()
      ..sort((String a, String b) {
        int order(String id) {
          final int idx = _periods.indexWhere((ExamPeriod p) => p.id == id);
          return idx == -1 ? 999 : idx;
        }
        return order(a) - order(b);
      });

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          SectionHeader(
            title: 'Évaluations soumises — à valider',
            trailing: Text(
              '${_pending.length}',
              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: HelmPalette.graphite500),
            ),
          ),
          // Bandeau info — miroir du bandeau bleu web.
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFBFDBFE)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Icon(Icons.shield_outlined, size: 16, color: Color(0xFF2563EB)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Une fois validée, une évaluation ne peut plus être modifiée '
                    'par l\u2019enseignant sans une demande de déverrouillage formelle.',
                    style: const TextStyle(fontSize: 10.5, color: Color(0xFF1E40AF), height: 1.4),
                  ),
                ),
              ],
            ),
          ),
          if (groups.isEmpty)
            const EmptyState(
              message:
                  'Aucune évaluation en attente de validation — tout est déjà traité pour cette année.',
              icon: Icons.verified_outlined,
            )
          else
            for (final String periodId in periodIds) ...<Widget>[
              SectionHeader(
                title: translatePeriodName(
                    byPeriod[periodId]!.first.periodName, _scope?.language),
              ),
              ...byPeriod[periodId]!.map(((_ValGroup g) => _SessionCard(
                    group: g,
                    isEN: _isEN,
                    onTap: () => _openDetail(g),
                  ))),
              const SizedBox(height: 6),
            ],
        ],
      ),
    );
  }
}

// ─── Groupe de session (miroir GroupedEvaluation web) ────────────────────────

class _ValSubject {
  final String id;
  final String name;
  const _ValSubject({required this.id, required this.name});
}

class _ValGroup {
  final String periodId;
  final String periodName;
  final String classId;
  final String className;
  final String evaluationTypeId;
  final String evaluationTypeName;
  final String? evaluationTypeCode;
  final String? startDate;
  final String? endDate;
  final List<ExamEvaluation> evaluations = <ExamEvaluation>[];
  final List<_ValSubject> subjects = <_ValSubject>[];

  _ValGroup({
    required this.periodId,
    required this.periodName,
    required this.classId,
    required this.className,
    required this.evaluationTypeId,
    required this.evaluationTypeName,
    this.evaluationTypeCode,
    this.startDate,
    this.endDate,
  });
}

// ─── Carte session (Trimestre → type groupé) ─────────────────────────────────

class _SessionCard extends StatelessWidget {
  const _SessionCard({required this.group, required this.isEN, required this.onTap});

  final _ValGroup group;
  final bool isEN;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DateTime? sd = DateTime.tryParse(group.startDate ?? group.evaluations.first.evaluationDate);
    final DateTime? ed = DateTime.tryParse(
        group.endDate ?? group.startDate ?? group.evaluations.first.evaluationDate);
    // ⭐ 2026-12-15 — examDateRange (helper localisé avec repli sûr) :
    //    DateFormat('d MMM yyyy', 'fr') direct levait LocaleDataException
    //    (intl non initialisé) → page grise sur l'onglet Validation.
    final String dateRange = examDateRange(sd, ed, isEN: isEN);
    final String className = isEN ? translateClassName(group.className) : group.className;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.10)),
              boxShadow: HelmPalette.cardShadow,
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.fact_check_outlined,
                      size: 18, color: Color(0xFF1D4ED8)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        evalTypeFullName(group.evaluationTypeCode, group.evaluationTypeName),
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite900,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$className · $dateRange · '
                        '${group.subjects.length} matière(s) · '
                        '${group.evaluations.length} évaluation(s)',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                const StatusBadge(
                  label: 'À valider',
                  bg: Color(0xFFFEF3C7),
                  fg: Color(0xFF92400E),
                ),
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right, size: 18, color: HelmPalette.graphite500),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// Fiche de détail VALIDATION — LECTURE SEULE (miroir ValidationDetailSheet web).
// Élèves en lignes × matières en colonnes ; batch « Approuver tout » /
// « Rejeter tout » + actions secondaires par matière (Valider / Renvoyer).
// ═════════════════════════════════════════════════════════════════════════════

class _ValScore {
  final num? score;
  final num? cm;
  final num? cp;
  final String? qualitativeCode;
  final bool isAbsent;
  final String? absenceType;

  const _ValScore({
    this.score,
    this.cm,
    this.cp,
    this.qualitativeCode,
    this.isAbsent = false,
    this.absenceType,
  });
}

class _ValStudentRow {
  final String studentId;
  final String studentName;
  final String? matricule;
  final String? gender;
  final Map<String, _ValScore> scores = <String, _ValScore>{};

  _ValStudentRow({
    required this.studentId,
    required this.studentName,
    this.matricule,
    this.gender,
  });
}

class _ValidationDetailSheet extends StatefulWidget {
  const _ValidationDetailSheet({
    required this.group,
    required this.isMaternelle,
    required this.isPrimaire,
    required this.isSecondaire,
    required this.isEN,
    required this.repo,
    required this.onDone,
  });

  final _ValGroup group;
  final bool isMaternelle;
  final bool isPrimaire;
  final bool isSecondaire;
  final bool isEN;
  final ExamsRepository repo;
  final VoidCallback onDone;

  @override
  State<_ValidationDetailSheet> createState() => _ValidationDetailSheetState();
}

class _ValidationDetailSheetState extends State<_ValidationDetailSheet> {
  bool _loading = true;
  String? _error;
  List<_ValStudentRow> _rows = <_ValStudentRow>[];
  bool _busyAll = false;
  final Set<String> _busyOne = <String>{};

  static const Color _kBorder = Color(0xFFCBD5E1);
  static const Color _kHeadBg = Color(0xFFF1F5F9);
  static const Color _kSlate50 = Color(0xFFF8FAFC);

  List<_ValSubject> get _subjects => widget.group.subjects;
  bool get _useCmCp => widget.isPrimaire && !widget.isEN;

  @override
  void initState() {
    super.initState();
    _loadSheet();
  }

  Future<void> _loadSheet() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final List<String> ids =
        widget.group.evaluations.map((ExamEvaluation e) => e.id).toList();
    // ⭐ UN SEUL appel batché (miroir getGradingSheetsBatch web) — lignes
    // BRUTES (cm/cp/qualitativeCode/absenceType/gender conservés).
    final Map<String, List<Map<String, dynamic>>>? sheets =
        await widget.repo.gradingSheetsRaw(ids);
    if (!mounted) return;
    if (sheets == null) {
      setState(() {
        _error = 'Impossible de charger les notes — vérifiez la connexion puis réessayez.';
        _loading = false;
      });
      return;
    }
    final Map<String, _ValStudentRow> studentMap = <String, _ValStudentRow>{};
    for (final ExamEvaluation ev in widget.group.evaluations) {
      final String? subjectId = ev.subjectId;
      if (subjectId == null) continue;
      for (final Map<String, dynamic> g in sheets[ev.id] ?? const <Map<String, dynamic>>[]) {
        final String sid = '${g['studentId'] ?? (g['student'] is Map ? (g['student'] as Map)['id'] : '') ?? ''}';
        if (sid.isEmpty) continue;
        final _ValStudentRow row = studentMap.putIfAbsent(
          sid,
          () => _ValStudentRow(
            studentId: sid,
            studentName: '${g['studentName'] ?? (g['student'] is Map ? (g['student'] as Map)['fullName'] : '') ?? 'Inconnu'}',
            matricule: g['matricule'] == null ? null : '${g['matricule']}',
            gender: g['gender'] == null ? null : '${g['gender']}',
          ),
        );
        final bool absent = g['isAbsent'] == true;
        row.scores[subjectId] = _ValScore(
          score: g['score'] is num ? g['score'] as num : null,
          cm: g['cm'] is num ? g['cm'] as num : null,
          cp: g['cp'] is num ? g['cp'] as num : null,
          qualitativeCode: g['qualitativeCode'] == null ? null : '${g['qualitativeCode']}',
          isAbsent: absent,
          absenceType: '${g['absenceType'] ?? (absent ? 'ABSENT' : '')}',
        );
      }
    }
    final List<_ValStudentRow> rows = studentMap.values.toList()
      ..sort((_ValStudentRow a, _ValStudentRow b) =>
          a.studentName.toLowerCase().compareTo(b.studentName.toLowerCase()));
    setState(() {
      _rows = rows;
      _loading = false;
    });
  }

  // ── Calculs (miroir getRang / computeAppreciationGlobale web) ──────────────

  double _subjectValue(_ValScore s) {
    if (widget.isMaternelle) {
      return s.qualitativeCode == 'TS' ? 3 : s.qualitativeCode == 'S' ? 2 : s.qualitativeCode == 'PS' ? 1 : 0;
    }
    if (_useCmCp) return (s.cm ?? 0).toDouble() + (s.cp ?? 0).toDouble();
    return (s.score ?? 0).toDouble();
  }

  double _totalOf(_ValStudentRow row) {
    double t = 0;
    for (final _ValSubject subj in _subjects) {
      final _ValScore? s = row.scores[subj.id];
      if (s == null || s.isAbsent) continue;
      t += _subjectValue(s);
    }
    return t;
  }

  String _appreciationOf(_ValStudentRow row) {
    // Moyenne des codes qualitatifs sur les matières renseignées.
    double sum = 0;
    int n = 0;
    for (final _ValSubject subj in _subjects) {
      final _ValScore? s = row.scores[subj.id];
      if (s == null || s.isAbsent) continue;
      final int v = s.qualitativeCode == 'TS' ? 3 : s.qualitativeCode == 'S' ? 2 : s.qualitativeCode == 'PS' ? 1 : 0;
      if (v > 0) {
        sum += v;
        n++;
      }
    }
    if (n == 0) return '—';
    final double avg = sum / n;
    return avg >= 2.5 ? 'Très Satisfaisant' : avg >= 1.5 ? 'Satisfaisant' : 'Peu Satisfaisant';
  }

  bool _reachedOf(_ValStudentRow row) {
    if (widget.isMaternelle) {
      final String a = _appreciationOf(row);
      return a == 'Très Satisfaisant' || a == 'Satisfaisant';
    }
    return _totalOf(row) >= (10 * _subjects.length * 0.5);
  }

  String _rangOf(_ValStudentRow row) {
    final List<_ValStudentRow> sorted = _rows.toList()
      ..sort((_ValStudentRow a, _ValStudentRow b) => _totalOf(b).compareTo(_totalOf(a)));
    final int rank = sorted.indexWhere((_ValStudentRow r) => r.studentId == row.studentId) + 1;
    if (rank <= 0) return '—';
    if (rank == 1) return row.gender == 'F' ? '1ʳᵉ' : '1ᵉʳ';
    return '$rankᵉ';
  }

  bool _composed(_ValStudentRow row) {
    for (final _ValSubject subj in _subjects) {
      final _ValScore? s = row.scores[subj.id];
      if (s == null || s.isAbsent) continue;
      if (widget.isMaternelle) {
        if (s.qualitativeCode != null && s.qualitativeCode!.isNotEmpty) return true;
      } else if (_useCmCp) {
        if (s.cm != null) return true;
      } else if (s.score != null) {
        return true;
      }
    }
    return false;
  }

  /// Présence dominante de la ligne : 'ABSENT' | 'SICK' | null.
  String? _presenceOf(_ValStudentRow row) {
    bool anyAbsent = false;
    bool anySick = false;
    bool anyPresent = false;
    for (final _ValSubject subj in _subjects) {
      final _ValScore? s = row.scores[subj.id];
      if (s == null || !s.isAbsent) {
        anyPresent = true;
      } else if (s.absenceType == 'SICK') {
        anySick = true;
      } else {
        anyAbsent = true;
      }
    }
    if (anyAbsent && !anyPresent && !anySick) return 'ABSENT';
    if (anySick && !anyPresent) return 'SICK';
    return null;
  }

  // ── Batch « Approuver tout » (miroir handleApproveAll web) ─────────────────

  Future<void> _approveAll() async {
    if (_busyAll || _loading) return;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Validation définitive',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: HelmPalette.navy900)),
        content: Text(
          'Valider définitivement les notes de ${widget.group.className} — '
          '${widget.group.evaluationTypeName} ?\n\n'
          '${_rows.length} élève(s) · ${_subjects.length} matière(s)\n\n'
          'Cette action verrouillera les notes de manière permanente. '
          'L\u2019enseignant ne pourra plus les modifier sans demande de '
          'déverrouillage. Cette action est irréversible.',
          style: const TextStyle(fontSize: 12.5, color: HelmPalette.graphite700, height: 1.45),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Retour', style: TextStyle(color: HelmPalette.graphite700)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Valider définitivement',
                style: TextStyle(color: HelmPalette.emeraldDeep, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busyAll = true);
    // ⭐ Chaque échec est collecté et son message serveur EXACT affiché
    //    (miroir handleApproveAll web — fin des faux succès).
    final List<String> failures = <String>[];
    for (final ExamEvaluation ev in widget.group.evaluations) {
      final String? error = await widget.repo.validateEvaluationDetailed(ev.id);
      if (error != null) failures.add(error);
    }
    if (!mounted) return;
    setState(() => _busyAll = false);
    final int total = widget.group.evaluations.length;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(failures.isEmpty
          ? 'Notes validées et verrouillées — ${_rows.length} élève(s) · '
              '${_subjects.length} matière(s) : elles apparaissent maintenant '
              'dans le registre des notes et les bulletins.'
          : 'Validation échouée — ${failures.length}/$total évaluation(s) NON '
              'validée(s) : ${failures.take(2).join(' … ')}'),
      backgroundColor: failures.isEmpty ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 5),
    ));
    if (failures.isEmpty && mounted) widget.onDone();
  }

  // ── Batch « Rejeter tout » (miroir handleRejectAll web — motif obligatoire) ─

  Future<void> _rejectAll() async {
    if (_busyAll || _loading) return;
    final String? reason = await _promptReason(title: 'Motif du rejet global');
    if (reason == null || !mounted) return;
    setState(() => _busyAll = true);
    final List<String> failures = <String>[];
    for (final ExamEvaluation ev in widget.group.evaluations) {
      final String? error = await widget.repo.cancelEvaluationDetailed(ev.id, reason);
      if (error != null) failures.add(error);
    }
    if (!mounted) return;
    setState(() => _busyAll = false);
    final int total = widget.group.evaluations.length;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(failures.isEmpty
          ? 'Notes rejetées — l\u2019enseignant sera notifié pour correction.'
          : 'Rejet échoué — ${failures.length}/$total évaluation(s) NON '
              'rejetée(s) : ${failures.take(2).join(' … ')}'),
      backgroundColor: failures.isEmpty ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 5),
    ));
    if (failures.isEmpty && mounted) widget.onDone();
  }

  // ── Actions secondaires PAR MATIÈRE (Valider / Renvoyer) ───────────────────

  Future<void> _actOne(ExamEvaluation ev, String action) async {
    if (_busyOne.contains(ev.id) || _busyAll) return;
    String? error;
    if (action == 'cancel') {
      final String? reason = await _promptReason(title: 'Motif du renvoi');
      if (reason == null || !mounted) return;
      setState(() => _busyOne.add(ev.id));
      error = await widget.repo.cancelEvaluationDetailed(ev.id, reason);
    } else {
      setState(() => _busyOne.add(ev.id));
      error = await widget.repo.validateEvaluationDetailed(ev.id);
    }
    if (!mounted) return;
    setState(() => _busyOne.remove(ev.id));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(error ??
          (action == 'cancel'
              ? 'Évaluation renvoyée — l\u2019enseignant pourra corriger ses notes.'
              : 'Évaluation validée — les notes sont désormais visibles au '
                  'registre des notes et aux bulletins.')),
      backgroundColor: error == null ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 4),
    ));
    if (error == null && mounted) widget.onDone();
  }

  Future<String?> _promptReason({required String title}) async {
    final TextEditingController ctrl = TextEditingController();
    final String? reason = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(title,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: HelmPalette.navy900)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 2,
          decoration: const InputDecoration(
            hintText: 'Ex : notes incomplètes, barème non conforme…',
            border: OutlineInputBorder(),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Retour', style: TextStyle(color: HelmPalette.graphite700)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Confirmer',
                style: TextStyle(fontWeight: FontWeight.w800, color: HelmPalette.navySite)),
          ),
        ],
      ),
    );
    return (reason == null || reason.isEmpty) ? null : reason;
  }

  // ── UI ──────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final double maxH = MediaQuery.of(context).size.height * 0.94;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: maxH,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // ── Titre (miroir du bandeau blanc bordé web) ──
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: HelmPalette.borderLight)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          'VALIDATION DES NOTES — ${widget.group.evaluationTypeName.toUpperCase()}',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w900, color: HelmPalette.graphite900),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Fermer',
                        icon: const Icon(Icons.close, size: 20),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  Text(
                    'Classe : '
                    '${widget.isEN ? translateClassName(widget.group.className) : widget.group.className} · '
                    '${translatePeriodName(widget.group.periodName, widget.isEN ? 'EN' : null)}',
                    style: const TextStyle(fontSize: 11, color: HelmPalette.graphite500),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: <Widget>[
                      _CountBadge(
                          icon: Icons.groups_outlined,
                          label: '${_rows.length} élèves',
                          fg: const Color(0xFFB45309)),
                      const SizedBox(width: 6),
                      _CountBadge(
                          icon: Icons.menu_book_outlined,
                          label: '${_subjects.length} matières',
                          fg: const Color(0xFF047857)),
                      const Spacer(),
                      MiniActionButton(
                        label: 'Rejeter tout',
                        icon: Icons.cancel_outlined,
                        color: HelmPalette.crimson500,
                        onPressed: _busyAll || _loading ? null : _rejectAll,
                      ),
                      const SizedBox(width: 6),
                      MiniActionButton(
                        label: _busyAll ? 'Validation…' : 'Approuver tout',
                        icon: Icons.check_circle,
                        color: HelmPalette.emeraldDeep,
                        filled: true,
                        onPressed: _busyAll || _loading ? null : _approveAll,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            // ── Bandeau lecture seule (miroir web) ──
            Container(
              width: double.infinity,
              color: const Color(0xFFEFF6FF),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.lock_outline, size: 13, color: Color(0xFF1D4ED8)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Mode lecture seule — consultez les notes puis validez ou rejetez',
                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF1D4ED8)),
                    ),
                  ),
                ],
              ),
            ),
            // ── Actions secondaires par matière ──
            if (!_loading && _error == null && _rows.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    for (final ExamEvaluation ev in widget.group.evaluations)
                      _SubjectActions(
                        label: ev.subjectName ?? ev.displayTitle,
                        busy: _busyOne.contains(ev.id) || _busyAll,
                        onValidate: () => _actOne(ev, 'validate'),
                        onCancel: () => _actOne(ev, 'cancel'),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            Expanded(child: _buildBody()),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 6; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 42, radius: 10),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    if (_error != null) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[ErrorPanel(message: _error!, onRetry: _loadSheet)],
      );
    }
    if (_rows.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: const <Widget>[
          EmptyState(
            message: 'Aucun élève dans cette classe.',
            icon: Icons.groups_outlined,
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        ZoomableTable(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: _buildTable(),
          ),
        ),
        const SizedBox(height: 14),
        _buildStats(),
      ],
    );
  }

  Widget _head(String label, double w, {Color bg = _kHeadBg, Color fg = HelmPalette.graphite700}) {
    return Container(
      width: w,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
      color: bg,
      alignment: Alignment.center,
      child: Text(
        label.toUpperCase(),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 7.5,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.5,
          color: fg,
        ),
      ),
    );
  }

  Widget _cell(Widget child, double w, {Color? bg}) {
    return Container(
      width: w,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
      color: bg,
      alignment: Alignment.center,
      child: child,
    );
  }

  static String _fmtNum(num? v) {
    if (v == null) return '—';
    return v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(2);
  }

  /// Cellule note d'une matière — adaptée au niveau (miroir web) :
  /// maternelle TS/S/PS · primaire CM + CP + Total empilés · secondaire /20.
  Widget _scoreCell(_ValStudentRow row, _ValSubject subj) {
    final _ValScore? s = row.scores[subj.id];
    final Widget content;
    if (s == null) {
      content = const Text('—', style: TextStyle(fontSize: 10, color: Color(0xFF94A3B8)));
    } else if (s.isAbsent) {
      final bool sick = s.absenceType == 'SICK';
      content = Text(
        widget.isEN ? (sick ? 'SICK' : 'ABSENT') : (sick ? 'MALADE' : 'ABSENT'),
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 8,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.6,
          color: sick ? const Color(0xFF7C3AED) : HelmPalette.crimson500,
        ),
      );
    } else if (widget.isMaternelle) {
      final String code = s.qualitativeCode ?? '—';
      final Color c = code == 'TS'
          ? const Color(0xFF047857)
          : code == 'S'
              ? const Color(0xFF1D4ED8)
              : code == 'PS'
                  ? const Color(0xFFB45309)
                  : const Color(0xFF94A3B8);
      content = Text(code, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: c));
    } else if (_useCmCp) {
      final num? cm = s.cm;
      final num? cp = s.cp;
      if (cm == null && cp == null) {
        content = const Text('—', style: TextStyle(fontSize: 10, color: Color(0xFF94A3B8)));
      } else {
        content = Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              'CM ${_fmtNum(cm)} · CP ${_fmtNum(cp)}',
              style: const TextStyle(fontSize: 8.5, color: HelmPalette.graphite500),
            ),
            Text(
              _fmtNum((cm ?? 0) + (cp ?? 0)),
              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: HelmPalette.graphite900),
            ),
          ],
        );
      }
    } else {
      content = Text(
        _fmtNum(s.score),
        style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: HelmPalette.graphite900),
      );
    }
    return _cell(content, _subjectColW);
  }

  double get _subjectColW => widget.isMaternelle ? 74 : (_useCmCp ? 96 : 72);

  Widget _buildTable() {
    final bool showTotal = _useCmCp; // Total gén. — primaire uniquement (miroir web)
    final double width = 26 + 150 + 34 + _subjects.length * _subjectColW +
        (showTotal ? 58 : 0) + 46 + 42 + (widget.isMaternelle ? 104 : 0);
    return SizedBox(
      width: width,
      child: Table(
        border: TableBorder.all(color: _kBorder, width: 0.7),
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        columnWidths: <int, TableColumnWidth>{
          0: const FixedColumnWidth(26),
          1: const FixedColumnWidth(150),
          2: const FixedColumnWidth(34),
          for (int i = 0; i < _subjects.length; i++) 3 + i: FixedColumnWidth(_subjectColW),
          if (showTotal) 3 + _subjects.length: const FixedColumnWidth(58),
          if (showTotal) 4 + _subjects.length: const FixedColumnWidth(46),
          if (showTotal) 5 + _subjects.length: const FixedColumnWidth(42),
          if (showTotal && widget.isMaternelle) 6 + _subjects.length: const FixedColumnWidth(104),
          if (!showTotal) 3 + _subjects.length: const FixedColumnWidth(46),
          if (!showTotal) 4 + _subjects.length: const FixedColumnWidth(42),
          if (!showTotal && widget.isMaternelle) 5 + _subjects.length: const FixedColumnWidth(104),
        },
        children: <TableRow>[
          // ── En-têtes (miroir web : fond slate-100, uppercase) ──
          TableRow(
            decoration: const BoxDecoration(color: _kHeadBg),
            children: <Widget>[
              _head('N°', 26),
              _head('Nom et prénom', 150),
              _head('Sexe', 34),
              for (final _ValSubject s in _subjects)
                _head(
                  widget.isMaternelle ? '${s.name} · TS/S/PS' : s.name,
                  _subjectColW,
                ),
              if (showTotal) _head('Total gén.', 58),
              _head('Rang', 46),
              _head('Seuil', 42),
              if (widget.isMaternelle) _head('Appréciation', 104),
            ],
          ),
          // ── Corps (zebra + teintes présence, miroir web) ──
          for (int i = 0; i < _rows.length; i++)
            _dataRow(_rows[i], i),
        ],
      ),
    );
  }

  TableRow _dataRow(_ValStudentRow row, int idx) {
    final String? presence = _presenceOf(row);
    final Color zebraBg = idx % 2 == 1 ? _kSlate50 : Colors.white;
    final Color rowBg = presence == 'SICK'
        ? const Color(0xFFF5F3FF)
        : presence == 'ABSENT'
            ? const Color(0xFFFFF1F2)
            : zebraBg;
    final bool reached = _reachedOf(row);
    final String sexe = row.gender == 'M' ? 'M' : row.gender == 'F' ? 'F' : '—';
    return TableRow(
      decoration: BoxDecoration(color: rowBg),
      children: <Widget>[
        _cell(
          Text('${idx + 1}',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: HelmPalette.graphite500)),
          26,
        ),
        Container(
          width: 150,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
          alignment: Alignment.centerLeft,
          child: Text(
            row.studentName,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: HelmPalette.graphite900),
          ),
        ),
        _cell(
          Text(sexe,
              style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  color: sexe == 'M'
                      ? const Color(0xFF0E7490)
                      : sexe == 'F'
                          ? const Color(0xFFBE185D)
                          : HelmPalette.graphite500)),
          34,
        ),
        for (final _ValSubject s in _subjects) _scoreCell(row, s),
        if (_useCmCp)
          _cell(
            Text(_fmtNum(_totalOf(row)),
                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, color: Color(0xFF1D4ED8))),
            58,
            bg: idx % 2 == 1 ? const Color(0xFFEFF6FF) : const Color(0xFFDBEAFE),
          ),
        _cell(
          Text(_rangOf(row),
              style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: HelmPalette.graphite700)),
          46,
        ),
        _cell(
          Icon(
            reached ? Icons.check_circle : Icons.cancel,
            size: 14,
            color: reached ? const Color(0xFF059669) : HelmPalette.crimson500,
          ),
          42,
        ),
        if (widget.isMaternelle)
          _cell(
            Text(_appreciationOf(row),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: HelmPalette.graphite700)),
            104,
          ),
      ],
    );
  }

  // ── Récapitulatif (miroir « Récapitulatif de l'évaluation » web) ────────────

  Widget _buildStats() {
    int boys = 0, girls = 0;
    int composedB = 0, composedG = 0;
    int reachedB = 0, reachedG = 0;
    int absentB = 0, absentG = 0;
    int sickB = 0, sickG = 0;
    for (final _ValStudentRow row in _rows) {
      final bool isBoy = row.gender == 'M';
      final bool isGirl = row.gender == 'F';
      if (isBoy) boys++;
      if (isGirl) girls++;
      final String? presence = _presenceOf(row);
      if (presence == 'ABSENT') {
        if (isBoy) absentB++;
        if (isGirl) absentG++;
      } else if (presence == 'SICK') {
        if (isBoy) sickB++;
        if (isGirl) sickG++;
      }
      if (_composed(row)) {
        if (isBoy) composedB++;
        if (isGirl) composedG++;
        if (_reachedOf(row)) {
          if (isBoy) reachedB++;
          if (isGirl) reachedG++;
        }
      }
    }
    final int composed = composedB + composedG;
    final int reached = reachedB + reachedG;
    final double pct = composed > 0 ? (reached / composed) * 100 : 0;
    const double w = 190, c = 52;
    TableRow row(String label, String b, String g, String t, {Color? bg, Color? fg}) {
      return TableRow(
        decoration: BoxDecoration(color: bg ?? Colors.white),
        children: <Widget>[
          Container(
            width: w,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Text(label,
                style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: fg ?? HelmPalette.graphite900)),
          ),
          _cell(Text(b, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: fg ?? HelmPalette.graphite700)), c),
          _cell(Text(g, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: fg ?? HelmPalette.graphite700)), c),
          _cell(Text(t, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: fg ?? HelmPalette.graphite900)), c),
        ],
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.all(10),
            child: Text(
              'RÉCAPITULATIF DE L\u2019ÉVALUATION',
              style: const TextStyle(
                  fontSize: 9.5, fontWeight: FontWeight.w900, letterSpacing: 1.2, color: HelmPalette.graphite500),
            ),
          ),
          ZoomableTable(
            child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Table(
              border: TableBorder.all(color: _kBorder, width: 0.7),
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              columnWidths: const <int, TableColumnWidth>{
                0: FixedColumnWidth(w),
                1: FixedColumnWidth(c),
                2: FixedColumnWidth(c),
                3: FixedColumnWidth(c),
              },
              children: <TableRow>[
                TableRow(
                  decoration: const BoxDecoration(color: _kHeadBg),
                  children: <Widget>[
                    _head('Indicateur', w, bg: _kHeadBg),
                    _head('Garçons', c, bg: _kHeadBg),
                    _head('Filles', c, bg: _kHeadBg),
                    _head('Total', c, bg: _kHeadBg),
                  ],
                ),
                row('Effectif total de la classe', '$boys', '$girls', '${boys + girls}'),
                row('Ont composé', '$composedB', '$composedG', '$composed'),
                row('Ont atteint le seuil de réussite', '$reachedB', '$reachedG', '$reached',
                    bg: const Color(0xFFF0FDF4), fg: const Color(0xFF166534)),
                row('% de réussite',
                    composedB > 0 ? '${((reachedB / composedB) * 100).toStringAsFixed(2)}%' : '—',
                    composedG > 0 ? '${((reachedG / composedG) * 100).toStringAsFixed(2)}%' : '—',
                    '${pct.toStringAsFixed(2)}%',
                    bg: const Color(0xFFEFF6FF), fg: const Color(0xFF1D4ED8)),
                row('Élèves absents (toutes matières)', '$absentB', '$absentG', '${absentB + absentG}',
                    bg: const Color(0xFFFFF1F2), fg: HelmPalette.crimson500),
                row('Élèves malades (toutes matières)', '$sickB', '$sickG', '${sickB + sickG}',
                    bg: const Color(0xFFF5F3FF), fg: const Color(0xFF6D28D9)),
              ],
            ),
          ),
          ),
          const SizedBox(height: 10),
        ],
      ),
    );
  }
}

// ─── Petits widgets locaux ───────────────────────────────────────────────────

class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.icon, required this.label, required this.fg});

  final IconData icon;
  final String label;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: fg.withValues(alpha: 0.35)),
        color: fg.withValues(alpha: 0.06),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 11, color: fg),
          const SizedBox(width: 4),
          Text(label,
              style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: fg)),
        ],
      ),
    );
  }
}

/// Action secondaire PAR MATIÈRE : nom + Valider / Renvoyer (lecture seule
/// conservée — mêmes endpoints que le web, messages d'erreur exacts).
class _SubjectActions extends StatelessWidget {
  const _SubjectActions({
    required this.label,
    required this.busy,
    required this.onValidate,
    required this.onCancel,
  });

  final String label;
  final bool busy;
  final VoidCallback onValidate;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 130),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: HelmPalette.graphite700),
            ),
          ),
          const SizedBox(width: 4),
          Tooltip(
            message: 'Valider les notes de cette matière',
            child: InkWell(
              onTap: busy ? null : onValidate,
              borderRadius: BorderRadius.circular(7),
              child: Container(
                width: 26,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: busy ? HelmPalette.mist : HelmPalette.emeraldDeep,
                  borderRadius: BorderRadius.circular(7),
                ),
                child: const Icon(Icons.check, size: 13, color: Colors.white),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Tooltip(
            message: 'Renvoyer (annuler) — motif obligatoire',
            child: InkWell(
              onTap: busy ? null : onCancel,
              borderRadius: BorderRadius.circular(7),
              child: Container(
                width: 26,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: busy ? HelmPalette.mist : HelmPalette.crimson500,
                  borderRadius: BorderRadius.circular(7),
                ),
                child: const Icon(Icons.close, size: 13, color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
