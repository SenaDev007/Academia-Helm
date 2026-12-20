import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../../core/constants/api_constants.dart';
import '../../../shared/format/name_format.dart';
import 'students_models.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository du module Élèves & Scolarité — appelle les mêmes endpoints
// NestJS que le web (BFF `/api/students/*` = proxy pur vers NestJS).
//
//  Lecture  : statistics, students (page), admissions, enrollments,
//             all-classes, school-levels, academic-years, documents,
//             interviews, admission settings, class-list pdf/exists.
//  Écritures : CRUD élèves, CRUD admissions + workflow (submit/decide/
//             accept/reject/waitlist/cancel/convert/rollback/accept-and-enroll),
//             lots admissions, documents/interviews, mouvements
//             (withdraw/reintegrate/exclude), inscriptions (pre-register/
//             admit/guardians/re-enroll/update-type/delete/validate/matricules),
//             paramétrage admissions publiques.
//
//  Convention : les lectures échouent silencieusement (section vide, comme
//  le web) ; les écritures renvoient `null` en cas de succès ou le message
//  d'erreur backend (affiché en SnackBar — réplique des toasts web).
// ═══════════════════════════════════════════════════════════════════════════
class StudentsRepository {
  StudentsRepository(this._dio);

  final Dio _dio;

  // ─────────────────────────────────────────────────────────────────────────
  // LECTURES
  // ─────────────────────────────────────────────────────────────────────────

