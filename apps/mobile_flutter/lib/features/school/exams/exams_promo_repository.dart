import 'dart:typed_data';

import 'package:dio/dio.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository des workflows réels du module Examens — promotion/redoublement,
// distinctions (tableau d'honneur, certificats) et examens nationaux
// (Academia Federis). Appelle les MÊMES endpoints NestJS que le portail web :
//   • GET  /exams/promotion/class/:classId?academicYearId=…
//   • POST /exams/promotion/apply
//   • POST /institutional-exams/pv-stats-promotion/promotion       (PDF A4)
//   • POST /institutional-exams/distinctions/generate-board        (PDF A4)
//   • POST /institutional-exams/distinctions/generate-certificate  (PDF A4)
//   • POST /institutional-exams/distinctions/send-certificate
//   • GET  /federis/school/national-exams (+ :type/candidates, POST :type/submit)
// Échec silencieux par appel (null / false / liste vide) — même contrat que
// ExamsRepository. Les payloads PDF sont des copies EXACTES de ceux du web
// (PromotionWorkspace.tsx → handleGeneratePromotionPdf, DistinctionWorkspace.tsx,
// national-exams/page.tsx → confirmSend).
// ═══════════════════════════════════════════════════════════════════════════

/// Valeur numérique tolérante (null-safe, accepte « 12,5 »).
num? promoNumOf(dynamic v) =>
    v is num ? v : (v is String ? num.tryParse(v.replaceAll(',', '.')) : null);

/// Entier tolérant (null-safe).
int? promoIntOf(dynamic v) => promoNumOf(v)?.toInt();

/// Niveau scolaire déduit d'une carte classe — miroir du scope web
/// (`MATERNELLE` | `PRIMAIRE` | `SECONDAIRE`), `null` si indéterminé.
/// Les codes exacts ont priorité, puis les marqueurs pédagogiques du nom.
String? promoLevelOfOrNull(Map<String, dynamic> cls) {
  final List<String> codes = <String>[
    '${cls['levelCode'] ?? ''}',
    '${cls['level'] ?? ''}',
    '${cls['cycle'] ?? ''}',
    '${cls['section'] ?? ''}',
  ].map((String c) => c.trim().toUpperCase()).where((String c) => c.isNotEmpty).toList();
  for (final String c in codes) {
    if (c.contains('MATERN')) return 'MATERNELLE';
    if (c.contains('SECOND') || c.contains('COLLEGE') || c.contains('LYCEE')) {
      return 'SECONDAIRE';
    }
    if (c.contains('PRIM')) return 'PRIMAIRE';
  }
  // Sinon déduction depuis le nom de la classe (marqueurs pédagogiques).
  final String name = '${cls['name'] ?? cls['className'] ?? ''}'
      .toUpperCase()
      .replaceAll('È', 'E')
      .replaceAll('É', 'E');
  const List<String> secondaireMarkers = <String>[
    '6EM', '5EM', '4EM', '3EM', '2NDE', '1ERE', 'SECONDE', 'TERM', 'LYCEE', 'COLLEGE',
  ];
  for (final String m in secondaireMarkers) {
    if (name.contains(m)) return 'SECONDAIRE';
  }
  const List<String> maternelleMarkers = <String>[
    'MATERN', 'PETITE SECTION', 'MOYENNE SECTION', 'GRANDE SECTION',
  ];
  for (final String m in maternelleMarkers) {
    if (name.contains(m)) return 'MATERNELLE';
  }
  const List<String> primaireMarkers = <String>['CP', 'CE1', 'CE2', 'CM1', 'CM2', 'PRIM'];
  for (final String m in primaireMarkers) {
    if (name.contains(m)) return 'PRIMAIRE';
  }
  return null;
}

/// Niveau scolaire avec repli `PRIMAIRE` — même défaut que le web
/// (`level: scopeLevel || 'PRIMAIRE'`).
String promoLevelOf(Map<String, dynamic> cls) =>
    promoLevelOfOrNull(cls) ?? 'PRIMAIRE';

