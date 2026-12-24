import 'package:flutter/material.dart';

import '../../../core/theme/helm_palette.dart';
import 'exams_repository.dart';
import 'exams_tab_registre.dart' show secondaryNoteKey;
import '../../../shared/widgets/zoomable_table.dart';

// ═══════════════════════════════════════════════════════════════════════════
// BULLETIN D'ÉVALUATION — rendus PAR NIVEAU (parité web RIGOUREUSE)
// Routing web BulletinTwoPage (bulletins/page.tsx l.2274) :
//   • Maternelle FR → BulletinMaternellePage1  : TS/S/PS par coches ✓,
//     appréciation, visa directeur, symbole + appréciation globale
//     (moyenne pondérée ts×3 + s×2 + ps×1 / valides).
//   • Primaire FR   → BulletinPrimairePage1    : Note min 10 | CM /18 |
//     CP /2 | Total /20 | Maîtrise min ✓ | Seuil réussite ✓ | Appréciation |
//     Visa — Total général navy + synthèse (moyenne, plus forte/faible,
//     seuil 10/20, nb matières) + mention.
//   • Secondaire FR → BulletinSecondairePage1  (trimestriel consolidé :
//     Interro 1/2 → MoyInt, Devoir 1/2 → Moyenne = (MoyInt+DS1+DS2)/3,
//     Coefficient + Note coefficient, rang dense ex æquo, bilans LETTRES/
//     SCIENCES/AUTRES, bandeau navy Moyenne trimestrielle + rang/effectif)
//     ou BulletinSecondaireEvalPage1 (Discipline | Note /20 | Rang |
//     Appréciation) si aucune évaluation typée INT1/INT2/DS1/DS2.
//   • Piste EN      → BulletinAnglophonePage1  (Report Card : Subjects |
//     1st CA /20 | 2nd CA /20 | Exam /60 | Total /100 | Highest | Lowest |
//     Position | Grade | Remark ; moyenne des totaux ; barème A+…F).
// 2026-12-14 — retour direction : « exactement et rigoureusement les mêmes
// rendus qu'au niveau du web, il n'y a pas d'à peu près à faire ».
// ═══════════════════════════════════════════════════════════════════════════

// ─── Helpers de formatage (miroir formatRank / enOrdinal web) ───────────────

/// ⭐ 2026-12-17 (retour promoteur « année scolaire dupliquée ») — normalise
/// le libellé de l'année : le label DB contient déjà le préfixe « Année
/// scolaire 2026-2027 » ; affiché après un libellé « Année scolaire : »
/// (info header) ou « Année: » (bandeau contexte) il dupliquait les mots.
/// Renvoie « 2026-2027 » quel que soit le format d'entrée.
String bulletinNormalizeYearLabel(String raw) {
  return raw
      .replaceFirst(RegExp(r'^ann[ée]e\s+scolaire\s*:?\s*', caseSensitive: false), '')
      .trim();
}

/// 1 → « 1er » / « 1ère » (féminin), N → « Nème », sinon « — ».
String bulletinFmtRank(int? rank, {bool feminine = false}) {
  if (rank == null || rank <= 0) return '—';
  if (rank == 1) return feminine ? '1ère' : '1er';
  return '${rank}ème';
}

/// Rang anglophone : 1st / 2nd / 3rd / Nth.
String bulletinEnOrdinal(int? n) {
  if (n == null || n <= 0) return '—';
  if (n == 1) return '1st';
  if (n == 2) return '2nd';
  if (n == 3) return '3rd';
  return '${n}th';
}

/// Appréciation secondaire (computeAppreciationSecondaire web) :
/// ≥16 Très Bien · ≥14 Bien · ≥12 Assez Bien · ≥10 Passable · ≥8 Insuffisant
/// · sinon Faible.
String bulletinAppreciationSecondaire(num? note) {
  if (note == null) return '—';
  if (note >= 16) return 'Très Bien';
  if (note >= 14) return 'Bien';
  if (note >= 12) return 'Assez Bien';
  if (note >= 10) return 'Passable';
  if (note >= 8) return 'Insuffisant';
  return 'Faible';
}

/// Mention primaire (l.2725-2729) : ≥16 Très Bien · ≥14 Bien · ≥12 Assez
/// Bien · ≥10 Passable · sinon Insuffisant.
String bulletinMentionPrimaire(num? moy) {
  if (moy == null || moy < 0) return '—';
  if (moy >= 16) return 'Très Bien';
  if (moy >= 14) return 'Bien';
  if (moy >= 12) return 'Assez Bien';
  if (moy >= 10) return 'Passable';
  return 'Insuffisant';
}

/// Grade anglophone (enGradeFor) : A+ ≥90 · A ≥80 · B ≥70 · C ≥60 · D ≥50 ·
/// F <50.
String bulletinEnGrade(num? total) {
  if (total == null) return '—';
  if (total >= 90) return 'A+';
  if (total >= 80) return 'A';
  if (total >= 70) return 'B';
  if (total >= 60) return 'C';
  if (total >= 50) return 'D';
  return 'F';
}

/// Tier anglophone (enTierFor) : remarque par bande de total /100.
String bulletinEnRemark(num? total) {
  if (total == null) return '—';
  if (total >= 90) return 'Outstanding';
  if (total >= 80) return 'Very Good';
  if (total >= 70) return 'Good';
  if (total >= 60) return 'Fair';
  if (total >= 50) return 'Pass';
  if (total >= 40) return 'Weak';
  return 'Very Weak';
}

/// Symbole primaire (l.2720-2724) : 🏆 ≥16 · 😄 ≥14 · 😊 ≥12 · 😐 ≥10 · 😞.
String bulletinSymbolePrimaire(num? moy) {
  if (moy == null || moy < 0) return '—';
  if (moy >= 16) return '🏆';
  if (moy >= 14) return '😄';
  if (moy >= 12) return '😊';
  if (moy >= 10) return '😐';
  return '😞';
}

// ─── Catégorisation des matières secondaires (exam-subject-category.ts) ─────

const List<String> _kAutresMarkers = <String>[
  'eps', 'education physique', 'sport',
  'informatique', 'conduite',
  'arts plastiques', 'musique', 'dessin',
];
const List<String> _kLettresMarkers = <String>[
  'francais', 'communication', 'lecture',
  'anglais', 'allemand', 'espagnol', 'philosophie',
  'histoire', 'geographie', 'histoire-geographie',
  'education sociale',
];
const List<String> _kSciencesMarkers = <String>[
  'mathematiques', 'maths', 'math',
  'physique-chimie', 'physique chimie', 'pct',
  'physique chimie et technologie',
  'chimie', 'svt', 'science de la vie', 'sciences de la vie',
  'est', 'education scientifique', 'eveil scientifique',
];

String _normFr(String s) {
  final String lower = s.toLowerCase().trim();
  const Map<String, String> map = <String, String>{
    'à': 'a', 'â': 'a', 'ä': 'a', 'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e',
    'î': 'i', 'ï': 'i', 'ô': 'o', 'ö': 'o', 'ù': 'u', 'û': 'u', 'ü': 'u',
    'ç': 'c', 'œ': 'oe', 'ÿ': 'y',
  };
  final StringBuffer out = StringBuffer();
  for (final int code in lower.runes) {
    final String ch = String.fromCharCode(code);
    out.write(map[ch] ?? ch);
  }
  return out.toString();
}

/// LETTRES / SCIENCES / AUTRES — détection SPÉCIFIC-FIRST (EPS avant
/// « physique »), miroir getSubjectCategory web.
String bulletinSubjectCategory(String subjectName) {
  final String n = _normFr(subjectName);
  if (n.isEmpty) return 'AUTRES';
  for (final String m in _kAutresMarkers) {
    if (n.contains(_normFr(m))) return 'AUTRES';
  }
  for (final String m in _kLettresMarkers) {
    if (n.contains(_normFr(m))) return 'LETTRES';
  }
  for (final String m in _kSciencesMarkers) {
    if (n.contains(_normFr(m))) return 'SCIENCES';
  }
  if (n.contains('physique')) return 'SCIENCES';
  return 'AUTRES';
}

int bulletinCategoryOrder(String cat) =>
    cat == 'LETTRES' ? 0 : (cat == 'SCIENCES' ? 1 : 2);

String bulletinCategoryLabel(String cat) =>
    cat == 'LETTRES'
        ? 'Bilan Lettres'
        : (cat == 'SCIENCES' ? 'Bilan Sciences' : 'Bilan Autres');

// ─── Entrées du rendu ────────────────────────────────────────────────────────

/// Élève × matières (lignes de grille par évaluation) — alimenté par
/// exams_tab_bulletins.dart (_docEvals/_docSheets/_docStudents/_docSubjects).
class BulletinDocsInput {
  final List<ExamEvaluation> evals;
  final Map<String, List<Map<String, dynamic>>> sheets;
  final List<Map<String, dynamic>> students;
  final List<ClassSubject> subjects;
  final String levelCode; // MATERNELLE/NURSERY/PRIMAIRE/PRIMARY/SECONDAIRE
  final String language; // FR | EN
  final String periodLabel;
  final String yearLabel;
  final String className;

  /// ⭐ 2026-12-24 — conduite (coefficient 1) : studentId → note de conduite
  ///    /20 (conduct_ledger du module Vie Scolaire, endpoint batch
  ///    /discipline/conduct/students-batch). Affichée comme ligne « Conduite »
  ///    dans les bulletins secondaires (consolidé + par évaluation) et comptée
  ///    dans la moyenne générale — parité web/PDF (le backend injecte la
  ///    matière Conduite dans subjects[] côté PDF).
  final Map<String, num?> conductScores;

  const BulletinDocsInput({
    required this.evals,
    required this.sheets,
    required this.students,
    required this.subjects,
    required this.levelCode,
    required this.language,
    required this.periodLabel,
    required this.yearLabel,
    required this.className,
    this.conductScores = const <String, num?>{},
  });
}

/// Élève rendu : identité + ses notes par matière.
class BStudent {
  final String id;
  final String name;
  final String? matricule;
  final String? gender;
  final String? birthDate;
  /// matièreId → ligne de grille (évaluation principale).
  final Map<String, Map<String, dynamic>> bySubject;
  /// matièreId → {slot: ligne} (INT1/INT2/DS1/DS2 secondaire).
  final Map<String, Map<String, Map<String, dynamic>>> slotsBySubject;
  /// matièreId → évaluation correspondante (coefficient, type…).
  final Map<String, ExamEvaluation> evalBySubject;

  const BStudent({
    required this.id,
    required this.name,
    this.matricule,
    this.gender,
    this.birthDate,
    required this.bySubject,
    required this.slotsBySubject,
    required this.evalBySubject,
  });
}

