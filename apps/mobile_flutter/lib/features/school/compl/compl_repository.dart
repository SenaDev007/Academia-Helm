import 'package:dio/dio.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Socle des modules complémentaires — client API générique répliquant
// `modules-complementaires/client.ts` + `hooks.ts` (web).
//   GET /modules-complementaires/<module>/dashboard (fallback /stats)
//   GET /modules-complementaires/<module>/<resource>?academicYearId=
// Modèle de liste générique (champs défensifs) partagé par Library,
// Transport, Infirmary, EduCast et les onglets étendus Cantine/Shop.
// ═══════════════════════════════════════════════════════════════════════════

/// Ligne générique d'une ressource complémentaire.
class ComplList {
  final String id;
  final String title;
  final String subtitle;
  final String? status;
  final num? amount;
  final String? date;
  final num? count;

  const ComplList({
    required this.id,
    required this.title,
    required this.subtitle,
    this.status,
    this.amount,
    this.date,
    this.count,
  });

  factory ComplList.fromJson(Map<String, dynamic> json) {
    // Titre : le champ le plus « parlant » disponible.
    final String title = _first(json, const <String>[
      'title', 'name', 'studentName', 'plate', 'registration',
      'medication', 'item', 'routeName', 'bookTitle', 'label',
      'description', 'type', 'reference', 'refNo',
    ]) ?? '—';
    // Sous-titre : concaténation des champs secondaires non vides.
    final List<String> subtitleParts = <String>[
      _first(json, const <String>[
        'author', 'className', 'class', 'student', 'studentName',
        'subjectName', 'route', 'routeName', 'stopName', 'category',
        'isbn', 'driverName', 'vehicle', 'plate', 'period', 'type',
        'reason', 'severity', 'bookTitle', 'role', 'position',
      ]) ?? '',
      _first(json, const <String>['quantity', 'capacity', 'stops', 'hours']) ?? '',
    ].where((String s) => s.isNotEmpty).toList();
    return ComplList(
      id: _s(json['id']) ?? '',
      title: title,
      subtitle: subtitleParts.join(' • '),
      status: _s(json['status'] ?? json['severity'] ?? json['type']),
      amount: _n(json['amount'] ?? json['net'] ?? json['price'] ?? json['total']),
      date: _s(json['date'] ?? json['createdAt'] ?? json['dueDate'] ??
          json['borrowedAt'] ?? json['loanDate'] ?? json['visitDate'] ??
          json['checkIn'] ?? json['scheduledAt']),
      count: _n(json['count'] ?? json['quantity'] ?? json['capacity'] ??
          json['stops'] ?? json['studentsCount']),
    );
  }
}

/// Statistiques brutes d'un module complémentaire (KPIs typés par module).
class ComplStats {
  final Map<String, dynamic> raw;

  const ComplStats(this.raw);

  num? numField(String key) => _n(raw[key]);

  List<Map<String, dynamic>> listField(String key) {
    final List<dynamic> l = raw[key] as List<dynamic>? ?? const <dynamic>[];
    return l.whereType<Map<String, dynamic>>().toList();
  }
}

// ─── Helpers partagés ────────────────────────────────────────────────────────

String? _s(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

num? _n(dynamic v) => v is num ? v : (v is String ? num.tryParse(v) : null);

String? _first(Map<String, dynamic> json, List<String> keys) {
  for (final String k in keys) {
    final String? v = _s(json[k]);
    if (v != null && v != 'null') return v;
  }
  return null;
}

List<Map<String, dynamic>> _asMapList(dynamic data) {
  final List<dynamic> list = data is List
      ? data
      : (data is Map
          ? (data['data'] as List<dynamic>? ??
              data['items'] as List<dynamic>? ??
              const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

// ─── Repository générique ────────────────────────────────────────────────────

class ComplRepository {
  ComplRepository(this._dio);

  final Dio _dio;

  /// Statistiques — essaie /dashboard puis retombe sur /stats
  /// (logique useModulesDashboard du web).
  Future<ComplStats?> stats(String module, String academicYearId) async {
    dynamic data = await _get('/modules-complementaires/$module/dashboard',
        <String, dynamic>{'academicYearId': academicYearId});
    data ??= await _get('/modules-complementaires/$module/stats',
        <String, dynamic>{'academicYearId': academicYearId});
    if (data is Map<String, dynamic>) {
      final dynamic inner = data['data'] ?? data;
      if (inner is Map<String, dynamic>) return ComplStats(inner);
    }
    return null;
  }

  /// Liste générique d'une ressource (endpoints optionnels, erreurs silencieuses).
  Future<List<ComplList>> list(
      String module, String resource, String academicYearId,
      {Map<String, dynamic> extra = const <String, dynamic>{}}) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _get(
        '/modules-complementaires/$module/$resource',
        <String, dynamic>{'academicYearId': academicYearId, ...extra}));
    return rows.map(ComplList.fromJson).toList();
  }

  Future<dynamic> _get(String path, Map<String, dynamic> query) async {
    try {
      final Response<dynamic> res =
          await _dio.get<dynamic>(path, queryParameters: query);
      return res.data;
    } catch (_) {
      return null;
    }
  }

  /// GET brut exposé aux loaders de configuration (clé/valeur).
  Future<Response<dynamic>?> dioGetRaw(
      String path, Map<String, dynamic> query) async {
    try {
      return await _dio.get<dynamic>(path, queryParameters: query);
    } catch (_) {
      return null;
    }
  }
}
