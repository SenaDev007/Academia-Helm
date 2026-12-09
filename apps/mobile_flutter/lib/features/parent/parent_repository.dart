import 'package:dio/dio.dart';

import '../../core/api/api_exception.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository Portail Parent — réplique exacte des endpoints NestJS du
// `parent-portal.controller.ts` (+ national-exams) et des EDT du module
// Pédagogie, tels qu'appelés par le web `/app/parent` :
//   GET /parent/children?academicYearId=
//   GET /parent/children/:studentId?academicYearId=
//   GET /parent/payments/:studentId?academicYearId=
//   GET /parent/finance/:studentId/breakdown?academicYearId=
//   GET /parent/attendance/:studentId?month=YYYY-MM
//   GET /parent/today/:studentId?academicYearId=
//   GET /parent/homeworks/:studentId?academicYearId=&taskType=
//   GET /parent/results/:studentId?academicYearId=
//   GET /parent/grades/:studentId?academicYearId=
//   GET /parent/national-exams/:studentId
//   GET /parent/receipts/:paymentId
//   GET /parent/cahier-journal/:classId?academicYearId=&weekStart=
//   GET /parent/weeks/:classId?academicYearId=
//   GET /timetables?academicYearId=          (module Pédagogie)
//   GET /timetables/:id
//   GET /pedagogy/academic-structure/classes?academicYearId=
//
// Le baseUrl du Dio inclut déjà `/api` → chemins SANS préfixe.
// Les réponses enveloppées {data: …} ou brutes sont gérées pareil.
// ═══════════════════════════════════════════════════════════════════════════

/// Enfant du parent — miroir de la ligne SQL enrichie de `getChildren()`.
class ParentChild {
  final String id;
  final String firstName;
  final String lastName;
  final String? gender;
  final String? matricule;
  final String? dateOfBirth;
  final String? photoUrl;
  final String? classId;
  final String? className;
  final String? academicClassId;
  final String? academicClassName;
  final String? levelName;
  final String? levelCode;
  final String? enrollmentStatus;
  final String? relationship;
  final bool isPrimary;
  final Map<String, dynamic> teacher;
  final Map<String, dynamic> account;

  const ParentChild({
    required this.id,
    required this.firstName,
    required this.lastName,
    this.gender,
    this.matricule,
    this.dateOfBirth,
    this.photoUrl,
    this.classId,
    this.className,
    this.academicClassId,
    this.academicClassName,
    this.levelName,
    this.levelCode,
    this.enrollmentStatus,
    this.relationship,
    this.isPrimary = false,
    this.teacher = const <String, dynamic>{},
    this.account = const <String, dynamic>{},
  });

  factory ParentChild.fromJson(Map<String, dynamic> json) => ParentChild(
        id: _s(json['id']) ?? '',
        firstName: _s(json['firstName']) ?? '',
        lastName: _s(json['lastName']) ?? '',
        gender: _s(json['gender']),
        matricule: _s(json['matricule']),
        dateOfBirth: _s(json['dateOfBirth']),
        photoUrl: _s(json['photoUrl']),
        classId: _s(json['classId']),
        className: _s(json['className'] ?? json['academicClassName']),
        academicClassId: _s(json['academicClassId']),
        academicClassName: _s(json['academicClassName']),
        levelName: _s(json['levelName']),
        levelCode: _s(json['levelCode']),
        enrollmentStatus: _s(json['enrollmentStatus']),
        relationship: _s(json['relationship']),
        isPrimary: json['isPrimary'] == true,
        teacher: json['teacher'] is Map<String, dynamic>
            ? json['teacher'] as Map<String, dynamic>
            : const <String, dynamic>{},
        account: json['account'] is Map<String, dynamic>
            ? json['account'] as Map<String, dynamic>
            : const <String, dynamic>{},
      );

