import 'package:dio/dio.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository « Patronats & Examens fédérés » (portail école Helm) — réplique
// de `SchoolPatronatsPage.tsx` + `SchoolSupervisorsTab.tsx` (web).
// Endpoints identiques (mobile INDÉPENDANT — appels NestJS directs) :
//   GET  /federis/school/patronats                       → {patronats, pendingCount}
//   POST /federis/school/patronats/:id/approve           → valider
//   POST /federis/school/patronats/:id/reject            {reason?}
//   POST /federis/school/patronats/:id/suspend           {reason?}
//   GET  /federis/school/supervisors                     → {patronatsCount, requests, assignments}
//   GET  /federis/school/supervisors/teachers            → {teachers}
//   POST /federis/school/supervisors/requests/:id/submit {teacherIds}
//   POST /federis/school/supervisors/assignments/:id/notify-teacher
//   POST /federis/school/supervisors/assignments/notify-all
// ═══════════════════════════════════════════════════════════════════════════

/// Rattachement d'un patronat — miroir PatronatLink du web.
class FedPatronatLink {
  final String id;
  final String name;
  final String? orgLevel;
  final String? territoryName;
  final String? country;
  final String? email;
  final String? phone;
  final String? academicYear;
  final String status;
  final String statusLabel;
  final String requestedAt;
  final String? suspendedReason;
  final int candidatesCount;

  const FedPatronatLink({
    required this.id,
    required this.name,
    this.orgLevel,
    this.territoryName,
    this.country,
    this.email,
    this.phone,
    this.academicYear,
    required this.status,
    required this.statusLabel,
    required this.requestedAt,
    this.suspendedReason,
    required this.candidatesCount,
  });

  bool get isNational => orgLevel == 'NATIONAL';

  factory FedPatronatLink.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> p = json['patronat'] is Map<String, dynamic>
        ? json['patronat'] as Map<String, dynamic>
        : const <String, dynamic>{};
    return FedPatronatLink(
      id: _s(json['id']) ?? '',
      name: _s(p['name'] ?? json['patronatName']) ?? 'Patronat',
      orgLevel: _s(p['orgLevel'] ?? json['orgLevel']),
      territoryName: _s(p['territoryName'] ?? json['territoryName']),
      country: _s(p['country'] ?? json['country']),
      email: _s(p['email'] ?? json['email']),
      phone: _s(p['phone'] ?? json['phone']),
      academicYear: _s(json['academicYear']),
      status: _s(json['status']) ?? 'PENDING',
      statusLabel: _s(json['statusLabel']) ?? json['status'].toString(),
      requestedAt: _s(json['requestedAt']) ?? '',
      suspendedReason: _s(json['suspendedReason']),
      candidatesCount: _i(json['candidatesCount']),
    );
  }
}

/// Enseignant détaillé de la soumission (sous-onglet « Enseignants envoyés »)
/// — miroir SubmittedTeacher du web : liste nominative retournée par l'API.
class FedSubmittedTeacher {
  final String id;
  final String firstName;
  final String lastName;
  final String? matricule;
  final String? phone;
  final String? subject;

  const FedSubmittedTeacher({
    required this.id,
    required this.firstName,
    required this.lastName,
    this.matricule,
    this.phone,
    this.subject,
  });

  factory FedSubmittedTeacher.fromJson(Map<String, dynamic> json) =>
      FedSubmittedTeacher(
        id: _s(json['id']) ?? '',
        firstName: _s(json['firstName']) ?? '',
        lastName: _s(json['lastName']) ?? '',
        matricule: _s(json['matricule']),
        phone: _s(json['phone']),
        subject: _s(json['subject']),
      );
}

/// Demande de surveillants d'un patronat — miroir SchoolRequest du web.
class FedSchoolRequest {
  final String id;
  final String patronatName;
  final String title;
  final String? message;
  final String? examLabel;
  final String status;
  final String? deadline;
  final String createdAt;
  /// mySubmission présent ? (web : `!r.mySubmission` → demande sans liste)
  final bool hasSubmission;
  final String? submittedAt;
  final int teachersCount;
  final List<String> mySubmissionTeacherIds;
  /// Liste nominative des enseignants envoyés (API 2026-09-30).
  final List<FedSubmittedTeacher> teachers;

