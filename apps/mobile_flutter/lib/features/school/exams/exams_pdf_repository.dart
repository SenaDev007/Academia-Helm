import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'exams_repository.dart';
import 'eps_subject.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository PDF du module Examens — Procès-verbal & Statistiques.
//
// Réplique EXACTE de l'agrégation du ProcVerbalWorkspace web
// (apps/web-app/src/components/exams/ProcVerbalWorkspace.tsx L150-385) :
//   • évaluations VALIDATED filtrées par classe + mode (évaluation /
//     trimestriel / annuel) + type d'évaluation ;
//   • grilles de notes chargées en parallèle (genre inclus — absent du
//     modèle GradeRow partagé) ;
//   • notes par matière (moyenne FR, somme FCA+SCA+EXAM pour la filière
//     anglophone), moyennes générales pondérées, rangs ex-aequo, top/bottom 3 ;
//   • payload posté au backend qui rend le PDF A4 PAYSAGE (en-tête officiel
//     République du Bénin) :
//       POST /institutional-exams/pv-stats-promotion/proces-verbal
//       POST /institutional-exams/pv-stats-promotion/statistiques
//     (miroir exact des clés attendues par pv-stats-promotion-pdf.service.ts) ;
//   • binaire PDF → fichier temporaire → feuille de partage système.
//
// Ce fichier N'IMPORT AUCUNE MODIFICATION de exams_repository.dart /
// exams_shared.dart : il les consomme tels quels.
// ═══════════════════════════════════════════════════════════════════════════

/// Formate un score (2 décimales max, entier sans décimales, « — » si nul).
String formatScore(num? v) {
  if (v == null) return '—';
  if (v % 1 == 0) return v.toInt().toString();
  return v.toStringAsFixed(2);
}

/// Note d'un élève enrichie du genre — grille renvoyée par
/// GET /institutional-exams/grades/evaluation/:id (backend getGradingSheet :
/// studentId, studentName, matricule, gender, score, isAbsent).
class PdfGradeRow {
  final String studentId;
  final String studentName;
  final String? matricule;
  final String? gender; // 'M' | 'F' | null
  final num? score;
  final bool isAbsent;
  /// ⭐ 2026-12-29 — Santé & Sport : aptitude sportive ('APTE'|'INAPTE'|null)
  /// — l'EPS des élèves INAPTE est exclue des agrégats PV/statistiques.
  final String? sportAptitude;

  const PdfGradeRow({
    required this.studentId,
    required this.studentName,
    this.matricule,
    this.gender,
    this.score,
    this.isAbsent = false,
    this.sportAptitude,
  });

  factory PdfGradeRow.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> student =
        json['student'] is Map<String, dynamic> ? json['student'] as Map<String, dynamic> : const <String, dynamic>{};
    return PdfGradeRow(
      studentId: _str(student['id'] ?? json['studentId'] ?? json['id']) ?? '',
      studentName: _str(student['fullName'] ?? student['name'] ?? json['studentName'] ?? json['fullName']) ?? 'Élève',
      matricule: _str(student['matricule'] ?? json['matricule']),
      gender: normalizeGender(student['gender'] ?? json['gender']),
      score: json['score'] == null ? null : _num(json['score']),
      isAbsent: json['isAbsent'] == true,
      sportAptitude: _str(json['sportAptitude'] ?? student['sportAptitude']),
    );
  }

  /// Normalise le genre backend ('M'/'MALE'/'H'…, 'F'/'FEMALE'…) → 'M'|'F'.
  static String? normalizeGender(dynamic v) {
    if (v == null) return null;
    final String g = v.toString().trim().toUpperCase();
    if (g.isEmpty) return null;
    if (g == 'M' || g == 'MALE' || g == 'H' || g == 'HOMME' || g == 'BOY') return 'M';
    if (g == 'F' || g == 'FEMALE' || g == 'FILLE' || g == 'GIRL') return 'F';
    return null;
  }
}

/// Matière du PV / des statistiques — miroir de `PVSubject` du service PDF
/// backend (abbreviation/code à null comme le web mobile-naïf, l'abréviation
/// officielle est recalculée côté backend).
class PvSubjectInfo {
  final String id;
  final String name;
  final String? abbreviation;
  final String? code;
  final num coefficient;

