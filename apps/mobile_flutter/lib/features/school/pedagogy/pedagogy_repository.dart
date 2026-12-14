import 'package:dio/dio.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository du module Organisation Pédagogique — appelle les MÊMES endpoints
// NestJS que le web (`pedagogy/control`, `pedagogy/academic-structure`,
// `subjects`, `pedagogy/class-subjects`, `teachers`,
// `pedagogy/teacher-profiles`, `timetables`, `rooms`,
// `pedagogy/pedagogical-materials`, `pedagogy/annual-plans`,
// `pedagogy-space/homeworks`, `pedagogy-space/director/*`).
// Échec silencieux par appel (section vide), comme le web.
// ═══════════════════════════════════════════════════════════════════════════

/// Snapshot du contrôle pédagogique (miroir PedagogyKpiService —
/// usePedagogyDashboardQueries.ts côté web).
class PedaControlSnapshot {
  final num overallRate;
  final num lessonPlanRate;
  final num journalRate;
  final num classLogRate;
  final num weeklyReportRate;
  final int totalActiveAssignments;
  final int totalActiveProfiles;

  const PedaControlSnapshot({
    required this.overallRate,
    required this.lessonPlanRate,
    required this.journalRate,
    required this.classLogRate,
    required this.weeklyReportRate,
    required this.totalActiveAssignments,
    required this.totalActiveProfiles,
  });

  factory PedaControlSnapshot.fromJson(Map<String, dynamic> json) =>
      PedaControlSnapshot(
        overallRate: _n(json['overallRate']),
        lessonPlanRate: _n(json['lessonPlanRate']),
        journalRate: _n(json['journalRate']),
        classLogRate: _n(json['classLogRate']),
        weeklyReportRate: _n(json['weeklyReportRate']),
        totalActiveAssignments: _i(json['totalActiveAssignments']),
        totalActiveProfiles: _i(json['totalActiveProfiles']),
      );
}

/// Point d'historique des taux pédagogiques (GET /pedagogy/control/snapshots).
class PedaKpiPoint {
  final String? date;
  final num rate;

  const PedaKpiPoint({this.date, required this.rate});

  factory PedaKpiPoint.fromJson(Map<String, dynamic> json) => PedaKpiPoint(
        date: _s(json['date'] ?? json['createdAt'] ?? json['snapshotDate']),
        rate: _n(json['rate'] ?? json['overallRate']),
      );
}

/// Niveau scolaire de la structure (GET /pedagogy/academic-structure/levels).
class PedaLevel {
  final String id;
  final String? name;
  final int cyclesCount;

  const PedaLevel({required this.id, this.name, required this.cyclesCount});

  factory PedaLevel.fromJson(Map<String, dynamic> json) => PedaLevel(
        id: _s(json['id']) ?? '',
        name: _s(json['name'] ?? json['label']),
        cyclesCount: json['cycles'] is List ? (json['cycles'] as List).length : _i(json['cyclesCount']),
      );
}

/// Emploi du temps (GET /timetables).
class PedaTimetable {
  final String id;
  final String? label;
  final String? className;
  final int entriesCount;
  final String status;

  /// ⭐ 2026-12-14 — FK vers school_levels (Timetable.schoolLevelId) — miroir
  ///    web TimetablesWorkspace `timetables.filter(t => t.schoolLevelId ===
  ///    currentLevelUuid)` : filtrage EXACT des EDT du niveau sélectionné
  ///    (avant : heuristique par nom de classe, source de mélanges inter-niveaux).
  final String? schoolLevelId;

  const PedaTimetable({
    required this.id,
    this.label,
    this.className,
    required this.entriesCount,
    required this.status,
    this.schoolLevelId,
  });

  factory PedaTimetable.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> cls =
        json['class'] is Map<String, dynamic> ? json['class'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> level =
        cls['schoolLevel'] is Map<String, dynamic> ? cls['schoolLevel'] as Map<String, dynamic> : const {};
    return PedaTimetable(
      id: _s(json['id']) ?? '',
      label: _s(json['label'] ?? json['name']),
      className: _s(cls['name'] ?? json['className'] ?? level['name']),
      entriesCount: _i(json['entriesCount'] ?? json['_count']?['entries'] ?? json['_count']?['timeSlots']),
      status: _s(json['status']) ?? 'DRAFT',
      schoolLevelId: _s(json['schoolLevelId'] ?? level['id']),
    );
  }
}