/// Piste linguistique déduite de la classe ('FR' | 'EN') — miroir web
/// `languageForLevel` : les niveaux miroirs NURSERY / PRIMARY sont EN,
/// sinon la classe `language` (EN/English/Anglais), sinon FR.
String promoLanguageOf(Map<String, dynamic> cls) {
  final List<String> codes = <String>[
    '${cls['levelCode'] ?? ''}',
    '${cls['level'] ?? ''}',
    '${cls['cycle'] ?? ''}',
  ].map((String c) => c.trim().toUpperCase()).where((String c) => c.isNotEmpty).toList();
  for (final String c in codes) {
    if (c == 'NURSERY' || c == 'PRIMARY') return 'EN';
  }
  final String s = '${cls['language'] ?? cls['langue'] ?? ''}'.toUpperCase();
  if (s == 'EN' || s.contains('ENGLISH') || s.contains('ANGLAIS') || s.contains('ANGLOPHONE')) {
    return 'EN';
  }
  return 'FR';
}

/// Nom de fichier PDF sûr — même sanitisation que le web
/// (`name.replace(/\s+/g,'_').replace(/[^\w-]/g,'')`).
String promoSafeFileName(String raw) {
  final String safe = raw
      .trim()
      .replaceAll(RegExp(r'\s+'), '_')
      .replaceAll(RegExp(r'[^\w-]'), '');
  return safe.isEmpty ? 'classe' : safe;
}

// ─── Repository ──────────────────────────────────────────────────────────────

class ExamsPromoRepository {
  ExamsPromoRepository(this._dio);

  final Dio _dio;

  // ── Promotion & redoublement ──

  /// Élèves d'une classe avec moyenne annuelle (/20) + décision du conseil :
  /// {id, matricule, name, gender?, generalAverage, decision
  /// ('PASSE'|'REDOUBLE'|'RACHAT'), rachatable, rachatApplied}.
  /// Réponse : tableau direct ou enveloppe {data: [...]}.
  /// ⭐ 2026-12-15 — [language] : filtre les évaluations par piste (FR/EN) —
  ///    en école bilingue la même classe physique porte les évals des DEUX
  ///    pistes ; sans filtre les moyennes annuelles mélangeaient FR et EN.
  Future<List<Map<String, dynamic>>> promotionStudents(
    String classId,
    String yearId, {
    String? language,
  }) async {
    final Map<String, dynamic> query = <String, dynamic>{
      'academicYearId': yearId,
    };
    if (language != null && language.isNotEmpty) query['language'] = language;
    final dynamic data = await _getRaw(
      '/exams/promotion/class/$classId',
      query: query,
    );
    final List<dynamic> list = data is List
        ? data
        : (data is Map
            ? (data['data'] as List<dynamic>? ?? const <dynamic>[])
            : const <dynamic>[]);
    return list.whereType<Map<String, dynamic>>().toList();
  }

  /// Application de la promotion (POST /exams/promotion/apply) — crée
  /// l'année scolaire suivante + structure + réinscriptions + comptes
  /// financiers. Réponse : {nextYearLabel, promoted, repeated,
  /// accountsCreated, steps:[…]}.
  Future<Map<String, dynamic>?> applyPromotion(Map<String, dynamic> body) =>
      _postMap('/exams/promotion/apply', body);

  /// PDF « Promotion & Redoublement » (A4 paysage) — payload EXACT du web :
  /// {academicYearName, className, passants:[…], redoublants:[…],
  /// rachatCandidates:[…], scopeLang, scopeLevel}.
  Future<Uint8List?> promotionPdf(Map<String, dynamic> body) =>
      _pdfBytes('/institutional-exams/pv-stats-promotion/promotion', body);

  // ── Distinctions ──

  /// Tableau d'honneur collectif (PDF) — body :
  /// {classId, periodId, academicYearId, level, language}.
  Future<Uint8List?> distinctionBoardPdf(Map<String, dynamic> body) =>
      _pdfBytes('/institutional-exams/distinctions/generate-board', body);