/// Note numérique d'une ligne de grille (score, repli CM+CP primaire).
num? bNumericScore(Map<String, dynamic>? row) {
  if (row == null) return null;
  final dynamic score = row['score'];
  if (score is num) return score;
  final dynamic cm = row['cm'];
  final dynamic cp = row['cp'];
  if (cm is num || cp is num) {
    return (cm is num ? cm : 0) + (cp is num ? cp : 0);
  }
  return null;
}

/// Élèves agrégés depuis les grilles batchées (miroir buildStudentResults).
List<BStudent> bBuildStudents(BulletinDocsInput input) {
  final Map<String, Map<String, dynamic>> studentById = <String,
      Map<String, dynamic>>{
    for (final Map<String, dynamic> s in input.students) '${s['id'] ?? ''}': s,
  };
  // Évaluation principale par matière + évaluations typées (slots).
  final Map<String, ExamEvaluation> mainEvalBySubject =
      <String, ExamEvaluation>{};
  final Map<String, Map<String, ExamEvaluation>> slotEvalsBySubject =
      <String, Map<String, ExamEvaluation>>{};
  for (final ExamEvaluation ev in input.evals) {
    final String sid = ev.subjectId ?? '';
    if (sid.isEmpty) continue;
    final String? slot =
        secondaryNoteKey(ev.evaluationTypeCode, ev.evaluationTypeName);
    if (slot != null) {
      final Map<String, ExamEvaluation> rec =
          slotEvalsBySubject.putIfAbsent(sid, () => <String, ExamEvaluation>{});
      rec.putIfAbsent(slot, () => ev);
    } else {
      mainEvalBySubject.putIfAbsent(sid, () => ev);
    }
  }
  // Ordre des matières = gabarit de la classe (class-subjects), repli ordre.
  final List<String> subjectOrder = <String>[
    for (final ClassSubject s in input.subjects)
      if (s.subjectId != null && s.subjectId!.isNotEmpty) s.subjectId!,
  ];
  for (final String sid in mainEvalBySubject.keys) {
    if (!subjectOrder.contains(sid)) subjectOrder.add(sid);
  }
  for (final String sid in slotEvalsBySubject.keys) {
    if (!subjectOrder.contains(sid)) subjectOrder.add(sid);
  }
  // Grilles : élève → évalId → ligne.
  final Map<String, Map<String, Map<String, dynamic>>> byStudent =
      <String, Map<String, Map<String, dynamic>>>{};
  for (final ExamEvaluation ev in input.evals) {
    for (final Map<String, dynamic> g
        in input.sheets[ev.id] ?? const <Map<String, dynamic>>[]) {
      final String sid = '${g['studentId'] ?? ''}';
      if (sid.isEmpty) continue;
      byStudent
          .putIfAbsent(sid, () => <String, Map<String, dynamic>>{})[ev.id] = g;
    }
  }
  final List<BStudent> out = <BStudent>[];
  for (final MapEntry<String, Map<String, Map<String, dynamic>>> e
      in byStudent.entries) {
    final Map<String, dynamic>? st = studentById[e.key];
    final Map<String, Map<String, dynamic>> bySubject =
        <String, Map<String, dynamic>>{};
    final Map<String, Map<String, Map<String, dynamic>>> slots =
        <String, Map<String, Map<String, dynamic>>>{};
    final Map<String, ExamEvaluation> evalBySubj =
        <String, ExamEvaluation>{};
    for (final String sid in subjectOrder) {
      final ExamEvaluation? main = mainEvalBySubject[sid];
      if (main != null && e.value[main.id] != null) {
        bySubject[sid] = e.value[main.id]!;
        evalBySubj[sid] = main;
      }
      final Map<String, ExamEvaluation>? slotEvals = slotEvalsBySubject[sid];
      if (slotEvals != null) {
        final Map<String, Map<String, dynamic>> rows =
            <String, Map<String, dynamic>>{};
        slotEvals.forEach((String slot, ExamEvaluation ev) {
          final Map<String, dynamic>? row = e.value[ev.id];
          if (row != null) rows[slot] = row;
        });
        if (rows.isNotEmpty) slots[sid] = rows;
        evalBySubj[sid] ??= slotEvals.values.first;
      }
    }
    if (bySubject.isEmpty && slots.isEmpty) continue;
    out.add(BStudent(
      id: e.key,
      name: _studentName(st, e.value),
      matricule:
          st?['matricule']?.toString() ?? _sheetField(e.value, 'matricule'),
      gender: st?['gender']?.toString() ?? _sheetField(e.value, 'gender'),
      birthDate:
          st?['birthDate']?.toString() ?? _sheetField(e.value, 'birthDate'),
      bySubject: bySubject,
      slotsBySubject: slots,
      evalBySubject: evalBySubj,
    ));
  }
  return out;
}

String _studentName(
    Map<String, dynamic>? st, Map<String, Map<String, dynamic>> sheet) {
  final String full = '${st?['fullName'] ?? ''}'.trim();
  if (full.isNotEmpty) return full;
  final String lf = '${st?['lastName'] ?? ''} ${st?['firstName'] ?? ''}'.trim();
  if (lf.isNotEmpty) return lf;
  for (final Map<String, dynamic> g in sheet.values) {
    final String n = '${g['studentName'] ?? g['fullName'] ?? ''}'.trim();
    if (n.isNotEmpty) return n;
  }
  return 'Élève';
}

String? _sheetField(Map<String, Map<String, dynamic>> sheet, String key) {
  for (final Map<String, dynamic> g in sheet.values) {
    final dynamic v = g[key];
    if (v != null && '$v'.trim().isNotEmpty) return '$v';
  }
  return null;
}

String _subjectNameFrom(BulletinDocsInput input, String subjectId) {
  for (final ClassSubject s in input.subjects) {
    if (s.subjectId == subjectId) return s.subjectName;
  }
  for (final ExamEvaluation e in input.evals) {
    if (e.subjectId == subjectId && (e.subjectName ?? '').isNotEmpty) {
      return e.subjectName!;
    }
  }
  return 'Matière';
}

// ─── Vue racine : routing par niveau (miroir BulletinTwoPage) ───────────────

class ExamBulletinDocsView extends StatelessWidget {
  const ExamBulletinDocsView({super.key, required this.input});

  final BulletinDocsInput input;

  bool get _isEN => input.language.toUpperCase() == 'EN';
  bool get _isMat =>
      input.levelCode.toUpperCase() == 'MATERNELLE' && !_isEN;
  bool get _isPri => input.levelCode.toUpperCase() == 'PRIMAIRE' && !_isEN;
  bool get _isSec =>
      input.levelCode.toUpperCase() == 'SECONDAIRE' && !_isEN;

  /// Moyenne générale d'un élève selon le niveau (pour le rang).
  num _averageOf(BStudent s) {
    if (_isMat) {
      int ts = 0, ss = 0, ps = 0, valid = 0;
      for (final Map<String, dynamic> row in s.bySubject.values) {
        if (row['isAbsent'] == true) continue;
        final String code =
            '${row['qualitativeCode'] ?? ''}'.toUpperCase().trim();
        if (code.isEmpty) continue;
        valid++;
        if (code == 'TS') ts++;
        if (code == 'S') ss++;
        if (code == 'PS') ps++;
      }
      return valid > 0 ? (ts * 3 + ss * 2 + ps * 1) / valid : -1;
    }
    if (_isEN) {
      // Total /100 par matière = 1st CA + 2nd CA + Exam.
      final List<num> totals = <num>[];
      for (final MapEntry<String, Map<String, dynamic>> e
          in s.bySubject.entries) {
        final String? comp = _enComponent(s.evalBySubject[e.key]);
        if (comp == null) continue;
        final num? v = bNumericScore(e.value);
        if (v != null) totals.add(v);
      }
      return totals.isNotEmpty
          ? totals.fold<num>(0, (num a, num b) => a + b) / totals.length
          : -1;
    }
    if (_isSec) {
      // ⭐ 2026-12-24 — rang secondaire sur la moyenne PONDÉRÉE du bulletin
      //    trimestriel consolidé (Σ note coef / Σ coef, conduite coefficient
      //    1 incluse) — l'ancienne moyenne arithmétique simple n'était pas
      //    alignée sur la moyenne affichée dans le bulletin (et le rang en
      //    différait dès que les coefficients ne sont pas tous égaux).
      return secGenAvgOf(input, s);
    }
    final List<num> vals = <num>[
      for (final Map<String, dynamic> row in s.bySubject.values)
        if (row['isAbsent'] != true && bNumericScore(row) != null)
          bNumericScore(row)!,
    ];
    return vals.isNotEmpty
        ? vals.fold<num>(0, (num a, num b) => a + b) / vals.length
        : -1;
  }

  String? _enComponent(ExamEvaluation? ev) {
    if (ev == null) return null;
    final String c =
        '${ev.evaluationTypeCode ?? ev.evaluationTypeName ?? ''}'
            .toUpperCase()
            .trim();
    if (c.contains('FIRST') || c == 'FCA' || c.contains('CA1')) return 'CA1';
    if (c.contains('SECOND') || c == 'SCA' || c.contains('CA2')) return 'CA2';
    if (c.contains('EXAM')) return 'EXAM';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final List<BStudent> students = bBuildStudents(input);
    if (students.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 18),
        child: Center(
          child: Text(
            'Aucun élève noté pour cette classe à ce trimestre.',
            style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: HelmPalette.graphite500),
          ),
        ),
      );
    }
    // Rang global par moyenne décroissante (dense, ex æquo implicites).
    final List<BStudent> ranked = students
        .where((BStudent s) => _averageOf(s) >= 0)
        .toList()
      ..sort((BStudent a, BStudent b) =>
          _averageOf(b).compareTo(_averageOf(a)));
    final Map<String, int> rankById = <String, int>{
      for (int i = 0; i < ranked.length; i++) ranked[i].id: i + 1,
    };
    final int effectif = ranked.length;
    int rankOf(BStudent s) => rankById[s.id] ?? 0;
    final bool hasSlots = students.any((BStudent s) => s.slotsBySubject
        .values
        .any((Map<String, Map<String, dynamic>> m) =>
            m.containsKey('INT1') ||
            m.containsKey('INT2') ||
            m.containsKey('DS1') ||
            m.containsKey('DS2')));
    return Column(
      children: <Widget>[
        if (_isMat)
          for (final BStudent s in students)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: MaternelleBulletinCard(
                input: input,
                student: s,
                effectif: effectif,
                rank: rankOf(s),
              ),
            )
        else if (_isPri)
          for (final BStudent s in students)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: PrimaireBulletinCard(
                input: input,
                student: s,
                effectif: effectif,
                rank: rankOf(s),
                allStudents: students,
              ),
            )
        else if (_isSec)
          for (final BStudent s in students)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: hasSlots
                  ? SecondaireTrimestreBulletinCard(
                      input: input,
                      student: s,
                      allStudents: students,
                      effectif: effectif,
                      rank: rankOf(s),
                    )
                  : SecondaireEvalBulletinCard(
                      input: input,
                      student: s,
                      allStudents: students,
                      effectif: effectif,
                      rank: rankOf(s),
                    ),
            )
        else if (_isEN)
          for (final BStudent s in students)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: AnglophoneReportCard(
                input: input,
                student: s,
                allStudents: students,
                effectif: effectif,
                rank: rankOf(s),
              ),
            )
        else
          for (final BStudent s in students)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: PrimaireBulletinCard(
                input: input,
                student: s,
                effectif: effectif,
                rank: rankOf(s),
                allStudents: students,
              ),
            ),
      ],
    );
  }
}

