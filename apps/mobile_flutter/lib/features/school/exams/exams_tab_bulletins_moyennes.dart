import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/auth/academic_year_controller.dart';
import '../../../core/auth/user_scope.dart';
import '../../../core/export/export_service.dart';
import '../../../core/notifications/whatsapp_link.dart';
import 'exams_whatsapp_group_send.dart'; // ⭐ LOT 226 — dialog progression envoi groupé
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../../../shared/widgets/zoomable_table.dart';
import '../../../shared/widgets/official_icons.dart'; // ⭐ icônes officielles WhatsApp/Gmail/SMS/HelmConnect (miroir web)
import 'exams_repository.dart';
import 'exams_shared.dart';
import 'eps_subject.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglet Bulletins — sous-onglet « Bulletin trimestriel et annuel »
// (réplique EXACTE du MoyennesTab web — bulletins/page.tsx) :
//   • Tab « Trimestriel » : moyennes détaillées par trimestre (EM1 / EM2 /
//     Moy. EM / EC / Moyenne gén. PAR TRIMESTRE) + appréciation maternelle.
//   • Tab « Annuel » : agrégation sur l'année (EM annuel = moyenne des
//     Moy. EM des 3 trimestres, EC annuel, EP, Moyenne annuelle =
//     ((EM + EC) / 2 + EP) / 2) + rang.
//   • Vue globale / Vue par matière (maternelle + primaire) : la vue par
//     matière donne, par élève × matière : EM1 / EM2 / Moy.EM / EC /
//     Moyenne + moyenne générale + rang dense (ex æquo gérés).
//   • Actions réelles par élève : APERÇU (visualiseur PDF central — on voit
//     le bulletin AVANT d'envoyer), « Générer PDF » (POST generate-pdf,
//     payload complet isVueParMatiere — gabarit Puppeteer identique au web —
//     ENREGISTRÉ dans Téléchargements, plus aucune feuille de partage),
//     WhatsApp lien wa.me (logo WhatsApp OFFICIEL), WhatsApp Cloud (API Meta
//     directe) ; « Toute la classe » (vue annuelle, boucle PDF puis
//     ExportService.saveGeneratedFiles → Téléchargements).
//   • ⭐ 2026-12-13 (EXAMS-C) — tables « professionnelles » : vraie Flutter
//     Table, TableBorder.all fin, bandeau d'en-tête navy EN DÉGRADÉ uppercase,
//     lignes zébrées Color(0xFFF8FAFC), ligne de TOTAUX « Moyenne de la
//     classe » (retour promoteur : « pas un tableau professionnel comme le
//     module finance »).
//   • Envoi WhatsApp depuis la vue globale : un clic bascule en vue par
//     matière et déclenche l'envoi du bulletin de CET élève (miroir web
//     handleRowSendWhatsApp + autoSend).
// ═══════════════════════════════════════════════════════════════════════════

/// Ligne du tableau trimestriel (moyennes par trimestre) — miroir web.
class _MoyPeriodRow {
  final String studentId;
  final String studentName;
  final String periodId;
  final String periodName;
  final double? em1;
  final double? em2;
  final double? ec;
  final double? ep;
  final double? moyEm;
  final double? trimesterAvg;
  final String appreciation;

  const _MoyPeriodRow({
    required this.studentId,
    required this.studentName,
    required this.periodId,
    required this.periodName,
    this.em1,
    this.em2,
    this.ec,
    this.ep,
    this.moyEm,
    this.trimesterAvg,
    required this.appreciation,
  });
}

/// Ligne du tableau annuel — miroir web.
class _AnnualRow {
  final String studentId;
  final String studentName;
  final double? emAnnuel;
  final double? ecAnnuel;
  final double? epAnnuel;
  final double? moyenneAnnuelle;
  final String appreciation;
  final int trimesterCount;

  const _AnnualRow({
    required this.studentId,
    required this.studentName,
    this.emAnnuel,
    this.ecAnnuel,
    this.epAnnuel,
    this.moyenneAnnuelle,
    required this.appreciation,
    required this.trimesterCount,
  });
}

/// Moyennes d'une matière d'un élève (vue par matière) — miroir web.
class _VmSubject {
  final String id;
  final String name;
  double? em1;
  double? em2;
  double? ec;
  double? moyenne;
  String appreciation = '—';
  String? moyenneCode;
  // Agrégats annuels
  double? emAnnuel;
  double? ecAnnuel;
  double? ep;

  _VmSubject(this.id, this.name);
}

/// Élève de la vue par matière — miroir web.
class _VmStudent {
  final String id;
  final String studentName;
  final String? matricule;
  final String? gender;
  /// ⭐ 2026-12-29 — Santé & Sport : aptitude sportive ('APTE'|'INAPTE'|null)
  /// — EPS d'un élève INAPTE affichée « INAPTE » et exclue des moyennes.
  String? sportAptitude;
  final Map<String, _VmSubject> subjectScores = <String, _VmSubject>{};
  double? generalAverage;
  String? appreciationGlobale;
  int classRank = 0;

  _VmStudent(this.id, this.studentName, this.matricule, this.gender);
}

class ExamsMoyennesView extends ConsumerStatefulWidget {
  const ExamsMoyennesView({
    super.key,
    required this.year,
    required this.classes,
    required this.periods,
  });

  final String year;
  final List<Map<String, dynamic>> classes;
  final List<ExamPeriod> periods;

  @override
  ConsumerState<ExamsMoyennesView> createState() => _ExamsMoyennesViewState();
}

class _ExamsMoyennesViewState extends ConsumerState<ExamsMoyennesView> {
  late String _classId =
      widget.classes.isNotEmpty ? '${widget.classes.first['id']}' : '';
  int _moyenneTab = 0; // 0 = trimestriel, 1 = annuel
  int _vue = 0; // 0 = globale, 1 = par-matiere
  bool _loading = false;
  String? _error;

  // Données des tables globales
  List<_MoyPeriodRow> _trimesterRows = <_MoyPeriodRow>[];
  List<_AnnualRow> _annualRows = <_AnnualRow>[];

  // Vue par matière
  String? _vmPeriodId;
  List<_VmStudent> _vmStudents = <_VmStudent>[];
  List<_VmStudent> _vmAnnualStudents = <_VmStudent>[];
  List<Map<String, dynamic>> _vmSubjects = <Map<String, dynamic>>[];

  // Auto-envoi depuis la vue globale (miroir handleRowSendWhatsApp)
  ({int tab, String studentId})? _autoSend;

  // Busy states
  String? _generatingPdf; // studentId | 'all'
  String? _waBusy; // studentId

  // ── Résolution du niveau (miroir useExamScope / _resolveLevel) ──
  String _level = '';
  bool _isMat = false;
  bool _levelIsEn = false;

  // ⭐ Vue par matière : maternelle + primaire, TOUTES pistes (le niveau
  //    MATERNELLE couvre aussi Nursery EN — _isMat ne vaut que pour la
  //    maternelle FR qualitative depuis le fix piste anglophone).
  bool get _canVueParMatiere =>
      _level == 'MATERNELLE' || _level == 'PRIMAIRE' || _isMat;
  bool get _isTeacher => ref.read(userScopeProvider)?.isTeacher ?? false;

  @override
  void initState() {
    super.initState();
    _vmPeriodId = widget.periods.isNotEmpty ? widget.periods.first.id : null;
    _resolveLevel();
    _load();
  }

  void _resolveLevel() {
    _level = '';
    _isMat = false;
    _levelIsEn = false;
    final Map<String, dynamic>? cls = widget.classes
        .cast<Map<String, dynamic>?>()
        .firstWhere((Map<String, dynamic>? c) =>
            c != null && '${c['id']}' == _classId, orElse: () => null);
    String code = '';
    if (cls != null) {
      final dynamic lvl = cls['schoolLevel'];
      if (lvl is Map<String, dynamic>) code = '${lvl['code'] ?? ''}'.toUpperCase();
      if (code.isEmpty && cls['schoolLevelCode'] != null) {
        code = '${cls['schoolLevelCode']}'.toUpperCase();
      }
    }
    if (code.isNotEmpty) {
      if (code.contains('MATERN') || code == 'NURSERY') {
        _level = 'MATERNELLE';
        // ⭐ Piste anglophone (miroir web) : la maternelle EN (Nursery) est
        //    QUANTITATIVE — pas de TS/S/PS. Le qualitatif ne vaut que pour la
        //    maternelle FR.
        _isMat = code != 'NURSERY';
        _levelIsEn = code == 'NURSERY';
      } else if (code.contains('PRIMAIRE') || code == 'PRIMARY') {
        _level = 'PRIMAIRE';
        _levelIsEn = code == 'PRIMARY';
      } else if (code.contains('SECONDAIRE') || code == 'SECONDARY') {
        _level = 'SECONDAIRE';
      } else {
        _level = code;
      }
    }
    if (_level.isEmpty) {
      // Repli : heuristique nom de classe (miroir web).
      final String n = widget.classes
          .where((Map<String, dynamic> c) => '${c['id']}' == _classId)
          .map((Map<String, dynamic> c) => '${c['name'] ?? ''}')
          .join(' ')
          .toUpperCase();
      if (n.contains('MATERN') || n.contains('NURSERY') || n.contains('PS ') || n.contains('MS ') || n.contains('GS ')) {
        _level = 'MATERNELLE';
        _isMat = !n.contains('NURSERY');
        _levelIsEn = n.contains('NURSERY');
      } else if (n.contains('PRIMAIRE') || n.contains('PRIMARY') || n.contains('CP ') || n.contains('CE ') || n.contains('CM')) {
        _level = 'PRIMAIRE';
        _levelIsEn = n.contains('PRIMARY');
      } else if (n.contains('6') || n.contains('5') || n.contains('4') || n.contains('3') || n.contains('2') || n.contains('1') || n.contains('TERM') || n.contains('SECONDA')) {
        _level = 'SECONDAIRE';
      }
    }
  }

  ExamsRepository _repo() =>
      _repoCached ??= ExamsRepository(ref.read(apiClientProvider).dio);
  ExamsRepository? _repoCached;

  /// Filtre linguistique des évaluations — miroir matchesLevelLanguage web :
  /// langue nulle ou « FR » toujours incluses côté piste FR ; côté EN,
  /// uniquement les matières EN.
  bool _langOk(ExamEvaluation ev) {
    final String? lang = ev.subjectLanguage;
    // ⭐ FIX 2026-12-12 — la piste suit la CLASSE sélectionnée (miroir web :
    //    language déduit du niveau via useExamScope), pas seulement le profil
    //    — un compte bilingue (allTracks) doit voir la piste de sa classe.
    final bool en = _level.isNotEmpty
        ? _levelIsEn
        : (ref.read(userScopeProvider)?.locale ?? 'fr').toUpperCase() == 'EN';
    if (!en) {
      return lang == null || lang == 'FR' || lang.toUpperCase() == 'FR';
    }
    return lang != null && lang.toUpperCase() == 'EN';
  }

  // ⭐ 2026-12-12 — PARITÉ PISTE ANGLOPHONE (miroir web bulletins/page.tsx
  //    Report Book + exam-anglophone-config) :
  bool get _isEn => _levelIsEn;

  /// Normalisation du code de type d'évaluation — miroir web
  /// `enComponentForCode` : FCA/FIRST_CA → EM1, SCA/SECOND_CA → EM2,
  /// EXAM/EXAMINATION → EC ; codes FR (EM1/EM2/EC/EP) inchangés, null sinon.
  String? _normTypeCode(String? code) {
    switch (code?.toUpperCase()) {
      case 'EM1':
        return 'EM1';
      case 'EM2':
        return 'EM2';
      case 'EC':
        return 'EC';
      case 'EP':
        return 'EP';
      case 'FCA':
      case 'FIRST_CA':
        return 'EM1';
      case 'SCA':
      case 'SECOND_CA':
        return 'EM2';
      case 'EXAM':
      case 'EXAMINATION':
        return 'EC';
      default:
        return null;
    }
  }

  /// Appréciation EN /100 — miroir EXACT de EN_APPRECIATION_TIERS web
  /// (bulletins/page.tsx) : label de la colonne « Remark ».
  String _enTierLabel(double? score) {
    if (score == null) return '—';
    if (score >= 90) return 'Outstanding';
    if (score >= 80) return 'Very Good';
    if (score >= 70) return 'Good';
    if (score >= 60) return 'Fair';
    if (score >= 50) return 'Pass';
    if (score >= 40) return 'Weak';
    return 'Very Weak';
  }

  /// Grade EN (A+ → F) — colonne « Grade » du Report Book web.
  String _enGrade(double? score) {
    if (score == null) return '—';
    if (score >= 90) return 'A+';
    if (score >= 80) return 'A';
    if (score >= 70) return 'B';
    if (score >= 60) return 'C';
    if (score >= 50) return 'D';
    return 'F';
  }

  /// Somme tolérante (piste EN : Total /100 = First CA + Second CA + Exam).
  double? _sum3(double? a, double? b, double? c) {
    if (a == null && b == null && c == null) return null;
    return (a ?? 0) + (b ?? 0) + (c ?? 0);
  }

  void _setVueSafe(int v) {
    // La vue par matière n'existe que maternelle/primaire (miroir web).
    if (v == 1 && !_canVueParMatiere) return;
    setState(() => _vue = v);
    _load();
  }