  const PvSubjectInfo({
    required this.id,
    required this.name,
    this.abbreviation,
    this.code,
    required this.coefficient,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'abbreviation': abbreviation,
        'code': code,
        'coefficient': coefficient,
      };
}

/// Ligne élève du PV — miroir de `PVStudentRow` backend
/// (subjectScores: subjectId → note | null, total, totalCoef, moyenne, rang).
class PvStudentRow {
  final String id;
  final String matricule;
  final String name;
  final String? gender;
  final Map<String, num?> subjectScores;
  num total = 0;
  num totalCoef = 0;
  num? moyenne;
  int rang = 0;

  PvStudentRow({
    required this.id,
    required this.matricule,
    required this.name,
    this.gender,
    required this.subjectScores,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'matricule': matricule,
        'name': name,
        'gender': gender,
        'subjectScores': subjectScores,
        'total': total,
        'totalCoef': totalCoef,
        'moyenne': moyenne,
        'rang': rang,
      };
}

/// Résultat de l'agrégation procès-verbal (élèves triés par rang asc).
class PvAggregation {
  final List<PvSubjectInfo> subjects;
  final List<PvStudentRow> students;
  final bool isEN;
  final num? classAverage;

  const PvAggregation({
    required this.subjects,
    required this.students,
    required this.isEN,
    required this.classAverage,
  });

  /// 3 premiers — rang asc (miroir web top3).
  List<PvStudentRow> get top3 => students.length <= 3
      ? List<PvStudentRow>.from(students)
      : students.sublist(0, 3);

  /// 3 derniers — rang desc (miroir web bottom3).
  List<PvStudentRow> get bottom3 {
    final List<PvStudentRow> desc = students.reversed.toList();
    return desc.length <= 3 ? desc : desc.sublist(0, 3);
  }
}

/// Résultat de l'agrégation statistiques — miroir des tables
/// successRateRows / intervalRows / bestRows du service PDF backend.
class StatsAggregation {
  final List<PvSubjectInfo> subjects;
  final List<Map<String, dynamic>> successRateRows;
  final List<Map<String, dynamic>> intervalRows;
  final List<Map<String, dynamic>> bestRows;
  final bool isEN;
  final int studentsCount;

  const StatsAggregation({
    required this.subjects,
    required this.successRateRows,
    required this.intervalRows,
    required this.bestRows,
    required this.isEN,
    required this.studentsCount,
  });
}

/// Accumulateur FR (somme/nombre de notes non absentes par élève×matière).
class _ScoreAcc {
  num sum = 0;
  int count = 0;
  String? gender;
  String name = '';
  String matricule = '';

  num get average => count > 0 ? sum / count : 0;
}

/// Accumulateur EN — composantes FCA/SCA/EXAM par élève×matière
/// (miroir enAccumMap du web : matière = fca + sca + exam sur /100).
class _EnComponents {
  num? fca;
  num? sca;
  num? exam;

  bool get allNull => fca == null && sca == null && exam == null;
  num get total => (fca ?? 0) + (sca ?? 0) + (exam ?? 0);
}

/// Accumulateur pondéré pour la moyenne générale d'un élève (stats moyennes).
class _WeightedAcc {
  final String name;
  final String matricule;
  final String? gender;
  final List<num> scores = <num>[];
  final List<num> coefs = <num>[];

  _WeightedAcc({required this.name, required this.matricule, this.gender});

  num? get moyenne {
    num total = 0;
    num totalCoef = 0;
    for (int i = 0; i < scores.length; i++) {
      total += scores[i] * coefs[i];
      totalCoef += coefs[i];
    }
    return totalCoef > 0 ? total / totalCoef : null;
  }
}

// ─── Repository ──────────────────────────────────────────────────────────────

class ExamsPdfRepository {
  ExamsPdfRepository(this._dio);

  final Dio _dio;

  static const String _pvPath = '/institutional-exams/pv-stats-promotion/proces-verbal';
  static const String _statsPath = '/institutional-exams/pv-stats-promotion/statistiques';

  // ── Filtrage des évaluations (miroir ProcVerbalWorkspace.loadPV) ──────────
  //
  //   • « evaluation »  → classe + période + type d'évaluation (1 évaluation)
  //   • « trimestriel » → classe + période (tous les types du trimestre)
  //   • « annuel »       → classe uniquement (les 3 trimestres regroupés)
  static List<ExamEvaluation> filterEvaluations(
    List<ExamEvaluation> evals, {
    String? classId,
    required String mode,
    String? periodId,
    String? evaluationTypeId,
  }) {
    return evals.where((ExamEvaluation ev) {
      if (classId != null && classId.isNotEmpty && ev.classId != classId) return false;
      if (mode == 'annuel') return true;
      if (periodId == null || periodId.isEmpty || ev.periodId != periodId) return false;
      if (mode == 'evaluation' &&
          evaluationTypeId != null &&
          evaluationTypeId.isNotEmpty &&
          ev.evaluationTypeId != evaluationTypeId) {
        return false;
      }
      return true;
    }).toList();
  }

