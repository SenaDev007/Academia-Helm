import 'package:dio/dio.dart';

import '../../../core/constants/api_constants.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository « Réception des épreuves » — réplique de
// `ExamReceptionWorkspace.tsx` (web, page /app/exam-reception, secrétariat).
// Endpoints identiques :
//   GET /exam-preparation/secretariat/epreuves?academicYearId=  → blocs reçus
//   GET /exam-preparation/blocks/:id/export-pdf  → PDF du bloc (impression)
//   GET /exam-preparation/sheets/:id/export-pdf  → PDF d'une épreuve
// Statuts : DRAFT, SUBMITTED, VALIDATED, REJECTED, SENT_TO_SECRETARIAT.
// ═══════════════════════════════════════════════════════════════════════════

/// Épreuve d'un bloc — champs défensifs.
class ReceptionSheet {
  final String id;
  final String? subjectName;
  final String? className;
  final String? title;

  const ReceptionSheet({
    required this.id,
    this.subjectName,
    this.className,
    this.title,
  });

  factory ReceptionSheet.fromJson(Map<String, dynamic> json) =>
      ReceptionSheet(
        id: _s(json['id']) ?? '',
        subjectName: _s(json['subjectName'] ?? json['subject']?['name']),
        className: _s(json['className'] ?? json['class']?['name']),
        title: _s(json['title'] ?? json['name']),
      );
}

/// Bloc d'épreuves transmis au secrétariat.
class ReceptionBlock {
  final String id;
  final String? className;
  final String? teacherName;
  final String status;
  final String? sentAt;
  final int sheetsCount;
  final List<ReceptionSheet> sheets;

  const ReceptionBlock({
    required this.id,
    this.className,
    this.teacherName,
    required this.status,
    this.sentAt,
    required this.sheetsCount,
    required this.sheets,
  });

  bool get received => status == 'SENT_TO_SECRETARIAT';

  factory ReceptionBlock.fromJson(Map<String, dynamic> json) {
    final List<Map<String, dynamic>> rawSheets = _asMapList(json['sheets']);
    return ReceptionBlock(
      id: _s(json['id']) ?? '',
      className: _s(json['className'] ?? json['class']?['name']),
      teacherName: _s(json['teacherName'] ?? json['teacher']?['fullName']),
      status: _s(json['status']) ?? 'DRAFT',
      sentAt: _s(json['sentAt'] ?? json['sent_to_secretariat_at'] ??
          json['sentToSecretariatAt'] ?? json['updatedAt']),
      sheetsCount: _i(json['sheetsCount'] ?? json['sheets_count']) > 0
          ? _i(json['sheetsCount'] ?? json['sheets_count'])
          : rawSheets.length,
      sheets: rawSheets.map(ReceptionSheet.fromJson).toList(),
    );
  }
}

/// Payload du secrétariat — { blocks[] } ou liste brute.
class ReceptionData {
  final List<ReceptionBlock> blocks;

  const ReceptionData({required this.blocks});
}

// ─── Helpers ─────────────────────────────────────────────────────────────────

String? _s(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

int _i(dynamic v) => v is int ? v : (v is num ? v.toInt() : 0);

List<Map<String, dynamic>> _asMapList(dynamic data) {
  final List<dynamic> list = data is List
      ? data
      : (data is Map
          ? (data['sheets'] as List<dynamic>? ??
              data['items'] as List<dynamic>? ??
              data['data'] as List<dynamic>? ??
              const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

// ─── Repository ──────────────────────────────────────────────────────────────

class ExamReceptionRepository {
  ExamReceptionRepository(this._dio);

  final Dio _dio;

  /// Blocs d'épreuves du secrétariat pour l'année.
  Future<ReceptionData> load(String academicYearId) async {
    final List<Map<String, dynamic>> rows = _asMapList(
        await _get('/exam-preparation/secretariat/epreuves',
            <String, dynamic>{'academicYearId': academicYearId}));
    return ReceptionData(
      blocks: rows.map(ReceptionBlock.fromJson).toList(),
    );
  }

  /// URL absolue du PDF d'un bloc (impression web via navigateur connecté).
  String blockPdfUrl(String blockId) =>
      '${ApiConstants.webAppBase}${ApiConstants.webApiPrefix}'
      '/exam-preparation/blocks/$blockId/export-pdf';

  /// URL absolue du PDF d'une épreuve.
  String sheetPdfUrl(String sheetId) =>
      '${ApiConstants.webAppBase}${ApiConstants.webApiPrefix}'
      '/exam-preparation/sheets/$sheetId/export-pdf';

  Future<dynamic> _get(String path, Map<String, dynamic> query) async {
    try {
      final Response<dynamic> res =
          await _dio.get<dynamic>(path, queryParameters: query);
      final dynamic data = res.data;
      if (data is Map<String, dynamic>) return data['blocks'] ?? data['data'] ?? data;
      return data;
    } catch (_) {
      return null;
    }
  }
}