  String get fullName => '$firstName $lastName'.trim();
  String get initials {
    final String a = firstName.isNotEmpty ? firstName[0] : '';
    final String b = lastName.isNotEmpty ? lastName[0] : '';
    final String r = (a + b).toUpperCase();
    return r.isEmpty ? '—' : r;
  }

  num get balance => _n(account['balance']) ?? 0;
  bool get isPaid => balance <= 0;
}

/// Entrée d'emploi du temps — miroir `TimetableEntry` du web.
class TimetableSlot {
  final String id;
  final int dayOfWeek;
  final String startTime;
  final String endTime;
  final String? subjectName;
  final String? subjectCode;
  final String? className;
  final String? teacherName;
  final String? roomName;
  final String? notes;

  const TimetableSlot({
    required this.id,
    required this.dayOfWeek,
    required this.startTime,
    required this.endTime,
    this.subjectName,
    this.subjectCode,
    this.className,
    this.teacherName,
    this.roomName,
    this.notes,
  });

  factory TimetableSlot.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic>? subject =
        json['subject'] is Map<String, dynamic> ? json['subject'] as Map<String, dynamic> : null;
    final Map<String, dynamic>? klass =
        json['class'] is Map<String, dynamic> ? json['class'] as Map<String, dynamic> : null;
    final Map<String, dynamic>? teacher =
        json['teacher'] is Map<String, dynamic> ? json['teacher'] as Map<String, dynamic> : null;
    final Map<String, dynamic>? room =
        json['room'] is Map<String, dynamic> ? json['room'] as Map<String, dynamic> : null;
    return TimetableSlot(
      id: _s(json['id']) ?? '',
      dayOfWeek: _i(json['dayOfWeek']),
      startTime: _hhmm(json['startTime']),
      endTime: _hhmm(json['endTime']),
      subjectName: _s(json['subjectName']) ??
          (subject != null ? _s(subject['name']) : null),
      subjectCode: _s(json['subjectCode']) ??
          (subject != null ? _s(subject['code']) : null),
      className: _s(json['className']) ??
          (klass != null ? _s(klass['name']) : null),
      teacherName: _s(json['teacherName']) ??
          (teacher != null
              ? '${_s(teacher['firstName']) ?? ''} ${_s(teacher['lastName']) ?? ''}'.trim()
              : null),
      roomName: _s(json['roomName']) ?? (room != null ? _s(room['name']) : null),
      notes: _s(json['notes']),
    );
  }
}

// ─── Helpers ─────────────────────────────────────────────────────────────────