  Future<StudentStatistics?> statistics(String academicYearId) async {
    final Map<String, dynamic>? data = await _get(
      ApiConstants.studentsStatistics,
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    return data == null ? null : StudentStatistics.fromJson(data);
  }

  Future<StudentPage?> students({
    required String academicYearId,
    int page = 1,
    int limit = 50,
    String? status,
    String? search,
    String? classId,
    String? schoolLevelId,
    String? enrollmentScope,
  }) async {
    final Map<String, dynamic>? data = await _get(
      '/students',
      query: <String, dynamic>{
        'academicYearId': academicYearId,
        'page': '$page',
        'limit': '$limit',
        'status': status,
        'search': search,
        'classId': classId,
        'schoolLevelId': schoolLevelId,
        'enrollmentScope': enrollmentScope,
      },
    );
    return data == null ? null : StudentPage.fromJson(data);
  }

  Future<List<Admission>?> admissions(String academicYearId) async {
    final dynamic data = await _getRaw(
      '/students/admissions',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    final List<dynamic> list =
        data is List ? data : (data is Map ? data['data'] as List<dynamic>? ?? const [] : const []);
    return list
        .whereType<Map<String, dynamic>>()
        .map(Admission.fromJson)
        .toList();
  }

  Future<List<Enrollment>?> enrollments(String academicYearId) async {
    final dynamic data = await _getRaw(
      '/students/enrollments',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    final List<dynamic> list =
        data is List ? data : (data is Map ? data['data'] as List<dynamic>? ?? const [] : const []);
    return list
        .whereType<Map<String, dynamic>>()
        .map(Enrollment.fromJson)
        .toList();
  }

  Future<List<ClassNode>?> allClasses(String academicYearId) async {
    // FIX 2026-12-11 — la route BFF web `/api/all-classes` n'existe PAS dans
    // NestJS : on pagine `/classes` (100/page, 20 pages max, dédoublonnage),
    // exactement ce que fait le BFF web.
    final List<dynamic> list = <dynamic>[];
    final Set<String> seen = <String>{};
    for (int page = 1; page <= 20; page++) {
      final dynamic data = await _getRaw(
        '/classes',
        query: <String, dynamic>{
          'academicYearId': academicYearId,
          'limit': '100',
          'page': '$page',
        },
      );
      final List<dynamic> part = data is List
          ? data
          : (data is Map ? data['data'] as List<dynamic>? ?? const [] : const []);
      for (final dynamic c in part) {
        final String cid = c is Map ? (c['id']?.toString() ?? '') : '';
        if (cid.isNotEmpty && seen.add(cid)) list.add(c);
      }
      if (part.length < 100) break;
    }
    return list
        .whereType<Map<String, dynamic>>()
        .map(ClassNode.fromJson)
        .where((ClassNode c) => c.id.isNotEmpty)
        .toList();
  }

  Future<List<SchoolLevelOption>?> schoolLevels() async {
    final dynamic data = await _getRaw('/school-levels');
    final List<dynamic> list =
        data is List ? data : (data is Map ? data['data'] as List<dynamic>? ?? const [] : const []);
    return list
        .whereType<Map<String, dynamic>>()
        .map(SchoolLevelOption.fromJson)
        .where((SchoolLevelOption l) => l.id.isNotEmpty)
        .toList();
  }

  Future<List<YearOption>?> academicYears() async {
    final dynamic data = await _getRaw('/academic-years');
    final List<dynamic> list =
        data is List ? data : (data is Map ? data['data'] as List<dynamic>? ?? const [] : const []);
    return list
        .whereType<Map<String, dynamic>>()
        .map(YearOption.fromJson)
        .where((YearOption y) => y.id.isNotEmpty)
        .toList();
  }

  /// Année académique active de secours (session sans année enrichie).
  Future<String?> activeYearId() async {
    final Map<String, dynamic>? data =
        await _get('/academic-years/current');
    if (data == null) return null;
    final Map<String, dynamic> node = data['year'] is Map<String, dynamic>
        ? data['year'] as Map<String, dynamic>
        : data;
    final String? id = (data['id'] ?? node['id'])?.toString();
    return (id == null || id.isEmpty) ? null : id;
  }

  Future<List<AdmissionDocument>?> admissionDocuments(String admissionId) async {
    final dynamic data = await _getRaw('/students/admissions/$admissionId/documents');
    final List<dynamic> list =
        data is List ? data : (data is Map ? data['data'] as List<dynamic>? ?? data['documents'] as List<dynamic>? ?? const [] : const []);
    return list
        .whereType<Map<String, dynamic>>()
        .map(AdmissionDocument.fromJson)
        .toList();
  }

  Future<List<AdmissionInterview>?> admissionInterviews(String admissionId) async {
    final dynamic data = await _getRaw('/students/admissions/$admissionId/interviews');
    final List<dynamic> list =
        data is List ? data : (data is Map ? data['data'] as List<dynamic>? ?? data['interviews'] as List<dynamic>? ?? const [] : const []);
    return list
        .whereType<Map<String, dynamic>>()
        .map(AdmissionInterview.fromJson)
        .toList();
  }

  /// Paramétrage des admissions publiques (statut chargé via l'année).
  Future<AdmissionSettings?> admissionSettings(String academicYearId) async {
    final Map<String, dynamic>? data =
        await _get('/settings/academic-years/$academicYearId');
    if (data == null) return null;
    final Map<String, dynamic> node = data['year'] is Map<String, dynamic>
        ? data['year'] as Map<String, dynamic>
        : data;
    return AdmissionSettings.fromJson(node);
  }

  /// Vérifie si un PDF de liste de classe a déjà été généré.
  Future<bool> classListPdfExists(
      String classId, String academicYearId, String mode) async {
    final Map<String, dynamic>? data = await _get(
      '/students/class-list/$classId/pdf/exists',
      query: <String, dynamic>{
        'academicYearId': academicYearId,
        'mode': mode,
      },
    );
    return data?['exists'] == true;
  }

  // ─────────────────────────────────────────────────────────────────────────
  // ÉCRITURES — retourne null si succès, message d'erreur sinon
  // ─────────────────────────────────────────────────────────────────────────

  // ── CRUD élève (modal « Créer / Modifier » de la shell web) ──

  Future<String?> createStudent(Map<String, dynamic> body) =>
      _mutate(() => _dio.post<dynamic>('/students', data: body));

  Future<String?> updateStudent(String studentId, Map<String, dynamic> body) =>
      _mutate(() => _dio.put<dynamic>('/students/$studentId', data: body));

  Future<String?> archiveStudent(String studentId, String reason) =>
      _mutate(() => _dio.post<dynamic>('/students/$studentId/archive',
          data: <String, dynamic>{'reason': reason}));

  // ── Admissions : CRUD + workflow ──

  Future<String?> createAdmission(Map<String, dynamic> body) =>
      _mutate(() => _dio.post<dynamic>('/students/admissions', data: body));

  Future<String?> updateAdmission(String id, Map<String, dynamic> body) =>
      _mutate(() => _dio.put<dynamic>('/students/admissions/$id', data: body));

  Future<String?> deleteAdmission(String id) =>
      _mutate(() => _dio.delete<dynamic>('/students/admissions/$id'));

  Future<String?> submitAdmission(String id) =>
      _mutate(() => _dio.post<dynamic>('/students/admissions/$id/submit'));

  /// Décision acceptée/refusée — POST /decide (payload web exact).
  Future<String?> decideAdmission(String id, String decision, String comment) =>
      _mutate(() => _dio.post<dynamic>('/students/admissions/$id/decide',
          data: <String, dynamic>{'decision': decision, 'comment': comment}));

  Future<String?> acceptAdmission(String id, {String? comment}) =>
      _mutate(() => _dio.post<dynamic>('/students/admissions/$id/accept',
          data: <String, dynamic>{if (comment != null) 'comment': comment}));

  /// « Accepter et inscrire directement » — crée l'élève + l'inscription.
  Future<String?> acceptAndEnrollAdmission(String id, {String? comment}) =>
      _mutate(() => _dio.post<dynamic>(
          '/students/admissions/$id/accept-and-enroll',
          data: <String, dynamic>{if (comment != null) 'comment': comment}));

  Future<String?> waitlistAdmission(String id, String comment) =>
      _mutate(() => _dio.post<dynamic>('/students/admissions/$id/waitlist',
          data: <String, dynamic>{'comment': comment}));

  Future<String?> cancelAdmission(String id, String comment) =>
      _mutate(() => _dio.post<dynamic>('/students/admissions/$id/cancel',
          data: <String, dynamic>{'comment': comment}));

  Future<String?> convertAdmission(String id) =>
      _mutate(() => _dio.post<dynamic>('/students/admissions/$id/convert'));

  /// « Remettre en examen » — rollback du statut (PUT /:id { status }).
  Future<String?> rollbackAdmission(String id, String targetStatus) =>
      _mutate(() => _dio.put<dynamic>('/students/admissions/$id',
          data: <String, dynamic>{'status': targetStatus}));

  // ── Admissions : lots ──

  Future<String?> batchSubmitAdmissions(List<String> ids) =>
      _mutate(() => _dio.post<dynamic>('/students/admissions/batch/submit',
          data: <String, dynamic>{'admissionIds': ids}));

  Future<String?> batchAcceptAdmissions(List<String> ids, {String? comment}) =>
      _mutate(() => _dio.post<dynamic>('/students/admissions/batch/accept',
          data: <String, dynamic>{'admissionIds': ids, if (comment != null) 'comment': comment}));

  Future<String?> batchAcceptAndEnrollAdmissions(List<String> ids,
          {String? comment}) =>
      _mutate(() => _dio.post<dynamic>(
          '/students/admissions/batch/accept-and-enroll',
          data: <String, dynamic>{'admissionIds': ids, if (comment != null) 'comment': comment}));

  Future<String?> batchConvertAdmissions(List<String> ids) =>
      _mutate(() => _dio.post<dynamic>('/students/admissions/batch/convert',
          data: <String, dynamic>{'admissionIds': ids}));

  // ── Admissions : documents ──

  /// Ajout d'une pièce justificative — POST /students/admissions/:id/documents
  /// avec le fichier en data URL base64 (payload JSON identique au web :
  /// { documentType, fileName, fileDataUrl, mimeType, fileSize }).
  Future<String?> createAdmissionDocument({
    required String admissionId,
    required String documentType,
    required String fileName,
    required String fileDataUrl,
    required String mimeType,
    required int fileSize,
  }) =>
      _mutate(() => _dio.post<dynamic>(
          '/students/admissions/$admissionId/documents',
          data: <String, dynamic>{
            'documentType': documentType,
            'fileName': fileName,
            'fileDataUrl': fileDataUrl,
            'mimeType': mimeType,
            'fileSize': fileSize,
          }));

  Future<String?> validateAdmissionDocument(String documentId) =>
      _mutate(() => _dio.post<dynamic>(
          '/students/admissions/documents/$documentId/validate'));

  Future<String?> rejectAdmissionDocument(String documentId, String comment) =>
      _mutate(() => _dio.post<dynamic>(
          '/students/admissions/documents/$documentId/reject',
          data: <String, dynamic>{'comment': comment}));

  Future<String?> deleteAdmissionDocument(String documentId) =>
      _mutate(() => _dio
          .delete<dynamic>('/students/admissions/documents/$documentId'));

  // ── Admissions : entretiens / tests ──

  Future<String?> createAdmissionInterview(
          String admissionId, String type, String scheduledDate) =>
      _mutate(() => _dio.post<dynamic>(
          '/students/admissions/$admissionId/interviews',
          data: <String, dynamic>{
            'type': type,
            'scheduledDate': scheduledDate,
          }));

  Future<String?> completeAdmissionInterview(
          String interviewId, String result) =>
      _mutate(() => _dio.post<dynamic>(
          '/students/admissions/interviews/$interviewId/complete',
          data: <String, dynamic>{
            'result': result,
            'status': result,
          }));

  Future<String?> deleteAdmissionInterview(String interviewId) =>
      _mutate(() => _dio
          .delete<dynamic>('/students/admissions/interviews/$interviewId'));

  // ── Paramétrage admissions publiques ──

  Future<String?> saveAdmissionSettings(
      String academicYearId, AdmissionSettings settings) =>
      _mutate(() =>
          _dio.put<dynamic>('/settings/academic-years/$academicYearId',
              data: <String, dynamic>{
                'admissionEnabled': settings.admissionEnabled,
                'admissionOpenDate':
                    settings.admissionOpenDate.isEmpty
                        ? null
                        : settings.admissionOpenDate,
                'admissionCloseDate':
                    settings.admissionCloseDate.isEmpty
                        ? null
                        : settings.admissionCloseDate,
              }));

  // ── Mouvements (Sorties & Abandons) ──

  Future<String?> withdrawStudent({
    required String studentId,
    required String academicYearId,
    required String exitReason,
  }) =>
      _mutate(() => _dio.post<dynamic>('/students/withdraw',
          data: <String, dynamic>{
            'studentId': studentId,
            'academicYearId': academicYearId,
            'exitReason': exitReason,
          }));

  Future<String?> reintegrateStudent({
    required String studentId,
    required String academicYearId,
    String? schoolLevelId,
    String? classId,
  }) =>
      _mutate(() => _dio.post<dynamic>('/students/reintegrate',
          data: <String, dynamic>{
            'studentId': studentId,
            'academicYearId': academicYearId,
            if (schoolLevelId != null && schoolLevelId.isNotEmpty)
              'schoolLevelId': schoolLevelId,
            if (classId != null && classId.isNotEmpty) 'classId': classId,
          }));

  Future<String?> excludeStudent({
    required String studentId,
    required String academicYearId,
    required String reason,
  }) =>
      _mutate(() => _dio.post<dynamic>('/students/exclude',
          data: <String, dynamic>{
            'studentId': studentId,
            'academicYearId': academicYearId,
            'reason': reason,
          }));

  // ── Inscriptions ──

  /// Anti-doublon temps réel (GET /students/duplicate-check) — même
  /// barrière que le wizard web avant preRegister.
  Future<({bool strong, List<Map<String, dynamic>> duplicates})?>
      checkIdentityDuplicate({
    required String firstName,
    required String lastName,
    String? dateOfBirth,
    String? academicYearId,
  }) async {
    final Map<String, dynamic>? data = await _get(
      '/students/duplicate-check',
      query: <String, dynamic>{
        'firstName': firstName,
        'lastName': lastName,
        'dateOfBirth': dateOfBirth,
        'academicYearId': academicYearId,
      },
    );
    if (data == null) return null;
    return (
      strong: data['strong'] == true,
      duplicates: (data['duplicates'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList(),
    );
  }

  /// 1. Pré-inscription (wizard, étape finale — payload identique au web).
  /// ⭐ Standard national des noms : lastName → MAJUSCULES, firstName →
  ///    majuscule initiale, normalisés ICI (point d'entrée unique) pour
  ///    qu'aucune feuille ne puisse écrire un nom non conforme.
  Future<Map<String, dynamic>?> preRegister(Map<String, dynamic> body) async {
    try {
      final Map<String, dynamic> payload = Map<String, dynamic>.from(body);
      if (payload['firstName'] is String) {
        payload['firstName'] = helmFormatFirstName(payload['firstName'] as String);
      }
      if (payload['lastName'] is String) {
        payload['lastName'] = helmFormatLastName(payload['lastName'] as String);
      }
      final Response<dynamic> res = await _dio.post<dynamic>(
          '/students/pre-register',
          data: payload);
      final dynamic d = res.data;
      if (d is Map<String, dynamic>) {
        if (d['data'] is Map<String, dynamic>) {
          return d['data'] as Map<String, dynamic>;
        }
        return d;
      }
      return null;
    } on DioException catch (e) {
      throw Exception(_dioMessage(e));
    }
  }

  /// 2. Admission formelle (matricule + compte financier).
  /// ⭐ Noms normalisés ici aussi (l'admission copie l'identité dans l'élève).
  Future<Map<String, dynamic>?> admit(Map<String, dynamic> body) async {
    try {
      final Map<String, dynamic> payload = Map<String, dynamic>.from(body);
      if (payload['firstName'] is String) {
        payload['firstName'] = helmFormatFirstName(payload['firstName'] as String);
      }
      if (payload['lastName'] is String) {
        payload['lastName'] = helmFormatLastName(payload['lastName'] as String);
      }
      final Response<dynamic> res =
          await _dio.post<dynamic>('/students/admit', data: payload);
      final dynamic d = res.data;
      if (d is Map<String, dynamic>) {
        if (d['data'] is Map<String, dynamic>) {
          return d['data'] as Map<String, dynamic>;
        }
        return d;
      }
      return null;
    } on DioException catch (e) {
      throw Exception(_dioMessage(e));
    }
  }

  /// 3. Responsable légal — POST PLAT (CreateGuardianDto), comme le web.
  /// ⭐ Noms du responsable normalisés AVANT envoi.
  Future<String?> addGuardian(Map<String, dynamic> flatGuardian) =>
      _mutate(() => _dio.post<dynamic>('/students/${flatGuardian['studentId']}/guardians',
          data: <String, dynamic>{
            'firstName': flatGuardian['firstName'] == null
                ? null
                : helmFormatFirstName(flatGuardian['firstName']?.toString()),
            'lastName': flatGuardian['lastName'] == null
                ? null
                : helmFormatLastName(flatGuardian['lastName']?.toString()),
            'relationship': flatGuardian['relationship'] ?? 'GUARDIAN',
            if (flatGuardian['phone'] != null) 'phone': flatGuardian['phone'],
            if (flatGuardian['email'] != null) 'email': flatGuardian['email'],
            if (flatGuardian['address'] != null) 'address': flatGuardian['address'],
            'isPrimary': flatGuardian['isPrimary'] ?? false,
            if (flatGuardian['createAccount'] != null)
              'createAccount': flatGuardian['createAccount'],
            if (flatGuardian['sendCredentials'] != null)
              'sendCredentials': flatGuardian['sendCredentials'],
          }));

  Future<String?> reEnroll({
    required String studentId,
    required String academicYearId,
    required String schoolLevelId,
    required String classId,
  }) =>
      _mutate(() => _dio.post<dynamic>('/students/re-enroll',
          data: <String, dynamic>{
            'studentId': studentId,
            'academicYearId': academicYearId,
            'schoolLevelId': schoolLevelId,
            'classId': classId,
          }));

  Future<String?> updateEnrollmentType({
    required String studentId,
    required String academicYearId,
    required String enrollmentType,
  }) =>
      _mutate(() => _dio.post<dynamic>('/students/update-enrollment-type',
          data: <String, dynamic>{
            'studentId': studentId,
            'academicYearId': academicYearId,
            'enrollmentType': enrollmentType,
          }));

  Future<String?> batchUpdateStatus(List<String> studentIds, String status) =>
      _mutate(() => _dio.post<dynamic>('/students/batch-update-status',
          data: <String, dynamic>{'studentIds': studentIds, 'status': status}));

  Future<String?> batchPromote({
    required List<String> studentIds,
    required String fromAcademicYearId,
    required String toAcademicYearId,
    required String schoolLevelId,
    String? toClassId,
  }) =>
      _mutate(() => _dio.post<dynamic>('/students/batch-promote',
          data: <String, dynamic>{
            'studentIds': studentIds,
            'fromAcademicYearId': fromAcademicYearId,
            'toAcademicYearId': toAcademicYearId,
            'schoolLevelId': schoolLevelId,
            if (toClassId != null && toClassId.isNotEmpty)
              'toClassId': toClassId,
          }));

  Future<String?> deleteStudent(String studentId) =>
      _mutate(() => _dio.post<dynamic>('/students/delete-student',
          data: <String, dynamic>{'studentId': studentId}));

  /// ⭐ 2026-12-21 — alignement web : l'édition d'inscription passe aussi la
  ///    classe OFFICIELLE (AcademicClass) et le type NEW/REPEAT, tous deux
  ///    acceptés par POST /students/repair-enrollment (comme
  ///    EnrollmentsContent.tsx côté web).
  Future<String?> repairEnrollment({
    required String studentId,
    required String academicYearId,
    required String schoolLevelId,
    String? academicClassId,
    String? enrollmentType,
  }) =>
      _mutate(() => _dio.post<dynamic>('/students/repair-enrollment',
          data: <String, dynamic>{
            'studentId': studentId,
            'academicYearId': academicYearId,
            'schoolLevelId': schoolLevelId,
            if (academicClassId != null && academicClassId.isNotEmpty)
              'academicClassId': academicClassId,
            if (enrollmentType != null && enrollmentType.isNotEmpty)
              'enrollmentType': enrollmentType,
          }));

  /// ⭐ Wizard d'édition — responsables : update d'un guardian existant
  ///    (PUT /students/:sid/guardians/:gid) — miroir web apiFetch PUT.
  Future<String?> updateGuardian({
    required String studentId,
    required String guardianId,
    required Map<String, dynamic> body,
  }) =>
      _mutate(() => _dio.put<dynamic>('/students/$studentId/guardians/$guardianId',
          data: <String, dynamic>{
            if (body['firstName'] != null)
              'firstName': helmFormatFirstName(body['firstName']?.toString()),
            if (body['lastName'] != null)
              'lastName': helmFormatLastName(body['lastName']?.toString()),
            if (body['phone'] != null) 'phone': body['phone'],
            if (body['email'] != null) 'email': body['email'],
            if (body['address'] != null) 'address': body['address'],
          }));

  /// ⭐ Wizard d'édition — relation d'un responsable (relationship + isPrimary)
  ///    (PUT /students/:sid/guardians/relation/:studentGuardianId).
  Future<String?> updateGuardianRelation({
    required String studentId,
    required String studentGuardianId,
    required String relationship,
    required bool isPrimary,
  }) =>
      _mutate(() => _dio.put<dynamic>(
          '/students/$studentId/guardians/relation/$studentGuardianId',
          data: <String, dynamic>{
            'relationship': relationship,
            'isPrimary': isPrimary,
          }));

  /// ⭐ Wizard d'édition — suppression d'un responsable retiré de la liste
  ///    (DELETE /students/:sid/guardians/:studentGuardianId).
  Future<String?> deleteGuardian({
    required String studentId,
    required String studentGuardianId,
  }) =>
      _mutate(() => _dio
          .delete<dynamic>('/students/$studentId/guardians/$studentGuardianId'));

  Future<String?> generateMatricule(String studentId) => _mutate(
      () => _dio.post<dynamic>('/students/identifiers/$studentId/generate?countryCode=BJ'));

  Future<String?> generateBulkMatricules({
    required String academicYearId,
    required String schoolLevelId,
    String? status,
  }) =>
      _mutate(() => _dio.post<dynamic>(
          '/students/identifiers/generate-bulk?countryCode=BJ',
          data: <String, dynamic>{
            'academicYearId': academicYearId,
            'schoolLevelId': schoolLevelId,
            if (status != null && status.isNotEmpty) 'status': status,
          }));

  /// Génère et stocke le PDF de la liste d'une classe (mode physical/official).
  Future<String?> generateClassListPdf({
    required String classId,
    required String academicYearId,
    required String mode,
  }) =>
      _mutate(() => _dio.post<dynamic>(
          '/students/class-list/$classId/pdf/generate',
          data: <String, dynamic>{'academicYearId': academicYearId, 'mode': mode}));

  // ── Photo d'identité (wizard + fiche élève) ──

  /// Upload de la photo d'identité — POST /students/:id/upload-photo
  /// { photoDataUrl } — data URL base64, comme le web (student_photos).
  Future<String?> uploadPhoto(String studentId, String photoDataUrl) =>
      _mutate(() => _dio.post<dynamic>(
          '/students/$studentId/upload-photo',
          data: <String, dynamic>{'photoDataUrl': photoDataUrl},
          options: Options(sendTimeout: const Duration(seconds: 60),
              receiveTimeout: const Duration(seconds: 60))));

  /// Suppression de la photo — DELETE /students/:id/photo (idempotent).
  Future<String?> deletePhoto(String studentId) =>
      _mutate(() => _dio.delete<dynamic>('/students/$studentId/photo'));

  // ── Import Excel en masse (wizard Inscriptions — ImportElevesModal) ──

  /// GET /students/import/classes — classes configurées pour l'année,
  /// groupées par niveau côté écran (TemplateClassOption backend).
  Future<List<ImportClassOption>?> importClasses(String academicYearId) async {
    final dynamic data = await _getRaw('/students/import/classes',
        query: <String, dynamic>{'academicYearId': academicYearId});
    final List<dynamic> list =
        data is List ? data : (data is Map ? data['data'] as List<dynamic>? ?? const [] : const []);
    return list
        .whereType<Map<String, dynamic>>()
        .map(ImportClassOption.fromJson)
        .where((ImportClassOption c) => c.id.isNotEmpty)
        .toList();
  }

  /// GET /students/import/template — binaire .xlsx du template multi-feuilles
  /// (une feuille par classe sélectionnée), à partager/enregistrer.
  Future<Uint8List?> downloadImportTemplate({
    required String academicYearId,
    List<String> classIds = const <String>[],
  }) async {
    try {
      final Response<dynamic> res = await _dio.get<List<int>>(
        '/students/import/template',
        queryParameters: <String, dynamic>{
          'academicYearId': academicYearId,
          if (classIds.isNotEmpty) 'classIds': classIds,
        },
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 120),
        ),
      );
      final dynamic d = res.data;
      if (d is Uint8List) return d;
      if (d is List<int>) return Uint8List.fromList(d);
      return null;
    } catch (_) {
      return null;
    }
  }

  /// POST /students/import/preview — validation + rapprochement intelligent
  /// (anti-doublons : DOB → téléphone → nom). Timeout 60 s comme le web.
  Future<Object?> importPreview(String fileDataUrl, String academicYearId) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
        '/students/import/preview',
        data: <String, dynamic>{
          'fileDataUrl': fileDataUrl,
          'academicYearId': academicYearId,
        },
        options: Options(sendTimeout: const Duration(seconds: 90),
            receiveTimeout: const Duration(seconds: 60)),
      );
      return res.data;
    } on DioException catch (e) {
      throw Exception(_dioMessage(e));
    }
  }

