import 'package:dio/dio.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository du module Vie Scolaire — appelle les MÊMES endpoints NestJS que
// le web (`discipline/conduct/rules`, `discipline/conduct/sanctions`,
// `discipline/conduct/settings`, `classes`, `students`).
// Échec silencieux par appel (section vide), comme le web.
// ═══════════════════════════════════════════════════════════════════════════

/// Règle du barème des fautes (GET /discipline/conduct/rules) —
/// miroir DisciplineRule du web.
class DiscRule {
  final String id;
  final String name;
  final String? description;
  final num hoursPenalty;
  final num pointsDeducted;
  final String severity;
  final bool isActive;

  const DiscRule({
    required this.id,
    required this.name,
    this.description,
    required this.hoursPenalty,
    required this.pointsDeducted,
    required this.severity,
    required this.isActive,
  });

  factory DiscRule.fromJson(Map<String, dynamic> json) => DiscRule(
        id: _s(json['id']) ?? '',
        name: _s(json['name'] ?? json['faultName']) ?? 'Faute',
        description: _s(json['description']),
        hoursPenalty: _n(json['hours_penalty'] ?? json['hoursPenalty']),
        pointsDeducted: _n(json['points_deducted'] ?? json['pointsDeducted']),
        severity: _s(json['severity']) ?? 'MINOR',
        isActive: json['isActive'] is bool ? json['isActive'] as bool : true,
      );
}

/// Sanction (GET /discipline/conduct/sanctions) — miroir Sanction du web.
class DiscSanction {
  final String id;
  final String studentId;
  final String? studentName;
  final String? className;
  final String faultName;
  final num hoursAttributed;
  final num pointsDeducted;
  final String? sanctionDate;
  final String status;
  final String? comment;
  final String? notificationStatus;
  final String? parentNotifiedAt;

  const DiscSanction({
    required this.id,
    required this.studentId,
    this.studentName,
    this.className,
    required this.faultName,
    required this.hoursAttributed,
    required this.pointsDeducted,
    this.sanctionDate,
    required this.status,
    this.comment,
    this.notificationStatus,
    this.parentNotifiedAt,
  });

  bool get isActive => status == 'ACTIVE';

  factory DiscSanction.fromJson(Map<String, dynamic> json) => DiscSanction(
        id: _s(json['id']) ?? '',
        studentId: _s(json['studentId'] ?? json['student']?['id']) ?? '',
        studentName: _s(json['studentName'] ??
            '${json['student']?['lastName'] ?? ''} ${json['student']?['firstName'] ?? ''}'.trim()),
        className: _s(json['className'] ?? json['class']?['name']),
        faultName: _s(json['fault_name'] ?? json['faultName']) ?? 'Faute',
        hoursAttributed:
            _n(json['hours_attributed'] ?? json['hoursAttributed']),
        pointsDeducted: _n(json['points_deducted'] ?? json['pointsDeducted']),
        sanctionDate:
            _s(json['sanction_date'] ?? json['sanctionDate'] ?? json['createdAt']),
        status: _s(json['status']) ?? 'ACTIVE',
        comment: _s(json['comment']),
        notificationStatus: _s(json['notificationStatus']),
        parentNotifiedAt: _s(json['parentNotifiedAt']),
      );
}

/// Classe secondaire (GET /classes → filtre schoolLevel.code == SECONDAIRE,
/// comme le web listSecondaryClasses).
class DiscClass {
  final String id;
  final String name;
  final String? levelCode;
  final String? levelName;
  final String? schoolLevelId;

  const DiscClass({
    required this.id,
    required this.name,
    this.levelCode,
    this.levelName,
    this.schoolLevelId,
  });

  factory DiscClass.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> level =
        json['schoolLevel'] is Map<String, dynamic> ? json['schoolLevel'] as Map<String, dynamic> : const {};
    return DiscClass(
      id: _s(json['id']) ?? '',
      name: _s(json['name'] ?? json['label']) ?? 'Classe',
      levelCode: _s(level['code'] ?? json['levelCode']),
      levelName: _s(level['name'] ?? json['levelName']),
      schoolLevelId: _s(json['schoolLevelId']),
    );
  }
}

/// Élève d'une classe (GET /students?classId=&academicYearId=).
class DiscStudent {
  final String id;
  final String firstName;
  final String lastName;
  final String? matricule;