// ─── Briques visuelles « façon Frederis » (miroir web) ──────────────────────

/// Bandeau contexte au-dessus du bulletin (l.2371-2382 web).
class BulletinContextBar extends StatelessWidget {
  const BulletinContextBar({super.key, required this.lines});

  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        border: Border.all(color: Colors.black, width: 1),
      ),
      child: Column(
        children: <Widget>[
          for (final String l in lines)
            Text(
              l,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  color: Colors.black,
                  height: 1.4),
            ),
        ],
      ),
    );
  }
}

/// Cellule de note standard : nombre emerald ≥10 / rouge <10, ABS/MALADE,
/// ou '—' (noteCell web).
class BNoteCell extends StatelessWidget {
  const BNoteCell({
    super.key,
    this.value,
    this.row,
    this.bold = false,
    this.bg,
    this.fixed,
  });

  final num? value;
  final Map<String, dynamic>? row;
  final bool bold;
  final Color? bg;
  final String? fixed;

  @override
  Widget build(BuildContext context) {
    if (fixed != null) {
      return Container(
        color: bg,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
        child: Text(fixed!,
            style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800)),
      );
    }
    if (row != null && row!['isAbsent'] == true) {
      final bool sick = '${row!['absenceType'] ?? ''}'.toUpperCase() == 'SICK';
      return Container(
        color: bg,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
        child: Text(
          sick ? 'MALADE' : 'ABS',
          style: TextStyle(
              fontSize: 7,
              fontWeight: FontWeight.w900,
              color: sick ? const Color(0xFF7C3AED) : const Color(0xFFDC2626)),
        ),
      );
    }
    if (value == null) {
      return Container(
        color: bg,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
        child: const Text('—',
            style: TextStyle(
                fontSize: 9, color: Color(0xFF94A3B8), height: 1)),
      );
    }
    final bool ok = value! >= 10;
    final String txt =
        value! % 1 == 0 ? value!.toInt().toString() : value!.toStringAsFixed(2);
    return Container(
      color: bg,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
      child: Text(
        txt,
        style: TextStyle(
          fontSize: 9,
          fontWeight: bold ? FontWeight.w900 : FontWeight.w800,
          color: ok ? const Color(0xFF047857) : const Color(0xFFDC2626),
          height: 1,
        ),
      ),
    );
  }
}

/// Coche qualitative ✓ colorée (TS emerald / S noir / PS amber).
class BTickCell extends StatelessWidget {
  const BTickCell({super.key, required this.on, this.color, this.label});

  final bool on;
  final Color? color;
  final String? label; // ABS/MALADE affiché dans la colonne TS

  @override
  Widget build(BuildContext context) {
    if (label != null) {
      return Center(
        child: Text(label!,
            style: TextStyle(
                fontSize: 6.5,
                fontWeight: FontWeight.w900,
                color: color ?? const Color(0xFFDC2626))),
      );
    }
    return Center(
      child: on
          ? Text('✓',
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                  color: color ?? Colors.black))
          : const SizedBox.shrink(),
    );
  }
}

/// Bandeau final navy (l.3106-3110 web) : label | valeur | rang.
class BNavyBanner extends StatelessWidget {
  const BNavyBanner({
    super.key,
    required this.label,
    required this.value,
    this.rankText,
    this.labelFlex = 6,
    this.valueFlex = 3,
  });

  final String label;
  final String value;
  final String? rankText;
  final int labelFlex;
  final int valueFlex;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(color: Color(0xFF0A2A5E)),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      child: Row(
        children: <Widget>[
          Expanded(
            flex: labelFlex,
            child: Text(label,
                style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w900,
                    color: Colors.white)),
          ),
          Expanded(
            flex: valueFlex,
            child: Text(value,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    color: Colors.white)),
          ),
          Expanded(
            flex: 4,
            child: Text(
              rankText ?? '',
              textAlign: TextAlign.right,
              style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }
}

/// Bloc info élève (2×3 : Année/Période/Classe · Nom/Effectif·Matricule/Rang).
class BulletinInfoHeader extends StatelessWidget {
  const BulletinInfoHeader({
    super.key,
    required this.yearLabel,
    required this.periodLabel,
    required this.className,
    required this.studentName,
    required this.matricule,
    required this.effectif,
    required this.rankLabel,
    this.thirdLabel = 'Classe',
  });

  final String yearLabel;
  final String periodLabel;
  final String className;
  final String studentName;
  final String? matricule;
  final int effectif;
  final String rankLabel;
  final String thirdLabel;

  @override
  Widget build(BuildContext context) {
    Widget cell(String label, String value) => Container(
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
          child: RichText(
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            text: TextSpan(
              style: const TextStyle(
                  fontSize: 8.5, color: Colors.black, height: 1.2),
              children: <TextSpan>[
                TextSpan(
                    text: label,
                    style: const TextStyle(
                        fontWeight: FontWeight.w900,
                        backgroundColor: Color(0xFFF1F5F9))),
                TextSpan(text: value),
              ],
            ),
          ),
        );
    return Table(
      border: TableBorder.all(color: Colors.black, width: 1),
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      columnWidths: const <int, TableColumnWidth>{
        0: FlexColumnWidth(1),
        1: FlexColumnWidth(1.35),
        2: FlexColumnWidth(1),
      },
      children: <TableRow>[
        TableRow(children: <Widget>[
          cell('Année scolaire : ', bulletinNormalizeYearLabel(yearLabel)),
          cell('Période : ', periodLabel),
          cell('$thirdLabel : ', className),
        ]),
        TableRow(children: <Widget>[
          cell('Nom et prénoms : ', studentName.toUpperCase()),
          cell('Effectif : ', '$effectif · Matricule : ${matricule ?? '—'}'),
          cell('Rang : ', rankLabel),
        ]),
      ],
    );
  }
}

/// Titre du bulletin encadré navy.
class BulletinTitle extends StatelessWidget {
  const BulletinTitle({super.key, required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFF0A2A5E), width: 2),
      ),
      child: Column(
        children: <Widget>[
          Text(title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF0A2A5E))),
          if (subtitle != null)
            Text(subtitle!,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 8.5,
                    fontStyle: FontStyle.italic,
                    color: HelmPalette.graphite500)),
        ],
      ),
    );
  }
}

/// Enveloppe blanche bord noir double (wrapper web rounded-lg border-2).
class BulletinSheet extends StatelessWidget {
  const BulletinSheet({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.black, width: 2),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

/// Table horizontalement scrollable (les tableaux web débordent sur mobile).
Widget bulletinScrollable(Widget table, {double minWidth = 640}) {
  // ⭐ PINCH-TO-ZOOM local du bulletin « papier » (ZoomableTable) — le scroll
  //    horizontal reste actif à ×1 ; pinch → le document entier se zoome.
  return ZoomableTable(
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: minWidth),
        child: table,
      ),
    ),
  );
}

/// Carte symbole + appréciation globale (grille 2 cartes web).
class BulletinSynthesisRow extends StatelessWidget {
  const BulletinSynthesisRow({
    super.key,
    required this.symbole,
    required this.appreciation,
    this.appreciationColor = const Color(0xFF047857),
    this.appreciationBg = const Color(0xFFDCFCE7),
  });