/// Salle de classe (GET /rooms).
class PedaRoom {
  final String id;
  final String? name;
  final int capacity;

  const PedaRoom({required this.id, this.name, required this.capacity});

  factory PedaRoom.fromJson(Map<String, dynamic> json) => PedaRoom(
        id: _s(json['id']) ?? '',
        name: _s(json['name'] ?? json['label']),
        capacity: _i(json['capacity']),
      );
}

/// Matière du catalogue (GET /subjects).
class PedaSubject {
  final String id;
  final String? name;
  final String? code;
  final num coefficient;
  final num weeklyHours;
  final String? schoolLevelId;
  final String? category;
  final String? language;

  const PedaSubject({
    required this.id,
    this.name,
    this.code,
    required this.coefficient,
    this.weeklyHours = 0,
    this.schoolLevelId,
    this.category,
    this.language,
  });

  factory PedaSubject.fromJson(Map<String, dynamic> json) => PedaSubject(
        id: _s(json['id']) ?? '',
        name: _s(json['name'] ?? json['label']),
        code: _s(json['code'] ?? json['shortName']),
        coefficient: _n(json['coefficient']),
        weeklyHours: _n(json['weeklyHours']),
        schoolLevelId: _s(json['schoolLevelId']),
        category: _s(json['category'] ?? json['subjectCategory']),
        language: _s(json['language']),
      );
}

/// Classe de la structure pédagogique
/// (GET /pedagogy/academic-structure/classes).
class PedaClassroom {
  final String id;
  final String? name;
  final String? levelName;
  final String? levelId;
  final String? seriesName;
  final int studentsCount;

  /// ⭐ 2026-12-14 — professeur titulaire de la CLASSE OFFICIELLE
  ///    (findAllClasses inclut la relation `mainTeacher {id, firstName,
  ///    lastName}`) — miroir web AssignmentsWorkspace
  ///    `selectedOfficialClass?.mainTeacher` : REPLI quand la section
  ///    physique n'a pas de désignation propre (LOT 217).
  final String? mainTeacherId;
  final String? mainTeacherName;

  const PedaClassroom({
    required this.id,
    this.name,
    this.levelName,
    this.levelId,
    this.seriesName,
    required this.studentsCount,
    this.mainTeacherId,
    this.mainTeacherName,
  });

  factory PedaClassroom.fromJson(Map<String, dynamic> json) {
    // ⭐ 2026-12-12 — CORRECTION MAJEURE (bug « les classes ne s'affichent
    //    pas ») : l'API renvoie la relation sous la clé `level`
    //    (pedagogy_academic_levels, service findAllClasses inclut
    //    `level: true`) — le mobile ne lisait que `schoolLevel` (inexistant)
    //    → levelId TOUJOURS null → filtres par niveau vides : assistant
    //    « Nouvelle EDT » sans classes, sous-onglet Affectation Classes vide,
    //    matériels sans classes… Les deux clés sont désormais acceptées.
    final Map<String, dynamic> level =
        json['level'] is Map<String, dynamic>
            ? json['level'] as Map<String, dynamic>
            : (json['schoolLevel'] is Map<String, dynamic>
                ? json['schoolLevel'] as Map<String, dynamic>
                : const <String, dynamic>{});
    final Map<String, dynamic> serie =
        json['series'] is Map<String, dynamic> ? json['series'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> mt =
        json['mainTeacher'] is Map<String, dynamic> ? json['mainTeacher'] as Map<String, dynamic> : const {};
    return PedaClassroom(
      id: _s(json['id']) ?? '',
      name: _s(json['name'] ?? json['label']),
      levelName: _s(level['name'] ?? json['levelName'] ?? json['schoolLevelName']),
      levelId: _s(level['id'] ?? json['levelId'] ?? json['schoolLevelId']),
      seriesName: _s(serie['name'] ?? json['seriesName']),
      studentsCount: _i(json['studentsCount'] ?? json['_count']?['students'] ?? json['_count']?['enrollments']),
      mainTeacherId: _s(mt['id'] ?? json['mainTeacherId']),
      mainTeacherName: _s(mt['lastName'] != null
          ? '${mt['lastName']} ${mt['firstName'] ?? ''}'.trim()
          : json['mainTeacherName']),
    );
  }
}

/// Série du secondaire (GET /pedagogy/academic-series).
class PedaSeries {
  final String id;
  final String? name;
  final int subjectsCount;

