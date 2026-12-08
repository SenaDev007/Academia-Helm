import 'package:dio/dio.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository du module Personnel, RH & Paie — appelle les MÊMES endpoints
// NestJS que le web (`hr/overview`, `hr/staff`, `hr/contracts`,
// `hr/leaves`, `hr/attendance`, `hr/allowances`, `hr/payroll`, `hr/cnss`,
// `hr/recruitment`, `staff-admin-assignments`).
// Échec silencieux par appel (section vide), comme le web.
// ═══════════════════════════════════════════════════════════════════════════

/// Snapshot du tableau de bord RH (miroir hr-kpi.service — HROverview.tsx).
class HrSnapshot {
  final int totalStaff;
  final int totalTeachers;
  final int totalAdmin;
  final num monthlyPayroll;
  final num cnssCharges;
  final int leaveCount;
  final int pendingSignatureContracts;

  const HrSnapshot({
    required this.totalStaff,
    required this.totalTeachers,
    required this.totalAdmin,
    required this.monthlyPayroll,
    required this.cnssCharges,
    required this.leaveCount,
    required this.pendingSignatureContracts,
  });

  factory HrSnapshot.fromJson(Map<String, dynamic> json) => HrSnapshot(
        totalStaff: _i(json['totalStaff']),
        totalTeachers: _i(json['totalTeachers']),
        totalAdmin: _i(json['totalAdmin']),
        monthlyPayroll: _n(json['monthlyPayroll']),
        cnssCharges: _n(json['cnssCharges']),
        leaveCount: _i(json['leaveCount']),
        pendingSignatureContracts: _i(json['pendingSignatureContracts']),
      );
}

/// Point mensuel d'évolution de la masse salariale (6 derniers mois).
class PayrollEvolutionPoint {
  final String? month;
  final num total;

  const PayrollEvolutionPoint({this.month, required this.total});

  factory PayrollEvolutionPoint.fromJson(Map<String, dynamic> json) =>
      PayrollEvolutionPoint(
        month: _s(json['month'] ?? json['period'] ?? json['label']),
        total: _n(json['total'] ?? json['amount'] ?? json['netPayroll']),
      );
}

/// Collaborateur (miroir du staff web — StaffWorkspace / CollaboratorsWorkspace).
class HrStaff {
  final String id;
  final String firstName;
  final String lastName;
  final String? position;
  final String? department;
  final String roleType;
  final String status;
  final String? employeeNumber;
  final String? phone;
  final String? email;
  final num? salary;
  final String? hireDate;
  final String? statutContractuel;

  const HrStaff({
    required this.id,
    required this.firstName,
    required this.lastName,
    this.position,
    this.department,
    required this.roleType,
    required this.status,
    this.employeeNumber,
    this.phone,
    this.email,
    this.salary,
    this.hireDate,
    this.statutContractuel,
  });

  factory HrStaff.fromJson(Map<String, dynamic> json) => HrStaff(
        id: _s(json['id']) ?? '',
        firstName: _s(json['firstName']) ?? '',
        lastName: _s(json['lastName']) ?? '',
        position: _s(json['position']),
        department: _s(json['department']),
        roleType: _s(json['roleType']) ?? 'TEACHER',
        status: _s(json['status']) ?? 'ACTIVE',
        employeeNumber: _s(json['employeeNumber']),
        phone: _s(json['phone']),
        email: _s(json['email']),
        salary: json['salary'] == null ? null : _n(json['salary']),
        hireDate: _s(json['hireDate']),
        statutContractuel: _s(json['statutContractuel']),
      );

  String get fullName => '$firstName $lastName'.trim();
}

/// Demande de congé / absence.
class HrLeave {
  final String id;
  final String? staffId;
  final String? staffName;
  final String type;
  final String status;
  final String? startDate;
  final String? endDate;
  final String? reason;
  final int days;