  final String symbole;
  final String appreciation;
  final Color appreciationColor;
  final Color appreciationBg;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: HelmPalette.borderInput),
            ),
            child: Column(
              children: <Widget>[
                const Text('Symbole mérité par l\u2019élève',
                    style: TextStyle(
                        fontSize: 8.5,
                        fontWeight: FontWeight.w900,
                        color: HelmPalette.graphite700)),
                const SizedBox(height: 4),
                Text(symbole, style: const TextStyle(fontSize: 18)),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: HelmPalette.borderInput),
            ),
            child: Column(
              children: <Widget>[
                const Text('Appréciation globale',
                    style: TextStyle(
                        fontSize: 8.5,
                        fontWeight: FontWeight.w900,
                        color: HelmPalette.graphite700)),
                const SizedBox(height: 5),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: appreciationBg,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    appreciation,
                    style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                        color: appreciationColor),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 1. MATERNELLE FR — BulletinMaternellePage1 (l.2488-2667) — table 4 colonnes
// ═══════════════════════════════════════════════════════════════════════════

class MaternelleBulletinCard extends StatelessWidget {
  const MaternelleBulletinCard({
    super.key,
    required this.input,
    required this.student,
    this.effectif = 0,
    this.rank = 0,
  });

  final BulletinDocsInput input;
  final BStudent student;
  final int effectif;
  final int rank;

  @override
  Widget build(BuildContext context) {
    final List<({String subject, Map<String, dynamic>? row})> rows =
        <({String subject, Map<String, dynamic>? row})>[
      for (final MapEntry<String, Map<String, dynamic>> e
          in student.bySubject.entries)
        (
          subject: student.evalBySubject[e.key]?.subjectName ??
              _subjectNameFrom(input, e.key),
          row: e.value,
        ),
    ];
    int ts = 0, ss = 0, ps = 0, valid = 0;
    for (final row in rows) {
      if (row.row?['isAbsent'] == true) continue;
      final String code =
          '${row.row?['qualitativeCode'] ?? ''}'.toUpperCase().trim();
      if (code.isEmpty) continue;
      valid++;
      if (code == 'TS') ts++;
      if (code == 'S') ss++;
      if (code == 'PS') ps++;
    }
    final num avg = valid > 0 ? (ts * 3 + ss * 2 + ps * 1) / valid : -1;
    final String appreciationGlobale = avg >= 2.5
        ? 'Très Satisfaisant'
        : (avg >= 1.5 ? 'Satisfaisant' : 'Peu Satisfaisant');
    final String symbole =
        avg >= 2.5 ? '😄' : (avg >= 1.5 ? '😊' : (avg >= 0 ? '😞' : '—'));

    return BulletinSheet(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          BulletinContextBar(lines: <String>[
            'Année: ${input.yearLabel} · ${input.periodLabel} · Classe: ${input.className}',
            'Élève: ${student.name} · Matricule: ${student.matricule ?? '—'} · Bulletin d\u2019évaluation',
          ]),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                BulletinInfoHeader(
                  yearLabel: input.yearLabel,
                  periodLabel: input.periodLabel,
                  className: input.className,
                  studentName: student.name,
                  matricule: student.matricule,
                  effectif: effectif,
                  rankLabel: bulletinFmtRank(rank > 0 ? rank : null,
                      feminine: '${student.gender}'.toUpperCase() == 'F'),
                ),
                const SizedBox(height: 8),
                const BulletinTitle(
                  title: 'Évaluation Sommative Mensuelle',
                  subtitle: '(à remplir après avoir observé l\u2019enfant)',
                ),
                const SizedBox(height: 8),
                bulletinScrollable(_buildTable(rows), minWidth: 560),
                const SizedBox(height: 8),
                const Text(
                  'TS: Très Satisfaisant · S: Satisfaisant · PS: Peu Satisfaisant',
                  style: TextStyle(
                      fontSize: 8.5,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.graphite700),
                ),
                const SizedBox(height: 8),
                BulletinSynthesisRow(
                  symbole: symbole,
                  appreciation: appreciationGlobale,
                  appreciationColor: avg >= 2.5
                      ? const Color(0xFF047857)
                      : (avg >= 1.5
                          ? const Color(0xFF1D4ED8)
                          : const Color(0xFFB45309)),
                  appreciationBg: avg >= 2.5
                      ? const Color(0xFFDCFCE7)
                      : (avg >= 1.5
                          ? const Color(0xFFDBEAFE)
                          : const Color(0xFFFEF3C7)),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Le visa du directeur est pré-rempli par l\u2019enseignant(e) '
                  'et validable par la direction.',
                  style: TextStyle(
                      fontSize: 8,
                      fontStyle: FontStyle.italic,
                      color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _head(String label) => Container(
      padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
      alignment: Alignment.center,
      color: Colors.white,
      child: Text(label,
          textAlign: TextAlign.center,
          style: const TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w900,
              color: Colors.black)));

  Widget _subHead(String label) => Container(
      padding: const EdgeInsets.symmetric(vertical: 3),
      alignment: Alignment.center,
      decoration: const BoxDecoration(
          border: Border(
              left: BorderSide(color: Colors.black, width: 0.8),
              top: BorderSide(color: Colors.black, width: 0.8)),
          color: Colors.white),
      child: Text(label,
          style: const TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w900,
              color: Colors.black)));

  Widget _buildTable(
      List<({String subject, Map<String, dynamic>? row})> rows) {
    return Table(
      border: TableBorder.all(color: Colors.black, width: 0.8),
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      columnWidths: const <int, TableColumnWidth>{
        0: FlexColumnWidth(2.4),
        1: FlexColumnWidth(1.2),
        2: FlexColumnWidth(2),
        3: FlexColumnWidth(1.6),
      },
      children: <TableRow>[
        TableRow(
          decoration: const BoxDecoration(color: Colors.white),
          children: <Widget>[
            _head('Domaine'),
            Column(children: <Widget>[
              Container(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  alignment: Alignment.center,
                  child: const Text('Résultats',
                      style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w900,
                          color: Colors.black))),
              Row(children: <Widget>[
                Expanded(child: _subHead('TS')),
                Expanded(child: _subHead('S')),
                Expanded(child: _subHead('PS')),
              ]),
            ]),
            _head('Appréciation de l\u2019enseignant(e)'),
            _head('Visa du Directeur (trice)'),
          ],
        ),
        for (final row in rows)
          TableRow(children: <Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
              alignment: Alignment.centerLeft,
              child: Text(row.subject,
                  style: const TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      color: Colors.black)),
            ),
            _qualCells(row.row),
            _textCell(row.row?['appreciation']),
            _textCell(row.row?['directorVisa'] ??
                row.row?['appreciation']),
          ]),
      ],
    );
  }

  Widget _qualCells(Map<String, dynamic>? row) {
    final bool absent = row?['isAbsent'] == true;
    final bool sick = '${row?['absenceType'] ?? ''}'.toUpperCase() == 'SICK';
    final String code =
        '${row?['qualitativeCode'] ?? ''}'.toUpperCase().trim();
    return Row(
      children: <Widget>[
        Expanded(
          child: BTickCell(
            on: !absent && code == 'TS',
            color: const Color(0xFF047857),
            label: absent ? (sick ? 'MALADE' : 'ABS') : null,
          ),
        ),
        Expanded(
            child: BTickCell(
                on: !absent && code == 'S', color: Colors.black)),
        Expanded(
            child: BTickCell(
                on: !absent && code == 'PS',
                color: const Color(0xFFB45309))),
      ],
    );
  }

  Widget _textCell(dynamic v) {
    final String t = '$v'.trim();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      alignment: Alignment.center,
      child: Text(
        t.isEmpty || t == 'null' ? '—' : t,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 8.5, color: Colors.black),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 2. PRIMAIRE FR — BulletinPrimairePage1 (l.2671-2902) — table 9 colonnes
// ═══════════════════════════════════════════════════════════════════════════

class PrimaireBulletinCard extends StatelessWidget {
  const PrimaireBulletinCard({
    super.key,
    required this.input,
    required this.student,
    required this.allStudents,
    this.effectif = 0,
    this.rank = 0,
  });

  final BulletinDocsInput input;
  final BStudent student;
  final List<BStudent> allStudents;
  final int effectif;
  final int rank;

  @override
  Widget build(BuildContext context) {
    final List<({String subject, Map<String, dynamic>? row})> rows =
        <({String subject, Map<String, dynamic>? row})>[
      for (final MapEntry<String, Map<String, dynamic>> e
          in student.bySubject.entries)
        (
          subject: student.evalBySubject[e.key]?.subjectName ??
              _subjectNameFrom(input, e.key),
          row: e.value,
        ),
    ];
    num total = 0;
    int scored = 0;
    for (final row in rows) {
      if (row.row?['isAbsent'] == true) continue;
      final num? v = bNumericScore(row.row);
      if (v != null) {
        total += v;
        scored++;
      }
    }
    final num moyenne = scored > 0 ? total / scored : -1;
    final bool seuilAtteint = rows.isNotEmpty && total >= 10 * rows.length;
    // Plus forte / plus faible moyenne de la classe.
    num classBest = -1;
    num classWorst = -1;
    for (final BStudent other in allStudents) {
      num sum = 0;
      int n = 0;
      for (final Map<String, dynamic> row in other.bySubject.values) {
        if (row['isAbsent'] == true) continue;
        final num? v = bNumericScore(row);
        if (v != null) {
          sum += v;
          n++;
        }
      }
      if (n > 0) {
        final num m = sum / n;
        if (classBest < 0 || m > classBest) classBest = m;
        if (classWorst < 0 || m < classWorst) classWorst = m;
      }
    }

    return BulletinSheet(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          BulletinContextBar(lines: <String>[
            'Année: ${input.yearLabel} · ${input.periodLabel} · Classe: ${input.className}',
            'Élève: ${student.name} · Matricule: ${student.matricule ?? '—'} · Bulletin d\u2019évaluation',
          ]),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                BulletinInfoHeader(
                  yearLabel: input.yearLabel,
                  periodLabel: input.periodLabel,
                  className: input.className,
                  studentName: student.name,
                  matricule: student.matricule,
                  effectif: effectif,
                  rankLabel: bulletinFmtRank(rank > 0 ? rank : null,
                      feminine: '${student.gender}'.toUpperCase() == 'F'),
                ),
                const SizedBox(height: 8),
                const BulletinTitle(title: 'I — Connaissance et Habiletés'),
                const SizedBox(height: 8),
                bulletinScrollable(_buildTable(rows), minWidth: 680),
                const SizedBox(height: 8),
                BulletinSynthesisRow(
                  symbole: bulletinSymbolePrimaire(moyenne),
                  appreciation: bulletinMentionPrimaire(moyenne),
                ),
                const SizedBox(height: 8),
                _synthese(
                  moyenne: moyenne,
                  plusForte: classBest,
                  plusFaible: classWorst,
                  seuilAtteint: seuilAtteint,
                  nbMatieres: scored,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _head(String label, {double fontSize = 8.5}) => Container(
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 3),
      alignment: Alignment.center,
      color: Colors.white,
      child: Text(label,
          textAlign: TextAlign.center,
          style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w900,
              color: Colors.black)));

  Widget _ynHead(String label) => Column(children: <Widget>[
        Container(
            padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
            alignment: Alignment.center,
            child: Text(label,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 7.5,
                    fontWeight: FontWeight.w900,
                    color: Colors.black))),
        Row(children: <Widget>[
          Expanded(child: _head('Oui', fontSize: 7.5)),
          Expanded(
              child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
                      border: Border(
                          left: BorderSide(color: Colors.black, width: 0.8),
                          top: BorderSide(color: Colors.black, width: 0.8)),
                      color: Colors.white),
                  child: const Text('Non',
                      style: TextStyle(
                          fontSize: 7.5,
                          fontWeight: FontWeight.w900,
                          color: Colors.black)))),
        ]),
      ]);

  Widget _buildTable(
      List<({String subject, Map<String, dynamic>? row})> rows) {
    final List<TableRow> trs = <TableRow>[
      TableRow(
        decoration: const BoxDecoration(color: Colors.white),
        children: <Widget>[
          _head('Champs de formation'),
          _head('Note min.'),
          Column(children: <Widget>[
            Container(
                padding: const EdgeInsets.symmetric(vertical: 2),
                alignment: Alignment.center,
                child: const Text('CM',
                    style: TextStyle(
                        fontSize: 8.5,
                        fontWeight: FontWeight.w900,
                        color: Colors.black))),
            Container(
                padding: const EdgeInsets.only(bottom: 3),
                alignment: Alignment.center,
                child: const Text('/18',
                    style: TextStyle(
                        fontSize: 7.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.black))),
          ]),
          Column(children: <Widget>[
            Container(
                padding: const EdgeInsets.symmetric(vertical: 2),
                alignment: Alignment.center,
                child: const Text('CP',
                    style: TextStyle(
                        fontSize: 8.5,
                        fontWeight: FontWeight.w900,
                        color: Colors.black))),
            Container(
                padding: const EdgeInsets.only(bottom: 3),
                alignment: Alignment.center,
                child: const Text('/02',
                    style: TextStyle(
                        fontSize: 7.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.black))),
          ]),
          _head('Total /20'),
          _ynHead('Maîtrise min.'),
          _ynHead('Seuil réussite'),
          _head('Appréciation'),
          _head('Visa Directeur'),
        ],
      ),
    ];
    for (final row in rows) {
      final num? note = row.row?['isAbsent'] == true
          ? null
          : bNumericScore(row.row);
      final bool ok = note != null && note >= 10;
      trs.add(TableRow(children: <Widget>[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
          alignment: Alignment.centerLeft,
          child: Text(row.subject,
              style: const TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w800,
                  color: Colors.black)),
        ),
        const Center(
            child: Text('10',
                style: TextStyle(
                    fontSize: 8, color: Color(0xFF94A3B8)))),
        _cmCp(row.row, 'cm'),
        _cmCp(row.row, 'cp'),
        BNoteCell(value: note, row: row.row),
        Row(children: <Widget>[
          Expanded(child: BTickCell(on: ok, color: const Color(0xFF047857))),
          Expanded(child: BTickCell(
              on: note != null && !ok, color: const Color(0xFFDC2626))),
        ]),
        Row(children: <Widget>[
          Expanded(child: BTickCell(on: ok, color: const Color(0xFF047857))),
          Expanded(child: BTickCell(
              on: note != null && !ok, color: const Color(0xFFDC2626))),
        ]),
        _textCell(row.row?['appreciation']),
        _textCell(row.row?['directorVisa'] ?? row.row?['appreciation']),
      ]));
    }
    // Ligne « Total général » (fond navy, l.2844-2851) — 9 cellules.
    // ⭐ Recalcul du total et de la moyenne ici : les variables locales de
    //    build() ne sont pas visibles dans _buildTable (même logique).
    num total = 0;
    int scoredCount = 0;
    for (final row in rows) {
      if (row.row?['isAbsent'] == true) continue;
      final num? v = bNumericScore(row.row);
      if (v != null) {
        total += v;
        scoredCount++;
      }
    }
    final num moyenne = scoredCount > 0 ? total / scoredCount : -1;
    trs.add(TableRow(
      decoration: const BoxDecoration(color: Color(0xFF0A2A5E)),
      children: <Widget>[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          alignment: Alignment.centerLeft,
          child: const Text('Total général',
              style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  color: Colors.white)),
        ),
        const SizedBox.shrink(),
        const SizedBox.shrink(),
        const SizedBox.shrink(),
        Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(
            total.toStringAsFixed(total % 1 == 0 ? 0 : 2),
            style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w900,
                color: Colors.white),
          ),
        ),
        const SizedBox.shrink(),
        const SizedBox.shrink(),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          alignment: Alignment.center,
          child: Text(
            bulletinMentionPrimaire(moyenne),
            textAlign: TextAlign.center,
            style: const TextStyle(
                fontSize: 8,
                fontWeight: FontWeight.w800,
                color: Colors.white),
          ),
        ),
        const SizedBox.shrink(),
      ],
    ));
    return Table(
      border: TableBorder.all(color: Colors.black, width: 0.8),
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      columnWidths: const <int, TableColumnWidth>{
        0: FlexColumnWidth(2.6),
        1: FixedColumnWidth(34),
        2: FixedColumnWidth(38),
        3: FixedColumnWidth(38),
        4: FixedColumnWidth(42),
        5: FlexColumnWidth(1.1),
        6: FlexColumnWidth(1.1),
        7: FlexColumnWidth(1.8),
        8: FlexColumnWidth(1.6),
      },
      children: trs,
    );
  }

  Widget _cmCp(Map<String, dynamic>? row, String key) {
    if (row?['isAbsent'] == true) {
      return const Center(
          child: Text('ABS',
              style: TextStyle(
                  fontSize: 7,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFFDC2626))));
    }
    final dynamic v = row?[key];
    return Center(
      child: Text(
        v is num ? (v % 1 == 0 ? v.toInt().toString() : '$v') : '—',
        style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800),
      ),
    );
  }

  Widget _textCell(dynamic v) {
    final String t = '$v'.trim();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      alignment: Alignment.center,
      child: Text(
        t.isEmpty || t == 'null' ? '—' : t,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 8.5, color: Colors.black),
      ),
    );
  }

  Widget _synthese({
    required num moyenne,
    required num plusForte,
    required num plusFaible,
    required bool seuilAtteint,
    required int nbMatieres,
  }) {
    Widget line(String label, String value, {Color? valueColor}) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: <Widget>[
            Expanded(
                child: Text(label,
                    style: const TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        color: Colors.black))),
            Text(value,
                style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w900,
                    color: valueColor ?? Colors.black)),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.black, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          line('Moyenne obtenue par l\u2019élève :',
              moyenne >= 0 ? '${moyenne.toStringAsFixed(2)}/20' : '—'),
          line('Plus forte moyenne de la classe :',
              plusForte >= 0 ? plusForte.toStringAsFixed(2) : '—'),
          line('Plus faible moyenne de la classe :',
              plusFaible >= 0 ? plusFaible.toStringAsFixed(2) : '—'),
          line('Seuil de réussite globale fixé à :', '10/20'),
          line(
              'Seuil de réussite globale atteint :',
              seuilAtteint ? 'OUI' : 'NON',
              valueColor: seuilAtteint
                  ? const Color(0xFF047857)
                  : const Color(0xFFDC2626)),
          line('Nombre de matières évaluées :', '$nbMatieres'),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 3. SECONDAIRE FR — par évaluation (BulletinSecondaireEvalPage1 l.3171)
