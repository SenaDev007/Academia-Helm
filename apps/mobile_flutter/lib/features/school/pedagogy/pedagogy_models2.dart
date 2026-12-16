import 'pedagogy_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Modèles riches du module Pédagogie (CRUD complet) — mêmes endpoints NestJS
// que le web. Réutilise les helpers null-safe du repository de base.
// ═══════════════════════════════════════════════════════════════════════════

/// Niveau scolaire (GET /school-levels) — comparaisons par CODE, comme le web.
class PedaSchoolLevel {
  final String id;
  final String? name;
  final String? code;
  final String? label;

  const PedaSchoolLevel({required this.id, this.name, this.code, this.label});

  factory PedaSchoolLevel.fromJson(Map<String, dynamic> json) =>
      PedaSchoolLevel(
        id: pedaStr(json['id']) ?? '',
        name: pedaStr(json['name'] ?? json['label']),
        // ⭐ 2026-12-14 — l'API REST /school-levels (TypeORM) sérialise la
        //    colonne `code` sous la clé `type` (enum SchoolLevelType :
        //    MATERNELLE/PRIMAIRE/SECONDAIRE) → code toujours null avant.
        code: pedaStr(json['code'] ?? json['key'] ?? json['type']),
        label: pedaStr(json['label'] ?? json['name']),
      );

  String get display => label ?? name ?? code ?? 'Niveau';
}

/// Profil académique complet (GET /pedagogy/teacher-profiles?academicYearId=).
class PedaProfileFull {
  final String id;
  final String? teacherId;
  final String? teacherName;
  final String? teacherMatricule;

  /// ⭐ 2026-12-12 — EMAIL de l'enseignant (teacher.email) — sert à retrouver
  ///    « MON » profil comme le web (PedagogicalSpaceWorkspace : match
  ///    teacher.email === user.email || teacher.matricule === user.matricule).
  final String? teacherEmail;
  final String? schoolLevelName;
  final String? schoolLevelCode;
  final num maxWeeklyHours;
  final bool isSemainier;
  final List<PedaQualification> qualifications;
  final List<PedaLevelAuth> levelAuths;
  final List<PedaAvailability> availabilities;
  final List<PedaProfileAssignment> assignments;

  const PedaProfileFull({
    required this.id,
    this.teacherId,
    this.teacherName,
    this.teacherMatricule,
    this.teacherEmail,
    this.schoolLevelName,
    this.schoolLevelCode,
    required this.maxWeeklyHours,
    required this.isSemainier,
    this.qualifications = const <PedaQualification>[],
    this.levelAuths = const <PedaLevelAuth>[],
    this.availabilities = const <PedaAvailability>[],
    this.assignments = const <PedaProfileAssignment>[],
  });

  factory PedaProfileFull.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> teacher =
        json['teacher'] is Map<String, dynamic> ? json['teacher'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> level =
        teacher['schoolLevel'] is Map<String, dynamic> ? teacher['schoolLevel'] as Map<String, dynamic> : const {};
    List<Map<String, dynamic>> _l(dynamic v) {
      if (v is List) {
        return v.whereType<Map<String, dynamic>>().toList();
      }
      return const <Map<String, dynamic>>[];
    }

    return PedaProfileFull(
      id: pedaStr(json['id']) ?? '',
      teacherId: pedaStr(teacher['id'] ?? json['teacherId']),
      teacherName: pedaStr(teacher['lastName'] != null
          ? '${teacher['lastName']} ${teacher['firstName'] ?? ''}'.trim()
          : null),
      teacherMatricule: pedaStr(teacher['matricule']),
      // ⭐ 2026-12-12 — email de l'enseignant inclus par l'API (profileInclude
      //    teacher.select email: true) — utilisé par l'Espace Pédagogie.
      teacherEmail: pedaStr(teacher['email']),
      schoolLevelName: pedaStr(level['name'] ?? teacher['schoolLevelName']),
      schoolLevelCode: pedaStr(level['code']),
      maxWeeklyHours: pedaNum(json['maxWeeklyHours'] ?? 18),
      isSemainier: json['isSemainier'] == true,
      qualifications: _l(json['subjectQualifications'])
          .map(PedaQualification.fromJson)
          .toList(),
      levelAuths: _l(json['levelAuthorizations']).map(PedaLevelAuth.fromJson).toList(),
      availabilities: _l(json['availabilities']).map(PedaAvailability.fromJson).toList(),
      assignments: _l(json['assignments'] ?? json['classAssignments'])
          .map(PedaProfileAssignment.fromJson)
          .toList(),
    );
  }
}

class PedaQualification {
  final String? subjectId;
  final String? subjectName;
  final String? subjectCode;
  final bool certified;

  const PedaQualification(
      {this.subjectId, this.subjectName, this.subjectCode, this.certified = false});

  factory PedaQualification.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> sub =
        json['subject'] is Map<String, dynamic> ? json['subject'] as Map<String, dynamic> : const {};
    return PedaQualification(
      subjectId: pedaStr(sub['id'] ?? json['subjectId']),
      subjectName: pedaStr(sub['name']),
      subjectCode: pedaStr(sub['code']),
      certified: json['certified'] == true,
    );
  }
}

class PedaLevelAuth {
  final String? levelId;
  final String? levelName;

  const PedaLevelAuth({this.levelId, this.levelName});

  factory PedaLevelAuth.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> lv =
        json['level'] is Map<String, dynamic> ? json['level'] as Map<String, dynamic> : const {};
    return PedaLevelAuth(
      levelId: pedaStr(lv['id'] ?? json['levelId']),
      levelName: pedaStr(lv['name'] ?? lv['label']),
    );
  }
}

class PedaAvailability {
  final String? id;
  final int dayOfWeek; // 1 = Lundi … 6 = Samedi
  final String? startTime;
  final String? endTime;
  final String status; // AVAILABLE / PREFERRED / UNAVAILABLE

  const PedaAvailability(
      {this.id, required this.dayOfWeek, this.startTime, this.endTime, this.status = 'AVAILABLE'});

  factory PedaAvailability.fromJson(Map<String, dynamic> json) =>
      PedaAvailability(
        id: pedaStr(json['id']),
        dayOfWeek: pedaInt(json['dayOfWeek'] ?? json['day']),
        startTime: pedaStr(json['startTime']),
        endTime: pedaStr(json['endTime']),
        status: pedaStr(json['status']) ?? 'AVAILABLE',
      );
}

class PedaProfileAssignment {
  final String? id;
  final String? subjectName;
  final String? className;
  final num weeklyHours;

  const PedaProfileAssignment(
      {this.id, this.subjectName, this.className, this.weeklyHours = 0});

