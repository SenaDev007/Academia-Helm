import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/api/api_client.dart';
import '../../core/api/api_exception.dart';
// ⭐ 2026-12-12 — modèle RetakeSheetData partagé (rattrapage)
import '../school/exams/exams_repository.dart' show RetakeSheetData;

// ═══════════════════════════════════════════════════════════════════════════
// Repository du PORTAIL ENSEIGNANT — endpoints NestJS DIRECTS (sans /api),
// identiques à ceux consommés par la web-app `/app/teacher` :
//
//   • GET  /pedagogy-space/my-classes?teacherId&academicYearId
//   • GET  /pedagogy-space/seminar-config/my-assignment?teacherId&academicYearId
//   • GET  /pedagogy/teacher-profiles?academicYearId
//   • GET  /pedagogy/teacher-class-assignments?teacherId&academicYearId
//   • GET  /timetables?academicYearId          + GET /timetables/:id
//   • GET  /pedagogy/annual-plans?academicYearId&classLevel
//   • GET  /pedagogy/annual-plans/export-pdf?academicYearId&classLevel
//   • GET  /pedagogy-space/homeworks?teacherId&academicYearId[&taskType][&classId]
//   • GET  /pedagogy-space/homeworks/:id/students
//   • PUT  /pedagogy-space/task-students/:id      (statut / score / appréciation)
//   • GET  /pedagogy-space/notebook-checks?teacherId&academicYearId
//   • GET  /pedagogy-space/activity-stats?teacherId&academicYearId
//   • GET  /pedagogy-space/student-engagement?teacherId&academicYearId
//   • GET  /exam-preparation/pending?teacherId&academicYearId
//   • GET  /exam-preparation/blocks?teacherId&academicYearId
//   • POST /exam-preparation/blocks               (création bloc + squelettes)
//   • GET  /exam-preparation/blocks/:id           + PUT /exam-preparation/sheets/:id
//   • POST /exam-preparation/blocks/:id/submit    + /send-to-secretariat
//   • GET  /exam-preparation/catalogue?academicYearId
//   • GET  /institutional-exams/evaluations?academicYearId&teacherId
//   • GET  /institutional-exams/grades/evaluation/:id
//   • POST /institutional-exams/grades/evaluation/:id/bulk
//   • POST /institutional-exams/evaluations/:id/open
//
// Analyse défensive partout (réponses flexibles du backend).
// ═══════════════════════════════════════════════════════════════════════════

String? _s(dynamic v) => v == null ? null : v.toString();
num _n(dynamic v) => v is num ? v : (num.tryParse(v?.toString() ?? '') ?? 0);
bool _b(dynamic v) => v == true || v.toString().toLowerCase() == 'true';
List<dynamic> _list(dynamic v) {
  if (v is List<dynamic>) return v;
  if (v is Map<String, dynamic>) {
    final dynamic inner = v['data'] ?? v['items'] ?? v['entries'] ?? v['sessions'];
    if (inner is List<dynamic>) return inner;
  }
  return const <dynamic>[];
}

Map<String, dynamic> _map(dynamic v) =>
    v is Map<String, dynamic> ? v : const <String, dynamic>{};

// ═══════════════════════════════════════════════════════════════════════════
// MODÈLES
// ═══════════════════════════════════════════════════════════════════════════

/// Classe assignée — miroir de la réponse `GET /pedagogy-space/my-classes`.
/// ⭐ 2026-12-14 (parité piste anglophone web MyClassesTab) — chaque matière
///    expose `subjectLanguage` ('FR'/'EN'/null — null = héritage FR) pour le
///    filtrage de piste côté client (web : garde si 'EN' ou vide).
class TeacherClass {
  final String classId;
  final String className;
  final String schoolLevelName;
  final String schoolLevelCode;
  final int totalStudents;
  final int boys;
  final int girls;
  final List<({String id, String name, String? language})> subjects;

  const TeacherClass({
    required this.classId,
    required this.className,
    required this.schoolLevelName,
    required this.schoolLevelCode,
    required this.totalStudents,
    required this.boys,
    required this.girls,
    required this.subjects,
  });

  factory TeacherClass.fromJson(Map<String, dynamic> j) => TeacherClass(
        classId: _s(j['classId'] ?? j['id']) ?? '',
        className: _s(j['className'] ?? j['name']) ?? '',
        schoolLevelName: _s(j['schoolLevelName']) ?? '',
        schoolLevelCode: _s(j['schoolLevelCode']) ?? '',
        totalStudents: _n(j['totalStudents']).toInt(),
        boys: _n(j['boys']).toInt(),
        girls: _n(j['girls']).toInt(),
        subjects: _list(j['subjects'])
            .whereType<Map<String, dynamic>>()
            .map((Map<String, dynamic> s) => (
                  id: _s(s['subjectId']) ?? '',
                  name: _s(s['subjectName']) ?? '',
                  language: _s(s['subjectLanguage'] ??
                      _map(s['subject'])['language']),
                ))
            .toList(),
      );

  /// Matières filtrées par piste — règle web MyClassesTab.tsx :82-100 :
  ///   • piste EN → garde `subjectLanguage == 'EN'` ou non marquée (null);
  ///   • piste FR (ou compte transverse) → aucune restriction (FR + NULL).
  List<({String id, String name, String? language})> subjectsForTrack(
      String? track) {
    if (track != 'EN') return subjects;
    return subjects
        .where((final s) => s.language == null || s.language == 'EN')
        .toList();
  }

  /// Miroir `useSecondaryOnlyUser` (web) : toutes les classes SECOND ?
  bool get isSecondary =>
      RegExp('SECOND|COLLEGE|LYCEE', caseSensitive: false)
          .hasMatch(schoolLevelName);
}

/// Bannière semainier — `GET /pedagogy-space/seminar-config/my-assignment`.
class SemainierAssignment {
  final String? weekLabel;
  final String? startDate;
  final String? endDate;
  final String status;
  final bool isCurrent;

  const SemainierAssignment({
    this.weekLabel,
    this.startDate,
    this.endDate,
    required this.status,
    required this.isCurrent,
  });

  factory SemainierAssignment.from(Map<String, dynamic> j,
      {required bool current}) {
    return SemainierAssignment(
      weekLabel: _s(j['weekLabel'] ?? j['label'] ?? j['name']),
      startDate: _s(j['startDate'] ?? j['start']),
      endDate: _s(j['endDate'] ?? j['end']),
      status: (_s(j['status']) ?? '').toUpperCase(),
      isCurrent: current,
    );
  }
}

/// Entrée d'emploi du temps de l'enseignant (filtrée comme le web).
class TeacherTimetableEntry {
  final String id;
  final int dayOfWeek;
  final String startTime;
  final String endTime;
  final String? subjectName;
  final String? subjectCode;
  final String? className;
  final String? officialClassId;
  final bool isGlobal;
  final String? roomName;
  final String? notes;
  final String? step;

  /// ⭐ 2026-12-16 — PARITÉ WEB : EDT parent (TimetableView web l.44-45 —
  ///    schoolLevelId pour fetcher la config de la grille complète).
  final String? subjectId;
  final String? teacherName;
  final String? schoolLevelId;