  const PedaSeries({required this.id, this.name, required this.subjectsCount});

  factory PedaSeries.fromJson(Map<String, dynamic> json) => PedaSeries(
        id: _s(json['id']) ?? '',
        name: _s(json['name'] ?? json['label']),
        subjectsCount: json['subjects'] is List
            ? (json['subjects'] as List).length
            : _i(json['subjectsCount'] ?? json['_count']?['subjects']),
      );
}

/// Lien matière ↔ classe (GET /pedagogy/class-subjects).
class PedaClassSubject {
  final String id;
  final String? className;
  final String? subjectName;
  final num coefficient;
  final num weeklyHours;

  const PedaClassSubject({
    required this.id,
    this.className,
    this.subjectName,
    required this.coefficient,
    required this.weeklyHours,
  });

  factory PedaClassSubject.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> cls =
        json['class'] is Map<String, dynamic> ? json['class'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> sub =
        json['subject'] is Map<String, dynamic> ? json['subject'] as Map<String, dynamic> : const {};
    return PedaClassSubject(
      id: _s(json['id']) ?? '',
      className: _s(cls['name'] ?? json['className']),
      subjectName: _s(sub['name'] ?? json['subjectName']),
      coefficient: _n(json['coefficient']),
      weeklyHours: _n(json['weeklyHours'] ?? json['hoursPerWeek']),
    );
  }
}

/// Enseignant (GET /teachers).
class PedaTeacher {
  final String id;
  final String firstName;
  final String lastName;
  final String? email;
  final String? matricule;
  final String? position;
  final String? photoUrl;
  final String? schoolLevelName;
  final String? schoolLevelCode;
  final List<String> assignedLanguages;
  final String status;

  const PedaTeacher({
    required this.id,
    required this.firstName,
    required this.lastName,
    this.email,
    this.matricule,
    this.position,
    this.photoUrl,
    this.schoolLevelName,
    this.schoolLevelCode,
    this.assignedLanguages = const <String>[],
    required this.status,
  });

  factory PedaTeacher.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> level =
        json['schoolLevel'] is Map<String, dynamic> ? json['schoolLevel'] as Map<String, dynamic> : const {};
    final dynamic langs = json['assignedLanguages'];
    List<String> parsed = const <String>[];
    if (langs is List) {
      parsed = langs.map((dynamic e) => '$e').toList();
    } else if (langs is String && langs.isNotEmpty) {
      parsed = langs
          .replaceAll('[', '')
          .replaceAll(']', '')
          .split(',')
          .map((String e) => e.trim().replaceAll('"', ''))
          .where((String e) => e.isNotEmpty)
          .toList();
    }
    return PedaTeacher(
      id: _s(json['id']) ?? '',
      firstName: _s(json['firstName']) ?? '',
      lastName: _s(json['lastName']) ?? '',
      email: _s(json['email']),
      matricule: _s(json['matricule']),
      position: _s(json['position']),
      photoUrl: _s(json['photoUrl'] ?? json['photoUrlHd']),
      schoolLevelName: _s(level['name'] ?? json['schoolLevelName']),
      schoolLevelCode: _s(level['code'] ?? json['schoolLevelCode']),
      assignedLanguages: parsed,
      status: _s(json['status']) ?? 'ACTIVE',
    );
  }

  String get fullName => '$firstName $lastName'.trim();
}

/// Profil académique d'enseignant (GET /pedagogy/teacher-profiles).
class PedaTeacherProfile {
  final String id;
  final String? teacherName;
  final String status;
  final int qualificationsCount;
  final int assignmentsCount;

  const PedaTeacherProfile({
    required this.id,
    this.teacherName,
    required this.status,
    required this.qualificationsCount,
    required this.assignmentsCount,
  });

