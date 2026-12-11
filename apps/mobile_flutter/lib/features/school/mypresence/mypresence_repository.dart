import 'package:dio/dio.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository « Ma Présence & Congés » — réplique de
// `TeacherPresenceWorkspace.tsx` (web, self-service personnel).
// Endpoints identiques :
//   GET  /hr/attendance/my-history?limit=60   → { staff, attendances[] }
//   GET  /hr/attendance/my-overtime           → heures supplémentaires
//   POST /hr/attendance/my-overtime           { date, hours, reason? }
//   GET  /hr/leaves/my-balance                → { balance: {earned,taken,pending,balance} }
//   GET  /hr/leaves/my-requests               → demandes de congé/absence
//   POST /hr/leaves/my-requests               { type, startDate, endDate, reason? }
//   PUT  /hr/leaves/my-requests/:id/cancel    → annulation (PENDING)
// ═══════════════════════════════════════════════════════════════════════════

/// Pointage de présence — miroir att.* du web.
class MyAttendance {
  final String id;
  final String? date;
  final String status;
  final String? checkIn;
  final String? checkOut;
  final num? hoursWorked;
  final String? markedByRole;
  final String? notes;

  const MyAttendance({
    required this.id,
    this.date,
    required this.status,
    this.checkIn,
    this.checkOut,
    this.hoursWorked,
    this.markedByRole,
    this.notes,
  });

  factory MyAttendance.fromJson(Map<String, dynamic> json) => MyAttendance(
        id: _s(json['id']) ?? '',
        date: _s(json['date'] ?? json['attendanceDate']),
        status: _s(json['status']) ?? 'PRESENT',
        checkIn: _s(json['checkIn'] ?? json['check_in']),
        checkOut: _s(json['checkOut'] ?? json['check_out']),
        hoursWorked: _n(json['hoursWorked'] ?? json['hours_worked']),
        markedByRole: _s(json['markedByRole'] ?? json['marked_by_role']),
        notes: _s(json['notes']),
      );
}

/// Heure supplémentaire déclarée — miroir ot.* du web.
class MyOvertime {
  final String id;
  final String? date;
  final num hours;
  final bool validated;
  final String? notes;

  const MyOvertime({
    required this.id,
    this.date,
    required this.hours,
    required this.validated,
    this.notes,
  });

  factory MyOvertime.fromJson(Map<String, dynamic> json) => MyOvertime(
        id: _s(json['id']) ?? '',
        date: _s(json['date']),
        hours: _n(json['hours']) ?? 0,
        validated: json['validated'] == true || json['status'] == 'VALIDATED',
        notes: _s(json['notes'] ?? json['reason']),
      );
}

/// Demande de congé/absence — miroir req.* du web.
class MyLeaveRequest {
  final String id;
  final String type;
  final String? startDate;
  final String? endDate;
  final String? reason;
  final String status;
  final String? rejectedReason;

  const MyLeaveRequest({
    required this.id,
    required this.type,
    this.startDate,
    this.endDate,
    this.reason,
    required this.status,
    this.rejectedReason,
  });

  factory MyLeaveRequest.fromJson(Map<String, dynamic> json) =>
      MyLeaveRequest(
        id: _s(json['id']) ?? '',
        type: _s(json['type']) ?? 'ANNUAL',
        startDate: _s(json['startDate'] ?? json['start_date']),
        endDate: _s(json['endDate'] ?? json['end_date']),
        reason: _s(json['reason']),
        status: _s(json['status']) ?? 'PENDING',
        rejectedReason: _s(json['rejectedReason'] ?? json['rejectionReason']),
      );
}

/// Solde de congés — miroir balance.{earned,taken,pending,balance} du web.
class MyLeaveBalance {
  final num earned;
  final num taken;
  final num pending;
  final num balance;

  const MyLeaveBalance({
    required this.earned,
    required this.taken,
    required this.pending,
    required this.balance,
  });

  factory MyLeaveBalance.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> b = json['balance'] is Map<String, dynamic>
        ? json['balance'] as Map<String, dynamic>
        : json;
    return MyLeaveBalance(
      earned: _n(b['earned']) ?? 0,
      taken: _n(b['taken']) ?? 0,
      pending: _n(b['pending']) ?? 0,
      balance: _n(b['balance'] ?? b['remaining']) ?? 0,
    );
  }
}

/// Ensemble de données « Ma Présence » (chargement parallèle).
class MyPresenceData {
  final String? staffName;
  final List<MyAttendance> attendances;
  final List<MyOvertime> overtime;
  final MyLeaveBalance? balance;
  final List<MyLeaveRequest> requests;

  const MyPresenceData({
    this.staffName,
    required this.attendances,
    required this.overtime,
    this.balance,
    required this.requests,
  });
}

