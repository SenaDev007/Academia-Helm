import 'package:dio/dio.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository « Ma Paie » — réplique de `MyPayslipsWorkspace.tsx` (web,
// self-service personnel). Endpoints identiques :
//   GET /hr/payroll/documents/my-payslips
//       → { staff: {id, firstName, lastName, position}, documents[] }
//   GET /hr/payroll/documents/my-payslips/:id/download  → PDF archivé (scellé)
// ═══════════════════════════════════════════════════════════════════════════

/// Fiche de paie / état de paiement — miroir MyPayslipDoc du web.
class MyPayslipDoc {
  final String id;
  final String documentType; // FICHE_DE_PAIE | ETAT_DE_PAIEMENT
  final String documentNumber;
  final int periodYear;
  final int periodMonth;
  final String periodLabel;
  final String? statutContractuel;
  final num net;

  const MyPayslipDoc({
    required this.id,
    required this.documentType,
    required this.documentNumber,
    required this.periodYear,
    required this.periodMonth,
    required this.periodLabel,
    this.statutContractuel,
    required this.net,
  });

  factory MyPayslipDoc.fromJson(Map<String, dynamic> json) => MyPayslipDoc(
        id: _s(json['id']) ?? '',
        documentType: _s(json['documentType']) ?? 'FICHE_DE_PAIE',
        documentNumber: _s(json['documentNumber']) ?? '',
        periodYear: _i(json['periodYear']),
        periodMonth: _i(json['periodMonth']),
        periodLabel: _s(json['periodLabel']) ??
            (_i(json['periodMonth']) > 0
                ? '${_i(json['periodMonth'])}/${_i(json['periodYear'])}'
                : ''),
        statutContractuel: _s(json['statutContractuel']),
        net: _n(json['net']) ?? 0,
      );
}

/// Payload complet — miroir MyPayslipsPayload du web.
class MyPayslipsPayload {
  final String? staffName;
  final String? staffPosition;
  final List<MyPayslipDoc> documents;

  const MyPayslipsPayload({
    this.staffName,
    this.staffPosition,
    required this.documents,
  });

  factory MyPayslipsPayload.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> staff =
        json['staff'] is Map<String, dynamic>
            ? json['staff'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final String? name = _s(staff['firstName'] != null
            ? '${staff['firstName']} ${staff['lastName'] ?? ''}'
            : staff['lastName'])
        ?.trim();
    return MyPayslipsPayload(
      staffName: name,
      staffPosition: _s(staff['position']),
      documents: _asMapList(json['documents'])
          .map(MyPayslipDoc.fromJson)
          .toList(),
    );
  }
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
          ? (data['documents'] as List<dynamic>? ??
              data['items'] as List<dynamic>? ??
              data['data'] as List<dynamic>? ??
              const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

// ─── Repository ──────────────────────────────────────────────────────────────

class MyPayslipsRepository {
  MyPayslipsRepository(this._dio);

  final Dio _dio;

  /// Mes fiches de paie / états de paiement.
  Future<MyPayslipsPayload?> load() async {
    final Map<String, dynamic>? data =
        await _get('/hr/payroll/documents/my-payslips');
    if (data == null) return null;
    final dynamic inner = data['data'] ?? data;
    if (inner is Map<String, dynamic>) {
      return MyPayslipsPayload.fromJson(inner);
    }
    return null;
  }

  // ⭐ 2026-12-12 (indépendance Vercel) — l'ancienne méthode downloadUrl
  //    construisait une URL Vercel ouverte dans un navigateur (session web
  //    requise). Le PDF archivé est désormais téléchargé en octets
  //    AUTHENTIFIÉS puis partagé depuis l'écran
  //    (ExportService.downloadAndShare) via la même route NestJS :
  //    GET /hr/payroll/documents/my-payslips/:id/download.

  Future<Map<String, dynamic>?> _get(String path) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(path);
      return res.data is Map<String, dynamic>
          ? res.data as Map<String, dynamic>
          : null;
    } catch (_) {
      return null;
    }
  }
}
