import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../../core/api/api_exception.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository du module Personnel, RH & Paie — appelle les MÊMES endpoints
// NestJS que le web (`hr/overview`, `hr/staff`, `hr/contracts`,
// `hr/leaves`, `hr/attendance`, `hr/allowances`, `hr/payroll`, `hr/cnss`,
// `hr/recruitment`, `hr/taxes`, `staff-admin-assignments`).
// Échec silencieux en LECTURE (section vide), comme le web ; erreur
// explicite (ApiException — message FR prêt à afficher) en ÉCRITURE.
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
  final String? contractType;
  final String? contractId;
  final String? contractStatus;
  final String? terminationType;
  final String? cnssNumber;
  final String? gender;
  final String? address;
  final String? nationality;

  // ⭐ 2026-12-21 — SÉPARATION PAR NIVEAU (miroir web level-separation.tsx) :
  //    GET /hr/staff inclut schoolLevel { id, name, code } — base de la
  //    catégorisation « Maternelle & Primaire » vs « Secondaire ».
  final String? schoolLevelName;
  final String? schoolLevelCode;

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
    this.contractType,
    this.contractId,
    this.contractStatus,
    this.terminationType,
    this.cnssNumber,
    this.gender,
    this.address,
    this.nationality,
    this.schoolLevelName,
    this.schoolLevelCode,
  });

  factory HrStaff.fromJson(Map<String, dynamic> json) {
    final List<Map<String, dynamic>> contracts = _asMapList(json['contracts']);
    final Map<String, dynamic> contract =
        contracts.isNotEmpty ? contracts.first : const <String, dynamic>{};
    final Map<String, dynamic> schoolLevel =
        json['schoolLevel'] is Map<String, dynamic>
            ? json['schoolLevel'] as Map<String, dynamic>
            : const <String, dynamic>{};
    return HrStaff(
      id: _s(json['id']) ?? '',
      firstName: _s(json['firstName']) ?? '',
      lastName: _s(json['lastName']) ?? '',
      position: _s(json['position']),
      department: _s(json['department']),
      roleType: _s(json['roleType']) ?? 'TEACHER',
      status: _s(json['status']) ?? 'ACTIVE',
      employeeNumber: _s(json['tenantMatricule'] ?? json['employeeNumber']),
      phone: _s(json['phone']),
      email: _s(json['email']),
      salary: json['salary'] == null ? null : _n(json['salary']),
      hireDate: _s(json['hireDate']),
      statutContractuel: _s(json['statutContractuel']),
      contractType: _s(contract['contractType'] ?? json['contractType']),
      contractId: _s(contract['id']),
      contractStatus: _s(contract['status']),
      terminationType: _s(json['terminationType']),
      cnssNumber: _s(json['cnssNumber']),
      gender: _s(json['gender']),
      address: _s(json['address']),
      nationality: _s(json['nationality']),
      schoolLevelName: _s(schoolLevel['name']),
      schoolLevelCode: _s(schoolLevel['code']),
    );
  }

  String get fullName => '$firstName $lastName'.trim();
}

/// Contrat de travail (GET /hr/contracts — miroir ContractsWorkspace).
class HrContract {
  final String id;
  final String? staffId;
  final String? staffName;
  final String? contractType;
  final String status;
  final String? startDate;
  final String? endDate;
  final num? baseSalary;
  final String? statutContractuel;

  const HrContract({
    required this.id,
    this.staffId,
    this.staffName,
    this.contractType,
    required this.status,
    this.startDate,
    this.endDate,
    this.baseSalary,
    this.statutContractuel,
  });

  factory HrContract.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> staff =
        json['staff'] is Map<String, dynamic> ? json['staff'] as Map<String, dynamic> : const {};
    return HrContract(
      id: _s(json['id']) ?? '',
      staffId: _s(staff['id'] ?? json['staffId']),
      staffName: _s(staff['fullName'] ??
          '${staff['firstName'] ?? ''} ${staff['lastName'] ?? ''}'.trim()),
      contractType: _s(json['contractType']),
      status: _s(json['status']) ?? 'PENDING',
      startDate: _s(json['startDate']),
      endDate: _s(json['endDate']),
      baseSalary: json['baseSalary'] == null ? null : _n(json['baseSalary']),
      statutContractuel: _s(json['statutContractuel']),
    );
  }
}

/// Ligne de paie d'un salarié dans une période (GET /hr/payroll/periods/:id).
class HrPayrollItem {
  final String id;
  final String? staffId;
  final String? staffName;
  final String? position;
  final String status;
  final num netSalary;
  final num grossSalary;
  final String? matricule;