  /// Types d'évaluation dérivés des évaluations VALIDATED (id → nom), triés
  /// par nom — miroir du sélecteur web (défaut = premier).
  static List<Map<String, dynamic>> evaluationTypeOptions(List<ExamEvaluation> evals) {
    final Map<String, String> names = <String, String>{};
    for (final ExamEvaluation ev in evals) {
      final String? id = ev.evaluationTypeId;
      if (id == null || id.isEmpty || names.containsKey(id)) continue;
      names[id] = ev.evaluationTypeName ?? ev.evaluationTypeCode ?? 'Type';
    }
    final List<Map<String, dynamic>> out = names.entries
        .map((MapEntry<String, String> e) => <String, dynamic>{'id': e.key, 'name': e.value})
        .toList()
      ..sort((Map<String, dynamic> a, Map<String, dynamic> b) =>
          (a['name'] as String).compareTo(b['name'] as String));
    return out;
  }

  /// Détection filière anglophone : premier code FCA/FIRST_CA, SCA/SECOND_CA
  /// ou EXAM/EXAMINATION trouvé dans les évaluations filtrées.
  static bool detectAnglophone(List<ExamEvaluation> evals) {
    for (final ExamEvaluation ev in evals) {
      if (_enComponentForCode(ev.evaluationTypeCode) != null) return true;
    }
    return false;
  }

  /// Code de type d'évaluation → composante EN (miroir enComponentForCode web).
  static String? _enComponentForCode(String? code) {
    if (code == null) return null;
    switch (code.trim().toUpperCase()) {
      case 'FCA':
      case 'FIRST_CA':
        return 'fca';
      case 'SCA':
      case 'SECOND_CA':
        return 'sca';
      case 'EXAM':
      case 'EXAMINATION':
        return 'exam';
      default:
        return null;
    }
  }

  /// Appréciation officielle — seuils web (≥16 Très Bien, ≥14 Bien,
  /// ≥12 Assez Bien, ≥10 Passable, sinon Insuffisant) ; échelle /100 en EN
  /// avec la grille EN du web (EN_APPRECIATION_TIERS bulletins/page.tsx :
  /// ≥90 Outstanding, ≥80 Very Good, ≥70 Good, ≥60 Fair, ≥50 Pass,
  /// ≥40 Weak, sinon Very Weak).
  static String appreciationFor(num score, bool isEN) {
    if (isEN) {
      return score >= 90
          ? 'Outstanding'
          : score >= 80
              ? 'Very Good'
              : score >= 70
                  ? 'Good'
                  : score >= 60
                      ? 'Fair'
                      : score >= 50
                          ? 'Pass'
                          : score >= 40
                              ? 'Weak'
                              : 'Very Weak';
    }
    return score >= 16
        ? 'Très Bien'
        : score >= 14
            ? 'Bien'
            : score >= 12
                ? 'Assez Bien'
                : score >= 10
                    ? 'Passable'
                    : 'Insuffisant';
  }

  // ── Grilles de notes enrichies (avec genre) ───────────────────────────────
  Future<List<PdfGradeRow>> gradesDetailed(String evaluationId) async {
    try {
      final Response<dynamic> res =
          await _dio.get<dynamic>('/institutional-exams/grades/evaluation/$evaluationId');
      final dynamic data = res.data;
      final List<Map<String, dynamic>> rows =
          _asMapList(data is Map<String, dynamic> ? data['grades'] ?? data : data);
      return rows.map(PdfGradeRow.fromJson).toList();
    } catch (_) {
      return const <PdfGradeRow>[];
    }
  }

  Future<void> _loadSheetInto(
    ExamEvaluation ev,
    Map<String, List<PdfGradeRow>> sheets,
  ) async {
    sheets[ev.id] = await gradesDetailed(ev.id);
  }