  const DiscStudent({
    required this.id,
    required this.firstName,
    required this.lastName,
    this.matricule,
  });

  String get fullName => '$lastName $firstName'.trim();

  factory DiscStudent.fromJson(Map<String, dynamic> json) => DiscStudent(
        id: _s(json['id']) ?? '',
        firstName: _s(json['firstName']) ?? '',
        lastName: _s(json['lastName']) ?? '',
        matricule: _s(json['matricule']),
      );
}

/// Paramètres du compteur de conduite
/// (GET /discipline/conduct/settings) — miroir ConductSettings du web.
class DiscConductSettings {
  final int conductReference;
  final int criticalThreshold;

  const DiscConductSettings({
    required this.conductReference,
    required this.criticalThreshold,
  });

  /// Défauts du backend quand aucune configuration : 20 / 5.
  const DiscConductSettings.defaults()
      : conductReference = 20,
        criticalThreshold = 5;

  factory DiscConductSettings.fromJson(Map<String, dynamic> json) =>
      DiscConductSettings(
        conductReference: _i(json['conduct_reference'] ?? json['conductReference']),
        criticalThreshold:
            _i(json['critical_threshold'] ?? json['criticalThreshold']),
      );
}

/// Compteur de conduite d'un élève (calcul client — même algorithme que le
/// web ConductTab : somme des points déduits des sanctions ACTIVES).
class DiscConductRow {
  final String studentId;
  final String? studentName;
  final String? className;
  final int totalDeducted;
  final int reference;

  const DiscConductRow({
    required this.studentId,
    this.studentName,
    this.className,
    required this.totalDeducted,
    required this.reference,
  });

  int get conductFinal =>
      (reference - totalDeducted).clamp(0, reference).toInt();
}

// ─── Helpers partagés ────────────────────────────────────────────────────────

String? _s(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

num _n(dynamic v) =>
    v is num ? v : (v is String ? num.tryParse(v.replaceAll(',', '.')) ?? 0 : 0);

int _i(dynamic v) => _n(v).toInt();

List<Map<String, dynamic>> _asMapList(dynamic data) {
  final List<dynamic> list = data is List
      ? data
      : (data is Map
          ? (data['data'] as List<dynamic>? ??
              data['items'] as List<dynamic>? ??
              data['results'] as List<dynamic>? ??
              data['students'] as List<dynamic>? ??
              data['rules'] as List<dynamic>? ??
              data['sanctions'] as List<dynamic>? ??
              data['classes'] as List<dynamic>? ??
              const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

// ─── Repository ──────────────────────────────────────────────────────────────

class DisciplineRepository {
  DisciplineRepository(this._dio);

  final Dio _dio;

  // ── Barème des fautes ──
  Future<List<DiscRule>> rules(String yearId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/discipline/conduct/rules',
        query: <String, dynamic>{'academicYearId': yearId}));
    return rows.map(DiscRule.fromJson).toList();
  }

  // ── Sanctions ──
  Future<List<DiscSanction>> sanctions(String yearId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/discipline/conduct/sanctions',
        query: <String, dynamic>{'academicYearId': yearId}));
    return rows.map(DiscSanction.fromJson).toList();
  }

  // ── Paramètres conduite ──
  Future<DiscConductSettings> conductSettings(String yearId) async {
    final dynamic data = await _getRaw('/discipline/conduct/settings',
        query: <String, dynamic>{'academicYearId': yearId});
    return data is Map<String, dynamic>
        ? DiscConductSettings.fromJson(data)
        : const DiscConductSettings.defaults();
  }

  // ── Classes secondaires (pagination + filtre SECONDAIRE, comme le web) ──
  Future<List<DiscClass>> secondaryClasses(String yearId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/classes',
        query: <String, dynamic>{'academicYearId': yearId, 'limit': 100}));
    return rows
        .map(DiscClass.fromJson)
        .where((DiscClass c) => c.levelCode == 'SECONDAIRE')
        .toList();
  }

  // ── Élèves d'une classe (chargés à la demande) ──
  Future<List<DiscStudent>> studentsByClass(String classId, String yearId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/students',
        query: <String, dynamic>{'classId': classId, 'academicYearId': yearId}));
    return rows.map(DiscStudent.fromJson).toList();
  }

  // ── Helpers privés ──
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
