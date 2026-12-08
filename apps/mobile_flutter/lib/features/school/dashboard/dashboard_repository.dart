import 'package:dio/dio.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/constants/api_constants.dart';
import '../../../core/storage/session_store.dart';
import 'dashboard_models.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository du Tableau de pilotage — reproduit exactement les appels du
// web (`PilotageDashboardV2.tsx` + BFF Next.js) :
//  • Endpoints NestJS directs (api.academiahelm.com/api/…) pour les données
//    brutes : rapport consolidé, statistiques élèves, KPIs finance,
//    recette du jour, alertes ORION.
//  • Routes BFF d'agrégation (academiahelm.com/api/dashboard/…) pour les
//    vues composées : overview, hr-overview, age-distribution,
//    grade-analytics, tuition-personalizations. Le BFF accepte le même
//    Bearer token (priorité au header `Authorization` dans proxy-auth.ts)
//    et renvoie des réponses déjà agrégées — une seule source de vérité
//    d'agrégation partagée avec le web.
// Chaque appel est indépendant : un échec renvoie null et la section
// correspondante s'affiche vide (stratégie du web).
// ═══════════════════════════════════════════════════════════════════════════
class DashboardRepository {
  DashboardRepository(this._authed, this._store) {
    _bff = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 25),
      receiveTimeout: const Duration(seconds: 25),
      sendTimeout: const Duration(seconds: 25),
      headers: <String, dynamic>{
        ApiConstants.nativeHeader: ApiConstants.nativeHeaderValue,
      },
      validateStatus: (int? status) => status != null && status >= 200 && status < 300,
    ));
  }

  /// Dio du client authentifié (Bearer + refresh single-flight) — utilisé
  /// pour les deux bases : NestJS direct et BFF web.
  final Dio _authed;
  final SessionStore _store;
  late final Dio _bff;

  Future<String?> get _token async => _store.readAccessToken();

  // ── NestJS direct ─────────────────────────────────────────────────────────

  Future<ConsolidatedReport?> consolidatedReport(String academicYearId) async {
    final Map<String, dynamic>? data = await _getNest(
      ApiConstants.consolidatedReport,
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    return data == null ? null : ConsolidatedReport.fromJson(data);
  }

  Future<StudentsStatistics?> studentsStatistics(String academicYearId) async {
    final Map<String, dynamic>? data = await _getNest(
      ApiConstants.studentsStatistics,
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    return data == null ? null : StudentsStatistics.fromJson(data);
  }

  Future<FinanceKpis?> financeKpis(String academicYearId) async {
    final Map<String, dynamic>? data = await _getNest(
      ApiConstants.financeKpis,
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    return data == null ? null : FinanceKpis.fromJson(data);
  }

  Future<TodayRevenue?> todayRevenue() async {
    final Map<String, dynamic>? data = await _getNest(ApiConstants.financeToday);
    return data == null ? null : TodayRevenue.fromJson(data);
  }

  Future<List<DashboardAlert>?> orionAlerts(String academicYearId) async {
    final dynamic data = await _getRawNest(
      ApiConstants.orionAlerts,
      query: <String, dynamic>{
        'academicYearId': academicYearId,
        'status': 'active',
        'limit': '3',
      },
    );
    List<dynamic> list = const <dynamic>[];
    if (data is List) {
      list = data;
    } else if (data is Map<String, dynamic>) {
      list = data['items'] as List<dynamic>? ?? const <dynamic>[];
    }
    return list
        .whereType<Map<String, dynamic>>()
        .map(DashboardAlert.fromJson)
        .toList();
  }

  /// Année académique active de secours (session sans année enrichie).
  Future<ActiveYear?> activeYear() async {
    final Map<String, dynamic>? data = await _getNest(ApiConstants.academicYearsCurrent);
    if (data == null) return null;
    final Map<String, dynamic> node = data['year'] is Map<String, dynamic>
        ? data['year'] as Map<String, dynamic>
        : data;
    final String? id = (data['id'] ?? node['id'])?.toString();
    if (id == null || id.isEmpty) return null;
    return ActiveYear(id: id, name: (node['name'] ?? data['name'])?.toString());
  }

  // ── BFF web (agrégations identiques au navigateur) ────────────────────────

  Future<OverviewData?> overview(String academicYearId) async {
    final Map<String, dynamic>? data = await _getBff(
      '/dashboard/overview',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    return data == null ? null : OverviewData.fromJson(data);
  }

  Future<HROverviewData?> hrOverview(String tenantId, String academicYearId) async {
    final Map<String, dynamic>? data = await _getBff(
      '/dashboard/hr-overview',
      query: <String, dynamic>{
        'tenantId': tenantId,
        'academicYearId': academicYearId,
      },
    );
    return data == null ? null : HROverviewData.fromJson(data);
  }

  Future<AgeDistributionData?> ageDistribution(String tenantId, String academicYearId) async {
    final Map<String, dynamic>? data = await _getBff(
      '/dashboard/age-distribution',
      query: <String, dynamic>{
        'tenantId': tenantId,
        'academicYearId': academicYearId,
      },
    );
    return data == null ? null : AgeDistributionData.fromJson(data);
  }

  Future<GradeAnalyticsData?> gradeAnalytics(String tenantId, String academicYearId) async {
    final Map<String, dynamic>? data = await _getBff(
      '/dashboard/grade-analytics',
      query: <String, dynamic>{
        'tenantId': tenantId,
        'academicYearId': academicYearId,
      },
    );
    return data == null ? null : GradeAnalyticsData.fromJson(data);
  }

  Future<TuitionPersonalizationsData?> tuitionPersonalizations(String academicYearId) async {
    final Map<String, dynamic>? data = await _getBff(
      '/dashboard/tuition-personalizations',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    return data == null ? null : TuitionPersonalizationsData.fromJson(data);
  }

  // ── Bas niveau ────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>?> _getNest(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    final dynamic data = await _getRawNest(path, query: query);
    return data is Map<String, dynamic> ? data : null;
  }

  Future<dynamic> _getRawNest(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    try {
      final Response<dynamic> res = await _authed.get<dynamic>(
        path,
        queryParameters: _clean(query),
      );
      return res.data;
    } catch (e) {
      return _quietFailure(e);
    }
  }

  Future<Map<String, dynamic>?> _getBff(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    try {
      final String? token = await _token;
      final Response<dynamic> res = await _bff.get<dynamic>(
        '${ApiConstants.webAppBase}${ApiConstants.webApiPrefix}$path',
        queryParameters: _clean(query),
        options: token != null && token.isNotEmpty
            ? Options(headers: <String, dynamic>{'Authorization': 'Bearer $token'})
            : null,
      );
      return res.data is Map<String, dynamic> ? res.data as Map<String, dynamic> : null;
    } catch (e) {
      return _quietFailure(e);
    }
  }

  Map<String, dynamic> _clean(Map<String, dynamic> query) {
    final Map<String, dynamic> out = <String, dynamic>{};
    query.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }

  /// Échec silencieux — la section s'affiche vide (comme le web qui
  /// n'affiche pas la carte faute de données), jamais de crash.
  Map<String, dynamic>? _quietFailure(Object e) {
    if (e is DioException) {
      final ApiException api = ApiException.fromDio(e);
      // Persiste l'erreur dans le log pour diagnostiquer depuis la console.
      // ignore: avoid_print
      print('[DashboardRepository] ${e.requestOptions.uri.path} → '
          '${e.response?.statusCode ?? 'network'} : ${api.message}');
    }
    return null;
  }
}

/// Année académique active (réponse de `/academic-years/current`).
class ActiveYear {
  final String id;
  final String? name;
  const ActiveYear({required this.id, this.name});
}