  factory PedaTeacherProfile.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> teacher =
        json['teacher'] is Map<String, dynamic> ? json['teacher'] as Map<String, dynamic> : const {};
    return PedaTeacherProfile(
      id: _s(json['id']) ?? '',
      teacherName: _s(teacher['fullName'] ??
          '${teacher['firstName'] ?? ''} ${teacher['lastName'] ?? ''}'.trim()) ??
          _s(json['teacherName']),
      status: _s(json['status']) ?? 'ACTIVE',
      qualificationsCount: json['qualifications'] is List
          ? (json['qualifications'] as List).length
          : _i(json['qualificationsCount'] ?? json['_count']?['qualifications']),
      assignmentsCount: json['assignments'] is List
          ? (json['assignments'] as List).length
          : _i(json['assignmentsCount'] ?? json['_count']?['assignments']),
    );
  }
}

/// Matériel pédagogique (GET /pedagogy/pedagogical-materials).
class PedaMaterial {
  final String id;
  final String? name;
  final String? category;
  final num quantity;
  final num minQuantity;
  final String? unit;

  const PedaMaterial({
    required this.id,
    this.name,
    this.category,
    required this.quantity,
    required this.minQuantity,
    this.unit,
  });

  factory PedaMaterial.fromJson(Map<String, dynamic> json) => PedaMaterial(
        id: _s(json['id']) ?? '',
        name: _s(json['name'] ?? json['label'] ?? json['itemName']),
        category: _s(json['category'] ?? json['materialCategory']),
        quantity: _n(json['quantity'] ?? json['stockQuantity']),
        minQuantity: _n(json['minQuantity'] ?? json['minStock']),
        unit: _s(json['unit']),
      );

  bool get isLowStock => minQuantity > 0 && quantity <= minQuantity;
}

/// Classe disponible pour la planification annuelle
/// (GET /pedagogy/annual-plans/classes).
class PedaAnnualPlanClass {
  final String classLevel;
  final String? label;

  const PedaAnnualPlanClass({required this.classLevel, this.label});

  factory PedaAnnualPlanClass.fromJson(Map<String, dynamic> json) =>
      PedaAnnualPlanClass(
        classLevel: _s(json['classLevel'] ?? json['code'] ?? json['level']) ?? '',
        label: _s(json['label'] ?? json['name'] ?? json['classLevel']),
      );
}

/// Planification annuelle d'une classe (GET /pedagogy/annual-plans).
class PedaAnnualPlan {
  final String id;
  final String? classLevel;
  final String? month;
  final int trimester;
  final String? week;
  final String? domain;
  // ⭐ 2026-12-12 — parité web (maternelle : cellule = domain + subDomain +
  //    month + week) : sous-domaine « période d'activité » du seed officiel.
  final String? subDomain;
  final String? theme;
  final String? content;
  final bool isCustom;

  const PedaAnnualPlan({
    required this.id,
    this.classLevel,
    this.month,
    required this.trimester,
    this.week,
    this.domain,
    this.subDomain,
    this.theme,
    this.content,
    this.isCustom = false,
  });

  factory PedaAnnualPlan.fromJson(Map<String, dynamic> json) =>
      PedaAnnualPlan(
        id: _s(json['id']) ?? '',
        classLevel: _s(json['classLevel']),
        month: _s(json['month'] ?? json['monthName']),
        trimester: _i(json['trimester']),
        week: _s(json['week'] ?? json['weekNumber']?.toString()),
        domain: _s(json['domain']),
        subDomain: _s(json['subDomain']),
        theme: _s(json['theme'] ?? json['themeTitle']),
        content: _s(json['content'] ?? json['description']),
        isCustom: json['isCustom'] == true,
      );
}

/// Devoir de l'espace pédagogique (GET /pedagogy-space/homeworks).
class PedaHomework {
  final String id;
  final String? title;
  final String? className;
  final String? subjectName;
  final String? dueDate;
  final int totalStudents;
  final int done;
  final int notDone;
  final int late;

  const PedaHomework({
    required this.id,
    this.title,
    this.className,
    this.subjectName,
    this.dueDate,
    required this.totalStudents,
    required this.done,
    required this.notDone,
    required this.late,
  });