// ─── Helpers ─────────────────────────────────────────────────────────────────

String? _s(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

num? _n(dynamic v) => v is num ? v : (v is String ? num.tryParse(v) : null);

List<Map<String, dynamic>> _asMapList(dynamic data) {
  final List<dynamic> list = data is List
      ? data
      : (data is Map
          ? (data['attendances'] as List<dynamic>? ??
              data['overtimes'] as List<dynamic>? ??
              data['requests'] as List<dynamic>? ??
              data['items'] as List<dynamic>? ??
              data['data'] as List<dynamic>? ??
              const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

// ─── Repository ──────────────────────────────────────────────────────────────

class MyPresenceRepository {
  MyPresenceRepository(this._dio);

  final Dio _dio;

  /// Chargement parallèle des 4 sources (comme le web, erreurs silencieuses).
  Future<MyPresenceData> load() async {
    final List<dynamic> results = await Future.wait(<Future<dynamic>>[
      _get('/hr/attendance/my-history',
          <String, dynamic>{'limit': 60}),
      _get('/hr/attendance/my-overtime', const <String, dynamic>{}),
      _get('/hr/leaves/my-balance', const <String, dynamic>{}),
      _get('/hr/leaves/my-requests', const <String, dynamic>{}),
    ]);

    String? staffName;
    List<MyAttendance> attendances = const <MyAttendance>[];
    final dynamic history = results[0];
    if (history is Map<String, dynamic>) {
      final dynamic staff = history['staff'];
      if (staff is Map<String, dynamic>) {
        staffName = _s(staff['firstName'] != null
                ? '${staff['firstName']} ${staff['lastName'] ?? ''}'
                : staff['lastName'])
            ?.trim();
      }
      attendances = _asMapList(history['attendances'])
          .map(MyAttendance.fromJson)
          .toList();
    }

    return MyPresenceData(
      staffName: staffName,
      attendances: attendances,
      overtime: _asMapList(results[1]).map(MyOvertime.fromJson).toList(),
      balance: results[2] is Map<String, dynamic>
          ? MyLeaveBalance.fromJson(results[2] as Map<String, dynamic>)
          : null,
      requests: _asMapList(results[3]).map(MyLeaveRequest.fromJson).toList(),
    );
  }

  /// Déclarer une heure supplémentaire (POST).
  Future<void> declareOvertime({
    required String date,
    required num hours,
    String? reason,
  }) async {
    await _dio.post<dynamic>('/hr/attendance/my-overtime', data: <String, dynamic>{
      'date': date,
      'hours': hours,
      if (reason != null && reason.isNotEmpty) 'reason': reason,
    });
  }

  /// ⭐ 2026-12-12 — POINTAGE MANUEL de l'enseignant avec SON heure d'arrivée
  /// (demande promoteur) : c'est si et seulement si l'enseignant le fait que
  /// le système le marque présent ce jour-là. POST /hr/attendance/manual-check-in
  /// — staff résolu par email côté serveur (anti-usurpation), doublon refusé.
  Future<void> manualCheckIn({
    required String date,
    required String checkIn,
    String status = 'PRESENT',
  }) async {
    try {
      await _dio.post<dynamic>('/hr/attendance/manual-check-in', data: <String, dynamic>{
        'date': date,
        'checkIn': checkIn,
        'status': status,
      });
    } on DioException catch (e) {
      // Remonter le message EXACT du backend (ex. « déjà pointé à 08:12 »).
      final dynamic body = e.response?.data;
      String msg = 'Pointage impossible — vérifiez la connexion puis réessayez.';
      if (body is Map<String, dynamic>) {
        msg = '${body['message'] ?? body['details'] ?? msg}';
      } else if (body is String && body.isNotEmpty) {
        msg = body;
      }
      throw Exception(msg);
    }
  }

  /// Créer une demande de congé/absence (POST).
  Future<void> createLeaveRequest({
    required String type,
    required String startDate,
    required String endDate,
    String? reason,
  }) async {
    await _dio.post<dynamic>('/hr/leaves/my-requests', data: <String, dynamic>{
      'type': type,
      'startDate': startDate,
      'endDate': endDate,
      if (reason != null && reason.isNotEmpty) 'reason': reason,
    });
  }

  /// Annuler une demande en attente (PUT /cancel) — sans exception si 404.
  Future<void> cancelLeaveRequest(String requestId) async {
    await _dio.put<dynamic>('/hr/leaves/my-requests/$requestId/cancel');
  }

  Future<dynamic> _get(String path, Map<String, dynamic> query) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(path,
          queryParameters: query.isEmpty ? null : query);
      return res.data;
    } catch (_) {
      return null;
    }
  }
}