  const HrLeave({
    required this.id,
    this.staffId,
    this.staffName,
    required this.type,
    required this.status,
    this.startDate,
    this.endDate,
    this.reason,
    required this.days,
  });

  factory HrLeave.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> staff =
        json['staff'] is Map<String, dynamic> ? json['staff'] as Map<String, dynamic> : const {};
    return HrLeave(
      id: _s(json['id']) ?? '',
      staffId: _s(staff['id'] ?? json['staffId']),
      staffName: _s(staff['fullName'] ??
          '${staff['firstName'] ?? ''} ${staff['lastName'] ?? ''}'
              .trim()) ??
          _s(json['staffName']),
      type: _s(json['type'] ?? json['leaveType']) ?? 'LEAVE',
      status: _s(json['status']) ?? 'PENDING',
      startDate: _s(json['startDate'] ?? json['startAt']),
      endDate: _s(json['endDate'] ?? json['endAt']),
      reason: _s(json['reason']),
      days: _i(json['days'] ?? json['totalDays']),
    );
  }
}

/// Entrée de présence du personnel.
class HrAttendance {
  final String id;
  final String? staffName;
  final String? date;
  final String status;
  final String? checkIn;
  final String? checkOut;

  const HrAttendance({
    required this.id,
    this.staffName,
    this.date,
    required this.status,
    this.checkIn,
    this.checkOut,
  });

  factory HrAttendance.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> staff =
        json['staff'] is Map<String, dynamic> ? json['staff'] as Map<String, dynamic> : const {};
    return HrAttendance(
      id: _s(json['id']) ?? '',
      staffName: _s(staff['fullName'] ??
          '${staff['firstName'] ?? ''} ${staff['lastName'] ?? ''}'
              .trim()) ??
          _s(json['staffName']),
      date: _s(json['date'] ?? json['attendanceDate']),
      status: _s(json['status']) ?? 'PRESENT',
      checkIn: _s(json['checkIn'] ?? json['checkInAt']),
      checkOut: _s(json['checkOut'] ?? json['checkOutAt']),
    );
  }
}

/// Affectation d'indemnité à un collaborateur.
class HrAllowance {
  final String id;
  final String? staffName;
  final String? typeName;
  final num amount;
  final String? periodLabel;
  final String status;

  const HrAllowance({
    required this.id,
    this.staffName,
    this.typeName,
    required this.amount,
    this.periodLabel,
    required this.status,
  });

  factory HrAllowance.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> staff =
        json['staff'] is Map<String, dynamic> ? json['staff'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> type =
        json['allowanceType'] is Map<String, dynamic> ? json['allowanceType'] as Map<String, dynamic> : const {};
    return HrAllowance(
      id: _s(json['id']) ?? '',
      staffName: _s(staff['fullName'] ??
          '${staff['firstName'] ?? ''} ${staff['lastName'] ?? ''}'
              .trim()) ??
          _s(json['staffName']),
      typeName: _s(type['name'] ?? json['allowanceTypeName'] ?? json['name']),
      amount: _n(json['amount']),
      periodLabel: _s(json['periodLabel'] ?? json['period']?['name']),
      status: _s(json['status']) ?? 'ACTIVE',
    );
  }
}

/// Période de paie.
class HrPayrollPeriod {
  final String id;
  final String? label;
  final String status;
  final int employeesCount;
  final num totalNet;
  final String? periodName;

  const HrPayrollPeriod({
    required this.id,
    this.label,
    required this.status,
    required this.employeesCount,
    required this.totalNet,
    this.periodName,
  });

