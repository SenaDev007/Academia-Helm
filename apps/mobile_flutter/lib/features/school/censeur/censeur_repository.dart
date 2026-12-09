import 'package:dio/dio.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository Espace Censeur — réplique de `CensorWorkspace.tsx` (web).
// Endpoints identiques :
//   GET /censeur/visits?academicYearId=&schoolLevelId=        → visites de classes
//   GET /censeur/exams?academicYearId=&schoolLevelId=         → calendrier évaluations
//   GET /censeur/councils?academicYearId=&schoolLevelId=      → conseils de classe
//   GET /discipline/sanctions?academicYearId=&schoolLevelId=&type=ACADEMIC
//   GET /exam-frauds?academicYearId=&schoolLevelId=           → fraudes aux examens
// ═══════════════════════════════════════════════════════════════════════════

/// Visite de classe — champs défensifs (le backend peut varier).
class CensorVisit {
  final String id;
  final String? className;
  final String? subjectName;
  final String? teacherName;
  final String? date;
  final String status;

  const CensorVisit({
    required this.id,
    this.className,
    this.subjectName,
    this.teacherName,
    this.date,
    required this.status,
  });

  factory CensorVisit.fromJson(Map<String, dynamic> json) => CensorVisit(
        id: _s(json['id']) ?? '',
        className: _s(json['className'] ?? json['class']?['name']),
        subjectName: _s(json['subjectName'] ?? json['subject']?['name']),
        teacherName:
            _s(json['teacherName']) ?? _nestedName(json['teacher']),
        date: _s(json['date'] ?? json['visitDate'] ?? json['scheduledAt']),
        status: _s(json['status']) ?? 'PLANNED',
      );
}

/// Évaluation planifiée — miroir ExamSchedule du web.
class CensorExam {
  final String id;
  final String? className;
  final String? subjectName;
  final String? examType;
  final String? examDate;
  final int duration;
  final String status;

  const CensorExam({
    required this.id,
    this.className,
    this.subjectName,
    this.examType,
    this.examDate,
    required this.duration,
    required this.status,
  });

  factory CensorExam.fromJson(Map<String, dynamic> json) => CensorExam(
        id: _s(json['id']) ?? '',
        className: _s(json['className'] ?? json['class']?['name']),
        subjectName: _s(json['subjectName'] ?? json['subject']?['name']),
        examType: _s(json['examType'] ?? json['type']),
        examDate: _s(json['examDate'] ?? json['date'] ?? json['scheduledAt']),
        duration: _i(json['duration']),
        status: _s(json['status']) ?? 'PLANNED',
      );
}

/// Conseil de classe — miroir ClassCouncil du web.
class CensorCouncil {
  final String id;
  final String? className;
  final String? quarterName;
  final String? councilDate;
  final String status;
  final num? averageClass;
  final String? topStudent;
  final int remarksCount;

  const CensorCouncil({
    required this.id,
    this.className,
    this.quarterName,
    this.councilDate,
    required this.status,
    this.averageClass,
    this.topStudent,
    required this.remarksCount,
  });

  factory CensorCouncil.fromJson(Map<String, dynamic> json) => CensorCouncil(
        id: _s(json['id']) ?? '',
        className: _s(json['className'] ?? json['class']?['name']),
        quarterName: _s(json['quarterName'] ?? json['quarter']?['name']),
        councilDate: _s(json['councilDate'] ?? json['date'] ?? json['scheduledAt']),
        status: _s(json['status']) ?? 'PLANNED',
        averageClass: _n(json['averageClass']),
        topStudent: _s(json['topStudent']),
        remarksCount: _i(json['remarksCount']),
      );
}

/// Sanction pédagogique — miroir AcademicSanction du web.
class CensorSanction {
  final String id;
  final String? studentName;
  final String? className;
  final String? faultType;
  final String? description;
  final String? date;
  final String status;
  final int pointsDeducted;

  const CensorSanction({
    required this.id,
    this.studentName,
    this.className,
    this.faultType,
    this.description,
    this.date,
    required this.status,
    required this.pointsDeducted,
  });

  factory CensorSanction.fromJson(Map<String, dynamic> json) =>
      CensorSanction(
        id: _s(json['id']) ?? '',
        studentName:
            _s(json['studentName']) ?? _nestedName(json['student']),
        className: _s(json['className'] ?? json['class']?['name']),
        faultType: _s(json['faultType'] ?? json['type']),
        description: _s(json['description'] ?? json['reason']),
        date: _s(json['date'] ?? json['createdAt']),
        status: _s(json['status']) ?? 'ACTIVE',
        pointsDeducted: _i(json['pointsDeducted']),
      );
}

/// Fraude à un examen — champs défensifs (ExamFraudWorkspace).
class CensorFraud {
  final String id;
  final String? studentId;
  final String? studentName;
  final String? className;
  final String? subjectName;
  final String? examName;
  final String? faultType;
  final String? description;
  final String? date;
  final String status;

  const CensorFraud({
    required this.id,
    this.studentId,
    this.studentName,
    this.className,
    this.subjectName,
    this.examName,
    this.faultType,
    this.description,
    this.date,
    required this.status,
  });