  /// Certificat individuel (PDF) — body :
  /// {studentId, studentName, classId, className, periodId, academicYearId,
  /// level, code, average, base, rank, classSize, language}.
  Future<Uint8List?> distinctionCertificatePdf(Map<String, dynamic> body) =>
      _pdfBytes('/institutional-exams/distinctions/generate-certificate', body);

  /// Envoi du certificat au parent (email + Helm Connect + notification
  /// cloche) — réponse : {results:{email, helmConnect, bellIcon}}.
  Future<Map<String, dynamic>?> sendDistinctionCertificate(
          Map<String, dynamic> body) =>
      _postMap('/institutional-exams/distinctions/send-certificate', body);

  // ── Examens nationaux (Academia Federis) ──

  /// Éligibilité de l'école :
  /// {exams:[{type,label,fullLabel,hasSeries,available,studentCount,submission}],
  ///  patronats:[{id,name,territoryName}], academicYear:{…}}.
  Future<Map<String, dynamic>?> nationalEligibility() =>
      _getMap('/federis/school/national-exams');

  /// Candidats d'un type d'examen :
  /// {examType, hasSeries, groups:[{key,label,count}],
  ///  students:[{id,fullName,matricule,gender?,className?,series?,selected,
  ///  patronatStatus}], submission:{status,count,submittedAt}|null,
  ///  patronatTargets:[…]}.
  Future<Map<String, dynamic>?> nationalCandidates(String examType) =>
      _getMap('/federis/school/national-exams/$examType/candidates');

  /// Soumission officielle de la sélection au(x) patronat(s) — body EXACT
  /// du web : {studentIds: [...]} (national-exams/page.tsx confirmSend ;
  /// le web n'appelle PAS /:type/selection avant le submit).
  Future<bool> nationalSubmit(
    String examType,
    List<Map<String, dynamic>> selection,
  ) async {
    if (selection.isEmpty) return false;
    final List<String> ids = <String>[];
    for (final Map<String, dynamic> row in selection) {
      final String id = '${row['studentId'] ?? row['id'] ?? ''}';
      if (id.isNotEmpty) ids.add(id);
    }
    if (ids.isEmpty) return false;
    try {
      await _dio.post<dynamic>(
        '/federis/school/national-exams/$examType/submit',
        data: <String, dynamic>{'studentIds': ids},
      ).timeout(const Duration(seconds: 45));
      return true;
    } catch (_) {
      return false;
    }
  }

  // ── Helpers privés ──

  Future<Map<String, dynamic>?> _getMap(String path) async {
    final dynamic data = await _getRaw(path);
    return data is Map<String, dynamic> ? data : null;
  }

  Future<dynamic> _getRaw(String path,
      {Map<String, dynamic> query = const <String, dynamic>{}}) async {
    try {
      final Response<dynamic> res =
          await _dio.get<dynamic>(path, queryParameters: query);
      return res.data;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _postMap(String path, Map<String, dynamic> body) async {
    try {
      final Response<dynamic> res = await _dio
          .post<dynamic>(path, data: body)
          .timeout(const Duration(seconds: 120));
      return res.data is Map<String, dynamic> ? res.data as Map<String, dynamic> : null;
    } catch (_) {
      return null;
    }
  }

  /// Téléchargement binaire (PDF) — même pattern que la finance
  /// (`_downloadTemplate`) : responseType bytes → Uint8List,
  /// null si échec ou corps non binaire.
  Future<Uint8List?> _pdfBytes(String path, Map<String, dynamic> body) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
        path,
        data: body,
        options: Options(responseType: ResponseType.bytes),
      ).timeout(const Duration(seconds: 120));
      final dynamic data = res.data;
      if (data is Uint8List) return data.isEmpty ? null : data;
      if (data is List<int>) {
        return data.isEmpty ? null : Uint8List.fromList(data);
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}
