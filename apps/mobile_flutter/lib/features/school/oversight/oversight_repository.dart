import 'package:dio/dio.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository « Espace Directeur » (surveillance des risques) — réplique de
// `DirectorRiskDashboard.tsx` + `DropoutDashboard.tsx` via `useRiskScore.ts`.
// Endpoints identiques :
//   GET  /risk-score/dashboard?tenantId=&academicYearId=[&schoolLevelId=]
//   GET  /risk-score/students?tenantId=&academicYearId=[&riskLevel=&dropoutOnly=&schoolLevelId=]
//   GET  /risk-score/dropout/stats?tenantId=&academicYearId=[&schoolLevelId=]
//   GET  /risk-score/dropout/students?tenantId=&academicYearId=[&schoolLevelId=]
//   GET  /risk-score/dropout/trends?tenantId=&academicYearId=[&schoolLevelId=]
//   POST /risk-score/recalculate?tenantId=
//
// ⭐ 2026-12-18 (I1 — retour promoteur « tout doit être bien scopé par
//    niveau : maternelle seule, primaire seule, secondaire seule ») :
//   • paramètre schoolLevelId sur les 5 lectures (code MATERNELLE/PRIMAIRE/
//     SECONDAIRE ou UUID — l'API résout et INTERSECTE avec le périmètre du
//     compte : promoteur = filtre libre, directeur = ses niveaux seulement) ;
//   • bySchoolLevel parsé (répartition par niveau scolaire du périmètre) ;
//   • mapping DropoutStats/DropoutTrend ALIGNÉ sur la réponse réelle de
//     l'API (bySeverity / quarterName / dropoutCount / totalStudents —
//     avant : champs inexistants → « À risque » et tendances toujours à 0) ;
//   • l'erreur de chargement est remontée à l'UI (fin des erreurs avalées).
// ═══════════════════════════════════════════════════════════════════════════

/// Étudiant à risque — miroir RiskScoreStudent du web.
class RiskStudent {
  final String studentId;
  final String studentName;
  final String studentMatricule;
  final String? className;
  final String? schoolLevelLabel;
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
    this.schoolLevelLabel,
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
        schoolLevelLabel: _s(json['schoolLevelLabel']),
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

/// Répartition par NIVEAU SCOLAIRE (maternelle / primaire / secondaire)
/// du périmètre du compte — miroir bySchoolLevel du web.
class RiskBySchoolLevel {
  final String levelCode;
  final String levelLabel;
  final int total;
  final int high;
  final int critical;
  final int dropout;

  const RiskBySchoolLevel({
    required this.levelCode,
    required this.levelLabel,
    required this.total,
    required this.high,
    required this.critical,
    required this.dropout,
  });

  factory RiskBySchoolLevel.fromJson(Map<String, dynamic> json) =>
      RiskBySchoolLevel(
        levelCode: _s(json['levelCode']) ?? '',
        levelLabel: _s(json['levelLabel']) ?? _s(json['levelCode']) ?? '',
        total: _i(json['total']),
        high: _i(json['high']),
        critical: _i(json['critical']),
        dropout: _i(json['dropout']),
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
  final List<RiskBySchoolLevel> bySchoolLevel;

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
    this.bySchoolLevel = const <RiskBySchoolLevel>[],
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
      bySchoolLevel: _asMapList(json['bySchoolLevel'])
          .map(RiskBySchoolLevel.fromJson)
          .toList(),
    );
  }
}

/// Statistique de décrochage — ⭐ 2026-12-18 : mapping ALIGNÉ sur la réponse
/// réelle de /risk-score/dropout/stats (totalStudents, dropoutCount,
/// dropoutRate, bySeverity.HIGH/CRITICAL, bySchoolLevel).
class DropoutStats {
  final int total;
  final int atRisk;
  final int confirmed;
  final num rate;
  final List<RiskBySchoolLevel> bySchoolLevel;

  const DropoutStats({
    required this.total,
    required this.atRisk,
    required this.confirmed,
    required this.rate,
    this.bySchoolLevel = const <RiskBySchoolLevel>[],
  });

  factory DropoutStats.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> d =
        json['stats'] is Map<String, dynamic> ? json['stats'] as Map<String, dynamic> : json;
    final Map<String, dynamic> severity =
        d['bySeverity'] is Map<String, dynamic>
            ? d['bySeverity'] as Map<String, dynamic>
            : const <String, dynamic>{};
    return DropoutStats(
      total: _i(d['total'] ?? d['totalStudents']),
      atRisk: _i(d['dropoutCount'] ?? d['atRisk'] ?? d['dropoutRisk']),
      confirmed: _i(severity['CRITICAL'] ?? d['confirmed']),
      rate: _n(d['rate'] ?? d['dropoutRate']) ?? 0,
      bySchoolLevel: _asMapList(d['bySchoolLevel']).map((Map<String, dynamic> b) {
        return RiskBySchoolLevel(
          levelCode: _s(b['levelCode']) ?? '',
          levelLabel: _s(b['levelLabel']) ?? _s(b['levelCode']) ?? '',
          total: _i(b['totalStudents'] ?? b['total']),
          high: 0,
          critical: 0,
          dropout: _i(b['dropoutCount'] ?? b['dropout']),
        );
      }).toList(),
    );
  }
}

/// Tendance trimestrielle de décrochage — ⭐ 2026-12-18 : mapping ALIGNÉ sur
/// la réponse réelle de /risk-score/dropout/trends (quarterName,
/// dropoutCount, totalStudents, dropoutRate).
class DropoutTrend {
  final String label;
  final num value;
  final num total;

