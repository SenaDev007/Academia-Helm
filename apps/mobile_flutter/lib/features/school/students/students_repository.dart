import 'package:dio/dio.dart';

import '../../../core/constants/api_constants.dart';
import 'students_models.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository du module Élèves & Scolarité — appelle les mêmes endpoints
// NestJS que le web (BFF `/api/students/*` = proxy pur vers NestJS).
//  • GET /students/statistics      → KPIs du Tableau de Bord
//  • GET /students                 → liste paginée {data,total,...}
//  • GET /students/admissions      → tableau brut des dossiers d'admission
//  • GET /students/enrollments     → tableau brut des inscriptions
//  • GET /all-classes              → arbre niveau → classes (filtres)
// Échec silencieux par appel (section vide), comme le web.
// ═══════════════════════════════════════════════════════════════════════════
class StudentsRepository {
  StudentsRepository(this._dio);

  final Dio _dio;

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

  Future<List<ClassOption>?> allClasses(String academicYearId) async {
    final dynamic data = await _getRaw(
      '/all-classes',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    final List<dynamic> list =
        data is List ? data : (data is Map ? data['data'] as List<dynamic>? ?? const [] : const []);
    return list
        .whereType<Map<String, dynamic>>()
        .map(ClassOption.fromJson)
        .where((ClassOption c) => c.id.isNotEmpty)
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

  // ── Bas niveau ────────────────────────────────────────────────────────────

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

  Map<String, dynamic> _clean(Map<String, dynamic> query) {
    final Map<String, dynamic> out = <String, dynamic>{};
    query.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }
}