  factory PedaHomework.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> cls =
        json['class'] is Map<String, dynamic> ? json['class'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> sub =
        json['subject'] is Map<String, dynamic> ? json['subject'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> stats =
        json['stats'] is Map<String, dynamic> ? json['stats'] as Map<String, dynamic> : const {};
    return PedaHomework(
      id: _s(json['id']) ?? '',
      title: _s(json['title'] ?? json['name']),
      className: _s(cls['name'] ?? json['className']),
      subjectName: _s(sub['name'] ?? json['subjectName']),
      dueDate: _s(json['dueDate'] ?? json['deadline']),
      totalStudents: _i(stats['totalStudents'] ?? json['totalStudents']),
      done: _i(stats['done'] ?? json['done']),
      notDone: _i(stats['notDone'] ?? json['notDone']),
      late: _i(stats['late'] ?? json['late']),
    );
  }
}

/// Classe d'un enseignant (GET /pedagogy-space/my-classes).
class PedaMyClass {
  final String id;
  final String? classId;
  final String? className;
  final String? schoolLevelName;
  final int totalStudents;
  final int boys;
  final int girls;
  final List<PedaMyClassSubject> subjects;
  final List<PedaMyClassStudent> students;

  const PedaMyClass({
    required this.id,
    this.classId,
    this.className,
    this.schoolLevelName,
    this.totalStudents = 0,
    this.boys = 0,
    this.girls = 0,
    this.subjects = const <PedaMyClassSubject>[],
    this.students = const <PedaMyClassStudent>[],
  });

  int get studentsCount => totalStudents > 0 ? totalStudents : students.length;

  factory PedaMyClass.fromJson(Map<String, dynamic> json) {
    List<Map<String, dynamic>> _l(dynamic v) =>
        v is List ? v.whereType<Map<String, dynamic>>().toList() : const <Map<String, dynamic>>[];
    return PedaMyClass(
      id: _s(json['id'] ?? json['classId']) ?? '',
      classId: _s(json['classId'] ?? json['id']),
      className: _s(json['className'] ?? json['name'] ?? json['class']?['name']),
      schoolLevelName: _s(json['schoolLevelName'] ?? json['class']?['schoolLevel']?['name']),
      totalStudents: _i(json['totalStudents'] ?? json['studentsCount'] ??
          json['effectif'] ?? json['_count']?['students']),
      boys: _i(json['boys'] ?? json['garcons']),
      girls: _i(json['girls'] ?? json['filles']),
      subjects: _l(json['subjects']).map(PedaMyClassSubject.fromJson).toList(),
      students: _l(json['students']).map(PedaMyClassStudent.fromJson).toList(),
    );
  }
}

class PedaMyClassSubject {
  final String? subjectId;
  final String? name;
  final num weeklyHours;

  const PedaMyClassSubject({this.subjectId, this.name, this.weeklyHours = 0});

  factory PedaMyClassSubject.fromJson(Map<String, dynamic> json) =>
      PedaMyClassSubject(
        subjectId: _s(json['subjectId'] ?? json['id']),
        name: _s(json['subjectName'] ?? json['name']),
        weeklyHours: _n(json['weeklyHours'] ?? json['hours']),
      );
}

class PedaMyClassStudent {
  final String studentId;
  final String? name;
  final String? matricule;
  final String? gender;

  const PedaMyClassStudent({required this.studentId, this.name, this.matricule, this.gender});

  factory PedaMyClassStudent.fromJson(Map<String, dynamic> json) =>
      PedaMyClassStudent(
        studentId: _s(json['studentId'] ?? json['id']) ?? '',
        name: _s(json['name'] ??
            (json['lastName'] != null
                ? '${json['lastName']} ${json['firstName'] ?? ''}'.trim()
                : null)),
        matricule: _s(json['matricule']),
        gender: _s(json['gender'] ?? json['sex']),
      );
}

/// Cahier journal d'une classe (GET /pedagogy-space/class-logs).
class PedaClassLog {
  final String id;
  final String? className;
  final String? teacherName;
  final String status;
  final String? weekStart;

  const PedaClassLog({
    required this.id,
    this.className,
    this.teacherName,
    required this.status,
    this.weekStart,
  });