String? _s(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

num? _n(dynamic v) => v is num ? v : (v is String ? num.tryParse(v) : null);

int _i(dynamic v) => v is int ? v : (v is num ? v.toInt() : 0);

/// « 08:00:00.000Z » → « 08:00 » (affichage FR des créneaux).
String _hhmm(dynamic v) {
  final String? s = _s(v);
  if (s == null) return '';
  return s.length >= 5 ? s.substring(0, 5) : s;
}

/// Désenveloppe une réponse {data: …} / {items: …} ou rend la valeur brute.
dynamic _payload(dynamic data) {
  if (data is Map<String, dynamic>) {
    final dynamic inner = data['data'] ?? data['items'] ?? data['results'];
    if (inner is List<dynamic> || inner is Map<String, dynamic>) return inner;
  }
  return data;
}

List<Map<String, dynamic>> _asMapList(dynamic data) {
  final List<dynamic> list = data is List ? data : const <dynamic>[];
  return list.whereType<Map<String, dynamic>>().toList();
}

// ─── Repository ──────────────────────────────────────────────────────────────

class ParentRepository {
  ParentRepository(this._dio);

  final Dio _dio;

  // ── Enfants ──

  Future<List<ParentChild>> children(String academicYearId) async {
    final dynamic res = await _get(
      '/parent/children',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    final List<Map<String, dynamic>> maps =
        _asMapList(_payload(res));
    return maps.map(ParentChild.fromJson).toList();
  }

  Future<Map<String, dynamic>> childDetail(
    String studentId,
    String academicYearId,
  ) async {
    final Map<String, dynamic> res = await _getMap(
      '/parent/children/$studentId',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    return _inner(res);
  }

  // ── Finances ──

  Future<Map<String, dynamic>> payments(
    String studentId,
    String academicYearId,
  ) async {
    final Map<String, dynamic> res = await _getMap(
      '/parent/payments/$studentId',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    return _inner(res);
  }

  Future<Map<String, dynamic>> financeBreakdown(
    String studentId,
    String academicYearId,
  ) async {
    final Map<String, dynamic> res = await _getMap(
      '/parent/finance/$studentId/breakdown',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    return _inner(res);
  }

  /// Reçu d'un paiement — JSON mis en forme (montant, référence, élève, école).
  Future<Map<String, dynamic>> receipt(String paymentId) async {
    final Map<String, dynamic> res =
        await _getMap('/parent/receipts/$paymentId');
    return _inner(res);
  }

  // ── Assiduité ──

  /// Historique {date, status, notes} du mois courant (ou `month` YYYY-MM).
  Future<List<Map<String, dynamic>>> attendance(
    String studentId, {
    String? month,
  }) async {
    final dynamic res = await _get(
      '/parent/attendance/$studentId',
      query: <String, dynamic>{
        if (month != null && month.isNotEmpty) 'month': month,
      },
    );
    return _asMapList(_payload(res));
  }

  // ── Suivi journalier & devoirs ──

  Future<Map<String, dynamic>> today(
    String studentId,
    String academicYearId,
  ) async {
    final Map<String, dynamic> res = await _getMap(
      '/parent/today/$studentId',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    return _inner(res);
  }

  Future<List<Map<String, dynamic>>> homeworks(
    String studentId,
    String academicYearId, {
    String? taskType,
  }) async {
    final dynamic res = await _get(
      '/parent/homeworks/$studentId',
      query: <String, dynamic>{
        'academicYearId': academicYearId,
        if (taskType != null && taskType.isNotEmpty) 'taskType': taskType,
      },
    );
    return _asMapList(_payload(res));
  }

  // ── Résultats ──

  /// Bulletins (ReportCard) enrichis de leurs items par matière.
  Future<List<Map<String, dynamic>>> results(
    String studentId,
    String academicYearId,
  ) async {
    final dynamic res = await _get(
      '/parent/results/$studentId',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    return _asMapList(_payload(res));
  }

  /// Notes validées groupées trimestre → type d'évaluation → matières.
  Future<List<Map<String, dynamic>>> grades(
    String studentId,
    String academicYearId,
  ) async {
    final dynamic res = await _get(
      '/parent/grades/$studentId',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    return _asMapList(_payload(res));
  }

  /// Examens nationaux (CEPD, BEPC…) de l'enfant — peut être vide.
  Future<Map<String, dynamic>> nationalExams(String studentId) async {
    final Map<String, dynamic> res =
        await _getMap('/parent/national-exams/$studentId');
    return _inner(res);
  }

  // ── Cahier journal ──

  Future<Map<String, dynamic>> cahierJournal(
    String classId,
    String academicYearId, {
    String? weekStart,
  }) async {
    final Map<String, dynamic> res = await _getMap(
      '/parent/cahier-journal/$classId',
      query: <String, dynamic>{
        'academicYearId': academicYearId,
        if (weekStart != null && weekStart.isNotEmpty) 'weekStart': weekStart,
      },
    );
    return _inner(res);
  }

  Future<List<Map<String, dynamic>>> weeks(
    String classId,
    String academicYearId,
  ) async {
    final dynamic res = await _get(
      '/parent/weeks/$classId',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    return _asMapList(_payload(res));
  }

  // ── Emploi du temps (module Pédagogie — mêmes endpoints que le web) ──

  Future<List<Map<String, dynamic>>> academicClasses(
    String academicYearId,
  ) async {
    final dynamic res = await _get(
      '/pedagogy/academic-structure/classes',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    return _asMapList(_payload(res));
  }

  Future<List<Map<String, dynamic>>> timetables(String academicYearId) async {
    final dynamic res = await _get(
      '/timetables',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    return _asMapList(_payload(res));
  }

  Future<Map<String, dynamic>> timetable(String id) async {
    final Map<String, dynamic> res = await _getMap('/timetables/$id');
    return _inner(res);
  }

  /// Emploi du temps d'un enfant — transposition de `ParentTimetablePage` :
  ///   1. Résolution classId (physique) → officialClassId (AcademicClass)
  ///   2. EDT de l'année, entries dispatchées vers l'enfant
  ///      (entry globale sans classe, classe officielle ou classe physique).
  Future<List<TimetableSlot>> childTimetableSlots(
    ParentChild child,
    String academicYearId,
  ) async {
    String? officialClassId = child.academicClassId;
    if ((officialClassId == null || officialClassId.isEmpty) &&
        child.classId != null) {
      final List<Map<String, dynamic>> classes =
          await academicClasses(academicYearId);
      for (final Map<String, dynamic> ac in classes) {
        final List<Map<String, dynamic>> physicals = _asMapList(ac['physicalClasses']);
        if (physicals.any((Map<String, dynamic> pc) => _s(pc['id']) == child.classId)) {
          officialClassId = _s(ac['id']);
          break;
        }
      }
    }

    final List<Map<String, dynamic>> list = await timetables(academicYearId);
    final List<TimetableSlot> slots = <TimetableSlot>[];
    for (final Map<String, dynamic> t in list) {
      final String? ttId = _s(t['id']);
      if (ttId == null) continue;
      final Map<String, dynamic> detail = await timetable(ttId);
      final List<Map<String, dynamic>> entries = _asMapList(detail['entries']);
      for (final Map<String, dynamic> e in entries) {
        final String? entryClassId = _s(e['classId']);
        final Map<String, dynamic>? entryClass =
            e['class'] is Map<String, dynamic> ? e['class'] as Map<String, dynamic> : null;
        final String? entryOfficial =
            entryClass != null ? _s(entryClass['officialClassId']) : null;
        final bool isGlobal = entryClassId == null || entryClassId.isEmpty;
        final bool belongs = isGlobal ||
            (child.classId != null && entryClassId == child.classId) ||
            (officialClassId != null && entryOfficial == officialClassId);
        if (!belongs) continue;
        slots.add(TimetableSlot.fromJson(e));
      }
    }
    slots.sort((TimetableSlot a, TimetableSlot b) {
      // Lundi d'abord, dimanche (0/7) en dernier — grille web TimetableView.
      final int da = (a.dayOfWeek == 0 || a.dayOfWeek == 7) ? 8 : a.dayOfWeek;
      final int db = (b.dayOfWeek == 0 || b.dayOfWeek == 7) ? 8 : b.dayOfWeek;
      if (da != db) return da - db;
      return a.startTime.compareTo(b.startTime);
    });
    return slots;
  }

  // ── Transport bas niveau ──

  Future<dynamic> _get(String path, {Map<String, dynamic>? query}) async {
    try {
      final Response<dynamic> res =
          await _dio.get<dynamic>(path, queryParameters: query);
      return res.data;
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<Map<String, dynamic>> _getMap(
    String path, {
    Map<String, dynamic>? query,
  }) async {
    final dynamic data = await _get(path, query: query);
    if (data is Map<String, dynamic>) return data;
    return const <String, dynamic>{};
  }

  /// Si l'appelant attend un objet métier mais que le serveur enveloppe
  /// (`{data: {…}}`), on descend d'un niveau — sinon on garde brut.
  Map<String, dynamic> _inner(Map<String, dynamic> res) {
    if (!res.containsKey('id') &&
        !res.containsKey('available') &&
        !res.containsKey('paymentId') &&
        !res.containsKey('exams') &&
        res['data'] is Map<String, dynamic>) {
      return res['data'] as Map<String, dynamic>;
    }
    return res;
  }
}