  const FedSchoolRequest({
    required this.id,
    required this.patronatName,
    required this.title,
    this.message,
    this.examLabel,
    required this.status,
    this.deadline,
    required this.createdAt,
    required this.hasSubmission,
    this.submittedAt,
    required this.teachersCount,
    required this.mySubmissionTeacherIds,
    required this.teachers,
  });

  bool get isOpen => status == 'OPEN';

  factory FedSchoolRequest.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> sub = json['mySubmission'] is Map<String, dynamic>
        ? json['mySubmission'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final List<dynamic> ids =
        sub['teacherIds'] is List ? sub['teacherIds'] as List<dynamic> : const <dynamic>[];
    final List<dynamic> tchs =
        sub['teachers'] is List ? sub['teachers'] as List<dynamic> : const <dynamic>[];
    return FedSchoolRequest(
      id: _s(json['id']) ?? '',
      patronatName: _s(json['patronatName']) ?? 'Patronat',
      title: _s(json['title']) ?? 'Demande',
      message: _s(json['message'] ?? json['note']),
      examLabel: _s(json['examLabel'] ?? json['exam']?['name']),
      status: _s(json['status']) ?? '',
      deadline: _s(json['deadline']),
      createdAt: _s(json['createdAt']) ?? '',
      hasSubmission: sub.isNotEmpty,
      submittedAt: _s(sub['submittedAt']),
      teachersCount: _i(sub['teachersCount']),
      mySubmissionTeacherIds: ids.map((dynamic e) => e.toString()).toList(),
      teachers: tchs
          .whereType<Map<String, dynamic>>()
          .map(FedSubmittedTeacher.fromJson)
          .toList(),
    );
  }
}

/// Affectation reçue d'un enseignant — miroir SchoolAssignment du web.
class FedAssignment {
  final String id;
  final String? firstName;
  final String? lastName;
  /// Identifiant de l'enseignant — rapprochement fiable envoyé ↔ affectation.
  final String? teacherId;
  final String? phone;
  final String? email;
  final String? examName;
  final String? examCode;
  final String? centerName;
  final String? centerAddress;
  final String? roomName;
  /// Poste : SURVEILLANCE | CORRECTION | SECRETARIAT.
  final String? post;
  final String? postLabel;
  final String? requestId;
  final String assignedDate;
  final String? teacherNotifiedAt;

  const FedAssignment({
    required this.id,
    this.firstName,
    this.lastName,
    this.teacherId,
    this.phone,
    this.email,
    this.examName,
    this.examCode,
    this.centerName,
    this.centerAddress,
    this.roomName,
    this.post,
    this.postLabel,
    this.requestId,
    required this.assignedDate,
    this.teacherNotifiedAt,
  });

  String get teacherName =>
      '${firstName ?? ''} ${lastName ?? ''}'.trim().isNotEmpty
          ? '${firstName ?? ''} ${lastName ?? ''}'.trim()
          : 'Enseignant';

  bool get notified => teacherNotifiedAt != null;

  factory FedAssignment.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> exam = json['exam'] is Map<String, dynamic>
        ? json['exam'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final Map<String, dynamic> center =
        json['center'] is Map<String, dynamic> ? json['center'] as Map<String, dynamic> : const <String, dynamic>{};
    final Map<String, dynamic> room = json['room'] is Map<String, dynamic>
        ? json['room'] as Map<String, dynamic>
        : const <String, dynamic>{};
    return FedAssignment(
      id: _s(json['id']) ?? '',
      firstName: _s(json['firstName']),
      lastName: _s(json['lastName']),
      teacherId: _s(json['teacherId']),
      phone: _s(json['phone']),
      email: _s(json['email']),
      examName: _s(exam['name']),
      examCode: _s(exam['code']),
      centerName: _s(center['name']),
      centerAddress: _s(center['address']),
      roomName: _s(room['name']),
      post: _s(json['post']),
      postLabel: _s(json['postLabel']),
      requestId: _s(json['requestId']),
      assignedDate: _s(json['assignedDate']) ?? '',
      teacherNotifiedAt: _s(json['teacherNotifiedAt']),
    );
  }
}