//    table 4 colonnes : Discipline | Note /20 | Rang | Appréciation
// ═══════════════════════════════════════════════════════════════════════════

class SecondaireEvalBulletinCard extends StatelessWidget {
  const SecondaireEvalBulletinCard({
    super.key,
    required this.input,
    required this.student,
    required this.allStudents,
    this.effectif = 0,
    this.rank = 0,
  });

  final BulletinDocsInput input;
  final BStudent student;
  final List<BStudent> allStudents;
  final int effectif;
  final int rank;

  @override
  Widget build(BuildContext context) {
    final Map<String, String> catOf = <String, String>{};
    final List<({String subject, num? note})> rows =
        <({String subject, num? note})>[];
    for (final MapEntry<String, Map<String, dynamic>> e
        in student.bySubject.entries) {
      final String name = student.evalBySubject[e.key]?.subjectName ??
          _subjectNameFrom(input, e.key);
      final Map<String, dynamic>? row = e.value;
      catOf[name] = bulletinSubjectCategory(name);
      rows.add((
        subject: name,
        note: row?['isAbsent'] == true ? null : bNumericScore(row),
      ));
    }
    // ⭐ 2026-12-24 — LIGNE « CONDUITE » (miroir web BulletinSecondaireEvalPage1
    //    : la matière __conduct__ est injectée dans subjects[] et sa note /
    //    20 entre dans la moyenne de l'évaluation). Hors rang de matière.
    final num? conductEval = input.conductScores[student.id];
    if (conductEval != null) {
      rows.add((subject: 'Conduite', note: conductEval));
      catOf['Conduite'] = bulletinSubjectCategory('Conduite');
    }
    rows.sort((a, b) {
      final int c = bulletinCategoryOrder(catOf[a.subject] ?? 'AUTRES')
          .compareTo(bulletinCategoryOrder(catOf[b.subject] ?? 'AUTRES'));
      if (c != 0) return c;
      return a.subject.toLowerCase().compareTo(b.subject.toLowerCase());
    });
    // Rang dense par matière sur la note (l.972-988) — clé = NOM de matière
    // (les lignes affichées portent le nom, pas l'id).
    final Map<String, int> rankBySubject = <String, int>{};
    for (final String sid in student.bySubject.keys) {
      final Map<String, dynamic>? mine = student.bySubject[sid];
      final num? myNote =
          mine?['isAbsent'] == true ? null : bNumericScore(mine);
      if (myNote == null) continue;
      final String name = student.evalBySubject[sid]?.subjectName ??
          _subjectNameFrom(input, sid);
      int better = 0;
      for (final BStudent other in allStudents) {
        if (other.id == student.id) continue;
        final Map<String, dynamic>? r = other.bySubject[sid];
        final num? v = r?['isAbsent'] == true ? null : bNumericScore(r);
        if (v != null && v > myNote) better++;
      }
      rankBySubject[name] = better + 1;
    }
    num sum = 0;
    int count = 0;
    for (final row in rows) {
      if (row.note != null) {
        sum += row.note!;
        count++;
      }
    }
    final num moyenne = count > 0 ? sum / count : -1;

    return BulletinSheet(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          BulletinContextBar(lines: <String>[
            'Année: ${input.yearLabel} · ${input.periodLabel} · Classe: ${input.className}',
            'Élève: ${student.name} · Matricule: ${student.matricule ?? '—'} · Bulletin d\u2019évaluation',
          ]),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                BulletinInfoHeader(
                  yearLabel: input.yearLabel,
                  periodLabel: input.periodLabel,
                  className: input.className,
                  studentName: student.name,
                  matricule: student.matricule,
                  effectif: effectif,
                  rankLabel: bulletinFmtRank(rank > 0 ? rank : null,
                      feminine: '${student.gender}'.toUpperCase() == 'F'),
                ),
                const SizedBox(height: 8),
                bulletinScrollable(_buildTable(rows, catOf, rankBySubject),
                    minWidth: 520),
                BNavyBanner(
                  label: 'Moyenne de l\u2019évaluation',
                  value: moyenne >= 0 ? moyenne.toStringAsFixed(2) : '—',
                  rankText: rank > 0
                      ? 'Rang : ${bulletinFmtRank(rank)} / $effectif'
                      : null,
                ),
                const SizedBox(height: 8),
                BulletinSynthesisRow(
                  symbole: bulletinSymbolePrimaire(moyenne),
                  appreciation: bulletinAppreciationSecondaire(
                      moyenne >= 0 ? moyenne : null),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTable(
    List<({String subject, num? note})> rows,
    Map<String, String> catOf,
    Map<String, int> rankBySubject,
  ) {
    Widget head(String label) => Container(
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
        alignment: Alignment.center,
        color: Colors.white,
        child: Text(label,
            textAlign: TextAlign.center,
            style: const TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w900,
                color: Colors.black)));
    final List<TableRow> trs = <TableRow>[
      TableRow(children: <Widget>[
        head('Discipline'),
        head('Note /20'),
        head('Rang'),
        head('Appréciation'),
      ]),
    ];
    String lastCat = '';
    for (final row in rows) {
      final String cat = catOf[row.subject] ?? 'AUTRES';
      if (cat != lastCat) {
        lastCat = cat;
        final List<num> vals = <num>[
          for (final row2 in rows)
            if ((catOf[row2.subject] ?? 'AUTRES') == cat && row2.note != null)
              row2.note!,
        ];
        final num catAvg = vals.isNotEmpty
            ? vals.fold<num>(0, (num a, num b) => a + b) / vals.length
            : -1;
        trs.add(TableRow(
          decoration: const BoxDecoration(color: Color(0xFFF1F5F9)),
          children: <Widget>[
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
              child: Text(bulletinCategoryLabel(cat),
                  style: const TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w900,
                      color: Colors.black)),
            ),
            Container(
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Text(
                catAvg >= 0 ? catAvg.toStringAsFixed(2) : '—',
                style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w900,
                    color: catAvg >= 10
                        ? const Color(0xFF047857)
                        : const Color(0xFFDC2626)),
              ),
            ),
            const SizedBox(),
            const SizedBox(),
          ],
        ));
      }
      trs.add(TableRow(children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
          child: Text(row.subject,
              style: const TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w800,
                  color: Colors.black)),
        ),
        BNoteCell(value: row.note),
        Center(
          child: Text(
            bulletinFmtRank(rankBySubject[row.subject]),
            style:
                const TextStyle(fontSize: 9, fontWeight: FontWeight.w800),
          ),
        ),
        Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Text(
              bulletinAppreciationSecondaire(row.note),
              style:
                  const TextStyle(fontSize: 8.5, color: Colors.black),
            ),
          ),
        ),
      ]));
    }
    return Table(
      border: TableBorder.all(color: Colors.black, width: 0.8),
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      columnWidths: const <int, TableColumnWidth>{
        0: FlexColumnWidth(2.6),
        1: FixedColumnWidth(56),
        2: FixedColumnWidth(46),
        3: FlexColumnWidth(1.8),
      },
      children: trs,
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 4. SECONDAIRE FR — trimestre consolidé (BulletinSecondairePage1 l.2918)
//    junior (6e/5e) : 8 colonnes ; senior (4e→Tle) : 10 colonnes (+ coef)
// ═══════════════════════════════════════════════════════════════════════════

class _SecSlotRow {
  final String subject;
  final String category;
  final num coefficient;
  final num? int1, int2, ds1, ds2;
  final bool absInt1, absInt2, absDs1, absDs2;
  /// ⭐ 2026-12-24 — ligne « Conduite » : pas de slots INT/DS (affichés « — »),
  ///    hors rang par matière mais comptée dans la moyenne (coef 1).
  final bool isConduct;
  /// ⭐ 2026-12-24 — note imposée (conduite depuis conduct_ledger) : court-
  ///    circuite le calcul slots (INT/DS) qui serait null.
  final num? moyenneOverride;
  const _SecSlotRow({
    required this.subject,
    required this.category,
    required this.coefficient,
    this.int1,
    this.int2,
    this.ds1,
    this.ds2,
    this.absInt1 = false,
    this.absInt2 = false,
    this.absDs1 = false,
    this.absDs2 = false,
    this.isConduct = false,
    this.moyenneOverride,
  });

  num? get moyInter {
    if (moyenneOverride != null) return null;
    final List<num> v = <num>[
      if (int1 != null) int1!,
      if (int2 != null) int2!,
    ];
    return v.isEmpty
        ? null
        : v.fold<num>(0, (num a, num b) => a + b) / v.length;
  }

  num? get moyenne {
    // ⭐ 2026-12-24 — conduite : note imposée (conduct_ledger), pas de slots.
    if (moyenneOverride != null) return moyenneOverride;
    final List<num> v = <num>[
      if (moyInter != null) moyInter!,
      if (ds1 != null) ds1!,
      if (ds2 != null) ds2!,
    ];
    return v.isEmpty
        ? null
        : v.fold<num>(0, (num a, num b) => a + b) / v.length;
  }

  num? get noteCoef => moyenne == null ? null : moyenne! * coefficient;
}

List<_SecSlotRow> bSecRows(BulletinDocsInput input, BStudent s) {
  final List<_SecSlotRow> out = <_SecSlotRow>[];
  for (final MapEntry<String, Map<String, Map<String, dynamic>>> e
      in s.slotsBySubject.entries) {
    final ExamEvaluation? ev = s.evalBySubject[e.key];
    final String name = ev?.subjectName ?? _subjectNameFrom(input, e.key);
    Map<String, dynamic>? r(String slot) => e.value[slot];
    out.add(_SecSlotRow(
      subject: name,
      category: bulletinSubjectCategory(name),
      coefficient: ev?.coefficient ?? 1,
      int1: bNumericScore(r('INT1')),
      int2: bNumericScore(r('INT2')),
      ds1: bNumericScore(r('DS1')),
      ds2: bNumericScore(r('DS2')),
      absInt1: r('INT1')?['isAbsent'] == true,
      absInt2: r('INT2')?['isAbsent'] == true,
      absDs1: r('DS1')?['isAbsent'] == true,
      absDs2: r('DS2')?['isAbsent'] == true,
    ));
  }
  // ⭐ 2026-12-24 — LIGNE « CONDUITE » (coefficient 1, miroir web/PDF) : la
  //    note vient de conduct_ledger (students-batch). Elle entre dans la
  //    moyenne pondérée (Σ note coef / Σ coef) — comme le PDF qui injecte la
  //    matière Conduite dans subjects[] — mais SANS rang de matière (le web
  //    laisse subjectRank null pour la conduite).
  final num? conduct = input.conductScores[s.id];
  if (conduct != null) {
    out.add(_SecSlotRow(
      subject: 'Conduite',
      category: bulletinSubjectCategory('Conduite'),
      coefficient: 1,
      moyenneOverride: conduct,
      isConduct: true,
    ));
  }
  out.sort((a, b) {
    final int c = bulletinCategoryOrder(a.category)
        .compareTo(bulletinCategoryOrder(b.category));
    if (c != 0) return c;
    return a.subject.toLowerCase().compareTo(b.subject.toLowerCase());
  });
  return out;
}

/// ⭐ 2026-12-24 — Moyenne générale du bulletin secondaire consolidé (top-level
/// pour être partagée par la carte ET le rang global) : conduite coefficient 1
/// incluse (la ligne Conduite est ajoutée par bSecRows dès que
/// input.conductScores contient l'élève).
///   junior (6e/5e) : moyenne simple des moyennes (conduite incluse) ;
///   senior (4e → Tle) : Σ(note coef) / Σ(coefficients) (conduite coef 1).
bool secIsJunior(BulletinDocsInput input) {
  final RegExpMatch? m = RegExp(r'(\d+)').firstMatch(input.className);
  final int? n = int.tryParse(m?.group(1) ?? '');
  return n == 6 || n == 5;
}

num secGenAvgOf(BulletinDocsInput input, BStudent s) {
  final bool junior = secIsJunior(input);
  final List<_SecSlotRow> rows = bSecRows(input, s);
  if (junior) {
    final List<num> vals = <num>[
      for (final _SecSlotRow r in rows) if (r.moyenne != null) r.moyenne!,
    ];
    return vals.isNotEmpty
        ? vals.fold<num>(0, (num a, num b) => a + b) / vals.length
        : -1;
  }
  num sumNote = 0;
  num sumCoef = 0;
  for (final _SecSlotRow r in rows) {
    if (r.noteCoef != null) {
      sumNote += r.noteCoef!;
      sumCoef += r.coefficient;
    }
  }
  return sumCoef > 0 ? sumNote / sumCoef : -1;
}

class SecondaireTrimestreBulletinCard extends StatelessWidget {
  const SecondaireTrimestreBulletinCard({
    super.key,
    required this.input,
    required this.student,
    required this.allStudents,
    this.effectif = 0,
    this.rank = 0,
  });

  final BulletinDocsInput input;
  final BStudent student;
  final List<BStudent> allStudents;
  final int effectif;
  final int rank;

  bool _isJunior() => secIsJunior(input);

  num _genAvgOf(BStudent s, bool junior) => secGenAvgOf(input, s);

  @override
  Widget build(BuildContext context) {
    final List<_SecSlotRow> rows = bSecRows(input, student);
    final bool junior = _isJunior();
    final int colCount = junior ? 8 : 10;
    final num genAvg = _genAvgOf(student, junior);
    // Rang dense par matière sur la moyenne (l.1012-1027).
    final Map<String, int> subjectRanks = <String, int>{};
    for (final _SecSlotRow r in rows) {
      if (r.moyenne == null) continue;
      // ⭐ 2026-12-24 — la conduite est HORS rang de matière (miroir web :
      //    subjectRank null pour __conduct__) ; les rangs des AUTRES matières
      //    ne comparent jamais contre une note de conduite d'un autre élève.
      if (r.isConduct) continue;
      int better = 0;
      for (final BStudent other in allStudents) {
        if (other.id == student.id) continue;
        final num? v = _moyOf(other, r.subject);
        if (v != null && v > r.moyenne!) better++;
      }
      subjectRanks[r.subject] = better + 1;
    }

    return BulletinSheet(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          BulletinContextBar(lines: <String>[
            'Année: ${input.yearLabel} · ${input.periodLabel} · Classe: ${input.className}',
            'Élève: ${student.name} · Matricule: ${student.matricule ?? '—'} · '
                'Bulletin trimestriel (Interrogations écrites 1 & 2 + Devoirs surveillés 1 & 2)',
          ]),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                BulletinInfoHeader(
                  yearLabel: input.yearLabel,
                  periodLabel: input.periodLabel,
                  className: input.className,
                  thirdLabel: 'Trimestre',
                  studentName: student.name,
                  matricule: student.matricule,
                  effectif: effectif,
                  rankLabel: bulletinFmtRank(rank > 0 ? rank : null,
                      feminine: '${student.gender}'.toUpperCase() == 'F'),
                ),
                const SizedBox(height: 8),
                bulletinScrollable(
                    _buildTable(rows, junior, colCount, subjectRanks),
                    minWidth: junior ? 720 : 880),
                BNavyBanner(
                  label: 'Moyenne trimestrielle',
                  value: genAvg >= 0 ? genAvg.toStringAsFixed(2) : '—',
                  rankText: rank > 0
                      ? 'Rang : ${bulletinFmtRank(rank)} / $effectif'
                      : null,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Moyenne d\u2019interrogation = (Interro 1 + Interro 2) / 2 · '
                  'Moyenne = (Moy. interros + Devoir 1 + Devoir 2) / 3 · '
                  'Note coefficient = Moyenne × Coefficient',
                  style: TextStyle(
                      fontSize: 7.5,
                      fontStyle: FontStyle.italic,
                      color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  num? _moyOf(BStudent s, String subject) {
    for (final _SecSlotRow r in bSecRows(input, s)) {
      if (r.subject == subject) return r.moyenne;
    }
    return null;
  }

  Widget _head(String label, {double fontSize = 8.5}) => Container(
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 3),
      alignment: Alignment.center,
      color: Colors.white,
      child: Text(label,
          textAlign: TextAlign.center,
          style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w900,
              color: Colors.black)));

  Widget _subHead(String label) => Container(
      padding: const EdgeInsets.symmetric(vertical: 3),
      alignment: Alignment.center,
      decoration: const BoxDecoration(
          border: Border(
              left: BorderSide(color: Colors.black, width: 0.8),
              top: BorderSide(color: Colors.black, width: 0.8)),
          color: Colors.white),
      child: Text(label,
          style: const TextStyle(
              fontSize: 7.5,
              fontWeight: FontWeight.w900,
              color: Colors.black)));

  Widget _slotCell(num? v, bool absent) {
    if (absent) {
      return const Center(
          child: Text('ABS',
              style: TextStyle(
                  fontSize: 7,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFFDC2626))));
    }
    return BNoteCell(value: v);
  }

  List<Widget> _pad(int from, int to) => <Widget>[
        for (int i = from; i < to; i++) const SizedBox.shrink(),
      ];

  Widget _buildTable(List<_SecSlotRow> rows, bool junior, int colCount,
      Map<String, int> subjectRanks) {
    final List<TableRow> trs = <TableRow>[
      TableRow(
        decoration: const BoxDecoration(color: Colors.white),
        children: <Widget>[
          _head('Discipline'),
          Column(children: <Widget>[
            Container(
                padding:
                    const EdgeInsets.symmetric(vertical: 2, horizontal: 3),
                alignment: Alignment.center,
                child: const Text('Interrogation écrite',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 7.5,
                        fontWeight: FontWeight.w900,
                        color: Colors.black))),
            Row(children: <Widget>[
              Expanded(child: _subHead('Interro. 1')),
              Expanded(child: _subHead('Interro. 2')),
            ]),
          ]),
          _head('Moy. interros'),
          Column(children: <Widget>[
            Container(
                padding:
                    const EdgeInsets.symmetric(vertical: 2, horizontal: 3),
                alignment: Alignment.center,
                child: const Text('Devoir surveillé',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 7.5,
                        fontWeight: FontWeight.w900,
                        color: Colors.black))),
            Row(children: <Widget>[
              Expanded(child: _subHead('Devoir 1')),
              Expanded(child: _subHead('Devoir 2')),
            ]),
          ]),
          _head('Moyenne'),
          if (!junior) _head('Coef.'),
          if (!junior) _head('Note coef.'),
          _head('Rang'),
          _head('Appréciation'),
          _head('Sign.'),
        ],
      ),
    ];
    String lastCat = '';
    num totalCoef = 0;
    num totalNoteCoef = 0;
    for (final _SecSlotRow r in rows) {
      if (r.category != lastCat) {
        lastCat = r.category;
        final List<num> vals = <num>[
          for (final _SecSlotRow r2 in rows)
            if (r2.category == r.category && r2.moyenne != null) r2.moyenne!,
        ];
        final num catAvg = vals.isNotEmpty
            ? vals.fold<num>(0, (num a, num b) => a + b) / vals.length
            : -1;
        // Ligne de bilan catégorie : moyenne du groupe sous « Moyenne »
        // (col 4) — cellules exactes = colCount.
        trs.add(TableRow(
          decoration: const BoxDecoration(color: Color(0xFFF1F5F9)),
          children: <Widget>[
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
              child: Text(bulletinCategoryLabel(r.category),
                  style: const TextStyle(
                      fontSize: 8.5,
                      fontWeight: FontWeight.w900,
                      color: Colors.black)),
            ),
            ..._pad(1, 4),
            Container(
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                catAvg >= 0 ? catAvg.toStringAsFixed(2) : '—',
                style: TextStyle(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w900,
                    color: catAvg >= 10
                        ? const Color(0xFF047857)
                        : const Color(0xFFDC2626)),
              ),
            ),
            ..._pad(5, colCount),
          ],
        ));
      }
      if (!junior) {
        totalCoef += r.coefficient;
        if (r.noteCoef != null) totalNoteCoef += r.noteCoef!;
      }
      trs.add(TableRow(children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
          child: Text(r.subject,
              style: const TextStyle(
                  fontSize: 8.5,
                  fontWeight: FontWeight.w800,
                  color: Colors.black)),
        ),
        Row(children: <Widget>[
          Expanded(child: _slotCell(r.int1, r.absInt1)),
          Expanded(
              child: Container(
                  decoration: const BoxDecoration(
                      border: Border(
                          left:
                              BorderSide(color: Colors.black, width: 0.8))),
                  child: _slotCell(r.int2, r.absInt2))),
        ]),
        BNoteCell(value: r.moyInter, bold: true),
        Row(children: <Widget>[
          Expanded(child: _slotCell(r.ds1, r.absDs1)),
          Expanded(
              child: Container(
                  decoration: const BoxDecoration(
                      border: Border(
                          left:
                              BorderSide(color: Colors.black, width: 0.8))),
                  child: _slotCell(r.ds2, r.absDs2))),
        ]),
        BNoteCell(value: r.moyenne, bold: true),
        if (!junior)
          Center(
              child: Text(
                  r.coefficient % 1 == 0
                      ? r.coefficient.toInt().toString()
                      : '${r.coefficient}',
                  style: const TextStyle(
                      fontSize: 9, fontWeight: FontWeight.w800))),
        if (!junior) BNoteCell(value: r.noteCoef, bold: true),
        Center(
          child: Text(
            bulletinFmtRank(subjectRanks[r.subject]),
            style: const TextStyle(
                fontSize: 8.5, fontWeight: FontWeight.w800),
          ),
        ),
        Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              bulletinAppreciationSecondaire(r.moyenne),
              style:
                  const TextStyle(fontSize: 7.5, color: Colors.black),
            ),
          ),
        ),
        const SizedBox(height: 20),
      ]));
    }
    if (!junior) {
      // Totaux : Total des coefficients (col 5) + Total des moyennes × coef
      // (col 6) — l.3092-3104.
      trs.add(TableRow(
        decoration: const BoxDecoration(color: Color(0xFFF8FAFC)),
        children: <Widget>[
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
            alignment: Alignment.centerLeft,
            child: const Text('Totaux',
                style: TextStyle(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w900,
                    color: Colors.black)),
          ),
          ..._pad(1, 5),
          Center(
              child: Text(
                  totalCoef % 1 == 0
                      ? totalCoef.toInt().toString()
                      : '$totalCoef',
                  style: const TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w900,
                      color: Colors.black))),
          Center(
              child: Text(totalNoteCoef.toStringAsFixed(2),
                  style: const TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w900,
                      color: Colors.black))),
          ..._pad(7, colCount),
        ],
      ));
    }
    return Table(
      border: TableBorder.all(color: Colors.black, width: 0.8),
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      columnWidths: <int, TableColumnWidth>{
        0: const FlexColumnWidth(2.4),
        1: const FixedColumnWidth(84),
        2: const FixedColumnWidth(46),
        3: const FixedColumnWidth(84),
        4: const FixedColumnWidth(44),
        5: const FixedColumnWidth(34),
        6: const FixedColumnWidth(46),
        7: const FixedColumnWidth(36),
        8: const FlexColumnWidth(1.6),
        9: const FixedColumnWidth(36),
      },
      children: trs,
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 5. PISTE ANGLOPHONE — BulletinAnglophonePage1 (l.3312-3477) — 10 colonnes
// ═══════════════════════════════════════════════════════════════════════════

/// Ligne matière du report card EN.
class _EnRow {
  final String subject;
  final num? firstCA, secondCA, exam;
  final bool absent;
  final bool sick;
  const _EnRow({
    required this.subject,
    this.firstCA,
    this.secondCA,
    this.exam,
    this.absent = false,
    this.sick = false,
  });

  num? get total {
    final List<num> v = <num>[
      if (firstCA != null) firstCA!,
      if (secondCA != null) secondCA!,
      if (exam != null) exam!,
    ];
    return v.isEmpty ? null : v.fold<num>(0, (num a, num b) => a + b);
  }
}

/// Composante EN d'une évaluation : FCA→CA1 · SCA→CA2 · EXAM→EXAM.
String? bEnComponent(ExamEvaluation? ev) {
  if (ev == null) return null;
  final String c =
      '${ev.evaluationTypeCode ?? ev.evaluationTypeName ?? ''}'
          .toUpperCase()
          .trim();
  if (c.contains('FIRST') || c == 'FCA' || c.contains('CA1')) return 'CA1';
  if (c.contains('SECOND') || c == 'SCA' || c.contains('CA2')) return 'CA2';
  if (c.contains('EXAM')) return 'EXAM';
  return null;
}

List<_EnRow> bEnRows(BulletinDocsInput input, BStudent s) {
  final Map<String, Map<String, (ExamEvaluation, Map<String, dynamic>?)>>
      bySubj = <String, Map<String, (ExamEvaluation, Map<String, dynamic>?)>>{};
  for (final MapEntry<String, Map<String, dynamic>> e in s.bySubject.entries) {
    final String? comp = bEnComponent(s.evalBySubject[e.key]);
    if (comp == null) continue;
    bySubj.putIfAbsent(e.key,
            () => <String, (ExamEvaluation, Map<String, dynamic>?)>{})[comp] =
        (s.evalBySubject[e.key]!, e.value);
  }
  final List<_EnRow> out = <_EnRow>[];
  for (final MapEntry<String,
          Map<String, (ExamEvaluation, Map<String, dynamic>?)>> e
      in bySubj.entries) {
    final ExamEvaluation ev0 =
        (e.value['CA1'] ?? e.value['CA2'] ?? e.value['EXAM'])!.$1;
    final Map<String, dynamic>? r1 = e.value['CA1']?.$2;
    final Map<String, dynamic>? r2 = e.value['CA2']?.$2;
    final Map<String, dynamic>? re = e.value['EXAM']?.$2;
    out.add(_EnRow(
      subject: ev0.subjectName ?? _subjectNameFrom(input, e.key),
      firstCA: bNumericScore(r1),
      secondCA: bNumericScore(r2),
      exam: bNumericScore(re),
      absent: r1?['isAbsent'] == true ||
          r2?['isAbsent'] == true ||
          re?['isAbsent'] == true,
      sick: '${r1?['absenceType'] ?? ''}'.toUpperCase() == 'SICK' ||
          '${r2?['absenceType'] ?? ''}'.toUpperCase() == 'SICK' ||
          '${re?['absenceType'] ?? ''}'.toUpperCase() == 'SICK',
    ));
  }
  out.sort((a, b) =>
      a.subject.toLowerCase().compareTo(b.subject.toLowerCase()));
  return out;
}

class AnglophoneReportCard extends StatelessWidget {
  const AnglophoneReportCard({
    super.key,
    required this.input,
    required this.student,
    required this.allStudents,
    this.effectif = 0,
    this.rank = 0,
  });

  final BulletinDocsInput input;
  final BStudent student;
  final List<BStudent> allStudents;
  final int effectif;
  final int rank;

  @override
  Widget build(BuildContext context) {
    final List<_EnRow> rows = bEnRows(input, student);
    num sum = 0;
    int count = 0;
    for (final _EnRow r in rows) {
      final num? t = r.total;
      if (t != null) {
        sum += t;
        count++;
      }
    }
    final num pupilAvg = count > 0 ? sum / count : -1;
    // Statistiques classe par matière (highest/lowest/position l.266-282).
    final Map<String, List<num>> classTotals = <String, List<num>>{};
    for (final BStudent other in allStudents) {
      for (final _EnRow r in bEnRows(input, other)) {
        final num? t = r.total;
        if (t != null) classTotals.putIfAbsent(r.subject, () => <num>[]).add(t);
      }
    }

    return BulletinSheet(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          BulletinContextBar(lines: <String>[
            'Session: ${input.yearLabel} · ${input.periodLabel} · Class: ${input.className}',
            'Pupil: ${student.name} · Admission N°: ${student.matricule ?? '—'} · '
                'Report Card (1st CA + 2nd CA + Exam)',
          ]),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _pupilForm(pupilAvg),
                const SizedBox(height: 8),
                bulletinScrollable(_buildTable(rows, classTotals),
                    minWidth: 900),
                Container(
                  decoration: const BoxDecoration(color: Color(0xFFE2E8F0)),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  child: Row(
                    children: <Widget>[
                      const Expanded(
                        flex: 9,
                        child: Text('Pupil\u2019s Average',
                            style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w900,
                                color: Colors.black)),
                      ),
                      Expanded(
                        flex: 2,
                        child: Text(
                          pupilAvg >= 0
                              ? pupilAvg.toStringAsFixed(2)
                              : '—',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF1D4ED8)),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                if (pupilAvg >= 0)
                  Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFDBEAFE),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        'Overall Appreciation: ${bulletinEnRemark(pupilAvg)} '
                        '(${bulletinEnGrade(pupilAvg)})',
                        style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF1D4ED8)),
                      ),
                    ),
                  ),
                const SizedBox(height: 6),
                const Text(
                  'Grading scale: A+ (90–100) · A (80–89) · B (70–79) · '
                  'C (60–69) · D (50–59) · F (below 50)',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 7.5,
                      fontStyle: FontStyle.italic,
                      color: HelmPalette.graphite500),
                ),
                const SizedBox(height: 10),
                _classSummary(rows),
                const SizedBox(height: 10),
                _signatures(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _pupilForm(num pupilAvg) {
    Widget cell(String label, String value, {int flex = 1}) => Expanded(
          flex: flex,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(label.toUpperCase(),
                    style: const TextStyle(
                        fontSize: 7,
                        fontWeight: FontWeight.w900,
                        color: HelmPalette.graphite700)),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.only(bottom: 2),
                  // ⭐ Flutter n'a pas BorderStyle.dashed (réservé au paquet
                  //    pdf) — soulignement pointillé via CustomPainter.
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(value,
                          style: const TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: Colors.black)),
                      const SizedBox(height: 2),
                      const _DashedLine(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
    int age = 0;
    final DateTime? bd = DateTime.tryParse(student.birthDate ?? '');
    if (bd != null) {
      age = (DateTime.now().difference(bd).inDays / 365.25).floor();
    }
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.black, width: 0.8),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        children: <Widget>[
          Row(children: <Widget>[
            cell('Name of pupil', student.name, flex: 4),
          ]),
          Row(children: <Widget>[
            cell('Age', age > 0 ? '$age' : '—'),
            cell('Class', input.className),
            cell('Position', bulletinEnOrdinal(rank > 0 ? rank : null)),
            cell('Admission N°', student.matricule ?? '—'),
          ]),
          Row(children: <Widget>[
            cell('Session', input.yearLabel, flex: 2),
            cell('Pupil\u2019s average',
                pupilAvg >= 0 ? '${pupilAvg.toStringAsFixed(2)} / 100' : '—',
                flex: 2),
          ]),
        ],
      ),
    );
  }

  Widget _buildTable(List<_EnRow> rows, Map<String, List<num>> classTotals) {
    Widget head(String label) => Container(
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 3),
        alignment: Alignment.center,
        color: const Color(0xFF0A2A5E),
        child: Text(label,
            textAlign: TextAlign.center,
            style: const TextStyle(
                fontSize: 7.5,
                fontWeight: FontWeight.w900,
                color: Colors.white)));
    final List<TableRow> trs = <TableRow>[
      TableRow(
        decoration: const BoxDecoration(color: Color(0xFF0A2A5E)),
        children: <Widget>[
          head('Subjects'),
          head('1st CA /20'),
          head('2nd CA /20'),
          head('Exam /60'),
          head('Total /100'),
          head('Highest in class'),
          head('Lowest in class'),
          head('Posi-tion'),
          head('Grade'),
          head('Remark'),
        ],
      ),
    ];
    for (final _EnRow row in rows) {
      final num? total = row.total;
      final List<num> classV = classTotals[row.subject] ?? const <num>[];
      final num highest = classV.isNotEmpty
          ? classV.reduce((num a, num b) => a > b ? a : b)
          : -1;
      final num lowest = classV.isNotEmpty
          ? classV.reduce((num a, num b) => a < b ? a : b)
          : -1;
      int position = 0;
      if (total != null) {
        int better = 0;
        for (final num v in classV) {
          if (v > total) better++;
        }
        position = better + 1;
      }
      final Color gradeColor = total == null
          ? Colors.black
          : (total >= 80
              ? const Color(0xFF047857)
              : (total >= 50
                  ? const Color(0xFFB45309)
                  : const Color(0xFFDC2626)));
      Widget txt(String t,
          {Color color = Colors.black,
          double fontSize = 8.5,
          FontWeight w = FontWeight.w800}) {
        return Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          child: Text(t,
              textAlign: TextAlign.center,
              style:
                  TextStyle(fontSize: fontSize, fontWeight: w, color: color)),
        );
      }

      Widget comp(num? v) {
        if (row.absent && v == null) {
          return txt(row.sick ? 'SICK' : 'ABSENT',
              color: row.sick
                  ? const Color(0xFF7C3AED)
                  : const Color(0xFFDC2626),
              fontSize: 7);
        }
        return txt(v == null ? '—' : v.toString(),
            color: v == null ? const Color(0xFF94A3B8) : Colors.black);
      }

      trs.add(TableRow(
        decoration: BoxDecoration(
            color:
                trs.length.isOdd ? const Color(0xFFF8FAFC) : Colors.white),
        children: <Widget>[
          Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
            child: Text(row.subject,
                style: const TextStyle(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.black)),
          ),
          comp(row.firstCA),
          comp(row.secondCA),
          comp(row.exam),
          Container(
            color: const Color(0xFFF1F5F9),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              total == null ? '—' : total.toStringAsFixed(1),
              style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w900,
                  color: total == null
                      ? const Color(0xFF94A3B8)
                      : const Color(0xFF1D4ED8)),
            ),
          ),
          txt(highest >= 0 ? highest.toStringAsFixed(1) : '—'),
          txt(lowest >= 0 ? lowest.toStringAsFixed(1) : '—'),
          txt(bulletinEnOrdinal(position)),
          txt(bulletinEnGrade(total),
              color: gradeColor, fontSize: 9, w: FontWeight.w900),
          txt(bulletinEnRemark(total)),
        ],
      ));
    }
    return Table(
      border: TableBorder.all(color: Colors.black, width: 0.8),
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      columnWidths: const <int, TableColumnWidth>{
        0: FlexColumnWidth(2.2),
        1: FixedColumnWidth(48),
        2: FixedColumnWidth(48),
        3: FixedColumnWidth(48),
        4: FixedColumnWidth(50),
        5: FixedColumnWidth(50),
        6: FixedColumnWidth(50),
        7: FixedColumnWidth(40),
        8: FixedColumnWidth(38),
        9: FlexColumnWidth(1.6),
      },
      children: trs,
    );
  }

  Widget _classSummary(List<_EnRow> rows) {
    num obtainable = 0;
    num obtained = 0;
    for (final _EnRow r in rows) {
      obtainable += 100;
      final num? t = r.total;
      if (t != null) obtained += t;
    }
    Widget cell(String label, String value) => Expanded(
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: const Color(0xFF0A2A5E),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Column(
              children: <Widget>[
                Text(label,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 7.5,
                        fontWeight: FontWeight.w900,
                        color: Colors.white70)),
                const SizedBox(height: 3),
                Text(value,
                    style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                        color: Colors.white)),
              ],
            ),
          ),
        );
    return Row(
      children: <Widget>[
        cell('Mark Obtainable',
            obtainable > 0 ? obtainable.toStringAsFixed(0) : '—'),
        const SizedBox(width: 6),
        cell('Mark Obtained',
            obtained > 0 ? obtained.toStringAsFixed(2) : '—'),
        const SizedBox(width: 6),
        cell('No in Class', '${rows.length}'),
      ],
    );
  }

  Widget _signatures() {
    Widget sig(String label, String name) => Expanded(
          child: Column(
            children: <Widget>[
              Container(
                height: 44,
                width: double.infinity,
                decoration: const BoxDecoration(
                  border: Border(
                      bottom: BorderSide(color: Colors.black, width: 1)),
                ),
                alignment: Alignment.bottomLeft,
                padding: const EdgeInsets.only(bottom: 2, left: 2),
                child: Text(name,
                    style: const TextStyle(
                        fontSize: 8,
                        fontWeight: FontWeight.w700,
                        color: HelmPalette.graphite700)),
              ),
              const SizedBox(height: 3),
              Text(label,
                  style: const TextStyle(
                      fontSize: 8,
                      fontWeight: FontWeight.w900,
                      color: Colors.black)),
            ],
          ),
        );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: <Widget>[
        sig('Class Teacher', 'Signature'),
        const SizedBox(width: 10),
        sig('Headmaster(mistress)', 'Signature'),
        const SizedBox(width: 10),
        sig('Parent / Guardian', 'Name & Signature'),
      ],
    );
  }
}

/// ⭐ Ligne pointillée horizontale — Flutter n'offre pas BorderStyle.dashed
/// pour les BorderSide (c'est une constante du paquet pdf). Utilisée pour les
/// soulignements de formulaire des documents primaires.
class _DashedLine extends StatelessWidget {
  const _DashedLine({this.color = const Color(0xFF94A3B8), this.height = 1});

  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(painter: _DashedLinePainter(color)),
    );
  }
}

class _DashedLinePainter extends CustomPainter {
  const _DashedLinePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const double dashWidth = 3;
    const double gapWidth = 2;
    final Paint p = Paint()
      ..color = color
      ..strokeWidth = size.height;
    final double y = size.height / 2;
    double x = 0;
    while (x < size.width) {
      final double end = (x + dashWidth).clamp(0.0, size.width);
      canvas.drawLine(Offset(x, y), Offset(end, y), p);
      x += dashWidth + gapWidth;
    }
  }

  @override
  bool shouldRepaint(_DashedLinePainter oldDelegate) =>
      oldDelegate.color != color;
}
