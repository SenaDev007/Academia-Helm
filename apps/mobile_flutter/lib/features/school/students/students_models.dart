// ═══════════════════════════════════════════════════════════════════════════
// Modèles du module Élèves & Scolarité — alignés sur les réponses réelles
// du backend NestJS (`students-prisma.controller.ts`, `admission.controller.ts`,
// `students-lifecycle.service.ts`) et sur les interfaces TypeScript du web
// (`StudentsModulePage.tsx`, `StudentsModuleDashboard.tsx`).
// ═══════════════════════════════════════════════════════════════════════════

// ─────────────────────────────────────────────────────────────────────────────
// GET /api/students/statistics
// ─────────────────────────────────────────────────────────────────────────────
class StudentStatistics {
  final int total;
  final int active;
  final int preRegistered;
  final int admitted;
  final int pending;
  final int archived;
  final int withdrawn;
  final int admissionsPending;
  final int admissionsAccepted;
  final int admissionsRejected;
  final List<StatusCount> byStatus;
  final List<ClassCount> byClass;

  const StudentStatistics({
    required this.total,
    required this.active,
    required this.preRegistered,
    required this.admitted,
    required this.pending,
    required this.archived,
    required this.withdrawn,
    required this.admissionsPending,
    required this.admissionsAccepted,
    required this.admissionsRejected,
    required this.byStatus,
    required this.byClass,
  });

