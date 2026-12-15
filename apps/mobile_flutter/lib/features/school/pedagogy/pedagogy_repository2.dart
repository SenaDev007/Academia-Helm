import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'pedagogy_models2.dart';
import 'pedagogy_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// API d'écriture du module Pédagogie — mêmes endpoints NestJS que le web.
// GET silencieux (liste vide) ; les écritures lèvent une Exception(message)
// pour affichage toast (pattern finance_tab_overrides.dart).
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyApi2 {
  PedagogyApi2(this._dio);

  final Dio _dio;

  // ─────────────────────────────────────────────────────────────────────────
  // Helpers
  // ─────────────────────────────────────────────────────────────────────────
  Future<dynamic> _get(String path, Map<String, dynamic> query) async {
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


  /// _get avec cast Map — pour les méthodes déclarées Future<Map<String, dynamic>?>
  /// ⭐ 2026-12-14 — DÉFENSIF : l'ancien `as Map<String, dynamic>?` levait un
  ///    TypeError quand l'API renvoie un TABLEAU NU (ex. GET
  ///    /pedagogy-space/attendance/:classId — parité web service.ts:711-736).
  ///    Ce TypeError remontait jusqu'aux catch des vues → toast rouge
  ///    « type 'List' is not a subtype… » dès l'ouverture du module.
  ///    Un tableau (ou toute autre forme non-Map) renvoie désormais null.
  Future<Map<String, dynamic>?> _getMap(String path, Map<String, dynamic> query) async {
    final dynamic d = await _get(path, query);
    if (d is Map<String, dynamic>) return d;
    return null;
  }

  List<Map<String, dynamic>> _mapList(dynamic data) {
    if (data is List) {
      return data.whereType<Map<String, dynamic>>().toList();
    }
    if (data is Map<String, dynamic>) {
      final dynamic d = data['data'];
      if (d is List) return d.whereType<Map<String, dynamic>>().toList();
    }
    return const <Map<String, dynamic>>[];
  }

  Map<String, dynamic> _clean(Map<String, dynamic> query) {
    final Map<String, dynamic> out = <String, dynamic>{};
    query.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }

  Future<Map<String, dynamic>?> _post(String path, Map<String, dynamic> body,
      {Map<String, dynamic> query = const <String, dynamic>{}}) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
        path,
        data: body,
        queryParameters: _clean(query),
        options: Options(sendTimeout: const Duration(seconds: 60), receiveTimeout: const Duration(seconds: 90)),
      );
      final dynamic d = res.data;
      if (d is Map<String, dynamic>) return d;
      return null;
    } on DioException catch (e) {
      throw Exception(_dioMessage(e));
    }
  }

  Future<Map<String, dynamic>?> _put(String path, Map<String, dynamic> body,
      {Map<String, dynamic> query = const <String, dynamic>{}}) async {
    try {
      final Response<dynamic> res = await _dio.put<dynamic>(
        path,
        data: body,
        queryParameters: _clean(query),
        options: Options(sendTimeout: const Duration(seconds: 60), receiveTimeout: const Duration(seconds: 90)),
      );
      final dynamic d = res.data;
      if (d is Map<String, dynamic>) return d;
      return null;
    } on DioException catch (e) {
      throw Exception(_dioMessage(e));
    }
  }

  Future<void> _delete(String path) async {
    try {
      await _dio.delete<dynamic>(path);
    } on DioException catch (e) {
      throw Exception(_dioMessage(e));
    }
  }

  Future<Uint8List?> _pdf(String path, {Map<String, dynamic> query = const <String, dynamic>{}}) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(
        path,
        queryParameters: _clean(query),
        options: Options(responseType: ResponseType.bytes),
      );
      final dynamic d = res.data;
      if (d is Uint8List) return d;
      if (d is List<int>) return Uint8List.fromList(d);
      return null;
    } catch (_) {
      return null;
    }
  }

  String _dioMessage(DioException e) {
    final dynamic d = e.response?.data;
    if (d is Map) return '${d['message'] ?? d['error'] ?? e.message}';
    return e.message ?? 'Erreur réseau';
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Référentiels
  // ─────────────────────────────────────────────────────────────────────────
  Future<List<PedaSchoolLevel>> schoolLevels() async {
    final List<Map<String, dynamic>> rows =
        _mapList(await _get('/school-levels', const <String, dynamic>{}));
    return rows.map(PedaSchoolLevel.fromJson).toList();
  }

  /// ⭐ 2026-12-14 — Structure pédagogique (GET /settings/education/structure)
  ///    — miroir du BFF web `/api/school-levels` qui enrichit chaque niveau
  ///    education_structure avec le schoolLevelId (UUID school_levels).
  ///    DEUX espaces d'UUID coexistent :
  ///      • education_structure.id → /timetable-engine/config (GET/PUT/duplicate) ;
  ///      • school_levels.id       → FK timetables.schoolLevelId, subjects,
  ///        sections… Le web utilise configLevelId (education) POUR LA CONFIG
  ///        et localLevelId (school_levels) POUR LES EDT — le mobile utilisait
  ///        un seul UUID (school_levels) pour tout → config « Niveau scolaire
  ///        introuvable » et mélanges inter-niveaux.
  ///    Retour : lignes brutes {id, name (MATERNELLE/…), isEnabled}.
  Future<List<Map<String, dynamic>>> educationStructureLevels() async {
    final dynamic d =
        await _get('/settings/education/structure', const <String, dynamic>{});
    if (d is Map<String, dynamic> && d['levels'] is List) {
      return (d['levels'] as List).whereType<Map<String, dynamic>>().toList();
    }
    return const <Map<String, dynamic>>[];
  }

  /// Corps enseignant brut (GET /teachers).
  Future<List<PedaTeacher>> teachersRaw() async {
    final List<Map<String, dynamic>> rows =
        _mapList(await _get('/teachers', const <String, dynamic>{}));
    return rows.map(PedaTeacher.fromJson).toList();
  }

  Future<List<PedaSection>> sections(String yearId) async {
    final List<Map<String, dynamic>> rows = _mapList(await _get(
        '/pedagogy/academic-structure/sections',
        <String, dynamic>{'academicYearId': yearId}));
    return rows.map(PedaSection.fromJson).toList();
  }

  Future<List<PedaTeachAssign>> teacherClassAssignments(String yearId, {String? teacherId}) async {
    final List<Map<String, dynamic>> rows = _mapList(await _get(
        '/pedagogy/teacher-class-assignments',
        <String, dynamic>{'academicYearId': yearId, 'teacherId': teacherId}));
    return rows.map(PedaTeachAssign.fromJson).toList();
  }

  /// Catégorie de niveau d'un enseignant (Maternelle/Primaire ?).
  static bool isMatPriLevel(String? code, String? name) {
    final String s = '${code ?? ''} ${name ?? ''}'.toUpperCase();
    return s.contains('MATERN') || s.contains('PRIMA');
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Matières (subjects CRUD)
  // ─────────────────────────────────────────────────────────────────────────
  Future<Map<String, dynamic>?> createSubject(Map<String, dynamic> body) =>
      _post('/subjects', body);

  Future<Map<String, dynamic>?> updateSubject(String id, Map<String, dynamic> body) =>
      _put('/subjects/$id', body);

  Future<void> deleteSubject(String id) => _delete('/subjects/$id');

  // ── Lien matière↔classe (class-subjects) ──
  Future<Map<String, dynamic>?> createClassSubject(Map<String, dynamic> body) =>
      _post('/pedagogy/class-subjects', body);

  Future<Map<String, dynamic>?> bulkClassSubjects(Map<String, dynamic> body) =>
      _post('/pedagogy/class-subjects/bulk', body);

  Future<Map<String, dynamic>?> updateClassSubject(String id, Map<String, dynamic> body) =>
      _put('/pedagogy/class-subjects/$id', body);

  Future<void> deleteClassSubject(String id) => _delete('/pedagogy/class-subjects/$id');

  /// Version enrichie des liens (avec subject + assignments imbriqués).
  Future<List<PedaLinkFull>> classSubjectsFull(String yearId) async {
    final List<Map<String, dynamic>> rows = _mapList(await _get(
        '/pedagogy/class-subjects', <String, dynamic>{'academicYearId': yearId}));
    return rows.map(PedaLinkFull.fromJson).toList();
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Enseignants & profils académiques
  // ─────────────────────────────────────────────────────────────────────────
  Future<Map<String, dynamic>?> createTeacher(Map<String, dynamic> body) =>
      _post('/teachers', body);

  Future<Map<String, dynamic>?> updateTeacher(String id, Map<String, dynamic> body) =>
      _put('/teachers/$id', body);

  Future<List<PedaProfileFull>> teacherProfilesFull(String yearId) async {
    final List<Map<String, dynamic>> rows = _mapList(await _get(
        '/pedagogy/teacher-profiles', <String, dynamic>{'academicYearId': yearId}));
    return rows.map(PedaProfileFull.fromJson).toList();
  }

  Future<Map<String, dynamic>?> createTeacherProfile(Map<String, dynamic> body) =>
      _post('/pedagogy/teacher-profiles', body);

  Future<Map<String, dynamic>?> updateTeacherProfile(String id, Map<String, dynamic> body) =>
      _put('/pedagogy/teacher-profiles/$id', body);

  Future<Map<String, dynamic>?> addQualification(String profileId, Map<String, dynamic> body) =>
      _post('/pedagogy/teacher-profiles/$profileId/qualifications', body);

  Future<void> deleteQualification(String profileId, String subjectId) =>
      _delete('/pedagogy/teacher-profiles/$profileId/qualifications/$subjectId');

  Future<Map<String, dynamic>?> addLevelAuth(String profileId, Map<String, dynamic> body) =>
      _post('/pedagogy/teacher-profiles/$profileId/level-authorizations', body);

  Future<void> deleteLevelAuth(String profileId, String levelId) =>
      _delete('/pedagogy/teacher-profiles/$profileId/level-authorizations/$levelId');

  Future<Map<String, dynamic>?> addAvailability(String profileId, Map<String, dynamic> body) =>
      _post('/pedagogy/teacher-profiles/$profileId/availabilities', body);

  Future<Map<String, dynamic>?> updateAvailability(String availabilityId, Map<String, dynamic> body) =>
      _put('/pedagogy/teacher-profiles/availabilities/$availabilityId', body);

  Future<void> deleteAvailability(String availabilityId) =>
      _delete('/pedagogy/teacher-profiles/availabilities/$availabilityId');

  // ── Notifications enseignants ──
  Future<Map<String, dynamic>?> notifyTeacherIndividual(String teacherId, String yearId) =>
      _post('/pedagogy/teacher-notifications/individual',
          <String, dynamic>{'teacherId': teacherId, 'academicYearId': yearId});

  Future<Map<String, dynamic>?> notifyTeachersBatch(List<String> teacherIds, String yearId) =>
      _post('/pedagogy/teacher-notifications/batch',
          <String, dynamic>{'teacherIds': teacherIds, 'academicYearId': yearId});

  /// Récap PDF d'un enseignant (nom fichier depuis Content-Disposition).
  Future<Uint8List?> teacherRecapPdf(String teacherId, String yearId) =>
      _pdf('/pedagogy/teacher-notifications/pdf/$teacherId',
          query: <String, dynamic>{'academicYearId': yearId});

  // ─────────────────────────────────────────────────────────────────────────
  // Multigrade
  // ─────────────────────────────────────────────────────────────────────────
  Future<List<PedaMultigrade>> multigrade(String yearId) async {
    final List<Map<String, dynamic>> rows = _mapList(await _get(
        '/multigrade', <String, dynamic>{'academicYearId': yearId}));
    return rows.map(PedaMultigrade.fromJson).toList();
  }

  Future<Map<String, dynamic>?> createMultigrade(Map<String, dynamic> body) =>
      _post('/multigrade', body);

  Future<Map<String, dynamic>?> updateMultigrade(String id, Map<String, dynamic> body) =>
      _put('/multigrade/$id', body);

  Future<void> deleteMultigrade(String id) => _delete('/multigrade/$id');

  // ─────────────────────────────────────────────────────────────────────────
  // Sections & affectations (titulaire / spécialiste / prof principal)
  // ─────────────────────────────────────────────────────────────────────────
  Future<Map<String, dynamic>?> updateSection(String id, Map<String, dynamic> body) =>
      _put('/pedagogy/academic-structure/sections/$id', body);

  Future<Map<String, dynamic>?> createTeachAssignment(Map<String, dynamic> body) =>
      _post('/pedagogy/teacher-class-assignments', body);

  Future<void> deleteTeachAssignment(String id) =>
      _delete('/pedagogy/teacher-class-assignments/$id');

  // ─────────────────────────────────────────────────────────────────────────
  // Emploi du temps — configuration + éditeur
  // ─────────────────────────────────────────────────────────────────────────
  Future<Map<String, dynamic>?> timetableConfig(String schoolLevelId, String yearId) =>
      _getMap('/timetable-engine/config',
          <String, dynamic>{'schoolLevelId': schoolLevelId, 'academicYearId': yearId});

  Future<Map<String, dynamic>?> saveTimetableConfig(Map<String, dynamic> body) =>
      _put('/timetable-engine/config', body);

  Future<Map<String, dynamic>?> duplicateTimetableConfig(Map<String, dynamic> body) =>
      _post('/timetable-engine/config/duplicate', body);

  Future<Map<String, dynamic>?> createTimetable(Map<String, dynamic> body) =>
      _post('/timetables', body);

  Future<Map<String, dynamic>?> renameTimetable(String id, String name) =>
      _put('/timetables/$id', <String, dynamic>{'name': name});

  Future<void> deleteTimetable(String id) => _delete('/timetables/$id');

  /// Détail d'un EDT (entries avec subject/class imbriqués).
  Future<Map<String, dynamic>?> timetableDetail(String id) =>
      _getMap('/timetables/$id', const <String, dynamic>{});

  /// POST /timetables/:id/entries — le timetableId est dans l'URL (web).
  Future<Map<String, dynamic>?> createTimetableEntry(
      String timetableId, Map<String, dynamic> body) =>
      _post('/timetables/$timetableId/entries', body);

  Future<Map<String, dynamic>?> updateTimetableEntry(String id, Map<String, dynamic> body) =>
      _put('/timetables/entries/$id', body);

  Future<void> deleteTimetableEntry(String id) => _delete('/timetables/entries/$id');

  Future<Uint8List?> timetablePdf(String id, List<String> classIds) =>
      _pdf('/timetables/$id/export-pdf',
          query: <String, dynamic>{'classIds': classIds.join(',')});

  // ─────────────────────────────────────────────────────────────────────────
  // Planification annuelle
  // ─────────────────────────────────────────────────────────────────────────
  Future<Map<String, dynamic>?> seedAnnualPlans(Map<String, dynamic> body) =>
      _post('/pedagogy/annual-plans/seed', body);

  Future<Map<String, dynamic>?> updateAnnualPlan(String id, Map<String, dynamic> body) =>
      _put('/pedagogy/annual-plans/$id', body);

  Future<Uint8List?> annualPlansPdf(String yearId, String classLevel) =>
      _pdf('/pedagogy/annual-plans/export-pdf',
          query: <String, dynamic>{'academicYearId': yearId, 'classLevel': classLevel});

  // ─────────────────────────────────────────────────────────────────────────
  // Matériel pédagogique — inventaire, mouvements, distributions, retours
  // ─────────────────────────────────────────────────────────────────────────
  Future<Map<String, dynamic>?> createMaterial(Map<String, dynamic> body) =>
      _post('/pedagogy/pedagogical-materials', body);

  Future<Map<String, dynamic>?> updateMaterial(String id, Map<String, dynamic> body) =>
      _put('/pedagogy/pedagogical-materials/$id', body);

  Future<void> deleteMaterial(String id) =>
      _delete('/pedagogy/pedagogical-materials/$id');

  Future<Map<String, dynamic>?> addMaterialMovement(Map<String, dynamic> body) =>
      _post('/pedagogy/material-movements', body);

  Future<List<PedaTeachersByLevel>> teachersByLevel(String yearId) async {
    final List<Map<String, dynamic>> rows = _mapList(await _get(
        '/pedagogy/material-returns/teachers-by-level',
        <String, dynamic>{'academicYearId': yearId}));
    return rows.map(PedaTeachersByLevel.fromJson).toList();
  }

  Future<List<PedaMaterialAssign>> teacherMaterialAssignments(String yearId) async {
    final List<Map<String, dynamic>> rows = _mapList(await _get(
        '/pedagogy/teacher-material-assignments',
        <String, dynamic>{'academicYearId': yearId, 'page': 1, 'limit': 100}));
    return rows.map(PedaMaterialAssign.fromJson).toList();
  }

  Future<Map<String, dynamic>?> distributeMaterial(Map<String, dynamic> body) =>
      _post('/pedagogy/teacher-material-assignments', body);

  /// Retours en attente (soumissions enseignants à valider).
  Future<List<PedaMaterialAssign>> materialReturnsPending(String yearId) async {
    final List<Map<String, dynamic>> rows = _mapList(await _get(
        '/pedagogy/material-returns/pending',
        <String, dynamic>{'academicYearId': yearId}));
    return rows.map(PedaMaterialAssign.fromJson).toList();
  }

  Future<Map<String, dynamic>?> validateMaterialReturn(String id, Map<String, dynamic> body) =>
      _post('/pedagogy/material-returns/$id/validate', body);

  Future<Map<String, dynamic>?> rejectMaterialReturn(String id, Map<String, dynamic> body) =>
      _post('/pedagogy/material-returns/$id/reject', body);

  Future<Map<String, dynamic>?> returnComparison(String yearId, {String? schoolLevelId}) async {
    final dynamic d = await _getMap('/pedagogy/material-returns/return-comparison',
        <String, dynamic>{'academicYearId': yearId, 'schoolLevelId': schoolLevelId});
    if (d is Map<String, dynamic>) return d;
    return null;
  }

  Future<List<PedaMaterialAssign>> materialReturnsHistory(String yearId,
      {String? teacherId, String? classId}) async {
    final List<Map<String, dynamic>> rows = _mapList(await _get(
        '/pedagogy/material-returns/history',
        <String, dynamic>{'academicYearId': yearId, 'teacherId': teacherId, 'classId': classId}));
    return rows.map(PedaMaterialAssign.fromJson).toList();
  }

  /// Vue enseignant : mes matériels distribués.
  Future<Map<String, dynamic>?> myMaterialAssignments(String userId, String yearId) =>
      _getMap('/pedagogy/material-returns/my-assignments',
          <String, dynamic>{'userId': userId, 'academicYearId': yearId});

  /// PATCH — méthode exacte du web (déclaration de retour enseignant).
  Future<Map<String, dynamic>?> patchMaterialReturn(String id, Map<String, dynamic> body) =>
      _patch('/pedagogy/material-returns/$id/return', body);

  Future<Map<String, dynamic>?> signMaterialReceipt(String id, Map<String, dynamic> body) =>
      _post('/pedagogy/material-returns/$id/sign-receipt', body);

  Future<Map<String, dynamic>?> submitMaterialReturns(Map<String, dynamic> body) =>
      _post('/pedagogy/material-returns/submit', body);

  // ─────────────────────────────────────────────────────────────────────────
  // Espace Pédagogie — appel, registres, cahiers, fiches, devoirs
  // ─────────────────────────────────────────────────────────────────────────
  /// ⭐ 2026-12-14 — PARITÉ WEB (service.ts:711-736) : GET
  ///    /pedagogy-space/attendance/:classId renvoie un TABLEAU NU d'élèves
  ///    (studentId, firstName, lastName, status, morningStatus, …) — pas un
  ///    Map. Retour typé dynamic pour que l'appelant gère List OU Map.
  Future<dynamic> attendanceFor(String classId, String date) =>
      _get('/pedagogy-space/attendance/$classId', <String, dynamic>{'date': date});

  Future<Map<String, dynamic>?> saveAttendance(Map<String, dynamic> body) =>
      _post('/pedagogy-space/attendance', body);

  /// Liste brute des élèves d'une classe (même famille d'API que attendanceFor
  /// — tableau nu possible).
  Future<dynamic> attendanceStudents(String classId) =>
      _get('/pedagogy-space/attendance-students/$classId', const <String, dynamic>{});

  Future<Map<String, dynamic>?> getOrCreateRegister(Map<String, dynamic> body) =>
      _post('/pedagogy-space/attendance-registers', body);

  Future<Map<String, dynamic>?> updateRegister(String id, Map<String, dynamic> body) =>
      _put('/pedagogy-space/attendance-registers/$id', body);

  Future<Map<String, dynamic>?> getOrCreateMonthlyEvaluation(Map<String, dynamic> body) =>
      _post('/pedagogy-space/monthly-evaluations', body);

  Future<Map<String, dynamic>?> monthlySummaries(String yearId, String classId) =>
      _getMap('/pedagogy-space/monthly-summaries',
          <String, dynamic>{'academicYearId': yearId, 'classId': classId});

  Future<Map<String, dynamic>?> refreshMonthlySummaries(Map<String, dynamic> body) =>
      _post('/pedagogy-space/monthly-summaries/refresh', body);

  Future<Map<String, dynamic>?> saveMonthlyObservations(Map<String, dynamic> body) =>
      _put('/pedagogy-space/monthly-summaries/observations', body);

  Future<Map<String, dynamic>?> submitUnified(Map<String, dynamic> body) =>
      _post('/pedagogy-space/submit-unified', body);

  Future<Map<String, dynamic>?> notifyDirector(Map<String, dynamic> body) =>
      _post('/pedagogy-space/notify-director', body);

  Future<Map<String, dynamic>?> classOfficialSeals(String classId) =>
      _getMap('/pedagogy-space/class-official-seals', <String, dynamic>{'classId': classId});

  Future<Map<String, dynamic>?> teacherSignature(String userId) =>
      _getMap('/pedagogy-space/teacher-signature', <String, dynamic>{'userId': userId});

  Future<Map<String, dynamic>?> saveTeacherSignature(Map<String, dynamic> body) =>
      _post('/pedagogy-space/teacher-signature', body);

  Future<void> deleteTeacherSignature(String userId) =>
      _delete('/pedagogy-space/teacher-signature?userId=$userId');

  /// Évaluations institutionnelles en saisie/validation (GradingSheet).
  Future<List<Map<String, dynamic>>> institutionalEvaluations(
      String yearId, String classId) async {
    return _mapList(await _get('/institutional-exams/evaluations',
        <String, dynamic>{'academicYearId': yearId, 'classId': classId,
          'status': 'OPEN_FOR_GRADING,SUBMITTED,VALIDATED,LOCKED'}));
  }

  Future<Map<String, dynamic>?> evaluationGrades(String evaluationId) =>
      _getMap('/institutional-exams/grades/evaluation/$evaluationId', const <String, dynamic>{});

  Future<Map<String, dynamic>?> submitEvaluation(String evaluationId) =>
      _patch('/institutional-exams/evaluations/$evaluationId/submit', const <String, dynamic>{});

  Future<Map<String, dynamic>?> _patch(String path, Map<String, dynamic> body) async {
    try {
      final Response<dynamic> res = await _dio.patch<dynamic>(path, data: body);
      final dynamic d = res.data;
      if (d is Map<String, dynamic>) return d;
      return null;
    } on DioException catch (e) {
      throw Exception(_dioMessage(e));
    }
  }

  // ── Planification mensuelle ──
  // ⭐ 2026-12-14 (parité piste anglophone web) — `documentType` optionnel
  //    sur TOUT le cycle : SCHEME_OF_WORK (Scheme of Work EN, month = terme
  //    « First Term ») / WEEKLY_RECORD (Weekly Record EN) / null = FR.
  Future<Map<String, dynamic>?> monthlyPlan(
      String yearId, String classLevel, String month, String? teacherId,
      {String? documentType}) =>
      _getMap('/pedagogy/monthly-plans',
          <String, dynamic>{'academicYearId': yearId, 'classLevel': classLevel,
            'month': month, 'teacherId': teacherId,
            if (documentType != null && documentType.isNotEmpty)
              'documentType': documentType});

  Future<Map<String, dynamic>?> autoProposeMonthlyPlan(Map<String, dynamic> body) =>
      _post('/pedagogy/monthly-plans/auto-propose', body);

  Future<Map<String, dynamic>?> saveMonthlyPlan(Map<String, dynamic> body) =>
      _post('/pedagogy/monthly-plans/save', body);

  Future<Map<String, dynamic>?> updateMonthlyPlanCell(String cellId, String content) =>
      _put('/pedagogy/monthly-plans/$cellId', <String, dynamic>{'content': content});

  Future<Map<String, dynamic>?> submitMonthlyPlan(Map<String, dynamic> body,
      {required String yearId, required String classLevel, required String month, String? teacherId,
      String? documentType}) =>
      _post('/pedagogy/monthly-plans/submit',
          body,
          query: <String, dynamic>{'academicYearId': yearId, 'classLevel': classLevel,
            'month': month, 'teacherId': teacherId,
            if (documentType != null && documentType.isNotEmpty)
              'documentType': documentType});

  Future<Map<String, dynamic>?> validateMonthlyPlan(
      {required String action, String? directorSignature, String? directorObservation,
      required String yearId, required String classLevel, required String month, String? teacherId}) =>
      _post('/pedagogy/monthly-plans/validate',
          <String, dynamic>{
            'action': action,
            if (directorSignature != null) 'directorSignature': directorSignature,
            if (directorObservation != null) 'directorObservation': directorObservation,
          },
          query: <String, dynamic>{'academicYearId': yearId, 'classLevel': classLevel,
            'month': month, 'teacherId': teacherId});

  /// ⭐ documentType (parité web EN) — DirectorPedagogyControlEN filtre les
  ///    planifications par type : SCHEME_OF_WORK (Scheme of Work) /
  ///    WEEKLY_RECORD (Weekly Record) ; null = sans filtre (comportement FR).
  Future<List<PedaMonthlyPlanPending>> pendingMonthlyPlans(String yearId, String status,
      {String? documentType}) async {
    final List<Map<String, dynamic>> rows = _mapList(await _get(
        '/pedagogy/monthly-plans/pending',
        <String, dynamic>{'academicYearId': yearId, 'status': status,
          if (documentType != null && documentType.isNotEmpty)
            'documentType': documentType}));
    return rows.map(PedaMonthlyPlanPending.fromJson).toList();
  }

  Future<Uint8List?> monthlyPlanPdf(String yearId, String classLevel, String month, String? teacherId,
      {String? documentType}) =>
      _pdf('/pedagogy/monthly-plans/export-pdf',
          query: <String, dynamic>{'academicYearId': yearId, 'classLevel': classLevel,
            'month': month, 'teacherId': teacherId,
            if (documentType != null && documentType.isNotEmpty)
              'documentType': documentType});

  // ── Cahier journal ──
  Future<Map<String, dynamic>?> getOrCreateCahierJournal(Map<String, dynamic> body) =>
      _post('/pedagogy-space/cahier-journal', body);

  Future<Map<String, dynamic>?> updateCahierJournal(String id, Map<String, dynamic> body,
      {bool autosave = false}) =>
      _put('/pedagogy-space/cahier-journal/$id',
          body,
          query: <String, dynamic>{'source': autosave ? 'autosave' : 'manual'});

  Future<Map<String, dynamic>?> cahierJournalFiches(String journalId) =>
      _getMap('/pedagogy-space/cahier-journal/$journalId/fiches', const <String, dynamic>{});

  Future<Map<String, dynamic>?> cahierJournalTasks(String journalId) =>
      _getMap('/pedagogy-space/cahier-journal/$journalId/tasks', const <String, dynamic>{});

  Future<Map<String, dynamic>?> submitCahierJournalWithFiches(String journalId, List<String> dayRange) =>
      _post('/pedagogy-space/cahier-journal/$journalId/submit-with-fiches',
          <String, dynamic>{'dayRange': dayRange});

  Future<Map<String, dynamic>?> createHomework(Map<String, dynamic> body) =>
      _post('/pedagogy-space/homeworks', body);

  Future<Map<String, dynamic>?> directorUpdateCahierJournal(String id, Map<String, dynamic> body) =>
      _put('/pedagogy-space/cahier-journal/$id/director-update', body);

  Future<Map<String, dynamic>?> sendCahierToTeacher(String id) =>
      _post('/pedagogy-space/cahier-journal/$id/send-to-teacher', const <String, dynamic>{});

  /// Matières disponibles d'une classe (grille du cahier journal).
  Future<List<Map<String, dynamic>>> availableSubjects(
      String yearId, String classId, String? teacherId) async {
    return _mapList(await _get('/pedagogy-space/subjects/available',
        <String, dynamic>{'academicYearId': yearId, 'classId': classId, 'teacherId': teacherId}));
  }

  // ── Fiches pédagogiques ──
  Future<List<Map<String, dynamic>>> fiches(String yearId, String? classId, String? sheetType,
      {String? teacherId}) async {
    return _mapList(await _get('/pedagogy-space/fiches',
        <String, dynamic>{'academicYearId': yearId, 'classId': classId,
          'sheetType': sheetType, 'teacherId': teacherId}));
  }

  Future<Map<String, dynamic>?> ficheDetail(String id) =>
      _getMap('/pedagogy-space/fiches/$id', const <String, dynamic>{});

  Future<Map<String, dynamic>?> createFiche(Map<String, dynamic> body) =>
      _post('/pedagogy-space/fiches', body);

  Future<Map<String, dynamic>?> updateFiche(String id, Map<String, dynamic> body) =>
      _put('/pedagogy-space/fiches/$id', body);

  Future<void> deleteFiche(String id) => _delete('/pedagogy-space/fiches/$id');

  Future<Map<String, dynamic>?> submitFiche(String id) =>
      _post('/pedagogy-space/fiches/$id/submit', const <String, dynamic>{});

  Future<Uint8List?> fichePdf(String id) => _pdf('/pedagogy-space/fiches/$id/export-pdf');

  Future<List<Map<String, dynamic>>> fichesPreviousYears(
      String currentYearId, String classId) async {
    return _mapList(await _get('/pedagogy-space/fiches/previous-years',
        <String, dynamic>{'currentAcademicYearId': currentYearId, 'classId': classId}));
  }

  Future<Map<String, dynamic>?> duplicateFicheToYear(String sourceId, Map<String, dynamic> body) =>
      _post('/pedagogy-space/fiches/$sourceId/duplicate-to-year', body);

  // ── Cahier de texte (secondaire) ──
  Future<List<PedaCahierTexte>> cahierTextes(String yearId, String? teacherId, String? classId) async {
    final List<Map<String, dynamic>> rows = _mapList(await _get(
        '/pedagogy-space/cahier-textes',
        <String, dynamic>{'academicYearId': yearId, 'teacherId': teacherId, 'classId': classId}));
    return rows.map(PedaCahierTexte.fromJson).toList();
  }

  Future<Map<String, dynamic>?> createCahierTexte(Map<String, dynamic> body) =>
      _post('/pedagogy-space/cahier-textes', body);

  Future<Map<String, dynamic>?> updateCahierTexte(String id, Map<String, dynamic> body) =>
      _put('/pedagogy-space/cahier-textes/$id', body);

  Future<void> deleteCahierTexte(String id) => _delete('/pedagogy-space/cahier-textes/$id');

  Future<List<Map<String, dynamic>>> cahierTextesCatalogue(String yearId,
      {String? teacherId, String? classId, String? trimester, String? month}) async {
    return _mapList(await _get('/pedagogy-space/cahier-textes-catalogue',
        <String, dynamic>{'academicYearId': yearId, 'teacherId': teacherId,
          'classId': classId, 'trimester': trimester, 'month': month}));
  }

  // ── Semainiers ──
  /// Tableau de bord direction (mêmes chiffres que le web) —
  /// GET /pedagogy-space/director/pedagogy-dashboard.
  Future<Map<String, dynamic>?> directorPedagogyDashboard(String yearId) =>
      _getMap('/pedagogy-space/director/pedagogy-dashboard',
          <String, dynamic>{'academicYearId': yearId});

  Future<List<PedaSeminarConfig>> seminarConfigs(String yearId) async {
    final List<Map<String, dynamic>> rows = _mapList(await _get(
        '/pedagogy-space/seminar-config', <String, dynamic>{'academicYearId': yearId}));
    return rows.map(PedaSeminarConfig.fromJson).toList();
  }

  Future<Map<String, dynamic>?> autoGenerateSeminarConfigs(String yearId, String tenantId) =>
      _post('/pedagogy-space/seminar-config/auto-generate',
          <String, dynamic>{'academicYearId': yearId, 'tenantId': tenantId});

  Future<Map<String, dynamic>?> createSeminarConfigManual(Map<String, dynamic> body) =>
      _post('/pedagogy-space/seminar-config/manual', body);

  Future<void> deleteSeminarConfig(String id) =>
      _delete('/pedagogy-space/seminar-config/$id');

  Future<Map<String, dynamic>?> updateSeminarConfig(String id, Map<String, dynamic> body) =>
      _put('/pedagogy-space/seminar-config/$id', body);

  Future<List<Map<String, dynamic>>> eligibleSeminarTeachers(String yearId) async {
    return _mapList(await _get('/pedagogy-space/seminar-config/eligible-teachers',
        <String, dynamic>{'academicYearId': yearId}));
  }

  Future<Map<String, dynamic>?> myTeacherId(String userId) =>
      _getMap('/pedagogy-space/seminar-config/my-teacher-id', <String, dynamic>{'userId': userId});

  Future<Map<String, dynamic>?> mySeminarAssignment(String teacherId, String yearId) =>
      _getMap('/pedagogy-space/seminar-config/my-assignment',
          <String, dynamic>{'teacherId': teacherId, 'academicYearId': yearId});

  Future<Map<String, dynamic>?> submitSeminarConfig(String id) =>
      _post('/pedagogy-space/seminar-config/$id/submit', const <String, dynamic>{});

  Future<Map<String, dynamic>?> validateSeminarConfig(String id, Map<String, dynamic> body) =>
      _post('/pedagogy-space/seminar-config/$id/validate', body);

  Future<Uint8List?> seminarConfigPdf(String id) =>
      _pdf('/pedagogy-space/seminar-config/$id/export',
          query: <String, dynamic>{'format': 'pdf'});

  Future<Map<String, dynamic>?> seminarDailyReport(String configId, int dayOfWeek) =>
      _getMap('/pedagogy-space/seminar-daily-report',
          <String, dynamic>{'configId': configId, 'dayOfWeek': dayOfWeek});

  Future<Map<String, dynamic>?> updateSeminarDailyReport(String id, Map<String, dynamic> body) =>
      _put('/pedagogy-space/seminar-daily-report/$id', body);

  Future<Map<String, dynamic>?> syncSeminarDailyFromStudents(String id) =>
      _post('/pedagogy-space/seminar-daily-report/$id/sync-from-students', const <String, dynamic>{});

  Future<Map<String, dynamic>?> seminarWeeklyReport(String configId) =>
      _getMap('/pedagogy-space/seminar-weekly-report', <String, dynamic>{'configId': configId});

  Future<Map<String, dynamic>?> updateSeminarWeeklyReport(String id, Map<String, dynamic> body) =>
      _put('/pedagogy-space/seminar-weekly-report/$id', body);

  // ─────────────────────────────────────────────────────────────────────────
  // Validation Direction — détails + validations
  // ─────────────────────────────────────────────────────────────────────────
  Future<Map<String, dynamic>?> directorDocDetail(String path, String id) =>
      _getMap('$path/$id', const <String, dynamic>{});

  Future<Map<String, dynamic>?> validateCahierJournal(String id, Map<String, dynamic> body) =>
      _post('/pedagogy-space/director/validate-cahier-journal/$id', body);

  Future<Map<String, dynamic>?> validateFiche(String id, Map<String, dynamic> body) =>
      _post('/pedagogy-space/director/validate-fiche/$id', body);

  Future<Map<String, dynamic>?> validateRegister(String id, Map<String, dynamic> body) =>
      _post('/pedagogy-space/director/validate-attendance-register/$id', body);

  Future<Map<String, dynamic>?> validateEvaluation(String id, Map<String, dynamic> body) =>
      _post('/pedagogy-space/director/validate-evaluation/$id', body);

  Future<Map<String, dynamic>?> directorUpdateFiche(String id, Map<String, dynamic> body) =>
      _put('/pedagogy-space/director/fiches/$id/director-update', body);

  Future<Map<String, dynamic>?> sendFicheToTeacher(String id) =>
      _post('/pedagogy-space/director/fiches/$id/send-to-teacher', const <String, dynamic>{});

  Future<Map<String, dynamic>?> validateRegisterViaPut(String id, Map<String, dynamic> body) =>
      _put('/pedagogy-space/director/attendance-registers/$id/director-update', body);

  Future<Uint8List?> cahierJournalFichesPdf(String journalId) =>
      _pdf('/pedagogy-space/cahier-journal/$journalId/fiches/export-pdf');

  /// Directeurs de l'école (nom + signature automatique).
  /// GET /hr/school-directors — liste des directeurs actifs (la résolution
  /// « fiche de l'utilisateur » se fait côté client, comme le BFF web).
  Future<List<Map<String, dynamic>>> schoolDirectors({String? userId}) async {
    return _mapList(await _get('/hr/school-directors', const <String, dynamic>{}));
  }

  /// Résout la fiche directeur (staffUserId === userId, sinon première
  /// fiche avec signature) — même logique que le proxy BFF web.
  Future<Map<String, dynamic>?> resolveDirectorProfile({String? userId}) async {
    final List<Map<String, dynamic>> all = await schoolDirectors();
    if (all.isEmpty) return null;
    if (userId != null && userId.isNotEmpty) {
      for (final Map<String, dynamic> d in all) {
        if (d['staffUserId']?.toString() == userId) return d;
      }
    }
    for (final Map<String, dynamic> d in all) {
      if ((d['signatureDataUrl'] ?? d['signatureUploadedUrl']) != null) return d;
    }
    return all.first;
  }

  Future<Map<String, dynamic>?> directorSignature(String userId) =>
      _getMap('/hr/director-signature', <String, dynamic>{'userId': userId});

  Future<Map<String, dynamic>?> schoolIdentity() =>
      _getMap('/pedagogy-space/school-identity', const <String, dynamic>{});

  // ── Épreuves d'évaluation (exam-preparation) ──
  Future<List<PedaExamBlock>> pendingExamBlocks(String yearId, String status) async {
    final List<Map<String, dynamic>> rows = _mapList(await _get(
        '/exam-preparation/director/pending',
        <String, dynamic>{'academicYearId': yearId, 'status': status}));
    return rows.map(PedaExamBlock.fromJson).toList();
  }

  Future<Map<String, dynamic>?> examBlockDetail(String blockId) =>
      _getMap('/exam-preparation/blocks/$blockId', const <String, dynamic>{});

  Future<Map<String, dynamic>?> validateExamBlock(String blockId, Map<String, dynamic> body) =>
      _post('/exam-preparation/director/validate/$blockId', body);

  Future<Uint8List?> examBlockPdf(String blockId) =>
      _pdf('/exam-preparation/blocks/$blockId/export-pdf');

  Future<Uint8List?> examSheetPdf(String sheetId) =>
      _pdf('/exam-preparation/sheets/$sheetId/export-pdf');

  // ─────────────────────────────────────────────────────────────────────────
  // Exports PDF génériques (téléchargement par l'app mobile)
  // ─────────────────────────────────────────────────────────────────────────
  Future<Uint8List?> cahierJournalPdf(String journalId) =>
      _pdf('/pedagogy-space/cahier-journal/$journalId/export',
          query: <String, dynamic>{'format': 'pdf'});

  Future<Uint8List?> inventoryPdf(String yearId) =>
      _pdf('/pedagogy/material-returns/inventory-pdf',
          query: <String, dynamic>{'academicYearId': yearId});

  Future<Uint8List?> distributionPdf(String yearId) =>
      _pdf('/pedagogy/material-returns/distribution-pdf',
          query: <String, dynamic>{'academicYearId': yearId});

  Future<Uint8List?> comparisonPdf(String yearId) =>
      _pdf('/pedagogy/material-returns/comparison-pdf',
          query: <String, dynamic>{'academicYearId': yearId});

  Future<Uint8List?> myReceiptPdf(String userId, String yearId) =>
      _pdf('/pedagogy/material-returns/my-receipt-pdf',
          query: <String, dynamic>{'userId': userId, 'academicYearId': yearId});

  /// Chargeur générique public (listes brutes), comme dioGetRaw du compl.
  /// ⭐ FIX « aucune classe assignée » (retour terrain 2026-12-14) : cette
  /// méthode doit tolérer les réponses JSON **tableau** — `GET
  /// /pedagogy-space/my-classes` renvoie un List, l'ancien cast
  /// `as Map<String, dynamic>?` levait un TypeError avalé par les vues
  /// (Appel, Cahier journal, Cahier de texte, Registres, Planning) qui
  /// affichaient alors « Aucune classe assignée ». On renvoie le corps
  /// brut (Map OU List) ; les appelants testent déjà `d is List`.
  Future<dynamic> getRaw(String path, Map<String, dynamic> query) =>
      _get(path, query);

  /// POST générique public — ⭐ 2026-12-15 « Réutiliser » du catalogue
  /// (web CatalogueTab l.250-295 : duplicate-to-year cahiers journaux +
  /// fiches pédagogiques vers l'année courante).
  Future<Map<String, dynamic>?> postRaw(String path, Map<String, dynamic> body,
      {Map<String, dynamic> query = const <String, dynamic>{}}) =>
      _post(path, body, query: query);
}
