import 'package:dio/dio.dart';

// ⭐ Standard national des noms (consigne promoteur 2026-12-12) :
//    NOM en MAJUSCULES + prénom à majuscule initiale — partout.
import '../../../shared/format/name_format.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository du module Vie Scolaire — appelle les MÊMES endpoints NestJS que
// le web (`discipline/conduct/rules`, `discipline/conduct/sanctions`,
// `discipline/conduct/settings`, `classes`, `students`).
// Lectures : GET — échec silencieux par appel (section vide), comme le web.
// Écritures (CRUD complet mobile) : POST/PUT rules, POST/DELETE sanctions,
// PUT settings — via [_action], true si 200/201, false sinon (snackbar
// générique côté UI, même contrat que les autres repositories).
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

  /// Canaux de notification parent (miroir `notificationChannels` du web) :
  /// statut WhatsApp / SMS + événement ('created' | 'cancelled').
  final Map<String, String?> notificationChannels;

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
    this.notificationChannels = const <String, String?>{},
  });

  bool get isActive => status == 'ACTIVE';

  /// Résumé lisible des canaux de notification (miroir du tooltip web
  /// `NotificationBadge` : « WhatsApp: X | SMS: Y · Création/Annulation »).
  String get notificationChannelsLabel {
    final String? wa = notificationChannels['whatsapp'];
    final String? sms = notificationChannels['sms'];
    final String? event = notificationChannels['event'];
    final bool waEmpty = wa == null || wa.isEmpty;
    final bool smsEmpty = sms == null || sms.isEmpty;
    final bool eventEmpty = event == null || event.isEmpty;
    if (waEmpty && smsEmpty && eventEmpty) return '';
    final String eventPart =
        eventEmpty ? '' : (event == 'created' ? ' · Création' : ' · Annulation');
    return 'WhatsApp: ${waEmpty ? '—' : wa} | SMS: ${smsEmpty ? '—' : sms}$eventPart';
  }

  factory DiscSanction.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> channels =
        json['notificationChannels'] is Map<String, dynamic>
            ? json['notificationChannels'] as Map<String, dynamic>
            : const <String, dynamic>{};
    return DiscSanction(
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
      notificationChannels: <String, String?>{
        'whatsapp': _s(channels['whatsapp']),
        'sms': _s(channels['sms']),
        'event': _s(channels['event']),
      },
    );
  }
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

  // ⭐ « NOM Prénom » — standard national des noms (consigne promoteur).
  String get fullName =>
      helmFormatFullName(firstName: firstName, lastName: lastName);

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
  Future<List<DiscRule>> rules(String yearId, {String? schoolLevelId}) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/discipline/conduct/rules',
        query: <String, dynamic>{
          'academicYearId': yearId,
          'schoolLevelId': schoolLevelId,
        }));
    return rows.map(DiscRule.fromJson).toList();
  }

  // ── Sanctions ──
  Future<List<DiscSanction>> sanctions(String yearId,
      {String? schoolLevelId}) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/discipline/conduct/sanctions',
        query: <String, dynamic>{
          'academicYearId': yearId,
          'schoolLevelId': schoolLevelId,
        }));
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

  // ── Écritures (CRUD complet — mêmes endpoints que le web) ──

  /// Création d'une règle du barème — POST /discipline/conduct/rules.
  Future<bool> createRule({
    required String name,
    String? description,
    required num hoursPenalty,
    required num pointsDeducted,
    required String severity,
  }) =>
      _action(() => _dio.post<dynamic>('/discipline/conduct/rules',
          data: <String, dynamic>{
            'name': name,
            'description': description,
            'hours_penalty': hoursPenalty,
            'points_deducted': pointsDeducted,
            'severity': severity,
          }));

  /// Mise à jour d'une règle — PUT /discipline/conduct/rules.
  /// Payload partiel possible (ex: {id, isActive:false} pour la suppression,
  /// comme le web). Le sheet d'édition renvoie toujours isActive:true.
  Future<bool> updateRule({
    required String id,
    String? name,
    String? description,
    num? hoursPenalty,
    num? pointsDeducted,
    String? severity,
    bool? isActive,
  }) =>
      _action(() => _dio.put<dynamic>('/discipline/conduct/rules',
          data: <String, dynamic>{
            'id': id,
            if (name != null) 'name': name,
            if (description != null) 'description': description,
            if (hoursPenalty != null) 'hours_penalty': hoursPenalty,
            if (pointsDeducted != null) 'points_deducted': pointsDeducted,
            if (severity != null) 'severity': severity,
            if (isActive != null) 'isActive': isActive,
          }));

  /// Création d'une sanction — POST /discipline/conduct/sanctions.
  /// [ruleId] null = faute personnalisée ; [schoolLevelId] et [comment]
  /// peuvent être null (comportement identique au web).
  Future<bool> createSanction({
    required String studentId,
    String? ruleId,
    required String faultName,
    required num hoursAttributed,
    required num pointsDeducted,
    required String academicYearId,
    String? schoolLevelId,
    String? comment,
  }) =>
      _action(() => _dio.post<dynamic>('/discipline/conduct/sanctions',
          data: <String, dynamic>{
            'studentId': studentId,
            'ruleId': ruleId,
            'faultName': faultName,
            'hoursAttributed': hoursAttributed,
            'pointsDeducted': pointsDeducted,
            'academicYearId': academicYearId,
            'schoolLevelId': schoolLevelId,
            'comment': comment,
          }));

  /// Annulation d'une sanction (rembourse les points au compteur de conduite)
  /// — DELETE /discipline/conduct/sanctions/:id avec body {reason}.
  Future<bool> cancelSanction(String id, String reason) => _action(() =>
      _dio.delete<dynamic>('/discipline/conduct/sanctions/$id',
          data: <String, dynamic>{'reason': reason}));

  /// Sauvegarde des paramètres du compteur de conduite
  /// — PUT /discipline/conduct/settings.
  Future<bool> updateConductSettings({
    required String academicYearId,
    String? schoolLevelId,
    required num conductReference,
    required num criticalThreshold,
  }) =>
      _action(() => _dio.put<dynamic>('/discipline/conduct/settings',
          data: <String, dynamic>{
            'academicYearId': academicYearId,
            'schoolLevelId': schoolLevelId,
            'conduct_reference': conductReference,
            'critical_threshold': criticalThreshold,
          }));

  // ── Helpers privés ──

  /// Exécute un appel d'écriture — true si 200/201, false sinon
  /// (même contrat que `_action` des autres repositories).
  Future<bool> _action(Future<dynamic> Function() call,
      {Duration timeout = const Duration(seconds: 30)}) async {
    try {
      await call().timeout(timeout);
      return true;
    } catch (_) {
      return false;
    }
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
