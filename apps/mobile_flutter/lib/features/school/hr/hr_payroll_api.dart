import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../../core/api/api_exception.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository « Paie avancée » — parité web (page payroll/[id] : bascule
// présences + documents officiels FP/EP scellés SHA-256).
//   • PUT  /hr/payroll/periods/:id/attendance-mode — bascule « présences »
//   • POST /hr/payroll/documents/preview/:payrollItemId — aperçu HTML (non émis)
//   • POST /hr/payroll/documents/issue/:payrollItemId  — émission immuable
//     (numéro séquentiel FP/EP + empreinte SHA-256 + archivage)
//   • GET  /hr/payroll/documents?tenantId=&periodYear=&periodMonth= — registre
//   • GET  /hr/payroll/documents/:id/download — PDF archivé (contrôle hash)
// Échec silencieux en LECTURE, [ApiException] FR en ÉCRITURE — même contrat
// que HrRepository. Le type de document n'est JAMAIS un paramètre : il découle
// du statut contractuel du personnel (salarié → FP, prestataire → EP).
// ═══════════════════════════════════════════════════════════════════════════

/// Document de paie officiel émis (registre GET /hr/payroll/documents).
class HrPayrollDocument {
  final String id;
  final String documentNumber; // FP-2026-0001 / EP-2026-0001
  final String documentType; // FICHE_DE_PAIE | ETAT_DE_PAIEMENT
  final String? periodLabel;
  final int? periodYear;
  final int? periodMonth;
  final String? contentHash;
  final String? staffName;
  final String? staffPosition;
  final String? issuedAt;
  final num? grossSalary;
  final num? netSalary;

  const HrPayrollDocument({
    required this.id,
    required this.documentNumber,
    required this.documentType,
    this.periodLabel,
    this.periodYear,
    this.periodMonth,
    this.contentHash,
    this.staffName,
    this.staffPosition,
    this.issuedAt,
    this.grossSalary,
    this.netSalary,
  });

  factory HrPayrollDocument.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> staff =
        json['staff'] is Map<String, dynamic> ? json['staff'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> snapshot =
        json['snapshot'] is Map<String, dynamic> ? json['snapshot'] as Map<String, dynamic> : const {};
    return HrPayrollDocument(
      id: pS(json['id']) ?? '',
      documentNumber: pS(json['documentNumber']) ?? '',
      documentType: pS(json['documentType']) ?? 'FICHE_DE_PAIE',
      periodLabel: pS(json['periodLabel'] ?? snapshot['periodLabel']),
      periodYear: json['periodYear'] == null ? null : pN(json['periodYear']).toInt(),
      periodMonth: json['periodMonth'] == null ? null : pN(json['periodMonth']).toInt(),
      contentHash: pS(json['contentHash']),
      staffName: pS('${staff['firstName'] ?? ''} ${staff['lastName'] ?? ''}'.trim()) ??
          pS(snapshot['staffName']),
      staffPosition: pS(staff['position']),
      issuedAt: pS(json['issuedAt']),
      grossSalary: json['grossSalary'] == null ? null : pN(json['grossSalary']),
      netSalary: json['netSalary'] == null ? null : pN(json['netSalary']),
    );
  }

  bool get isEtatPaiement => documentType == 'ETAT_DE_PAIEMENT';

  String get typeLabel => isEtatPaiement ? 'État de paiement (EP)' : 'Fiche de paie (FP)';
}

// ─── Helpers partagés (style hr_repository.dart — préfixe p) ────────────────

String? pS(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

num pN(dynamic v) =>
    v is num ? v : (v is String ? num.tryParse(v.replaceAll(',', '.')) ?? 0 : 0);

List<Map<String, dynamic>> pAsMapList(dynamic data) {
  final List<dynamic> list = data is List
      ? data
      : (data is Map
          ? (data['data'] as List<dynamic>? ??
              data['items'] as List<dynamic>? ??
              const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

class HrPayrollExtraApi {
  HrPayrollExtraApi(this._dio);

  final Dio _dio;

  // ── Bascule « Tenir compte des présences » ────────────────────────────────

  /// PUT /hr/payroll/periods/:id/attendance-mode — body { attendanceBased }.
  /// Après bascule, le web recalcule immédiatement les lignes existantes.
  Future<Map<String, dynamic>?> setAttendanceMode(
    String tenantId,
    String periodId, {
    required bool attendanceBased,
  }) =>
      _write('PUT', '/hr/payroll/periods/$periodId/attendance-mode',
          <String, dynamic>{'attendanceBased': attendanceBased},
          <String, dynamic>{'tenantId': tenantId});

  // ── Documents officiels FP/EP ─────────────────────────────────────────────

  /// POST /hr/payroll/documents/issue/:payrollItemId →
  /// { document, pdfBase64, contentHash } — émission immuable : une ligne = un
  /// document (409 si déjà émis — document rectificatif exigé).
  Future<Map<String, dynamic>?> issueDocument(
    String tenantId,
    String payrollItemId,
  ) =>
      _write('POST', '/hr/payroll/documents/issue/$payrollItemId', null,
          <String, dynamic>{'tenantId': tenantId});

  /// POST /hr/payroll/documents/preview/:payrollItemId → { html } — aperçu
  /// (bandeau école + filigrane + QR de vérification, sans numéro ni hash).
  Future<String?> previewDocumentHtml(String tenantId, String payrollItemId) async {
    final Map<String, dynamic>? res = await _write(
      'POST',
      '/hr/payroll/documents/preview/$payrollItemId',
      null,
      <String, dynamic>{'tenantId': tenantId},
    );
    return pS(res?['html']);
  }

  /// GET /hr/payroll/documents — registre des documents émis
  /// (filtres periodYear / periodMonth comme le web).
  Future<List<HrPayrollDocument>> documents(
    String tenantId, {
    int? periodYear,
    int? periodMonth,
  }) async {
    final dynamic data = await _getRaw('/hr/payroll/documents',
        query: <String, dynamic>{
          'tenantId': tenantId,
          'periodYear': periodYear,
          'periodMonth': periodMonth,
        });
    return pAsMapList(data).map(HrPayrollDocument.fromJson).toList();
  }

  /// GET /hr/payroll/documents/:id/download — PDF archivé tel qu'émis
  /// (octets, X-Content-Hash vérifié côté serveur).
  Future<Uint8List?> downloadDocumentBytes(String tenantId, String docId) async {
    try {
      final Response<List<int>> res = await _dio.get<List<int>>(
        '/hr/payroll/documents/$docId/download',
        queryParameters: <String, dynamic>{'tenantId': tenantId},
        options: Options(responseType: ResponseType.bytes),
      );
      return res.data == null ? null : Uint8List.fromList(res.data!);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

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
