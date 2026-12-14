import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../../core/api/api_exception.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository « CNSS & Cotisations » — parité web (CnssWorkspace : 11 sous-
// onglets + composants taxes IrppDeclarationView / VpsDeclarationView /
// AibDeclarationView / CnssDeclarationView / TaxDeclarations /
// FinancialStatements / PayrollManagement / StaffFiscalManagement /
// VacatairesView).
//   • POST /hr/taxes/declarations/sync-all          — sync auto à l'ouverture
//   • POST /hr/taxes/declarations/ist/generate      — IRPP + VPS (décl. IST)
//   • POST /hr/taxes/declarations/cnss/generate     — CNSS trimestrielle
//   • POST /hr/taxes/declarations/aib/generate      — AIB
//   • PUT  /hr/taxes/declarations/:id/status        — workflow (PAID inclus)
//   • GET  /hr/taxes/declarations?type=             — listes par type
//   • GET  /hr/taxes/declarations/:id/pdf           — PDF de déclaration
//   • GET  /hr/taxes/dashboard                      — tableau de bord
//   • GET  /hr/taxes/staff-fiscal                   — annuaire fiscal
//   • GET  /hr/taxes/payroll/payslips               — états de paiement
//   • POST /hr/taxes/payroll/generate               — génération fiches fiscales
//   • GET  /hr/taxes/report-header                  — page de garde (Fiche)
//   • PUT  /hr/taxes/report-header                  — enregistrement R1-R4
//   • GET  /hr/taxes/financial-notes (+ PUT :id)    — notes annexes SYSCOHADA
//   • GET  /hr/taxes/settings · PUT settings        — paramètres fiscaux
// Échec silencieux en LECTURE, [ApiException] FR en ÉCRITURE — même contrat
// que HrRepository. Workflow : DRAFT → SUBMITTED (Soumettre) → PAID (Marquer
// payée) — PUT declarations/:id/status.
// ═══════════════════════════════════════════════════════════════════════════

/// Déclaration fiscale (GET /hr/taxes/declarations — IST/IRPP+VPS/CNSS/AIB).
class HrTaxDeclRow {
  final String id;
  final String type; // IST | CNSS | AIB
  final String? period; // YYYY-MM (ou trimestre)
  final String status; // DRAFT | SUBMITTED | PAID
  final num totalAmount;
  final Map<String, dynamic> data; // { irpp, vps, vpsRate, irppRate, … }
  final String? notes;
  final String? submittedAt;
  final String? paidAt;

  const HrTaxDeclRow({
    required this.id,
    required this.type,
    this.period,
    required this.status,
    required this.totalAmount,
    required this.data,
    this.notes,
    this.submittedAt,
    this.paidAt,
  });

  factory HrTaxDeclRow.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> d =
        json['data'] is Map<String, dynamic> ? json['data'] as Map<String, dynamic> : const <String, dynamic>{};
    return HrTaxDeclRow(
      id: cS(json['id']) ?? '',
      type: (cS(json['type'] ?? json['declarationType']) ?? '').toUpperCase(),
      period: cS(json['period'] ?? json['month']),
      status: (cS(json['status']) ?? 'DRAFT').toUpperCase(),
      totalAmount: cN(json['totalAmount'] ?? json['amountDue'] ?? json['amount']),
      data: d,
      notes: cS(json['notes']),
      submittedAt: cS(json['submittedAt']),
      paidAt: cS(json['paidAt']),
    );
  }

  // Valeurs IRPP / VPS portées par la déclaration IST (miroir web
  // IrppDeclarationView / VpsDeclarationView — « IRPP is part of IST »).
  num get irpp => cN(data['irpp']);
  num get vps => cN(data['vps']);
  num get istTotal => cN(data['totalIST']);
  bool get isDraft => status == 'DRAFT';
  bool get isSubmitted => status == 'SUBMITTED';
  bool get isPaid => status == 'PAID';
}

/// Tableau de bord fiscal (GET /hr/taxes/dashboard — statistiques réelles).
class HrTaxDashboard {
  final num masseSalariale;
  final num netVerse;
  final num cnssOuvriere;
  final num cnssPatronale;
  final int permanents;
  final int vacataires;
  final int effectifTotal;
  final num totalTax;
  final int declarationsCount;
  final int pendingDeclarations;
  final int lignesDePaie;