  const TeacherTimetableEntry({
    required this.id,
    required this.dayOfWeek,
    required this.startTime,
    required this.endTime,
    this.subjectName,
    this.subjectCode,
    this.className,
    this.officialClassId,
    required this.isGlobal,
    this.roomName,
    this.notes,
    this.step,
    this.subjectId,
    this.teacherName,
    this.schoolLevelId,
  });

  factory TeacherTimetableEntry.from(Map<String, dynamic> e,
      {String? schoolLevelId}) {
    final Map<String, dynamic> cls = _map(e['class']);
    final Map<String, dynamic> tch = _map(e['teacher']);
    return TeacherTimetableEntry(
      id: _s(e['id']) ?? '',
      dayOfWeek: _n(e['dayOfWeek']).toInt(),
      startTime: _s(e['startTime']) ?? '',
      endTime: _s(e['endTime']) ?? '',
      subjectName: _s(_map(e['subject'])['name'] ?? e['subjectName']),
      subjectCode: _s(_map(e['subject'])['code'] ?? e['subjectCode']),
      subjectId: _s(_map(e['subject'])['id'] ?? e['subjectId']),
      className: _s(cls['name'] ?? e['className']),
      officialClassId: _s(cls['officialClassId'] ?? e['officialClassId']),
      isGlobal: _s(e['classId']) == null || (_s(e['classId']) ?? '').isEmpty,
      roomName: _s(_map(e['room'])['name'] ?? e['roomName']),
      teacherName: _s(_map(e['teacher'])['id']) != null
          ? <String>[
              _s(tch['firstName']) ?? '',
              _s(tch['lastName']) ?? '',
            ].where((String x) => x.isNotEmpty).join(' ')
          : null,
      notes: _s(e['notes']),
      step: _s(e['step']),
      schoolLevelId: schoolLevelId,
    );
  }

  String get timeRange =>
      '${_hhmm(startTime)}–${_hhmm(endTime)}';

  static String _hhmm(String raw) {
    if (raw.length >= 5) return raw.substring(0, 5);
    return raw;
  }
}

/// Résultat complet du chargement EDT (entries + classes pour le switcher).
class TeacherTimetableData {
  final List<TeacherTimetableEntry> entries;
  final List<({String id, String name})> teacherClasses;

  const TeacherTimetableData({required this.entries, required this.teacherClasses});
}

/// Plan annuel officiel — `GET /pedagogy/annual-plans`.
class AnnualPlan {
  final String id;
  final String classLevel;
  final int trimester;
  final String month;
  final String week;
  final String domain;
  final String? subDomain;
  final String content;
  final bool isCustom;

  const AnnualPlan({
    required this.id,
    required this.classLevel,
    required this.trimester,
    required this.month,
    required this.week,
    required this.domain,
    this.subDomain,
    required this.content,
    required this.isCustom,
  });

  factory AnnualPlan.fromJson(Map<String, dynamic> j) => AnnualPlan(
        id: _s(j['id']) ?? '',
        classLevel: _s(j['classLevel']) ?? '',
        trimester: _n(j['trimester']).toInt(),
        month: _s(j['month']) ?? '',
        week: _s(j['week']) ?? '',
        domain: _s(j['domain']) ?? '',
        subDomain: _s(j['subDomain']),
        content: _s(j['content']) ?? '',
        isCustom: _b(j['isCustom']),
      );
}

/// Tâche / devoir — `GET /pedagogy-space/homeworks` (+ stats par statut).
class TeacherTask {
  final String id;
  final String title;
  final String? description;
  final String taskType;
  final String? dueDate;
  final String? className;
  final String? classId;
  final String? subjectName;
  final String? subjectId;
  final num? maxScore;
  final String? presentationDate;
  final String? observations;
  final int totalStudents;
  final int done;
  final int notDone;
  final int pending;
  final int late;
  final int incomplete;
  final int toRedo;
  final int recited;
  final int notRecited;
  final int presented;
  final int notPresented;

  const TeacherTask({
    required this.id,
    required this.title,
    this.description,
    required this.taskType,
    this.dueDate,
    this.className,
    this.classId,
    this.subjectName,
    this.subjectId,
    this.maxScore,
    this.presentationDate,
    this.observations,
    required this.totalStudents,
    required this.done,
    required this.notDone,
    required this.pending,
    required this.late,
    required this.incomplete,
    required this.toRedo,
    required this.recited,
    required this.notRecited,
    required this.presented,
    required this.notPresented,
  });

  factory TeacherTask.fromJson(Map<String, dynamic> j) {
    final Map<String, dynamic> cls = _map(j['class']);
    final Map<String, dynamic> sub = _map(j['subject']);
    int c(dynamic v) => _n(v).toInt();
    return TeacherTask(
      id: _s(j['id']) ?? '',
      title: _s(j['title']) ?? '',
      description: _s(j['description']),
      taskType: _s(j['taskType']) ?? 'HOMEWORK',
      dueDate: _s(j['dueDate']),
      className: _s(cls['name'] ?? j['className']),
      classId: _s(cls['id'] ?? j['classId']),
      subjectName: _s(sub['name'] ?? j['subjectName']),
      subjectId: _s(sub['id'] ?? j['subjectId']),
      maxScore: j['maxScore'] == null ? null : _n(j['maxScore']),
      presentationDate: _s(j['presentationDate']),
      observations: _s(j['observations']),
      totalStudents: c(j['totalStudents']),
      done: c(j['done']),
      notDone: c(j['notDone']),
      pending: c(j['pending']),
      late: c(j['late']),
      incomplete: c(j['incomplete']),
      toRedo: c(j['toRedo']),
      recited: c(j['recited']),
      notRecited: c(j['notRecited']),
      presented: c(j['presented']),
      notPresented: c(j['notPresented']),
    );
  }
}

/// Suivi par élève — `GET /pedagogy-space/homeworks/:id/students`.
class TaskStudentRow {
  final String id;
  final String studentId;
  final String fullName;
  final String? matricule;
  final String status;
  final num? score;
  final String? appreciation;
  final String? observation;

  const TaskStudentRow({
    required this.id,
    required this.studentId,
    required this.fullName,
    this.matricule,
    required this.status,
    this.score,
    this.appreciation,
    this.observation,
  });

  factory TaskStudentRow.fromJson(Map<String, dynamic> j) => TaskStudentRow(
        id: _s(j['id']) ?? '',
        studentId: _s(j['studentId']) ?? '',
        fullName: _s(j['studentName'] ??
                ((j['studentLastName'] != null || j['studentFirstName'] != null)
                    ? '${j['studentLastName'] ?? ''} ${j['studentFirstName'] ?? ''}'
                    : null)) ??
            _s(j['student'] is Map<String, dynamic>
                ? ((j['student'] as Map<String, dynamic>)['lastName'] ?? '') +
                    ' ' +
                    ((j['student'] as Map<String, dynamic>)['firstName'] ?? '')
                : null) ??
            '',
        matricule: _s(j['matricule']),
        status: _s(j['status']) ?? 'PENDING',
        score: j['score'] == null ? null : _n(j['score']),
        appreciation: _s(j['appreciation']),
        observation: _s(j['observation']),
      );
}

