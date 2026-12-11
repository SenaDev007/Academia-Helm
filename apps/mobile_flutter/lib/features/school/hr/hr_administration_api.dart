import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../../core/api/api_exception.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository RH → Administration — endpoints complémentaires au web
// (UnifiedAdministrationWorkspace + StampDesigner / GeneratedStampsSignatures)
// absents de hr_repository.dart. Mobile → NestJS DIRECT (même style que
// hr_repository.dart : échec silencieux en LECTURE, ApiException FR en
// ÉCRITURE).
//
// Routes vérifiées dans apps/api-server :
//   • GET    /settings/bilingual                      (settings.controller L2161)
//   • GET    /school-levels                           (school-levels.controller L48)
//   • GET    /settings/signatures                     (settings.controller L1647)
//   • POST   /settings/signature/generate             (settings.controller L1746)
//   • POST   /settings/signature/request-canva-link   (settings.controller L1784)
//   • POST   /settings/signature/upload/:token        (settings.controller L1891, public)
//   • POST   /settings/signature/reset                (settings.controller L1675)
//   • GET    /settings/stamps?list=true               (settings.controller L1518)
//   • POST   /settings/stamps/generate                (settings.controller L1535)
//   • POST   /settings/stamps/generate-for-staff      (settings.controller L1596)
//   • GET    /settings/stamps/asset                   (settings.controller L1619)
//   • POST   /hr/staff/:id/generate-credentials       (staff-prisma.controller L569)
//   • GET    /hr/staff/:id/credentials-status         (staff-prisma.controller L600)
//   • POST   /hr/staff/bulk-generate-credentials      (staff-prisma.controller L132)
//   • PUT    /hr/staff/batch-assign-level             (staff-prisma.controller L111)
//   • PUT    /hr/staff/:id                            (staff-prisma.controller L358)
//   • GET    /staff-admin-assignments?academicYearId= (staff-admin-assignment L51)
//   • GET    /staff-admin-assignments/accreditations/overview   (L336)
//   • POST   /staff-admin-assignments/:staffId/accreditations   (L378)
//   • DELETE /staff-admin-assignments/:staffId/accreditations/:module (L419)
// ═══════════════════════════════════════════════════════════════════════════

/// Membre du personnel enrichi (GET /hr/staff) — expose les champs utilisés
/// par RH > Administration : compte utilisateur (badge « Sans identifiants »),
/// niveau affecté (schoolLevel.id), langues assignées (piste FR/EN), sexe
/// (fléchage directeur/directrice), position (auto-remplissage).
class HrStaffRow {
  final String id;
  final String firstName;
  final String lastName;
  final String roleType;
  final String status;
  final String? email;
  final String? position;
  final String? gender;
  final String? schoolLevelId;
  final String? schoolLevelName;
  final List<String> assignedLanguages;
  final bool hasUserAccount;

  const HrStaffRow({
    required this.id,
    required this.firstName,
    required this.lastName,
    required this.roleType,
    required this.status,
    this.email,
    this.position,
    this.gender,
    this.schoolLevelId,
    this.schoolLevelName,
    this.assignedLanguages = const <String>[],
    this.hasUserAccount = false,
  });

  factory HrStaffRow.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> level =
        json['schoolLevel'] is Map<String, dynamic>
            ? json['schoolLevel'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final List<dynamic> langs = json['assignedLanguages'] is List
        ? json['assignedLanguages'] as List<dynamic>
        : const <dynamic>[];
    return HrStaffRow(
      id: _s(json['id']) ?? '',
      firstName: _s(json['firstName']) ?? '',
      lastName: _s(json['lastName']) ?? '',
      roleType: _s(json['roleType']) ?? 'TEACHER',
      status: _s(json['status']) ?? 'ACTIVE',
      email: _s(json['email']),
      position: _s(json['position']),
      gender: _s(json['gender']),
      schoolLevelId: _s(level['id'] ?? json['schoolLevelId']),
      schoolLevelName: _s(level['name'] ?? level['code']),
      assignedLanguages:
          langs.map((dynamic l) => '$l').where((String s) => s.isNotEmpty).toList(),
      hasUserAccount: json['hasUserAccount'] == true,
    );
  }

  String get fullName => '$firstName $lastName'.trim();
}