  /// Matières uniques construites dans l'ordre des évaluations filtrées
  /// (subjectId null → skip ; coefficient = ev.coefficient > 0 ? coef : 1).
  List<PvSubjectInfo> _buildSubjects(List<ExamEvaluation> filtered) {
    final List<PvSubjectInfo> subjects = <PvSubjectInfo>[];
    final Set<String> seen = <String>{};
    for (final ExamEvaluation ev in filtered) {
      final String? sid = ev.subjectId;
      if (sid == null || sid.isEmpty || seen.contains(sid)) continue;
      seen.add(sid);
      subjects.add(PvSubjectInfo(
        id: sid,
        name: ev.subjectName ?? 'Matière',
        abbreviation: null,
        code: null,
        coefficient: ev.coefficient > 0 ? ev.coefficient : 1,
      ));
    }
    return subjects;
  }

  // ── Agrégation PROCÈS-VERBAL (miroir ProcVerbalWorkspace L150-385) ────────
  Future<PvAggregation?> aggregateProcVerbal({
    required List<ExamEvaluation> evals,
    required String mode,
  }) async {
    final List<ExamEvaluation> filtered = evals
        .where((ExamEvaluation ev) => ev.subjectId != null && ev.subjectId!.isNotEmpty)
        .toList();
    if (filtered.isEmpty) return null;
    final bool isEN = detectAnglophone(filtered);
    final List<PvSubjectInfo> subjects = _buildSubjects(filtered);

    // Grilles de notes en parallèle (Future.wait — miroir getGradingSheetsBatch).
    final Map<String, List<PdfGradeRow>> sheets = <String, List<PdfGradeRow>>{};
    await Future.wait(<Future<void>>[
      for (final ExamEvaluation ev in filtered) _loadSheetInto(ev, sheets),
    ]);

    // Accumulation par élève × matière.
    final Map<String, PvStudentRow> students = <String, PvStudentRow>{};
    final Map<String, Map<String, _ScoreAcc>> accum = <String, Map<String, _ScoreAcc>>{};
    final Map<String, Map<String, _EnComponents>> enAccum = <String, Map<String, _EnComponents>>{};

    // ⭐ 2026-12-29 — Santé & Sport : matières EPS présentes dans la
    //    sélection → les élèves INAPTE en ont une note traitée comme nulle
    //    (EPS exclue de leurs totaux/moyennes/rangs — pattern isAbsent).
    final Set<String> epsSubjectIds = <String>{
      for (final ExamEvaluation ev in filtered)
        if (isEpsSubject(
          code: ev.subjectCode,
          name: ev.subjectName,
          abbreviation: ev.subjectAbbreviation,
        ))
          ev.subjectId!,
    };

    for (final ExamEvaluation ev in filtered) {
      final String sid = ev.subjectId!;
      for (final PdfGradeRow g in sheets[ev.id] ?? const <PdfGradeRow>[]) {
        if (g.studentId.isEmpty) continue;
        final PvStudentRow st = students.putIfAbsent(
          g.studentId,
          () => PvStudentRow(
            id: g.studentId,
            matricule: g.matricule ?? '',
            name: g.studentName,
            gender: g.gender,
            subjectScores: <String, num?>{},
          ),
        );
        accum.putIfAbsent(g.studentId, () => <String, _ScoreAcc>{});
        enAccum.putIfAbsent(g.studentId, () => <String, _EnComponents>{});
        final bool epsInapte =
            epsSubjectIds.contains(sid) && isSportInapte(g.sportAptitude);
        final num? score = (g.isAbsent || epsInapte) ? null : g.score;
        if (mode == 'evaluation') {
          // 1 seule évaluation → note telle quelle (absent → null).
          st.subjectScores[sid] = score;
        } else if (isEN) {
          // Filière EN : composantes FCA/SCA/EXAM accumulées séparément.
          final String? comp = _enComponentForCode(ev.evaluationTypeCode);
          final Map<String, _EnComponents> per = enAccum[g.studentId]!;
          final _EnComponents c = per.putIfAbsent(sid, () => _EnComponents());
          if (comp == 'fca' && score != null && c.fca == null) c.fca = score;
          if (comp == 'sca' && score != null && c.sca == null) c.sca = score;
          if (comp == 'exam' && score != null && c.exam == null) c.exam = score;
        } else {
          // FR trimestriel/annuel : accumulation somme/nombre (absent ignoré).
          final Map<String, _ScoreAcc> per = accum[g.studentId]!;
          final _ScoreAcc acc = per.putIfAbsent(sid, () => _ScoreAcc());
          if (score != null) {
            acc.sum += score;
            acc.count += 1;
          }
        }
      }
    }

    // Finalisation des notes par matière (miroir web).
    if (mode != 'evaluation') {
      for (final PvStudentRow st in students.values) {
        if (isEN) {
          final Map<String, _EnComponents> per =
              enAccum[st.id] ?? const <String, _EnComponents>{};
          per.forEach((String sid, _EnComponents c) {
            st.subjectScores[sid] = c.allNull ? null : c.total;
          });
        } else {
          final Map<String, _ScoreAcc> per =
              accum[st.id] ?? const <String, _ScoreAcc>{};
          per.forEach((String sid, _ScoreAcc acc) {
            st.subjectScores[sid] = acc.count > 0 ? acc.sum / acc.count : null;
          });
        }
      }
    }

    // Totaux + moyenne générale (FR : pondérée par coefficients ; EN : moyenne
    // des totaux /100 — miroir web 2026-10-06).
    for (final PvStudentRow st in students.values) {
      num total = 0;
      num totalCoef = 0;
      int valid = 0;
      for (final PvSubjectInfo subj in subjects) {
        final num? sc = st.subjectScores[subj.id];
        if (sc == null) continue;
        if (isEN) {
          total += sc;
          valid += 1;
        } else {
          total += sc * subj.coefficient;
          totalCoef += subj.coefficient;
          valid += 1;
        }
      }
      st.total = total;
      st.totalCoef = isEN ? valid : totalCoef;
      st.moyenne = isEN
          ? (valid > 0 ? total / valid : null)
          : (totalCoef > 0 ? total / totalCoef : null);
    }

    // Rangs — tri moyenne desc, ex-aequo même rang (miroir web).
    final List<PvStudentRow> ranked = students.values.toList()
      ..sort((PvStudentRow a, PvStudentRow b) =>
          (b.moyenne ?? -1).compareTo(a.moyenne ?? -1));
    int lastRank = 0;
    num? lastVal;
    for (int i = 0; i < ranked.length; i++) {
      final PvStudentRow st = ranked[i];
      final int r = (i > 0 && st.moyenne == lastVal) ? lastRank : i + 1;
      lastRank = r;
      lastVal = st.moyenne;
      st.rang = r;
    }

    // Moyenne de classe (moyenne des moyennes valides).
    final List<PvStudentRow> withAvg =
        ranked.where((PvStudentRow s) => s.moyenne != null).toList();
    final num? classAverage = withAvg.isEmpty
        ? null
        : withAvg.fold<num>(0, (num a, PvStudentRow s) => a + s.moyenne!) / withAvg.length;

    return PvAggregation(
      subjects: subjects,
      students: ranked,
      isEN: isEN,
      classAverage: classAverage,
    );
  }