/// Stats d'activité — `GET /pedagogy-space/activity-stats`.
class TaskActivityStats {
  final int totalTasks;
  final int totalStudents;
  final num averageParticipation;
  final int studentsAtRiskCount;
  final List<({String name, num participation, num? averageScore, List<String> alerts})>
      studentsAtRisk;

  const TaskActivityStats({
    required this.totalTasks,
    required this.totalStudents,
    required this.averageParticipation,
    required this.studentsAtRiskCount,
    required this.studentsAtRisk,
  });

  factory TaskActivityStats.fromJson(Map<String, dynamic> j) =>
      TaskActivityStats(
        totalTasks: _n(j['totalTasks']).toInt(),
        totalStudents: _n(j['totalStudents']).toInt(),
        averageParticipation: _n(j['averageParticipation']),
        studentsAtRiskCount: _n(j['studentsAtRiskCount']).toInt(),
        studentsAtRisk: _list(j['studentsAtRisk'])
            .whereType<Map<String, dynamic>>()
            .map((Map<String, dynamic> s) => (
                  name: '${_s(s['lastName']) ?? ''} ${_s(s['firstName']) ?? ''}'
                      .trim(),
                  participation: _n(s['participationRate']),
                  averageScore: s['averageScore'] == null
                      ? null
                      : _n(s['averageScore']),
                  alerts: _list(s['alerts'])
                      .map(_s)
                      .whereType<String>()
                      .toList(),
                ))
            .toList(),
      );
}

/// Engagement par élève — `GET /pedagogy-space/student-engagement`.
class StudentEngagement {
  final String studentId;
  final String fullName;
  final int totalTasks;
  final int done;
  final int pending;
  final int late;
  final int notDone;
  final num participationRate;
  final num? averageScore;
  final List<String> alerts;

  const StudentEngagement({
    required this.studentId,
    required this.fullName,
    required this.totalTasks,
    required this.done,
    required this.pending,
    required this.late,
    required this.notDone,
    required this.participationRate,
    this.averageScore,
    required this.alerts,
  });

  factory StudentEngagement.fromJson(Map<String, dynamic> j) =>
      StudentEngagement(
        studentId: _s(j['studentId']) ?? '',
        fullName:
            '${_s(j['lastName']) ?? ''} ${_s(j['firstName']) ?? ''}'.trim(),
        totalTasks: _n(j['totalTasks']).toInt(),
        done: _n(j['done']).toInt(),
        pending: _n(j['pending']).toInt(),
        late: _n(j['late']).toInt(),
        notDone: _n(j['notDone']).toInt(),
        participationRate: _n(j['participationRate']),
        averageScore:
            j['averageScore'] == null ? null : _n(j['averageScore']),
        alerts: _list(j['alerts']).map(_s).whereType<String>().toList(),
      );
}

// ── Préparation d'examen ────────────────────────────────────────────────────

/// Session programmée — `GET /exam-preparation/pending`.
class PrepSession {
  final String sessionKey;
  final String classId;
  final String className;
  final String title;
  final String? examDate;
  final String? monthLabel;
  final String? trimesterLabel;
  final int totalEpreuves;
  final bool toutesEpreuvesPreparees;
  final String? blockId;
  final String? blockStatus;
  final List<({String evaluationId, String subjectName, bool epreuvePreparee, String? epreuveId})>
      matieres;

  const PrepSession({
    required this.sessionKey,
    required this.classId,
    required this.className,
    required this.title,
    this.examDate,
    this.monthLabel,
    this.trimesterLabel,
    required this.totalEpreuves,
    required this.toutesEpreuvesPreparees,
    this.blockId,
    this.blockStatus,
    required this.matieres,
  });

  factory PrepSession.fromJson(Map<String, dynamic> j) => PrepSession(
        sessionKey: _s(j['sessionKey']) ?? '',
        classId: _s(j['classId']) ?? '',
        className: _s(j['className']) ?? '',
        title: _s(j['title']) ?? '',
        examDate: _s(j['examDate']),
        monthLabel: _s(j['monthLabel']),
        trimesterLabel: _s(j['trimesterLabel']),
        totalEpreuves: _n(j['totalEpreuves']).toInt(),
        toutesEpreuvesPreparees: _b(j['toutesEpreuvesPreparees']),
        blockId: _s(_map(j['block'])['id']),
        blockStatus: _s(_map(j['block'])['status']),
        matieres: _list(j['matieres'])
            .whereType<Map<String, dynamic>>()
            .map((Map<String, dynamic> m) => (
                  evaluationId: _s(m['evaluationId']) ?? '',
                  subjectName: _s(m['subjectName']) ?? '',
                  epreuvePreparee: _b(m['epreuvePreparee']),
                  epreuveId: _s(m['epreuveId']),
                ))
            .toList(),
      );
}

/// Stats du signal — bloc `stats` de /exam-preparation/pending.
class PrepStats {
  final int totalSessions;
  final int totalEpreuves;
  final int epreuvesPreparees;
  final int epreuvesManquantes;

  const PrepStats({
    required this.totalSessions,
    required this.totalEpreuves,
    required this.epreuvesPreparees,
    required this.epreuvesManquantes,
  });

  factory PrepStats.fromJson(Map<String, dynamic> j) => PrepStats(
        totalSessions: _n(j['totalSessions']).toInt(),
        totalEpreuves: _n(j['totalEpreuves']).toInt(),
        epreuvesPreparees: _n(j['epreuvesPreparees']).toInt(),
        epreuvesManquantes: _n(j['epreuvesManquantes']).toInt(),
      );

  static const PrepStats empty = PrepStats(
      totalSessions: 0, totalEpreuves: 0, epreuvesPreparees: 0, epreuvesManquantes: 0);
}

/// Épreuve d'un bloc — feuille de préparation.
class PrepSheet {
  final String id;
  final String? subjectName;
  final String? epreuveTitle;
  final String? durationLabel;
  final String? maxScoreLabel;
  final String? coefficient;
  final bool showIdentityFields;
  final String? situation;
  final String? tache;
  final String? consignes;
  final String? cleCorrection;
  final String? grilleCorrection;

  const PrepSheet({
    required this.id,
    this.subjectName,
    this.epreuveTitle,
    this.durationLabel,
    this.maxScoreLabel,
    this.coefficient,
    required this.showIdentityFields,
    this.situation,
    this.tache,
    this.consignes,
    this.cleCorrection,
    this.grilleCorrection,
  });

  factory PrepSheet.fromJson(Map<String, dynamic> j) => PrepSheet(
        id: _s(j['id']) ?? '',
        subjectName: _s(j['subjectName'] ?? _map(j['subject'])['name']),
        epreuveTitle: _s(j['epreuveTitle'] ?? j['title']),
        durationLabel: _s(j['durationLabel']),
        maxScoreLabel: _s(j['maxScoreLabel']),
        coefficient: j['coefficient']?.toString(),
        showIdentityFields: j['showIdentityFields'] == null
            ? true
            : _b(j['showIdentityFields']),
        situation: _s(j['situation']),
        tache: _s(j['tache']),
        consignes: _s(j['consignes']),
        cleCorrection: _s(j['cleCorrection']),
        grilleCorrection: _s(j['grilleCorrection']),
      );
}