  const HrPayrollItem({
    required this.id,
    this.staffId,
    this.staffName,
    this.position,
    required this.status,
    required this.netSalary,
    required this.grossSalary,
    this.matricule,
  });

  factory HrPayrollItem.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> staff =
        json['staff'] is Map<String, dynamic> ? json['staff'] as Map<String, dynamic> : const {};
    return HrPayrollItem(
      id: _s(json['id']) ?? '',
      staffId: _s(staff['id'] ?? json['staffId']),
      staffName: _s(staff['fullName'] ??
          '${staff['firstName'] ?? ''} ${staff['lastName'] ?? ''}'.trim()) ??
          _s(json['staffName']),
      position: _s(staff['position']),
      status: _s(json['status'] ?? json['paymentStatus']) ?? 'DRAFT',
      netSalary: _n(json['netSalary'] ?? json['netPay']),
      grossSalary: _n(json['grossSalary'] ?? json['grossPay']),
      matricule: _s(staff['tenantMatricule'] ?? staff['employeeNumber']),
    );
  }
}

/// État de la fiche du PROMOTEUR (GET /hr/staff/promoter-status).
class HrPromoterStatus {
  final bool exists;
  final bool active;
  final String? promoterId;
  final String? promoterName;

  const HrPromoterStatus({
    required this.exists,
    required this.active,
    this.promoterId,
    this.promoterName,
  });

  factory HrPromoterStatus.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> promoter =
        json['promoter'] is Map<String, dynamic> ? json['promoter'] as Map<String, dynamic> : const {};
    return HrPromoterStatus(
      exists: json['exists'] == true,
      active: json['active'] == true,
      promoterId: _s(promoter['id']),
      promoterName: _s('${promoter['firstName'] ?? ''} ${promoter['lastName'] ?? ''}'.trim()),
    );
  }
}

/// Candidature (GET /hr/recruitment/applications — statut pipeline).
class HrApplicationItem {
  final String id;
  final String? candidateName;
  final String? jobTitle;
  final String status;
  final String? review;
  final String? createdAt;

  const HrApplicationItem({
    required this.id,
    this.candidateName,
    this.jobTitle,
    required this.status,
    this.review,
    this.createdAt,
  });

  factory HrApplicationItem.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> candidate =
        json['candidate'] is Map<String, dynamic> ? json['candidate'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> job =
        json['job'] is Map<String, dynamic> ? json['job'] as Map<String, dynamic> : const {};
    return HrApplicationItem(
      id: _s(json['id']) ?? '',
      candidateName: _s('${candidate['firstName'] ?? ''} ${candidate['lastName'] ?? ''}'.trim()),
      jobTitle: _s(job['title']),
      status: _s(json['status']) ?? 'NOUVEAU',
      review: _s(json['review']),
      createdAt: _s(json['createdAt']),
    );
  }
}

/// Déclaration fiscale (GET /hr/taxes/declarations — IST / CNSS / AIB…).
class HrTaxDeclaration {
  final String id;
  final String type;
  final String? period;
  final String status;
  final num amountDue;

  const HrTaxDeclaration({
    required this.id,
    required this.type,
    this.period,
    required this.status,
    required this.amountDue,
  });

  factory HrTaxDeclaration.fromJson(Map<String, dynamic> json) => HrTaxDeclaration(
        id: _s(json['id']) ?? '',
        type: _s(json['type'] ?? json['declarationType']) ?? '',
        period: _s(json['period'] ?? json['month']),
        status: _s(json['status']) ?? 'DRAFT',
        amountDue: _n(json['amountDue'] ?? json['amount'] ?? json['totalAmount']),
      );
}

/// Synthèse d'export CNSS (GET /hr/cnss/export).
class HrCnssSummary {
  final int declaredCount;
  final String? frequencyLabel;
  final String? nextDueDate;
  final num totalBase;

  const HrCnssSummary({
    required this.declaredCount,
    this.frequencyLabel,
    this.nextDueDate,
    required this.totalBase,
  });

  factory HrCnssSummary.fromJson(Map<String, dynamic> json) => HrCnssSummary(
        declaredCount: _i(json['effectif'] ?? json['declaredCount'] ?? json['count']),
        frequencyLabel: _s(json['frequencyLabel'] ?? json['frequency']),
        nextDueDate: _s(json['nextDueDate'] ?? json['dueDate']),
        totalBase: _n(json['totalBase'] ?? json['baseTotal']),
      );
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
  final String? staffId;
  final String? staffName;
  final String? date;
  final String status;
  final String? checkIn;
  final String? checkOut;

