import 'package:dio/dio.dart';

import '../../../core/api/api_exception.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository RH → Recruteur — complément à hr_repository.dart pour
// RecruiterSettingsWorkspace (web) :
//   • GET    /hr/recruitment/recruiter-profile (déjà dans HrRepository)
//   • PUT    /hr/recruitment/recruiter-profile (déjà dans HrRepository)
//   • DELETE /hr/recruitment/recruiter-profile — DÉSACTIVER le profil
//     (recruitment.controller L373 — deactivateRecruiterProfile)
// Style identique à hr_repository.dart : échec silencieux en LECTURE,
// ApiException FR en ÉCRITURE.
// ═══════════════════════════════════════════════════════════════════════════

class HrRecruiterApi {
  HrRecruiterApi(this._dio);

  final Dio _dio;

  /// DELETE /hr/recruitment/recruiter-profile?tenantId= — désactive le
  /// profil recruteur (les emails candidats repassent aux paramètres par
  /// défaut, même comportement que le bouton « Désactiver » web).
  Future<Map<String, dynamic>?> deactivateRecruiterProfile(String tenantId) =>
      _write('DELETE', '/hr/recruitment/recruiter-profile', null,
          <String, dynamic>{'tenantId': tenantId});

  // ── Helpers (copie du style hr_repository.dart) ──────────────────────────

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

  Map<String, dynamic> _clean(Map<String, dynamic> query) {
    final Map<String, dynamic> out = <String, dynamic>{};
    query.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }
}