/// Bloc d'épreuves — `GET /exam-preparation/blocks(/:id)`.
class PrepBlock {
  final String id;
  final String? className;
  final String? title;
  final String status;
  final List<PrepSheet> sheets;

  const PrepBlock({
    required this.id,
    this.className,
    this.title,
    required this.status,
    required this.sheets,
  });

  bool get allPrepared =>
      sheets.isNotEmpty &&
      sheets.every((PrepSheet s) =>
          (s.situation?.trim().isNotEmpty ?? false) ||
          (s.consignes?.trim().isNotEmpty ?? false));

  factory PrepBlock.fromJson(Map<String, dynamic> j) => PrepBlock(
        id: _s(j['id']) ?? '',
        className: _s(j['className'] ?? _map(j['class'])['name']),
        title: _s(j['title']),
        status: _s(j['status']) ?? 'DRAFT',
        sheets: _list(j['sheets'])
            .whereType<Map<String, dynamic>>()
            .map(PrepSheet.fromJson)
            .toList(),
      );
}

/// Évaluation institutionnelle — miroir du web (classe, matière, type, période).
class TeacherExamEvaluation {
  final String id;
  final String? title;
  final String status;
  final String? evaluationDate;
  final String? startDate;
  final String? endDate;
  final num maxScore;
  final num coefficient;
  final String? classId;
  final String? className;
  final String? classLevelCode;
  final String? subjectId;
  final String? subjectName;
  final String? evaluationTypeId;
  final String? evaluationTypeName;
  final String? periodId;
  final String? periodName;

  const TeacherExamEvaluation({
    required this.id,
    this.title,
    required this.status,
    this.evaluationDate,
    this.startDate,
    this.endDate,
    required this.maxScore,
    required this.coefficient,
    this.classId,
    this.className,
    this.classLevelCode,
    this.subjectId,
    this.subjectName,
    this.evaluationTypeId,
    this.evaluationTypeName,
    this.periodId,
    this.periodName,
  });

  factory TeacherExamEvaluation.fromJson(Map<String, dynamic> j) {
    final Map<String, dynamic> cls = _map(j['class']);
    final Map<String, dynamic> sub = _map(j['subject']);
    final Map<String, dynamic> etype = _map(j['evaluationType']);
    final Map<String, dynamic> period = _map(j['period']);
    final Map<String, dynamic> level = _map(cls['schoolLevel']);
    return TeacherExamEvaluation(
      id: _s(j['id']) ?? '',
      title: _s(j['title']),
      status: _s(j['status']) ?? 'PLANNED',
      evaluationDate: _s(j['evaluationDate']),
      startDate: _s(j['startDate']),
      endDate: _s(j['endDate']),
      maxScore: _n(j['maxScore']),
      coefficient: _n(j['coefficient']),
      classId: _s(cls['id'] ?? j['classId']),
      className: _s(cls['name'] ?? j['className']),
      classLevelCode: _s(level['code']),
      subjectId: _s(sub['id'] ?? j['subjectId']),
      subjectName: _s(sub['name'] ?? j['subjectName']),
      evaluationTypeId: _s(etype['id']),
      evaluationTypeName: _s(etype['name']) ?? 'Évaluation',
      periodId: _s(period['id']),
      periodName: _s(period['name']),
    );
  }
}

/// Ligne élève d'une fiche de saisie — `GET /institutional-exams/grades/evaluation/:id`.
class GradeStudentRow {
  final String studentId;
  final String studentName;
  final String? matricule;
  final num? score;
  final num? cm;
  final num? cp;
  final String? qualitativeCode;
  final bool isAbsent;
  /// ⭐ 2026-12-12 — Cas de maladie (parité web/school) : null = présent ·
  /// 'ABSENT' = absent · 'SICK' = malade. Rétrocompatible : ancienne ligne
  /// isAbsent=true sans absenceType → ABSENT.
  final String? absenceType;
  final String? comment;

  const GradeStudentRow({
    required this.studentId,
    required this.studentName,
    this.matricule,
    this.score,
    this.cm,
    this.cp,
    this.qualitativeCode,
    required this.isAbsent,
    this.absenceType,
    this.comment,
  });

  factory GradeStudentRow.fromJson(Map<String, dynamic> j) => GradeStudentRow(
        studentId: _s(j['studentId']) ?? '',
        studentName: _s(j['studentName']) ?? '',
        matricule: _s(j['matricule']),
        score: j['score'] == null ? null : _n(j['score']),
        cm: j['cm'] == null ? null : _n(j['cm']),
        cp: j['cp'] == null ? null : _n(j['cp']),
        qualitativeCode: _s(j['qualitativeCode']),
        isAbsent: _b(j['isAbsent']),
        absenceType: _s(j['absenceType']) ?? (_b(j['isAbsent']) ? 'ABSENT' : null),
        comment: _s(j['comment']),
      );
}

// ═══════════════════════════════════════════════════════════════════════════
// REPOSITORY
// ═══════════════════════════════════════════════════════════════════════════

class TeacherRepository {
  TeacherRepository(this._dio);

  final Dio _dio;