/// Affectation administrative enrichie (GET /staff-admin-assignments) —
/// miroir AdminAssignment web : titulaire (nom + email + sexe), période
/// (startDate/endDate), piste linguistique (academicTrack.code).
class HrAssignmentRow {
  final String id;
  final String? staffId;
  final String adminRole;
  final String schoolLevelCode;
  final String? staffName;
  final String? staffEmail;
  final String? staffGender;
  final String? trackCode; // 'FR' | 'EN' | null = les deux pistes
  final String? startDate;
  final String? endDate;
  final bool isActive;

  const HrAssignmentRow({
    required this.id,
    this.staffId,
    required this.adminRole,
    required this.schoolLevelCode,
    this.staffName,
    this.staffEmail,
    this.staffGender,
    this.trackCode,
    this.startDate,
    this.endDate,
    required this.isActive,
  });

  factory HrAssignmentRow.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> staff =
        json['staff'] is Map<String, dynamic> ? json['staff'] as Map<String, dynamic> : const {};
    final Map<String, dynamic> track =
        json['academicTrack'] is Map<String, dynamic>
            ? json['academicTrack'] as Map<String, dynamic>
            : const <String, dynamic>{};
    return HrAssignmentRow(
      id: _s(json['id']) ?? '',
      staffId: _s(staff['id'] ?? json['staffId']),
      adminRole: _s(json['adminRole']) ?? '',
      schoolLevelCode: _s(json['schoolLevelCode']) ?? '',
      staffName: _s('${staff['firstName'] ?? ''} ${staff['lastName'] ?? ''}'.trim()) ??
          _s(json['staffName']),
      staffEmail: _s(staff['email']),
      staffGender: _s(staff['gender']),
      trackCode: _s(track['code']),
      startDate: _s(json['startDate']),
      endDate: _s(json['endDate']),
      isActive: json['isActive'] != false,
    );
  }
}

/// Niveau scolaire actif (GET /school-levels) — UUID requis par
/// batch-assign-level et par les cachets (educationLevelId).
class HrLevelRow {
  final String id;
  final String code;
  final String name;
  final bool isActive;

  const HrLevelRow({
    required this.id,
    required this.code,
    required this.name,
    required this.isActive,
  });

  factory HrLevelRow.fromJson(Map<String, dynamic> json) => HrLevelRow(
        id: _s(json['id']) ?? '',
        code: _s(json['code']) ?? '',
        name: _s(json['name']) ?? _s(json['code']) ?? '',
        isActive: json['isActive'] != false,
      );
}

/// Signature officielle existante (GET /settings/signatures) — identifiée
/// par (role, educationLevelId) comme le web ; l'aperçu passe par
/// GET /settings/stamps/asset?type=signature&signature_id=…
class HrSignatureRow {
  final String id;
  final String? role;
  final String? educationLevelId;
  final String? holderFirstName;
  final String? holderLastName;
  final bool hasSignature;

  const HrSignatureRow({
    required this.id,
    this.role,
    this.educationLevelId,
    this.holderFirstName,
    this.holderLastName,
    required this.hasSignature,
  });

  factory HrSignatureRow.fromJson(Map<String, dynamic> json) => HrSignatureRow(
        id: _s(json['id']) ?? '',
        role: _s(json['role']),
        educationLevelId: _s(json['educationLevelId']),
        holderFirstName: _s(json['holderFirstName']),
        holderLastName: _s(json['holderLastName']),
        hasSignature: (json['signatureUrl'] ?? '').toString().isNotEmpty,
      );
}

/// Cachet officiel d'un niveau (GET /settings/stamps?list=true) —
/// circulaire / rectangulaire / ovale, aperçus via /settings/stamps/asset.
class HrStampRow {
  final String? educationLevelId;
  final String? educationLevelName;
  final bool hasCircular;
  final bool hasRectangular;
  final bool hasOval;
  final String? generatedAt;

  const HrStampRow({
    this.educationLevelId,
    this.educationLevelName,
    required this.hasCircular,
    required this.hasRectangular,
    required this.hasOval,
    this.generatedAt,
  });

  factory HrStampRow.fromJson(Map<String, dynamic> json) => HrStampRow(
        educationLevelId: _s(json['educationLevelId']),
        educationLevelName: _s(json['educationLevelName'] ?? json['educationLevel']?['name']),
        hasCircular: (json['circularStampUrl'] ?? '').toString().isNotEmpty,
        hasRectangular: (json['rectangularStampUrl'] ?? '').toString().isNotEmpty,
        hasOval: (json['ovalStampUrl'] ?? '').toString().isNotEmpty,
        generatedAt: _s(json['generatedAt']),
      );
}