/// Enseignant de l'école — miroir SchoolTeacher du web (sélection surveillants).
class FedTeacher {
  final String id;
  final String firstName;
  final String lastName;
  final String? matricule;
  final String? phone;
  final String? email;
  final String? subject;

  const FedTeacher({
    required this.id,
    required this.firstName,
    required this.lastName,
    this.matricule,
    this.phone,
    this.email,
    this.subject,
  });

  String get fullName => '$lastName $firstName'.trim();

  factory FedTeacher.fromJson(Map<String, dynamic> json) => FedTeacher(
        id: _s(json['id']) ?? '',
        firstName: _s(json['firstName']) ?? '',
        lastName: _s(json['lastName']) ?? '',
        matricule: _s(json['matricule']),
        phone: _s(json['phone']),
        email: _s(json['email']),
        subject: _s(json['subject']),
      );
}

/// Vue d'ensemble surveillants — miroir OverviewResponse du web.
class FedSupervisorsOverview {
  final int patronatsCount;
  final List<FedSchoolRequest> requests;
  final List<FedAssignment> assignments;

  const FedSupervisorsOverview({
    required this.patronatsCount,
    required this.requests,
    required this.assignments,
  });

  factory FedSupervisorsOverview.fromJson(Map<String, dynamic> json) {
    final List<dynamic> reqs =
        json['requests'] is List ? json['requests'] as List<dynamic> : const <dynamic>[];
    final List<dynamic> asgs =
        json['assignments'] is List ? json['assignments'] as List<dynamic> : const <dynamic>[];
    return FedSupervisorsOverview(
      patronatsCount: _i(json['patronatsCount']),
      requests: reqs.whereType<Map<String, dynamic>>().map(FedSchoolRequest.fromJson).toList(),
      assignments: asgs.whereType<Map<String, dynamic>>().map(FedAssignment.fromJson).toList(),
    );
  }
}

// ─── Helpers ─────────────────────────────────────────────────────────────────

