import 'package:dio/dio.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository Cantine — réplique du cœur de `CanteenDashboard.tsx`,
// `CanteenMenus.tsx` et `CanteenStudents.tsx` (web).
// Endpoints identiques (client modules-complementaires) :
//   GET /modules-complementaires/canteen/dashboard?academicYearId=  (fallback /stats)
//   GET /modules-complementaires/canteen/menus?academicYearId=
//   GET /modules-complementaires/canteen/enrollments?academicYearId=
// ═══════════════════════════════════════════════════════════════════════════

/// Statistiques du tableau de bord — miroir CanteenStats du web.
class CanteenStats {
  final int enrolledStudents;
  final int mealsToday;
  final int stockAlerts;
  final String? hygieneScore;
  final List<({String label, String value})> todayMenu;
  final List<({String student, String time, String status})> recentActivity;
  final List<({String type, String title, String desc, String time})> alerts;

  const CanteenStats({
    required this.enrolledStudents,
    required this.mealsToday,
    required this.stockAlerts,
    this.hygieneScore,
    required this.todayMenu,
    required this.recentActivity,
    required this.alerts,
  });

  factory CanteenStats.fromJson(Map<String, dynamic> json) {
    final List<Map<String, dynamic>> menu =
        _asMapList(json['todayMenu']);
    final List<Map<String, dynamic>> activity =
        _asMapList(json['recentActivity']);
    final List<Map<String, dynamic>> alerts = _asMapList(json['alerts']);
    return CanteenStats(
      enrolledStudents: _i(json['enrolledStudents']),
      mealsToday: _i(json['mealsToday']),
      stockAlerts: _i(json['stockAlerts']),
      hygieneScore: _s(json['hygieneScore']),
      todayMenu: menu
          .map((Map<String, dynamic> m) => (
                label: _s(m['label']) ?? '',
                value: _s(m['value']) ?? '—',
              ))
          .toList(),
      recentActivity: activity
          .map((Map<String, dynamic> m) => (
                student: _s(m['student']) ?? 'Élève',
                time: _s(m['time']) ?? '',
                status: _s(m['status']) ?? '',
              ))
          .toList(),
      alerts: alerts
          .map((Map<String, dynamic> m) => (
                type: _s(m['type']) ?? 'INFO',
                title: _s(m['title']) ?? '',
                desc: _s(m['desc']) ?? '',
                time: _s(m['time']) ?? '',
              ))
          .toList(),
    );
  }
}

/// Menu d'un jour — miroir MenuItem du web (champs défensifs).
class CanteenMenu {
  final String id;
  final String? date;
  final String? period;
  final String? main;
  final String? side;
  final num? price;

  const CanteenMenu({
    required this.id,
    this.date,
    this.period,
    this.main,
    this.side,
    this.price,
  });

  factory CanteenMenu.fromJson(Map<String, dynamic> json) => CanteenMenu(
        id: _s(json['id']) ?? '',
        date: _s(json['date'] ?? json['menuDate']),
        period: _s(json['period'] ?? json['mealType']),
        main: _s(json['main'] ?? json['mainCourse'] ?? json['dish']),
        side: _s(json['side'] ?? json['sideDish'] ?? json['accompaniment']),
        price: _n(json['price'] ?? json['unitPrice']),
      );
}

/// Élève inscrit à la cantine — miroir EnrollmentItem du web.
class CanteenEnrollment {
  final String id;
  final String studentName;
  final String? matricule;
  final String? className;
  final String? plan;
  final String status;

  const CanteenEnrollment({
    required this.id,
    required this.studentName,
    this.matricule,
    this.className,
    this.plan,
    required this.status,
  });

  factory CanteenEnrollment.fromJson(Map<String, dynamic> json) =>
      CanteenEnrollment(
        id: _s(json['id']) ?? '',
        studentName: _s(json['student'] ?? json['studentName'] ?? json['name']) ??
            _nestedName(json['student']) ??
            'Élève',
        matricule: _s(json['matricule']),
        className: _s(json['class'] ?? json['className']),
        plan: _s(json['plan'] ?? json['subscription'] ?? json['formula']),
        status: _s(json['status']) ?? 'ACTIVE',
      );
}

// ─── Helpers ─────────────────────────────────────────────────────────────────

String? _s(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

num? _n(dynamic v) => v is num ? v : (v is String ? num.tryParse(v) : null);

int _i(dynamic v) => v is int ? v : (v is num ? v.toInt() : 0);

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

List<Map<String, dynamic>> _asMapList(dynamic data) {
  final List<dynamic> list = data is List
      ? data
      : (data is Map
          ? (data['data'] as List<dynamic>? ?? data['items'] as List<dynamic>? ?? const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

// ─── Repository ──────────────────────────────────────────────────────────────

class CanteenRepository {
  CanteenRepository(this._dio);

  final Dio _dio;

  /// Statistiques du dashboard — essaie /dashboard puis retombe sur /stats
  /// (logique useModulesDashboard du web).
  Future<CanteenStats?> stats(String academicYearId) async {
    dynamic data =
        await _get('/modules-complementaires/canteen/dashboard', academicYearId);
    data ??= await _get('/modules-complementaires/canteen/stats', academicYearId);
    if (data is Map<String, dynamic>) {
      final dynamic inner = data['data'] ?? data;
      if (inner is Map<String, dynamic>) return CanteenStats.fromJson(inner);
    }
    return null;
  }

  /// Menus publiés (onglet Menus).
  Future<List<CanteenMenu>> menus(String academicYearId) async {
    final List<Map<String, dynamic>> rows =
        _asMapList(await _get('/modules-complementaires/canteen/menus', academicYearId));
    return rows.map(CanteenMenu.fromJson).toList();
  }

  /// Élèves inscrits (onglet Élèves inscrits).
  Future<List<CanteenEnrollment>> enrollments(String academicYearId) async {
    final List<Map<String, dynamic>> rows = _asMapList(
        await _get('/modules-complementaires/canteen/enrollments', academicYearId));
    return rows.map(CanteenEnrollment.fromJson).toList();
  }

  Future<dynamic> _get(String path, String academicYearId) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(path,
          queryParameters: <String, dynamic>{'academicYearId': academicYearId});
      return res.data;
    } catch (_) {
      return null;
    }
  }
}
