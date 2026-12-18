import 'package:dio/dio.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository « Espace Directeur » (surveillance des risques) — réplique de
// `DirectorRiskDashboard.tsx` + `DropoutDashboard.tsx` via `useRiskScore.ts`.
// Endpoints identiques :
//   GET  /risk-score/dashboard?tenantId=&academicYearId=
//   GET  /risk-score/students?tenantId=&academicYearId=[&riskLevel=&dropoutOnly=]
//   GET  /risk-score/dropout/stats?tenantId=&academicYearId=
//   GET  /risk-score/dropout/students?tenantId=&academicYearId=
//   GET  /risk-score/dropout/trends?tenantId=&academicYearId=
//   POST /risk-score/recalculate?tenantId=
// ═══════════════════════════════════════════════════════════════════════════

/// Étudiant à risque — miroir RiskScoreStudent du web.
class RiskStudent {
  final String studentId;
  final String studentName;
  final String studentMatricule;
  final String? className;
  final num conductScore;
  final num pedagogyScore;
  final num attendanceScore;
  final num totalScore;
  final String riskLevel; // LOW | MODERATE | HIGH | CRITICAL
  final bool dropoutRiskFlag;
  final num? previousQuarterScore;
  final num? scoreDelta;

  const RiskStudent({
    required this.studentId,
    required this.studentName,
    required this.studentMatricule,
    this.className,
    required this.conductScore,
    required this.pedagogyScore,
    required this.attendanceScore,
    required this.totalScore,
    required this.riskLevel,
    required this.dropoutRiskFlag,
    this.previousQuarterScore,
    this.scoreDelta,
  });

  factory RiskStudent.fromJson(Map<String, dynamic> json) => RiskStudent(
        studentId: _s(json['studentId'] ?? json['id']) ?? '',
        studentName: _s(json['studentName']) ?? 'Élève',
        studentMatricule: _s(json['studentMatricule']) ?? '',
        className: _s(json['className']),
        conductScore: _n(json['conductScore']) ?? 0,
        pedagogyScore: _n(json['pedagogyScore']) ?? 0,
        attendanceScore: _n(json['attendanceScore']) ?? 0,
        totalScore: _n(json['totalScore']) ?? 0,
        riskLevel: _s(json['riskLevel']) ?? 'LOW',
        dropoutRiskFlag: json['dropoutRiskFlag'] == true,
        previousQuarterScore: _n(json['previousQuarterScore']),
        scoreDelta: _n(json['scoreDelta']),
      );
}

/// Résumé du dashboard — miroir RiskScoreDashboard du web.
class RiskDashboard {
  final int total;
  final int low;
  final int moderate;
  final int high;
  final int critical;
  final int dropoutCount;
  final num avgTotal;
  final num avgConduct;
  final num avgPedagogy;
  final num avgAttendance;

  const RiskDashboard({
    required this.total,
    required this.low,
    required this.moderate,
    required this.high,
    required this.critical,
    required this.dropoutCount,
    required this.avgTotal,
    required this.avgConduct,
    required this.avgPedagogy,
    required this.avgAttendance,
  });

  factory RiskDashboard.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> byLevel =
        json['byLevel'] is Map<String, dynamic>
            ? json['byLevel'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final Map<String, dynamic> av =
        json['averages'] is Map<String, dynamic>
            ? json['averages'] as Map<String, dynamic>
            : const <String, dynamic>{};
    return RiskDashboard(
      total: _i(json['total']),
      low: _i(byLevel['LOW']),
      moderate: _i(byLevel['MODERATE']),
      high: _i(byLevel['HIGH']),
      critical: _i(byLevel['CRITICAL']),
      dropoutCount: _i(json['dropoutCount']),
      avgTotal: _n(av['total']) ?? 0,
      avgConduct: _n(av['conduct']) ?? 0,
      avgPedagogy: _n(av['pedagogy']) ?? 0,
      avgAttendance: _n(av['attendance']) ?? 0,
    );
  }
}

/// Statistique de décrochage — champs défensifs (l'API peut varier).
class DropoutStats {
  final int total;
  final int atRisk;
  final int confirmed;
  final num rate;

  const DropoutStats({
    required this.total,
    required this.atRisk,
    required this.confirmed,
    required this.rate,
  });