  factory HrPayrollPeriod.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> period =
        json['period'] is Map<String, dynamic> ? json['period'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> summary =
        json['summary'] is Map<String, dynamic> ? json['summary'] as Map<String, dynamic> : const {};
    return HrPayrollPeriod(
      id: _s(json['id']) ?? '',
      label: _s(json['label'] ?? json['name'] ?? period['name']),
      status: _s(json['status']) ?? 'DRAFT',
      employeesCount: _i(summary['employeesCount'] ?? json['employeesCount'] ?? json['_count']?['items']),
      totalNet: _n(summary['totalNet'] ?? json['totalNet'] ?? json['netPayroll']),
      periodName: _s(period['name'] ?? json['periodName']),
    );
  }
}

/// Déclaration CNSS.
class HrCnssDeclaration {
  final String id;
  final String? periodLabel;
  final String status;
  final num base;
  final num employerShare;
  final num employeeShare;
  final int employeesCount;

  const HrCnssDeclaration({
    required this.id,
    this.periodLabel,
    required this.status,
    required this.base,
    required this.employerShare,
    required this.employeeShare,
    required this.employeesCount,
  });

  factory HrCnssDeclaration.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> period =
        json['period'] is Map<String, dynamic> ? json['period'] as Map<String, dynamic> : const {};
    return HrCnssDeclaration(
      id: _s(json['id']) ?? '',
      periodLabel: _s(json['periodLabel'] ?? period['name'] ?? json['period']?['label']),
      status: _s(json['status']) ?? 'DRAFT',
      base: _n(json['base'] ?? json['declarationBase']),
      employerShare: _n(json['employerShare'] ?? json['employerContribution']),
      employeeShare: _n(json['employeeShare'] ?? json['employeeContribution']),
      employeesCount: _i(json['employeesCount'] ?? json['_count']?['items']),
    );
  }
}

/// Offre d'emploi / candidat / entretien du Recrutement.
class HrRecruitmentItem {
  final String id;
  final String? title;
  final String? staffName;
  final String status;
  final String? createdAt;
  final String? position;

  const HrRecruitmentItem({
    required this.id,
    this.title,
    this.staffName,
    required this.status,
    this.createdAt,
    this.position,
  });

  factory HrRecruitmentItem.fromJson(Map<String, dynamic> json) => HrRecruitmentItem(
        id: _s(json['id']) ?? '',
        title: _s(json['title'] ?? json['jobTitle'] ?? json['position']),
        staffName: _s(json['fullName'] ??
            (json['firstName'] != null
                ? '${json['firstName'] ?? ''} ${json['lastName'] ?? ''}'.trim()
                : null)),
        status: _s(json['status']) ?? '',
        createdAt: _s(json['createdAt'] ?? json['appliedAt']),
        position: _s(json['position'] ?? json['department']),
      );
}

/// Affectation administrative (RH > Administration — staff_admin_assignments).
class HrAdminAssignment {
  final String id;
  final String adminRole;
  final String schoolLevelCode;
  final String? staffName;
  final bool isActive;

  const HrAdminAssignment({
    required this.id,
    required this.adminRole,
    required this.schoolLevelCode,
    this.staffName,
    required this.isActive,
  });

  factory HrAdminAssignment.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> staff =
        json['staff'] is Map<String, dynamic> ? json['staff'] as Map<String, dynamic> : const {};
    return HrAdminAssignment(
      id: _s(json['id']) ?? '',
      adminRole: _s(json['adminRole']) ?? '',
      schoolLevelCode: _s(json['schoolLevelCode']) ?? '',
      staffName: _s(staff['fullName'] ??
          '${staff['firstName'] ?? ''} ${staff['lastName'] ?? ''}'
              .trim()) ??
          _s(json['staffName']),
      isActive: json['isActive'] != false,
    );
  }
}

/// Barème de paie actif (Paramètres RH — payroll/rates/active).
class HrPayrollRates {
  final num cnssEmployerRate;
  final num cnssEmployeeRate;
  final num its1Rate;
  final num? its2Rate;
  final num? seniorityRate;

  const HrPayrollRates({
    required this.cnssEmployerRate,
    required this.cnssEmployeeRate,
    required this.its1Rate,
    this.its2Rate,
    this.seniorityRate,
  });