  /// POST /students/import/run — création élèves + inscriptions + comptes
  /// financiers (3 min de timeout, comme le web).
  Future<Object?> importRun(String fileDataUrl, String academicYearId) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
        '/students/import/run',
        data: <String, dynamic>{
          'fileDataUrl': fileDataUrl,
          'academicYearId': academicYearId,
        },
        options: Options(sendTimeout: const Duration(seconds: 120),
            receiveTimeout: const Duration(seconds: 180)),
      );
      return res.data;
    } on DioException catch (e) {
      throw Exception(_dioMessage(e));
    }
  }

  /// Génération en masse — matricules + comptes financiers + admissions
  /// pour tous les élèves qui n'en ont pas (bouton « Zap » de la web).
  Future<String?> bulkSetup(String academicYearId) =>
      _mutate(() => _dio.post<dynamic>('/students/bulk-setup',
          data: <String, dynamic>{'academicYearId': academicYearId}));

  // ─────────────────────────────────────────────────────────────────────────
  // Bas niveau
  // ─────────────────────────────────────────────────────────────────────────

  Future<dynamic> _getRaw(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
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

  Future<Map<String, dynamic>?> _get(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    final dynamic data = await _getRaw(path, query: query);
    return data is Map<String, dynamic> ? data : null;
  }

  /// Exécute une mutation ; renvoie `null` si succès, le message backend sinon.
  Future<String?> _mutate(Future<Response<dynamic>> Function() call) async {
    try {
      await call();
      return null;
    } on DioException catch (e) {
      return _dioMessage(e);
    } catch (e) {
      return e.toString();
    }
  }

  String _dioMessage(DioException e) {
    final dynamic d = e.response?.data;
    if (d is Map<String, dynamic>) {
      final dynamic msg = d['message'] ?? d['error'];
      if (msg is String && msg.isNotEmpty) return msg;
      if (msg is List && msg.isNotEmpty) return msg.join(' · ');
    }
    if (d is String && d.isNotEmpty && d.length < 400) return d;
    return switch (e.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout =>
        'Délai dépassé — vérifiez la connexion réseau',
      DioExceptionType.connectionError =>
        'Connexion impossible au serveur',
      _ => 'Erreur ${e.response?.statusCode ?? 'réseau'}',
    };
  }

  Map<String, dynamic> _clean(Map<String, dynamic> query) {
    final Map<String, dynamic> out = <String, dynamic>{};
    query.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }
}