/// Diagnostic de connexion d'un membre du personnel
/// (GET /hr/staff/:id/credentials-status — LOT 223).
class HrCredentialsStatus {
  final String verdict; // 'ready' | 'blocked' | 'incomplete'
  final String? summary;
  final List<String> lines;

  const HrCredentialsStatus({
    required this.verdict,
    this.summary,
    this.lines = const <String>[],
  });

  factory HrCredentialsStatus.fromJson(Map<String, dynamic> json) {
    final List<dynamic> accounts = json['accounts'] is List
        ? json['accounts'] as List<dynamic>
        : const <dynamic>[];
    final List<String> lines = <String>[];
    for (final dynamic a in accounts) {
      if (a is! Map<String, dynamic>) continue;
      final String email = _s(a['email']) ?? '—';
      if (a['exists'] != true) {
        lines.add('• $email — ${_s(a['detail']) ?? 'aucun compte'}');
        continue;
      }
      if (a['tenantMatched'] == false) {
        lines.add('• $email — compte actif dans un AUTRE établissement');
        continue;
      }
      final String status = _s(a['status']) ?? '?';
      final String login = a['lastLogin'] != null
          ? ' · déjà connecté'
          : (a['lastEmailPasswordUsable'] == true
              ? ' · mot de passe du dernier email actif'
              : '');
      final String lastEmail = a['lastCredentialEmailAt'] != null
          ? ' · dernier email d\u2019identifiants : ${_shortDate(a['lastCredentialEmailAt'])}'
          : '';
      lines.add('• $email ($status)$login$lastEmail');
    }
    if (json['emailDrift'] == true) {
      lines.add('• Dérive d\u2019email RH ↔ Pédagogie détectée — un ré-envoi '
          'd\u2019identifiants la resynchronise');
    }
    final Map<String, dynamic> teacher =
        json['teacherProfile'] is Map<String, dynamic>
            ? json['teacherProfile'] as Map<String, dynamic>
            : const <String, dynamic>{};
    if (teacher.isNotEmpty && teacher['status'] != 'active') {
      lines.add('• Profil enseignant pédagogique INACTIF — le portail '
          'enseignant refusera le matricule');
    }
    return HrCredentialsStatus(
      verdict: _s(json['verdict']) ?? 'incomplete',
      summary: _s(json['summary']),
      lines: lines,
    );
  }

  /// Titre du diagnostic (miroir web : « Connexion OK — <nom> »).
  String titleFor(String staffName) {
    switch (verdict) {
      case 'ready':
        return staffName.isEmpty ? 'Connexion OK' : 'Connexion OK — $staffName';
      case 'blocked':
        return staffName.isEmpty ? 'Connexion BLOQUÉE' : 'Connexion BLOQUÉE — $staffName';
      default:
        return staffName.isEmpty
            ? 'Connexion À COMPLÉTER'
            : 'Connexion À COMPLÉTER — $staffName';
    }
  }
}

/// Date ISO tronquée en toute sécurité (AAAA-MM-JJ si possible).
String? _shortDate(dynamic v) {
  final String? s = _s(v);
  if (s == null) return null;
  return s.length >= 10 ? s.substring(0, 10) : s;
}

// ─── Helpers partagés (même style que hr_repository.dart) ────────────────────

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

class HrAdministrationApi {
  HrAdministrationApi(this._dio);

  final Dio _dio;

  // ── Lectures ──────────────────────────────────────────────────────────────

  /// GET /settings/bilingual — option bilingue (piste FR/EN) de l'école
  /// (même source que useBilingual web).
  Future<bool> bilingualEnabled() async {
    final dynamic raw =
        await _getRaw('/settings/bilingual', query: const <String, dynamic>{});
    if (raw is Map<String, dynamic>) return raw['isEnabled'] == true;
    return false;
  }

  /// GET /school-levels — niveaux actifs (UUID requis par batch-assign-level
  /// et educationLevelId des cachets).
  Future<List<HrLevelRow>> schoolLevels() async {
    final List<Map<String, dynamic>> rows =
        _asMapList(await _getRaw('/school-levels', query: const <String, dynamic>{}));
    return rows.map(HrLevelRow.fromJson).where((HrLevelRow l) => l.isActive).toList();
  }