  factory PedaProfileAssignment.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> cs =
        json['classSubject'] is Map<String, dynamic> ? json['classSubject'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> sub =
        cs['subject'] is Map<String, dynamic> ? cs['subject'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> cls =
        json['class'] is Map<String, dynamic> ? json['class'] as Map<String, dynamic> : const {};
    return PedaProfileAssignment(
      id: pedaStr(json['id']),
      subjectName: pedaStr(sub['name'] ?? cs['subjectName']),
      className: pedaStr(cls['name'] ?? cs['className'] ?? json['className']),
      weeklyHours: pedaNum(cs['weeklyHours'] ?? json['weeklyHours']),
    );
  }
}

/// Enseignant enrichi (GET /teachers + profils).
class PedaTeacherFull {
  final String id;
  final String firstName;
  final String lastName;
  final String? email;
  final String? matricule;
  final String? position;
  final String status;
  final String? photoUrl;
  final String? schoolLevelName;
  final String? schoolLevelCode;
  final List<String> languages;
  final bool isSemainier;
  final PedaProfileFull? profile;

  const PedaTeacherFull({
    required this.id,
    required this.firstName,
    required this.lastName,
    this.email,
    this.matricule,
    this.position,
    this.status = 'ACTIVE',
    this.photoUrl,
    this.schoolLevelName,
    this.schoolLevelCode,
    this.languages = const <String>[],
    this.isSemainier = false,
    this.profile,
  });

  String get fullName => '$lastName $firstName'.trim();

  bool get isMatPri {
    final String c = (schoolLevelCode ?? schoolLevelName ?? '').toUpperCase();
    return c.contains('MATERN') || c.contains('PRIMA');
  }

  factory PedaTeacherFull.fromJson(Map<String, dynamic> json, {PedaProfileFull? profile}) {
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
    return PedaTeacherFull(
      id: pedaStr(json['id']) ?? '',
      firstName: pedaStr(json['firstName']) ?? '',
      lastName: pedaStr(json['lastName']) ?? '',
      email: pedaStr(json['email']),
      matricule: pedaStr(json['matricule']),
      position: pedaStr(json['position']),
      status: pedaStr(json['status']) ?? 'ACTIVE',
      photoUrl: pedaStr(json['photoUrl'] ?? json['photoUrlHd']),
      schoolLevelName: pedaStr(level['name']),
      schoolLevelCode: pedaStr(level['code']),
      languages: parsed,
      isSemainier: profile?.isSemainier ?? false,
      profile: profile,
    );
  }
}

/// Groupe multigrade (GET /multigrade?academicYearId=).
class PedaMultigrade {
  final String id;
  final String? teacherId;
  final String? teacherName;
  final String? teacherMatricule;
  final String? language;
  final String? notes;
  final bool isActive;
  final List<String> classNames;
  final List<String> classIds;

  const PedaMultigrade({
    required this.id,
    this.teacherId,
    this.teacherName,
    this.teacherMatricule,
    this.language,
    this.notes,
    this.isActive = true,
    this.classNames = const <String>[],
    this.classIds = const <String>[],
  });

  factory PedaMultigrade.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> teacher =
        json['teacher'] is Map<String, dynamic> ? json['teacher'] as Map<String, dynamic> : const {};
    final List<Map<String, dynamic>> classes = json['classes'] is List
        ? (json['classes'] as List).whereType<Map<String, dynamic>>().toList()
        : const <Map<String, dynamic>>[];
    return PedaMultigrade(
      id: pedaStr(json['id']) ?? '',
      teacherId: pedaStr(teacher['id'] ?? json['teacherId']),
      teacherName: pedaStr(teacher['lastName'] != null
          ? '${teacher['lastName']} ${teacher['firstName'] ?? ''}'.trim()
          : json['teacherName']),
      teacherMatricule: pedaStr(teacher['matricule']),
      language: pedaStr(json['language']),
      notes: pedaStr(json['notes']),
      isActive: json['isActive'] != false,
      classNames: classes
          .map((Map<String, dynamic> c) => pedaStr(c['name']) ?? '')
          .where((String n) => n.isNotEmpty)
          .toList(),
      classIds: classes.map((Map<String, dynamic> c) => pedaStr(c['id']) ?? '').toList(),
    );
  }
}

/// Section physique (GET /pedagogy/academic-structure/sections).
class PedaSection {
  final String id;
  final String? name;
  final String? officialClassId;
  final String? officialClassName;
  final String? mainTeacherId;
  final String? mainTeacherName;
  final int capacity;
  final String? schoolLevelCode;

  /// ⭐ 2026-12-14 — nom du niveau pédagogique (officialClass.level.name,
  ///    ex. « Maternelle » / « Primaire » / « Secondaire ») — miroir web
  ///    AssignmentsWorkspace `selectedOfficialClass?.level?.name` : sert à
  ///    déterminer le mode Titulaire vs Spécialiste SANS dépendre du nom de
  ///    la classe officielle.
  final String? levelName;

  const PedaSection({
    required this.id,
    this.name,
    this.officialClassId,
    this.officialClassName,
    this.mainTeacherId,
    this.mainTeacherName,
    this.capacity = 0,
    this.schoolLevelCode,
    this.levelName,
  });

  factory PedaSection.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> oc =
        json['officialClass'] is Map<String, dynamic> ? json['officialClass'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> mt =
        json['mainTeacher'] is Map<String, dynamic> ? json['mainTeacher'] as Map<String, dynamic> : const {};
    // ⭐ 2026-12-14 — CORRECTION (bug « Désigner un professeur principal »
    //    affiché alors que la désignation existe) : le service
    //    findAllClassSections inclut `schoolLevel: {id, code, name}` AU NIVEAU
    //    RACINE de la section (table school_levels via Class.schoolLevelId) et
    //    `officialClass.level` (pedagogy_academic_levels). Le mobile lisait
    //    `officialClass.schoolLevel` — clé INEXISTANTE → schoolLevelCode
    //    TOUJOURS null → détection mat/pri uniquement par le nom de classe.
    final Map<String, dynamic> lv =
        json['schoolLevel'] is Map<String, dynamic> ? json['schoolLevel'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> lvl =
        oc['level'] is Map<String, dynamic> ? oc['level'] as Map<String, dynamic> : const {};
    return PedaSection(
      id: pedaStr(json['id']) ?? '',
      name: pedaStr(json['name']),
      officialClassId: pedaStr(oc['id'] ?? json['officialClassId']),
      officialClassName: pedaStr(oc['name'] ?? json['officialClassName']),
      mainTeacherId: pedaStr(mt['id'] ?? json['mainTeacherId']),
      mainTeacherName: pedaStr(mt['lastName'] != null
          ? '${mt['lastName']} ${mt['firstName'] ?? ''}'.trim()
          : json['mainTeacherName']),
      capacity: pedaInt(json['capacity']),
      // schoolLevel.code (school_levels) PUIS officialClass.level.name
      // (pedagogy_academic_levels) PUIS fallback legacy.
      schoolLevelCode: pedaStr(lv['code'] ?? json['schoolLevelCode'] ?? lvl['name'] ?? oc['schoolLevelCode']),
      levelName: pedaStr(lvl['name'] ?? json['levelName']),
    );
  }
}

/// Affectation enseignant ↔ classe-matière (GET /pedagogy/teacher-class-assignments).
class PedaTeachAssign {
  final String id;
  final String? teacherId;
  final String? teacherName;
  final String? classSubjectId;
  final String? subjectName;
  final String? classId;
  final String? className;