  // ── Agrégation STATISTIQUES (miroir StatsWorkspace) ───────────────────────
  Future<StatsAggregation?> aggregateStats({
    required List<ExamEvaluation> evals,
    required String mainTab, // 'notes' | 'moyennes'
    required String className,
    int topN = 10,
  }) async {
    final List<ExamEvaluation> filtered = evals
        .where((ExamEvaluation ev) => ev.subjectId != null && ev.subjectId!.isNotEmpty)
        .toList();
    if (filtered.isEmpty) return null;
    final bool isEN = detectAnglophone(filtered);
    final num threshold = isEN ? 50 : 10;
    final List<PvSubjectInfo> subjects = _buildSubjects(filtered);

    final Map<String, List<PdfGradeRow>> sheets = <String, List<PdfGradeRow>>{};
    await Future.wait(<Future<void>>[
      for (final ExamEvaluation ev in filtered) _loadSheetInto(ev, sheets),
    ]);

    // Notes regroupées par matière (toutes les évaluations de la matière).
    // ⭐ 2026-12-29 — Santé & Sport : notes EPS des élèves INAPTE écartées
    //    dès le regroupement (aucune statistique PV ne les compte).
    final Set<String> epsSubjectIds = <String>{
      for (final ExamEvaluation ev in filtered)
        if (isEpsSubject(
          code: ev.subjectCode,
          name: ev.subjectName,
          abbreviation: ev.subjectAbbreviation,
        ))
          ev.subjectId!,
    };
    final Map<String, List<PdfGradeRow>> bySubject = <String, List<PdfGradeRow>>{};
    for (final ExamEvaluation ev in filtered) {
      final String sid = ev.subjectId!;
      final Iterable<PdfGradeRow> rows = (sheets[ev.id] ?? const <PdfGradeRow>[])
          .where((PdfGradeRow g) =>
              !(epsSubjectIds.contains(sid) && isSportInapte(g.sportAptitude)));
      bySubject.putIfAbsent(sid, () => <PdfGradeRow>[]).addAll(rows);
    }

    // Élèves distincts avec au moins une note valide (effectif global).
    final Set<String> notedStudentIds = <String>{};
    bySubject.forEach((String _, List<PdfGradeRow> rows) {
      for (final PdfGradeRow g in rows) {
        if (!g.isAbsent && g.score != null) notedStudentIds.add(g.studentId);
      }
    });

    final List<Map<String, dynamic>> successRateRows = <Map<String, dynamic>>[];
    final List<Map<String, dynamic>> intervalRows = <Map<String, dynamic>>[];
    final List<Map<String, dynamic>> bestRows = <Map<String, dynamic>>[];

    if (mainTab == 'notes') {
      // ── Statistiques des NOTES : 1 ligne par matière, moyennes par élève
      //    (1 entrée = 1 élève, pas 1 note — miroir subjectStudentAverages).
      for (final PvSubjectInfo subj in subjects) {
        final Map<String, _ScoreAcc> per =
            _perStudentAverages(bySubject[subj.id] ?? const <PdfGradeRow>[]);
        final List<({num average, String? gender})> entries =
            <({num average, String? gender})>[
          for (final _ScoreAcc e in per.values)
            if (e.count > 0) (average: e.average, gender: e.gender),
        ];
        successRateRows.add(_successRateRow(
          subjectName: subj.name,
          entries: entries,
          threshold: threshold,
        ));
        intervalRows.add(_intervalRow(
          subjectName: subj.name,
          values: <num>[for (final ({num average, String? gender}) e in entries) e.average],
          isEN: isEN,
        ));
      }
      // Meilleures notes : toutes les notes individuelles, triées desc.
      final List<_BestEntry> all = <_BestEntry>[];
      for (final PvSubjectInfo subj in subjects) {
        for (final PdfGradeRow g in bySubject[subj.id] ?? const <PdfGradeRow>[]) {
          if (g.isAbsent || g.score == null) continue;
          all.add(_BestEntry(
            matricule: g.matricule ?? '',
            name: g.studentName,
            score: g.score!,
          ));
        }
      }
      all.sort((a, b) => b.score.compareTo(a.score));
      for (final _BestEntry e in all.take(topN)) {
        bestRows.add(<String, dynamic>{
          'matricule': e.matricule,
          'name': e.name,
          'className': className,
          'score': e.score,
          'appreciation': appreciationFor(e.score, isEN),
        });
      }
    } else {
      // ── Statistiques des MOYENNES : moyenne pondérée par élève
      //    (Σ note×coef / Σ coef — miroir studentAverages web).
      final Map<String, _WeightedAcc> weighted = <String, _WeightedAcc>{};
      for (final PvSubjectInfo subj in subjects) {
        for (final PdfGradeRow g in bySubject[subj.id] ?? const <PdfGradeRow>[]) {
          if (g.isAbsent || g.score == null) continue;
          final _WeightedAcc w = weighted.putIfAbsent(
            g.studentId,
            () => _WeightedAcc(name: g.studentName, matricule: g.matricule ?? '', gender: g.gender),
          );
          w.scores.add(g.score!);
          w.coefs.add(subj.coefficient);
        }
      }
      final List<({num average, String? gender})> entries = <({num average, String? gender})>[
        for (final _WeightedAcc w in weighted.values)
          if (w.moyenne != null) (average: w.moyenne!, gender: w.gender),
      ];
      successRateRows.add(_successRateRow(
        subjectName: 'Moyenne générale',
        entries: entries,
        threshold: threshold,
      ));
      intervalRows.add(_intervalRow(
        subjectName: 'Moyenne générale',
        values: <num>[for (final _WeightedAcc w in weighted.values) if (w.moyenne != null) w.moyenne!],
        isEN: isEN,
      ));
      final List<_WeightedAcc> rankedAvg = weighted.values
          .where((_WeightedAcc w) => w.moyenne != null)
          .toList()
        ..sort((a, b) => (b.moyenne ?? -1).compareTo(a.moyenne ?? -1));
      for (final _WeightedAcc w in rankedAvg.take(topN)) {
        bestRows.add(<String, dynamic>{
          'matricule': w.matricule,
          'name': w.name,
          'className': className,
          'score': w.moyenne ?? 0,
          'appreciation': appreciationFor(w.moyenne ?? 0, isEN),
        });
      }
    }

    return StatsAggregation(
      subjects: subjects,
      successRateRows: successRateRows,
      intervalRows: intervalRows,
      bestRows: bestRows,
      isEN: isEN,
      studentsCount: notedStudentIds.length,
    );
  }