  factory PedaClassLog.fromJson(Map<String, dynamic> json) =>
      PedaClassLog(
        id: _s(json['id']) ?? '',
        className: _s(json['className'] ?? json['classNameResolved'] ?? json['class']?['name']),
        teacherName: _s(json['teacherName'] ??
            '${json['teacherFirstName'] ?? ''} ${json['teacherLastName'] ?? ''}'.trim()),
        status: _s(json['status']) ?? 'SUBMITTED',
        weekStart: _s(json['weekStart'] ?? json['submittedAt'] ?? json['createdAt']),
      );
}

/// Compteurs du dashboard direction
/// (GET /pedagogy-space/director/pedagogy-dashboard).
class PedaDirectorCounts {
  final int totalPending;
  final int totalValidated;
  final int totalRejected;
  final int totalProcessed;
  final int validatedCahierJournals;
  final int validatedFiches;
  final int validatedAttendanceRegisters;
  final int validatedMonthlyEvaluations;
  final Map<String, dynamic> pendingFichesByType;
  final int pendingCahierJournals;
  final int totalCahierJournals;
  final int pendingFiches;
  final int totalFiches;
  final int pendingAttendanceRegisters;
  final int totalAttendanceRegisters;
  final int pendingMonthlyEvaluations;
  final int totalMonthlyEvaluations;
  final int pendingWeeklyLogs;
  final int pendingWeeklySummaries;
  final int pendingCahierTests;
  final int pendingMonthlyPlans;

  const PedaDirectorCounts({
    required this.totalPending,
    required this.totalValidated,
    required this.totalRejected,
    this.totalProcessed = 0,
    this.validatedCahierJournals = 0,
    this.validatedFiches = 0,
    this.validatedAttendanceRegisters = 0,
    this.validatedMonthlyEvaluations = 0,
    this.pendingFichesByType = const <String, dynamic>{},
    required this.pendingCahierJournals,
    required this.totalCahierJournals,
    required this.pendingFiches,
    required this.totalFiches,
    required this.pendingAttendanceRegisters,
    required this.totalAttendanceRegisters,
    required this.pendingMonthlyEvaluations,
    required this.totalMonthlyEvaluations,
    required this.pendingWeeklyLogs,
    required this.pendingWeeklySummaries,
    required this.pendingCahierTests,
    required this.pendingMonthlyPlans,
  });

  const PedaDirectorCounts.zero()
      : totalPending = 0,
        totalValidated = 0,
        totalRejected = 0,
        totalProcessed = 0,
        validatedCahierJournals = 0,
        validatedFiches = 0,
        validatedAttendanceRegisters = 0,
        validatedMonthlyEvaluations = 0,
        pendingFichesByType = const <String, dynamic>{},
        pendingCahierJournals = 0,
        totalCahierJournals = 0,
        pendingFiches = 0,
        totalFiches = 0,
        pendingAttendanceRegisters = 0,
        totalAttendanceRegisters = 0,
        pendingMonthlyEvaluations = 0,
        totalMonthlyEvaluations = 0,
        pendingWeeklyLogs = 0,
        pendingWeeklySummaries = 0,
        pendingCahierTests = 0,
        pendingMonthlyPlans = 0;

  factory PedaDirectorCounts.fromJson(Map<String, dynamic> json) =>
      PedaDirectorCounts(
        totalPending: _i(json['totalPending']),
        totalValidated: _i(json['totalValidated']),
        totalRejected: _i(json['totalRejected']),
        totalProcessed:
            _i(json['totalProcessed']) > 0
                ? _i(json['totalProcessed'])
                : _i(json['totalValidated']) + _i(json['totalRejected']),
        validatedCahierJournals: _i(json['validatedCahierJournals']),
        validatedFiches: _i(json['validatedFiches']),
        validatedAttendanceRegisters: _i(json['validatedAttendanceRegisters']),
        validatedMonthlyEvaluations: _i(json['validatedMonthlyEvaluations']),
        pendingFichesByType: json['pendingFichesByType'] is Map<String, dynamic>
            ? json['pendingFichesByType'] as Map<String, dynamic>
            : const <String, dynamic>{},
        pendingCahierJournals: _i(json['pendingCahierJournals']),
        totalCahierJournals: _i(json['totalCahierJournals']),
        pendingFiches: _i(json['pendingFiches']),
        totalFiches: _i(json['totalFiches']),
        pendingAttendanceRegisters: _i(json['pendingAttendanceRegisters']),
        totalAttendanceRegisters: _i(json['totalAttendanceRegisters']),
        pendingMonthlyEvaluations: _i(json['pendingMonthlyEvaluations']),
        totalMonthlyEvaluations: _i(json['totalMonthlyEvaluations']),
        pendingWeeklyLogs: _i(json['pendingWeeklyLogs']),
        pendingWeeklySummaries: _i(json['pendingWeeklySummaries']),
        pendingCahierTests: _i(json['pendingCahierTests']),
        pendingMonthlyPlans: _i(json['pendingMonthlyPlans']),
      );
}

// Données supplémentaires du compteur direction (champs optionnels du
// backend : totalProcessed, validés par catégorie, fiches par type).

/// Document pédagogique soumis en attente de validation direction
/// (GET /pedagogy-space/director/pending-*).
class PedaPendingDoc {
  final String id;
  final String type;
  final String? title;
  final String? teacherName;
  final String? className;
  final String? levelName;
  final String status;
  final String? submittedAt;
  final String? validatedAt;
  final String? rejectionReason;