  const PedaTeachAssign({
    required this.id,
    this.teacherId,
    this.teacherName,
    this.classSubjectId,
    this.subjectName,
    this.classId,
    this.className,
  });

  factory PedaTeachAssign.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> teacher =
        json['teacher'] is Map<String, dynamic> ? json['teacher'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> cs =
        json['classSubject'] is Map<String, dynamic> ? json['classSubject'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> sub =
        cs['subject'] is Map<String, dynamic> ? cs['subject'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> cls =
        json['class'] is Map<String, dynamic> ? json['class'] as Map<String, dynamic> : const {};
    return PedaTeachAssign(
      id: pedaStr(json['id']) ?? '',
      teacherId: pedaStr(teacher['id'] ?? json['teacherId']),
      teacherName: pedaStr(teacher['lastName'] != null
          ? '${teacher['lastName']} ${teacher['firstName'] ?? ''}'.trim()
          : json['teacherName']),
      classSubjectId: pedaStr(cs['id'] ?? json['classSubjectId']),
      subjectName: pedaStr(sub['name'] ?? cs['subjectName']),
      classId: pedaStr(cls['id'] ?? json['classId']),
      className: pedaStr(cls['name'] ?? json['className']),
    );
  }
}

/// Lien matière↔classe enrichi (class-subjects avec id de lien + assignations).
class PedaLinkFull {
  final String id;
  final String? classId;
  final String? className;
  final String? subjectId;
  final String? subjectName;
  final String? subjectCode;
  // ⭐ 2026-12-12 — parité web (SubjectsWorkspace loadClassSubjects) :
  //    langue de la matière liée (link.subject.language) → filtrage piste FR/EN.
  final String? subjectLanguage;
  final num coefficient;
  final num weeklyHours; // minutes
  final int assignmentsCount;
  final List<PedaTeachAssign> assignments;

  const PedaLinkFull({
    required this.id,
    this.classId,
    this.className,
    this.subjectId,
    this.subjectName,
    this.subjectCode,
    this.subjectLanguage,
    required this.coefficient,
    required this.weeklyHours,
    this.assignmentsCount = 0,
    this.assignments = const <PedaTeachAssign>[],
  });

  factory PedaLinkFull.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> cls =
        json['academicClass'] is Map<String, dynamic> ? json['academicClass'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> sub =
        json['subject'] is Map<String, dynamic> ? json['subject'] as Map<String, dynamic> : const {};
    final List<Map<String, dynamic>> asg = json['assignments'] is List
        ? (json['assignments'] as List).whereType<Map<String, dynamic>>().toList()
        : const <Map<String, dynamic>>[];
    return PedaLinkFull(
      id: pedaStr(json['id']) ?? '',
      classId: pedaStr(cls['id'] ?? json['classId'] ?? json['academicClassId']),
      className: pedaStr(cls['name'] ?? json['className']),
      subjectId: pedaStr(sub['id'] ?? json['subjectId']),
      subjectName: pedaStr(sub['name'] ?? json['subjectName']),
      subjectCode: pedaStr(sub['code']),
      subjectLanguage: pedaStr(sub['language']),
      coefficient: pedaNum(json['coefficient'] ?? 1),
      weeklyHours: pedaNum(json['weeklyHours'] ?? 0),
      assignmentsCount: asg.length,
      assignments: asg.map(PedaTeachAssign.fromJson).toList(),
    );
  }
}

/// Séance d'un emploi du temps (GET /timetables/:id → entries[]).
class PedaTimetableEntry {
  final String id;
  final int dayOfWeek;
  final String? startTime;
  final String? endTime;
  final int duration;
  final String? step;
  final String? subjectId;
  final String? subjectName;
  final String? classId;
  final String? className;

  const PedaTimetableEntry({
    required this.id,
    required this.dayOfWeek,
    this.startTime,
    this.endTime,
    this.duration = 30,
    this.step,
    this.subjectId,
    this.subjectName,
    this.classId,
    this.className,
  });

  factory PedaTimetableEntry.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> sub =
        json['subject'] is Map<String, dynamic> ? json['subject'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> cls =
        json['class'] is Map<String, dynamic> ? json['class'] as Map<String, dynamic> : const {};
    return PedaTimetableEntry(
      id: pedaStr(json['id']) ?? '',
      dayOfWeek: pedaInt(json['dayOfWeek']),
      startTime: pedaStr(json['startTime']),
      endTime: pedaStr(json['endTime']),
      duration: pedaInt(json['duration'] ?? 30),
      step: pedaStr(json['step']),
      subjectId: pedaStr(sub['id'] ?? json['subjectId']),
      subjectName: pedaStr(sub['name'] ?? json['subjectName']),
      classId: pedaStr(cls['id'] ?? json['classId']),
      className: pedaStr(cls['name'] ?? json['className']),
    );
  }
}

/// Configuration jours/créneaux (GET /timetable-engine/config).
class PedaTimeConfig {
  final List<int> schoolDays;
  final List<PedaTimeBlock> blocks;

  const PedaTimeConfig({required this.schoolDays, this.blocks = const <PedaTimeBlock>[]});

  factory PedaTimeConfig.fromJson(Map<String, dynamic> json) {
    final dynamic days = json['schoolDays'];
    final List<int> d = days is List
        ? days.map((dynamic e) => pedaInt(e)).where((int e) => e > 0).toList()
        : const <int>[1, 2, 3, 4, 5];
    final dynamic blocks = json['timeBlocks'];
    final List<PedaTimeBlock> b = blocks is List
        ? blocks.whereType<Map<String, dynamic>>().map(PedaTimeBlock.fromJson).toList()
        : const <PedaTimeBlock>[];
    return PedaTimeConfig(schoolDays: d, blocks: b);
  }
}

class PedaTimeBlock {
  final String? start;
  final String? end;
  final String type; // BLOCK / BREAK / LUNCH / RECESS / STUDY / ACTIVITY / ASSEMBLY / CEREMONY
  final List<int> activeDays;

  const PedaTimeBlock({this.start, this.end, this.type = 'BLOCK', this.activeDays = const <int>[]});

  factory PedaTimeBlock.fromJson(Map<String, dynamic> json) {
    final dynamic ad = json['activeDays'];
    final List<int> days = ad is List ? ad.map((dynamic e) => pedaInt(e)).toList() : const <int>[];
    return PedaTimeBlock(
      start: pedaStr(json['start'] ?? json['startTime']),
      end: pedaStr(json['end'] ?? json['endTime']),
      type: pedaStr(json['type']) ?? 'BLOCK',
      activeDays: days,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'start': start,
        'end': end,
        'type': type,
        if (activeDays.isNotEmpty) 'activeDays': activeDays,
      };
}

/// Matériel pédagogique complet (GET /pedagogy/pedagogical-materials).
class PedaMaterialFull {
  final String id;
  final String? code;
  final String? name;
  final String? description;
  final String category;
  final String? schoolLevelId;
  final String? schoolLevelName;
  final String? subjectId;
  final String? subjectName;
  final bool isActive;
  final num stockTotal;
  final num stockAvailable;

  const PedaMaterialFull({
    required this.id,
    this.code,
    this.name,
    this.description,
    required this.category,
    this.schoolLevelId,
    this.schoolLevelName,
    this.subjectId,
    this.subjectName,
    this.isActive = true,
    this.stockTotal = 0,
    this.stockAvailable = 0,
  });

  factory PedaMaterialFull.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> lv =
        json['schoolLevel'] is Map<String, dynamic> ? json['schoolLevel'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> sub =
        json['subject'] is Map<String, dynamic> ? json['subject'] as Map<String, dynamic> : const {};
    num total = 0;
    num avail = 0;
    if (json['stocks'] is List) {
      for (final Map<String, dynamic> s in (json['stocks'] as List)
          .whereType<Map<String, dynamic>>()) {
        total += pedaNum(s['quantityTotal']);
        avail += pedaNum(s['quantityAvailable']);
      }
    }
    total = pedaNum(json['stockTotal'] ?? json['quantityTotal'] ?? total);
    avail = pedaNum(json['stockAvailable'] ?? json['quantityAvailable'] ?? avail);
    return PedaMaterialFull(
      id: pedaStr(json['id']) ?? '',
      code: pedaStr(json['code']),
      name: pedaStr(json['name']),
      description: pedaStr(json['description']),
      category: pedaStr(json['category']) ?? 'OTHER',
      schoolLevelId: pedaStr(lv['id'] ?? json['schoolLevelId']),
      schoolLevelName: pedaStr(lv['name']),
      subjectId: pedaStr(sub['id'] ?? json['subjectId']),
      subjectName: pedaStr(sub['name']),
      isActive: json['isActive'] != false,
      stockTotal: total,
      stockAvailable: avail,
    );
  }
}

/// Affectation de matériel à un enseignant (GET /pedagogy/teacher-material-assignments).
class PedaMaterialAssign {
  final String id;
  final String? teacherId;
  final String? teacherName;
  final String? teacherMatricule;
  final String? materialId;
  final String? materialName;
  final String? materialCode;
  final num quantity;
  final String? conditionAtIssue;
  final String? className;
  final String? schoolLevelName;
  final num returnQuantity;
  final String? returnCondition;
  final String? returnNotes;
  final String returnStatus; // PENDING / SUBMITTED / VALIDATED / REJECTED
  final String? returnSignatureUrl;
  final bool signed;
  final String? signedAt;
  final String? rejectionReason;
  final String? notes;

  const PedaMaterialAssign({
    required this.id,
    this.teacherId,
    this.teacherName,
    this.teacherMatricule,
    this.materialId,
    this.materialName,
    this.materialCode,
    required this.quantity,
    this.conditionAtIssue,
    this.className,
    this.schoolLevelName,
    this.returnQuantity = 0,
    this.returnCondition,
    this.returnNotes,
    this.returnStatus = 'PENDING',
    this.returnSignatureUrl,
    this.signed = false,
    this.signedAt,
    this.rejectionReason,
    this.notes,
  });

  factory PedaMaterialAssign.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> teacher =
        json['teacher'] is Map<String, dynamic> ? json['teacher'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> mat =
        json['material'] is Map<String, dynamic> ? json['material'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> cls =
        json['class'] is Map<String, dynamic> ? json['class'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> lv =
        mat['schoolLevel'] is Map<String, dynamic> ? mat['schoolLevel'] as Map<String, dynamic> : const {};
    return PedaMaterialAssign(
      id: pedaStr(json['id']) ?? '',
      teacherId: pedaStr(teacher['id'] ?? json['teacherId']),
      teacherName: pedaStr(teacher['lastName'] != null
          ? '${teacher['lastName']} ${teacher['firstName'] ?? ''}'.trim()
          : json['teacherName']),
      teacherMatricule: pedaStr(teacher['matricule']),
      materialId: pedaStr(mat['id'] ?? json['materialId']),
      materialName: pedaStr(mat['name'] ?? json['materialName']),
      materialCode: pedaStr(mat['code']),
      quantity: pedaNum(json['quantity']),
      conditionAtIssue: pedaStr(json['conditionAtIssue']),
      className: pedaStr(cls['name'] ?? json['className']),
      schoolLevelName: pedaStr(lv['name'] ?? json['schoolLevelName']),
      returnQuantity: pedaNum(json['returnQuantity']),
      returnCondition: pedaStr(json['returnCondition']),
      returnNotes: pedaStr(json['returnNotes']),
      returnStatus: pedaStr(json['returnStatus']) ?? 'PENDING',
      returnSignatureUrl: pedaStr(json['returnSignatureUrl']),
      signed: json['signed'] == true || pedaStr(json['signedAt']) != null,
      signedAt: pedaStr(json['signedAt']),
      rejectionReason: pedaStr(json['rejectionReason']),
      notes: pedaStr(json['notes']),
    );
  }
}

/// Comparaison retours (GET /pedagogy/material-returns/return-comparison).
class PedaReturnComparison {
  final String? teacherId;
  final String? teacherName;
  final String? teacherMatricule;
  final String? schoolLevelName;
  final int itemsCount;
  final num totalReceived;
  final num totalReturned;
  final num totalLost;
  final num difference;
  final String status;

  const PedaReturnComparison({
    this.teacherId,
    this.teacherName,
    this.teacherMatricule,
    this.schoolLevelName,
    required this.itemsCount,
    required this.totalReceived,
    required this.totalReturned,
    required this.totalLost,
    required this.difference,
    this.status = 'AUCUN',
  });

  factory PedaReturnComparison.fromJson(Map<String, dynamic> json) =>
      PedaReturnComparison(
        teacherId: pedaStr(json['teacherId']),
        teacherName: pedaStr(json['teacherName']),
        teacherMatricule: pedaStr(json['teacherMatricule']),
        schoolLevelName: pedaStr(json['schoolLevelName']),
        itemsCount: pedaInt(json['itemsCount']),
        totalReceived: pedaNum(json['totalReceived']),
        totalReturned: pedaNum(json['totalReturned']),
        totalLost: pedaNum(json['totalLost']),
        difference: pedaNum(json['difference']),
        status: pedaStr(json['status']) ?? 'AUCUN',
      );
}

/// Enseignants par niveau (GET /pedagogy/material-returns/teachers-by-level).
class PedaTeachersByLevel {
  final String? schoolLevelId;
  final String? schoolLevelName;
  final List<PedaTeacherRow> teachers;

  const PedaTeachersByLevel({this.schoolLevelId, this.schoolLevelName, this.teachers = const <PedaTeacherRow>[]});

  factory PedaTeachersByLevel.fromJson(Map<String, dynamic> json) {
    final List<Map<String, dynamic>> t = json['teachers'] is List
        ? (json['teachers'] as List).whereType<Map<String, dynamic>>().toList()
        : const <Map<String, dynamic>>[];
    return PedaTeachersByLevel(
      schoolLevelId: pedaStr(json['schoolLevelId']),
      schoolLevelName: pedaStr(json['schoolLevelName']),
      teachers: t.map(PedaTeacherRow.fromJson).toList(),
    );
  }
}

class PedaTeacherRow {
  final String id;
  final String? fullName;
  final String? email;
  final String? matricule;

  const PedaTeacherRow({required this.id, this.fullName, this.email, this.matricule});

  factory PedaTeacherRow.fromJson(Map<String, dynamic> json) => PedaTeacherRow(
        id: pedaStr(json['id']) ?? '',
        fullName: pedaStr(json['fullName'] ?? json['name']),
        email: pedaStr(json['email']),
        matricule: pedaStr(json['matricule']),
      );
}

/// Semainier (GET /pedagogy-space/seminar-config?academicYearId=).
class PedaSeminarConfig {
  final String id;
  final int weekNumber;
  final int trimester;
  final String? weekStartDate;
  final String? weekEndDate;
  final String? teacherId;
  final String? teacherName;
  final String? teacherMatricule;
  final List<String> classNames;
  final String? teacherSignature;
  final String status; // PENDING / SIGNED / SUBMITTED / VALIDATED / REJECTED

  const PedaSeminarConfig({
    required this.id,
    required this.weekNumber,
    this.trimester = 1,
    this.weekStartDate,
    this.weekEndDate,
    this.teacherId,
    this.teacherName,
    this.teacherMatricule,
    this.classNames = const <String>[],
    this.teacherSignature,
    this.status = 'PENDING',
  });

  factory PedaSeminarConfig.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> teacher =
        json['teacher'] is Map<String, dynamic> ? json['teacher'] as Map<String, dynamic> : const {};
    final List<String> names = <String>[];
    if (json['classNames'] is List) {
      names.addAll((json['classNames'] as List).map((dynamic e) => '$e'));
    } else if (json['classes'] is List) {
      for (final Map<String, dynamic> c in (json['classes'] as List)
          .whereType<Map<String, dynamic>>()) {
        final String? n = pedaStr(c['name']);
        if (n != null) names.add(n);
      }
    }
    return PedaSeminarConfig(
      id: pedaStr(json['id']) ?? '',
      weekNumber: pedaInt(json['weekNumber']),
      trimester: pedaInt(json['trimester'] ?? 1),
      weekStartDate: pedaStr(json['weekStartDate'] ?? json['startDate']),
      weekEndDate: pedaStr(json['weekEndDate'] ?? json['endDate']),
      teacherId: pedaStr(teacher['id'] ?? json['teacherId']),
      teacherName: pedaStr(teacher['lastName'] != null
          ? '${teacher['lastName']} ${teacher['firstName'] ?? ''}'.trim()
          : json['teacherName']),
      teacherMatricule: pedaStr(teacher['matricule']),
      classNames: names,
      teacherSignature: pedaStr(json['teacherSignature']),
      status: pedaStr(json['status']) ?? 'PENDING',
    );
  }
}

/// Cahier de texte (GET /pedagogy-space/cahier-textes).
class PedaCahierTexte {
  final String id;
  final String? testTitle;
  final String? courseTitle;
  final String? startTime;
  final String? endTime;
  final String? content;
  final String? lessonDate;
  final String? subjectName;
  final String? className;
  final String? teacherName;

  const PedaCahierTexte({
    required this.id,
    this.testTitle,
    this.courseTitle,
    this.startTime,
    this.endTime,
    this.content,
    this.lessonDate,
    this.subjectName,
    this.className,
    this.teacherName,
  });

  factory PedaCahierTexte.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> sub =
        json['subject'] is Map<String, dynamic> ? json['subject'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> teacher =
        json['teacher'] is Map<String, dynamic> ? json['teacher'] as Map<String, dynamic> : const {};
    return PedaCahierTexte(
      id: pedaStr(json['id']) ?? '',
      testTitle: pedaStr(json['testTitle']),
      courseTitle: pedaStr(json['courseTitle'] ?? json['title']),
      startTime: pedaStr(json['startTime']),
      endTime: pedaStr(json['endTime']),
      content: pedaStr(json['content']),
      lessonDate: pedaStr(json['lessonDate'] ?? json['testDate']),
      subjectName: pedaStr(sub['name'] ?? json['subjectName']),
      className: pedaStr(json['className']),
      teacherName: pedaStr(teacher['lastName'] != null
          ? '${teacher['lastName']} ${teacher['firstName'] ?? ''}'.trim()
          : json['teacherName']),
    );
  }
}

/// Élève + statuts d'appel (GET /pedagogy-space/attendance/:classId).
class PedaAttendanceRow {
  final String studentId;
  final String? name;
  final String? matricule;
  final String? gender;
  final String morningStatus; // PM / AM / EM
  final String afternoonStatus; // PS / AS / ES
  final String eveningStatus;
  final bool late;
  final String? notes;

  const PedaAttendanceRow({
    required this.studentId,
    this.name,
    this.matricule,
    this.gender,
    this.morningStatus = 'PM',
    this.afternoonStatus = 'PS',
    this.eveningStatus = 'PE',
    this.late = false,
    this.notes,
  });

  factory PedaAttendanceRow.fromJson(Map<String, dynamic> json) =>
      PedaAttendanceRow(
        studentId: pedaStr(json['studentId'] ?? json['id']) ?? '',
        name: pedaStr(json['name'] ?? json['fullName'] ??
            (json['lastName'] != null
                ? '${json['lastName']} ${json['firstName'] ?? ''}'.trim()
                : null)),
        matricule: pedaStr(json['matricule']),
        gender: pedaStr(json['gender']),
        morningStatus: pedaStr(json['morningStatus']) ?? 'PM',
        afternoonStatus: pedaStr(json['afternoonStatus']) ?? 'PS',
        eveningStatus: pedaStr(json['eveningStatus']) ?? 'PE',
        late: json['late'] == true,
        notes: pedaStr(json['notes']),
      );

  /// ⭐ 2026-12-09 (audit parité — Vie scolaire BLOQUANT) : le backend
  /// (pedagogical-space.service) compare littéralement ABSENT / EXCUSED /
  /// PRESENT sur morningStatus/afternoonStatus/eveningStatus. Les codes
  /// courts mobiles (PM/AM/EM, PS/AS/ES, PE/AE/EE) faisaient compter
  /// « présent » tout élève marqué absent depuis le mobile.
  static String _fullStatus(String code) {
    final String c = code.toUpperCase().trim();
    if (c == 'ABSENT' || c == 'EXCUSED' || c == 'PRESENT' || c == 'LATE') {
      return c;
    }
    if (c.isEmpty) return 'PRESENT';
    switch (c[0]) {
      case 'A':
        return 'ABSENT';
      case 'E':
        return 'EXCUSED';
      default:
        return 'PRESENT';
    }
  }

  Map<String, dynamic> toRecord() => <String, dynamic>{
        'studentId': studentId,
        'status': late ? 'LATE' : 'PRESENT',
        'morningStatus': _fullStatus(morningStatus),
        'afternoonStatus': _fullStatus(afternoonStatus),
        'eveningStatus': _fullStatus(eveningStatus),
        'late': late,
        if (notes != null) 'notes': notes,
      };
}

/// Planification mensuelle (GET /pedagogy/monthly-plans).
class PedaMonthlyPlan {
  final String? status;
  final String? teacherSignature;
  final String? directorSignature;
  final String? directorObservation;
  final List<PedaPlanCell> cells;

  const PedaMonthlyPlan({
    this.status,
    this.teacherSignature,
    this.directorSignature,
    this.directorObservation,
    this.cells = const <PedaPlanCell>[],
  });

  factory PedaMonthlyPlan.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> inner =
        json['data'] is Map<String, dynamic> ? json['data'] as Map<String, dynamic> : json;
    final List<Map<String, dynamic>> c = inner['cells'] is List
        ? (inner['cells'] as List).whereType<Map<String, dynamic>>().toList()
        : const <Map<String, dynamic>>[];
    return PedaMonthlyPlan(
      status: pedaStr(inner['status']),
      teacherSignature: pedaStr(inner['teacherSignature']),
      directorSignature: pedaStr(inner['directorSignature']),
      directorObservation: pedaStr(inner['directorObservation']),
      cells: c.map(PedaPlanCell.fromJson).toList(),
    );
  }
}

class PedaPlanCell {
  final String? id;
  final int weekNumber;
  final String? domain;
  final String? subDomain;
  final String? content;
  final bool isAutoProposed;
  final bool isCustom;

  const PedaPlanCell({
    this.id,
    required this.weekNumber,
    this.domain,
    this.subDomain,
    this.content,
    this.isAutoProposed = false,
    this.isCustom = false,
  });

  factory PedaPlanCell.fromJson(Map<String, dynamic> json) => PedaPlanCell(
        // ⭐ 2026-12-14 — id réel de la cellule (web MonthlyPlanCell.id) :
        //    requis pour PUT /pedagogy/monthly-plans/{cellId} (édition
        //    isolée). L'ancien code envoyait « weekNumber-domain » → 404.
        id: pedaStr(json['id'] ?? json['cellId']),
        weekNumber: pedaInt(json['weekNumber']),
        domain: pedaStr(json['domain']),
        subDomain: pedaStr(json['subDomain']),
        content: pedaStr(json['content']),
        isAutoProposed: json['isAutoProposed'] == true,
        isCustom: json['isCustom'] == true,
      );
}

/// Planification mensuelle en attente (GET /pedagogy/monthly-plans/pending).
class PedaMonthlyPlanPending {
  final String id;
  final String? classLevel;
  final String? month;
  final int monthNumber;
  final String? teacherId;
  final String? teacherName;
  final String? status;
  final String? submittedAt;
  final int cellCount;
  final int customCount;

  const PedaMonthlyPlanPending({
    required this.id,
    this.classLevel,
    this.month,
    this.monthNumber = 0,
    this.teacherId,
    this.teacherName,
    this.status,
    this.submittedAt,
    this.cellCount = 0,
    this.customCount = 0,
  });

  factory PedaMonthlyPlanPending.fromJson(Map<String, dynamic> json) =>
      PedaMonthlyPlanPending(
        id: pedaStr(json['id']) ?? '',
        classLevel: pedaStr(json['classLevel']),
        month: pedaStr(json['month']),
        monthNumber: pedaInt(json['month']),
        teacherId: pedaStr(json['teacherId']),
        teacherName: pedaStr(json['teacherName'] ?? json['teacher']?['name']),
        status: pedaStr(json['status']) ?? 'SUBMITTED',
        submittedAt: pedaStr(json['submittedAt'] ?? json['updatedAt']),
        cellCount: pedaInt(json['cellCount'] ?? (json['cells'] is List ? (json['cells'] as List).length : 0)),
        customCount: pedaInt(json['customCount']),
      );
}

/// Bloc d'épreuves (GET /exam-preparation/director/pending).
class PedaExamBlock {
  final String id;
  final String? className;
  final String? title;
  final String status; // DRAFT / SUBMITTED / VALIDATED / REJECTED / SENT_TO_SECRETARIAT
  final String? monthLabel;
  final String? trimesterLabel;
  final String? examDate;
  final int sheetsCount;
  final String? teacherName;
  final String? rejectionReason;
  final String? directorObservation;
  final List<PedaExamSheet> sheets;

  const PedaExamBlock({
    required this.id,
    this.className,
    this.title,
    required this.status,
    this.monthLabel,
    this.trimesterLabel,
    this.examDate,
    this.sheetsCount = 0,
    this.teacherName,
    this.rejectionReason,
    this.directorObservation,
    this.sheets = const <PedaExamSheet>[],
  });

  factory PedaExamBlock.fromJson(Map<String, dynamic> json) {
    final List<Map<String, dynamic>> s = json['sheets'] is List
        ? (json['sheets'] as List).whereType<Map<String, dynamic>>().toList()
        : const <Map<String, dynamic>>[];
    return PedaExamBlock(
      id: pedaStr(json['id']) ?? '',
      className: pedaStr(json['className']),
      title: pedaStr(json['title']),
      status: pedaStr(json['status']) ?? 'SUBMITTED',
      monthLabel: pedaStr(json['monthLabel'] ?? json['month']),
      trimesterLabel: pedaStr(json['trimesterLabel'] ?? json['trimester']),
      examDate: pedaStr(json['examDate'] ?? json['date']),
      sheetsCount: pedaInt(json['sheetsCount'] ?? s.length),
      teacherName: pedaStr(json['teacherName'] ?? json['teacher']?['name']),
      rejectionReason: pedaStr(json['rejectionReason']),
      directorObservation: pedaStr(json['directorObservation']),
      sheets: s.map(PedaExamSheet.fromJson).toList(),
    );
  }
}

class PedaExamSheet {
  final String id;
  final String? title;
  final String? durationLabel;
  final String? situation;
  final String? task;
  final String? instruction;
  final String? correctionKey;
  final String? correctionGrid;
  final String? bareme;
  final String? coefficient;

  const PedaExamSheet({
    required this.id,
    this.title,
    this.durationLabel,
    this.situation,
    this.task,
    this.instruction,
    this.correctionKey,
    this.correctionGrid,
    this.bareme,
    this.coefficient,
  });

  factory PedaExamSheet.fromJson(Map<String, dynamic> json) => PedaExamSheet(
        id: pedaStr(json['id']) ?? '',
        title: pedaStr(json['title']),
        durationLabel: pedaStr(json['durationLabel'] ?? json['duration']),
        situation: pedaStr(json['situation']),
        task: pedaStr(json['task']),
        instruction: pedaStr(json['instruction'] ?? json['items']),
        correctionKey: pedaStr(json['correctionKey']),
        correctionGrid: pedaStr(json['correctionGrid']),
        bareme: pedaStr(json['bareme'] ?? json['scale']),
        coefficient: pedaStr(json['coefficient']),
      );
}

/// Catégorie de matériel — libellés FR du web.
const Map<String, String> kPedaMaterialCategoryLabels = <String, String>{
  'BOOK': 'Manuel scolaire',
  'TEACHER_GUIDE': 'Guide pédagogique',
  'OFFICIAL_DOCUMENT': 'Document officiel',
  'DIDACTIC_SUPPORT': 'Support didactique',
  'LAB_MATERIAL': 'Matériel de laboratoire',
  'OTHER': 'Autre',
};

/// Types de créneaux horaires — libellés FR du web.
const Map<String, String> kPedaTimeBlockLabels = <String, String>{
  'BLOCK': 'Cours',
  'BREAK': 'Pause',
  'LUNCH': 'Déjeuner',
  'RECESS': 'Récréation',
  'STUDY': 'Étude',
  'ACTIVITY': 'Activité',
  'ASSEMBLY': 'Assemblée',
  'CEREMONY': 'Cérémonial des couleurs',
};

/// Jours de la semaine (1 = Lundi).
const List<String> kPedaWeekDays = <String>[
  'Lundi', 'Mardi', 'Mercredi', 'Jeudi', 'Vendredi', 'Samedi', 'Dimanche',
];

const List<String> kPedaMonthsFr = <String>[
  'Janvier', 'Février', 'Mars', 'Avril', 'Mai', 'Juin',
  'Juillet', 'Août', 'Septembre', 'Octobre', 'Novembre', 'Décembre',
];

/// Catalogue de matières suggérées par niveau (subject-catalogue.ts web).
class PedaSuggestedSubject {
  final String code;
  final String name;
  final String? abbr;

  const PedaSuggestedSubject(this.code, this.name, [this.abbr]);
}

const Map<String, List<PedaSuggestedSubject>> kPedaSubjectCatalog = <String, List<PedaSuggestedSubject>>{
  'MATERNELLE': <PedaSuggestedSubject>[
    PedaSuggestedSubject('ES-01', 'Éducation pour la santé et l\u2019environnement', 'ESE'),
    PedaSuggestedSubject('ERS-02', 'Éducation à des réflexions de santé'),
    PedaSuggestedSubject('EM-03', 'Éducation du mouvement'),
    PedaSuggestedSubject('GEST-04', 'Gestuelle'),
    PedaSuggestedSubject('RYTH-05', 'Rythmique'),
    PedaSuggestedSubject('OBS-06', 'Observation'),
    PedaSuggestedSubject('ESENS-07', 'Éducation sensorielle'),
    PedaSuggestedSubject('PLEC-08', 'Pré-lecture'),
    PedaSuggestedSubject('PECR-09', 'Pré-écriture'),
    PedaSuggestedSubject('PMAT-10', 'Pré-mathématique'),
    PedaSuggestedSubject('EP-11', 'Expression plastique', 'EP'),
    PedaSuggestedSubject('EE-12', 'Expression émotionnelle'),
    PedaSuggestedSubject('EO-18', 'Expression orale', 'EO'),
    PedaSuggestedSubject('ECORP-18', 'Expression corporelle'),
    PedaSuggestedSubject('ESTM-19', 'Éveil scientifique et technologique'),
    PedaSuggestedSubject('ANG-20', 'Anglais'),
    PedaSuggestedSubject('INFO-21', 'Informatique'),
  ],
  'PRIMAIRE': <PedaSuggestedSubject>[
    PedaSuggestedSubject('EE-01', 'Expression Écrite'),
    PedaSuggestedSubject('LECT-02', 'Lecture'),
    PedaSuggestedSubject('DICT-03', 'Dictée'),
    PedaSuggestedSubject('MATH-04', 'Mathématiques'),
    PedaSuggestedSubject('EST-05', 'Éducation Scientifique et Technologique'),
    PedaSuggestedSubject('ES-06', 'Éducation Sociale'),
    PedaSuggestedSubject('EAV-07', 'Éducation Artistique (EA) Vivant'),
    PedaSuggestedSubject('EAP-08', 'Éducation Artistique (EA) Plastique'),
    PedaSuggestedSubject('EPS-09', 'Éducation Physique et Sportive'),
    PedaSuggestedSubject('ANG-10', 'Anglais'),
    PedaSuggestedSubject('INFO-11', 'Informatique'),
  ],
  'SECONDAIRE': <PedaSuggestedSubject>[
    PedaSuggestedSubject('CE-01', 'Communication Écrite'),
    PedaSuggestedSubject('LECT-02', 'Lecture'),
    PedaSuggestedSubject('ANG-03', 'Anglais'),
    PedaSuggestedSubject('FR-04', 'Français'),
    PedaSuggestedSubject('ESP-05', 'Espagnol'),
    PedaSuggestedSubject('ALL-06', 'Allemand'),
    PedaSuggestedSubject('MATH-07', 'Mathématiques'),
    PedaSuggestedSubject('PCT-08', 'Physique Chimie et Technologie'),
    PedaSuggestedSubject('SVT-09', 'Science de la Vie et de la Terre'),
    PedaSuggestedSubject('HG-11', 'Histoire-Géographie'),
    PedaSuggestedSubject('PHILO-12', 'Philosophie'),
    PedaSuggestedSubject('EPS-13', 'Éducation Physique et Sportive'),
    PedaSuggestedSubject('INFO-14', 'Informatique'),
  ],
  'EN': <PedaSuggestedSubject>[
    PedaSuggestedSubject('MATH-EN-01', 'Mathematics'),
    PedaSuggestedSubject('ENG-EN-02', 'English Language'),
    PedaSuggestedSubject('BS-EN-03', 'Basic Science'),
    PedaSuggestedSubject('SST-EN-04', 'Social Studies'),
    PedaSuggestedSubject('AGR-EN-05', 'Agricultural Science'),
    PedaSuggestedSubject('CS-EN-06', 'Computer Science'),
    PedaSuggestedSubject('CIV-EN-07', 'Civic Education'),
    PedaSuggestedSubject('VR-EN-08', 'Verbal Reasoning'),
    PedaSuggestedSubject('QR-EN-09', 'Quantitative Reasoning'),
    PedaSuggestedSubject('CCA-EN-10', 'Cultural and Creative Arts (CCA)'),
    PedaSuggestedSubject('CRK-EN-11', 'Christian Religious Knowledge (CRK)'),
    PedaSuggestedSubject('HW-EN-12', 'Handwriting'),
    PedaSuggestedSubject('DRW-EN-13', 'Drawing'),
    PedaSuggestedSubject('PHE-EN-14', 'Physical and Health Education (PHE)'),
  ],
};

/// Résout la clé catalogue d'un niveau (resolveLevelKey du web).
String pedaResolveLevelKey(String? code, String? name) {
  final String s = '${code ?? ''} ${name ?? ''}'.toUpperCase();
  if (s.contains('MATERN')) return 'MATERNELLE';
  if (s.contains('PRIMA') || s.contains('PRIM')) return 'PRIMAIRE';
  if (s.contains('SECOND') || s.contains('SEC') || s.contains('LYCEE') || s.contains('LYCÉE')) {
    return 'SECONDAIRE';
  }
  return 'PRIMAIRE';
}

// ═══════════════════════════════════════════════════════════════════════════
// ⭐ 2026-12-16 — PARITÉ WEB STRICTE : catalogue de SOUS-MATIÈRES par groupe
//    (miroir 1:1 de src/lib/utils/sub-subject-catalog.ts — TimetablesWorkspace).
//    Dans l'emploi du temps, l'école sélectionne la sous-matière précise
//    (« Lecture », « Conjugaison »…) au sein d'un groupe bilingue FR/EN.
// ═══════════════════════════════════════════════════════════════════════════

class PedaSubSubjectGroup {
  final String group;
  final String label;
  final List<String> items;
  const PedaSubSubjectGroup(this.group, this.label, this.items);
}

const List<PedaSubSubjectGroup> kPedaSubSubjectCatalog = <PedaSubSubjectGroup>[
  // ── Matières francophones (FR) ──
  PedaSubSubjectGroup('FRANCAIS', '🇫🇷 Français (FR)', <String>[
    'Français',
    'Vocabulaire thématique',
    'Communication orale',
    'Lecture',
    'Vocabulaire systématique',
    'Conjugaison',
    'Écriture',
    'Grammaire',
    'Diphtongue',
    'Expression écrite',
    'Dictée',
    'Orthographe',
    // ⭐ Combinaisons francophones courantes (Lecture-Écriture au CI/CP)
    'Lecture-Écriture',
    'Vocabulaire-Communication orale',
    'Conjugaison-Grammaire',
    'Dictée-Orthographe',
  ]),
  PedaSubSubjectGroup('MATHEMATIQUES', '🇫🇷 Mathématiques (FR)', <String>[
    'Mathématiques',
    'Arithmétique',
    'Géométrie',
    'Mesure',
    'Problèmes',
    'Calcul mental',
    'Arithmétique-Géométrie',
    'Calcul mental-Problèmes',
    'Mesure-Calcul mental',
  ]),
  PedaSubSubjectGroup('EDUCATION_SOCIALE', '🇫🇷 Éducation Sociale (FR)', <String>[
    'Éducation Sociale',
    'Morale',
    'Civisme',
    'Histoire',
    'Géographie',
    'Histoire-Géographie',
    'Morale-Civisme',
  ]),
  PedaSubSubjectGroup('EDUCATION_ARTISTIQUE', '🇫🇷 Éducation Artistique (FR)', <String>[
    'Éducation Artistique',
    'Poésie',
    'Conte',
    'Chant',
    'Dessin',
    'Poésie-Chant',
    'Conte-Dessin',
    'Chant-Dessin',
  ]),
  PedaSubSubjectGroup('EDUCATION_SCIENTIFIQUE', '🇫🇷 Éducation Scientifique et Technologique (FR)', <String>[
    'Éducation Scientifique et Technologique',
  ]),
  PedaSubSubjectGroup('LANGUES', 'Langues', <String>[
    'Anglais',
  ]),
  PedaSubSubjectGroup('AUTRES', '🇫🇷 Autres matières (FR)', <String>[
    'Informatique',
    'EPS',
    'Cérémonial des couleurs',
  ]),
  // ── Matières anglophones (EN) — clairement séparées des francophones ──
  PedaSubSubjectGroup('ANGLOPHONE', '🇬🇧 Anglophone (EN)', <String>[
    'English Language',
    'English',
    'Reading',
    'Writing',
    'Reading-Writing',
    'Spelling',
    'Grammar (English)',
    'Composition',
    'Literature',
    'Phonics',
    'Handwriting',
    'Mathematics (English)',
    'Number Work',
    'Numeracy',
    'Environmental Studies',
    'Social Studies',
    'Science',
    'Verbal Reasoning',
    'Quantitative Reasoning',
    'Creative Arts',
    'Physical Education (English)',
    'ICT',
    'French (English stream)',
  ]),
];

/// Aplatir le catalogue en une liste simple (recherche rapide — web ALL_SUB_SUBJECTS).
final List<String> kPedaAllSubSubjects = <String>[
  for (final PedaSubSubjectGroup g in kPedaSubSubjectCatalog) ...g.items,
];

/// ⭐ Normalise un nom de matière (miroir normalizeSubjectName web + backend
///    SubjectsPrismaService) — déduplication visuelle :
///    « Lecture-Écriture » → « lecture ecriture »
///    « Lecture + Écriture » → « lecture ecriture »
///    « Poésie-Chant » → « poesie chant »
String pedaNormalizeSubjectName(String? name) {
  if (name == null || name.isEmpty) return '';
  String s = name.trim().toLowerCase();
  // NFD + suppression des diacritiques (miroir .normalize('NFD') web)
  const Map<String, String> kAccents = <String, String>{
    'à': 'a', 'á': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a',
    'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e',
    'î': 'i', 'ï': 'i', 'í': 'i',
    'ô': 'o', 'ö': 'o', 'ó': 'o',
    'ù': 'u', 'û': 'u', 'ü': 'u', 'ú': 'u',
    'ç': 'c', 'œ': 'oe', 'æ': 'ae',
  };
  s = s.replaceAllMapped(
      RegExp('[àáâäãéèêëîïíôöóùûüúçœæ]'),
      (Match m) => kAccents[m.group(0)] ?? m.group(0)!);
  s = s.replaceAll(RegExp(r'\s*[-/\\+&]\s*'), ' ');
  s = s.replaceAllMapped(
      RegExp(r'\s+(?:et|and)\s+', caseSensitive: false),
      (Match m) => ' ');
  s = s.replaceAll(RegExp(r'\s+'), ' ');
  return s.trim();
}