  /// Moyenne arithmétique par élève pour une liste de notes d'une matière.
  Map<String, _ScoreAcc> _perStudentAverages(List<PdfGradeRow> rows) {
    final Map<String, _ScoreAcc> per = <String, _ScoreAcc>{};
    for (final PdfGradeRow g in rows) {
      if (g.isAbsent || g.score == null) continue;
      final _ScoreAcc acc = per.putIfAbsent(g.studentId, () => _ScoreAcc());
      acc.sum += g.score!;
      acc.count += 1;
      acc.gender ??= g.gender;
      if (acc.name.isEmpty) acc.name = g.studentName;
      if (acc.matricule.isEmpty) acc.matricule = g.matricule ?? '';
    }
    return per;
  }

  /// Ligne « taux de réussite » — miroir EXACT des clés du service PDF backend
  /// (present/admitted/passRate/failRate avec {boys, girls, total}).
  /// Genre inconnu → compté chez les garçons dès qu'au moins un genre est
  /// connu ; si aucun genre connu → boys/girls à 0 (seul le total parle).
  Map<String, dynamic> _successRateRow({
    required String subjectName,
    required List<({num average, String? gender})> entries,
    required num threshold,
  }) {
    int boys = 0;
    int girls = 0;
    for (final ({num average, String? gender}) e in entries) {
      if (e.gender == 'M') boys += 1;
      if (e.gender == 'F') girls += 1;
    }
    final bool hasGender = boys + girls > 0;
    int admittedTotal = 0;
    int admittedBoys = 0;
    int admittedGirls = 0;
    for (final ({num average, String? gender}) e in entries) {
      if (e.average < threshold) continue;
      admittedTotal += 1;
      if (e.gender == 'M') admittedBoys += 1;
      if (e.gender == 'F') admittedGirls += 1;
    }
    if (hasGender) {
      final int unknown = entries.length - boys - girls;
      if (unknown > 0) {
        boys += unknown;
        admittedBoys += admittedTotal - admittedBoys - admittedGirls;
      }
    }
    num rate(int part, int whole) => whole > 0 ? (part / whole) * 100 : 0;
    final int total = entries.length;
    return <String, dynamic>{
      'subjectName': subjectName,
      'present': <String, dynamic>{'boys': boys, 'girls': girls, 'total': total},
      'admitted': <String, dynamic>{
        'boys': admittedBoys,
        'girls': admittedGirls,
        'total': admittedTotal,
      },
      'passRate': <String, dynamic>{
        'boys': rate(admittedBoys, boys),
        'girls': rate(admittedGirls, girls),
        'total': rate(admittedTotal, total),
      },
      'failRate': <String, dynamic>{
        'boys': rate(boys - admittedBoys, boys),
        'girls': rate(girls - admittedGirls, girls),
        'total': rate(total - admittedTotal, total),
      },
    };
  }