  /// GET /hr/staff?includePromoter=true — personnel enrichi (hasUserAccount,
  /// schoolLevel, assignedLanguages) — même appel que le web (L537-539).
  /// includePromoter=true déclenche aussi l'auto-création de la fiche
  /// PROMOTEUR côté serveur (LOT 225).
  Future<List<HrStaffRow>> staffEnriched(String tenantId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/hr/staff',
        query: <String, dynamic>{
          'tenantId': tenantId,
          'includePromoter': 'true',
          'limit': '500',
        }));
    return rows.map(HrStaffRow.fromJson).toList();
  }

  /// GET /staff-admin-assignments?academicYearId= — affectations enrichies.
  Future<List<HrAssignmentRow>> adminAssignments(String yearId) async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/staff-admin-assignments',
        query: <String, dynamic>{'academicYearId': yearId}));
    return rows.map(HrAssignmentRow.fromJson).toList();
  }

  /// GET /settings/signatures — signatures existantes (rôle + niveau).
  Future<List<HrSignatureRow>> signatures() async {
    final List<Map<String, dynamic>> rows =
        _asMapList(await _getRaw('/settings/signatures', query: const <String, dynamic>{}));
    return rows.map(HrSignatureRow.fromJson).toList();
  }

  /// GET /settings/stamps?list=true — cachets officiels par niveau.
  Future<List<HrStampRow>> stampsList() async {
    final List<Map<String, dynamic>> rows = _asMapList(await _getRaw(
        '/settings/stamps',
        query: <String, dynamic>{'list': 'true'}));
    return rows.map(HrStampRow.fromJson).toList();
  }

  /// GET /settings/stamps/asset — PNG d'un cachet ou d'une signature
  /// (route authentifiée — l'image est chargée en bytes puis affichée).
  Future<Uint8List?> stampAssetBytes({
    required String type, // circular | rectangular | oval | signature
    String? educationLevelId,
    String? signatureId,
  }) async {
    try {
      final Response<List<int>> res = await _dio.get<List<int>>(
        '/settings/stamps/asset',
        queryParameters: _clean(<String, dynamic>{
          'type': type,
          'education_level_id': educationLevelId,
          'signature_id': signatureId,
        }),
        options: Options(responseType: ResponseType.bytes),
      );
      return res.data == null ? null : Uint8List.fromList(res.data!);
    } catch (_) {
      return null; // aperçu : échec silencieux (comme onError web)
    }
  }

  /// GET /staff-admin-assignments/accreditations/overview — modules
  /// supplémentaires accordés (promoteur uniquement côté backend).
  Future<List<Map<String, dynamic>>> accreditationsOverview() => _list(
      '/staff-admin-assignments/accreditations/overview',
      query: const <String, dynamic>{});

  /// GET /hr/staff/:id/credentials-status — diagnostic de connexion.
  Future<Map<String, dynamic>?> credentialsStatus(String staffId) =>
      _get('/hr/staff/$staffId/credentials-status', query: const <String, dynamic>{});

  // ── Écritures ─────────────────────────────────────────────────────────────

  /// POST /settings/signature/generate — signature officielle (texte cursif).
  Future<Map<String, dynamic>?> signatureGenerate({
    required String role,
    required String holderFirstName,
    required String holderLastName,
    String? educationLevelId,
  }) =>
      _write('POST', '/settings/signature/generate', <String, dynamic>{
        'role': role,
        'holderFirstName': holderFirstName,
        'holderLastName': holderLastName,
        'educationLevelId': educationLevelId,
      });

  /// POST /settings/signature/request-canva-link — email avec lien de
  /// signature manuscrite (canvas web) ; renvoie { signatureUrl } contenant
  /// le token (réutilisé par [signatureUploadByToken] pour persist
  /// un dessin réalisé sur mobile).
  Future<Map<String, dynamic>?> signatureRequestCanvaLink({
    String? staffId,
    required String role,
    required String holderFirstName,
    required String holderLastName,
    required String email,
    String? educationLevelId,
  }) =>
      _write('POST', '/settings/signature/request-canva-link', <String, dynamic>{
        'staffId': staffId,
        'role': role,
        'holderFirstName': holderFirstName,
        'holderLastName': holderLastName,
        'email': email,
        'educationLevelId': educationLevelId,
      });

  /// POST /settings/signature/upload/:token — endpoint PUBLIC (magic link) :
  /// persiste un PNG (dessin mobile ou image téléversée) dans
  /// tenant_signatures pour le (rôle + niveau) du token.
  Future<Map<String, dynamic>?> signatureUploadByToken(
          String token, String signatureDataUrl) =>
      _write('POST', '/settings/signature/upload/$token',
          <String, dynamic>{'signatureDataUrl': signatureDataUrl});

  /// POST /settings/signature/reset — signatureUrl = null pour (rôle + niveau).
  Future<Map<String, dynamic>?> signatureReset({
    required String role,
    String? educationLevelId,
  }) =>
      _write('POST', '/settings/signature/reset', <String, dynamic>{
        'role': role,
        'educationLevelId': educationLevelId,
      });

  /// POST /settings/stamps/generate — cachets officiels d'un niveau
  /// (formats circulaire / rectangulaire / ovale).
  Future<Map<String, dynamic>?> stampsGenerate({
    List<String> formats = const <String>['circular', 'rectangular', 'oval'],
    String? educationLevelId,
  }) =>
      _write('POST', '/settings/stamps/generate', <String, dynamic>{
        'formats': formats,
        'educationLevelId': educationLevelId,
      });

  /// POST /settings/stamps/generate-for-staff — cachets NOMINATIFS (les deux
  /// formats) pour le titulaire d'une affectation (bouton « Cachet » web).
  Future<Map<String, dynamic>?> stampsGenerateForStaff({
    required String holderName,
    required String holderRole,
    String? educationLevelId,
  }) =>
      _write('POST', '/settings/stamps/generate-for-staff', <String, dynamic>{
        'holderName': holderName,
        'holderRole': holderRole,
        'educationLevelId': educationLevelId,
      });

  /// POST /hr/staff/:id/generate-credentials — identifiants unitaires
  /// (réponse : success/message/emailSent/emailError/loginVerified).
  Future<Map<String, dynamic>?> generateCredentials(String staffId) =>
      _write('POST', '/hr/staff/$staffId/generate-credentials');

  /// POST /hr/staff/bulk-generate-credentials — envoi en masse :
  /// { staffIds: [...] } ou { onlyWithoutAccount: true }.
  Future<Map<String, dynamic>?> bulkGenerateCredentials({
    List<String>? staffIds,
    bool? onlyWithoutAccount,
  }) =>
      _write('POST', '/hr/staff/bulk-generate-credentials', <String, dynamic>{
        if (staffIds != null) 'staffIds': staffIds,
        if (onlyWithoutAccount != null) 'onlyWithoutAccount': onlyWithoutAccount,
      });

  /// PUT /hr/staff/batch-assign-level — affectation enseignant à un niveau
  /// (+ langues assignées si bilingue — BatchAssignLevelDto.languages).
  Future<Map<String, dynamic>?> batchAssignLevel({
    required List<String> staffIds,
    required String schoolLevelId,
    List<String>? languages,
  }) =>
      _write('PUT', '/hr/staff/batch-assign-level', <String, dynamic>{
        'staffIds': staffIds,
        'schoolLevelId': schoolLevelId,
        if (languages != null) 'languages': languages,
      });

  /// PUT /hr/staff/:id — mise à jour d'une fiche (schoolLevelId null =
  /// désaffectation, position, roleType) — champs du UpdateStaffDto.
  Future<Map<String, dynamic>?> updateStaff(String id, Map<String, dynamic> payload) =>
      _write('PUT', '/hr/staff/$id', payload);

  /// POST /staff-admin-assignments/:staffId/accreditations — accorde un module.
  Future<Map<String, dynamic>?> grantAccreditation(String staffId, String module) =>
      _write('POST', '/staff-admin-assignments/$staffId/accreditations',
          <String, dynamic>{'module': module});

  /// DELETE /staff-admin-assignments/:staffId/accreditations/:module — retire.
  Future<Map<String, dynamic>?> revokeAccreditation(String staffId, String module) =>
      _write('DELETE', '/staff-admin-assignments/$staffId/accreditations/$module');

  // ── Helpers (copie du style hr_repository.dart) ──────────────────────────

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
      return null; // lecture : échec silencieux — section vide
    }
  }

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