String? _s(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

int _i(dynamic v) => v is int ? v : (v is num ? v.toInt() : 0);

// ─── Repository ──────────────────────────────────────────────────────────────

class FederisRepository {
  FederisRepository(this._dio);

  final Dio _dio;

  /// Rattachements de patronats (onglet 1).
  Future<({List<FedPatronatLink> patronats, int pendingCount})>
      patronats() async {
    try {
      final Response<dynamic> res =
          await _dio.get<dynamic>('/federis/school/patronats');
      final Map<String, dynamic> data =
          res.data is Map<String, dynamic> ? res.data as Map<String, dynamic> : const <String, dynamic>{};
      final dynamic list = data['patronats'] ?? const <dynamic>[];
      final List<FedPatronatLink> links = (list is List ? list : const <dynamic>[])
          .whereType<Map<String, dynamic>>()
          .map(FedPatronatLink.fromJson)
          .toList();
      return (patronats: links, pendingCount: _i(data['pendingCount']));
    } catch (_) {
      return (patronats: const <FedPatronatLink>[], pendingCount: 0);
    }
  }

  /// Valider un rattachement.
  Future<String?> approve(String linkId) => _post(
      '/federis/school/patronats/$linkId/approve',
      const <String, dynamic>{}, 'Rattachement validé.');

  /// Refuser (motif optionnel).
  Future<String?> reject(String linkId, String? reason) => _post(
      '/federis/school/patronats/$linkId/reject',
      <String, dynamic>{'reason': reason}, 'Demande refusée.');

  /// Suspendre un rattachement actif (motif optionnel).
  Future<String?> suspend(String linkId, String? reason) => _post(
      '/federis/school/patronats/$linkId/suspend',
      <String, dynamic>{'reason': reason}, 'Rattachement suspendu.');

  /// Vue d'ensemble surveillants (onglet 2).
  Future<FedSupervisorsOverview?> supervisors() async {
    try {
      final Response<dynamic> res =
          await _dio.get<dynamic>('/federis/school/supervisors');
      return res.data is Map<String, dynamic>
          ? FedSupervisorsOverview.fromJson(res.data as Map<String, dynamic>)
          : null;
    } catch (_) {
      return null;
    }
  }

  /// Enseignants de l'école (sélection pour une demande).
  Future<List<FedTeacher>> teachers() async {
    try {
      final Response<dynamic> res =
          await _dio.get<dynamic>('/federis/school/supervisors/teachers');
      final Map<String, dynamic> data =
          res.data is Map<String, dynamic> ? res.data as Map<String, dynamic> : const <String, dynamic>{};
      final dynamic list = data['teachers'] ?? const <dynamic>[];
      return (list is List ? list : const <dynamic>[])
          .whereType<Map<String, dynamic>>()
          .map(FedTeacher.fromJson)
          .toList();
    } catch (_) {
      return const <FedTeacher>[];
    }
  }

  /// Envoyer la liste officielle d'enseignants au patronat.
  /// Retourne (message, teachersCount) — le web affiche le compte renvoyé.
  Future<({String? message, int teachersCount})> submitTeachers(
      String requestId, List<String> teacherIds) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
          '/federis/school/supervisors/requests/$requestId/submit',
          data: <String, dynamic>{'teacherIds': teacherIds});
      final dynamic data = res.data;
      int count = 0;
      String? message;
      if (data is Map<String, dynamic>) {
        count = _i(data['teachersCount']);
        message = _s(data['message']);
      }
      return (
        message: message ??
            'Liste de $count enseignant(s) envoyée au patronat. '
                "Suivez leur statut dans l'onglet « Enseignants envoyés ».",
        teachersCount: count,
      );
    } catch (_) {
      return (message: null, teachersCount: 0);
    }
  }

  /// Notifier un enseignant de son affectation.
  /// Retourne (message, notified, teacherName) — miroir de la réponse web.
  Future<({String? message, bool notified, String teacherName})>
      notifyTeacher(String assignmentId) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
          '/federis/school/supervisors/assignments/$assignmentId/notify-teacher',
          data: const <String, dynamic>{});
      final dynamic data = res.data;
      if (data is Map<String, dynamic>) {
        final bool notified = data['notified'] == true;
        final String name = _s(data['teacherName']) ?? 'L\u2019enseignant';
        return (
          message: notified
              ? '$name a été notifié(e) dans son interface enseignant.'
              : '$name : aucun compte utilisateur rattaché (email absent) — '
                  "l'enseignant n'a pas pu être notifié(e) automatiquement.",
          notified: notified,
          teacherName: name,
        );
      }
      return (
        message: 'Enseignant notifié.',
        notified: true,
        teacherName: 'L\u2019enseignant',
      );
    } catch (_) {
      return (message: null, notified: false, teacherName: '');
    }
  }

  /// Notifier tous les enseignants affectés.
  /// Retourne (message, notified, withoutAccount) — miroir de la réponse web.
  Future<({String? message, int notified, int withoutAccount})>
      notifyAll() async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
          '/federis/school/supervisors/assignments/notify-all',
          data: const <String, dynamic>{});
      final dynamic data = res.data;
      if (data is Map<String, dynamic>) {
        final int notified = _i(data['notified']);
        final int withoutAccount = _i(data['withoutAccount']);
        return (
          message: '$notified enseignant(s) notifié(s) dans leur interface'
              '${withoutAccount > 0 ? ' — $withoutAccount sans compte utilisateur.' : '.'}',
          notified: notified,
          withoutAccount: withoutAccount,
        );
      }
      return (message: 'Enseignants notifiés.', notified: 0, withoutAccount: 0);
    } catch (_) {
      return (message: null, notified: 0, withoutAccount: 0);
    }
  }

  Future<String?> _post(String path, Map<String, dynamic> body, String fallback) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(path, data: body);
      final dynamic data = res.data;
      if (data is Map<String, dynamic>) {
        final String? message = _s(data['message']);
        return message ?? fallback;
      }
      return fallback;
    } catch (_) {
      return null;
    }
  }
}