  /// Ligne « intervalle » — bornes [0,4[, [4,8[, [8,10[, [10,12[, [12,14[,
  /// [14,16[, [16,20] (×5 en filière EN, notes sur /100).
  Map<String, dynamic> _intervalRow({
    required String subjectName,
    required List<num> values,
    required bool isEN,
  }) {
    final List<num> edges =
        isEN ? <num>[0, 20, 40, 50, 60, 70, 80, 100] : <num>[0, 4, 8, 10, 12, 14, 16, 20];
    final List<String> labels = isEN
        ? <String>['[0 ; 20[', '[20 ; 40[', '[40 ; 50[', '[50 ; 60[', '[60 ; 70[', '[70 ; 80[', '[80 ; 100]']
        : <String>['[0 ; 4[', '[4 ; 8[', '[8 ; 10[', '[10 ; 12[', '[12 ; 14[', '[14 ; 16[', '[16 ; 20]'];
    final List<Map<String, dynamic>> intervals = <Map<String, dynamic>>[];
    for (int i = 0; i < labels.length; i++) {
      final num min = edges[i];
      final num max = edges[i + 1];
      final bool last = i == labels.length - 1;
      final int count = values
          .where((num v) => v >= min && (last ? v <= max : v < max))
          .length;
      intervals.add(<String, dynamic>{'label': labels[i], 'count': count});
    }
    return <String, dynamic>{
      'subjectName': subjectName,
      'effectif': values.length,
      'intervals': intervals,
    };
  }

  // ── Payloads (miroir EXACT du ProcVerbalWorkspace / StatsWorkspace web) ───