  const PedaPendingDoc({
    required this.id,
    required this.type,
    this.title,
    this.teacherName,
    this.className,
    this.levelName,
    required this.status,
    this.submittedAt,
    this.validatedAt,
    this.rejectionReason,
  });

  factory PedaPendingDoc.fromJson(Map<String, dynamic> json, String type) =>
      PedaPendingDoc(
        id: _s(json['id']) ?? '',
        type: type,
        title: _s(json['title'] ?? json['name'] ?? json['theme']),
        teacherName: _s(json['teacherName'] ??
            '${json['teacherFirstName'] ?? ''} ${json['teacherLastName'] ?? ''}'.trim()),
        className: _s(json['className'] ?? json['classNameResolved'] ?? json['class']?['name']),
        levelName: _s(json['schoolLevelName'] ?? json['levelName']),
        status: _s(json['status']) ?? 'SUBMITTED',
        submittedAt: _s(json['submittedAt'] ?? json['createdAt']),
        validatedAt: _s(json['validatedAt'] ?? json['updatedAt']),
        rejectionReason: _s(json['rejectionReason'] ?? json['directorObservation']),
      );
}

// ─── Helpers partagés ────────────────────────────────────────────────────────

String? _s(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

num _n(dynamic v) =>
    v is num ? v : (v is String ? num.tryParse(v.replaceAll(',', '.')) ?? 0 : 0);

int _i(dynamic v) => _n(v).toInt();

/// Helpers publics — réutilisés par pedagogy_models2.dart (les underscores
/// sont privés à cette bibliothèque Dart).
String? pedaStr(dynamic v) => _s(v);
num pedaNum(dynamic v) => _n(v);
int pedaInt(dynamic v) => _i(v);

List<Map<String, dynamic>> _asMapList(dynamic data) {
  final List<dynamic> list = data is List
      ? data
      : (data is Map
          ? (data['data'] as List<dynamic>? ??
              data['items'] as List<dynamic>? ??
              data['results'] as List<dynamic>? ??
              const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

// ─── Repository ──────────────────────────────────────────────────────────────

class PedagogyRepository {
  PedagogyRepository(this._dio);

  final Dio _dio;

  // ── Tableau de bord (usePedagogyDashboardQueries.ts) ──
  Future<Map<String, dynamic>?> controlDashboard(String yearId) =>
      _get('/pedagogy/control/dashboard',
          query: <String, dynamic>{'academicYearId': yearId});

  Future<List<PedaKpiPoint>> controlSnapshots(String yearId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/pedagogy/control/snapshots',
        query: <String, dynamic>{'academicYearId': yearId}));
    return rows.map(PedaKpiPoint.fromJson).toList();
  }

  Future<List<PedaLevel>> structureLevels(String yearId, String? tenantId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/pedagogy/academic-structure/levels',
        query: <String, dynamic>{'academicYearId': yearId, 'tenant_id': tenantId}));
    return rows.map(PedaLevel.fromJson).toList();
  }

  Future<List<PedaTimetable>> timetables(String yearId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/timetables', query: <String, dynamic>{'academicYearId': yearId}));
    return rows.map(PedaTimetable.fromJson).toList();
  }

  Future<List<PedaRoom>> rooms(String yearId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/rooms', query: <String, dynamic>{'academicYearId': yearId}));
    return rows.map(PedaRoom.fromJson).toList();
  }

  Future<Map<String, dynamic>?> directorPedagogyDashboard(String yearId) =>
      _get('/pedagogy-space/director/pedagogy-dashboard',
          query: <String, dynamic>{'academicYearId': yearId});

  // ── Matières & programmes ──
  Future<List<PedaSubject>> subjects(String yearId, {String? language}) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/subjects',
        query: <String, dynamic>{'academicYearId': yearId, 'language': language}));
    return rows.map(PedaSubject.fromJson).toList();
  }

  Future<List<PedaClassroom>> classes(String yearId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/pedagogy/academic-structure/classes',
        query: <String, dynamic>{'academicYearId': yearId}));
    return rows.map(PedaClassroom.fromJson).toList();
  }

  Future<List<PedaSeries>> series(String yearId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/pedagogy/academic-series',
        query: <String, dynamic>{'academicYearId': yearId}));
    return rows.map(PedaSeries.fromJson).toList();
  }

  Future<List<PedaClassSubject>> classSubjects(String yearId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/pedagogy/class-subjects',
        query: <String, dynamic>{'academicYearId': yearId}));
    return rows.map(PedaClassSubject.fromJson).toList();
  }

  // ── Enseignants & Affectations ──
  Future<List<PedaTeacher>> teachers() async {
    final List<Map<String, dynamic>> rows =
        _asMapList(await _getRaw('/teachers', query: const <String, dynamic>{}));
    return rows.map(PedaTeacher.fromJson).toList();
  }

  Future<List<PedaTeacherProfile>> teacherProfiles(String yearId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/pedagogy/teacher-profiles',
        query: <String, dynamic>{'academicYearId': yearId}));
    return rows.map(PedaTeacherProfile.fromJson).toList();
  }

  // ── Emploi du temps (liste) — voir timetables() ──

  // ── Planification annuelle ──
  Future<List<PedaAnnualPlanClass>> annualPlanClasses(String yearId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/pedagogy/annual-plans/classes',
        query: <String, dynamic>{'academicYearId': yearId}));
    return rows.map(PedaAnnualPlanClass.fromJson).toList();
  }

  Future<List<PedaAnnualPlan>> annualPlans(String yearId, String classLevel) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/pedagogy/annual-plans',
        query: <String, dynamic>{'academicYearId': yearId, 'classLevel': classLevel}));
    return rows.map(PedaAnnualPlan.fromJson).toList();
  }

  // ── Matériel Pédagogique ──
  Future<List<PedaMaterial>> pedagogicalMaterials(String yearId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/pedagogy/pedagogical-materials',
        query: <String, dynamic>{'academicYearId': yearId}));
    return rows.map(PedaMaterial.fromJson).toList();
  }

  // ── Espace Pédagogie (vue enseignant / admin) ──
  Future<List<PedaHomework>> homeworks(String yearId, {String? classId}) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/pedagogy-space/homeworks',
        query: <String, dynamic>{'academicYearId': yearId, 'classId': classId}));
    return rows.map(PedaHomework.fromJson).toList();
  }

  Future<List<PedaMyClass>> myClasses(String teacherId, String yearId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/pedagogy-space/my-classes',
        query: <String, dynamic>{'teacherId': teacherId, 'academicYearId': yearId}));
    return rows.map(PedaMyClass.fromJson).toList();
  }

  Future<List<PedaClassLog>> classLogs(String teacherId, String yearId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/pedagogy-space/class-logs',
        query: <String, dynamic>{'teacherId': teacherId, 'academicYearId': yearId}));
    return rows.map(PedaClassLog.fromJson).toList();
  }

  // ── Validation Direction (pending documents) ──
  Future<List<PedaPendingDoc>> pendingDocs(
    String yearId,
    String kind, {
    String status = 'SUBMITTED',
  }) async {
    final String path = '/pedagogy-space/director/pending-$kind';
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(path,
        query: <String, dynamic>{'academicYearId': yearId, 'status': status}));
    return rows.map((Map<String, dynamic> j) => PedaPendingDoc.fromJson(j, kind)).toList();
  }

  // ── Helpers privés ──
  Future<Map<String, dynamic>?> _get(String path,
      {Map<String, dynamic> query = const <String, dynamic>{}}) async {
    final dynamic data = await _getRaw(path, query: query);
    return data is Map<String, dynamic> ? data : null;
  }

  Future<dynamic> _getRaw(String path,
      {Map<String, dynamic> query = const <String, dynamic>{}}) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(
        path,
        queryParameters: _clean(query),
      );
      return res.data;
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> _clean(Map<String, dynamic> query) {
    final Map<String, dynamic> out = <String, dynamic>{};
    query.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }
}