  factory HrPayrollRates.fromJson(Map<String, dynamic> json) => HrPayrollRates(
        cnssEmployerRate: _n(json['cnssEmployerRate'] ?? json['employerRate']),
        cnssEmployeeRate: _n(json['cnssEmployeeRate'] ?? json['employeeRate']),
        its1Rate: _n(json['itsRate1'] ?? json['itsRate'] ?? json['its1Rate']),
        its2Rate: json['itsRate2'] == null ? null : _n(json['itsRate2']),
        seniorityRate: json['seniorityRate'] == null ? null : _n(json['seniorityRate']),
      );
}

// ─── Helpers partagés ────────────────────────────────────────────────────────

String? _s(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

num _n(dynamic v) =>
    v is num ? v : (v is String ? num.tryParse(v.replaceAll(',', '.')) ?? 0 : 0);

int _i(dynamic v) => _n(v).toInt();

List<Map<String, dynamic>> _asMapList(dynamic data) {
  final List<dynamic> list = data is List
      ? data
      : (data is Map
          ? (data['data'] as List<dynamic>? ??
              data['items'] as List<dynamic>? ??
              data['results'] as List<dynamic>? ??
              const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

// ─── Repository ──────────────────────────────────────────────────────────────

class HrRepository {
  HrRepository(this._dio);

  final Dio _dio;

  // ── Tableau de bord (HROverview.tsx) ──
  Future<Map<String, dynamic>?> overviewDashboard(
    String tenantId,
    String yearId,
  ) =>
      _get('/hr/overview/dashboard',
          query: <String, dynamic>{'tenantId': tenantId, 'academicYearId': yearId});

  // ── Collaborateurs & contrats ──
  Future<List<HrStaff>> staff(String tenantId, {String? status}) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/hr/staff',
        query: <String, dynamic>{'tenantId': tenantId, 'status': status}));
    return rows.map(HrStaff.fromJson).toList();
  }

  Future<List<Map<String, dynamic>>> contracts(String tenantId) =>
      _list('/hr/contracts', query: <String, dynamic>{'tenantId': tenantId});

  // ── Congés & Absences ──
  Future<List<HrLeave>> leaveRequests(
    String tenantId, {
    String? status,
    String? staffId,
  }) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/hr/leaves/requests',
        query: <String, dynamic>{
          'tenantId': tenantId,
          'status': status,
          'staffId': staffId,
        }));
    return rows.map(HrLeave.fromJson).toList();
  }

  // ── Présences ──
  Future<List<HrAttendance>> attendance(
    String tenantId, {
    String? date,
    String? staffId,
  }) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/hr/attendance',
        query: <String, dynamic>{
          'tenantId': tenantId,
          'date': date,
          'staffId': staffId,
        }));
    return rows.map(HrAttendance.fromJson).toList();
  }

  Future<Map<String, dynamic>?> attendanceStatistics(
    String tenantId, {
    String? staffId,
  }) =>
      _get('/hr/attendance/statistics',
          query: <String, dynamic>{'tenantId': tenantId, 'staffId': staffId});

  // ── Indemnités ──
  Future<List<Map<String, dynamic>>> allowanceTypes(String tenantId) =>
      _list('/hr/allowances/types', query: <String, dynamic>{'tenantId': tenantId});

  Future<List<HrAllowance>> allowanceAssignments(String tenantId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/hr/allowances/assignments',
        query: <String, dynamic>{'tenantId': tenantId}));
    return rows.map(HrAllowance.fromJson).toList();
  }

  // ── Paie ──
  Future<List<HrPayrollPeriod>> payrollPeriods(String tenantId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/hr/payroll/periods',
        query: <String, dynamic>{'tenantId': tenantId}));
    return rows.map(HrPayrollPeriod.fromJson).toList();
  }

  Future<Map<String, dynamic>?> payrollStatistics(
    String tenantId,
    String yearId,
  ) =>
      _get('/hr/payroll/statistics',
          query: <String, dynamic>{'tenantId': tenantId, 'academicYearId': yearId});

  // ── CNSS & Cotisations ──
  Future<List<HrCnssDeclaration>> cnssDeclarations(String tenantId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/hr/cnss/declarations',
        query: <String, dynamic>{'tenantId': tenantId}));
    return rows.map(HrCnssDeclaration.fromJson).toList();
  }

  Future<Map<String, dynamic>?> cnssRates(String tenantId, String countryCode) =>
      _get('/hr/cnss/rates/active',
          query: <String, dynamic>{'tenantId': tenantId, 'countryCode': countryCode});

  // ── Recrutement ──
  Future<List<HrRecruitmentItem>> recruitmentJobs(String tenantId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/hr/recruitment/jobs',
        query: <String, dynamic>{'tenantId': tenantId}));
    return rows.map(HrRecruitmentItem.fromJson).toList();
  }

  Future<List<HrRecruitmentItem>> recruitmentCandidates(String tenantId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/hr/recruitment/candidates',
        query: <String, dynamic>{'tenantId': tenantId}));
    return rows.map(HrRecruitmentItem.fromJson).toList();
  }

  Future<List<HrRecruitmentItem>> recruitmentInterviews(String tenantId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/hr/recruitment/interviews',
        query: <String, dynamic>{'tenantId': tenantId}));
    return rows.map(HrRecruitmentItem.fromJson).toList();
  }

  /// Profil recruteur (Recruteur — config identité + signature candidats).
  Future<Map<String, dynamic>?> recruiterProfile(String tenantId) =>
      _get('/hr/recruitment/recruiter-profile',
          query: <String, dynamic>{'tenantId': tenantId});

  // ── Administration (affectations administratives + cachets) ──
  Future<List<HrAdminAssignment>> adminAssignments(String yearId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/staff-admin-assignments',
        query: <String, dynamic>{'academicYearId': yearId}));
    return rows.map(HrAdminAssignment.fromJson).toList();
  }

  // ── Rapports (analytics RH) ──
  Future<Map<String, dynamic>?> overviewAnalytics(
    String tenantId,
    String yearId,
  ) =>
      _get('/hr/overview/analytics',
          query: <String, dynamic>{'tenantId': tenantId, 'academicYearId': yearId});

  // ── Paramètres (barèmes paie + contrats) ──
  Future<HrPayrollRates?> payrollRates(String tenantId) async {
    final dynamic data = await _getRaw('/hr/payroll/rates/active',
        query: <String, dynamic>{'tenantId': tenantId});
    if (data is Map<String, dynamic>) {
      final dynamic inner = data['rates'] ?? data['data'] ?? data;
      if (inner is Map<String, dynamic>) return HrPayrollRates.fromJson(inner);
    }
    return null;
  }

  Future<Map<String, dynamic>?> contractSettings(String tenantId) =>
      _get('/hr/contracts/settings',
          query: <String, dynamic>{'tenantId': tenantId});

  // ── Helpers privés ──
  Future<List<Map<String, dynamic>>> _list(String path,
      {Map<String, dynamic> query = const <String, dynamic>{}}) async {
    final dynamic data = await _getRaw(path, query: query);
    return _asMapList(data);
  }

  Future<Map<String, dynamic>?> _get(String path,
      {Map<String, dynamic> query = const <String, dynamic>{}}) async {
    final dynamic data = await _getRaw(path, query: query);
    return data is Map<String, dynamic> ? data : null;
  }

  Future<dynamic> _getRaw(String path,
      {Map<String, dynamic> query = const <String, dynamic>{}}) async {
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

  Map<String, dynamic> _clean(Map<String, dynamic> query) {
    final Map<String, dynamic> out = <String, dynamic>{};
    query.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }
}