  List<Map<String, dynamic>> _studentsJson(List<PvStudentRow> rows) =>
      <Map<String, dynamic>>[for (final PvStudentRow st in rows) st.toJson()];

  Map<String, dynamic> buildProcVerbalPayload({
    required String academicYearName,
    required String periodName,
    required String className,
    required String pvMode,
    required String sortMode,
    required PvAggregation agg,
    String? evalTypeName,
    String? scopeLevel,
  }) {
    return <String, dynamic>{
      'academicYearName': academicYearName,
      'periodName': periodName,
      if (pvMode == 'evaluation' && evalTypeName != null && evalTypeName.isNotEmpty)
        'evalTypeName': evalTypeName,
      'className': className,
      'pvMode': pvMode,
      'sortMode': sortMode,
      'subjects': <Map<String, dynamic>>[
        for (final PvSubjectInfo s in agg.subjects) s.toJson(),
      ],
      'students': _studentsJson(agg.students),
      'top3': _studentsJson(agg.top3),
      'bottom3': _studentsJson(agg.bottom3),
      'scopeLang': agg.isEN ? 'EN' : 'FR',
      'scopeLevel': scopeLevel,
    };
  }

  Map<String, dynamic> buildStatsPayload({
    required String academicYearName,
    required String periodName,
    required String className,
    required String statMode,
    required String mainTab,
    required String subTab,
    required StatsAggregation agg,
    int topN = 10,
    String? scopeLevel,
  }) {
    return <String, dynamic>{
      'academicYearName': academicYearName,
      'periodName': periodName,
      'className': className,
      'statMode': statMode,
      'mainTab': mainTab,
      'subTab': subTab,
      'subjects': <Map<String, dynamic>>[
        for (final PvSubjectInfo s in agg.subjects) s.toJson(),
      ],
      'successRateRows': agg.successRateRows,
      'intervalRows': agg.intervalRows,
      'bestRows': agg.bestRows,
      'topN': topN,
      'scopeLang': agg.isEN ? 'EN' : 'FR',
      'scopeLevel': scopeLevel,
    };
  }

  // ── Téléchargement + partage du PDF ───────────────────────────────────────

  /// POST procès-verbal → binaire PDF (application/pdf) ou null.
  Future<Uint8List?> postProcVerbalPdf(Map<String, dynamic> body) =>
      _postPdf(_pvPath, body);

  /// POST statistiques → binaire PDF (application/pdf) ou null.
  Future<Uint8List?> postStatistiquesPdf(Map<String, dynamic> body) =>
      _postPdf(_statsPath, body);

  Future<Uint8List?> _postPdf(String path, Map<String, dynamic> body) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
        path,
        data: body,
        options: Options(
          responseType: ResponseType.bytes,
          sendTimeout: const Duration(seconds: 60),
          receiveTimeout: const Duration(seconds: 120),
        ),
      );
      final dynamic d = res.data;
      if (d is Uint8List) return d;
      if (d is List<int>) return Uint8List.fromList(d);
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Écrit le PDF dans le répertoire temporaire puis ouvre la feuille de
  /// partage système (même pattern que finance_tab_overrides._downloadTemplate).
  Future<bool> sharePdf(Uint8List bytes, String fileName, {required String text}) async {
    try {
      if (bytes.isEmpty) return false;
      final Directory dir = await getTemporaryDirectory();
      final File file = File('${dir.path}/$fileName');
      await file.writeAsBytes(bytes, flush: true);
      await Share.shareXFiles(<XFile>[XFile(file.path)], text: text);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Assainit un fragment de nom de fichier (miroir web : espaces → '_', 
  /// caractères non alphanumériques supprimés).
  static String safeFileNamePart(String raw) => raw
      .trim()
      .replaceAll(RegExp(r'\s+'), '_')
      .replaceAll(RegExp(r'[^\w\-]'), '');
}

/// Entrée « meilleures notes » (tri desc avant découpage topN).
class _BestEntry {
  final String matricule;
  final String name;
  final num score;

  const _BestEntry({required this.matricule, required this.name, required this.score});
}


// ─── Helpers locaux (miroir de ceux d'exams_repository.dart) ────────────────

String? _str(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

num _num(dynamic v) =>
    v is num ? v : (v is String ? num.tryParse(v.replaceAll(',', '.')) ?? 0 : 0);

List<Map<String, dynamic>> _asMapList(dynamic data) {
  final List<dynamic> list = data is List
      ? data
      : (data is Map
          ? (data['data'] as List<dynamic>? ??
              data['items'] as List<dynamic>? ??
              const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}
