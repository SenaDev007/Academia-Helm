// ═══════════════════════════════════════════════════════════════════════════
// Modèles du Tableau de pilotage — copies exactes des interfaces TypeScript
// consommées par `PilotageDashboardV2.tsx` (web = source de vérité).
// Chaque section est tolérante aux pannes : une section sans données
// s'affiche vide sans casser le reste (même stratégie que le web).
// ═══════════════════════════════════════════════════════════════════════════

// ─────────────────────────────────────────────────────────────────────────────
// Rapport consolidé — GET /api/general/consolidated-report
// (le backend général ne renvoie ni assiduité ni alertes : valeurs à 0,
//  rempli seulement par le fallback Orion — comportement identique au web)
// ─────────────────────────────────────────────────────────────────────────────
class ConsolidatedReport {
  final num enrollmentTotal;
  final num attendanceRate;
  final num revenueTotal;
  final num revenueUnpaid;
  final num weightedAverage;
  final int alertsCount;
  final List<DashboardAlert> alerts;

  const ConsolidatedReport({
    required this.enrollmentTotal,
    this.revenueUnpaid = 0,
    required this.attendanceRate,
    required this.revenueTotal,
    required this.weightedAverage,
    required this.alertsCount,
    required this.alerts,
  });

  factory ConsolidatedReport.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> enrollment = _map(json['enrollment']);
    final Map<String, dynamic> attendance = _map(json['attendance']);
    final Map<String, dynamic> revenue = _map(json['revenue']);
    final Map<String, dynamic> alertsNode = _map(json['alerts']);
    final Map<String, dynamic> weighted = _map(json['weightedAverage']);
    final List<dynamic> items = alertsNode['items'] as List<dynamic>? ?? const [];
    return ConsolidatedReport(
      // ⭐ 2026-12-12 — PARITÉ WEB : repli effectifs par niveau si
      //    « total » absent (le web enchaîne sur studentsStats.total).
      enrollmentTotal: _n(enrollment['total']) ?? _n(enrollment['count']) ?? 0,
      revenueUnpaid: _n(revenue['unpaid'] ?? revenue['unpaidAmount']) ?? 0,
      attendanceRate: _n(attendance['rate']) ?? 0,
      revenueTotal: _n(revenue['total']) ?? 0,
      weightedAverage: _n(weighted['value']) ?? 0,
      alertsCount: (_n(alertsNode['count']) ?? 0).toInt(),
      alerts: items
          .whereType<Map<String, dynamic>>()
          .map(DashboardAlert.fromJson)
          .toList(),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Statistiques élèves — GET /api/students/statistics
// ─────────────────────────────────────────────────────────────────────────────
class StudentsStatistics {
  final int total;
  final List<ClassCount> byClass;
  final List<GenderCount> byGender;
  final List<GenderByLevel> byGenderByLevel;

  const StudentsStatistics({
    required this.total,
    required this.byClass,
    required this.byGender,
    required this.byGenderByLevel,
  });

  factory StudentsStatistics.fromJson(Map<String, dynamic> json) =>
      StudentsStatistics(
        total: (_n(json['total']) ?? 0).toInt(),
        byClass: (json['byClass'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(ClassCount.fromJson)
            .toList(),
        byGender: (json['byGender'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(GenderCount.fromJson)
            .toList(),
        byGenderByLevel: (json['byGenderByLevel'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(GenderByLevel.fromJson)
            .toList(),
      );
}

class ClassCount {
  final String label;
  final int count;
  const ClassCount({required this.label, required this.count});

  factory ClassCount.fromJson(Map<String, dynamic> json) => ClassCount(
        label: _s(json['className'] ?? json['name'] ?? json['level'] ?? json['label']) ?? '—',
        count: (_n(json['count'] ?? json['total'] ?? json['value']) ?? 0).toInt(),
      );
}

class GenderCount {
  final String label;
  final int count;
  const GenderCount({required this.label, required this.count});

  factory GenderCount.fromJson(Map<String, dynamic> json) => GenderCount(
        label: _s(json['label'] ?? json['gender']) ?? '—',
        count: (_n(json['count'] ?? json['total'] ?? json['value']) ?? 0).toInt(),
      );
}

class GenderByLevel {
  final String level;
  final String? levelCode;
  final int boys;
  final int girls;
  final int total;
  const GenderByLevel({
    required this.level,
    this.levelCode,
    required this.boys,
    required this.girls,
    required this.total,
  });

  factory GenderByLevel.fromJson(Map<String, dynamic> json) => GenderByLevel(
        level: _s(json['level'] ?? json['levelLabel']) ?? '—',
        levelCode: _s(json['levelCode']),
        boys: (_n(json['boys']) ?? 0).toInt(),
        girls: (_n(json['girls']) ?? 0).toInt(),
        total: (_n(json['total']) ?? 0).toInt(),
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// KPIs financiers — GET /api/finance/reports/kpi
// ─────────────────────────────────────────────────────────────────────────────
class FinanceKpis {
  final num totalDue;
  final num totalPaid;
  final num totalEncaissement;
  final num totalDepenses;
  final num soldeNet;
  final num tauxRecouvrement;

  /// ⭐ 2026-12-12 — PARITÉ WEB : impayés bruts renvoyés par le backend
  ///    quand ils existent (financeKpis?.unpaidAmount || totalUnpaid).
  final num unpaidAmount;

  const FinanceKpis({
    required this.totalDue,
    required this.totalPaid,
    required this.totalEncaissement,
    required this.totalDepenses,
    required this.soldeNet,
    required this.tauxRecouvrement,
    this.unpaidAmount = 0,
  });

  factory FinanceKpis.fromJson(Map<String, dynamic> json) => FinanceKpis(
        totalDue: _n(json['totalDue']) ?? 0,
        totalPaid: _n(json['totalPaid']) ?? 0,
        // ⭐ 2026-12-12 — le backend renvoie parfois totalRevenue /
        //    totalCollected selon la version — acceptés comme replis.
        totalEncaissement:
            _n(json['totalEncaissement'] ?? json['totalRevenue'] ?? json['totalCollected']) ?? 0,
        totalDepenses: _n(json['totalDepenses']) ?? 0,
        soldeNet: _n(json['soldeNet']) ?? 0,
        tauxRecouvrement: _n(json['tauxRecouvrement']) ?? 0,
        unpaidAmount:
            _n(json['unpaidAmount'] ?? json['totalUnpaid']) ?? 0,
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Recette du jour — GET /api/finance/reports/today
// ─────────────────────────────────────────────────────────────────────────────
class TodayRevenue {
  final num total;
  final int count;
  const TodayRevenue({required this.total, required this.count});

  factory TodayRevenue.fromJson(Map<String, dynamic> json) => TodayRevenue(
        total: _n(json['total'] ?? json['amount'] ?? json['totalAmount']) ?? 0,
        count: (_n(json['count'] ?? json['paymentCount']) ?? 0).toInt(),
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Vue d'ensemble effectifs + abandons — BFF /api/dashboard/overview
// ─────────────────────────────────────────────────────────────────────────────
class OverviewData {
  final int totalStudents;
  final int activeStudents;
  final int totalAbandons;
  final List<LevelOverview> byLevel;

  const OverviewData({
    required this.totalStudents,
    required this.activeStudents,
    required this.totalAbandons,
    required this.byLevel,
  });

  factory OverviewData.fromJson(Map<String, dynamic> json) => OverviewData(
        totalStudents: (_n(json['totalStudents']) ?? 0).toInt(),
        activeStudents: (_n(json['activeStudents']) ?? 0).toInt(),
        totalAbandons: (_n(json['totalAbandons']) ?? 0).toInt(),
        byLevel: (json['byLevel'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(LevelOverview.fromJson)
            .toList(),
      );
}

class LevelOverview {
  final String level;
  final String levelCode;
  final int total;
  final int boys;
  final int girls;
  final int abandons;
  final int active;
  final int abandonsWithPaidTuition;
  final num abandonPaidAmount;
  final int abandonsWithUnpaidTuition;
  final num abandonUnpaidAmount;

  const LevelOverview({
    required this.level,
    required this.levelCode,
    required this.total,
    required this.boys,
    required this.girls,
    required this.abandons,
    required this.active,
    required this.abandonsWithPaidTuition,
    required this.abandonPaidAmount,
    required this.abandonsWithUnpaidTuition,
    required this.abandonUnpaidAmount,
  });

  factory LevelOverview.fromJson(Map<String, dynamic> json) => LevelOverview(
        level: _s(json['level']) ?? '',
        levelCode: _s(json['levelCode']) ?? '',
        total: (_n(json['total']) ?? 0).toInt(),
        boys: (_n(json['boys']) ?? 0).toInt(),
        girls: (_n(json['girls']) ?? 0).toInt(),
        abandons: (_n(json['abandons']) ?? 0).toInt(),
        active: (_n(json['active']) ?? 0).toInt(),
        abandonsWithPaidTuition: (_n(json['abandonsWithPaidTuition']) ?? 0).toInt(),
        abandonPaidAmount: _n(json['abandonPaidAmount']) ?? 0,
        abandonsWithUnpaidTuition: (_n(json['abandonsWithUnpaidTuition']) ?? 0).toInt(),
        abandonUnpaidAmount: _n(json['abandonUnpaidAmount']) ?? 0,
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Personnel de l'établissement — BFF /api/dashboard/hr-overview
// ─────────────────────────────────────────────────────────────────────────────
class HROverviewData {
  final int totalStaff;
  final int adminStaffCount;
  final int teachersCount;
  final List<TeachersByLevel> teachersByLevel;

  const HROverviewData({
    required this.totalStaff,
    required this.adminStaffCount,
    required this.teachersCount,
    required this.teachersByLevel,
  });

  factory HROverviewData.fromJson(Map<String, dynamic> json) => HROverviewData(
        totalStaff: (_n(json['totalStaff']) ?? 0).toInt(),
        adminStaffCount: (_n(json['adminStaffCount']) ?? 0).toInt(),
        teachersCount: (_n(json['teachersCount']) ?? 0).toInt(),
        teachersByLevel: (json['teachersByLevel'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(TeachersByLevel.fromJson)
            .toList(),
      );
}

class TeachersByLevel {
  final String levelCode;
  final String levelLabel;
  final int count;
  const TeachersByLevel({
    required this.levelCode,
    required this.levelLabel,
    required this.count,
  });

  factory TeachersByLevel.fromJson(Map<String, dynamic> json) => TeachersByLevel(
        levelCode: _s(json['levelCode']) ?? '',
        levelLabel: _s(json['levelLabel']) ?? '',
        count: (_n(json['count']) ?? 0).toInt(),
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Distribution des âges — BFF /api/dashboard/age-distribution
// ─────────────────────────────────────────────────────────────────────────────
class AgeDistributionData {
  final List<AgeRangeCount> global;
  final List<LevelAgeDistribution> byLevel;
  final int totalStudents;

  const AgeDistributionData({
    required this.global,
    required this.byLevel,
    required this.totalStudents,
  });

  factory AgeDistributionData.fromJson(Map<String, dynamic> json) =>
      AgeDistributionData(
        global: (json['global'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(AgeRangeCount.fromJson)
            .toList(),
        byLevel: (json['byLevel'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(LevelAgeDistribution.fromJson)
            .toList(),
        totalStudents: (_n(json['totalStudents']) ?? 0).toInt(),
      );
}

class AgeRangeCount {
  final String ageRange;
  final int count;
  const AgeRangeCount({required this.ageRange, required this.count});

  factory AgeRangeCount.fromJson(Map<String, dynamic> json) => AgeRangeCount(
        ageRange: _s(json['ageRange']) ?? '',
        count: (_n(json['count']) ?? 0).toInt(),
      );
}

class LevelAgeDistribution {
  final String levelCode;
  final String levelLabel;
  final List<AgeRangeCount> distribution;
  const LevelAgeDistribution({
    required this.levelCode,
    required this.levelLabel,
    required this.distribution,
  });

  factory LevelAgeDistribution.fromJson(Map<String, dynamic> json) =>
      LevelAgeDistribution(
        levelCode: _s(json['levelCode']) ?? '',
        levelLabel: _s(json['levelLabel']) ?? '',
        distribution: (json['distribution'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(AgeRangeCount.fromJson)
            .toList(),
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Analytics des notes — BFF /api/dashboard/grade-analytics
// ─────────────────────────────────────────────────────────────────────────────
class GradeAnalyticsData {
  final List<LevelGrades> byLevel;
  final String currentPeriod;
  final int totalStudents;

  const GradeAnalyticsData({
    required this.byLevel,
    required this.currentPeriod,
    required this.totalStudents,
  });

  factory GradeAnalyticsData.fromJson(Map<String, dynamic> json) =>
      GradeAnalyticsData(
        byLevel: (json['byLevel'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(LevelGrades.fromJson)
            .toList(),
        currentPeriod: _s(json['currentPeriod']) ?? '',
        totalStudents: (_n(json['totalStudents']) ?? 0).toInt(),
      );
}

class LevelGrades {
  final String levelCode;
  final String levelLabel;
  final String scale; // 'qualitative' | '/20' | '/100'
  final AverageSpot? highestAverage;
  final AverageSpot? lowestAverage;
  final List<TopStudent> topStudents;
  final int studentCount;

  const LevelGrades({
    required this.levelCode,
    required this.levelLabel,
    required this.scale,
    this.highestAverage,
    this.lowestAverage,
    required this.topStudents,
    required this.studentCount,
  });

  factory LevelGrades.fromJson(Map<String, dynamic> json) => LevelGrades(
        levelCode: _s(json['levelCode']) ?? '',
        levelLabel: _s(json['levelLabel']) ?? '',
        scale: _s(json['scale']) ?? '/20',
        highestAverage: json['highestAverage'] is Map<String, dynamic>
            ? AverageSpot.fromJson(json['highestAverage'] as Map<String, dynamic>)
            : null,
        lowestAverage: json['lowestAverage'] is Map<String, dynamic>
            ? AverageSpot.fromJson(json['lowestAverage'] as Map<String, dynamic>)
            : null,
        topStudents: (json['topStudents'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(TopStudent.fromJson)
            .toList(),
        studentCount: (_n(json['studentCount']) ?? 0).toInt(),
      );
}

class AverageSpot {
  final String studentName;
  final String value;
  final String className;
  const AverageSpot({
    required this.studentName,
    required this.value,
    required this.className,
  });

  factory AverageSpot.fromJson(Map<String, dynamic> json) => AverageSpot(
        studentName: _s(json['studentName']) ?? '',
        value: _s(json['value']) ?? '—',
        className: _s(json['className']) ?? '',
      );
}

class TopStudent {
  final int rank;
  final String studentName;
  final String average;
  final String className;
  final String scale;
  const TopStudent({
    required this.rank,
    required this.studentName,
    required this.average,
    required this.className,
    required this.scale,
  });

  factory TopStudent.fromJson(Map<String, dynamic> json) => TopStudent(
        rank: (_n(json['rank']) ?? 0).toInt(),
        studentName: _s(json['studentName']) ?? '',
        average: _s(json['average']) ?? '',
        className: _s(json['className']) ?? '',
        scale: _s(json['scale']) ?? '',
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Personnalisations de frais de scolarité — BFF /api/dashboard/tuition-personalizations
// ─────────────────────────────────────────────────────────────────────────────
class TuitionPersonalizationsData {
  final int totalOverrides;
  final num totalOriginalAmount;
  final num totalCustomAmount;
  final num totalReductionAmount;
  final num reductionPercentage;
  final List<TuitionLevelAggregation> byLevel;

  const TuitionPersonalizationsData({
    required this.totalOverrides,
    required this.totalOriginalAmount,
    required this.totalCustomAmount,
    required this.totalReductionAmount,
    required this.reductionPercentage,
    required this.byLevel,
  });

  factory TuitionPersonalizationsData.fromJson(Map<String, dynamic> json) =>
      TuitionPersonalizationsData(
        totalOverrides: (_n(json['totalOverrides']) ?? 0).toInt(),
        totalOriginalAmount: _n(json['totalOriginalAmount']) ?? 0,
        totalCustomAmount: _n(json['totalCustomAmount']) ?? 0,
        totalReductionAmount: _n(json['totalReductionAmount']) ?? 0,
        reductionPercentage: _n(json['reductionPercentage']) ?? 0,
        byLevel: (json['byLevel'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(TuitionLevelAggregation.fromJson)
            .toList(),
      );
}

class TuitionLevelAggregation {
  final String levelCode;
  final String levelLabel;
  final int studentCount;
  final num originalAmount;
  final num customAmount;
  final num reductionAmount;
  final num reductionPercentage;

  const TuitionLevelAggregation({
    required this.levelCode,
    required this.levelLabel,
    required this.studentCount,
    required this.originalAmount,
    required this.customAmount,
    required this.reductionAmount,
    required this.reductionPercentage,
  });

  factory TuitionLevelAggregation.fromJson(Map<String, dynamic> json) =>
      TuitionLevelAggregation(
        levelCode: _s(json['levelCode']) ?? '',
        levelLabel: _s(json['levelLabel']) ?? '',
        studentCount: (_n(json['studentCount']) ?? 0).toInt(),
        originalAmount: _n(json['originalAmount']) ?? 0,
        customAmount: _n(json['customAmount']) ?? 0,
        reductionAmount: _n(json['reductionAmount']) ?? 0,
        reductionPercentage: _n(json['reductionPercentage']) ?? 0,
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Alertes (consolidées + ORION)
// ─────────────────────────────────────────────────────────────────────────────
class DashboardAlert {
  final String? id;
  final String severity;
  final String title;
  final String? message;
  final String? description;
  final DateTime? date;

  const DashboardAlert({
    this.id,
    required this.severity,
    required this.title,
    this.message,
    this.description,
    this.date,
  });

  factory DashboardAlert.fromJson(Map<String, dynamic> json) {
    DateTime? date;
    final dynamic raw = json['date'] ?? json['createdAt'];
    if (raw is String) date = DateTime.tryParse(raw);
    return DashboardAlert(
      id: _s(json['id']),
      severity: (_s(json['severity']) ?? '').toLowerCase(),
      title: _s(json['title'] ?? json['label'] ?? json['message']) ?? 'Alerte',
      message: _s(json['message']),
      description: _s(json['description']),
      date: date,
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Helpers de parsing tolérants (réutilisent la logique de models.dart)
// ─────────────────────────────────────────────────────────────────────────────
num? _n(dynamic v) =>
    v is num ? v : (v is String ? num.tryParse(v.replaceAll(',', '.')) : null);
String? _s(dynamic v) => v is String ? v : (v == null ? null : '$v');
Map<String, dynamic> _map(dynamic v) =>
    v is Map<String, dynamic> ? v : const <String, dynamic>{};