  factory StudentStatistics.fromJson(Map<String, dynamic> json) =>
      StudentStatistics(
        total: _i(json['total']),
        active: _i(json['active']),
        preRegistered: _i(json['preRegistered']),
        admitted: _i(json['admitted']),
        pending: _i(json['pending']),
        archived: _i(json['archived']),
        withdrawn: _i(json['withdrawn']),
        admissionsPending: _i(json['admissionsPending']),
        admissionsAccepted: _i(json['admissionsAccepted']),
        admissionsRejected: _i(json['admissionsRejected']),
        byStatus: (json['byStatus'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(StatusCount.fromJson)
            .toList(),
        byClass: (json['byClass'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(ClassCount.fromJson)
            .toList(),
      );
}

class StatusCount {
  final String status;
  final int count;
  const StatusCount({required this.status, required this.count});

  factory StatusCount.fromJson(Map<String, dynamic> json) {
    int count = _i(json['count']);
    // Prisma groupBy → _count est un objet {status: n, _all: n}.
    if (json['_count'] is Map<String, dynamic>) {
      final Map<String, dynamic> c = json['_count'] as Map<String, dynamic>;
      count = _i(c['_all'] ?? c['status'] ?? c['id']);
    } else if (json['_count'] is num) {
      count = _i(json['_count']);
    }
    return StatusCount(status: _s(json['status']) ?? '', count: count);
  }
}

class ClassCount {
  final String className;
  final int count;
  const ClassCount({required this.className, required this.count});

  factory ClassCount.fromJson(Map<String, dynamic> json) => ClassCount(
        className: _s(json['className']) ?? '',
        count: _i(json['count']),
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// GET /api/students (page paginée { data, total, page, limit, totalPages })
// ─────────────────────────────────────────────────────────────────────────────
class StudentPage {
  final List<StudentListItem> data;
  final int total;
  final int page;
  final int limit;
  final int totalPages;
  const StudentPage({
    required this.data,
    required this.total,
    required this.page,
    required this.limit,
    required this.totalPages,
  });

  factory StudentPage.fromJson(Map<String, dynamic> json) => StudentPage(
        data: (json['data'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(StudentListItem.fromJson)
            .toList(),
        total: _i(json['total']),
        page: _i(json['page'], 1),
        limit: _i(json['limit'], 50),
        totalPages: _i(json['totalPages'], 1),
      );
}

class StudentListItem {
  final String id;
  final String firstName;
  final String lastName;
  final String studentCode;
  final String? matricule;
  final String status;
  final String? photoUrl;
  final String? dateOfBirth;
  final String? levelLabel;
  final String? enrollmentStatus;
  final String? enrollmentType;
  final String? className;
  final String? gender;
  final String? classId;
  final String? schoolLevelId;
  final bool isActive;

  const StudentListItem({
    required this.id,
    required this.firstName,
    required this.lastName,
    required this.studentCode,
    this.matricule,
    required this.status,
    this.photoUrl,
    this.dateOfBirth,
    this.levelLabel,
    this.enrollmentStatus,
    this.enrollmentType,
    this.className,
    this.gender,
    this.classId,
    this.schoolLevelId,
    this.isActive = true,
  });

  String get genderLabel {
    if (gender == 'M' || gender == 'MALE') return 'M';
    if (gender == 'F' || gender == 'FEMALE') return 'F';
    return '—';
  }

  String get fullName => '${_cap(firstName)} ${_cap(lastName)}'.trim();
  String get code => (matricule?.isNotEmpty ?? false) ? matricule! : studentCode;

  factory StudentListItem.fromJson(Map<String, dynamic> json) {
    final List<dynamic> enrollments =
        json['studentEnrollments'] as List<dynamic>? ?? const [];
    Map<String, dynamic>? activeEnrollment;
    for (final dynamic e in enrollments) {
      if (e is Map<String, dynamic>) {
        final String st = _s(e['status']) ?? '';
        if (st == 'ACTIVE' || st == 'VALIDATED') {
          activeEnrollment = e;
          break;
        }
      }
    }
    activeEnrollment ??=
        enrollments.whereType<Map<String, dynamic>>().isEmpty
            ? null
            : enrollments.whereType<Map<String, dynamic>>().first;
    final Map<String, dynamic>? cls = activeEnrollment != null &&
            activeEnrollment['class'] is Map<String, dynamic>
        ? activeEnrollment['class'] as Map<String, dynamic>
        : null;
    final Map<String, dynamic>? level =
        json['schoolLevel'] is Map<String, dynamic>
            ? json['schoolLevel'] as Map<String, dynamic>
            : null;
    return StudentListItem(
      id: _s(json['id']) ?? '',
      firstName: _s(json['firstName']) ?? '',
      lastName: _s(json['lastName']) ?? '',
      studentCode: _s(json['studentCode']) ?? '',
      matricule: _s(json['matricule']),
      status: _s(json['status']) ?? 'ACTIVE',
      photoUrl: _s(json['photoUrl']),
      dateOfBirth: _s(json['dateOfBirth']),
      levelLabel: level != null ? _s(level['label'] ?? level['code']) : null,
      enrollmentStatus: activeEnrollment != null ? _s(activeEnrollment['status']) : null,
      enrollmentType: activeEnrollment != null ? _s(activeEnrollment['enrollmentType']) : null,
      className: cls != null ? _s(cls['name']) : null,
      gender: _s(json['gender']),
      classId: cls != null ? _s(cls['id']) : null,
      schoolLevelId: _s(json['schoolLevelId'] ?? level?['id']),
      isActive: json['isActive'] != false,
    );
  }
}

String _cap(String v) =>
    v.isEmpty ? v : '${v[0].toUpperCase()}${v.substring(1).toLowerCase()}';

// ─────────────────────────────────────────────────────────────────────────────
// GET /api/students/admissions — tableau brut (non paginé)
// ─────────────────────────────────────────────────────────────────────────────
class Admission {
  final String id;
  final String firstName;
  final String lastName;
  final String? admissionNumber;
  final String status;
  final bool isNewStudent;
  final String? requestedClassName;
  final String? requestedLevelId;
  final String? requestedAcademicClassId;
  final String? requestedLevelLabel;
  final String? applicationDate;
  final String? previousSchool;
  final String? gender;
  final String? dateOfBirth;
  final String? birthPlace;
  final String? nationality;
  final String? address;
  final String? previousLevel;
  final String? changeReason;
  final String? mainGuardianName;
  final String? mainGuardianPhone;
  final String? mainGuardianEmail;
  final String? mainGuardianRelationship;
  final String? mainGuardianAddress;
  final String? mainGuardianProfession;
  final String? comment;
  final String? convertedStudentId;

  const Admission({
    required this.id,
    required this.firstName,
    required this.lastName,
    this.admissionNumber,
    required this.status,
    required this.isNewStudent,
    this.requestedClassName,
    this.requestedLevelId,
    this.requestedAcademicClassId,
    this.requestedLevelLabel,
    this.applicationDate,
    this.previousSchool,
    this.gender,
    this.dateOfBirth,
    this.birthPlace,
    this.nationality,
    this.address,
    this.previousLevel,
    this.changeReason,
    this.mainGuardianName,
    this.mainGuardianPhone,
    this.mainGuardianEmail,
    this.mainGuardianRelationship,
    this.mainGuardianAddress,
    this.mainGuardianProfession,
    this.comment,
    this.convertedStudentId,
  });

  String get fullName => '${_cap(firstName)} ${_cap(lastName)}'.trim();

  String get genderLabel {
    if (gender == 'M' || gender == 'MALE') return 'Masculin';
    if (gender == 'F' || gender == 'FEMALE') return 'Féminin';
    return '—';
  }

  factory Admission.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic>? reqClass =
        json['requestedAcademicClass'] is Map<String, dynamic>
            ? json['requestedAcademicClass'] as Map<String, dynamic>
            : null;
    final Map<String, dynamic>? reqLevel =
        json['requestedSchoolLevel'] is Map<String, dynamic>
            ? json['requestedSchoolLevel'] as Map<String, dynamic>
            : (json['schoolLevel'] is Map<String, dynamic>
                ? json['schoolLevel'] as Map<String, dynamic>
                : null);
    return Admission(
      id: _s(json['id']) ?? '',
      firstName: _s(json['firstName']) ?? '',
      lastName: _s(json['lastName']) ?? '',
      admissionNumber: _s(json['admissionNumber']),
      status: _s(json['status']) ?? 'PENDING',
      isNewStudent: json['isNewStudent'] != false,
      requestedClassName: reqClass != null ? _s(reqClass['name']) : null,
      requestedLevelId: _s(json['requestedLevelId'] ?? json['schoolLevelId']),
      requestedAcademicClassId: _s(
          json['requestedAcademicClassId'] ?? json['requestedClassId'] ?? reqClass?['id']),
      requestedLevelLabel: reqLevel != null
          ? _s(reqLevel['label'] ?? reqLevel['name'] ?? reqLevel['code'])
          : null,
      applicationDate: _s(json['applicationDate'] ?? json['createdAt']),
      previousSchool: _s(json['previousSchool']),
      gender: _s(json['gender']),
      dateOfBirth: _s(json['dateOfBirth'] ?? json['birthDate']),
      birthPlace: _s(json['birthPlace']),
      nationality: _s(json['nationality']),
      address: _s(json['address']),
      previousLevel: _s(json['previousLevel']),
      changeReason: _s(json['changeReason']),
      mainGuardianName: _s(json['mainGuardianName']),
      mainGuardianPhone: _s(json['mainGuardianPhone']),
      mainGuardianEmail: _s(json['mainGuardianEmail']),
      mainGuardianRelationship: _s(json['mainGuardianRelationship']),
      mainGuardianAddress: _s(json['mainGuardianAddress']),
      mainGuardianProfession: _s(json['mainGuardianProfession']),
      comment: _s(json['comment']),
      convertedStudentId: _s(json['convertedStudentId']),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// GET /api/students/admissions/:id/documents — pièces justificatives
// ─────────────────────────────────────────────────────────────────────────────
class AdmissionDocument {
  final String id;
  final String? documentType;
  final String? fileName;
  final String? mimeType;
  final bool isValidated;
  final String? status;
  final String? createdAt;

  const AdmissionDocument({
    required this.id,
    this.documentType,
    this.fileName,
    this.mimeType,
    this.isValidated = false,
    this.status,
    this.createdAt,
  });

  static const Map<String, String> kTypes = <String, String>{
    'BIRTH_CERTIFICATE': 'Acte de naissance sécurisé',
    'ID_PHOTO': 'Photo d\u2019identité',
    'NPI': 'NPI (Numéro d\u2019Identification Personnelle)',
    'REPORT_CARD': 'Bulletin précédent',
    'SCHOOL_CERTIFICATE': 'Certificat de scolarité',
    'OTHER': 'Autre document',
  };

  String get typeLabel => kTypes[documentType] ?? (documentType ?? 'Document');

  factory AdmissionDocument.fromJson(Map<String, dynamic> json) {
    return AdmissionDocument(
      id: _s(json['id']) ?? '',
      documentType: _s(json['documentType']),
      fileName: _s(json['fileName']),
      mimeType: _s(json['mimeType']),
      isValidated: json['isValidated'] == true || _s(json['status']) == 'VALIDATED',
      status: _s(json['status']),
      createdAt: _s(json['createdAt']),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// GET /api/students/admissions/:id/interviews — entretiens / tests
// ─────────────────────────────────────────────────────────────────────────────
class AdmissionInterview {
  final String id;
  final String? type;
  final String? scheduledDate;
  final String? status;
  final String? result;
  final String? notes;

  const AdmissionInterview({
    required this.id,
    this.type,
    this.scheduledDate,
    this.status,
    this.result,
    this.notes,
  });

  static const Map<String, String> kTypes = <String, String>{
    'INTERVIEW': 'Entretien',
    'TEST': 'Test',
    'OBSERVATION': 'Observation',
  };

  String get typeLabel => kTypes[type] ?? (type ?? 'Entretien');

  factory AdmissionInterview.fromJson(Map<String, dynamic> json) {
    return AdmissionInterview(
      id: _s(json['id']) ?? '',
      type: _s(json['type']),
      scheduledDate: _s(json['scheduledDate']),
      status: _s(json['status']),
      result: _s(json['result']),
      notes: _s(json['notes']),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// GET /api/settings/academic-years/:id — paramétrage admissions publiques
// ─────────────────────────────────────────────────────────────────────────────
class AdmissionSettings {
  final bool admissionEnabled;
  final String admissionOpenDate;
  final String admissionCloseDate;

  const AdmissionSettings({
    this.admissionEnabled = true,
    this.admissionOpenDate = '',
    this.admissionCloseDate = '',
  });

  factory AdmissionSettings.fromJson(Map<String, dynamic> json) {
    String d(String? v) => (v == null || v.isEmpty) ? '' : v.substring(0, 10);
    return AdmissionSettings(
      admissionEnabled: json['admissionEnabled'] != false,
      admissionOpenDate: d(_s(json['admissionOpenDate'])),
      admissionCloseDate: d(_s(json['admissionCloseDate'])),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// GET /api/school-levels et GET /api/academic-years — filtres
// ─────────────────────────────────────────────────────────────────────────────
class SchoolLevelOption {
  final String id;
  final String label;
  final String? code;

  const SchoolLevelOption({required this.id, required this.label, this.code});

  factory SchoolLevelOption.fromJson(Map<String, dynamic> json) {
    return SchoolLevelOption(
      id: _s(json['id']) ?? '',
      label: _s(json['label'] ?? json['name'] ?? json['code']) ?? 'Niveau',
      code: _s(json['code']),
    );
  }
}

class YearOption {
  final String id;
  final String name;

  const YearOption({required this.id, required this.name});

  factory YearOption.fromJson(Map<String, dynamic> json) {
    return YearOption(
      id: _s(json['id']) ?? '',
      name: _s(json['name'] ?? json['label']) ?? '',
    );
  }
}

/// Classe physique enrichie (all-classes) pour les arbres Liste/Inscriptions.
class ClassNode {
  final String id;
  final String name;
  final String? levelId;
  final String? levelLabel;
  final String? officialClassId;
  final String? officialClassName;

  const ClassNode({
    required this.id,
    required this.name,
    this.levelId,
    this.levelLabel,
    this.officialClassId,
    this.officialClassName,
  });

  factory ClassNode.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> level = json['schoolLevel'] is Map<String, dynamic>
        ? json['schoolLevel'] as Map<String, dynamic>
        : (json['level'] is Map<String, dynamic>
            ? json['level'] as Map<String, dynamic>
            : const <String, dynamic>{});
    final Map<String, dynamic>? oc = json['officialClass'] is Map<String, dynamic>
        ? json['officialClass'] as Map<String, dynamic>
        : null;
    return ClassNode(
      id: _s(json['id']) ?? '',
      name: _s(json['name'] ?? json['code']) ?? '',
      levelId: _s(level['id'] ?? json['schoolLevelId']),
      levelLabel: _s(level['label'] ?? level['name'] ?? level['code']),
      officialClassId: _s(oc?['id']),
      officialClassName: _s(oc?['name']),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// GET /api/students/enrollments — tableau brut (inscription par élève)
// ─────────────────────────────────────────────────────────────────────────────
class Enrollment {
  final String id;
  final String status;
  final String? enrollmentType;
  final String? enrollmentDate;
  final String studentId;
  final String studentName;
  final String? studentCode;
  final String? matricule;
  final String? className; // classe physique
  final String? officialClassName; // classe officielle (academicClass)
  final String? levelLabel;
  final String? classId;
  final String? schoolLevelId;
  final String? gender;
  final String studentStatus;

  const Enrollment({
    required this.id,
    required this.status,
    this.enrollmentType,
    this.enrollmentDate,
    required this.studentId,
    required this.studentName,
    this.studentCode,
    this.matricule,
    this.className,
    this.officialClassName,
    this.levelLabel,
    this.classId,
    this.schoolLevelId,
    this.gender,
    this.studentStatus = 'ACTIVE',
  });

  String get genderLabel {
    if (gender == 'M' || gender == 'MALE') return 'M';
    if (gender == 'F' || gender == 'FEMALE') return 'F';
    return '—';
  }

  factory Enrollment.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> student =
        json['student'] is Map<String, dynamic> ? json['student'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> cls =
        json['class'] is Map<String, dynamic> ? json['class'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> ac =
        json['academicClass'] is Map<String, dynamic>
            ? json['academicClass'] as Map<String, dynamic>
            : const {};
    final Map<String, dynamic> level =
        ac['level'] is Map<String, dynamic> ? ac['level'] as Map<String, dynamic> : const {};
    return Enrollment(
      id: _s(json['id']) ?? '',
      status: _s(json['status']) ?? 'ACTIVE',
      enrollmentType: _s(json['enrollmentType']),
      enrollmentDate: _s(json['enrollmentDate']),
      studentId: _s(student['id']) ?? '',
      studentName:
          '${_cap(_s(student['firstName']) ?? '')} ${_cap(_s(student['lastName']) ?? '')}'.trim(),
      studentCode: _s(student['studentCode']),
      matricule: _s(student['matricule']),
      className: _s(cls['name']),
      officialClassName: _s(ac['name']),
      levelLabel: _s(level['label'] ?? level['name']),
      classId: _s(cls['id']),
      schoolLevelId: _s(cls['schoolLevelId']),
      gender: _s(student['gender']),
      studentStatus: _s(student['status']) ?? 'ACTIVE',
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// GET /api/all-classes — filtre et arbre niveau → classe physique
// ─────────────────────────────────────────────────────────────────────────────
class ClassOption {
  final String id;
  final String name;
  final String? levelId;
  final String? levelLabel;
  final String? levelCode;

  const ClassOption({
    required this.id,
    required this.name,
    this.levelId,
    this.levelLabel,
    this.levelCode,
  });

  factory ClassOption.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> level =
        json['schoolLevel'] is Map<String, dynamic>
            ? json['schoolLevel'] as Map<String, dynamic>
            : (json['level'] is Map<String, dynamic>
                ? json['level'] as Map<String, dynamic>
                : const {});
    return ClassOption(
      id: _s(json['id']) ?? '',
      name: _s(json['name']) ?? '',
      levelId: _s(level['id'] ?? json['schoolLevelId']),
      levelLabel: _s(level['label'] ?? level['name'] ?? level['code']),
      levelCode: _s(level['code']),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Helpers de parsing tolérants
// ─────────────────────────────────────────────────────────────────────────────
int _i(dynamic v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? fallback;
  return fallback;
}

String? _s(dynamic v) => v is String ? v : (v == null ? null : '$v');