  const HrTaxDashboard({
    required this.masseSalariale,
    required this.netVerse,
    required this.cnssOuvriere,
    required this.cnssPatronale,
    required this.permanents,
    required this.vacataires,
    required this.effectifTotal,
    required this.totalTax,
    required this.declarationsCount,
    required this.pendingDeclarations,
    required this.lignesDePaie,
  });

  factory HrTaxDashboard.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> cnss =
        json['cotisationsCnss'] is Map<String, dynamic>
            ? json['cotisationsCnss'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final Map<String, dynamic> effectif =
        json['effectif'] is Map<String, dynamic>
            ? json['effectif'] as Map<String, dynamic>
            : const <String, dynamic>{};
    return HrTaxDashboard(
      masseSalariale: cN(json['masseSalariale']),
      netVerse: cN(json['netVerse']),
      cnssOuvriere: cN(cnss['ouvriere']),
      cnssPatronale: cN(cnss['patronale']),
      permanents: cI(effectif['permanents']),
      vacataires: cI(effectif['vacataires']),
      effectifTotal: cI(effectif['total']),
      totalTax: cN(json['totalTax']),
      declarationsCount: cI(json['declarationsCount']),
      pendingDeclarations: cI(json['pendingDeclarations']),
      lignesDePaie: cI(json['lignesDePaie']),
    );
  }
}

/// Rangée de l'annuaire fiscal (GET /hr/taxes/staff-fiscal — Personnel).
class HrStaffFiscalRow {
  final String id;
  final String? displayName;
  final String? position;
  final num salary;
  final String? cnssNumber;
  final String? ifuNumber;
  final String? contractType;
  final String? matricule;
  final String? hireDate;
  final String staffType; // PERMANENT | VACATAIRE

  const HrStaffFiscalRow({
    required this.id,
    this.displayName,
    this.position,
    required this.salary,
    this.cnssNumber,
    this.ifuNumber,
    this.contractType,
    this.matricule,
    this.hireDate,
    required this.staffType,
  });

  factory HrStaffFiscalRow.fromJson(Map<String, dynamic> json) => HrStaffFiscalRow(
        id: cS(json['id']) ?? '',
        displayName: cS(json['displayName'] ?? json['fullName']),
        position: cS(json['position'] ?? json['grade']),
        salary: cN(json['salary']),
        cnssNumber: cS(json['cnssNumber']) ?? cS(json['employeeCNSS']?['cnssNumber']),
        ifuNumber: cS(json['ifuNumber']),
        contractType: cS(json['contractType']),
        matricule: cS(json['tenantMatricule'] ?? json['employeeNumber']),
        hireDate: cS(json['hireDate']),
        staffType: cS(json['staffType']) ?? 'VACATAIRE',
      );

  bool get isPermanent => staffType.toUpperCase() == 'PERMANENT';
}

/// État de paiement / fiche fiscale (GET /hr/taxes/payroll/payslips).
class HrPayslipRow {
  final String id;
  final String? staffName;
  final String? period;
  final num salaireBrut;
  final num cnssOuvriere;
  final num cnssPatronale;
  final num irpp;
  final num netAPayer;
  final String? staffType;
  final String? documentType;

  const HrPayslipRow({
    required this.id,
    this.staffName,
    this.period,
    required this.salaireBrut,
    required this.cnssOuvriere,
    required this.cnssPatronale,
    required this.irpp,
    required this.netAPayer,
    this.staffType,
    this.documentType,
  });

  factory HrPayslipRow.fromJson(Map<String, dynamic> json) => HrPayslipRow(
        id: cS(json['id']) ?? '',
        staffName: cS(json['staffName'] ?? json['displayName'] ??
            '${json['firstName'] ?? ''} ${json['lastName'] ?? ''}'.trim()),
        period: cS(json['period']),
        salaireBrut: cN(json['salaireBrut'] ?? json['grossSalary']),
        cnssOuvriere: cN(json['cnssOuvriere']),
        cnssPatronale: cN(json['cnssPatronale']),
        irpp: cN(json['irpp'] ?? json['ist']),
        netAPayer: cN(json['netAPayer'] ?? json['netSalary']),
        staffType: cS(json['staffType']),
        documentType: cS(json['documentType']),
      );
}