  const HrAttendance({
    required this.id,
    this.staffId,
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
      staffId: _s(staff['id'] ?? json['staffId']),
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

  /// includePromoter=true → le serveur CRÉE la fiche du PROMOTEUR si absente
  /// (LOT 225 — même auto-création que le web RH > Administration).
  Future<List<HrStaff>> staffWithPromoter(String tenantId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/hr/staff',
        query: <String, dynamic>{'tenantId': tenantId, 'includePromoter': 'true'}));
    return rows.map(HrStaff.fromJson).toList();
  }

  Future<List<HrContract>> contracts(String tenantId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/hr/contracts', query: <String, dynamic>{'tenantId': tenantId}));
    return rows.map(HrContract.fromJson).toList();
  }

  Future<List<HrApplicationItem>> recruitmentApplications(String tenantId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/hr/recruitment/applications',
        query: <String, dynamic>{'tenantId': tenantId}));
    return rows.map(HrApplicationItem.fromJson).toList();
  }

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

  // ════════════════════════════════════════════════════════════════════════
  // ÉCRITURES — mêmes routes que le web (BFF /api/hr/* → NestJS /hr/*).
  // Chaque méthode lève une [ApiException] avec message FR affichable.
  // ════════════════════════════════════════════════════════════════════════

  // ── Collaborateurs (staff-prisma.controller) ──
  Future<Map<String, dynamic>?> createStaff(Map<String, dynamic> payload) =>
      _write('POST', '/hr/staff', payload);

  Future<Map<String, dynamic>?> updateStaff(String id, Map<String, dynamic> payload) =>
      _write('PUT', '/hr/staff/$id', payload);

  /// Soft delete (statut → INACTIVE) ; le web n'expose pas de suppression
  /// dure dans les grilles RH → même comportement ici.
  Future<Map<String, dynamic>?> archiveStaff(String id) =>
      _write('DELETE', '/hr/staff/$id');

  Future<Map<String, dynamic>?> terminateStaff(String id, Map<String, dynamic> body) =>
      _write('POST', '/hr/staff/$id/terminate', body);

  Future<Map<String, dynamic>?> reactivateStaff(String id) =>
      _write('POST', '/hr/staff/$id/reactivate');

  Future<Map<String, dynamic>?> generateCredentials(String id) =>
      _write('POST', '/hr/staff/$id/generate-credentials');

  Future<Map<String, dynamic>?> uploadStaffPhoto(String id, String photoDataUrl) =>
      _write('POST', '/hr/staff/$id/upload-photo', <String, dynamic>{'photoDataUrl': photoDataUrl});

  Future<HrPromoterStatus?> promoterStatus(String tenantId) async {
    final Map<String, dynamic>? raw =
        await _get('/hr/staff/promoter-status', query: <String, dynamic>{'tenantId': tenantId});
    if (raw == null) return null;
    return HrPromoterStatus.fromJson(raw);
  }

  Future<Map<String, dynamic>?> togglePromoter(bool active) =>
      _write('POST', '/hr/staff/toggle-promoter', <String, dynamic>{'active': active});

  /// POST /hr/staff/:id/termination/generate-pdf?type=… → { pdfUrl }
  /// puis téléchargement du fichier hébergé (URL de stockage publique).
  Future<Uint8List?> terminationDocumentBytes(
    String tenantId,
    String staffId, {
    required String type,
  }) async {
    final Map<String, dynamic>? res = await _write(
      'POST',
      '/hr/staff/$staffId/termination/generate-pdf',
      null,
      <String, dynamic>{'tenantId': tenantId, 'type': type},
    );
    final String? pdfUrl = _s(res?['pdfUrl']);
    if (pdfUrl == null || pdfUrl.isEmpty) return null;
    try {
      final String target = pdfUrl.startsWith('http')
          ? pdfUrl
          : (pdfUrl.startsWith('/api') ? pdfUrl : '/api$pdfUrl');
      final Response<List<int>> res2 = await _dio.get<List<int>>(
        target,
        options: Options(responseType: ResponseType.bytes),
      );
      return res2.data == null ? null : Uint8List.fromList(res2.data!);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  // ── Contrats (contracts-prisma.controller) ──
  Future<Map<String, dynamic>?> createContract(Map<String, dynamic> payload) =>
      _write('POST', '/hr/contracts', payload);

  Future<Map<String, dynamic>?> updateContract(String id, Map<String, dynamic> payload) =>
      _write('PUT', '/hr/contracts/$id', payload);

  Future<Map<String, dynamic>?> terminateContract(
    String id, {
    required String reason,
    String? terminatedAt,
    String? terminationType,
  }) =>
      _write('PUT', '/hr/contracts/$id/terminate', <String, dynamic>{
        'reason': reason,
        'terminatedAt': terminatedAt,
        'terminationType': terminationType,
      });

  Future<Map<String, dynamic>?> deleteContract(String id) =>
      _write('DELETE', '/hr/contracts/$id');

  Future<Map<String, dynamic>?> contractSettingsUpdate(Map<String, dynamic> payload) =>
      _write('PUT', '/hr/contracts/settings', payload);

  // ── Congés (leaves-prisma.controller) ──
  Future<Map<String, dynamic>?> createLeaveRequest(Map<String, dynamic> payload) =>
      _write('POST', '/hr/leaves/requests', payload);

  Future<Map<String, dynamic>?> processLeaveRequest(
    String id, {
    required String status,
    String? rejectedReason,
  }) =>
      _write('PUT', '/hr/leaves/requests/$id/process', <String, dynamic>{
        'status': status,
        'rejectedReason': rejectedReason,
      });

  Future<Map<String, dynamic>?> deleteLeaveRequest(String id) =>
      _write('DELETE', '/hr/leaves/requests/$id');

  // ── Présences (attendance-prisma.controller) ──
  Future<Map<String, dynamic>?> recordAttendance(Map<String, dynamic> payload) =>
      _write('POST', '/hr/attendance', payload);

  Future<Map<String, dynamic>?> updateAttendance(String id, Map<String, dynamic> payload) =>
      _write('PUT', '/hr/attendance/$id', payload);

  Future<Map<String, dynamic>?> deleteAttendance(String id) =>
      _write('DELETE', '/hr/attendance/$id');

  // ── Indemnités (allowances-prisma.controller) ──
  Future<Map<String, dynamic>?> createAllowanceType(Map<String, dynamic> payload) =>
      _write('POST', '/hr/allowances/types', payload);

  Future<Map<String, dynamic>?> updateAllowanceType(String id, Map<String, dynamic> payload) =>
      _write('PUT', '/hr/allowances/types/$id', payload);

  Future<Map<String, dynamic>?> deleteAllowanceType(String id) =>
      _write('DELETE', '/hr/allowances/types/$id');

  Future<Map<String, dynamic>?> assignAllowance(Map<String, dynamic> payload) =>
      _write('POST', '/hr/allowances/assignments', payload);

  Future<Map<String, dynamic>?> updateAllowanceAssignment(String id, Map<String, dynamic> payload) =>
      _write('PUT', '/hr/allowances/assignments/$id', payload);

  Future<Map<String, dynamic>?> deleteAllowanceAssignment(String id) =>
      _write('DELETE', '/hr/allowances/assignments/$id');

  // ── Paie (payroll-prisma.controller) ──
  Future<Map<String, dynamic>?> createPayrollPeriod(Map<String, dynamic> payload) =>
      _write('POST', '/hr/payroll/periods', payload);

  Future<Map<String, dynamic>?> payrollPeriod(String tenantId, String periodId) =>
      _get('/hr/payroll/periods/$periodId', query: <String, dynamic>{'tenantId': tenantId});

  Future<Map<String, dynamic>?> generatePayrolls(String tenantId, String periodId, String yearId) =>
      _write('POST', '/hr/payroll/periods/$periodId/generate', null,
          <String, dynamic>{'tenantId': tenantId, 'academicYearId': yearId});

  Future<Map<String, dynamic>?> calculatePeriod(String tenantId, String periodId, String yearId) =>
      _write('POST', '/hr/payroll/periods/$periodId/calculate', null,
          <String, dynamic>{'tenantId': tenantId, 'academicYearId': yearId});

  Future<Map<String, dynamic>?> validateAllPayrollItems(String tenantId, String periodId, String yearId) =>
      _write('POST', '/hr/payroll/periods/$periodId/validate-all', <String, dynamic>{
        // Paramètre optionnel côté backend — omis si aucune année active.
        if (yearId.isNotEmpty) 'academicYearId': yearId,
      }, <String, dynamic>{'tenantId': tenantId});

  Future<Map<String, dynamic>?> calculatePayrollItem(String tenantId, String itemId, String yearId) =>
      _write('POST', '/hr/payroll/items/$itemId/calculate', null,
          <String, dynamic>{'tenantId': tenantId, 'academicYearId': yearId});

  /// POST /hr/payroll/items/:id/manual-validate — body { academicYearId, note? }
  /// requis par le backend (validation manuelle « payé en espèces »).
  Future<Map<String, dynamic>?> manualValidatePayrollItem(String tenantId, String itemId, String yearId) =>
      _write('POST', '/hr/payroll/items/$itemId/manual-validate', <String, dynamic>{
        'academicYearId': yearId,
      }, <String, dynamic>{'tenantId': tenantId});

  // ── CNSS (cnss-prisma.controller) ──
  Future<Map<String, dynamic>?> createCnssDeclaration(Map<String, dynamic> payload) =>
      _write('POST', '/hr/cnss/declarations', payload);

  /// PUT /hr/cnss/declarations/:id/finalize — body { status, ... } requis par
  /// le backend ('SUBMITTED' verrouille la déclaration, 'PAID' après règlement).
  Future<Map<String, dynamic>?> finalizeCnssDeclaration(
    String tenantId,
    String id, {
    required String status,
    String? paymentReference,
  }) =>
      _write('PUT', '/hr/cnss/declarations/$id/finalize', <String, dynamic>{
        'status': status,
        'paymentReference': paymentReference,
      }, <String, dynamic>{'tenantId': tenantId});

  Future<HrCnssSummary?> cnssExportSummary(String tenantId) async {
    final Map<String, dynamic>? data =
        await _get('/hr/cnss/export', query: <String, dynamic>{'tenantId': tenantId});
    if (data == null) return null;
    return HrCnssSummary.fromJson(data);
  }

  // ── Recrutement (recruitment.controller) ──
  Future<Map<String, dynamic>?> createJob(Map<String, dynamic> payload) =>
      _write('POST', '/hr/recruitment/jobs', payload);

  Future<Map<String, dynamic>?> updateJob(String id, Map<String, dynamic> payload) =>
      _write('PUT', '/hr/recruitment/jobs/$id', payload);

  Future<Map<String, dynamic>?> deactivateJob(String id) =>
      _write('PUT', '/hr/recruitment/jobs/$id/deactivate');

  Future<Map<String, dynamic>?> republishJob(String id) =>
      _write('PUT', '/hr/recruitment/jobs/$id/republish');

  Future<Map<String, dynamic>?> deleteJob(String id) =>
      _write('DELETE', '/hr/recruitment/jobs/$id');

  Future<Map<String, dynamic>?> createInterview(Map<String, dynamic> payload) =>
      _write('POST', '/hr/recruitment/interviews', payload);

  Future<Map<String, dynamic>?> deleteInterview(String id) =>
      _write('DELETE', '/hr/recruitment/interviews/$id');

  Future<Map<String, dynamic>?> updateApplicationStatus(
    String id, {
    required String status,
    String? review,
  }) =>
      _write('PUT', '/hr/recruitment/applications/$id/status', <String, dynamic>{
        'status': status,
        'review': review,
      });

  Future<Map<String, dynamic>?> updateRecruiterProfile(Map<String, dynamic> payload) =>
      _write('PUT', '/hr/recruitment/recruiter-profile', payload);

  // ── Affectations administratives (staff-admin-assignment.controller) ──
  Future<Map<String, dynamic>?> createAdminAssignment(Map<String, dynamic> payload) =>
      _write('POST', '/staff-admin-assignments', payload);

  Future<Map<String, dynamic>?> updateAdminAssignment(String id, Map<String, dynamic> payload) =>
      _write('PUT', '/staff-admin-assignments/$id', payload);

  Future<Map<String, dynamic>?> deleteAdminAssignment(String id) =>
      _write('DELETE', '/staff-admin-assignments/$id');

  // ── Taxes & déclarations (taxes.controller) ──
  Future<List<HrTaxDeclaration>> taxDeclarations(String yearId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/hr/taxes/declarations',
        query: <String, dynamic>{'academicYearId': yearId}));
    return rows.map(HrTaxDeclaration.fromJson).toList();
  }

  // ── Helpers d'écriture ──
  Future<Map<String, dynamic>?> _write(
    String method,
    String path, [
    Object? body,
    Map<String, dynamic> query = const <String, dynamic>{},
  ]) async {
    try {
      final Response<dynamic> res = await _dio.request<dynamic>(
        path,
        data: body,
        queryParameters: _clean(query),
        options: Options(method: method),
      );
      return res.data is Map<String, dynamic> ? res.data as Map<String, dynamic> : null;
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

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