  factory DropoutStats.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> d =
        json['stats'] is Map<String, dynamic> ? json['stats'] as Map<String, dynamic> : json;
    return DropoutStats(
      total: _i(d['total'] ?? d['totalStudents']),
      atRisk: _i(d['atRisk'] ?? d['dropoutRisk'] ?? d['riskCount']),
      confirmed: _i(d['confirmed'] ?? d['dropoutCount']),
      rate: _n(d['rate'] ?? d['dropoutRate']) ?? 0,
    );
  }
}

/// Tendance mensuelle/trimestrielle de décrochage — champs défensifs.
class DropoutTrend {
  final String label;
  final num value;

  const DropoutTrend({required this.label, required this.value});

  factory DropoutTrend.fromJson(Map<String, dynamic> json) => DropoutTrend(
        label: _s(json['label'] ?? json['period'] ?? json['month'] ?? json['quarter']) ?? '',
        value: _n(json['value'] ?? json['count'] ?? json['total']) ?? 0,
      );
}

/// Ensemble de données de l'Espace Directeur (chargement parallèle).
class OversightData {
  final RiskDashboard? dashboard;
  final List<RiskStudent> students;
  final DropoutStats? dropoutStats;
  final List<RiskStudent> dropoutStudents;
  final List<DropoutTrend> trends;

  const OversightData({
    this.dashboard,
    required this.students,
    this.dropoutStats,
    required this.dropoutStudents,
    required this.trends,
  });
}

// ─── Helpers ─────────────────────────────────────────────────────────────────

String? _s(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

num? _n(dynamic v) => v is num ? v : (v is String ? num.tryParse(v) : null);

int _i(dynamic v) => v is int ? v : (v is num ? v.toInt() : 0);

List<Map<String, dynamic>> _asMapList(dynamic data) {
  final List<dynamic> list = data is List
      ? data
      : (data is Map
          ? (data['students'] as List<dynamic>? ??
              data['trends'] as List<dynamic>? ??
              data['items'] as List<dynamic>? ??
              data['data'] as List<dynamic>? ??
              const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

// ─── Repository ──────────────────────────────────────────────────────────────

class OversightRepository {
  OversightRepository(this._dio);

  final Dio _dio;

  /// Chargement parallèle des 5 sources (erreurs silencieuses comme le web).
  Future<OversightData> load({
    required String tenantId,
    required String academicYearId,
  }) async {
    final Map<String, dynamic> q = <String, dynamic>{
      'tenantId': tenantId,
      'academicYearId': academicYearId,
    };
    final List<dynamic> results = await Future.wait(<Future<dynamic>>[
      _get('/risk-score/dashboard', q),
      _get('/risk-score/students', q),
      _get('/risk-score/dropout/stats', q),
      _get('/risk-score/dropout/students', q),
      _get('/risk-score/dropout/trends', q),
    ]);
    return OversightData(
      dashboard: results[0] is Map<String, dynamic>
          ? RiskDashboard.fromJson(results[0] as Map<String, dynamic>)
          : null,
      students: _asMapList(results[1]).map(RiskStudent.fromJson).toList(),
      dropoutStats: results[2] is Map<String, dynamic>
          ? DropoutStats.fromJson(results[2] as Map<String, dynamic>)
          : null,
      dropoutStudents: _asMapList(results[3]).map(RiskStudent.fromJson).toList(),
      trends: _asMapList(results[4]).map(DropoutTrend.fromJson).toList(),
    );
  }

  /// Recalculer les scores de risque (POST, comme le bouton web).
  /// ⭐ academicYearId requis par l'API (quarterId résolu automatiquement).
  Future<void> recalculate(String tenantId, String academicYearId) async {
    await _dio.post<dynamic>('/risk-score/recalculate',
        queryParameters: <String, dynamic>{'tenantId': tenantId},
        data: <String, dynamic>{'academicYearId': academicYearId});
  }

  Future<dynamic> _get(String path, Map<String, dynamic> query) async {
    try {
      final Response<dynamic> res =
          await _dio.get<dynamic>(path, queryParameters: query);
      final dynamic data = res.data;
      if (data is Map<String, dynamic>) return data['data'] ?? data;
      return data;
    } catch (_) {
      return null;
    }
  }
}