// ─── Helpers partagés (style hr_repository.dart — préfixe c) ────────────────

String? cS(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

num cN(dynamic v) =>
    v is num ? v : (v is String ? num.tryParse(v.replaceAll(',', '.')) ?? 0 : 0);

int cI(dynamic v) => cN(v).toInt();

List<Map<String, dynamic>> cAsMapList(dynamic data) {
  final List<dynamic> list = data is List
      ? data
      : (data is Map
          ? (data['data'] as List<dynamic>? ??
              data['items'] as List<dynamic>? ??
              const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

class HrCnssApi {
  HrCnssApi(this._dio);

  final Dio _dio;

  // ════════════════════════════════════════════════════════════════════════
  // LECTURES (échec silencieux)
  // ════════════════════════════════════════════════════════════════════════

  /// Liste des déclarations par type (GET /hr/taxes/declarations?type=).
  Future<List<HrTaxDeclRow>> declarations(String yearId, {String? type}) async {
    final dynamic data = await _getRaw('/hr/taxes/declarations',
        query: <String, dynamic>{'academicYearId': yearId, 'type': type});
    return cAsMapList(data).map(HrTaxDeclRow.fromJson).toList();
  }

  /// Tableau de bord fiscal (GET /hr/taxes/dashboard?academicYearId=).
  Future<HrTaxDashboard?> dashboard(String yearId) async {
    final dynamic data = await _getRaw('/hr/taxes/dashboard',
        query: <String, dynamic>{'academicYearId': yearId});
    return data is Map<String, dynamic> ? HrTaxDashboard.fromJson(data) : null;
  }

  /// Annuaire fiscal (GET /hr/taxes/staff-fiscal).
  Future<List<HrStaffFiscalRow>> staffFiscal(String tenantId) async {
    final dynamic data =
        await _getRaw('/hr/taxes/staff-fiscal', query: <String, dynamic>{'tenantId': tenantId});
    return cAsMapList(data).map(HrStaffFiscalRow.fromJson).toList();
  }

  /// États de paiement (GET /hr/taxes/payroll/payslips?staffType=).
  Future<List<HrPayslipRow>> payslips(
    String yearId,
    String period, {
    String? staffType,
  }) async {
    final dynamic data = await _getRaw('/hr/taxes/payroll/payslips',
        query: <String, dynamic>{
          'academicYearId': yearId,
          'period': period,
          'staffType': staffType,
        });
    return cAsMapList(data).map(HrPayslipRow.fromJson).toList();
  }

  /// Page de garde des états financiers (GET /hr/taxes/report-header — Fiche).
  Future<Map<String, dynamic>?> reportHeader(String yearId) =>
      _get('/hr/taxes/report-header',
          query: <String, dynamic>{'academicYearId': yearId});

  /// ⭐ 2026-12-14 (parité web ReportHeader.tsx) — PUT /hr/taxes/report-header
  /// : enregistrement de la page de garde + fiches R1-R4 (Fiche, onglet CNSS).
  Future<void> updateReportHeader(String yearId, Map<String, dynamic> data) =>
      _write('PUT', '/hr/taxes/report-header',
          <String, dynamic>{'academicYearId': yearId, 'data': data});

  /// ⭐ 2026-12-14 (parité web FinancialNotes.tsx) — GET
  /// /hr/taxes/financial-notes : lignes des notes annexes SYSCOHADA (36
  /// notes, groupées par noteCode, colonnes optionnelles dans metadata).
  Future<List<Map<String, dynamic>>> financialNotes(String yearId) async {
    final dynamic data = await _getRaw('/hr/taxes/financial-notes',
        query: <String, dynamic>{'academicYearId': yearId});
    return data is List
        ? data.whereType<Map<String, dynamic>>().toList()
        : const <Map<String, dynamic>>[];
  }

  /// ⭐ PUT /hr/taxes/financial-notes/:id — montants Exercice N / N-1 d'une
  /// ligne. Les colonnes custom (metadata) sont en lecture seule côté
  /// serveur — identique au web (DTO : amountN, amountN1 uniquement).
  Future<void> updateFinancialNoteLine(String id, num? amountN, num? amountN1) =>
      _write('PUT', '/hr/taxes/financial-notes/$id',
          <String, dynamic>{'amountN': amountN, 'amountN1': amountN1});

  /// Paramètres fiscaux (GET /hr/taxes/settings — barèmes CNSS/IST/AIB).
  Future<Map<String, dynamic>?> settings() => _get('/hr/taxes/settings');

  /// PDF d'une déclaration (GET /hr/taxes/declarations/:id/pdf — types IST,
  /// CNSS et AIB supportés côté serveur).
  Future<Uint8List?> declarationPdfBytes(String id) async {
    try {
      final Response<List<int>> res = await _dio.get<List<int>>(
        '/hr/taxes/declarations/$id/pdf',
        options: Options(responseType: ResponseType.bytes),
      );
      return res.data == null ? null : Uint8List.fromList(res.data!);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  // ════════════════════════════════════════════════════════════════════════
  // ÉCRITURES ([ApiException] FR)
  // ════════════════════════════════════════════════════════════════════════

  /// POST /hr/taxes/declarations/sync-all — sync auto à l'ouverture
  /// (alimente IST/IRPP/VPS, AIB, CNSS trimestrielle + fiches fiscales).
  Future<Map<String, dynamic>?> syncAll(String tenantId, String yearId) =>
      _write('POST', '/hr/taxes/declarations/sync-all',
          <String, dynamic>{'academicYearId': yearId, 'tenantId': tenantId},
          <String, dynamic>{'tenantId': tenantId});

  /// POST /hr/taxes/declarations/ist/generate — génère la déclaration IST du
  /// mois : porte l'IRPP (somme des ITS retenus) ET la VPS (miroir web — les
  /// vues IRPP et VPS appellent TOUTES DEUX ce même endpoint).
  Future<Map<String, dynamic>?> generateIst(
          String tenantId, String yearId, String period) =>
      _write('POST', '/hr/taxes/declarations/ist/generate',
          <String, dynamic>{
            'academicYearId': yearId,
            'period': period,
            'tenantId': tenantId,
          },
          <String, dynamic>{'tenantId': tenantId});

  /// POST /hr/taxes/declarations/cnss/generate — CNSS trimestrielle nominative.
  Future<Map<String, dynamic>?> generateCnss(
          String tenantId, String yearId, String period) =>
      _write('POST', '/hr/taxes/declarations/cnss/generate',
          <String, dynamic>{
            'academicYearId': yearId,
            'period': period,
            'tenantId': tenantId,
          },
          <String, dynamic>{'tenantId': tenantId});

  /// POST /hr/taxes/declarations/aib/generate — AIB du mois (bases achats /
  /// prestations, miroir web : 0 par défaut).
  Future<Map<String, dynamic>?> generateAib(
          String tenantId, String yearId, String period) =>
      _write('POST', '/hr/taxes/declarations/aib/generate',
          <String, dynamic>{
            'academicYearId': yearId,
            'period': period,
            'tenantId': tenantId,
            'baseAchats': 0,
            'basePrestations': 0,
          },
          <String, dynamic>{'tenantId': tenantId});

  /// PUT /hr/taxes/declarations/:id/status — workflow Générer → Soumettre →
  /// Marquer payée (statut PAID exposé comme sur le web TaxDeclarations).
  Future<Map<String, dynamic>?> updateStatus(String id,
      {required String status, String? notes}) =>
      _write('PUT', '/hr/taxes/declarations/$id/status',
          <String, dynamic>{'status': status, 'notes': notes});

  /// POST /hr/taxes/payroll/generate — génération des fiches de paie fiscales
  /// d'un mois pour un type de personnel (PERMANENT / VACATAIRE).
  Future<Map<String, dynamic>?> generatePayslips(
    String tenantId,
    String yearId,
    String period, {
    required String staffType,
  }) =>
      _write('POST', '/hr/taxes/payroll/generate', <String, dynamic>{
        'academicYearId': yearId,
        'period': period,
        'staffType': staffType,
        'tenantId': tenantId,
      }, <String, dynamic>{'tenantId': tenantId});

  /// PUT /hr/taxes/settings — édition des barèmes fiscaux (Paramètres).
  Future<Map<String, dynamic>?> updateSettings(Map<String, dynamic> patch) =>
      _write('PUT', '/hr/taxes/settings', patch);

  // ── Helpers privés (copie des conventions HrRepository) ──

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