  Future<void> _load() async {
    if (_classId.isEmpty || widget.year.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (_moyenneTab == 0 && _vue == 0) {
        await _loadTrimesterAverages();
      } else if (_moyenneTab == 1 && _vue == 0) {
        await _loadAnnualAverages();
      } else if (_moyenneTab == 0 && _vue == 1) {
        await _loadVmTrimestriel();
      } else {
        await _loadVmAnnuel();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Erreur de chargement : $e';
        _loading = false;
      });
    }
    // Auto-envoi depuis la vue globale (miroir web autoSend)
    if (!mounted) return;
    final ({int tab, String studentId})? auto = _autoSend;
    if (auto != null) {
      _autoSend = null;
      if (auto.tab == _moyenneTab && _vue == 1) {
        final List<_VmStudent> pool =
            _moyenneTab == 0 ? _vmStudents : _vmAnnualStudents;
        final _VmStudent? target = pool
            .cast<_VmStudent?>()
            .firstWhere((_VmStudent? s) => s != null && s.id == auto.studentId,
                orElse: () => null);
        if (target != null) {
          await _sendWhatsApp(target, cloud: false);
        }
      }
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  // Chargement — moyennes trimestrielles (miroir loadTrimesterAverages)
  // ═══════════════════════════════════════════════════════════════════════

  /// Agrégat par élève pour un ensemble d'évaluations d'une période —
  /// miroir computeAveragesForEvals : moyennes PAR TYPE (EM1/EM2/EC/EP)
  /// toutes matières confondues (maternelle : TS=3, S=2, PS=1).
  Future<Map<String, List<double?>>> _computeAveragesForEvals(
    List<ExamEvaluation> periodEvals,
    Map<String, List<GradeRow>> gradesMap,
  ) async {
    // typeId → code + evals
    final Map<String, List<ExamEvaluation>> byType = <String, List<ExamEvaluation>>{};
    for (final ExamEvaluation ev in periodEvals) {
      final String typeId = ev.evaluationTypeId ?? '_no_type';
      byType.putIfAbsent(typeId, () => <ExamEvaluation>[]).add(ev);
    }
    String? em1Type;
    String? em2Type;
    String? ecType;
    String? epType;
    byType.forEach((String typeId, List<ExamEvaluation> evals) {
      final String? code = _normTypeCode(evals.first.evaluationTypeCode);
      if (code == 'EM1') em1Type = typeId;
      if (code == 'EM2') em2Type = typeId;
      if (code == 'EC') ecType = typeId;
      if (code == 'EP') epType = typeId;
    });

    final Map<String, Map<String, double?>> averages = <String, Map<String, double?>>{};
    final Map<String, String> names = <String, String>{};

    byType.forEach((String typeId, List<ExamEvaluation> evals) {
      // totaux par élève sur toutes les évaluations de ce type
      final Map<String, (double, int, int, int, int)> scores =
          <String, (double, int, int, int, int)>{}; // total,count,ts,s,ps
      for (final ExamEvaluation ev in evals) {
        for (final GradeRow g in gradesMap[ev.id] ?? const <GradeRow>[]) {
          final (double, int, int, int, int) prev = scores[g.studentId] ?? (0, 0, 0, 0, 0);
          names.putIfAbsent(g.studentId, () => g.studentName);
          if (g.isAbsent) continue;
          // ⭐ Santé & Sport : EPS d'un élève INAPTE exclue des moyennes
          //    (pattern isAbsent — isEpsSubject + isSportInapte).
          if (isEpsSubject(
                  code: ev.subjectCode,
                  name: ev.subjectName,
                  abbreviation: ev.subjectAbbreviation) &&
              isSportInapte(g.sportAptitude)) {
            continue;
          }
          if (_isMat) {
            final int v = g.qualitativeCode == 'TS'
                ? 3
                : g.qualitativeCode == 'S'
                    ? 2
                    : g.qualitativeCode == 'PS'
                        ? 1
                        : 0;
            if (v == 0) continue;
            scores[g.studentId] = (prev.$1, prev.$2 + 1, prev.$3 + (v == 3 ? 1 : 0),
                prev.$4 + (v == 2 ? 1 : 0), prev.$5 + (v == 1 ? 1 : 0));
          } else {
            if (g.score == null) continue;
            scores[g.studentId] =
                (prev.$1 + g.score!.toDouble(), prev.$2 + 1, prev.$3, prev.$4, prev.$5);
          }
        }
      }
      scores.forEach((String studentId, (double, int, int, int, int) s) {
        averages.putIfAbsent(studentId, () => <String, double?>{});
        if (_isMat && s.$2 > 0) {
          averages[studentId]![typeId] =
              (s.$3 * 3 + s.$4 * 2 + s.$5 * 1) / s.$2;
        } else if (!_isMat && s.$2 > 0) {
          averages[studentId]![typeId] = s.$1 / s.$2;
        } else {
          averages[studentId]![typeId] = null;
        }
      });
    });

    final Map<String, List<double?>> out = <String, List<double?>>{};
    names.forEach((String studentId, String name) {
      final Map<String, double?> avgs = averages[studentId] ?? <String, double?>{};
      out[studentId] = <double?>[
        em1Type != null ? avgs[em1Type] : null, // 0 em1
        em2Type != null ? avgs[em2Type] : null, // 1 em2
        ecType != null ? avgs[ecType] : null,   // 2 ec
        epType != null ? avgs[epType] : null,   // 3 ep
      ];
    });
    return out;
  }

  Future<void> _loadTrimesterAverages() async {
    final ExamsRepository repo = _repo();
    final List<ExamEvaluation> evals =
        await repo.evaluations(widget.year,
            classId: _classId,
            status: 'VALIDATED',
            // ⭐ Parité web : le paramètre language est envoyé dès que la
            //    piste est déduite (NURSERY/PRIMARY → EN, sinon FR).
            language: _level.isEmpty ? null : (_isEn ? 'EN' : 'FR'));
    final List<ExamEvaluation> langEvals =
        evals.where(_langOk).toList();
    final List<String> evalIds = langEvals.map((ExamEvaluation e) => e.id).toList();
    final Map<String, List<GradeRow>> gradesMap = await repo.gradesBatch(evalIds);
    final List<_MoyPeriodRow> rows = <_MoyPeriodRow>[];
    for (final ExamPeriod period in widget.periods) {
      final List<ExamEvaluation> periodEvals = langEvals
          .where((ExamEvaluation ev) => ev.periodId == period.id)
          .toList();
      if (periodEvals.isEmpty) continue;
      final Map<String, List<double?>> studentAverages =
          await _computeAveragesForEvals(periodEvals, gradesMap);
      studentAverages.forEach((String studentId, List<double?> avgs) {
        final double? em1 = avgs[0];
        final double? em2 = avgs[1];
        final double? ec = avgs[2];
        final double? ep = avgs[3];
        double? moyEm;
        if (em1 != null && em2 != null) {
          moyEm = (em1 + em2) / 2;
        } else if (em1 != null) {
          moyEm = em1;
        } else if (em2 != null) {
          moyEm = em2;
        }
        // ⭐ Piste EN : Total /100 = First CA + Second CA + Exam (SOMME —
        //    miroir web Report Book) ; pas de Moy. EM ni de moyenne pondérée.
        double? trimesterAvg;
        if (_isEn) {
          trimesterAvg = _sum3(em1, em2, ec);
        } else if (moyEm != null && ec != null) {
          trimesterAvg = (moyEm + ec) / 2;
        } else if (moyEm != null) {
          trimesterAvg = moyEm;
        } else if (ec != null) {
          trimesterAvg = ec;
        }
        String appreciation = '—';
        if (_isEn && trimesterAvg != null) {
          appreciation = _enTierLabel(trimesterAvg);
        } else if (_isMat && trimesterAvg != null) {
          appreciation = trimesterAvg >= 2.5
              ? 'Très Satisfaisant'
              : trimesterAvg >= 1.5
                  ? 'Satisfaisant'
                  : 'Peu Satisfaisant';
        }
        rows.add(_MoyPeriodRow(
          studentId: studentId,
          studentName: _studentName(studentId, gradesMap),
          periodId: period.id,
          periodName: period.name,
          em1: em1,
          em2: em2,
          ec: ec,
          ep: ep,
          moyEm: moyEm,
          trimesterAvg: trimesterAvg,
          appreciation: appreciation,
        ));
      });
    }
    rows.sort(((_MoyPeriodRow a, _MoyPeriodRow b) =>
        a.studentName.toLowerCase().compareTo(b.studentName.toLowerCase())));
    if (!mounted) return;
    setState(() {
      _trimesterRows = rows;
      _loading = false;
    });
  }

  String _studentName(String studentId, Map<String, List<GradeRow>> gradesMap) {
    for (final List<GradeRow> rows in gradesMap.values) {
      for (final GradeRow r in rows) {
        if (r.studentId == studentId) return r.studentName;
      }
    }
    return 'Inconnu';
  }

  // ═══════════════════════════════════════════════════════════════════════
  // Chargement — moyennes annuelles (miroir loadAnnualAverages)
  // ═══════════════════════════════════════════════════════════════════════

  Future<void> _loadAnnualAverages() async {
    final ExamsRepository repo = _repo();
    final List<ExamEvaluation> evals =
        await repo.evaluations(widget.year,
            classId: _classId,
            status: 'VALIDATED',
            // ⭐ Parité web : le paramètre language est envoyé dès que la
            //    piste est déduite (NURSERY/PRIMARY → EN, sinon FR).
            language: _level.isEmpty ? null : (_isEn ? 'EN' : 'FR'));
    final List<ExamEvaluation> langEvals = evals.where(_langOk).toList();
    final Map<String, List<GradeRow>> gradesMap =
        await repo.gradesBatch(langEvals.map((ExamEvaluation e) => e.id).toList());
    // studentId → { name, trimesters: [(moyEm, ec, ep)] }
    final Map<String, (String, List<(double?, double?, double?)>)> annual =
        <String, (String, List<(double?, double?, double?)>)>{};
    for (final ExamPeriod period in widget.periods) {
      final List<ExamEvaluation> periodEvals = langEvals
          .where((ExamEvaluation ev) => ev.periodId == period.id)
          .toList();
      if (periodEvals.isEmpty) continue;
      final Map<String, List<double?>> studentAverages =
          await _computeAveragesForEvals(periodEvals, gradesMap);
      studentAverages.forEach((String studentId, List<double?> avgs) {
        final double? em1 = avgs[0];
        final double? em2 = avgs[1];
        double? moyEm;
        if (_isEn) {
          // ⭐ Piste EN : slot « moyEm » = First CA + Second CA (somme /40).
          moyEm = _sum3(em1, em2, null);
        } else if (em1 != null && em2 != null) {
          moyEm = (em1 + em2) / 2;
        } else if (em1 != null) {
          moyEm = em1;
        } else if (em2 != null) {
          moyEm = em2;
        }
        annual.putIfAbsent(studentId,
            () => (_studentName(studentId, gradesMap), <(double?, double?, double?)>[]));
        annual[studentId]!.$2.add((moyEm, avgs[2], avgs[3]));
      });
    }
    final List<_AnnualRow> rows = <_AnnualRow>[];
    annual.forEach((String studentId, (String, List<(double?, double?, double?)>) info) {
      final List<(double?, double?, double?)> trimesters = info.$2;
      final List<double?> validMoyEms = trimesters.map((e) => e.$1).toList();
      final List<double?> validEcs = trimesters.map((e) => e.$2).toList();
      final List<double?> validEps = trimesters.map((e) => e.$3).toList();
      final double? emAnnuel = _mean(validMoyEms);
      final double? ecAnnuel = _mean(validEcs);
      final double? epAnnuel = _mean(validEps);
      double? moyenneAnnuelle;
      if (_isEn) {
        // ⭐ Piste EN : Total annuel /100 = (First CA + Second CA) + Exam.
        moyenneAnnuelle = _sum3(emAnnuel, ecAnnuel, null);
      } else if (emAnnuel != null && ecAnnuel != null && epAnnuel != null) {
        moyenneAnnuelle = ((emAnnuel + ecAnnuel) / 2 + epAnnuel) / 2;
      } else if (emAnnuel != null && ecAnnuel != null) {
        moyenneAnnuelle = (emAnnuel + ecAnnuel) / 2;
      } else if (emAnnuel != null) {
        moyenneAnnuelle = emAnnuel;
      } else if (ecAnnuel != null) {
        moyenneAnnuelle = ecAnnuel;
      }
      String appreciation = '—';
      if (_isEn && moyenneAnnuelle != null) {
        appreciation = _enTierLabel(moyenneAnnuelle);
      } else if (_isMat && moyenneAnnuelle != null) {
        appreciation = moyenneAnnuelle >= 2.5
            ? 'Très Satisfaisant'
            : moyenneAnnuelle >= 1.5
                ? 'Satisfaisant'
                : 'Peu Satisfaisant';
      }
      rows.add(_AnnualRow(
        studentId: studentId,
        studentName: info.$1,
        emAnnuel: emAnnuel,
        ecAnnuel: ecAnnuel,
        epAnnuel: epAnnuel,
        moyenneAnnuelle: moyenneAnnuelle,
        appreciation: appreciation,
        trimesterCount: trimesters.length,
      ));
    });
    rows.sort(((_AnnualRow a, _AnnualRow b) =>
        a.studentName.toLowerCase().compareTo(b.studentName.toLowerCase())));
    if (!mounted) return;
    setState(() {
      _annualRows = rows;
      _loading = false;
    });
  }

  double? _mean(List<double?> values) {
    final List<double> valid = values.whereType<double>().toList();
    if (valid.isEmpty) return null;
    return valid.reduce((double a, double b) => a + b) / valid.length;
  }

  // ═══════════════════════════════════════════════════════════════════════
  // Chargement — vue par matière TRIMESTRIELLE (miroir VueParMatiereTrimestriel)
  // ═══════════════════════════════════════════════════════════════════════

  Future<void> _loadVmTrimestriel() async {
    final ExamsRepository repo = _repo();
    final String? periodId = _vmPeriodId;
    if (periodId == null) {
      setState(() {
        _vmStudents = <_VmStudent>[];
        _loading = false;
      });
      return;
    }
    final List<ExamEvaluation> evals =
        await repo.evaluations(widget.year,
            classId: _classId,
            status: 'VALIDATED',
            // ⭐ Parité web : le paramètre language est envoyé dès que la
            //    piste est déduite (NURSERY/PRIMARY → EN, sinon FR).
            language: _level.isEmpty ? null : (_isEn ? 'EN' : 'FR'));
    final List<ExamEvaluation> periodEvals = evals
        .where((ExamEvaluation ev) =>
            ev.periodId == periodId && _langOk(ev))
        .toList();
    final Map<String, List<GradeRow>> gradesMap =
        await repo.gradesBatch(periodEvals.map((ExamEvaluation e) => e.id).toList());

    // Matières uniques de la période
    final List<Map<String, dynamic>> subjectList = <Map<String, dynamic>>[];
    final Map<String, int> subjectIndex = <String, int>{};
    for (final ExamEvaluation ev in periodEvals) {
      final String? sid = ev.subjectId;
      if (sid != null && sid.isNotEmpty && !subjectIndex.containsKey(sid)) {
        subjectIndex[sid] = subjectList.length;
        subjectList.add(<String, dynamic>{
          'id': sid,
          'name': ev.subjectName ?? 'Matière',
          // ⭐ Santé & Sport : code/abréviation — détection EPS (inapte).
          'code': ev.subjectCode,
          'abbr': ev.subjectAbbreviation,
        });
      }
    }

    if (periodEvals.isEmpty) {
      setState(() {
        _vmStudents = <_VmStudent>[];
        _vmSubjects = subjectList;
        _loading = false;
      });
      return;
    }

    // Agrégation élève × matière × type (EM1/EM2/EC) puis moyennes.
    final Map<String, _VmStudent> rebuilt =
        await _aggregateVm(periodEvals, gradesMap, subjectList, includeEp: false);
    _finishVm(rebuilt, subjectList, annual: false);
  }

  /// Agrégation générique élève × matière × type (EM1/EM2/EC/EP).
  Future<Map<String, _VmStudent>> _aggregateVm(
    List<ExamEvaluation> evals,
    Map<String, List<GradeRow>> gradesMap,
    List<Map<String, dynamic>> subjectList, {
    bool includeEp = true,
  }) async {
    // acc[studentId][subjectId][typeCode] = (total, count)
    final Map<String, Map<String, Map<String, List<double>>>> acc =
        <String, Map<String, Map<String, List<double>>>>{};
    final Map<String, _VmStudent> students = <String, _VmStudent>{};
    for (final ExamEvaluation ev in evals) {
      final String? subjectId = ev.subjectId;
      final String code = _normTypeCode(ev.evaluationTypeCode) ?? '';
      if (subjectId == null || code.isEmpty) continue;
      if (code == 'EP' && !includeEp) continue;
      for (final GradeRow g in gradesMap[ev.id] ?? const <GradeRow>[]) {
        final _VmStudent student = students.putIfAbsent(
          g.studentId,
          () => _VmStudent(g.studentId, g.studentName, g.matricule, g.gender),
        );
        // ⭐ Santé & Sport : mémorise l'aptitude sportive (badge « INAPTE »).
        if (isSportInapte(g.sportAptitude)) student.sportAptitude = g.sportAptitude;
        student.subjectScores.putIfAbsent(
            subjectId, () => _VmSubject(subjectId, ev.subjectName ?? 'Matière'));
        if (g.isAbsent) continue;
        // ⭐ Santé & Sport : EPS d'un élève INAPTE exclue des moyennes
        //    (pattern isAbsent) — la cellule reste affichée « INAPTE ».
        if (isEpsSubject(
                code: ev.subjectCode,
                name: ev.subjectName,
                abbreviation: ev.subjectAbbreviation) &&
            isSportInapte(g.sportAptitude)) {
          continue;
        }
        final double? val = _isMat
            ? switch (g.qualitativeCode) {
                'TS' => 3.0,
                'S' => 2.0,
                'PS' => 1.0,
                _ => null,
              }
            : g.score?.toDouble();
        if (val == null) continue;
        acc.putIfAbsent(g.studentId, () => <String, Map<String, List<double>>>{})
            .putIfAbsent(subjectId, () => <String, List<double>>{})
            .putIfAbsent(code, () => <double>[0, 0]);
        final List<double> tc = acc[g.studentId]![subjectId]![code]!;
        tc[0] += val;
        tc[1] += 1;
      }
    }

    // Matières d'un élève : toutes les matières avec données OU toutes les
    // matières de la classe (web : subjectScores créés à la volée ; la
    // liste subjects pilote l'affichage).
    students.forEach((String sid, _VmStudent student) {
      for (final Map<String, dynamic> subject in subjectList) {
        final String subjectId = '${subject['id']}';
        final _VmSubject? sc = student.subjectScores[subjectId];
        if (sc == null) continue;
        double? avgOf(String code) {
          final List<double>? tc = acc[sid]?[subjectId]?[code];
          if (tc == null || tc[1] == 0) return null;
          return tc[0] / tc[1];
        }
        sc.em1 = avgOf('EM1');
        sc.em2 = avgOf('EM2');
        sc.ec = avgOf('EC');
        sc.ep = avgOf('EP');
        // ⭐ Piste EN (miroir web Report Book) : Total /100 = First CA +
        //    Second CA + Exam (somme des moyennes par composante) ;
        //    Remark = grille EN /100 ; pas de TS/S/PS (Nursery numérique).
        if (_isEn) {
          sc.moyenne = _sum3(sc.em1, sc.em2, sc.ec);
          sc.appreciation = _enTierLabel(sc.moyenne);
          sc.moyenneCode = _enGrade(sc.moyenne);
        } else {
          final double? moyEm = (sc.em1 != null && sc.em2 != null)
              ? (sc.em1! + sc.em2!) / 2
              : (sc.em1 ?? sc.em2);
          final double? moyenne = (moyEm != null && sc.ec != null)
              ? (moyEm + sc.ec!) / 2
              : (moyEm ?? sc.ec);
          sc.moyenne = moyenne;
          if (_isMat && moyenne != null) {
            sc.moyenneCode = moyenne >= 2.5 ? 'TS' : moyenne >= 1.5 ? 'S' : 'PS';
            sc.appreciation = moyenne >= 2.5
                ? 'Très Satisfaisant'
                : moyenne >= 1.5
                    ? 'Satisfaisant'
                    : 'Peu Satisfaisant';
          } else if (!_isMat && moyenne != null) {
            sc.appreciation = moyenne >= 16
                ? 'Très Bien'
                : moyenne >= 14
                    ? 'Bien'
                    : moyenne >= 12
                        ? 'Assez Bien'
                        : moyenne >= 10
                            ? 'Passable'
                            : 'Insuffisant';
          }
        }
      }
    });
    return students;
  }

  void _finishVm(
    Map<String, _VmStudent> students,
    List<Map<String, dynamic>> subjectList, {
    required bool annual,
  }) {
    // Moyenne générale + appréciation globale
    students.forEach((String _, _VmStudent student) {
      final List<double> moyennes = <double>[];
      for (final Map<String, dynamic> subject in subjectList) {
        final _VmSubject? sc = student.subjectScores['${subject['id']}'];
        if (sc == null) continue;
        // ⭐ Santé & Sport : EPS d'un élève INAPTE exclue de la moyenne
        //    générale (pattern isAbsent).
        if (isSportInapte(student.sportAptitude) &&
            isEpsSubject(
                code: subject['code'] as String?,
                name: '${subject['name']}',
                abbreviation: subject['abbr'] as String?)) {
          continue;
        }
        final double? m = annual ? sc.moyenne : sc.moyenne;
        if (m != null) moyennes.add(m);
      }
      if (moyennes.isNotEmpty) {
        final double avg =
            moyennes.reduce((double a, double b) => a + b) / moyennes.length;
        student.generalAverage = avg;
        if (_isEn) {
          // ⭐ Piste EN — miroir web Report Book « Pupil's Average /100 » :
          //    Remark global sur la grille EN.
          student.appreciationGlobale = _enTierLabel(avg);
        } else if (_isMat) {
          student.appreciationGlobale = avg >= 2.5
              ? 'Très Satisfaisant'
              : avg >= 1.5
                  ? 'Satisfaisant'
                  : 'Peu Satisfaisant';
        }
      }
    });
    // Rang dense (ex æquo gérés)
    final List<_VmStudent> scored = students.values
        .where((_VmStudent s) => s.generalAverage != null)
        .toList()
      ..sort((_VmStudent a, _VmStudent b) => b.generalAverage!.compareTo(a.generalAverage!));
    int lastRank = 0;
    double? lastVal;
    for (int i = 0; i < scored.length; i++) {
      final _VmStudent s = scored[i];
      final int r =
          (i > 0 && s.generalAverage == lastVal) ? lastRank : i + 1;
      lastRank = r;
      lastVal = s.generalAverage;
      s.classRank = r;
    }
    final List<_VmStudent> sorted = students.values.toList()
      ..sort((_VmStudent a, _VmStudent b) =>
          a.studentName.toLowerCase().compareTo(b.studentName.toLowerCase()));
    if (!mounted) return;
    setState(() {
      if (annual) {
        _vmAnnualStudents = sorted;
      } else {
        _vmStudents = sorted;
      }
      _vmSubjects = subjectList;
      _loading = false;
    });
  }

  // ═══════════════════════════════════════════════════════════════════════
  // Chargement — vue par matière ANNUELLE (miroir VueParMatiereAnnuel)
  // ═══════════════════════════════════════════════════════════════════════

  Future<void> _loadVmAnnuel() async {
    final ExamsRepository repo = _repo();
    final List<ExamEvaluation> evals =
        await repo.evaluations(widget.year,
            classId: _classId,
            status: 'VALIDATED',
            // ⭐ Parité web : le paramètre language est envoyé dès que la
            //    piste est déduite (NURSERY/PRIMARY → EN, sinon FR).
            language: _level.isEmpty ? null : (_isEn ? 'EN' : 'FR'));
    final List<ExamEvaluation> langEvals = evals.where(_langOk).toList();
    final Map<String, List<GradeRow>> gradesMap =
        await repo.gradesBatch(langEvals.map((ExamEvaluation e) => e.id).toList());

    final List<Map<String, dynamic>> subjectList = <Map<String, dynamic>>[];
    final Map<String, int> subjectIndex = <String, int>{};
    for (final ExamEvaluation ev in langEvals) {
      final String? sid = ev.subjectId;
      if (sid != null && sid.isNotEmpty && !subjectIndex.containsKey(sid)) {
        subjectIndex[sid] = subjectList.length;
        subjectList.add(<String, dynamic>{
          'id': sid,
          'name': ev.subjectName ?? 'Matière',
          // ⭐ Santé & Sport : code/abréviation — détection EPS (inapte).
          'code': ev.subjectCode,
          'abbr': ev.subjectAbbreviation,
        });
      }
    }

    // acc[studentId][subjectId] = [em1Total, em1Count, em2Total, em2Count,
    //                              ecTotal, ecCount, ep] par trimestre
    final Map<String, Map<String, List<List<double>>>> acc =
        <String, Map<String, List<List<double>>>>{};
    final Map<String, _VmStudent> students = <String, _VmStudent>{};
    final int nPeriods = widget.periods.length;

    for (final ExamPeriod period in widget.periods) {
      final int periodIdx =
          widget.periods.indexWhere((ExamPeriod p) => p.id == period.id);
      final List<ExamEvaluation> periodEvals = evals
          .where((ExamEvaluation ev) => ev.periodId == period.id)
          .toList();
      for (final ExamEvaluation ev in periodEvals) {
        final String? subjectId = ev.subjectId;
        final String? code = ev.evaluationTypeCode;
        if (subjectId == null || code == null) continue;
        for (final GradeRow g in gradesMap[ev.id] ?? const <GradeRow>[]) {
          final _VmStudent student = students.putIfAbsent(
            g.studentId,
            () => _VmStudent(g.studentId, g.studentName, g.matricule, g.gender),
          );
          // ⭐ Santé & Sport : mémorise l'aptitude sportive (badge « INAPTE »).
          if (isSportInapte(g.sportAptitude)) student.sportAptitude = g.sportAptitude;
          student.subjectScores.putIfAbsent(
              subjectId, () => _VmSubject(subjectId, ev.subjectName ?? 'Matière'));
          acc.putIfAbsent(g.studentId, () => <String, List<List<double>>>{})
              .putIfAbsent(subjectId, () {
            final List<List<double>> trimesters = <List<double>>[];
            for (int i = 0; i < nPeriods; i++) {
              trimesters.add(<double>[0, 0, 0, 0, 0, 0, 0]); // em1T,em1C,em2T,em2C,ecT,ecC,ep
            }
            return trimesters;
          });
          if (g.isAbsent) continue;
          // ⭐ Santé & Sport : EPS d'un élève INAPTE exclue des moyennes
          //    (pattern isAbsent) — la cellule reste affichée « INAPTE ».
          if (isEpsSubject(
                  code: ev.subjectCode,
                  name: ev.subjectName,
                  abbreviation: ev.subjectAbbreviation) &&
              isSportInapte(g.sportAptitude)) {
            continue;
          }
          final double? val = _isMat
              ? switch (g.qualitativeCode) {
                  'TS' => 3.0,
                  'S' => 2.0,
                  'PS' => 1.0,
                  _ => null,
                }
              : g.score?.toDouble();
          if (val == null) continue;
          final List<double> t = acc[g.studentId]![subjectId]![periodIdx];
          if (code == 'EM1') {
            t[0] += val;
            t[1] += 1;
          } else if (code == 'EM2') {
            t[2] += val;
            t[3] += 1;
          } else if (code == 'EC') {
            t[4] += val;
            t[5] += 1;
          } else if (code == 'EP') {
            t[6] = val;
          }
        }
      }
    }

    // Agrégation annuelle par matière
    students.forEach((String sid, _VmStudent student) {
      for (final Map<String, dynamic> subject in subjectList) {
        final String subjectId = '${subject['id']}';
        final List<List<double>>? trimesters = acc[sid]?[subjectId];
        final _VmSubject? sc = student.subjectScores[subjectId];
        if (trimesters == null || sc == null) continue;
        double emSum = 0;
        int emCount = 0;
        double ecSum = 0;
        int ecCount = 0;
        double? epVal;
        for (final List<double> t in trimesters) {
          final double? em1 = t[1] > 0 ? t[0] / t[1] : null;
          final double? em2 = t[3] > 0 ? t[2] / t[3] : null;
          final double? moyEm =
              (em1 != null && em2 != null) ? (em1 + em2) / 2 : (em1 ?? em2);
          if (moyEm != null) {
            emSum += moyEm;
            emCount++;
          }
          final double? ecAvg = t[5] > 0 ? t[4] / t[5] : null;
          if (ecAvg != null) {
            ecSum += ecAvg;
            ecCount++;
          }
          if (t[6] > 0) epVal = t[6];
        }
        final double? emAnnuel = emCount > 0 ? emSum / emCount : null;
        final double? ecAnnuel = ecCount > 0 ? ecSum / ecCount : null;
        double? moyenneAnnuelle;
        if (emAnnuel != null && ecAnnuel != null && epVal != null) {
          moyenneAnnuelle = ((emAnnuel + ecAnnuel) / 2 + epVal) / 2;
        } else if (emAnnuel != null && ecAnnuel != null) {
          moyenneAnnuelle = (emAnnuel + ecAnnuel) / 2;
        } else if (emAnnuel != null) {
          moyenneAnnuelle = emAnnuel;
        } else if (ecAnnuel != null) {
          moyenneAnnuelle = ecAnnuel;
        }
        sc.emAnnuel = emAnnuel;
        sc.ecAnnuel = ecAnnuel;
        sc.ep = epVal;
        sc.moyenne = moyenneAnnuelle;
        if (_isMat && moyenneAnnuelle != null) {
          sc.appreciation = moyenneAnnuelle >= 2.5
              ? 'Très Satisfaisant'
              : moyenneAnnuelle >= 1.5
                  ? 'Satisfaisant'
                  : 'Peu Satisfaisant';
        } else if (!_isMat && moyenneAnnuelle != null) {
          sc.appreciation = moyenneAnnuelle >= 16
              ? 'Très Bien'
              : moyenneAnnuelle >= 14
                  ? 'Bien'
                  : moyenneAnnuelle >= 12
                      ? 'Assez Bien'
                      : moyenneAnnuelle >= 10
                          ? 'Passable'
                          : 'Insuffisant';
        }
      }
    });

    _finishVm(students, subjectList, annual: true);
  }

  // ═══════════════════════════════════════════════════════════════════════
  // Payloads PDF / WhatsApp (miroir buildVueParMatierePayload + buildAnnualPayload)
  // ═══════════════════════════════════════════════════════════════════════

  String get _className {
    for (final Map<String, dynamic> c in widget.classes) {
      if ('${c['id']}' == _classId) return '${c['name'] ?? 'Classe'}';
    }
    return 'Classe';
  }

  // ⭐ LOT 226 — cache d'identité école : l'envoi groupé construit un payload
  //    PAR ÉLÈVE (chaque payload appelle _schoolInfo) — sans cache, une classe
  //    de 30 élèves déclencherait 30 appels /context/bootstrap AVANT l'ouverture
  //    du dialog de progression. L'identité est stable pendant la vie de l'écran.
  Map<String, dynamic>? _schoolInfoCache;

  Future<Map<String, dynamic>> _schoolInfo() async {
    final Map<String, dynamic>? cached = _schoolInfoCache;
    if (cached != null) return cached;
    final Map<String, dynamic> info = await _schoolInfoUncached();
    _schoolInfoCache = info;
    return info;
  }

  Future<Map<String, dynamic>> _schoolInfoUncached() async {
    try {
      final dynamic data =
          await _repo().rawGet('/context/bootstrap');
      if (data is Map<String, dynamic>) {
        // ⭐ FIX 2026-12-15 (retour promoteur : « le mobile récupère
        //    l'ANCIENNE version du logo, le web a toujours la dernière ») —
        //    l'identité école (nom + logo) doit venir du bloc `identity` du
        //    bootstrap : résolu SERVEUR depuis le profil d'identité ACTIF
        //    versionné (Paramètres → Identité, même source que le web
        //    /settings/identity) — plus jamais le champ logo historique de la
        //    ligne schools (première version enregistrée). Repli : identité
        //    → schools → tenant.
        final dynamic identity =
            data['identity'] is Map<String, dynamic> ? data['identity'] : null;
        final dynamic tenant = data['tenant'] is Map<String, dynamic>
            ? data['tenant']
            : (data['school'] is Map<String, dynamic> ? data['school'] : null);
        final dynamic school = tenant is Map<String, dynamic>
            ? (tenant['school'] is Map<String, dynamic> ? tenant['school'] : null)
            : null;
        String? logo;
        String? name;
        String? address;
        String? phone;
        String? email;
        String? slogan;
        if (identity is Map<String, dynamic>) {
          logo = identity['logoUrl']?.toString();
          name = identity['schoolName']?.toString();
        }
        if ((logo == null || logo.isEmpty) && school is Map<String, dynamic>) {
          logo = school['logo']?.toString();
        }
        if ((logo == null || logo.isEmpty) && tenant is Map<String, dynamic>) {
          logo = tenant['logoUrl']?.toString();
        }
        if (school is Map<String, dynamic>) {
          name ??= school['name']?.toString();
          address ??= school['address']?.toString();
          phone ??= (school['primaryPhone'] ?? school['phone'])?.toString();
          email ??= (school['primaryEmail'] ?? school['email'])?.toString();
        }
        if (tenant is Map<String, dynamic>) {
          name ??= tenant['name']?.toString();
          address ??= tenant['address']?.toString();
          phone ??= tenant['phone']?.toString();
          email ??= tenant['email']?.toString();
          slogan ??= tenant['slogan']?.toString();
        }
        return <String, dynamic>{
          'schoolName': (name != null && name.isNotEmpty) ? name : null,
          'schoolLogo': (logo != null && logo.isNotEmpty) ? logo : null,
          'schoolAddress': address,
          'schoolPhone': phone,
          'schoolEmail': email,
          'schoolSlogan': slogan,
        };
      }
    } catch (_) {}
    return <String, dynamic>{'schoolName': null};
  }

  /// Payload « vue par matière » TRIMESTRIEL — miroir exact du web.
  Future<Map<String, dynamic>> _buildVmPayload(_VmStudent student) async {
    final Map<String, dynamic> school = await _schoolInfo();
    final String periodName = widget.periods
        .cast<ExamPeriod?>()
        .firstWhere((ExamPeriod? p) => p != null && p.id == _vmPeriodId,
            orElse: () => null)
        ?.name ??
        '';
    final List<_VmStudent> pool = _vmStudents;
    final List<double> validAvgs = pool
        .where((_VmStudent s) => s.generalAverage != null)
        .map((_VmStudent s) => s.generalAverage!)
        .toList();
    final double? classAverage =
        validAvgs.isNotEmpty ? validAvgs.reduce((double a, double b) => a + b) / validAvgs.length : null;

    return <String, dynamic>{
      ...school,
      // ⭐ Parité piste anglophone — le serveur rend le Report Book EN quand
      //    scopeLang='EN' (même contrat que le web bulletins/page.tsx).
      'scopeLang': _isEn ? 'EN' : 'FR',
      'academicYearName': _yearLabel(),
      'periodName': periodName,
      'periodId': _vmPeriodId,
      // ⭐ 2026-12-26 (parité web) — « Bulletin trimestriel » SIMPLEMENT dans le
      //    message WhatsApp, exactement comme le titre du PDF généré (fini le
      //    libellé « Vue par matière » qui ne correspondait à aucun document).
      'evaluationTypeName': _isEn ? 'Termly report card' : 'Bulletin trimestriel',
      'evalColumnLabels': _isEn
          ? <String, dynamic>{
              'em1': 'First CA',
              'em2': 'Second CA',
              'ec': 'Exam',
            }
          : <String, dynamic>{
              'em1': 'Évaluation mensuelle 1',
              'em2': 'Évaluation mensuelle 2',
              'ec': 'Évaluation certificative',
            },
      'className': _className,
      'studentName': student.studentName,
      'studentMatricule': student.matricule,
      'studentGender': student.gender,
      'isMaternelle': _isMat,
      'isVueParMatiere': true,
      'subjects': _vmSubjects.map((Map<String, dynamic> s) {
        final _VmSubject? sc = student.subjectScores['${s['id']}'];
        final double? em1 = sc?.em1;
        final double? em2 = sc?.em2;
        final double? moyEm = (em1 != null && em2 != null)
            ? (em1 + em2) / 2
            : (em1 ?? em2);
        // ⭐ Santé & Sport : EPS d'un élève INAPTE — score null + isInapte
        //    + appréciation « INAPTE » (la moyenne générale est déjà calculée
        //    sans l'EPS) ; les autres clés (vueParMatiere…) restent inchangées.
        final bool epsInapte = isSportInapte(student.sportAptitude) &&
            isEpsSubject(
                code: s['code'] as String?,
                name: '${s['name']}',
                abbreviation: s['abbr'] as String?);
        return <String, dynamic>{
          'name': s['name'],
          'score': epsInapte ? null : sc?.moyenne,
          'qualitativeCode': epsInapte ? null : (_isMat ? sc?.moyenneCode : null),
          'isAbsent': false,
          if (epsInapte) 'isInapte': true,
          'appreciation': epsInapte ? 'INAPTE' : (sc?.appreciation ?? '—'),
          'vueParMatiere': <String, dynamic>{
            'em1': em1,
            'em2': em2,
            'moyEm': moyEm,
            'ec': sc?.ec,
            'moyenne': epsInapte ? null : sc?.moyenne,
          },
        };
      }).toList(),
      'generalAverage': student.generalAverage,
      'classRank': student.classRank,
      'classAverage': classAverage,
      'totalStudents': pool.length,
      'appreciationGlobale': student.appreciationGlobale,
      // ⭐ 2026-12-17 (parité web) — directorName résolu SERVEUR (buildBulletinPdfPayload)
    };
  }

  /// Payload « bulletin annuel » — miroir exact du web (buildAnnualPayload).
  Future<Map<String, dynamic>> _buildAnnualPayload(_VmStudent student) async {
    final Map<String, dynamic> school = await _schoolInfo();
    final List<_VmStudent> pool = _vmAnnualStudents;
    final List<double> validAvgs = pool
        .where((_VmStudent s) => s.generalAverage != null)
        .map((_VmStudent s) => s.generalAverage!)
        .toList();
    final double? classAverage =
        validAvgs.isNotEmpty ? validAvgs.reduce((double a, double b) => a + b) / validAvgs.length : null;

    return <String, dynamic>{
      ...school,
      // ⭐ Parité piste anglophone — voir _buildVmPayload.
      'scopeLang': _isEn ? 'EN' : 'FR',
      'academicYearName': _yearLabel(),
      'periodName': _isEn ? 'Annual Average' : 'Moyenne annuelle',
      // periodId OBLIGATOIRE (archive R2 + ReportCard parent) — la dernière
      // période de l'année, comme le web.
      'periodId': widget.periods.isNotEmpty ? widget.periods.last.id : null,
      // ⭐ 2026-12-26 (parité web) — « Bulletin annuel » SIMPLEMENT dans le
      //    message WhatsApp (au lieu de « Moyenne annuelle ») + drapeau isAnnual
      //    → titre PDF « Bulletin annuel — {année} » (comme le web).
      'evaluationTypeName': _isEn ? 'Annual report card' : 'Bulletin annuel',
      'isAnnual': true,
      'evalColumnLabels': _isEn
          ? <String, dynamic>{
              'em1': 'First + Second CA (year)',
              'em2': null,
              'ec': 'Exam (year)',
              'ep': null,
            }
          : <String, dynamic>{
              'em1': 'Évaluations mensuelles (année)',
              'em2': null,
              'ec': 'Évaluation certificative (année)',
              'ep': 'Évaluation de passage',
            },
      'className': _className,
      'studentName': student.studentName,
      'studentMatricule': student.matricule,
      'studentGender': student.gender,
      'isMaternelle': _isMat,
      'isVueParMatiere': true,
      'subjects': _vmSubjects.map((Map<String, dynamic> s) {
        final _VmSubject? sc = student.subjectScores['${s['id']}'];
        // ⭐ Santé & Sport : EPS d'un élève INAPTE — score null + isInapte
        //    + appréciation « INAPTE » ; les autres clés (vueParMatiere…)
        //    restent inchangées.
        final bool epsInapte = isSportInapte(student.sportAptitude) &&
            isEpsSubject(
                code: s['code'] as String?,
                name: '${s['name']}',
                abbreviation: s['abbr'] as String?);
        return <String, dynamic>{
          'name': s['name'],
          'score': epsInapte ? null : sc?.moyenne,
          'qualitativeCode': null,
          'isAbsent': false,
          if (epsInapte) 'isInapte': true,
          'appreciation': epsInapte ? 'INAPTE' : (sc?.appreciation ?? '—'),
          'vueParMatiere': <String, dynamic>{
            'em1': sc?.emAnnuel,
            'em2': null,
            'moyEm': sc?.emAnnuel,
            'ec': sc?.ecAnnuel,
            'moyenne': epsInapte ? null : sc?.moyenne,
          },
        };
      }).toList(),
      'generalAverage': student.generalAverage,
      'classRank': student.classRank,
      'classAverage': classAverage,
      'totalStudents': pool.length,
      'appreciationGlobale': student.appreciationGlobale,
      // ⭐ 2026-12-17 (parité web) — directorName N'EST PLUS forcé à null :
      //    le serveur résout le directeur + cachets + signature via
      //    buildBulletinPdfPayload (même moteur que le web). L'ancien
      //    'directorName': null imprimait « null » dans la zone visa.
    };
  }

  String _yearLabel() {
    // Libellé de l'année scolaire — le web utilise academicYear.label.
    // ⭐ 2026-12-17 (parité web, retour promoteur « l'année scolaire se
    //    duplique / champs nuls ») — résolution en CASCADE + normalisation :
    //    1) classes[].academicYear.label (même source que le web /all-classes) ;
    //    2) année résolue globalement (academicYearProvider.yearName) ;
    //    3) année du tenant (authControllerProvider). Le préfixe « Année
    //    scolaire » du label DB est RETIRÉ — le gabarit PDF l'affiche déjà
    //    (« Année scolaire : … ») : sinon « Année scolaire : Année scolaire
    //    2026-2027 » (mot dupliqué) ou champs vides quand classes[] ne
    //    porte pas academicYear.
    String norm(String raw) => raw
        .replaceFirst(RegExp(r'^ann[ée]e\s+scolaire\s*:?\s*', caseSensitive: false), '')
        .trim();
    for (final Map<String, dynamic> c in widget.classes) {
      final dynamic year = c['academicYear'];
      if (year is Map<String, dynamic> && year['label'] != null) {
        final String v = norm('${year['label']}');
        if (v.isNotEmpty) return v;
      }
    }
    final String fromProvider = norm(ref.read(academicYearProvider).yearName ?? '');
    if (fromProvider.isNotEmpty) return fromProvider;
    return norm(ref.read(authControllerProvider).tenant?.academicYearName ?? '');
  }

  // ═══════════════════════════════════════════════════════════════════════
  // Actions : PDF / WhatsApp lien / WhatsApp Cloud / Toute la classe
  // ═══════════════════════════════════════════════════════════════════════

  bool get _isAnnual => _moyenneTab == 1;

  /// Nom de fichier du bulletin d'un élève (Aperçu / Enregistrement).
  String _pdfFileName(_VmStudent student) {
    final String safeName =
        student.studentName.replaceAll(' ', '_').replaceAll(RegExp(r'[^\w\-]'), '');
    final String base = _isAnnual ? 'bulletin_annuel' : 'bulletin_par_matiere';
    final String safePeriod = (_isAnnual
            ? 'Annuel'
            : (widget.periods
                    .cast<ExamPeriod?>()
                    .firstWhere((ExamPeriod? p) => p != null && p.id == _vmPeriodId,
                        orElse: () => null)
                    ?.name ??
                '')
                .replaceAll(' ', '_'))
        .replaceAll(RegExp(r'[^\w\-]'), '');
    return '${base}_${safeName}${_isAnnual ? '' : '_$safePeriod'}.pdf';
  }

  /// ⭐ 2026-12-13 (EXAMS-C) — « Générer PDF » d'un élève : le bulletin est
  ///    enregistré dans Téléchargements PUBLIC (ExportService.saveToDownloads)
  ///    — l'ancien flux ouvrait la feuille de partage système, interprétée par
  ///    le promoteur comme « le téléchargement ne se fait pas ».
  Future<void> _generatePdf(_VmStudent student, {String? forcedName}) async {
    setState(() => _generatingPdf = student.id);
    final ExamsRepository repo = _repo();
    final Map<String, dynamic> payload = _isAnnual
        ? await _buildAnnualPayload(student)
        : await _buildVmPayload(student);
    final Uint8List? bytes = await repo.bulletinGeneratePdf(payload);
    if (!mounted) return;
    setState(() => _generatingPdf = null);
    if (bytes == null || bytes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Génération impossible — vérifiez la connexion puis réessayez.'),
        backgroundColor: HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    final String fileName = forcedName ?? _pdfFileName(student);
    ExportService.showExportLoader(context, 'Génération du PDF…');
    final bool ok = await ExportService.saveToDownloads(
        bytes: bytes, fileName: fileName);
    if (!mounted) return;
    ExportService.hideExportLoader(context);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? 'Enregistré dans Téléchargements.'
          : 'Impossible d\u2019enregistrer le PDF.'),
      backgroundColor: ok ? HelmPalette.emeraldDeep : HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
    ));
  }

  /// ⭐ 2026-12-13 (EXAMS-C) — APERÇU avant envoi (retour promoteur : « au
  ///    niveau de la version web, on voit le bulletin avant de pouvoir
  ///    envoyer ») : génère les octets puis ouvre le visualiseur PDF central
  ///    (rendu raster + bouton « Enregistrer »), sans feuille de partage.
  Future<void> _previewPdf(_VmStudent student) async {
    setState(() => _generatingPdf = student.id);
    final Map<String, dynamic> payload =
        _isAnnual ? await _buildAnnualPayload(student) : await _buildVmPayload(student);
    final Uint8List? bytes = await _repo().bulletinGeneratePdf(payload);
    if (!mounted) return;
    setState(() => _generatingPdf = null);
    if (bytes == null || bytes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Génération impossible — vérifiez la connexion puis réessayez.'),
        backgroundColor: HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    await ExportService.viewPdfBytes(
      context: context,
      bytes: bytes,
      fileName: _pdfFileName(student),
    );
  }

  Future<void> _generateAllPdf() async {
    final List<_VmStudent> pool = _vmAnnualStudents;
    if (pool.isEmpty) return;
    setState(() => _generatingPdf = 'all');
    ExportService.showExportLoader(
        context, 'Génération des PDF de la classe $_className…');
    final List<String> paths = <String>[];
    for (final _VmStudent student in pool) {
      final Map<String, dynamic> payload = await _buildAnnualPayload(student);
      final Uint8List? bytes = await _repo().bulletinGeneratePdf(payload);
      if (bytes == null || bytes.isEmpty) continue;
      final String safeName =
          student.studentName.replaceAll(' ', '_').replaceAll(RegExp(r'[^\w\-]'), '');
      final String fileName = 'bulletin_annuel_$safeName.pdf';
      final bool ok =
          await ExportService.saveBytesOnly(bytes: bytes, fileName: fileName);
      if (ok) paths.add(fileName);
    }
    // ⭐ 2026-12-13 (EXAMS-C) — plus AUCUNE feuille de partage : les PDF
    //    temporaires sont enregistrés dans Téléchargements PUBLIC.
    final int saved = await ExportService.saveGeneratedFiles(paths);
    if (!mounted) return;
    setState(() => _generatingPdf = null);
    ExportService.hideExportLoader(context);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(paths.isEmpty
          ? 'Aucun bulletin généré.'
          : '$saved bulletin(s) enregistré(s) dans Téléchargements.'),
      backgroundColor:
          paths.isEmpty ? HelmPalette.crimson500 : HelmPalette.emeraldDeep,
      behavior: SnackBarBehavior.floating,
    ));
  }

  Future<void> _sendWhatsApp(_VmStudent student, {required bool cloud}) async {
    setState(() => _waBusy = '${student.id}${cloud ? '_c' : ''}');
    final ExamsRepository repo = _repo();
    final Map<String, dynamic> payload = _isAnnual
        ? await _buildAnnualPayload(student)
        : await _buildVmPayload(student);
    final Map<String, dynamic>? data = cloud
        ? await repo.bulletinWhatsAppSendCloud(payload)
        : await repo.bulletinWhatsAppLink(payload);
    if (!mounted) return;
    setState(() => _waBusy = null);
    final String who =
        '${data?['parentName'] ?? student.studentName}';
    if (!cloud) {
      final bool hasPhone = data?['hasPhone'] == true &&
          data?['url'] != null;
      if (!hasPhone) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('$who — aucun numéro de téléphone WhatsApp n\u2019est '
              'renseigné pour le tuteur. Ajoutez-le dans Élèves et scolarité > '
              'Familles.'),
          backgroundColor: HelmPalette.crimson500,
          behavior: SnackBarBehavior.floating,
        ));
        return;
      }
      final bool launched = await openWhatsApp(
          '${data?['phone'] ?? ''}', '${data?['message'] ?? ''}');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(launched
            ? 'Message prêt pour $who — cliquez sur Envoyer dans WhatsApp '
                'pour transmettre le bulletin (lien PDF inclus).'
            : 'WhatsApp n\u2019a pas pu être ouvert — le lien est '
                '${data?['url']}'),
        backgroundColor:
            launched ? HelmPalette.emeraldDeep : HelmPalette.amber,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 6),
      ));
      return;
    }
    // Envoi Cloud direct
    final String status = '${data?['status'] ?? ''}';
    if (status == 'NO_PHONE' || data?['hasPhone'] == false) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('$who — aucun numéro de téléphone WhatsApp n\u2019est '
            'renseigné pour le tuteur.'),
        backgroundColor: HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    if (data?['success'] == true) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            'Notification WhatsApp envoyée à $who${data?['phone'] != null ? ' (${data?['phone']})' : ''} '
            '— API directe Meta, aucune manipulation requise.'),
        backgroundColor: HelmPalette.emeraldDeep,
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    if (status == 'BLOCKED_QUOTA') {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('WhatsApp bloqué — quota ou plan. '
            '${data?['error'] ?? ''} Paramètres → WhatsApp pour activer un '
            'plan ou recharger.'),
        backgroundColor: HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 6),
      ));
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text("Échec de l'envoi WhatsApp — ${data?['error'] ?? 'Erreur inconnue'}"),
      backgroundColor: HelmPalette.crimson500,
      behavior: SnackBarBehavior.floating,
    ));
  }

  /// ⭐ Parité web (LOT 226) — ENVOI GROUPÉ des bulletins TRIMESTRIELS /
  ///    ANNUELS (vue par matière, maternelle + primaire) par l'API WhatsApp
  ///    Cloud : payloads complets par élève (même contrat que l'envoi
  ///    unitaire) + dialog de PROGRESSION (barre + pourcentage) puis bilan
  ///    final « X numéros non WhatsApp / Y bulletins réellement envoyés ».
  Future<void> _cloudGroupSend({required bool annual}) async {
    final List<_VmStudent> pool =
        annual ? _vmAnnualStudents : _vmStudents;
    if (pool.isEmpty || _classId.isEmpty) return;
    final ExamsRepository repo = _repo();
    // Payload « vue par matière » complet par élève — comme l'envoi unitaire
    // bulletinWhatsAppSendCloud, le front calcule les moyennes.
    final List<Map<String, dynamic>> targets = <Map<String, dynamic>>[];
    for (final _VmStudent s in pool) {
      final Map<String, dynamic> payload = annual
          ? await _buildAnnualPayload(s)
          : await _buildVmPayload(s);
      // ⭐ 2026-12-26 (parité web) — payload SANS surcharge : les builders
      //    unitaires portent déjà les libellés « Bulletin trimestriel » /
      //    « Bulletin annuel » → message et PDF strictement identiques à
      //    l'envoi unitaire (aucune hydratation serveur possible).
      targets.add(<String, dynamic>{
        'studentId': s.id,
        'studentName': s.studentName,
        'matricule': s.matricule,
        'payload': payload,
      });
    }
    await showWhatsAppGroupSendProgress(
      context,
      start: () => repo.bulletinWhatsAppSendCloudGroup(<String, dynamic>{
        'classId': _classId,
        'periodId': annual
            ? (widget.periods.isNotEmpty ? widget.periods.last.id : null)
            : _vmPeriodId,
        'periodName': annual
            ? (_isEn ? 'Annual Average' : 'Moyenne annuelle')
            : widget.periods
                .cast<ExamPeriod?>()
                .firstWhere((ExamPeriod? p) => p != null && p.id == _vmPeriodId,
                    orElse: () => null)
                ?.name ??
                '',
        'className': _className,
        // ⭐ 2026-12-26 (parité web) — « Bulletin trimestriel » / « Bulletin
        //    annuel » SIMPLEMENT (même libellé que l'unitaire et le PDF).
        'evaluationTypeName': annual
            ? (_isEn ? 'Annual report card' : 'Bulletin annuel')
            : (_isEn ? 'Termly report card' : 'Bulletin trimestriel'),
        'academicYearName': _yearLabel(),
        'language': _isEn ? 'EN' : 'FR',
        'kind': annual ? 'vue-par-matiere-annuel' : 'vue-par-matiere-trimestriel',
        'label': annual ? 'Bulletins annuels' : 'Bulletins trimestriels',
        'targets': targets,
      }),
      poll: (String jobId) =>
          repo.bulletinWhatsAppSendCloudGroupProgress(jobId),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // BUILD
  // ═══════════════════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // ── Tabs trimestriel / annuel (miroir web) ──
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Row(
            children: <Widget>[
              _PillTab(
                label: 'Trimestriel',
                active: _moyenneTab == 0,
                onTap: () {
                  setState(() => _moyenneTab = 0);
                  _load();
                },
              ),
              const SizedBox(width: 8),
              _PillTab(
                label: 'Annuel',
                active: _moyenneTab == 1,
                onTap: () {
                  setState(() => _moyenneTab = 1);
                  _load();
                },
              ),
            ],
          ),
        ),
        // ── Vue globale / par matière (maternelle + primaire uniquement) ──
        if (_canVueParMatiere) ...<Widget>[
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: Row(
                children: <Widget>[
                  const Text('Vue :',
                      style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: HelmPalette.graphite700)),
                  const SizedBox(width: 8),
                  _PillTab(
                    label: 'Vue globale',
                    active: _vue == 0,
                    onTap: () => _setVueSafe(0),
                  ),
                  const SizedBox(width: 8),
                  _PillTab(
                    label: 'Vue par matière',
                    active: _vue == 1,
                    onTap: () => _setVueSafe(1),
                  ),
                ],
              ),
            ),
          ),
        ],
        // ── Sélecteur de classe ──
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
          child: FilterRow(
            label: 'Classe',
            options: widget.classes,
            selectedId: _classId,
            idOf: (dynamic c) => '${(c as Map<String, dynamic>)['id']}',
            labelOf: (dynamic c) => '${(c as Map<String, dynamic>)['name'] ?? 'Classe'}',
            onSelect: (String id) {
              setState(() => _classId = id);
              _resolveLevel();
              _load();
            },
          ),
        ),
        // ── Sélecteur de période (vue par matière trimestrielle) ──
        if (_moyenneTab == 0 && _vue == 1) ...<Widget>[
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
            child: FilterRow(
              label: 'Période',
              options: widget.periods,
              selectedId: _vmPeriodId,
              idOf: (dynamic p) => (p as ExamPeriod).id,
              labelOf: (dynamic p) => (p as ExamPeriod).name,
              onSelect: (String id) {
                setState(() => _vmPeriodId = id);
                _load();
              },
            ),
          ),
        ],
        const SizedBox(height: 8),
        Expanded(child: _buildContent()),
      ],
    );
  }

  Widget _buildContent() {
    if (_loading) {
      return const CenterLoader(message: 'Calcul des moyennes…');
    }
    if (_error != null) {
      return ErrorPanel(message: _error!, onRetry: _load);
    }
    if (_moyenneTab == 0 && _vue == 0) return _buildTrimesterTable();
    if (_moyenneTab == 1 && _vue == 0) return _buildAnnualTable();
    if (_moyenneTab == 0 && _vue == 1) return _buildVmTrimestriel();
    return _buildVmAnnuel();
  }

  // ── Table trimestrielle (vue globale) ──

  Widget _buildTrimesterTable() {
    if (_trimesterRows.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: const <Widget>[
          EmptyState(
            message: 'Aucune donnée disponible. Sélectionnez une classe.',
            icon: Icons.calculate_outlined,
          ),
        ],
      );
    }
    // Grouper par élève (miroir web)
    final Map<String, List<_MoyPeriodRow>> byStudent =
        <String, List<_MoyPeriodRow>>{};
    for (final _MoyPeriodRow r in _trimesterRows) {
      byStudent.putIfAbsent(r.studentId, () => <_MoyPeriodRow>[]).add(r);
    }
    final List<String> periodNames = _trimesterRows
        .map((_MoyPeriodRow r) => r.periodName)
        .toSet()
        .toList()
      ..sort();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      'Bulletin trimestriel — moyennes détaillées',
                      style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite900),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _isEn
                          ? 'Formula: Total /100 per subject = First CA (/20) + '
                              'Second CA (/20) + Examination (/60) — Nigerian '
                              'system mirror (web Report Book).'
                          : _isMat
                              ? 'Valeurs qualitatives : TS = Très Satisfaisant, '
                                  'S = Satisfaisant, PS = Peu Satisfaisant'
                              : 'Formule : Moy. EM = (Évaluation mensuelle 1 + '
                                  'Évaluation mensuelle 2) / 2 · Moyenne générale = '
                                  '(Moy. EM + Évaluation certificative) / 2',
                      style: const TextStyle(
                          fontSize: 10, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
              ),
              ZoomableTable(
                child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: _MoyTable(
                  periodNames: periodNames,
                  byStudent: byStudent,
                  isMat: _isMat,
                  isEn: _levelIsEn,
                  onSendWhatsApp:
                      _isTeacher ? null : _onRowSendWhatsApp,
                ),
              ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _onRowSendWhatsApp(String studentId) {
    // Miroir handleRowSendWhatsApp : bascule en vue par matière +
    // envoi automatique du bulletin de CET élève.
    if (!_canVueParMatiere) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            "Pour ce niveau, ouvrez le bulletin de l'élève dans l'onglet "
            '« Bulletin d\u2019évaluation » puis cliquez sur « Envoyer par '
            'WhatsApp ».'),
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 5),
      ));
      return;
    }
    setState(() {
      _vue = 1;
      _autoSend = (tab: _moyenneTab, studentId: studentId);
    });
    _load();
  }

  // ── Table annuelle (vue globale) ──

  Widget _buildAnnualTable() {
    if (_annualRows.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          const EmptyState(
            message: 'Aucune donnée annuelle disponible. Sélectionnez une classe.',
            icon: Icons.calculate_outlined,
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              'Les moyennes annuelles seront calculées à la fin de l\u2019année '
              'scolaire, après l\u2019évaluation de passage (EP).',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 10.5, fontStyle: FontStyle.italic,
                  color: Color(0xFF94A3B8)),
            ),
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      "Moyennes annuelles — agrégation sur l'année",
                      style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.graphite900),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _isEn
                          ? 'Formula: First + Second CA (year) = average of the '
                              'termly (First CA + Second CA) · Exam (year) = '
                              'average of the termly Exams · Annual Total /100 = '
                              '(First + Second CA) + Exam'
                          : _isMat
                              ? 'Valeurs qualitatives : TS = Très Satisfaisant, '
                                  'S = Satisfaisant, PS = Peu Satisfaisant'
                              : 'Évaluations mensuelles (année) = moyenne des '
                                  'Moy. EM des 3 trimestres · Évaluation certificative '
                                  '(année) = moyenne des EC · Moyenne annuelle = '
                                  '((Éval. mens. + Éval. cert.) / 2 + Évaluation de '
                                  'passage) / 2',
                      style: const TextStyle(
                          fontSize: 10, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
              ),
              ZoomableTable(
                child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: _AnnualTable(
                  rows: _annualRows,
                  isMat: _isMat,
                  isEn: _levelIsEn,
                  onSendWhatsApp: _isTeacher ? null : _onRowSendWhatsApp,
                ),
              ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── Vue par matière — TRIMESTRIEL ──

  Widget _buildVmTrimestriel() {
    if (_vmStudents.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: const <Widget>[
          EmptyState(
            message: 'Aucune donnée disponible pour cette période.',
            icon: Icons.menu_book_outlined,
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        Row(
          children: <Widget>[
            _MiniBadge(icon: Icons.groups_outlined, label: '${_vmStudents.length} élèves'),
            const SizedBox(width: 8),
            _MiniBadge(icon: Icons.menu_book_outlined, label: '${_vmSubjects.length} matières'),
            const Spacer(),
            // ⭐ LOT 226 — envoi GROUPÉ des bulletins TRIMESTRIELS (API Cloud)
            //    avec dialog de progression + bilan (miroir web).
            if (!_isTeacher)
              MiniActionButton(
                icon: Icons.cloud_upload_outlined,
                label: 'Envoi groupé (API)',
                onPressed: () => _cloudGroupSend(annual: false),
              ),
          ],
        ),
        const SizedBox(height: 10),
        ..._vmStudents.map((_VmStudent s) =>
            _VmStudentCard(student: s, isAnnual: false, parent: this)),
      ],
    );
  }

  // ── Vue par matière — ANNUEL ──

  Widget _buildVmAnnuel() {
    if (_vmAnnualStudents.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: const <Widget>[
          EmptyState(
            message: 'Aucune donnée annuelle disponible.',
            icon: Icons.groups_outlined,
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        Row(
          children: <Widget>[
            _MiniBadge(icon: Icons.groups_outlined, label: '${_vmAnnualStudents.length} élèves'),
            const SizedBox(width: 8),
            _MiniBadge(icon: Icons.menu_book_outlined, label: '${_vmSubjects.length} matières'),
            const Spacer(),
            // ⭐ LOT 226 — envoi GROUPÉ des bulletins ANNUELS (API Cloud)
            //    avec dialog de progression + bilan (miroir web).
            if (!_isTeacher)
              MiniActionButton(
                icon: Icons.cloud_upload_outlined,
                label: 'Envoi groupé (API)',
                onPressed: () => _cloudGroupSend(annual: true),
              ),
            if (!_isTeacher)
              MiniActionButton(
                icon: Icons.print_outlined,
                label: 'Toute la classe',
                onPressed:
                    _generatingPdf == 'all' ? null : _generateAllPdf,
              ),
          ],
        ),
        const SizedBox(height: 10),
        ..._vmAnnualStudents.map((_VmStudent s) =>
            _VmStudentCard(student: s, isAnnual: true, parent: this)),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Widgets internes.
// ─────────────────────────────────────────────────────────────────────────────

/// Petit onglet pilule (tabs Trimestriel/Annuel + Vue) — style web.
class _PillTab extends StatelessWidget {
  const _PillTab({required this.label, required this.active, required this.onTap});

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? const Color(0xFF2563EB) : Colors.white,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: active
                  ? const Color(0xFF2563EB)
                  : const Color(0xFFE2E8F0),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: active ? Colors.white : const Color(0xFF4B5563),
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniBadge extends StatelessWidget {
  const _MiniBadge({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFE2E8F0)),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 12, color: const Color(0xFF64748B)),
          const SizedBox(width: 4),
          Text(label,
              style: const TextStyle(
                  fontSize: 9.5, color: Color(0xFF475569),
                  fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}

/// Format d'une moyenne (miroir fmtAvg web) : TS/S/PS en maternelle, /20 sinon.
String _fmtAvg(double? v, bool isMat) {
  if (v == null) return '—';
  if (isMat) {
    return v >= 2.5 ? 'TS' : v >= 1.5 ? 'S' : 'PS';
  }
  return v.toStringAsFixed(2);
}

Color _avgColor(double? v, bool isMat, {bool isEn = false}) {
  if (v == null) return const Color(0xFF94A3B8);
  if (isMat) {
    return v >= 2.5
        ? const Color(0xFF047857)
        : v >= 1.5
            ? const Color(0xFF1D4ED8)
            : const Color(0xFFB45309);
  }
  // ⭐ Piste EN : seuil de réussite /100 = 50 (miroir web Report Book).
  return v >= (isEn ? 50 : 10)
      ? const Color(0xFF047857)
      : const Color(0xFFDC2626);
}

/// Appréciation annuelle (miroir web MoyennesAnnuelTable).
String _annualAppreciation(double? m) {
  if (m == null) return '—';
  return m >= 16
      ? 'Très Bien'
      : m >= 14
          ? 'Bien'
          : m >= 12
              ? 'Assez Bien'
              : m >= 10
                  ? 'Passable'
                  : 'Insuffisant';
}

/// Tableau trimestriel — ⭐ 2026-12-13 (EXAMS-C) REFONTE « PROFESSIONNELLE »
/// (retour promoteur : « pas un tableau professionnel comme le module
/// finance ») : vraie Flutter `Table` avec TableBorder.all fin, bandeau
/// d'en-tête NAVY EN DÉGRADÉ (libellés UPPERCASE blancs, un groupe de
/// colonnes par trimestre — miroir web), lignes ZÉBRÉES Color(0xFFF8FAFC) et
/// ligne de TOTAUX (« Moyenne de la classe » par colonne, fond bleu clair).
/// Structure de colonnes identique au web « Bulletin trimestriel — moyennes
/// détaillées » : Nom | [Éval. mensuelle 1 | Éval. mensuelle 2 | Moy. EM |
/// Éval. certificative | Moyenne gén.] × trimestres — variante EN :
/// First CA | Second CA | Exam | Total /100. Le défilement horizontal reste
/// assuré par le SingleChildScrollView appelant.
class _MoyTable extends StatelessWidget {
  const _MoyTable({
    required this.periodNames,
    required this.byStudent,
    required this.isMat,
    this.isEn = false,
    this.onSendWhatsApp,
  });

  final List<String> periodNames;
  final Map<String, List<_MoyPeriodRow>> byStudent;
  final bool isMat;

  /// ⭐ Piste anglophone — colonnes First CA | Second CA | Exam | Total /100
  ///    (miroir web Report Book ; pas de Moy. EM).
  final bool isEn;
  final void Function(String studentId)? onSendWhatsApp;

  static const Color _kBorder = Color(0xFFCBD5E1);
  static const Color _kZebra = Color(0xFFF8FAFC);
  static const Color _kTotalsBg = Color(0xFFDBEAFE);
  static const double _nameW = 150;
  static const double _colW = 90;

  int get _colsPerPeriod => isEn ? 4 : 5;

  /// Valeur d'une sous-colonne (ordre web exact).
  double? _val(_MoyPeriodRow r, int c) {
    if (isEn) {
      switch (c) {
        case 0:
          return r.em1;
        case 1:
          return r.em2;
        case 2:
          return r.ec;
        default:
          return r.trimesterAvg;
      }
    }
    switch (c) {
      case 0:
        return r.em1;
      case 1:
        return r.em2;
      case 2:
        return r.moyEm;
      case 3:
        return r.ec;
      default:
        return r.trimesterAvg;
    }
  }

  /// Libellé d'une sous-colonne (miroir web, uppercase appliqué au rendu).
  String _label(int c) {
    if (isEn) {
      return const <String>['First CA', 'Second CA', 'Exam', 'Total /100'][c];
    }
    return const <String>[
      'Éval. mensuelle 1',
      'Éval. mensuelle 2',
      'Moy. EM',
      'Éval. certificative',
      'Moyenne gén.',
    ][c];
  }

  /// Moyenne de la classe pour une sous-colonne (ligne de totaux).
  double? _colAvg(List<_MoyPeriodRow> rows, int c) {
    final List<double> vals = rows
        .map((_MoyPeriodRow r) => _val(r, c))
        .whereType<double>()
        .toList();
    if (vals.isEmpty) return null;
    return vals.reduce((double a, double b) => a + b) / vals.length;
  }

  List<_MoyPeriodRow> _rowsFor(List<_MoyPeriodRow> rows, String period) =>
      rows.where((_MoyPeriodRow r) => r.periodName == period).toList();

  BorderSide get _side => const BorderSide(color: _kBorder, width: 0.7);

  /// Cellule d'en-tête du bandeau navy (blanc, uppercase).
  Widget _bandCell(String label, double w, {bool left = false}) => Container(
        width: w,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        alignment: left ? Alignment.centerLeft : Alignment.center,
        child: Text(
          label.toUpperCase(),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
              fontSize: 8.5,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.8,
              color: Colors.white),
        ),
      );

  /// Cellule d'en-tête de sous-colonne (fond slate, texte navy).
  Widget _th(String label, double w) => Container(
        width: w,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
        alignment: Alignment.center,
        child: Text(
          label.toUpperCase(),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: const TextStyle(
              fontSize: 7.5,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.4,
              color: Color(0xFF0F172A)),
        ),
      );

  /// Cellule de donnée (couleurs de moyenne identiques à l'ancien tableau).
  Widget _td(double? v, int c, {required bool zebra, required bool isMat}) {
    final bool isTotalCol = c == _colsPerPeriod - 1;
    return Container(
      width: _colW,
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      color: zebra ? _kZebra : Colors.white,
      alignment: Alignment.center,
      child: Text(
        _fmtAvg(v, isMat),
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: isTotalCol ? 11 : 10,
          fontWeight: isTotalCol ? FontWeight.w900 : FontWeight.w600,
          color: v == null
              ? const Color(0xFF94A3B8)
              : _avgColor(v, isMat, isEn: isEn),
        ),
      ),
    );
  }

  /// Cellule nom + pastille WhatsApp officielle.
  Widget _nameCell(String studentId, String studentName, {required bool zebra, Color? bg}) {
    return Container(
      width: _nameW,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      color: bg ?? (zebra ? _kZebra : Colors.white),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              studentName,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF0F172A)),
            ),
          ),
          if (onSendWhatsApp != null)
            GestureDetector(
              onTap: () => onSendWhatsApp!(studentId),
              child: Container(
                width: 22,
                height: 22,
                decoration: const BoxDecoration(
                  color: Color(0xFF25D366),
                  shape: BoxShape.circle,
                ),
                child: Center(
                  // ⭐ 2026-12-13 (EXAMS-C) — logo WhatsApp OFFICIEL en blanc.
                  child: OfficialIcons.whatsapp(size: 12, fill: Colors.white),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<String> students = byStudent.keys.toList();
    final double periodW = _colsPerPeriod * _colW;
    final double totalW = _nameW + periodNames.length * periodW;
    final List<_MoyPeriodRow> allRows = <_MoyPeriodRow>[
      for (final List<_MoyPeriodRow> l in byStudent.values) ...l,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // ── Bandeau NAVY — nom + groupes de trimestres (colspan simulé) ──
        SizedBox(
          width: totalW,
          child: Table(
            border: TableBorder(
              top: _side,
              bottom: BorderSide.none,
              left: _side,
              right: _side,
              verticalInside: _side,
            ),
            columnWidths: <int, TableColumnWidth>{
              0: const FixedColumnWidth(_nameW),
              for (int p = 0; p < periodNames.length; p++)
                1 + p: FixedColumnWidth(periodW),
            },
            children: <TableRow>[
              TableRow(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: <Color>[HelmPalette.navy900, HelmPalette.navy800],
                  ),
                ),
                children: <Widget>[
                  _bandCell('Nom et prénom', _nameW, left: true),
                  for (final String p in periodNames) _bandCell(p, periodW),
                ],
              ),
            ],
          ),
        ),
        // ── Corps — vraie Table (TableBorder.all fin, zebra, totaux) ──
        SizedBox(
          width: totalW,
          child: Table(
            border: TableBorder.all(color: _kBorder, width: 0.7),
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            columnWidths: <int, TableColumnWidth>{
              0: const FixedColumnWidth(_nameW),
              for (int i = 0; i < periodNames.length * _colsPerPeriod; i++)
                1 + i: const FixedColumnWidth(_colW),
            },
            children: <TableRow>[
              // Sous-en-têtes (fond slate-100, uppercase — miroir web).
              TableRow(
                decoration: const BoxDecoration(color: Color(0xFFF1F5F9)),
                children: <Widget>[
                  _th('', _nameW),
                  for (int p = 0; p < periodNames.length; p++)
                    for (int c = 0; c < _colsPerPeriod; c++)
                      _th(_label(c), _colW),
                ],
              ),
              // Lignes zébrées élèves.
              for (int i = 0; i < students.length; i++)
                TableRow(
                  children: <Widget>[
                    _nameCell(students[i],
                        byStudent[students[i]]!.first.studentName,
                        zebra: i % 2 == 1),
                    for (int p = 0; p < periodNames.length; p++)
                      for (int c = 0; c < _colsPerPeriod; c++)
                        Builder(builder: (BuildContext _) {
                          final List<_MoyPeriodRow> rows =
                              _rowsFor(byStudent[students[i]]!, periodNames[p]);
                          return _td(
                            rows.isEmpty ? null : _val(rows.first, c),
                            c,
                            zebra: i % 2 == 1,
                            isMat: isMat,
                          );
                        }),
                  ],
                ),
              // ── Ligne de TOTAUX — « Moyenne de la classe » (miroir du
              //    pied de table du module finance) ──
              TableRow(
                decoration: const BoxDecoration(color: _kTotalsBg),
                children: <Widget>[
                  Container(
                    width: _nameW,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    alignment: Alignment.centerLeft,
                    child: Text(
                      isEn ? 'CLASS AVERAGE' : 'MOYENNE DE LA CLASSE',
                      style: const TextStyle(
                          fontSize: 8,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.6,
                          color: HelmPalette.navy900),
                    ),
                  ),
                  for (int p = 0; p < periodNames.length; p++)
                    for (int c = 0; c < _colsPerPeriod; c++)
                      Builder(builder: (BuildContext _) {
                        final double? avg =
                            _colAvg(_rowsFor(allRows, periodNames[p]), c);
                        return Container(
                          width: _colW,
                          height: 30,
                          alignment: Alignment.center,
                          child: Text(
                            _fmtAvg(avg, isMat),
                            style: TextStyle(
                              fontSize: c == _colsPerPeriod - 1 ? 11 : 10,
                              fontWeight: FontWeight.w900,
                              color: avg == null
                                  ? const Color(0xFF94A3B8)
                                  : _avgColor(avg, isMat, isEn: isEn),
                            ),
                          ),
                        );
                      }),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Tableau annuel — ⭐ 2026-12-13 (EXAMS-C) même refonte « professionnelle »
/// que le trimestriel : vraie `Table` TableBorder.all fin, bandeau d'en-tête
/// NAVY EN DÉGRADÉ uppercase, lignes ZÉBRÉES Color(0xFFF8FAFC), ligne de
/// TOTAUX « Moyenne de la classe ». Colonnes web (MoyennesAnnuelTable) :
/// Nom | Éval. mens. (année) | Éval. cert. (année) | Éval. de passage |
/// Moyenne annuelle | Appréciation — EN : First+Second CA | Exam | Annual
/// Total /100 | Remark.
class _AnnualTable extends StatelessWidget {
  const _AnnualTable({
    required this.rows,
    required this.isMat,
    this.isEn = false,
    this.onSendWhatsApp,
  });

  final List<_AnnualRow> rows;
  final bool isMat;

  /// ⭐ Piste anglophone — pas de colonne EP : First+Second CA | Exam | Total.
  final bool isEn;
  final void Function(String studentId)? onSendWhatsApp;

  static const Color _kBorder = Color(0xFFCBD5E1);
  static const Color _kZebra = Color(0xFFF8FAFC);
  static const Color _kTotalsBg = Color(0xFFDBEAFE);
  static const double _nameW = 150;

  /// Libellés + largeurs de colonnes (miroir web exact).
  List<(String, double)> get _columns => isEn
      ? const <(String, double)>[
          ('First + Second CA (year)', 130),
          ('Exam (year)', 130),
          ('Annual Total /100', 110),
          ('Remark', 130),
        ]
      : const <(String, double)>[
          ('Évaluations mensuelles (année)', 130),
          ('Évaluation certificative (année)', 130),
          ('Évaluation de passage', 110),
          ('Moyenne annuelle', 110),
          ('Appréciation', 130),
        ];

  /// Valeur numérique d'une colonne de données (les colonnes « Remark » /
  /// « Appréciation » ne sont PAS sommées).
  double? _val(_AnnualRow r, int c) {
    final int valueCols = isEn ? 3 : 4;
    if (c >= valueCols) return null;
    switch (c) {
      case 0:
        return r.emAnnuel;
      case 1:
        return r.ecAnnuel;
      case 2:
        return isEn ? r.moyenneAnnuelle : r.epAnnuel;
      default:
        return r.moyenneAnnuelle;
    }
  }

  /// Cellule d'en-tête du bandeau navy (blanc, uppercase).
  Widget _bandCell(String label, double w, {bool left = false}) => Container(
        width: w,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        alignment: left ? Alignment.centerLeft : Alignment.center,
        child: Text(
          label.toUpperCase(),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
              fontSize: 8.5,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.8,
              color: Colors.white),
        ),
      );

  /// Cellule de donnée numérique (l'appréciation passe par
  /// [_appreciationCell] — jamais sommée).
  Widget _td(double? v, int c, {required bool zebra}) {
    final (String _, double w) = _columns[c];
    final bool isTotalCol = c == (isEn ? 2 : 3);
    return Container(
      width: w,
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      color: zebra ? _kZebra : Colors.white,
      alignment: Alignment.center,
      child: Text(
        _fmtAvg(v, isMat),
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: isTotalCol ? 11 : 10,
          fontWeight: isTotalCol ? FontWeight.w900 : FontWeight.w600,
          color: v == null
              ? const Color(0xFF94A3B8)
              : _avgColor(v, isMat, isEn: isEn),
        ),
      ),
    );
  }

  /// Cellule « Appréciation » / « Remark » (jamais sommée).
  Widget _appreciationCell(_AnnualRow row, {required bool zebra}) {
    final (String _, double w) = _columns[_columns.length - 1];
    return Container(
      width: w,
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      color: zebra ? _kZebra : Colors.white,
      alignment: Alignment.center,
      child: Text(
        (isMat || isEn) ? row.appreciation : _annualAppreciation(row.moyenneAnnuelle),
        textAlign: TextAlign.center,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
            fontSize: 9,
            fontWeight: FontWeight.w800,
            color: Color(0xFF0F172A)),
      ),
    );
  }

  /// Moyenne de la classe d'une colonne numérique.
  double? _colAvg(int c) {
    final List<double> vals = rows
        .map((_AnnualRow r) => _val(r, c))
        .whereType<double>()
        .toList();
    if (vals.isEmpty) return null;
    return vals.reduce((double a, double b) => a + b) / vals.length;
  }

  @override
  Widget build(BuildContext context) {
    final double totalW = _nameW + _columns.fold<double>(0, (double a, (String, double) c) => a + c.$2);
    return SizedBox(
      width: totalW,
      child: Table(
        border: TableBorder.all(color: _kBorder, width: 0.7),
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        columnWidths: <int, TableColumnWidth>{
          0: const FixedColumnWidth(_nameW),
          for (int i = 0; i < _columns.length; i++)
            1 + i: FixedColumnWidth(_columns[i].$2),
        },
        children: <TableRow>[
          // ── Bandeau NAVY (libellés uppercase blancs) ──
          TableRow(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: <Color>[HelmPalette.navy900, HelmPalette.navy800],
              ),
            ),
            children: <Widget>[
              _bandCell('Nom et prénom', _nameW, left: true),
              for (final (String, double) c in _columns) _bandCell(c.$1, c.$2),
            ],
          ),
          // ── Lignes zébrées élèves ──
          for (int i = 0; i < rows.length; i++)
            TableRow(
              children: <Widget>[
                Container(
                  width: _nameW,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  color: i % 2 == 1 ? _kZebra : Colors.white,
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          rows[i].studentName,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF0F172A)),
                        ),
                      ),
                      if (onSendWhatsApp != null)
                        GestureDetector(
                          onTap: () => onSendWhatsApp!(rows[i].studentId),
                          child: Container(
                            width: 22,
                            height: 22,
                            decoration: const BoxDecoration(
                              color: Color(0xFF25D366),
                              shape: BoxShape.circle,
                            ),
                            child: Center(
                              // ⭐ 2026-12-13 (EXAMS-C) — logo WhatsApp OFFICIEL.
                              child: OfficialIcons.whatsapp(size: 12, fill: Colors.white),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                for (int c = 0; c < _columns.length; c++)
                  (isEn ? c == 3 : c == 4)
                      ? _appreciationCell(rows[i], zebra: i % 2 == 1)
                      : _td(_val(rows[i], c), c, zebra: i % 2 == 1),
              ],
            ),
          // ── Ligne de TOTAUX — « Moyenne de la classe » ──
          TableRow(
            decoration: const BoxDecoration(color: _kTotalsBg),
            children: <Widget>[
              Container(
                width: _nameW,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                alignment: Alignment.centerLeft,
                child: Text(
                  isEn ? 'CLASS AVERAGE' : 'MOYENNE DE LA CLASSE',
                  style: const TextStyle(
                      fontSize: 8,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.6,
                      color: HelmPalette.navy900),
                ),
              ),
              for (int c = 0; c < _columns.length; c++)
                Builder(builder: (BuildContext _) {
                  final bool isAppreciation = isEn ? c == 3 : c == 4;
                  final (String _, double w) = _columns[c];
                  if (isAppreciation) {
                    return SizedBox(width: w);
                  }
                  final double? avg = _colAvg(c);
                  return Container(
                    width: w,
                    height: 30,
                    alignment: Alignment.center,
                    child: Text(
                      _fmtAvg(avg, isMat),
                      style: TextStyle(
                        fontSize: c == (isEn ? 2 : 3) ? 11 : 10,
                        fontWeight: FontWeight.w900,
                        color: avg == null
                            ? const Color(0xFF94A3B8)
                            : _avgColor(avg, isMat, isEn: isEn),
                      ),
                    ),
                  );
                }),
            ],
          ),
        ],
      ),
    );
  }
}

/// Carte élève de la vue par matière (trimestriel & annuel) —
/// table matière + actions PDF / WhatsApp / Cloud (miroir web).
class _VmStudentCard extends StatelessWidget {
  const _VmStudentCard({
    required this.student,
    required this.isAnnual,
    required this.parent,
  });

  final _VmStudent student;
  final bool isAnnual;
  final _ExamsMoyennesViewState parent;

  @override
  Widget build(BuildContext context) {
    final bool busy = parent._generatingPdf == student.id;
    final bool waBusy =
        parent._waBusy == '${student.id}' || parent._waBusy == '${student.id}_c';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // En-tête : nom + rang + moyenne générale
          Container(
            padding: const EdgeInsets.all(12),
            color: const Color(0xFFF8FAFC),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        student.studentName,
                        style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite900),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Rang : ${student.classRank > 0 ? student.classRank : '—'}'
                        ' · Moyenne ${isAnnual ? 'annuelle' : 'générale'} : '
                        '${_fmtAvg(student.generalAverage, parent._isMat)}',
                        style: const TextStyle(
                            fontSize: 10, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    _fmtAvg(student.generalAverage, parent._isMat),
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                        color: _avgColor(student.generalAverage, parent._isMat)),
                  ),
                ),
              ],
            ),
          ),
          // Table par matière
          ZoomableTable(
            child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: _VmSubjectTable(
              student: student,
              subjects: parent._vmSubjects,
              isAnnual: isAnnual,
              isMat: parent._isMat,
              isEn: parent._isEn,
            ),
          ),
          ),
          // Actions (miroir web — cachées pour l'enseignant) : ⭐ 2026-12-13
          // (EXAMS-C) un bouton APERÇU (visualiseur PDF central) précède
          // l'envoi — « on voit le bulletin avant de pouvoir envoyer » ; le
          // logo WhatsApp est l'icône OFFICIELLE.
          if (!parent._isTeacher)
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: _VmActionButton(
                      label: 'Aperçu',
                      icon: Icons.visibility_outlined,
                      bg: const Color(0xFFF8FAFC),
                      fg: HelmPalette.navySite,
                      busy: busy,
                      onTap: () => parent._previewPdf(student),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _VmActionButton(
                      label: 'WhatsApp',
                      // ⭐ 2026-12-13 (EXAMS-C) — logo WhatsApp OFFICIEL
                      //    (miroir web OfficialIcons.tsx) ; plus aucune bulle
                      //    générique.
                      iconWidget: OfficialIcons.whatsapp(size: 13),
                      bg: const Color(0xFFECFDF5),
                      fg: const Color(0xFF047857),
                      busy: waBusy && parent._waBusy == '${student.id}',
                      onTap: () => parent._sendWhatsApp(student, cloud: false),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _VmActionButton(
                      label: 'Cloud (API)',
                      icon: Icons.cloud_upload_outlined,
                      bg: const Color(0xFFF0F9FF),
                      fg: const Color(0xFF0369A1),
                      busy: waBusy && parent._waBusy == '${student.id}_c',
                      onTap: () => parent._sendWhatsApp(student, cloud: true),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _VmActionButton(
                      label: busy ? 'Génération…' : 'Générer PDF',
                      icon: Icons.print_outlined,
                      bg: const Color(0xFF1D4ED8),
                      fg: Colors.white,
                      busy: busy,
                      onTap: () => parent._generatePdf(student),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Table matières d'un élève (vue par matière) — colonnes web exactes.
class _VmSubjectTable extends StatelessWidget {
  const _VmSubjectTable({
    required this.student,
    required this.subjects,
    required this.isAnnual,
    required this.isMat,
    this.isEn = false,
  });

  final _VmStudent student;
  final List<Map<String, dynamic>> subjects;
  final bool isAnnual;
  final bool isMat;

  /// ⭐ Piste anglophone — First CA | Second CA | Exam | Total /100 | Remark
  ///    (miroir Report Book web ; pas de Moy. EM ni de colonne EP).
  final bool isEn;

  Widget _th(String label, {double w = 90}) => Container(
        width: w,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
        decoration: const BoxDecoration(
          border: Border(
            right: BorderSide(color: Colors.black26),
            bottom: BorderSide(color: Colors.black26),
          ),
        ),
        child: Text(
          label.toUpperCase(),
          textAlign: TextAlign.center,
          style: const TextStyle(
              fontSize: 7.5,
              fontWeight: FontWeight.w900,
              color: Color(0xFF0F172A)),
        ),
      );

  Widget _cell(double? v, {double w = 90, bool big = false, String? text}) =>
      Container(
        width: w,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        decoration: const BoxDecoration(
          border: Border(
            right: BorderSide(color: Colors.black26),
            bottom: BorderSide(color: Color(0xFFE2E8F0)),
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          text ?? _fmtAvg(v, isMat),
          style: TextStyle(
            fontSize: big ? 11.5 : 10,
            fontWeight: FontWeight.w900,
            color: _avgColor(v, isMat, isEn: isEn),
          ),
        ),
      );

  /// ⭐ Santé & Sport — cellule « INAPTE » (élève inapte en EPS) : rouge
  ///    gras (crimson600) à la place de la moyenne.
  Widget _inapteCell(double w, {bool big = false}) => Container(
        width: w,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        decoration: const BoxDecoration(
          border: Border(
            right: BorderSide(color: Colors.black26),
            bottom: BorderSide(color: Color(0xFFE2E8F0)),
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          'INAPTE',
          style: TextStyle(
            fontSize: big ? 11.5 : 10,
            fontWeight: FontWeight.w900,
            color: HelmPalette.crimson600,
          ),
        ),
      );

  /// Largeurs des colonnes de données (miroir des branches isEn/isAnnual
  /// du rendu) — utilisées pour rendre les cellules « INAPTE » d'un élève
  /// inapte en EPS sans dupliquer les branches.
  List<(double, bool)> get _dataCols => isEn && isAnnual
      ? const <(double, bool)>[(100, false), (100, false), (95, true)]
      : isEn
          ? const <(double, bool)>[
              (100, false), (100, false), (100, false), (90, true)
            ]
          : isAnnual
              ? const <(double, bool)>[
                  (100, false), (100, false), (90, false), (95, true)
                ]
              : const <(double, bool)>[
                  (100, false), (100, false), (90, false), (100, false), (90, true)
                ];

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(children: <Widget>[
          _th('Matière', w: 140),
          if (isEn && isAnnual) ...<Widget>[
            _th('First + Second CA (year)', w: 100),
            _th('Exam (year)', w: 100),
            _th('Annual Total /100', w: 95),
          ] else if (isEn) ...<Widget>[
            _th('First CA', w: 100),
            _th('Second CA', w: 100),
            _th('Exam', w: 100),
            _th('Total /100', w: 90),
          ] else if (isAnnual) ...<Widget>[
            _th('Éval. mens. (année)', w: 100),
            _th('Éval. cert. (année)', w: 100),
            _th('Éval. de passage', w: 90),
            _th('Moyenne annuelle', w: 95, ),
          ] else ...<Widget>[
            _th('Éval. mensuelle 1', w: 100),
            _th('Éval. mensuelle 2', w: 100),
            _th('Moy. EM'),
            _th('Éval. certificative', w: 100),
            _th('Moyenne'),
          ],
          _th(isEn ? 'Remark' : 'Appréciation', w: 120),
        ]),
        for (final Map<String, dynamic> s in subjects)
          Builder(builder: (BuildContext ctx) {
            final _VmSubject? sc = student.subjectScores['${s['id']}'];
            // ⭐ Santé & Sport : EPS d'un élève INAPTE — « INAPTE » rouge gras
            //    au lieu des moyennes, appréciation « INAPTE ».
            final bool epsInapte = isSportInapte(student.sportAptitude) &&
                isEpsSubject(
                    code: s['code'] as String?,
                    name: '${s['name']}',
                    abbreviation: s['abbr'] as String?);
            return Row(children: <Widget>[
              Container(
                width: 140,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: const BoxDecoration(
                  border: Border(
                    right: BorderSide(color: Colors.black26),
                    bottom: BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                ),
                child: Text(
                  '${s['name']}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0F172A)),
                ),
              ),
              if (epsInapte)
                for (final (double, bool) c in _dataCols)
                  _inapteCell(c.$1, big: c.$2)
              else if (isEn && isAnnual) ...<Widget>[
                _cell(sc?.emAnnuel, w: 100),
                _cell(sc?.ecAnnuel, w: 100),
                _cell(sc?.moyenne, w: 95, big: true),
              ] else if (isEn) ...<Widget>[
                _cell(sc?.em1, w: 100),
                _cell(sc?.em2, w: 100),
                _cell(sc?.ec, w: 100),
                _cell(sc?.moyenne, w: 90, big: true),
              ] else if (isAnnual) ...<Widget>[
                _cell(sc?.emAnnuel, w: 100),
                _cell(sc?.ecAnnuel, w: 100),
                _cell(sc?.ep, w: 90),
                _cell(sc?.moyenne, w: 95, big: true),
              ] else ...<Widget>[
                _cell(sc?.em1, w: 100),
                _cell(sc?.em2, w: 100),
                _cell((sc?.em1 != null && sc?.em2 != null)
                    ? (sc!.em1! + sc.em2!) / 2
                    : (sc?.em1 ?? sc?.em2)),
                _cell(sc?.ec, w: 100),
                _cell(sc?.moyenne, w: 90, big: true),
              ],
              Container(
                width: 120,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                decoration: const BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  epsInapte ? 'INAPTE' : (sc?.appreciation ?? '—'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 9,
                      fontWeight: epsInapte ? FontWeight.w900 : FontWeight.w700,
                      color: epsInapte
                          ? HelmPalette.crimson600
                          : const Color(0xFF334155)),
                ),
              ),
            ]);
          }),
      ],
    );
  }
}

/// Bouton d'action de la carte élève (vue par matière).
/// ⭐ 2026-12-13 (EXAMS-C) — [iconWidget] permet de rendre une icône
/// personnalisée (ex. logo WhatsApp officiel) à la place de l'IconData.
class _VmActionButton extends StatelessWidget {
  const _VmActionButton({
    required this.label,
    this.icon,
    required this.bg,
    required this.fg,
    required this.onTap,
    this.busy = false,
    this.iconWidget,
  });

  final String label;
  final IconData? icon;
  final Widget? iconWidget;
  final Color bg;
  final Color fg;
  final VoidCallback onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: busy ? null : onTap,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              if (busy)
                SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                      strokeWidth: 1.6, color: fg),
                )
              else if (iconWidget != null)
                iconWidget!
              else if (icon != null)
                Icon(icon, size: 13, color: fg),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 9.5, fontWeight: FontWeight.w800, color: fg),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