  Future<dynamic> _get(String path, [Map<String, dynamic>? query]) async {
    try {
      final Response<dynamic> res =
          await _dio.get<dynamic>(path, queryParameters: query);
      return res.data;
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<dynamic> _post(String path, Map<String, dynamic> body) async {
    try {
      final Response<dynamic> res =
          await _dio.post<dynamic>(path, data: body);
      return res.data;
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  /// ⭐ 2026-12-14 — helper PATCH : certaines routes examen du backend sont
  ///    déclarées @Patch (ex. retakes/evaluation/:id/validate) ; les appeler
  ///    en POST renvoyait 404 Not Found. Miroir de _get/_post.
  Future<dynamic> _patch(String path, Map<String, dynamic> body) async {
    try {
      final Response<dynamic> res =
          await _dio.patch<dynamic>(path, data: body);
      return res.data;
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  // ── Mes classes ────────────────────────────────────────────────────────────
  /// ⭐ 2026-12-14 — `language` optionnel (parité web MyClassesTab :82-100
  ///    qui appelle my-classes avec &language=EN) — le filtrage FIN des
  ///    matières reste côté client via [TeacherClass.subjectsForTrack].
  Future<List<TeacherClass>> myClasses({
    required String teacherId,
    required String academicYearId,
    String? language,
  }) async {
    final dynamic data = await _get('/pedagogy-space/my-classes', <String, dynamic>{
      'teacherId': teacherId,
      'academicYearId': academicYearId,
      if (language != null && language.isNotEmpty) 'language': language,
    });
    return _list(data)
        .whereType<Map<String, dynamic>>()
        .map(TeacherClass.fromJson)
        .toList();
  }

  /// Bannière semainier (échec silencieux — la bannière n'est pas critique).
  Future<(SemainierAssignment?, SemainierAssignment?)> semainier({
    required String teacherId,
    required String academicYearId,
  }) async {
    try {
      final dynamic data = await _get('/pedagogy-space/seminar-config/my-assignment',
          <String, dynamic>{'teacherId': teacherId, 'academicYearId': academicYearId});
      final Map<String, dynamic> m = _map(data);
      final dynamic cur = m['currentWeek'];
      final dynamic nxt = m['nextWeek'];
      return (
        cur is Map<String, dynamic> ? SemainierAssignment.from(cur, current: true) : null,
        nxt is Map<String, dynamic> ? SemainierAssignment.from(nxt, current: false) : null,
      );
    } catch (_) {
      return (null, null);
    }
  }

  // ── Emploi du temps (même chaîne de chargement que le web) ─────────────────
  Future<TeacherTimetableData> myTimetable({
    required String academicYearId,
    required String userId,
    String? email,
    String? matricule,
  }) async {
    // ÉTAPE 1 — profil enseignant (matching multi-stratégies du web).
    String? myTeacherId;
    try {
      final dynamic profData =
          await _get('/pedagogy/teacher-profiles', <String, dynamic>{'academicYearId': academicYearId});
      final List<dynamic> profiles = _list(profData);
      final String mail = (email ?? '').toLowerCase();
      for (final dynamic p in profiles) {
        final Map<String, dynamic> m = _map(p);
        final Map<String, dynamic> teacher = _map(m['teacher']);
        if (_s(m['userId']) == userId ||
            _s(_map(m['user'])['id']) == userId ||
            (mail.isNotEmpty && (_s(teacher['email']) ?? '').toLowerCase() == mail) ||
            (matricule != null &&
                matricule.isNotEmpty &&
                _s(teacher['matricule']) == matricule)) {
          myTeacherId = _s(m['teacherId']) ?? _s(m['id']);
          break;
        }
      }
    } catch (_) {
      // Silencieux — fallback sur les classes du user.
    }

    // ÉTAPE 2 — assignments → ids des classes officielles.
    final Set<String> officialIds = <String>{};
    final Map<String, String> classNames = <String, String>{};
    if (myTeacherId != null && myTeacherId.isNotEmpty) {
      try {
        final dynamic assignData = await _get('/pedagogy/teacher-class-assignments', <String, dynamic>{
          'teacherId': myTeacherId,
          'academicYearId': academicYearId,
        });
        for (final dynamic a in _list(assignData)) {
          final Map<String, dynamic> m = _map(a);
          final Map<String, dynamic> ac =
              _map(_map(m['classSubject'])['academicClass']);
          final String? acId = _s(ac['id']);
          final String? acName = _s(ac['name']);
          if (acId != null && acId.isNotEmpty) {
            officialIds.add(acId);
            if (acName != null && acName.isNotEmpty) classNames[acId] = acName;
          }
        }
      } catch (_) {
        // Silencieux — comme le web (console.warn).
      }
    }

    // ÉTAPE 3 — tous les EDT de l'année.
    final dynamic ttData =
        await _get('/timetables', <String, dynamic>{'academicYearId': academicYearId});
    final List<dynamic> timetables = _list(ttData);

    // ÉTAPE 4 — entries filtrées : classe du teacher OU entrée globale.
    final List<TeacherTimetableEntry> all = <TeacherTimetableEntry>[];
    for (final dynamic t in timetables) {
      final Map<String, dynamic> tt = _map(t);
      final String ttId = _s(tt['id']) ?? '';
      if (ttId.isEmpty) continue;
      try {
        final Response<dynamic> res = await _dio.get<dynamic>('/timetables/$ttId');
        final Map<String, dynamic> detail = _map(res.data);
        final String? ttLevelId = _s(tt['schoolLevelId']);
        for (final dynamic e in _list(detail['entries'])) {
          final TeacherTimetableEntry entry = TeacherTimetableEntry.from(
              _map(e),
              schoolLevelId: ttLevelId);
          final bool belongs = entry.isGlobal ||
              (entry.officialClassId != null && officialIds.contains(entry.officialClassId));
          if (!belongs) continue;
          all.add(entry);
        }
      } catch (_) {
        // Silencieux — comme le web.
      }
    }
    all.sort((TeacherTimetableEntry a, TeacherTimetableEntry b) {
      if (a.dayOfWeek != b.dayOfWeek) return a.dayOfWeek - b.dayOfWeek;
      return a.startTime.compareTo(b.startTime);
    });

    final List<({String id, String name})> classes = classNames.entries
        .map((MapEntry<String, String> e) => (id: e.key, name: e.value))
        .toList();
    return TeacherTimetableData(entries: all, teacherClasses: classes);
  }

  /// ⭐ 2026-12-16 — PARITÉ WEB (TimetableView fetch l.100-120) : config de la
  ///    grille (jours d'école + créneaux) via /timetable-engine/config.
  ///    Renvoie (schoolDays, blocks) — défauts web si la config est absente.
  Future<(List<int>, List<({String start, String end, String type, List<int> activeDays})>)>
      timetableConfig({
    required String schoolLevelId,
    required String academicYearId,
  }) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(
        '/timetable-engine/config',
        queryParameters: <String, dynamic>{
          'schoolLevelId': schoolLevelId,
          'academicYearId': academicYearId,
        },
      );
      final Map<String, dynamic> m = _map(res.data);
      final dynamic sd = m['schoolDays'] ?? m['data']?['schoolDays'];
      final dynamic tb = m['timeBlocks'] ?? m['data']?['timeBlocks'];
      final List<int> days = sd is List
          ? sd.map((dynamic e) => _n(e).toInt()).toList()
          : const <int>[];
      final List<({String start, String end, String type, List<int> activeDays})>
          blocks = <({String start, String end, String type, List<int> activeDays})>[];
      for (final dynamic b in _list(tb)) {
        final Map<String, dynamic> mm = _map(b);
        final dynamic ad = mm['activeDays'];
        blocks.add((
          start: _s(mm['start'] ?? mm['startTime']) ?? '08:00',
          end: _s(mm['end'] ?? mm['endTime']) ?? '10:00',
          type: _s(mm['type']) ?? 'BLOCK',
          activeDays: ad is List
              ? ad.map((dynamic e) => _n(e).toInt()).toList()
              : const <int>[],
        ));
      }
      return (days, blocks);
    } catch (_) {
      // Défauts web (TimetableView DEFAULT_TIME_BLOCKS).
      return (
        const <int>[1, 2, 3, 4, 5],
        const <({String start, String end, String type, List<int> activeDays})>[
          (start: '08:00', end: '10:00', type: 'BLOCK', activeDays: <int>[]),
          (start: '10:00', end: '10:15', type: 'BREAK', activeDays: <int>[]),
          (start: '10:15', end: '12:15', type: 'BLOCK', activeDays: <int>[]),
          (start: '12:15', end: '14:00', type: 'LUNCH', activeDays: <int>[]),
          (start: '14:00', end: '16:00', type: 'BLOCK', activeDays: <int>[]),
          (start: '16:00', end: '16:15', type: 'BREAK', activeDays: <int>[]),
          (start: '16:15', end: '18:00', type: 'BLOCK', activeDays: <int>[]),
        ],
      );
    }
  }

  // ── Planification annuelle (lecture seule, miroir web enseignant) ──────────
  Future<List<AnnualPlan>> annualPlans({
    required String academicYearId,
    required String classLevel,
  }) async {
    final dynamic data = await _get('/pedagogy/annual-plans',
        <String, dynamic>{'academicYearId': academicYearId, 'classLevel': classLevel});
    return _list(data).whereType<Map<String, dynamic>>().map(AnnualPlan.fromJson).toList();
  }

  /// PDF officiel de la planification (binaire → partage système).
  Future<bool> shareAnnualPlansPdf({
    required String academicYearId,
    required String classLevel,
  }) async {
    try {
      final Response<List<int>> res = await _dio.get<List<int>>(
        '/pedagogy/annual-plans/export-pdf',
        queryParameters: <String, dynamic>{
          'academicYearId': academicYearId,
          'classLevel': classLevel,
        },
        options: Options(responseType: ResponseType.bytes),
      );
      final Uint8List bytes = Uint8List.fromList(res.data ?? <int>[]);
      final Directory dir = await getTemporaryDirectory();
      final File file = File('${dir.path}/planification_$classLevel.pdf');
      await file.writeAsBytes(bytes);
      await Share.shareXFiles(<XFile>[XFile(file.path)],
          text: 'Planification pédagogique annuelle');
      return true;
    } catch (_) {
      return false;
    }
  }

  // ── Travaux & Suivi ────────────────────────────────────────────────────────
  Future<List<TeacherTask>> tasks({
    required String teacherId,
    required String academicYearId,
    String? taskType,
    String? classId,
  }) async {
    final Map<String, dynamic> q = <String, dynamic>{
      'teacherId': teacherId,
      'academicYearId': academicYearId,
      if (taskType != null && taskType.isNotEmpty) 'taskType': taskType,
      if (classId != null && classId.isNotEmpty) 'classId': classId,
    };
    final dynamic data = await _get('/pedagogy-space/homeworks', q);
    return _list(data).whereType<Map<String, dynamic>>().map(TeacherTask.fromJson).toList();
  }

  Future<List<TaskStudentRow>> taskStudents(String homeworkId) async {
    // ⭐ Fraîcheur garantie : les PUT /task-students n'invalident que la
    //    famille /pedagogy-space/task-students — sans bypass, la feuille de
    //    suivi resservait l'ancienne copie cache ≤ 5 min après un statut.
    ApiClient.bypassCache = true;
    try {
      final dynamic data =
          await _get('/pedagogy-space/homeworks/$homeworkId/students');
      return _list(data)
          .whereType<Map<String, dynamic>>()
          .map(TaskStudentRow.fromJson)
          .toList();
    } finally {
      ApiClient.bypassCache = false;
    }
  }

  /// Mise à jour du statut d'un élève (marquer fait / non fait…).
  Future<void> updateTaskStudent(
    String taskStudentId, {
    required String status,
    num? score,
    String? appreciation,
    String? observation,
  }) async {
    try {
      await _dio.put<dynamic>('/pedagogy-space/task-students/$taskStudentId',
          data: <String, dynamic>{
            'status': status,
            if (score != null) 'score': score,
            if (appreciation != null) 'appreciation': appreciation,
            if (observation != null) 'observation': observation,
          });
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<TaskActivityStats> activityStats({
    required String teacherId,
    required String academicYearId,
  }) async {
    final dynamic data = await _get('/pedagogy-space/activity-stats',
        <String, dynamic>{'teacherId': teacherId, 'academicYearId': academicYearId});
    return TaskActivityStats.fromJson(_map(data));
  }

  // ── Travaux & Suivi — CRUD activités (miroir HomeworkFormModal web) ───────
  //
  // POST   /pedagogy-space/homeworks        { title, description, classId,
  //         subjectId?, dueDate, maxScore?, taskType, presentationDate?,
  //         observations?, academicYearId, schoolLevelId, teacherId }
  // PUT    /pedagogy-space/homeworks/:id    (mêmes champs sans contexte)
  // DELETE /pedagogy-space/homeworks/:id    (cascade task-students + submissions)
  //
  // ⚠ schoolLevelId est TOUJOURS re-résolu côté serveur depuis la classe
  //   (createHomework → Class.schoolLevelId) — on envoie '' sans risque.

  /// Matières disponibles pour une classe — fallback quand `my-classes`
  /// n'embarque pas les subjects (miroir web subjects/available).
  Future<List<({String id, String name})>> availableSubjects({
    required String academicYearId,
    required String classId,
    required String teacherId,
  }) async {
    final dynamic data = await _get('/pedagogy-space/subjects/available',
        <String, dynamic>{
      'academicYearId': academicYearId,
      'classId': classId,
      'teacherId': teacherId,
    });
    return _list(data)
        .whereType<Map<String, dynamic>>()
        .map((Map<String, dynamic> s) => (
              id: _s(s['subjectId']) ?? _s(s['id']) ?? '',
              name: _s(s['subjectName']) ?? _s(s['name']) ?? '',
            ))
        .where((({String id, String name}) s) => s.id.isNotEmpty)
        .toList();
  }

  /// Créer une activité (devoir, recherche, leçon, récitation…).
  Future<void> createTask({
    required String academicYearId,
    required String schoolLevelId,
    required String teacherId,
    required String classId,
    required String title,
    required String description,
    required String dueDate,
    String? subjectId,
    num? maxScore,
    String taskType = 'HOMEWORK',
    String? presentationDate,
    String? observations,
  }) async {
    await _post('/pedagogy-space/homeworks', <String, dynamic>{
      'academicYearId': academicYearId,
      'schoolLevelId': schoolLevelId,
      'teacherId': teacherId,
      'classId': classId,
      if (subjectId != null && subjectId.isNotEmpty) 'subjectId': subjectId,
      'title': title,
      'description': description,
      'dueDate': dueDate,
      if (maxScore != null) 'maxScore': maxScore,
      'taskType': taskType,
      if (presentationDate != null && presentationDate.isNotEmpty)
        'presentationDate': presentationDate,
      if (observations != null && observations.isNotEmpty)
        'observations': observations,
    });
  }

  /// Modifier une activité existante.
  Future<void> updateTask(
    String id, {
    required String title,
    required String description,
    required String classId,
    required String dueDate,
    String taskType = 'HOMEWORK',
    String? subjectId,
    num? maxScore,
    String? presentationDate,
    String? observations,
  }) async {
    try {
      await _dio.put<dynamic>('/pedagogy-space/homeworks/$id',
          data: <String, dynamic>{
            'title': title,
            'description': description,
            'classId': classId,
            'subjectId': (subjectId != null && subjectId.isNotEmpty) ? subjectId : null,
            'dueDate': dueDate,
            'maxScore': maxScore,
            'taskType': taskType,
            'presentationDate':
                (presentationDate != null && presentationDate.isNotEmpty)
                    ? presentationDate
                    : null,
            'observations': (observations != null && observations.isNotEmpty)
                ? observations
                : null,
          });
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  /// Supprimer une activité (cascade PedagogicalTaskStudent + submissions).
  Future<void> deleteTask(String id) async {
    try {
      await _dio.delete<dynamic>('/pedagogy-space/homeworks/$id');
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<List<StudentEngagement>> studentEngagement({
    required String teacherId,
    required String academicYearId,
  }) async {
    final dynamic data = await _get('/pedagogy-space/student-engagement',
        <String, dynamic>{'teacherId': teacherId, 'academicYearId': academicYearId});
    return _list(data)
        .whereType<Map<String, dynamic>>()
        .map(StudentEngagement.fromJson)
        .toList();
  }

  // ── Préparation d'examen ───────────────────────────────────────────────────
  Future<(List<PrepSession>, PrepStats)> prepPending({
    required String teacherId,
    required String academicYearId,
  }) async {
    final dynamic data = await _get('/exam-preparation/pending',
        <String, dynamic>{'teacherId': teacherId, 'academicYearId': academicYearId});
    final Map<String, dynamic> m = _map(data);
    final List<PrepSession> sessions = _list(m['sessions'])
        .whereType<Map<String, dynamic>>()
        .map(PrepSession.fromJson)
        .toList();
    final PrepStats stats = m['stats'] is Map<String, dynamic>
        ? PrepStats.fromJson(m['stats'] as Map<String, dynamic>)
        : PrepStats.empty;
    return (sessions, stats);
  }

  Future<List<PrepBlock>> prepBlocks({
    required String teacherId,
    required String academicYearId,
  }) async {
    final dynamic data = await _get('/exam-preparation/blocks',
        <String, dynamic>{'teacherId': teacherId, 'academicYearId': academicYearId});
    return _list(data).whereType<Map<String, dynamic>>().map(PrepBlock.fromJson).toList();
  }

  Future<PrepBlock> createBlock({
    required String teacherId,
    required String academicYearId,
    required String classId,
    required String evaluationTypeId,
    required String periodId,
    required List<String> evaluationIds,
    required String title,
  }) async {
    final dynamic data = await _post('/exam-preparation/blocks', <String, dynamic>{
      'teacherId': teacherId,
      'academicYearId': academicYearId,
      'classId': classId,
      'evaluationTypeId': evaluationTypeId,
      'periodId': periodId,
      'evaluationIds': evaluationIds,
      'title': title,
    });
    return PrepBlock.fromJson(_map(data));
  }

  Future<PrepBlock> prepBlock(String blockId) async {
    final dynamic data = await _get('/exam-preparation/blocks/$blockId');
    return PrepBlock.fromJson(_map(data));
  }

  Future<void> saveSheet(String sheetId, Map<String, dynamic> form) async {
    try {
      await _dio.put<dynamic>('/exam-preparation/sheets/$sheetId', data: form);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<void> submitBlock(String blockId) async {
    await _post('/exam-preparation/blocks/$blockId/submit', const <String, dynamic>{});
  }

  Future<void> sendBlockToSecretariat(String blockId) async {
    await _post('/exam-preparation/blocks/$blockId/send-to-secretariat',
        const <String, dynamic>{});
  }

  Future<List<PrepBlock>> prepCatalogue({required String academicYearId}) async {
    final dynamic data = await _get('/exam-preparation/catalogue',
        <String, dynamic>{'academicYearId': academicYearId});
    final List<dynamic> raw = _list(data);
    // Le catalogue peut être groupé par classe : { className, blocks: [...] }.
    final List<PrepBlock> out = <PrepBlock>[];
    for (final dynamic item in raw) {
      if (item is Map<String, dynamic> && item['blocks'] is List) {
        final String cls = _s(item['className'] ?? item['class'] ?? item['name']) ?? '';
        for (final dynamic b in _list(item['blocks'])) {
          final PrepBlock block = PrepBlock.fromJson(_map(b));
          out.add(PrepBlock(
            id: block.id,
            className: block.className ?? cls,
            title: block.title,
            status: block.status,
            sheets: block.sheets,
          ));
        }
      } else if (item is Map<String, dynamic>) {
        out.add(PrepBlock.fromJson(item));
      }
    }
    return out;
  }

  // ── Examens & Notes ────────────────────────────────────────────────────────
  Future<List<TeacherExamEvaluation>> evaluations({
    required String academicYearId,
    required String teacherId,
  }) async {
    final dynamic data = await _get('/institutional-exams/evaluations',
        <String, dynamic>{'academicYearId': academicYearId, 'teacherId': teacherId});
    return _list(data)
        .whereType<Map<String, dynamic>>()
        .map(TeacherExamEvaluation.fromJson)
        .toList();
  }

  Future<List<GradeStudentRow>> gradingSheet(String evaluationId) async {
    final dynamic data = await _get('/institutional-exams/grades/evaluation/$evaluationId');
    return _list(data)
        .whereType<Map<String, dynamic>>()
        .map(GradeStudentRow.fromJson)
        .toList();
  }

  Future<void> saveGradesBulk(
    String evaluationId,
    List<Map<String, dynamic>> grades,
  ) async {
    try {
      await _dio.post<dynamic>(
        '/institutional-exams/grades/evaluation/$evaluationId/bulk',
        data: grades,
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<void> openEvaluation(String evaluationId) async {
    await _post('/institutional-exams/evaluations/$evaluationId/open',
        const <String, dynamic>{});
  }

  // ── ⭐ 2026-12-12 — RATTRAPAGE absence/maladie (mode « Rattrapage ») ──
  // Modèles RetakeSheetData / RetakeRow partagés avec le module école
  // (import ../school/exams/exams_repository.dart). Le rattrapage est une
  // action officielle nécessitant le serveur (report auto au Grade original
  // à la validation) → erreurs levées, pas de repli silencieux.
  /// Fiches de rattrapage pour N évaluations du groupe — SEULS les élèves
  /// marqués ABSENT/SICK en session normale.
  Future<Map<String, RetakeSheetData>?> retakeSheetsBatch(List<String> evaluationIds) async {
    if (evaluationIds.isEmpty) return const <String, RetakeSheetData>{};
    final dynamic data = await _get('/institutional-exams/retakes/evaluations',
        <String, dynamic>{'ids': evaluationIds.join(',')});
    if (data is! Map<String, dynamic>) return null;
    final Map<String, RetakeSheetData> out = <String, RetakeSheetData>{};
    data.forEach((String key, dynamic value) {
      if (value is Map<String, dynamic>) {
        out[key] = RetakeSheetData.fromJson(key, value);
      }
    });
    return out;
  }

  Future<void> saveRetakesBulk(
    String evaluationId,
    List<Map<String, dynamic>> retakes,
  ) async {
    try {
      await _dio.post<dynamic>(
        '/institutional-exams/retakes/evaluation/$evaluationId/bulk',
        data: retakes,
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  /// Validation ENSEIGNANTE DIRECTE (aucune demande de déverrouillage) :
  /// note reportée dans le Grade original → registre/bulletins auto.
  /// ⭐ 2026-12-14 — PATCH (et non POST) : le contrôleur backend déclare
  ///    @Patch('evaluation/:id/validate') — avant, l'appel POST renvoyait
  ///    404 Not Found à la validation du rattrapage sur mobile.
  Future<void> validateRetakes(String evaluationId) async {
    await _patch('/institutional-exams/retakes/evaluation/$evaluationId/validate',
        const <String, dynamic>{});
  }

  // ── ⭐ 2026-12-14 — BULLETINS (parité web teacher/exams/page.tsx, EN comme
  //    FR) ──────────────────────────────────────────────────────────────────
  //   • GET  /institutional-exams/bulletins/teacher-bulletins?periodId=X
  // ⭐ 2026-12-17 — « BULLETIN TOUT COURT » (lecture seule) : l'enseignant ne
  //   signe plus ni ne renvoie (signature automatique côté serveur) — les
  //   méthodes teacherSignBulletin/teacherReturnBulletin restent exposées
  //   pour rétro-compatibilité mais ne sont plus appelées par l'UI.

  /// Classes du prof ayant des bulletins produits par la direction pour la
  /// période. Réponse serveur : {classes:[…]} — le filtrage par piste
  /// (assignedLanguages vs scopeLang) est fait côté API.
  Future<List<TeacherBulletinClass>> teacherBulletins({
    required String periodId,
  }) async {
    final dynamic data = await _get(
        '/institutional-exams/bulletins/teacher-bulletins',
        <String, dynamic>{'periodId': periodId});
    final List<Map<String, dynamic>> rows = data is Map<String, dynamic>
        ? _list(data['classes']).whereType<Map<String, dynamic>>().toList()
        : _list(data).whereType<Map<String, dynamic>>().toList();
    return rows.map(TeacherBulletinClass.fromJson).toList();
  }

  /// Périodes de l'année (miroir web :1576 —
  /// GET /settings/academic-years/:yearId/periods) pour le sélecteur du
  /// sous-onglet « Bulletins » (lecture seule). Échec silencieux → liste vide.
  Future<List<(String, String)>> academicPeriods(String yearId) async {
    try {
      final dynamic data =
          await _get('/settings/academic-years/$yearId/periods');
      final List<dynamic> list = data is List
          ? data
          : (data is Map<String, dynamic> && data['data'] is List
              ? data['data'] as List<dynamic>
              : const <dynamic>[]);
      return list
          .whereType<Map<String, dynamic>>()
          .map((Map<String, dynamic> p) => (
                _s(p['id']) ?? '',
                _s(p['name']) ?? '',
              ) as (String, String))
          .where(((String, String) p) => p.$1.isNotEmpty)
          .toList();
    } catch (_) {
      return const <(String, String)>[];
    }
  }

  /// Signature de TOUS les bulletins d'une classe (d'un type d'éval).
  Future<int> teacherSignBulletin({
    required String classId,
    required String periodId,
    required String signature,
    String? evaluationTypeId,
  }) async {
    final dynamic res = await _post(
        '/institutional-exams/bulletins/class/$classId/teacher-sign',
        <String, dynamic>{
          'periodId': periodId,
          'signature': signature,
          if (evaluationTypeId != null && evaluationTypeId.isNotEmpty)
            'evaluationTypeId': evaluationTypeId,
        });
    int countOf(dynamic v) => _n(v).toInt();
    if (res is Map<String, dynamic>) {
      return countOf(res['signedCount'] ?? res['count'] ?? 0);
    }
    return 0;
  }

  /// Renvoi des bulletins au directeur (avant signature). Réponse :
  /// {returnedCount, signaturesReapplied}.
  Future<(int, int)> teacherReturnBulletin({
    required String classId,
    required String periodId,
    String? evaluationTypeId,
  }) async {
    final dynamic res = await _post(
        '/institutional-exams/bulletins/class/$classId/teacher-return',
        <String, dynamic>{
          'periodId': periodId,
          if (evaluationTypeId != null && evaluationTypeId.isNotEmpty)
            'evaluationTypeId': evaluationTypeId,
        });
    if (res is Map<String, dynamic>) {
      int countOf(dynamic v) => _n(v).toInt();
      return (
        countOf(res['returnedCount'] ?? 0),
        countOf(res['signaturesReapplied'] ?? 0),
      );
    }
    return (0, 0);
  }

  /// Signature numérotée du profil enseignant (matching multi-stratégies
  /// identique à [myTimetable] étape 1 : userId || user.id || email ||
  /// matricule). null → aucune signature enregistrée.
  Future<String?> teacherProfileSignature({
    required String academicYearId,
    required String userId,
    String? email,
    String? matricule,
  }) async {
    try {
      final dynamic profData = await _get(
          '/pedagogy/teacher-profiles',
          <String, dynamic>{'academicYearId': academicYearId});
      final List<dynamic> profiles = _list(profData);
      final String mail = (email ?? '').toLowerCase();
      for (final dynamic p in profiles) {
        final Map<String, dynamic> m = _map(p);
        final Map<String, dynamic> teacher = _map(m['teacher']);
        final bool match = _s(m['userId']) == userId ||
            _s(_map(m['user'])['id']) == userId ||
            (mail.isNotEmpty &&
                (_s(teacher['email']) ?? '').toLowerCase() == mail) ||
            (matricule != null &&
                matricule.isNotEmpty &&
                _s(teacher['matricule']) == matricule);
        if (match) {
          final String? sig =
              _s(m['signature']) ?? _s(teacher['signature']);
          return (sig != null && sig.isNotEmpty) ? sig : null;
        }
      }
    } catch (_) {
      // Silencieux — l'UI proposera de créer la signature.
    }
    return null;
  }
}

/// Classe avec bulletins produits par la direction — miroir
/// ClassBulletinSummary (web teacher/exams/page.tsx). ⭐ 2026-12-17 : ajoute
/// `total` et `currentStatus` pour la vue lecture seule (« Bulletin tout
/// court » — plus de compteur « à signer »).
class TeacherBulletinClass {
  final String classId;
  final String className;
  final String? evaluationTypeId;
  final String evaluationTypeName;
  final String evaluationTypeCode;
  final int pendingCount;
  /// Nombre total de bulletins du groupe (classe × type d'évaluation).
  final int total;
  /// Statut courant du groupe (DIRECTOR_SIGNED, TEACHER_DISTRIBUTED,
  /// TEACHER_SIGNED, TEACHER_RETURNED, PARENT_SENT, BLOCKED, DRAFT).
  final String currentStatus;

  const TeacherBulletinClass({
    required this.classId,
    required this.className,
    this.evaluationTypeId,
    this.evaluationTypeName = 'Bulletin',
    this.evaluationTypeCode = '',
    this.pendingCount = 0,
    this.total = 0,
    this.currentStatus = '',
  });

  factory TeacherBulletinClass.fromJson(Map<String, dynamic> j) =>
      TeacherBulletinClass(
        classId: _s(j['classId'] ?? j['id']) ?? '',
        className: _s(j['className']) ?? '',
        evaluationTypeId: _s(j['evaluationTypeId']),
        evaluationTypeName: _s(j['evaluationTypeName']) ?? 'Bulletin',
        evaluationTypeCode: _s(j['evaluationTypeCode']) ?? '',
        pendingCount: _n(j['pendingCount'] ?? j['pending']).toInt(),
        total: _n(j['total']).toInt(),
        currentStatus: _s(j['currentStatus']) ?? '',
      );
}