  factory CensorFraud.fromJson(Map<String, dynamic> json) => CensorFraud(
        id: _s(json['id']) ?? '',
        studentId: _s(json['studentId']),
        studentName:
            _s(json['studentName']) ?? _nestedName(json['student']),
        className: _s(json['className'] ?? json['class']?['name']),
        subjectName: _s(json['subjectName'] ?? json['subject']?['name']),
        examName: _s(json['examName'] ?? json['exam']?['name'] ?? json['exam']?['title']),
        faultType: _s(json['faultType'] ?? json['type']),
        description: _s(json['description'] ?? json['details']),
        date: _s(json['date'] ?? json['createdAt'] ?? json['fraudDate']),
        status: _s(json['status']) ?? 'REPORTED',
      );
}

/// Ensemble de données de l'Espace Censeur (un chargement parallèle).
class CensorData {
  final List<CensorVisit> visits;
  final List<CensorExam> exams;
  final List<CensorCouncil> councils;
  final List<CensorSanction> sanctions;
  final List<CensorFraud> frauds;

  const CensorData({
    required this.visits,
    required this.exams,
    required this.councils,
    required this.sanctions,
    required this.frauds,
  });
}

// ─── Helpers ─────────────────────────────────────────────────────────────────

String? _s(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());
/// « Nom Prénom » depuis un objet imbriqué {firstName, lastName} — sûr si null.
String? _nestedName(dynamic obj) {
  if (obj is Map<String, dynamic>) {
    final String? ln = _s(obj['lastName']);
    final String? fn = _s(obj['firstName']);
    final String full = '${ln ?? ''} ${fn ?? ''}'.trim();
    return full.isEmpty ? null : full;
  }
  return null;
}


num? _n(dynamic v) => v is num ? v : (v is String ? num.tryParse(v) : null);

int _i(dynamic v) => v is int ? v : (v is num ? v.toInt() : 0);

List<Map<String, dynamic>> _asMapList(dynamic data) {
  final List<dynamic> list = data is List
      ? data
      : (data is Map
          ? (data['data'] as List<dynamic>? ?? data['items'] as List<dynamic>? ?? const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

// ─── Repository ──────────────────────────────────────────────────────────────

class CensorRepository {
  CensorRepository(this._dio);

  final Dio _dio;

  /// Chargement parallèle des 4 sources (comme le web, erreurs silencieuses)
  /// + fraudes aux examens (tenantId + academicYearId comme le web).
  Future<CensorData> load({
    required String academicYearId,
    String? tenantId,
    String? schoolLevelId,
  }) async {
    final Map<String, dynamic> params = <String, dynamic>{
      'academicYearId': academicYearId,
      if (schoolLevelId != null && schoolLevelId.isNotEmpty)
        'schoolLevelId': schoolLevelId,
    };
    final Map<String, dynamic> fraudParams = <String, dynamic>{
      if (tenantId != null && tenantId.isNotEmpty) 'tenantId': tenantId,
      'academicYearId': academicYearId,
    };
    final List<dynamic> results = await Future.wait(<Future<dynamic>>[
      _get('/censeur/visits', params),
      _get('/censeur/exams', params),
      _get('/censeur/councils', params),
      _get('/discipline/sanctions', <String, dynamic>{...params, 'type': 'ACADEMIC'}),
      _get('/exam-frauds', fraudParams),
    ]);
    return CensorData(
      visits: _asMapList(results[0]).map(CensorVisit.fromJson).toList(),
      exams: _asMapList(results[1]).map(CensorExam.fromJson).toList(),
      councils: _asMapList(results[2]).map(CensorCouncil.fromJson).toList(),
      sanctions: _asMapList(results[3]).map(CensorSanction.fromJson).toList(),
      frauds: _asMapList(results[4]).map(CensorFraud.fromJson).toList(),
    );
  }

  /// Créer une sanction pédagogique depuis une fraude (POST) — miroir
  /// SanctionModal du web : sanctionType, description, newExamDate,
  /// nullifiedGrade, tenantId, studentId.
  Future<void> createFraudSanction({
    required String fraudId,
    required String sanctionType,
    required String studentId,
    String? tenantId,
    String? description,
    String? newExamDate,
    num? nullifiedGrade,
  }) async {
    await _dio.post<dynamic>('/exam-frauds/$fraudId/sanctions',
        data: <String, dynamic>{
          'sanctionType': sanctionType,
          'description': description ?? '',
          if (newExamDate != null && newExamDate.isNotEmpty)
            'newExamDate': newExamDate,
          'nullifiedGrade': nullifiedGrade ?? 0,
          if (tenantId != null && tenantId.isNotEmpty) 'tenantId': tenantId,
          'studentId': studentId,
        });
  }

  Future<dynamic> _get(String path, Map<String, dynamic> query) async {
    try {
      final Response<dynamic> res =
          await _dio.get<dynamic>(path, queryParameters: query);
      return res.data;
    } catch (_) {
      return null; // endpoints optionnels : silencieux comme le web
    }
  }
}