  const DropoutTrend({
    required this.label,
    required this.value,
    this.total = 0,
  });

  factory DropoutTrend.fromJson(Map<String, dynamic> json) => DropoutTrend(
        label: _s(json['quarterName'] ?? json['label'] ?? json['period'] ??
                json['month'] ?? json['quarter']) ??
            '',
        value: _n(json['dropoutCount'] ?? json['value'] ?? json['count']) ?? 0,
        total: _n(json['totalStudents'] ?? json['total']) ?? 0,
      );
}

/// Ensemble de données de l'Espace Directeur (chargement parallèle).
class OversightData {
  final RiskDashboard? dashboard;
  final List<RiskStudent> students;
  final DropoutStats? dropoutStats;
  final List<RiskStudent> dropoutStudents;
  final List<DropoutTrend> trends;
  /// ⭐ 2026-12-18 — première erreur API rencontrée (403 garde direction,
  /// 400 périodes manquantes…) : affichée par l'écran au lieu d'un vide muet.
  final String? loadError;

  const OversightData({
    this.dashboard,
    required this.students,
    this.dropoutStats,
    required this.dropoutStudents,
    required this.trends,
    this.loadError,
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

  /// Chargement parallèle des 5 sources.
  ///
  /// [schoolLevelId] — filtre niveau scolaire (code MATERNELLE/PRIMAIRE/
  /// SECONDAIRE ou UUID school_levels ; null = tous les niveaux du
  /// périmètre). L'API l'intersecte avec le périmètre du compte : un
  /// directeur MAT_PRI demande « SECONDAIRE » → liste vide (fail-closed).
  Future<OversightData> load({
    required String tenantId,
    required String academicYearId,
    String? schoolLevelId,
  }) async {
    final Map<String, dynamic> q = <String, dynamic>{
      'tenantId': tenantId,
      'academicYearId': academicYearId,
      if (schoolLevelId != null && schoolLevelId.isNotEmpty && schoolLevelId != 'ALL')
        'schoolLevelId': schoolLevelId,
    };
    final List<dynamic> results = await Future.wait(<Future<dynamic>>[
      _get('/risk-score/dashboard', q),
      _get('/risk-score/students', q),
      _get('/risk-score/dropout/stats', q),
      _get('/risk-score/dropout/students', q),
      _get('/risk-score/dropout/trends', q),
    ]);
    String? loadError;
    for (final dynamic r in results) {
      if (r is Map<String, dynamic> && r['__error__'] is Map<String, dynamic>) {
        loadError = _s((r['__error__'] as Map<String, dynamic>)['message']);
        break;
      }
    }
    return OversightData(
      dashboard: results[0] is Map<String, dynamic> &&
              (results[0] as Map<String, dynamic>)['__error__'] == null
          ? RiskDashboard.fromJson(results[0] as Map<String, dynamic>)
          : null,
      students: _asMapList(results[1]).map(RiskStudent.fromJson).toList(),
      dropoutStats: results[2] is Map<String, dynamic> &&
              (results[2] as Map<String, dynamic>)['__error__'] == null
          ? DropoutStats.fromJson(results[2] as Map<String, dynamic>)
          : null,
      dropoutStudents: _asMapList(results[3]).map(RiskStudent.fromJson).toList(),
      trends: _asMapList(results[4]).map(DropoutTrend.fromJson).toList(),
      loadError: loadError,
    );
  }

  /// Recalculer les scores de risque (POST, comme le bouton web).
  /// ⭐ academicYearId requis par l'API (quarterId résolu automatiquement).
  Future<void> recalculate(String tenantId, String academicYearId) async {
    await _dio.post<dynamic>('/risk-score/recalculate',
        queryParameters: <String, dynamic>{'tenantId': tenantId},
        data: <String, dynamic>{'academicYearId': academicYearId});
  }

  /// ⭐ FIX 2026-12-19 (retour promoteur — « les boutons configurer,
  ///    recalculer n'existent pas côté mobile ») : configuration du score de
  ///    risque — GET /risk-score/settings (miroir SettingsPanel web).
  Future<Map<String, dynamic>?> settings() async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>('/risk-score/settings');
      final dynamic data = res.data;
      return data is Map<String, dynamic> ? data : null;
    } catch (_) {
      return null;
    }
  }

  /// PUT /risk-score/settings — pondérations (somme = 100) + seuils.
  Future<bool> saveSettings(Map<String, dynamic> body) async {
    try {
      await _dio.put<dynamic>('/risk-score/settings', data: body);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// GET — en cas d'erreur, renvoie {'__error__': {'message': ...}} au lieu
  /// d'avaler silencieusement (l'écran peut afficher la cause réelle).
  Future<dynamic> _get(String path, Map<String, dynamic> query) async {
    try {
      final Response<dynamic> res =
          await _dio.get<dynamic>(path, queryParameters: query);
      final dynamic data = res.data;
      if (data is Map<String, dynamic>) return data['data'] ?? data;
      return data;
    } on DioException catch (e) {
      final dynamic d = e.response?.data;
      String message = 'HTTP ${e.response?.statusCode ?? e.type.name}';
      if (d is Map<String, dynamic>) {
        message = _s(d['message']) ??
            (d['detail'] is Map<String, dynamic>
                ? _s((d['detail'] as Map<String, dynamic>)['message'])
                : null) ??
            _s(d['error']) ??
            message;
      }
      return <String, dynamic>{'__error__': <String, dynamic>{'message': message}};
    } catch (_) {
      return <String, dynamic>{
        '__error__': <String, dynamic>{'message': 'Erreur réseau'}
      };
    }
  }
}
