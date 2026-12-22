// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Familles » — réplique 1:1 de StudentFamiliesContent.tsx (web).
//
//  • Sous-onglets « Responsables » (CRUD) | « Création de compte » (comptes
//    parents + envoi des identifiants) — mêmes libellés FR que le web.
//  • GET /students?includeGuardians=true&page=&limit=24 (liste paginée) et
//    limit=200 (KPIs agrégés + cibles « Création de compte »).
//  • CRUD responsables : POST/PUT/DELETE /students/:sid/guardians…
//  • Comptes parents : POST /students/:sid/guardians/:gid/account et
//    POST /students/guardians/account/bulk — mêmes payloads que le web.
//  Le mobile appelle le NestJS direct (BFF web = proxy pur, sans /api).
// ═══════════════════════════════════════════════════════════════════════════

// ignore_for_file: use_build_context_synchronously

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/notifications/whatsapp_link.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/format/name_format.dart';
import '../../../shared/widgets/helm_widgets.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Couleurs exactes du web (Tailwind → hex)
// ─────────────────────────────────────────────────────────────────────────────
const Color _kBlue600 = HelmPalette.navy600;
const Color _kBlue700 = HelmPalette.navy700;
const Color _kBlue50 = Color(0xFFEFF6FF);
const Color _kBlue100 = Color(0xFFDBEAFE);
const Color _kBlue200 = Color(0xFFBFDBFE);
const Color _kBlue900 = HelmPalette.navy900;
const Color _kEmerald600 = Color(0xFF059669);
const Color _kEmerald700 = Color(0xFF047857);
const Color _kEmerald50 = Color(0xFFECFDF5);
const Color _kEmerald100 = Color(0xFFD1FAE5);
const Color _kEmerald200 = Color(0xFFA7F3D0);
const Color _kEmerald900 = Color(0xFF064E3B);
const Color _kRose50 = Color(0xFFFFF1F2);
const Color _kRose100 = Color(0xFFFFE4E6);
const Color _kRose700 = Color(0xFFBE123C);
const Color _kAmber50 = Color(0xFFFFFBEB);
const Color _kAmber200 = Color(0xFFFDE68A);
const Color _kAmber700 = Color(0xFFB45309);
const Color _kSlate50 = Color(0xFFF8FAFC);
const Color _kSlate100 = Color(0xFFF1F5F9);
const Color _kSlate200 = Color(0xFFE2E8F0);
const Color _kSlate300 = Color(0xFFCBD5E1);
const Color _kSlate400 = Color(0xFF94A3B8);
const Color _kSlate500 = Color(0xFF64748B);
const Color _kSlate700 = Color(0xFF334155);
const Color _kSlate900 = Color(0xFF0F172A);

// Lien de parenté — liste exacte du web (RELATIONSHIPS).
const List<String> _kRelationships = <String>[
  'PÈRE', 'MÈRE', 'TUTEUR', 'ONCLE', 'TANTE', 'GRAND_PARENT', 'FRÈRE', 'SŒUR', 'AUTRE',
];

String? _s(dynamic v) => v is String ? v : (v == null ? null : '$v');

int _i(dynamic v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? fallback;
  return fallback;
}

// ─────────────────────────────────────────────────────────────────────────────
// Modèles — préfixés StudentsFamilies
// ─────────────────────────────────────────────────────────────────────────────
class StudentsFamiliesGuardian {
  final String junctionId;
  final String guardianId;
  final String firstName;
  final String lastName;
  final String? phone;
  final String? email;
  final String relationship;
  final bool isPrimary;
  final String? userId; // compte parent lié (null = pas encore de compte)

  const StudentsFamiliesGuardian({
    required this.junctionId,
    required this.guardianId,
    required this.firstName,
    required this.lastName,
    this.phone,
    this.email,
    required this.relationship,
    required this.isPrimary,
    this.userId,
  });

  String get fullName =>
      helmFormatFullName(firstName: firstName, lastName: lastName);
  String get initials =>
      '${firstName.isNotEmpty ? firstName[0] : ''}${lastName.isNotEmpty ? lastName[0] : ''}'
          .toUpperCase();
  bool get hasAccount => (userId ?? '').isNotEmpty;
  String? get identifier => (phone ?? '').isNotEmpty ? phone : email;

  factory StudentsFamiliesGuardian.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> g = json['guardian'] is Map<String, dynamic>
        ? json['guardian'] as Map<String, dynamic>
        : json;
    return StudentsFamiliesGuardian(
      junctionId: _s(json['id']) ?? '',
      guardianId: _s(g['id']) ?? '',
      firstName: _s(g['firstName']) ?? '',
      lastName: _s(g['lastName']) ?? '',
      phone: _s(g['phone']),
      email: _s(g['email']),
      relationship: _s(json['relationship']) ?? 'Responsable',
      isPrimary: json['isPrimary'] == true,
      userId: _s(g['userId']),
    );
  }
}

class StudentsFamiliesStudent {
  final String id;
  final String firstName;
  final String lastName;
  final String? matricule;
  final String? studentCode;
  final String? photoUrl;
  final List<StudentsFamiliesGuardian> guardians;
  // ⭐ 22/12/2026 (alignement web) — niveau + classes de l'élève (retournés
  //    par GET /students : include schoolLevel + studentEnrollments.class)
  //    pour compter par carte Niveau / Classe (navigation cartes).
  final String? schoolLevelId;
  final String? schoolLevelName;
  final String? schoolLevelCode;
  final List<String> enrollmentClassIds;

  const StudentsFamiliesStudent({
    required this.id,
    required this.firstName,
    required this.lastName,
    this.matricule,
    this.studentCode,
    this.photoUrl,
    this.guardians = const <StudentsFamiliesGuardian>[],
    this.schoolLevelId,
    this.schoolLevelName,
    this.schoolLevelCode,
    this.enrollmentClassIds = const <String>[],
  });

  String get displayName =>
      helmFormatFullName(firstName: firstName, lastName: lastName);
  String get matriculeOrCode =>
      (matricule?.isNotEmpty ?? false) ? matricule! : (studentCode ?? '');

  bool isInClass(String classId) => enrollmentClassIds.contains(classId);

  factory StudentsFamiliesStudent.fromJson(Map<String, dynamic> json) {
    final List<dynamic> sg = json['studentGuardians'] as List<dynamic>? ?? const [];
    final Map<String, dynamic> level = json['schoolLevel'] is Map<String, dynamic>
        ? json['schoolLevel'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final List<dynamic> enrollments =
        json['studentEnrollments'] as List<dynamic>? ?? const [];
    return StudentsFamiliesStudent(
      id: _s(json['id']) ?? '',
      firstName: _s(json['firstName']) ?? '',
      lastName: _s(json['lastName']) ?? '',
      matricule: _s(json['matricule']),
      studentCode: _s(json['studentCode']),
      photoUrl: _s(json['photoUrl']),
      schoolLevelId: _s(level['id'] ?? json['schoolLevelId']),
      schoolLevelName: _s(level['name'] ?? level['label']),
      schoolLevelCode: _s(level['code']),
      enrollmentClassIds: enrollments
          .whereType<Map<String, dynamic>>()
          .map((Map<String, dynamic> e) {
            final dynamic cls = e['class'];
            final String cid = cls is Map<String, dynamic>
                ? _s(cls['id']) ?? ''
                : _s(e['classId']) ?? '';
            return cid;
          })
          .where((String cid) => cid.isNotEmpty)
          .toSet()
          .toList(),
      guardians: sg
          .whereType<Map<String, dynamic>>()
          .map(StudentsFamiliesGuardian.fromJson)
          .toList(),
    );
  }
}

class StudentsFamiliesPage {
  final List<StudentsFamiliesStudent> data;
  final int total;
  final int totalPages;
  const StudentsFamiliesPage({
    required this.data,
    required this.total,
    required this.totalPages,
  });

  factory StudentsFamiliesPage.fromJson(Map<String, dynamic> json) {
    final List<dynamic> list = json['data'] as List<dynamic>? ?? const [];
    return StudentsFamiliesPage(
      data: list
          .whereType<Map<String, dynamic>>()
          .map(StudentsFamiliesStudent.fromJson)
          .toList(),
      total: _i(json['total'], list.length),
      totalPages: _i(json['totalPages'], 1),
    );
  }
}

/// Résultat d'une génération multiple (POST /students/guardians/account/bulk).
class StudentsFamiliesBulkOutcome {
  final String action; // 'create' | 'resend'
  final int total;
  final int created;
  final int sent;
  final int failed;
  final int skipped;
  final List<StudentsFamiliesBulkLine> lines;
  const StudentsFamiliesBulkOutcome({
    required this.action,
    required this.total,
    required this.created,
    required this.sent,
    required this.failed,
    required this.skipped,
    required this.lines,
  });

  factory StudentsFamiliesBulkOutcome.fromJson(String action, Map<String, dynamic> json) {
    final Map<String, dynamic> summary = json['summary'] is Map<String, dynamic>
        ? json['summary'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final List<dynamic> results = json['results'] as List<dynamic>? ?? const [];
    return StudentsFamiliesBulkOutcome(
      action: action,
      total: _i(summary['total'], results.length),
      created: _i(summary['created']),
      sent: _i(summary['sent']),
      failed: _i(summary['failed']),
      skipped: _i(summary['skipped']),
      lines: results
          .whereType<Map<String, dynamic>>()
          .map(StudentsFamiliesBulkLine.fromJson)
          .toList(),
    );
  }

  String get summaryText {
    final List<String> parts = <String>[
      if (created > 0) '$created compte(s) créé(s)',
      if (sent > 0) '$sent envoi(s) réussi(s)',
      if (failed > 0) '$failed échec(s)',
      if (skipped > 0) '$skipped ignoré(s)',
    ];
    return parts.isEmpty ? 'Aucun traitement.' : parts.join(' — ');
  }
}

class StudentsFamiliesBulkLine {
  final String guardianId;
  final String? guardianName;
  final String? studentName;
  final String status; // sent | failed | skipped
  final String? message;
  const StudentsFamiliesBulkLine({
    required this.guardianId,
    this.guardianName,
    this.studentName,
    required this.status,
    this.message,
  });

  factory StudentsFamiliesBulkLine.fromJson(Map<String, dynamic> json) =>
      StudentsFamiliesBulkLine(
        guardianId: _s(json['guardianId']) ?? '',
        guardianName: _s(json['guardianName']),
        studentName: _s(json['studentName']),
        status: _s(json['status']) ?? '',
        message: _s(json['message']),
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Repository privé — GET silencieux, mutations avec exception FR
// ─────────────────────────────────────────────────────────────────────────────
class _FamiliesApiException implements Exception {
  final String message;
  const _FamiliesApiException(this.message);
  @override
  String toString() => message;
}

class StudentsFamiliesRepository {
  StudentsFamiliesRepository(this._dio);

  final Dio _dio;

  // ── Lecture ──

  /// GET /students — liste paginée avec responsables (limit 24 web).
  /// ⭐ 22/12/2026 (alignement web) — `classId` : navigation cartes Niveau →
  ///    Classe → Liste (les vrais nombres de la classe).
  Future<StudentsFamiliesPage?> students({
    required String academicYearId,
    int page = 1,
    int limit = 24,
    String? search,
    String? classId,
  }) async {
    final Map<String, dynamic>? data = await _get(
      '/students',
      query: <String, dynamic>{
        'academicYearId': academicYearId,
        'page': '$page',
        'limit': '$limit',
        'includeGuardians': 'true',
        'search': search,
        'classId': classId,
      },
    );
    return data == null ? null : StudentsFamiliesPage.fromJson(data);
  }

  /// GET /students — fetch global (limit 200) pour les KPIs et le
  /// sous-onglet « Création de compte » (même paramétrage que le web).
  /// ⭐ 22/12/2026 (alignement web) — `classId` : fetch dédié par classe
  ///    (vue liste « Création de compte », classe complète) ; `page` :
  ///    pagination complète des KPIs (boucle sur totalPages).
  Future<StudentsFamiliesPage?> studentsKpi({
    required String academicYearId,
    String? search,
    String? classId,
    int page = 1,
  }) async {
    final Map<String, dynamic>? data = await _get(
      '/students',
      query: <String, dynamic>{
        'academicYearId': academicYearId,
        'limit': '200',
        'page': '$page',
        'includeGuardians': 'true',
        'search': search,
        'classId': classId,
      },
    );
    return data == null ? null : StudentsFamiliesPage.fromJson(data);
  }

  /// ⭐ 22/12/2026 (alignement web) — GET /classes paginé (100/page, 20 pages
  ///    max, dédoublonnage) : classes RÉELLES du périmètre de l'utilisateur
  ///    (le périmètre de rôle est appliqué par le serveur — promoteur = tout,
  ///    secrétaire/directeur restreint = ses niveaux). Chaque classe porte
  ///    `studentCount` (effectif SQL exact) et `schoolLevel`.
  Future<List<Map<String, dynamic>>> allClassesRaw(String academicYearId) async {
    final List<dynamic> list = <dynamic>[];
    final Set<String> seen = <String>{};
    for (int page = 1; page <= 20; page++) {
      final dynamic data = await _getRaw(
        '/classes',
        query: <String, dynamic>{
          'academicYearId': academicYearId,
          'limit': '100',
          'page': '$page',
        },
      );
      final List<dynamic> part = data is List
          ? data
          : (data is Map ? data['data'] as List<dynamic>? ?? const [] : const []);
      for (final dynamic c in part) {
        final String cid = c is Map ? (c['id']?.toString() ?? '') : '';
        if (cid.isNotEmpty && seen.add(cid)) list.add(c);
      }
      if (part.length < 100) break;
    }
    return list
        .whereType<Map<String, dynamic>>()
        .toList();
  }

  /// Année académique active de secours (GET /academic-years/current).
  Future<String?> activeYearId() async {
    final Map<String, dynamic>? data = await _get('/academic-years/current');
    if (data == null) return null;
    final Map<String, dynamic> node = data['year'] is Map<String, dynamic>
        ? data['year'] as Map<String, dynamic>
        : data;
    final String? id = (data['id'] ?? node['id'])?.toString();
    return (id == null || id.isEmpty) ? null : id;
  }

  // ── Mutations (échec explicite → SnackBar d'erreur, comme les toasts web) ──

  /// POST /students/:sid/guardians — responsable « plat » (CreateGuardianDto).
  Future<void> addGuardian(
    String studentId, {
    required String firstName,
    required String lastName,
    required String relationship,
    String phone = '',
    String email = '',
    bool isPrimary = false,
  }) async {
    try {
      await _dio.post<dynamic>(
        '/students/$studentId/guardians',
        data: <String, dynamic>{
          // ⭐ Standard national des noms — normalisation AVANT écriture.
          'firstName': helmFormatFirstName(firstName),
          'lastName': helmFormatLastName(lastName),
          'relationship': relationship,
          'phone': phone,
          'email': email,
          'isPrimary': isPrimary,
        },
      );
    } on DioException catch (e) {
      throw _FamiliesApiException(_dioMessage(e));
    }
  }

  /// PUT /students/:sid/guardians/:gid — UpdateGuardianDto (sans relation).
  Future<void> updateGuardian(
    String studentId,
    String guardianId, {
    required String firstName,
    required String lastName,
    String phone = '',
    String email = '',
  }) async {
    try {
      await _dio.put<dynamic>(
        '/students/$studentId/guardians/$guardianId',
        data: <String, dynamic>{
          // ⭐ Standard national des noms — normalisation AVANT écriture.
          'firstName': helmFormatFirstName(firstName),
          'lastName': helmFormatLastName(lastName),
          'phone': phone,
          'email': email,
        },
      );
    } on DioException catch (e) {
      throw _FamiliesApiException(_dioMessage(e));
    }
  }

  /// PUT /students/:sid/guardians/relation/:junctionId — relation + principal.
  Future<void> updateGuardianRelation(
    String studentId,
    String junctionId, {
    required String relationship,
    required bool isPrimary,
  }) async {
    try {
      await _dio.put<dynamic>(
        '/students/$studentId/guardians/relation/$junctionId',
        data: <String, dynamic>{
          'relationship': relationship,
          'isPrimary': isPrimary,
        },
      );
    } on DioException catch (e) {
      throw _FamiliesApiException(_dioMessage(e));
    }
  }

  /// DELETE /students/:sid/guardians/:gid
  Future<void> deleteGuardian(String studentId, String guardianId) async {
    try {
      await _dio.delete<dynamic>('/students/$studentId/guardians/$guardianId');
    } on DioException catch (e) {
      throw _FamiliesApiException(_dioMessage(e));
    }
  }

  /// POST /students/:sid/guardians/:gid/account — crée (ou garantit) le
  /// compte parent + renvoie les identifiants (⭐ déc. 2026 défaut backend :
  /// WhatsApp Business API Cloud + email de l'école — SMS déprécié).
  Future<Map<String, dynamic>> provisionAccount(
    String studentId,
    String guardianId,
    Map<String, dynamic> body,
  ) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
        '/students/$studentId/guardians/$guardianId/account',
        data: body,
        options: Options(
          sendTimeout: const Duration(seconds: 30),
          receiveTimeout: const Duration(seconds: 30),
        ),
      );
      return res.data is Map<String, dynamic>
          ? res.data as Map<String, dynamic>
          : const <String, dynamic>{};
    } on DioException catch (e) {
      throw _FamiliesApiException(_dioMessage(e));
    }
  }

  /// POST /students/guardians/account/bulk — génération multiple
  /// (timeout 5 min côté web : 20 parents × multi-canaux).
  /// ⭐ déc. 2026 — `channels` explicites (ex. ['whatsapp'] = Envoi groupé
  /// par API Cloud WhatsApp pour les parents sans identifiant).
  Future<Map<String, dynamic>> bulkProvision(
    List<String> guardianIds,
    String action, {
    List<String>? channels,
  }) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
        '/students/guardians/account/bulk',
        data: <String, dynamic>{
          'guardianIds': guardianIds,
          'action': action,
          if (channels != null && channels.isNotEmpty) 'channels': channels,
        },
        options: Options(
          sendTimeout: const Duration(minutes: 5),
          receiveTimeout: const Duration(minutes: 5),
        ),
      );
      return res.data is Map<String, dynamic>
          ? res.data as Map<String, dynamic>
          : const <String, dynamic>{};
    } on DioException catch (e) {
      throw _FamiliesApiException(_dioMessage(e));
    }
  }

  // ── Bas niveau (GET silencieux — pattern students_repository.dart) ──

  Future<dynamic> _getRaw(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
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

  Future<Map<String, dynamic>?> _get(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    final dynamic data = await _getRaw(path, query: query);
    return data is Map<String, dynamic> ? data : null;
  }

  Map<String, dynamic> _clean(Map<String, dynamic> query) {
    final Map<String, dynamic> out = <String, dynamic>{};
    query.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }

  String _dioMessage(DioException e) {
    final dynamic data = e.response?.data;
    if (data is Map<String, dynamic>) {
      final dynamic m = data['message'];
      if (m is String && m.isNotEmpty) return m;
      if (m is List && m.isNotEmpty) return m.map((dynamic x) => '$x').join(', ');
    }
    if (e.message != null && e.message!.isNotEmpty) return e.message!;
    return 'Une erreur est survenue. Veuillez réessayer.';
  }
}

final Provider<StudentsFamiliesRepository> studentsFamiliesRepositoryProvider =
    Provider<StudentsFamiliesRepository>((Ref ref) {
  return StudentsFamiliesRepository(ref.watch(apiClientProvider).dio);
});

// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Familles »
// ═══════════════════════════════════════════════════════════════════════════
/// ⭐ 22/12/2026 (alignement web) — vues de la navigation hiérarchique
/// par cartes : Niveaux → Classes → Liste (familles / création de compte).
enum _FamiliesNav { levels, classes, list }

/// ⭐ 22/12/2026 (alignement web) — classe du périmètre (GET /classes) :
/// `studentCount` = effectif SQL exact (comptage enrollments backend),
/// `schoolLevel` = niveau rattaché (groupement des cartes Niveaux).
class _FamiliesClassRow {
  final String id;
  final String name;
  final String? code;
  final String? levelId;
  final String? levelName;
  final String? levelCode;
  final int studentCount;

  const _FamiliesClassRow({
    required this.id,
    required this.name,
    this.code,
    this.levelId,
    this.levelName,
    this.levelCode,
    this.studentCount = 0,
  });

  factory _FamiliesClassRow.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> level = json['schoolLevel'] is Map<String, dynamic>
        ? json['schoolLevel'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final dynamic sc = json['studentCount'];
    return _FamiliesClassRow(
      id: _s(json['id']) ?? '',
      name: _s(json['name'] ?? json['code']) ?? '',
      code: _s(json['code']),
      levelId: _s(level['id'] ?? json['schoolLevelId']),
      levelName: _s(level['name'] ?? level['label'] ?? level['code']),
      levelCode: _s(level['code']),
      studentCount: sc is num ? sc.toInt() : int.tryParse('$sc') ?? 0,
    );
  }
}

/// Carte de niveau scolaire (groupement des classes du périmètre).
class _FamiliesLevelCard {
  final String id;
  final String name;
  final String? code;
  final List<_FamiliesClassRow> classes;
  const _FamiliesLevelCard({
    required this.id,
    required this.name,
    this.code,
    this.classes = const <_FamiliesClassRow>[],
  });
}

class StudentsFamiliesTab extends ConsumerStatefulWidget {
  const StudentsFamiliesTab({super.key});

  @override
  ConsumerState<StudentsFamiliesTab> createState() => _StudentsFamiliesTabState();
}

class _StudentsFamiliesTabState extends ConsumerState<StudentsFamiliesTab> {
  static const int _pageSize = 24; // PAGE_SIZE web (sous-onglet Responsables)

  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _debounce;

  bool _subTabAccounts = false; // false = « Responsables », true = « Création de compte »
  bool _showCreatedAccounts = false; // toggle « Comptes déjà créés »
  bool _loading = true;
  bool _loadingMore = false;
  bool _yearMissing = false;
  List<StudentsFamiliesStudent>? _students; // null = échec de chargement
  List<StudentsFamiliesStudent> _kpiStudents = const <StudentsFamiliesStudent>[];
  int _total = 0;
  int _totalPages = 1;
  int _page = 1;
  String _searchSent = '';

  // ═════════════════════════════════════════════════════════════════════
  // ⭐ 22/12/2026 (alignement web, demande promoteur) — NAVIGATION HIÉRARCHIQUE
  //    PAR CARTES : Niveaux (maternel/primaire/secondaire) → Classes → Liste.
  //    Les cartes proviennent des CLASSES RÉELLES du périmètre (GET /classes
  //    — périmètre de rôle appliqué par le serveur) : on est CERTAIN que
  //    chaque classe est couverte, familles et comptes.
  // ═════════════════════════════════════════════════════════════════════
  _FamiliesNav _navView = _FamiliesNav.levels;
  String? _selectedLevelId;
  String? _selectedLevelName;
  String? _selectedClassId;
  String? _selectedClassName;
  List<_FamiliesClassRow> _classRows = const <_FamiliesClassRow>[];
  bool _classesLoading = false;
  final TextEditingController _classSearchCtrl = TextEditingController();
  String _classSearchSent = '';
  // Classe complète (vue « liste » du sous-onglet Création de compte)
  List<StudentsFamiliesStudent> _classStudentsAll = const <StudentsFamiliesStudent>[];
  bool _classStudentsLoading = false;

  String? _provisioningKey; // `${studentId}:${guardianId}`
  String? _bulkAction; // 'create' | 'resend' | null
  StudentsFamiliesBulkOutcome? _bulkResult;
  final Map<String, Map<String, dynamic>> _accountResults =
      <String, Map<String, dynamic>>{};

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    _classSearchCtrl.dispose();
    super.dispose();
  }

  Future<String?> _yearId() async {
    final String? enriched =
        ref.read(authControllerProvider).tenant?.academicYearId;
    if (enriched != null && enriched.isNotEmpty) return enriched;
    return ref.read(studentsFamiliesRepositoryProvider).activeYearId();
  }

  Future<void> _bootstrap() async {
    setState(() => _loading = true);
    final String? yearId = await _yearId();
    if (!mounted) return;
    if (yearId == null || yearId.isEmpty) {
      setState(() {
        _loading = false;
        _yearMissing = true;
      });
      return;
    }
    // ⭐ 22/12/2026 — reset de la navigation cartes au changement d'année.
    setState(() {
      _navView = _FamiliesNav.levels;
      _selectedLevelId = null;
      _selectedLevelName = null;
      _selectedClassId = null;
      _selectedClassName = null;
      _classSearchSent = '';
    });
    await Future.wait(<Future<void>>[
      _load(yearId),
      _loadKpis(yearId),
      _loadClasses(yearId),
    ]);
  }

  /// ⭐ 22/12/2026 — charge les classes RÉELLES du périmètre (GET /classes
  ///    paginé) : source des cartes Niveaux et Classes. Le périmètre de rôle
  ///    est appliqué par le serveur (promoteur = tout, comptes restreints =
  ///    leurs niveaux).
  Future<void> _loadClasses(String yearId) async {
    setState(() => _classesLoading = true);
    try {
      final List<Map<String, dynamic>> raw =
          await ref.read(studentsFamiliesRepositoryProvider).allClassesRaw(yearId);
      if (!mounted) return;
      final List<_FamiliesClassRow> rows = raw
          .map(_FamiliesClassRow.fromJson)
          .where((_FamiliesClassRow r) => r.id.isNotEmpty)
          .toList();
      rows.sort((_FamiliesClassRow a, _FamiliesClassRow b) =>
          (a.name).toLowerCase().compareTo((b.name).toLowerCase()));
      setState(() => _classRows = rows);
    } catch (_) {
      if (mounted) setState(() => _classRows = const <_FamiliesClassRow>[]);
    } finally {
      if (mounted) setState(() => _classesLoading = false);
    }
  }

  /// ⭐ 22/12/2026 — classe complète pour la vue « liste » du sous-onglet
  ///    Création de compte (les VRAIS nombres de la classe sélectionnée).
  Future<void> _loadClassStudents(String yearId) async {
    if (_selectedClassId == null || _selectedClassId!.isEmpty) return;
    setState(() => _classStudentsLoading = true);
    try {
      final StudentsFamiliesPage? page =
          await ref.read(studentsFamiliesRepositoryProvider).studentsKpi(
                academicYearId: yearId,
                classId: _selectedClassId,
              );
      if (!mounted) return;
      setState(() => _classStudentsAll = page?.data ?? const <StudentsFamiliesStudent>[]);
    } catch (_) {
      if (mounted) {
        setState(() => _classStudentsAll = const <StudentsFamiliesStudent>[]);
      }
    } finally {
      if (mounted) setState(() => _classStudentsLoading = false);
    }
  }

  // ── Navigation cartes (Niveaux → Classes → Liste) ──
  void _openLevel(_FamiliesLevelCard card) {
    setState(() {
      _selectedLevelId = card.id;
      _selectedLevelName = card.name;
      _selectedClassId = null;
      _selectedClassName = null;
      _classSearchSent = '';
      _classSearchCtrl.clear();
      _navView = _FamiliesNav.classes;
    });
  }

  void _openClass(_FamiliesClassRow row) {
    setState(() {
      _selectedClassId = row.id;
      _selectedClassName = row.name;
      _navView = _FamiliesNav.list;
      _page = 1;
    });
    // Recharge la liste (avec classId) + la classe complète (création de compte).
    _yearId().then((String? yearId) {
      if (yearId == null || !mounted) return;
      Future.wait(<Future<void>>[_load(yearId), _loadClassStudents(yearId)]);
    });
  }

  void _goLevels() {
    setState(() {
      _navView = _FamiliesNav.levels;
      _selectedClassId = null;
      _selectedClassName = null;
    });
  }

  void _goClasses() {
    setState(() {
      _navView = _FamiliesNav.classes;
      _selectedClassId = null;
      _selectedClassName = null;
    });
  }

  Future<void> _load(String yearId) async {
    // ⭐ 22/12/2026 — la liste paginée n'existe qu'en vue « liste » (après
    //    sélection d'une classe) — les vues cartes n'en ont pas besoin.
    if (_navView != _FamiliesNav.list) {
      if (mounted) {
        setState(() {
          _loading = false;
          _yearMissing = false;
        });
      }
      return;
    }
    setState(() {
      _loading = true;
      _yearMissing = false;
    });
    final StudentsFamiliesPage? page = await ref.read(studentsFamiliesRepositoryProvider).students(
          academicYearId: yearId,
          page: 1,
          limit: _pageSize,
          search: _searchSent.isEmpty ? null : _searchSent,
          classId: _selectedClassId, // ⭐ navigation cartes : filtre classe
        );
    if (!mounted) return;
    setState(() {
      _loading = false;
      _page = 1;
      _students = page?.data;
      _total = page?.total ?? 0;
      _totalPages = page?.totalPages ?? 1;
    });
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _page >= _totalPages) return;
    final String? yearId = await _yearId();
    if (yearId == null || !mounted) return;
    setState(() => _loadingMore = true);
    final StudentsFamiliesPage? page = await ref.read(studentsFamiliesRepositoryProvider).students(
          academicYearId: yearId,
          page: _page + 1,
          limit: _pageSize,
          search: _searchSent.isEmpty ? null : _searchSent,
          classId: _selectedClassId, // ⭐ navigation cartes : filtre classe
        );
    if (!mounted) return;
    setState(() {
      _loadingMore = false;
      if (page != null) {
        final List<String> known =
            (_students ?? const <StudentsFamiliesStudent>[]).map((StudentsFamiliesStudent s) => s.id).toList();
        _students = <StudentsFamiliesStudent>[
          ...?_students,
          ...page.data.where((StudentsFamiliesStudent s) => !known.contains(s.id)),
        ];
        _page += 1;
        _total = page.total;
        _totalPages = page.totalPages;
      }
    });
  }

  Future<void> _loadKpis(String yearId) async {
    // ⭐ 22/12/2026 (alignement web) — PAGINATION COMPLÈTE (limit=200 max
    //    backend, boucle totalPages, garde-fou 10 pages) : une école peut
    //    dépasser 200 élèves — les compteurs des cartes doivent être EXACTS.
    final List<StudentsFamiliesStudent> all = <StudentsFamiliesStudent>[];
    int page = 1;
    int totalPages = 1;
    try {
      do {
        final StudentsFamiliesPage? p = await ref
            .read(studentsFamiliesRepositoryProvider)
            .studentsKpi(
              academicYearId: yearId,
              search: _searchSent.isEmpty ? null : _searchSent,
              page: page,
            );
        if (p == null) break;
        all.addAll(p.data);
        totalPages = p.totalPages;
        page += 1;
      } while (page <= totalPages && page <= 10 && all.isNotEmpty);
    } catch (_) {
      // même comportement que le web : compteurs dégradés silencieux
    }
    if (!mounted) return;
    setState(() {
      _kpiStudents = all;
    });
  }

  Future<void> _reloadAll() async {
    final String? yearId = await _yearId();
    if (yearId == null || !mounted) return;
    await Future.wait(<Future<void>>[_load(yearId), _loadKpis(yearId)]);
    // ⭐ 22/12/2026 — rafraîchir la classe complète (compteurs cartes)
    if (_selectedClassId != null) {
      await _loadClassStudents(yearId);
    }
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      final String q = value.trim();
      if (q == _searchSent) return;
      _searchSent = q;
      final String? yearId = await _yearId();
      if (yearId != null && mounted) {
        await Future.wait(<Future<void>>[_load(yearId), _loadKpis(yearId)]);
      }
    });
  }

  // ── KPIs agrégés (même calcul que le web, sur le fetch limit=200) ──
  int get _totalGuardians => _kpiStudents.fold<int>(
      0, (int sum, StudentsFamiliesStudent s) => sum + s.guardians.length);
  int get _studentsWithPrimary => _kpiStudents
      .where((StudentsFamiliesStudent s) => s.guardians.any((StudentsFamiliesGuardian g) => g.isPrimary))
      .length;
  int get _studentsWithoutGuardian => _kpiStudents
      .where((StudentsFamiliesStudent s) => s.guardians.isEmpty)
      .length;
  int get _guardiansWithoutAccount => _kpiStudents.fold<int>(
      0,
      (int sum, StudentsFamiliesStudent s) =>
          sum + s.guardians.where((StudentsFamiliesGuardian g) => !g.hasAccount).length);

  // ── Filtrage client (recherche par parent, non supportée par le backend) ──
  bool _matchesSearch(StudentsFamiliesStudent s, String q) {
    final String lower = q.toLowerCase();
    final bool studentMatch =
        '${s.firstName} ${s.lastName}'.toLowerCase().contains(lower) ||
            (s.matricule ?? '').toLowerCase().contains(lower) ||
            (s.studentCode ?? '').toLowerCase().contains(lower);
    final bool guardianMatch = s.guardians.any((StudentsFamiliesGuardian g) =>
        '${g.firstName} ${g.lastName}'.toLowerCase().contains(lower) ||
        (g.phone ?? '').contains(q));
    return studentMatch || guardianMatch;
  }

  List<StudentsFamiliesStudent> get _filteredStudents {
    final List<StudentsFamiliesStudent> list =
        _students ?? const <StudentsFamiliesStudent>[];
    if (_searchSent.isEmpty) return list;
    return list.where((StudentsFamiliesStudent s) => _matchesSearch(s, _searchSent)).toList();
  }

  // ═════════════════════════════════════════════════════════════════════
  // ⭐ 22/12/2026 (alignement web) — COMPTEURS DES CARTES (Niveaux / Classes)
  //    - Élèves : effectif SQL exact (studentCount backend) — fiable même
  //      au-delà de 200 élèves.
  //    - Familles / sans compte : calculés sur les élèves chargés avec
  //      responsables (pagination complète du fetch KPIs). Dans une classe
  //      (vue liste), un fetch dédié garantit les vrais nombres.
  // ═════════════════════════════════════════════════════════════════════

  /// Cartes de niveaux = niveaux RÉELS du périmètre, dérivés des classes
  /// (tri canonique Maternelle → Primaire → Secondaire).
  List<_FamiliesLevelCard> get _levelCards {
    final Map<String, _FamiliesLevelCard> map = <String, _FamiliesLevelCard>{};
    for (final _FamiliesClassRow c in _classRows) {
      final String? lvlId = c.levelId;
      if (lvlId == null || lvlId.isEmpty) continue;
      final _FamiliesLevelCard? card = map[lvlId];
      if (card == null) {
        map[lvlId] = _FamiliesLevelCard(
          id: lvlId,
          name: c.levelName ?? 'Niveau',
          code: c.levelCode,
          classes: <_FamiliesClassRow>[c],
        );
      } else {
        card.classes.add(c);
      }
    }
    int weight(String? name, String? code) {
      final String s = '${code ?? ''} ${name ?? ''}'.trim().toUpperCase();
      if (s.startsWith('MAT') || s.contains('MATERN')) return 0;
      if (s.startsWith('PRI') || s.contains('PRIMA')) return 1;
      if (s.startsWith('SEC') || s.contains('SECON')) return 2;
      return 3;
    }
    final List<_FamiliesLevelCard> cards = map.values.toList();
    cards.sort((_FamiliesLevelCard a, _FamiliesLevelCard b) =>
        weight(a.name, a.code).compareTo(weight(b.name, b.code)));
    return cards;
  }

  /// Classes du niveau sélectionné (avec filtre texte local).
  List<_FamiliesClassRow> get _levelClasses {
    if (_selectedLevelId == null) return const <_FamiliesClassRow>[];
    _FamiliesLevelCard? card;
    for (final _FamiliesLevelCard c in _levelCards) {
      if (c.id == _selectedLevelId) {
        card = c;
        break;
      }
    }
    if (card == null) return const <_FamiliesClassRow>[];
    Iterable<_FamiliesClassRow> rows = card.classes;
    final String q = _classSearchSent.trim().toLowerCase();
    if (q.isNotEmpty) {
      rows = rows.where((_FamiliesClassRow c) =>
          '${c.name} ${c.code ?? ''}'.toLowerCase().contains(q));
    }
    return rows.toList();
  }

  int studentsTotalOf(List<_FamiliesClassRow> classes) =>
      classes.fold<int>(0, (int sum, _FamiliesClassRow c) => sum + c.studentCount);

  int _familiesOfLevel(String levelId) =>
      _kpiStudents.where((StudentsFamiliesStudent s) => s.schoolLevelId == levelId).length;

  int _withoutAccountOfLevel(String levelId) =>
      _kpiStudents
          .where((StudentsFamiliesStudent s) => s.schoolLevelId == levelId)
          .fold<int>(0, (int sum, StudentsFamiliesStudent s) =>
              sum + s.guardians.where((StudentsFamiliesGuardian g) => !g.hasAccount).length);

  int _withoutAccountOfClass(String classId) =>
      _kpiStudents
          .where((StudentsFamiliesStudent s) => s.isInClass(classId))
          .fold<int>(0, (int sum, StudentsFamiliesStudent s) =>
              sum + s.guardians.where((StudentsFamiliesGuardian g) => !g.hasAccount).length);

  int _familiesOfClass(String classId) =>
      _kpiStudents
          .where((StudentsFamiliesStudent s) => s.isInClass(classId) && s.guardians.isNotEmpty)
          .length;

  int _withoutParentOfClass(String classId) =>
      _kpiStudents
          .where((StudentsFamiliesStudent s) => s.isInClass(classId) && s.guardians.isEmpty)
          .length;

  /// Source du sous-onglet « Création de compte » (vue liste) :
  /// classe sélectionnée → fetch dédié (classe complète) ; sinon KPIs.
  List<StudentsFamiliesStudent> get _accountsSourceStudents =>
      _selectedClassId != null ? _classStudentsAll : _kpiStudents;

  /// Cibles du sous-onglet « Création de compte » : élèves AVEC responsables,
  /// dont au moins un sans compte (vue stricte) ou tous (vue élargie).
  /// ⭐ 22/12/2026 : source filtrée par CLASSE sélectionnée (navigation cartes).
  List<StudentsFamiliesStudent> get _accountsTargetStudents {
    return _accountsSourceStudents.where((StudentsFamiliesStudent s) {
      if (s.guardians.isEmpty) return false;
      if (!_showCreatedAccounts) {
        return s.guardians.any((StudentsFamiliesGuardian g) => !g.hasAccount);
      }
      return true;
    }).toList();
  }

  List<StudentsFamiliesStudent> get _filteredAccountsStudents {
    final List<StudentsFamiliesStudent> list = _accountsTargetStudents;
    if (_searchSent.isEmpty) return list;
    return list.where((StudentsFamiliesStudent s) => _matchesSearch(s, _searchSent)).toList();
  }

  int get _bulkCreateCount => _filteredAccountsStudents.fold<int>(
      0,
      (int sum, StudentsFamiliesStudent s) =>
          sum + s.guardians.where((StudentsFamiliesGuardian g) => !g.hasAccount).length);
  int get _bulkResendCount => _filteredAccountsStudents.fold<int>(
      0,
      (int sum, StudentsFamiliesStudent s) =>
          sum + s.guardians.where((StudentsFamiliesGuardian g) => g.hasAccount).length);

  // ═══ ⭐ 22/12/2026 — CONTENUS DES VUES CARTES (Niveaux / Classes) ═══

  /// ÉTAPE 1 : cartes des niveaux scolaires du périmètre.
  List<Widget> _levelsContent(bool accountsTab) {
    if (_classesLoading) {
      return <Widget>[
        for (int i = 0; i < 3; i++)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: ShimmerBox(width: double.infinity, height: 132, radius: 14),
          ),
      ];
    }
    final List<_FamiliesLevelCard> cards = _levelCards;
    if (cards.isEmpty) {
      return <Widget>[
        FadeSlideIn(
          child: HelmCard(
            child: Column(
              children: <Widget>[
                const Icon(Icons.school_outlined, size: 40, color: _kSlate300),
                const SizedBox(height: 8),
                const Text(
                  'Aucune classe configurée pour votre périmètre',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: _kSlate500,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Créez les classes dans Paramètres → Structure pédagogique pour activer la navigation par classe.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11, color: _kSlate400),
                ),
                const SizedBox(height: 10),
                TextButton(
                  onPressed: () => setState(() => _navView = _FamiliesNav.list),
                  child: const Text(
                    'Afficher toutes les familles (sans navigation par classe)',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ),
      ];
    }
    return <Widget>[
      for (int i = 0; i < cards.length; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: FadeSlideIn(
            delay: Duration(milliseconds: 50 * (i < 6 ? i : 6)),
            child: _NavLevelCard(
              card: cards[i],
              classCount: cards[i].classes.length,
              studentsTotal: studentsTotalOf(cards[i].classes),
              metricLabel: accountsTab ? 'Sans compte' : 'Famille(s)',
              metricValue: accountsTab
                  ? _withoutAccountOfLevel(cards[i].id)
                  : _familiesOfLevel(cards[i].id),
              metricWarn: accountsTab && _withoutAccountOfLevel(cards[i].id) > 0,
              onTap: () => _openLevel(cards[i]),
            ),
          ),
        ),
    ];
  }

  /// ÉTAPE 2 : cartes des classes du niveau sélectionné.
  List<Widget> _classesContent(bool accountsTab) {
    if (_classesLoading) {
      return <Widget>[
        for (int i = 0; i < 3; i++)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: ShimmerBox(width: double.infinity, height: 118, radius: 14),
          ),
      ];
    }
    final List<_FamiliesClassRow> rows = _levelClasses;
    if (rows.isEmpty) {
      return <Widget>[
        FadeSlideIn(
          child: HelmCard(
            child: Column(
              children: <Widget>[
                const Icon(Icons.menu_book_outlined, size: 40, color: _kSlate300),
                const SizedBox(height: 8),
                Text(
                  _classSearchSent.trim().isEmpty
                      ? 'Aucune classe dans ce niveau'
                      : 'Aucune classe « ${_classSearchSent.trim()} » dans ce niveau',
                  style: const TextStyle(fontSize: 13, color: _kSlate500),
                ),
              ],
            ),
          ),
        ),
      ];
    }
    return <Widget>[
      Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text.rich(
          TextSpan(
            text: 'Classes — ',
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: _kSlate700,
            ),
            children: <TextSpan>[
              TextSpan(
                text: _selectedLevelName ?? '',
                style: const TextStyle(color: _kBlue600),
              ),
              const TextSpan(
                text: ' — sélectionnez une classe pour afficher les détails',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: _kSlate400,
                ),
              ),
            ],
          ),
        ),
      ),
      for (int i = 0; i < rows.length; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: FadeSlideIn(
            delay: Duration(milliseconds: 40 * (i < 8 ? i : 8)),
            child: _NavClassCard(
              row: rows[i],
              studentsTotal: rows[i].studentCount,
              metricLabel: accountsTab ? 'Sans compte' : 'Famille(s)',
              metricValue: accountsTab
                  ? _withoutAccountOfClass(rows[i].id)
                  : _familiesOfClass(rows[i].id),
              metricWarn: accountsTab && _withoutAccountOfClass(rows[i].id) > 0,
              metric2Label: accountsTab ? 'Avec compte' : 'Sans parent',
              metric2Value: accountsTab
                  ? (rows[i].studentCount - _withoutAccountOfClass(rows[i].id)) < 0
                      ? 0
                      : rows[i].studentCount - _withoutAccountOfClass(rows[i].id)
                  : _withoutParentOfClass(rows[i].id),
              metric2Warn: !accountsTab && _withoutParentOfClass(rows[i].id) > 0,
              ctaLabel: accountsTab ? 'Voir les comptes' : 'Voir les familles',
              onTap: () => _openClass(rows[i]),
            ),
          ),
        ),
    ];
  }

  // ── Feedback (équivalent des toasts web) ──
  void _snack(String message, {bool error = false, bool warn = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: const TextStyle(color: Colors.white, fontSize: 12.5),
        ),
        backgroundColor: error
            ? const Color(0xFFB91C1C)
            : (warn ? _kAmber700 : _kEmerald700),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  // ── CRUD responsable ──
  Future<void> _openGuardianForm(
    StudentsFamiliesStudent student, {
    StudentsFamiliesGuardian? existing,
  }) async {
    final ({bool ok, String? warning})? result =
        await showModalBottomSheet<({bool ok, String? warning})>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext ctx) => _GuardianFormSheet(
        student: student,
        existing: existing,
        repository: ref.read(studentsFamiliesRepositoryProvider),
      ),
    );
    if (result == null || !result.ok) return;
    if (result.warning != null) {
      _snack('⚠️ Lien non mis à jour — ${result.warning}', error: true);
    }
    _snack(existing != null ? '✅ Responsable modifié' : '✅ Responsable ajouté');
    await _reloadAll();
  }

  Future<void> _deleteGuardian(StudentsFamiliesStudent student, StudentsFamiliesGuardian g) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Supprimer ce responsable ?',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: _kSlate900),
        ),
        content: Text(
          '${g.fullName} sera dissocié de ${student.displayName}.',
          style: const TextStyle(fontSize: 12.5, color: _kSlate500),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler', style: TextStyle(color: _kSlate500)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Supprimer',
                style: TextStyle(color: _kRose700, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref
          .read(studentsFamiliesRepositoryProvider)
          .deleteGuardian(student.id, g.guardianId);
      _snack('✅ Responsable supprimé');
      await _reloadAll();
    } on _FamiliesApiException catch (e) {
      _snack(e.message, error: true);
    } catch (_) {
      _snack('Une erreur est survenue. Veuillez réessayer.', error: true);
    }
  }

  // ── Comptes parents (sous-onglet « Création de compte ») ──
  String _accountKey(String studentId, String guardianId) => '$studentId:$guardianId';

  String _channelLabel(String ch) => switch (ch) {
        'helm_connect' => 'Helm Connect',
        'sms' => 'SMS',
        'email' => 'email',
        'whatsapp' => 'WhatsApp',
        _ => ch,
      };

  /// ⭐ déc. 2026 (miroir web handleProvisionAccount) — le bouton « Envoyer
  /// identifiant » envoie AUTOMATIQUEMENT par WhatsApp Business (API Cloud)
  /// + email de l'école — le SMS est grisé (canal devenu inopérant).
  Future<void> _provisionAccount(StudentsFamiliesStudent student, StudentsFamiliesGuardian g) async {
    final String key = _accountKey(student.id, g.guardianId);
    setState(() => _provisioningKey = key);
    try {
      final Map<String, dynamic> result = await ref
          .read(studentsFamiliesRepositoryProvider)
          .provisionAccount(student.id, g.guardianId, <String, dynamic>{
        'sendCredentials': true,
        'channels': <String>['whatsapp', 'email'],
      });
      setState(() => _accountResults[key] = result);
      final bool wasCreated =
          result['account'] is Map<String, dynamic> && (result['account'] as Map<String, dynamic>)['created'] == true;
      final Map<String, dynamic> notif = result['notification'] is Map<String, dynamic>
          ? result['notification'] as Map<String, dynamic>
          : const <String, dynamic>{};
      final List<String> sent = notif.entries
          .where((MapEntry<String, dynamic> e) =>
              e.key != 'error' && e.value is Map && (e.value as Map<String, dynamic>)['status'] == 'sent')
          .map((MapEntry<String, dynamic> e) => _channelLabel(e.key))
          .toList();
      final List<String> failed = notif.entries
          .where((MapEntry<String, dynamic> e) =>
              e.key != 'error' && e.value is Map && (e.value as Map<String, dynamic>)['status'] == 'failed')
          .map((MapEntry<String, dynamic> e) => _channelLabel(e.key))
          .toList();
      if (sent.isNotEmpty) {
        _snack(
          '${wasCreated ? '✅ Compte parent créé' : 'Identifiants renvoyés'} — Informations de connexion envoyées par ${sent.join(' et ')}${failed.isNotEmpty ? ' (échec : ${failed.join(', ')})' : ''}.',
        );
      } else if (failed.isNotEmpty) {
        _snack(
          '${wasCreated ? 'Compte créé — envoi en échec' : 'Échec d\u2019envoi'} — Le compte a bien été ${wasCreated ? 'créé' : 'traité'}, mais l\u2019envoi a échoué (${failed.join(', ')}). Vérifiez les contacts du parent puis réessayez.',
          error: true,
        );
      } else {
        final List<String> skipped = notif.entries
            .where((MapEntry<String, dynamic> e) =>
                e.key != 'error' && e.value is Map && (e.value as Map<String, dynamic>)['status'] == 'skipped')
            .map((MapEntry<String, dynamic> e) =>
                ((e.value as Map<String, dynamic>)['error'] ?? e.key).toString())
            .toList();
        _snack(
          skipped.isNotEmpty
              ? '${wasCreated ? '✅ Compte parent créé' : 'Aucun envoi'} — Compte ${wasCreated ? 'créé' : 'existant'}, mais contact manquant : ${skipped.join(' ; ')}. Complétez le téléphone/email du parent.'
              : '${wasCreated ? '✅ Compte parent créé' : 'Aucun envoi'} — Aucun canal d\u2019envoi disponible pour ce parent.',
          warn: true,
        );
      }
      // Rafraîchir les userId des guardians (comme le web).
      await _reloadAll();
    } on _FamiliesApiException catch (e) {
      _snack(e.message, error: true);
    } catch (_) {
      _snack('Échec de la création du compte parent', error: true);
    } finally {
      if (mounted) setState(() => _provisioningKey = null);
    }
  }

  Future<void> _resendChannel(
    StudentsFamiliesStudent student,
    StudentsFamiliesGuardian g,
    String channel,
  ) async {
    final String key = _accountKey(student.id, g.guardianId);
    setState(() => _provisioningKey = key);
    try {
      final Map<String, dynamic> result = await ref
          .read(studentsFamiliesRepositoryProvider)
          .provisionAccount(student.id, g.guardianId, <String, dynamic>{
        'createAccount': false,
        'sendCredentials': true,
        'channels': <String>[channel],
      });
      final Map<String, dynamic> existing = _accountResults[key] ?? const <String, dynamic>{};
      final Map<String, dynamic> existingNotif = existing['notification'] is Map<String, dynamic>
          ? existing['notification'] as Map<String, dynamic>
          : const <String, dynamic>{};
      final Map<String, dynamic> newNotif = result['notification'] is Map<String, dynamic>
          ? result['notification'] as Map<String, dynamic>
          : const <String, dynamic>{};
      setState(() => _accountResults[key] = <String, dynamic>{
        ...existing,
        'account': result['account'] ?? existing['account'],
        'credentials': result['credentials'] ?? existing['credentials'],
        'notification': <String, dynamic>{...existingNotif, ...newNotif},
      });
      final Map<String, dynamic> status = newNotif[channel] is Map<String, dynamic>
          ? newNotif[channel] as Map<String, dynamic>
          : const <String, dynamic>{};
      if (status['status'] == 'skipped') {
        _snack(
          'Contact manquant — ${status['reason'] ?? status['error'] ?? 'Aucun contact pour ce canal.'}',
          error: true,
        );
      } else if (status['status'] == 'failed') {
        _snack(
          'Échec d\u2019envoi — ${status['error'] ?? 'Échec de l\u2019envoi par ${_channelLabel(channel)}.'}',
          error: true,
        );
      } else {
        _snack(
          'Identifiants envoyés — Envoyés par ${_channelLabel(channel)}${status['to'] != null ? ' à ${status['to']}' : ''}.',
        );
      }
    } on _FamiliesApiException catch (e) {
      _snack(e.message, error: true);
    } catch (_) {
      _snack('Échec envoi par ${_channelLabel(channel)}.', error: true);
    } finally {
      if (mounted) setState(() => _provisioningKey = null);
    }
  }

  /// ⭐ déc. 2026 (miroir web handleWhatsAppCloudSend) — ENVOI AUTO par API
  /// Cloud WhatsApp Business (même chaîne que le module Examens → bulletin
  /// `whatsapp-send-cloud`) : le bouton « WhatsApp API » du bandeau
  /// d'identifiants déclenche l'envoi réellement par l'API officielle Meta —
  /// modèle `compte_parent_identifiants`, crédits du plan WhatsApp de
  /// l'école, trace dans Paramètres → WhatsApp → Historique. Le compte est
  /// créé au passage si le parent n'en avait pas (identifiants auto-porteurs).
  Future<void> _whatsappCloudSend(StudentsFamiliesStudent student, StudentsFamiliesGuardian g) async {
    final String key = _accountKey(student.id, g.guardianId);
    if ((g.phone ?? '').trim().isEmpty) {
      _snack(
        'Numéro manquant — Ce parent n\'a pas de téléphone — complétez sa fiche (sous-onglet Responsables) ou utilisez le lien wa.me.',
        error: true,
      );
      return;
    }
    setState(() => _provisioningKey = key);
    try {
      final Map<String, dynamic> result = await ref
          .read(studentsFamiliesRepositoryProvider)
          .provisionAccount(student.id, g.guardianId, <String, dynamic>{
        'sendCredentials': true,
        'channels': <String>['whatsapp'],
      });
      setState(() => _accountResults[key] = result);
      final Map<String, dynamic> notif = result['notification'] is Map<String, dynamic>
          ? result['notification'] as Map<String, dynamic>
          : const <String, dynamic>{};
      final Map<String, dynamic> st = notif['whatsapp'] is Map<String, dynamic>
          ? notif['whatsapp'] as Map<String, dynamic>
          : const <String, dynamic>{};
      if (st['status'] == 'sent') {
        _snack(
          '✅ Envoyé par API Cloud WhatsApp — Identifiants délivrés à ${st['to'] ?? g.phone} par l\'API officielle Meta (suivi : Paramètres → WhatsApp → Historique).',
        );
        await _reloadAll();
      } else if (st['status'] == 'skipped') {
        _snack(
          'Contact manquant — ${st['error'] ?? 'Aucun téléphone disponible pour ce parent.'}',
          error: true,
        );
      } else {
        _snack(
          'Échec de l\'envoi WhatsApp — ${st['error'] ?? 'Erreur inconnue — utilisez l\'« Envoi rapide (lien) » en attendant.'}',
          error: true,
        );
      }
    } on _FamiliesApiException catch (e) {
      _snack(e.message, error: true);
    } catch (_) {
      _snack('Échec de l\'envoi par API Cloud WhatsApp.', error: true);
    } finally {
      if (mounted) setState(() => _provisioningKey = null);
    }
  }

  /// ⭐ Envoi WhatsApp par LIEN wa.me pré-rempli — miroir EXACT du web
  /// (StudentFamiliesContent.handleWhatsAppSend, formule polie
  /// « Bonjour Monsieur/Madame » du 09/12/2026). Ouvre WhatsApp avec le
  /// numéro du parent et les identifiants pré-remplis. ⭐ déc. 2026 : devenu
  /// l'option de REPLI derrière l'envoi auto par API Cloud.
  Future<void> _whatsappSend(StudentsFamiliesStudent student, StudentsFamiliesGuardian g) async {
    final String key = _accountKey(student.id, g.guardianId);
    final String rawPhone = (g.phone ?? '').trim();
    if (rawPhone.isEmpty) {
      _snack(
        'Numéro manquant — Ce parent n\'a pas de téléphone — complétez sa fiche (sous-onglet Responsables).',
        error: true,
      );
      return;
    }
    final Map<String, dynamic>? result = _accountResults[key];
    final Map<String, dynamic> credentials =
        result?['credentials'] is Map<String, dynamic>
            ? result!['credentials'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final bool hasCredentials = credentials.isNotEmpty &&
        (credentials['identifier'] ?? '').toString().isNotEmpty;
    // ⭐ Formule polie « Bonjour Monsieur/Madame » (exigence promoteur,
    //    cohérente avec les reçus finance et les bulletins) — plus de nom
    //    brut du tuteur dans la salutation.
    final String message = hasCredentials
        ? <String>[
            'Bonjour Monsieur/Madame,',
            '',
            'Votre compte parent est actif. Voici vos identifiants :',
            '',
            'Portail : ${credentials['portalUrl']}',
            'Identifiant : ${credentials['identifier']}',
            'Mot de passe : ${credentials['password'] ?? "contactez l'administration"}',
            '',
            'Onglet « Parent », puis connexion avec votre identifiant et votre mot de passe.',
            '',
            "Cordialement, l'administration.",
          ].join('\n')
        : "Bonjour, votre compte parent est actif sur notre portail. Contactez l'administration pour recevoir vos identifiants.";
    final bool opened = await openWhatsApp(rawPhone, message);
    if (!opened) {
      _snack('WhatsApp indisponible sur cet appareil.', error: true);
      return;
    }
    // Marquer le canal WhatsApp comme traité (envoi manuel) — miroir web.
    final Map<String, dynamic> existing = _accountResults[key] ?? const <String, dynamic>{};
    final Map<String, dynamic> existingNotif = existing['notification'] is Map<String, dynamic>
        ? existing['notification'] as Map<String, dynamic>
        : const <String, dynamic>{};
    setState(() => _accountResults[key] = <String, dynamic>{
          ...existing,
          'notification': <String, dynamic>{
            ...existingNotif,
            'whatsapp': <String, dynamic>{
              'status': 'sent',
              'to': normalizeBeninPhone(rawPhone),
            },
          },
        });
    _snack(
      'WhatsApp ouvert — Le message est pré-rempli — cliquez sur « Envoyer » dans WhatsApp.',
    );
  }

  /// ⭐ déc. 2026 — `channels` : ['whatsapp'] = ENVOI GROUPÉ par API Cloud
  /// WhatsApp pour les parents SANS identifiant (miroir web).
  Future<void> _bulkProvision(String action, {List<String>? channels}) async {
    final bool whatsappOnly = channels != null && channels.length == 1 && channels.first == 'whatsapp';
    final List<String> ids = _filteredAccountsStudents
        .expand((StudentsFamiliesStudent s) => s.guardians)
        .where((StudentsFamiliesGuardian g) =>
            action == 'create' ? !g.hasAccount : g.hasAccount)
        .map((StudentsFamiliesGuardian g) => g.guardianId)
        .toList();
    if (ids.isEmpty) {
      _snack(
        action == 'create'
            ? 'Aucun compte à créer — Tous les responsables de la vue ont déjà un compte.'
            : 'Aucun identifiant à renvoyer — Aucun responsable de la vue n\u2019a encore de compte.',
        warn: true,
      );
      return;
    }
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          action == 'create'
              ? (whatsappOnly ? 'Envoi groupé WhatsApp (API)' : 'Création multiple des comptes parents')
              : 'Envoi multiple des identifiants',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: _kSlate900),
        ),
        content: Text(
          action == 'create'
              ? (whatsappOnly
                  ? 'Créer ${ids.length} compte(s) parent et envoyer les identifiants par API Cloud WhatsApp ?'
                  : 'Créer ${ids.length} compte(s) parent et envoyer les identifiants (WhatsApp Business et email) ?')
              : 'Renvoyer les identifiants (mot de passe régénéré) à ${ids.length} parent(s) ?',
          style: const TextStyle(fontSize: 12.5, color: _kSlate500),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler', style: TextStyle(color: _kSlate500)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              action == 'create' ? 'Créer' : 'Renvoyer',
              style: const TextStyle(color: _kBlue700, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      _bulkAction = action;
      _bulkResult = null;
    });
    try {
      final Map<String, dynamic> result = await ref
          .read(studentsFamiliesRepositoryProvider)
          .bulkProvision(ids, action, channels: channels);
      setState(() {
        _bulkResult = StudentsFamiliesBulkOutcome.fromJson(action, result);
      });
      _snack(
        '${action == 'create' ? (whatsappOnly ? 'Envoi groupé WhatsApp (API) terminé' : 'Création multiple terminée') : 'Envoi multiple terminé'} — ${_bulkResult!.summaryText}',
        warn: _bulkResult!.failed > 0,
      );
      await _reloadAll();
    } on _FamiliesApiException catch (e) {
      _snack(e.message, error: true);
    } catch (_) {
      _snack('Échec de la génération multiple', error: true);
    } finally {
      if (mounted) setState(() => _bulkAction = null);
    }
  }

  // ── Build ──
  @override
  Widget build(BuildContext context) {
    final bool accountsTab = _subTabAccounts;
    return RefreshIndicator(
      color: HelmPalette.navySite,
      onRefresh: _bootstrap,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Sous-onglets « Responsables » | « Création de compte » ──
          FadeSlideIn(
            child: Container(
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: HelmPalette.borderLight),
                boxShadow: HelmPalette.cardShadow,
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: _SubTabChip(
                      icon: Icons.groups_2_outlined,
                      label: 'Responsables',
                      selected: !accountsTab,
                      onTap: () => setState(() => _subTabAccounts = false),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _SubTabChip(
                      icon: Icons.key_outlined,
                      label: 'Création de compte',
                      selected: accountsTab,
                      badge: _guardiansWithoutAccount > 0
                          ? '$_guardiansWithoutAccount sans compte'
                          : null,
                      onTap: () => setState(() => _subTabAccounts = true),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),

          // ── KPIs (adaptés au sous-onglet actif) ──
          FadeSlideIn(
            delay: const Duration(milliseconds: 60),
            child: Column(
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _KpiCard(
                        icon: Icons.groups_2_outlined,
                        label: 'Familles',
                        value: _total,
                        iconBg: _kBlue50,
                        iconColor: _kBlue600,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: accountsTab
                          ? _KpiCard(
                              icon: Icons.check_circle_outline,
                              label: 'Comptes actifs',
                              value: _totalGuardians > _guardiansWithoutAccount
                                  ? _totalGuardians - _guardiansWithoutAccount
                                  : 0,
                              iconBg: _kEmerald50,
                              iconColor: _kEmerald600,
                            )
                          : _KpiCard(
                              icon: Icons.shield_outlined,
                              label: 'Responsables',
                              value: _totalGuardians,
                              iconBg: _kEmerald50,
                              iconColor: _kEmerald600,
                            ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: accountsTab
                          ? _KpiCard(
                              icon: Icons.key_outlined,
                              label: 'Sans compte',
                              value: _guardiansWithoutAccount,
                              iconBg: _kRose50,
                              iconColor: _kRose700,
                            )
                          : _KpiCard(
                              icon: Icons.star_outline,
                              label: 'Principaux',
                              value: _studentsWithPrimary,
                              iconBg: _kAmber50,
                              iconColor: _kAmber700,
                            ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _KpiCard(
                        icon: Icons.favorite_outline,
                        label: 'Sans parent',
                        value: _studentsWithoutGuardian,
                        iconBg: accountsTab ? _kAmber50 : _kRose50,
                        iconColor: accountsTab ? _kAmber700 : _kRose700,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // ═══ ⭐ 22/12/2026 — BREADCRUMB DE LA NAVIGATION CARTES ═══
          //    Niveaux › [Niveau sélectionné] › [Classe sélectionnée]
          FadeSlideIn(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: HelmPalette.borderLight),
                boxShadow: HelmPalette.cardShadow,
              ),
              child: Wrap(
                spacing: 2,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  _NavChip(
                    icon: Icons.grid_view_outlined,
                    label: 'Niveaux',
                    selected: _navView == _FamiliesNav.levels,
                    onTap: _goLevels,
                  ),
                  if (_selectedLevelName != null) ...<Widget>[
                    const Icon(Icons.chevron_right, size: 14, color: _kSlate300),
                    _NavChip(
                      icon: Icons.school_outlined,
                      label: _selectedLevelName!,
                      selected: _navView == _FamiliesNav.classes,
                      onTap: _goClasses,
                    ),
                  ],
                  if (_selectedClassName != null &&
                      _navView == _FamiliesNav.list) ...<Widget>[
                    const Icon(Icons.chevron_right, size: 14, color: _kSlate300),
                    _NavChip(
                      icon: Icons.menu_book_outlined,
                      label: _selectedClassName!,
                      selected: true,
                      onTap: null,
                    ),
                  ],
                  const SizedBox(width: 4),
                  Text(
                    accountsTab ? 'Comptes parents par classe' : 'Familles par classe',
                    style: const TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w600,
                      color: _kSlate400,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),

          // ── Recherche (vue LISTE : élèves/parents · vue CLASSES : classes) ──
          if (_navView == _FamiliesNav.classes)
            FadeSlideIn(
              delay: const Duration(milliseconds: 120),
              child: HelmCard(
                padding: const EdgeInsets.all(12),
                child: TextField(
                  controller: _classSearchCtrl,
                  onChanged: (String v) => setState(() => _classSearchSent = v),
                  decoration: InputDecoration(
                    hintText: 'Rechercher une classe...',
                    prefixIcon: const Icon(Icons.search, size: 18, color: _kSlate400),
                    filled: true,
                    fillColor: _kSlate50,
                    isDense: true,
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: _kSlate200),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: _kBlue600),
                    ),
                  ),
                ),
              ),
            )
          else if (_navView == _FamiliesNav.list)
            FadeSlideIn(
              delay: const Duration(milliseconds: 120),
              child: HelmCard(
                padding: const EdgeInsets.all(12),
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: _onSearchChanged,
                  decoration: InputDecoration(
                    hintText: 'Rechercher par élève ou parent...',
                    prefixIcon: const Icon(Icons.search, size: 18, color: _kSlate400),
                    filled: true,
                    fillColor: _kSlate50,
                    isDense: true,
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: _kSlate200),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: _kBlue600),
                    ),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 12),

          // ═══ ⭐ 22/12/2026 — CONTENU SELON LA VUE DE NAVIGATION ═══
          if (_navView == _FamiliesNav.levels)
            ..._levelsContent(accountsTab)
          else if (_navView == _FamiliesNav.classes)
            ..._classesContent(accountsTab)
          else if (_loading)
            for (int i = 0; i < 5; i++)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: ShimmerBox(width: double.infinity, height: 120, radius: 14),
              )
          else if (_yearMissing)
            ErrorPanel(
              message: 'Année académique introuvable — impossible de charger les familles.',
              onRetry: _bootstrap,
            )
          else if (_students == null)
            ErrorPanel(
              message: 'Impossible de charger les familles. Vérifiez la connexion puis réessayez.',
              onRetry: _bootstrap,
            )
          else if (accountsTab)
            ..._accountsContent()
          else if (_filteredStudents.isEmpty)
            const FadeSlideIn(
              child: HelmCard(
                child: Column(
                  children: <Widget>[
                    Icon(Icons.groups_2_outlined,
                        size: 40, color: _kSlate300),
                    SizedBox(height: 8),
                    Text(
                      'Aucune famille trouvée',
                      style: TextStyle(fontSize: 13, color: _kSlate500),
                    ),
                  ],
                ),
              ),
            )
          else ...<Widget>[
            for (int i = 0; i < _filteredStudents.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: FadeSlideIn(
                  delay: Duration(milliseconds: 60 * (i < 8 ? i : 8)),
                  child: _FamilyCard(
                    student: _filteredStudents[i],
                    onAdd: () => _openGuardianForm(_filteredStudents[i]),
                    onEdit: (StudentsFamiliesGuardian g) => _openGuardianForm(
                      _filteredStudents[i],
                      existing: g,
                    ),
                    onDelete: (StudentsFamiliesGuardian g) =>
                        _deleteGuardian(_filteredStudents[i], g),
                  ),
                ),
              ),
            // ── Pagination « charger plus » (vraie pagination serveur) ──
            Center(
              child: Text(
                'Page $_page / $_totalPages ($_total familles)',
                style: const TextStyle(
                  fontSize: 10.5,
                  fontFamily: 'monospace',
                  color: _kSlate400,
                ),
              ),
            ),
            if (_page < _totalPages)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Center(
                  child: OutlinedButton.icon(
                    onPressed: _loadingMore ? null : _loadMore,
                    icon: _loadingMore
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.add, size: 16),
                    label: Text(
                      _loadingMore
                          ? 'Chargement...'
                          : 'Charger plus (${_total - (_students ?? const <StudentsFamiliesStudent>[]).length} restantes)',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: _kBlue700,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: _kBlue200),
                      backgroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  // ── Sous-onglet « Création de compte » ──
  List<Widget> _accountsContent() {
    final List<StudentsFamiliesStudent> targets = _filteredAccountsStudents;
    return <Widget>[
      // ⭐ 22/12/2026 — chargement de la classe complète (navigation cartes)
      if (_classStudentsLoading)
        const Padding(
          padding: EdgeInsets.only(bottom: 10),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2, color: _kBlue600),
              ),
              SizedBox(width: 8),
              Text(
                'Chargement de la classe...',
                style: TextStyle(fontSize: 11, color: _kSlate500),
              ),
            ],
          ),
        ),
      // Bandeau d'information
      FadeSlideIn(
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _kBlue50.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _kBlue200),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Création de comptes parents — portail parent',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: _kBlue900,
                ),
              ),
              SizedBox(height: 4),
              Text(
                'Les informations de connexion (adresse du portail + numéro de téléphone ou email, avec un mot de passe simple) sont envoyées au parent par WhatsApp Business (API Cloud — envoi automatique) et email (boîte de l\'école). Le canal SMS est désactivé.',
                style: TextStyle(
                  fontSize: 11,
                  height: 1.5,
                  color: _kBlue900,
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 10),
      // Génération multiple
      FadeSlideIn(
        delay: const Duration(milliseconds: 60),
        child: HelmCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: _BulkButton(
                      label: _bulkAction == 'create'
                          ? 'Création multiple en cours…'
                          : 'Création multiple — $_bulkCreateCount compte(s)',
                      loading: _bulkAction == 'create',
                      disabled: _bulkAction != null || _bulkCreateCount == 0,
                      color: _kEmerald600,
                      icon: Icons.groups_rounded,
                      onTap: () => _bulkProvision('create'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _BulkButton(
                      label: _bulkAction == 'resend'
                          ? 'Envoi multiple en cours…'
                          : 'Envoi multiple des identifiants — $_bulkResendCount compte(s)',
                      loading: _bulkAction == 'resend',
                      disabled: _bulkAction != null || _bulkResendCount == 0,
                      color: Colors.white,
                      foreground: _kBlue700,
                      icon: Icons.send_outlined,
                      onTap: () => _bulkProvision('resend'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // ⭐ déc. 2026 (demande promoteur) — ENVOI GROUPÉ par API Cloud
              //     WhatsApp pour les parents SANS identifiant : crée les
              //     comptes manquants puis déclenche l'envoi automatique par
              //     l'API officielle Meta (miroir web).
              _BulkButton(
                label: _bulkAction == 'create'
                    ? 'Envoi groupé WhatsApp en cours…'
                    : 'Envoi groupé WhatsApp (API) — $_bulkCreateCount sans identifiant',
                loading: _bulkAction == 'create',
                disabled: _bulkAction != null || _bulkCreateCount == 0,
                color: const Color(0xFF25D366),
                icon: Icons.chat_bubble_rounded,
                onTap: () => _bulkProvision('create', channels: <String>['whatsapp']),
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '${targets.length} élève(s) concerné(s)${_searchSent.isNotEmpty ? ' (vue filtrée)' : ''}',
                      style: const TextStyle(fontSize: 10, color: _kSlate400),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    height: 26,
                    child: Row(
                      children: <Widget>[
                        SizedBox(
                          width: 30,
                          height: 26,
                          child: Checkbox(
                            value: _showCreatedAccounts,
                            activeColor: _kBlue600,
                            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            onChanged: (bool? v) =>
                                setState(() => _showCreatedAccounts = v ?? false),
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Flexible(
                          child: Text(
                            'Comptes déjà créés',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: _kSlate500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      // Rapport de la génération multiple
      if (_bulkResult != null)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: _BulkResultCard(
            outcome: _bulkResult!,
            onClose: () => setState(() => _bulkResult = null),
          ),
        ),
      const SizedBox(height: 12),
      if (targets.isEmpty)
        const FadeSlideIn(
          child: HelmCard(
            child: Column(
              children: <Widget>[
                Icon(Icons.check_circle_outline, size: 36, color: _kSlate300),
                SizedBox(height: 8),
                Text(
                  'Aucun responsable sans compte — tous les parents de la vue ont déjà un compte',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _kSlate500,
                  ),
                ),
                SizedBox(height: 6),
                Text(
                  'Les élèves sans responsable sont retournables dans le sous-onglet « Responsables » (statistique « Sans parent ») — associez-leur un responsable et ils apparaîtront ici. Pour renvoyer des identifiants, cochez « Comptes déjà créés ».',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.5,
                    color: _kSlate400,
                  ),
                ),
              ],
            ),
          ),
        )
      else
        for (int i = 0; i < targets.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: FadeSlideIn(
              delay: Duration(milliseconds: 60 * (i < 8 ? i : 8)),
              child: _AccountStudentCard(
                student: targets[i],
                results: _accountResults,
                provisioningKey: _provisioningKey,
                onProvision: (StudentsFamiliesGuardian g) =>
                    _provisionAccount(targets[i], g),
                onResendChannel: (StudentsFamiliesGuardian g, String channel) =>
                    _resendChannel(targets[i], g, channel),
                onWhatsAppApiSend: (StudentsFamiliesGuardian g) =>
                    _whatsappCloudSend(targets[i], g),
                onWhatsAppSend: (StudentsFamiliesGuardian g) =>
                    _whatsappSend(targets[i], g),
                accountKey: _accountKey,
              ),
            ),
          ),
    ];
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Widgets d'affichage
// ─────────────────────────────────────────────────────────────────────────────
class _SubTabChip extends StatelessWidget {
  const _SubTabChip({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badge,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? _kBlue600 : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: <Widget>[
              Icon(icon, size: 16, color: selected ? Colors.white : _kSlate500),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : _kSlate500,
                  ),
                ),
              ),
              if (badge != null) ...<Widget>[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: selected ? Colors.white.withValues(alpha: 0.25) : _kRose100,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    badge!,
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      color: selected ? Colors.white : _kRose700,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _KpiCard extends StatelessWidget {
  const _KpiCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.iconBg,
    required this.iconColor,
  });

  final IconData icon;
  final String label;
  final int value;
  final Color iconBg;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Row(
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: iconBg,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, size: 16, color: iconColor),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  label.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w600,
                    color: _kSlate500,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  '$value',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: _kSlate900,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ⭐ 22/12/2026 (alignement web) — CARTES DE NAVIGATION (Niveaux → Classes)
// ═══════════════════════════════════════════════════════════════════════════

/// Couleurs par niveau scolaire (même code couleur que les listes de classes).
class _LevelVisual {
  final IconData icon;
  final Color iconColor;
  final Color iconBg;
  const _LevelVisual(this.icon, this.iconColor, this.iconBg);
}

_LevelVisual _levelVisualFor(String? name, String? code) {
  final String s = '${code ?? ''} ${name ?? ''}'.trim().toUpperCase();
  if (s.startsWith('MAT') || s.contains('MATERN')) {
    return const _LevelVisual(Icons.child_care, Color(0xFFDB2777), Color(0xFFFDF2F8));
  }
  if (s.startsWith('SEC') || s.contains('SECON')) {
    return const _LevelVisual(Icons.school, Color(0xFF7C3AED), Color(0xFFF5F3FF));
  }
  return const _LevelVisual(Icons.menu_book, _kBlue600, _kBlue50);
}

/// Carte de NIVEAU scolaire (étape 1 de la navigation).
class _NavLevelCard extends StatelessWidget {
  const _NavLevelCard({
    required this.card,
    required this.classCount,
    required this.studentsTotal,
    required this.metricLabel,
    required this.metricValue,
    required this.metricWarn,
    required this.onTap,
  });

  final _FamiliesLevelCard card;
  final int classCount;
  final int studentsTotal;
  final String metricLabel;
  final int metricValue;
  final bool metricWarn;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final _LevelVisual v = _levelVisualFor(card.name, card.code);
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
            boxShadow: HelmPalette.cardShadow,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: v.iconBg,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(v.icon, size: 18, color: v.iconColor),
                  ),
                  const Spacer(),
                  const Text(
                    'NIVEAU SCOLAIRE',
                    style: TextStyle(
                      fontSize: 8,
                      fontWeight: FontWeight.w700,
                      color: _kSlate400,
                      letterSpacing: 0.4,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                card.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: _kSlate900,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(child: _miniMetric(classCount, 'Classe(s)', _kSlate50, _kSlate900)),
                  const SizedBox(width: 6),
                  Expanded(child: _miniMetric(studentsTotal, 'Élève(s)', _kSlate50, _kSlate900)),
                  const SizedBox(width: 6),
                  Expanded(child: _miniMetric(metricValue, metricLabel,
                      metricWarn ? _kRose50 : _kBlue50, metricWarn ? _kRose700 : _kSlate900)),
                ],
              ),
              const SizedBox(height: 8),
              const Row(
                children: <Widget>[
                  Text(
                    'Voir les classes',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: _kBlue600,
                    ),
                  ),
                  SizedBox(width: 2),
                  Icon(Icons.chevron_right, size: 14, color: _kBlue600),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _miniMetric(int value, String label, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        children: <Widget>[
          Text(
            '$value',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: fg,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            label.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 7.5,
              fontWeight: FontWeight.w600,
              color: _kSlate400,
            ),
          ),
        ],
      ),
    );
  }
}

/// Carte de CLASSE (étape 2 de la navigation).
class _NavClassCard extends StatelessWidget {
  const _NavClassCard({
    required this.row,
    required this.studentsTotal,
    required this.metricLabel,
    required this.metricValue,
    required this.metricWarn,
    required this.metric2Label,
    required this.metric2Value,
    required this.metric2Warn,
    required this.ctaLabel,
    required this.onTap,
  });

  final _FamiliesClassRow row;
  final int studentsTotal;
  final String metricLabel;
  final int metricValue;
  final bool metricWarn;
  final String metric2Label;
  final int metric2Value;
  final bool metric2Warn;
  final String ctaLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
            boxShadow: HelmPalette.cardShadow,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: _kBlue100,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: const Icon(Icons.menu_book, size: 15, color: _kBlue600),
                  ),
                  const Spacer(),
                  if ((row.code ?? '').isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: _kSlate100,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        row.code!.toUpperCase(),
                        style: const TextStyle(
                          fontSize: 8,
                          fontWeight: FontWeight.w700,
                          color: _kSlate500,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                row.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: _kSlate900,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(child: _miniMetric(studentsTotal, 'Élève(s)', _kSlate50, _kSlate900)),
                  const SizedBox(width: 6),
                  Expanded(child: _miniMetric(metricValue, metricLabel,
                      metricWarn ? _kRose50 : _kBlue50, metricWarn ? _kRose700 : _kSlate900)),
                  const SizedBox(width: 6),
                  Expanded(child: _miniMetric(metric2Value, metric2Label,
                      metric2Warn ? _kRose50 : _kSlate50, metric2Warn ? _kRose700 : _kSlate900)),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Text(
                    ctaLabel,
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: _kBlue600,
                    ),
                  ),
                  const SizedBox(width: 2),
                  const Icon(Icons.chevron_right, size: 14, color: _kBlue600),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _miniMetric(int value, String label, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        children: <Widget>[
          Text(
            '$value',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: fg,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            label.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 7.5,
              fontWeight: FontWeight.w600,
              color: _kSlate400,
            ),
          ),
        ],
      ),
    );
  }
}

/// Chip du breadcrumb de navigation (Niveaux › Niveau › Classe).
class _NavChip extends StatelessWidget {
  const _NavChip({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? _kBlue600 : _kSlate50,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected ? _kBlue600 : _kSlate200,
            ),
          ),
          constraints: const BoxConstraints(maxWidth: 190),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 12, color: selected ? Colors.white : _kSlate500),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : _kSlate700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BulkButton extends StatelessWidget {
  const _BulkButton({
    required this.label,
    required this.loading,
    required this.disabled,
    required this.color,
    required this.icon,
    required this.onTap,
    this.foreground = Colors.white,
  });

  final String label;
  final bool loading;
  final bool disabled;
  final Color color;
  final Color foreground;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: disabled ? null : onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: color == Colors.white
                ? Border.all(color: _kBlue200)
                : null,
          ),
          child: Row(
            children: <Widget>[
              if (loading)
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(foreground),
                  ),
                )
              else
                Icon(icon, size: 15, color: foreground),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: foreground,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BulkResultCard extends StatelessWidget {
  const _BulkResultCard({required this.outcome, required this.onClose});

  final StudentsFamiliesBulkOutcome outcome;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final bool hasFailed = outcome.failed > 0;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: hasFailed ? _kAmber50.withValues(alpha: 0.7) : _kEmerald50.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: hasFailed ? _kAmber200 : _kEmerald200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Text(
                  '${outcome.action == 'create' ? 'Création multiple terminée' : 'Envoi multiple terminé'} — ${outcome.summaryText}',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: hasFailed ? const Color(0xFF78350F) : _kEmerald900,
                  ),
                ),
              ),
              GestureDetector(
                onTap: onClose,
                child: const Icon(Icons.close, size: 16, color: _kSlate400),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 160),
            child: SingleChildScrollView(
              child: Column(
                children: <Widget>[
                  for (final StudentsFamiliesBulkLine line in outcome.lines)
                    Container(
                      margin: const EdgeInsets.only(bottom: 4),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              '${line.guardianName ?? line.guardianId}${line.studentName != null ? ' — ${line.studentName}' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: _kSlate700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              '${switch (line.status) {
                                'sent' => '✓ ',
                                'failed' => '✗ ',
                                'skipped' => '— ',
                                _ => '',
                              }}${line.message ?? ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: line.status == 'sent'
                                    ? _kEmerald700
                                    : (line.status == 'failed' ? _kRose700 : _kSlate400),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FamilyCard extends StatelessWidget {
  const _FamilyCard({
    required this.student,
    required this.onAdd,
    required this.onEdit,
    required this.onDelete,
  });

  final StudentsFamiliesStudent student;
  final VoidCallback onAdd;
  final ValueChanged<StudentsFamiliesGuardian> onEdit;
  final ValueChanged<StudentsFamiliesGuardian> onDelete;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
        boxShadow: HelmPalette.cardShadow,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: <Widget>[
          // En-tête « Famille X » + bouton ajouter
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: const BoxDecoration(
              color: _kSlate50,
              border: Border(bottom: BorderSide(color: _kSlate100)),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: _kBlue100,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.groups_2_outlined,
                      size: 16, color: _kBlue600),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Famille ${student.lastName.toUpperCase()}',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.4,
                      color: _kSlate500,
                    ),
                  ),
                ),
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: onAdd,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: _kBlue50,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.add, size: 16, color: _kBlue600),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: <Widget>[
                // Enfant
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: _kBlue50.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: _kBlue50),
                  ),
                  child: Row(
                    children: <Widget>[
                      Container(
                        width: 32,
                        height: 32,
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white,
                          border: Border.all(color: _kBlue100),
                        ),
                        alignment: Alignment.center,
                        child: (student.photoUrl ?? '').isNotEmpty
                            ? Image.network(
                                student.photoUrl!,
                                width: 32,
                                height: 32,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => const Icon(
                                    Icons.person_outline,
                                    size: 15,
                                    color: _kBlue600),
                              )
                            : const Icon(Icons.person_outline,
                                size: 15, color: _kBlue600),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              student.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: _kBlue900,
                              ),
                            ),
                            Text(
                              (student.matriculeOrCode).isEmpty
                                  ? 'Sans matricule'
                                  : student.matriculeOrCode,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 9,
                                fontFamily: 'monospace',
                                color: _kBlue200,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                // Responsables
                if (student.guardians.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'Aucun responsable — cliquez sur +',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontStyle: FontStyle.italic,
                        color: _kSlate400,
                      ),
                    ),
                  )
                else
                  for (final StudentsFamiliesGuardian g in student.guardians)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: _GuardianRow(
                        guardian: g,
                        onEdit: () => onEdit(g),
                        onDelete: () => onDelete(g),
                      ),
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GuardianRow extends StatelessWidget {
  const _GuardianRow({required this.guardian, required this.onEdit, required this.onDelete});

  final StudentsFamiliesGuardian guardian;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: _kSlate50.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: _kSlate100),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white,
              border: Border.all(color: _kSlate200),
            ),
            child: Text(
              guardian.initials,
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: _kSlate400,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        guardian.fullName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: _kSlate900,
                        ),
                      ),
                    ),
                    if (guardian.isPrimary) ...<Widget>[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: _kBlue600,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Text(
                          'PRINCIPAL',
                          style: TextStyle(
                            fontSize: 7.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Row(
                  children: <Widget>[
                    if ((guardian.phone ?? '').isNotEmpty) ...<Widget>[
                      const Icon(Icons.phone_outlined, size: 10, color: _kSlate400),
                      const SizedBox(width: 3),
                      Flexible(
                        child: Text(
                          guardian.phone!,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 9, color: _kSlate400),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    if ((guardian.email ?? '').isNotEmpty) ...<Widget>[
                      const Icon(Icons.mail_outline, size: 10, color: _kSlate400),
                      const SizedBox(width: 3),
                      Flexible(
                        child: Text(
                          guardian.email!,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 9, color: _kSlate400),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  guardian.relationship.toUpperCase(),
                  style: const TextStyle(fontSize: 8, color: _kSlate300),
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          Column(
            children: <Widget>[
              GestureDetector(
                onTap: onEdit,
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: _kBlue50,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: const Icon(Icons.edit_outlined, size: 13, color: _kBlue600),
                ),
              ),
              const SizedBox(height: 4),
              GestureDetector(
                onTap: onDelete,
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: _kRose50,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: const Icon(Icons.delete_outline, size: 13, color: _kRose700),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AccountStudentCard extends StatelessWidget {
  const _AccountStudentCard({
    required this.student,
    required this.results,
    required this.provisioningKey,
    required this.onProvision,
    required this.onResendChannel,
    required this.onWhatsAppApiSend,
    required this.onWhatsAppSend,
    required this.accountKey,
  });

  final StudentsFamiliesStudent student;
  final Map<String, Map<String, dynamic>> results;
  final String? provisioningKey;
  final ValueChanged<StudentsFamiliesGuardian> onProvision;
  final void Function(StudentsFamiliesGuardian g, String channel) onResendChannel;
  final ValueChanged<StudentsFamiliesGuardian> onWhatsAppApiSend;
  final ValueChanged<StudentsFamiliesGuardian> onWhatsAppSend;
  final String Function(String studentId, String guardianId) accountKey;

  @override
  Widget build(BuildContext context) {
    final int toCreate =
        student.guardians.where((StudentsFamiliesGuardian g) => !g.hasAccount).length;
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
        boxShadow: HelmPalette.cardShadow,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: <Widget>[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: const BoxDecoration(
              color: _kSlate50,
              border: Border(bottom: BorderSide(color: _kSlate100)),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: _kBlue100,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.person_outline, size: 16, color: _kBlue600),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        student.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: _kSlate700,
                        ),
                      ),
                      Text(
                        (student.matriculeOrCode).isEmpty
                            ? 'Sans matricule'
                            : student.matriculeOrCode,
                        style: const TextStyle(
                          fontSize: 9,
                          fontFamily: 'monospace',
                          color: _kSlate400,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  '$toCreate/${student.guardians.length} à créer',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: _kSlate500,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: <Widget>[
                for (final StudentsFamiliesGuardian g in student.guardians)
                  _GuardianAccountBlock(
                    guardian: g,
                    result: results[accountKey(student.id, g.guardianId)],
                    working:
                        provisioningKey == accountKey(student.id, g.guardianId),
                    onProvision: () => onProvision(g),
                    onResendChannel: (String channel) => onResendChannel(g, channel),
                    onWhatsAppApiSend: () => onWhatsAppApiSend(g),
                    onWhatsAppSend: () => onWhatsAppSend(g),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GuardianAccountBlock extends StatelessWidget {
  const _GuardianAccountBlock({
    required this.guardian,
    required this.result,
    required this.working,
    required this.onProvision,
    required this.onResendChannel,
    required this.onWhatsAppApiSend,
    required this.onWhatsAppSend,
  });

  final StudentsFamiliesGuardian guardian;
  final Map<String, dynamic>? result;
  final bool working;
  final VoidCallback onProvision;
  final ValueChanged<String> onResendChannel;
  final VoidCallback onWhatsAppApiSend;
  final VoidCallback onWhatsAppSend;

  bool get hasAccount =>
      guardian.hasAccount ||
      (result?['account'] is Map<String, dynamic> &&
          ((result!['account'] as Map<String, dynamic>)['userId'] ?? '')
              .toString()
              .isNotEmpty);

  @override
  Widget build(BuildContext context) {
    final Map<String, dynamic> credentials = result?['credentials'] is Map<String, dynamic>
        ? result!['credentials'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final Map<String, dynamic> notif = result?['notification'] is Map<String, dynamic>
        ? result!['notification'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final bool hasIdentifier = (guardian.identifier ?? '').isNotEmpty;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: hasAccount ? _kEmerald50.withValues(alpha: 0.4) : _kRose50.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: hasAccount ? _kEmerald100 : _kRose100),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            guardian.fullName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: _kSlate900,
                            ),
                          ),
                        ),
                        if (guardian.isPrimary) ...<Widget>[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                            decoration: BoxDecoration(
                              color: _kBlue600,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Text(
                              'PRINCIPAL',
                              style: TextStyle(
                                fontSize: 7.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    Text(
                      guardian.relationship.toUpperCase(),
                      style: const TextStyle(fontSize: 8, color: _kSlate400),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: <Widget>[
                        if ((guardian.phone ?? '').isNotEmpty) ...<Widget>[
                          const Icon(Icons.phone_outlined, size: 10, color: _kSlate500),
                          const SizedBox(width: 3),
                          Text(guardian.phone!,
                              style: const TextStyle(fontSize: 9, color: _kSlate500)),
                          const SizedBox(width: 8),
                        ],
                        if ((guardian.email ?? '').isNotEmpty) ...<Widget>[
                          const Icon(Icons.mail_outline, size: 10, color: _kSlate500),
                          const SizedBox(width: 3),
                          Flexible(
                            child: Text(
                              guardian.email!,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 9, color: _kSlate500),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: hasAccount ? _kEmerald100 : _kRose100,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      hasAccount ? Icons.check_circle_outline : Icons.key_outlined,
                      size: 11,
                      color: hasAccount ? _kEmerald700 : _kRose700,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      hasAccount ? 'COMPTE ACTIF' : 'SANS COMPTE',
                      style: TextStyle(
                        fontSize: 8.5,
                        fontWeight: FontWeight.w800,
                        color: hasAccount ? _kEmerald700 : _kRose700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // Action : créer OU renvoyer les identifiants
          SizedBox(
            width: double.infinity,
            child: Material(
              color: hasAccount ? _kBlue600 : _kEmerald600,
              borderRadius: BorderRadius.circular(9),
              child: InkWell(
                onTap: working || !hasIdentifier ? null : onProvision,
                borderRadius: BorderRadius.circular(9),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      if (working)
                        const SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                          ),
                        )
                      else
                        Icon(
                          hasAccount ? Icons.send_outlined : Icons.key_outlined,
                          size: 14,
                          color: Colors.white,
                        ),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          hasAccount
                              ? 'Renvoyer les identifiants'
                              : 'Créer le compte + envoyer les identifiants',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (!hasIdentifier)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '⚠️ Ni téléphone ni email — complétez la fiche du responsable (sous-onglet Responsables) avant de créer le compte.',
                style: TextStyle(fontSize: 10, color: _kAmber700.withValues(alpha: 0.9)),
              ),
            ),
          // Bandeau résultat : identifiants + canaux
          if (result != null) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _kEmerald50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _kEmerald200),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      const Icon(Icons.check_circle_outline,
                          size: 14, color: _kEmerald700),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          ((result!['account'] as Map<String, dynamic>?)?['created'] == true)
                              ? 'Compte parent créé — informations de connexion'
                              : 'Informations de connexion',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: _kEmerald900,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Portail : ${credentials['portalUrl'] ?? '—'}',
                    style: const TextStyle(fontSize: 10.5, color: _kEmerald900),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Identifiant : ${credentials['identifier'] ?? '—'} (${credentials['identifierType'] == 'PHONE' ? 'téléphone' : 'email'})',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w700,
                      color: _kEmerald900,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Mot de passe : ${credentials['password'] ?? 'contactez l\u2019administration'}',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w700,
                      color: _kEmerald900,
                    ),
                  ),
                  const SizedBox(height: 10),
                  // Statuts par canal + renvoi unitaire — ⭐ déc. 2026
                  // (miroir web) : SMS GRISÉ (canal devenu inopérant —
                  // demande promoteur), WhatsApp = ENVOI AUTO par API Cloud
                  // Business (Meta) + « lien » wa.me pré-rempli en repli,
                  // Email = boîte de l'école (SMTP au nom de l'école).
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: _ChannelButton(
                          label: 'SMS',
                          status: _statusOf(notif, 'sms'),
                          disabled: true,
                          tooltip:
                              'SMS désactivé — canal non fonctionnel. L\'envoi se fait automatiquement par WhatsApp Business (API Cloud) et email.',
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _ChannelButton(
                          label: 'WhatsApp API',
                          status: _statusOf(notif, 'whatsapp'),
                          accent: true,
                          tooltip:
                              'Envoyer automatiquement les identifiants par API Cloud WhatsApp Business (Meta) — suivi dans Paramètres → WhatsApp → Historique',
                          onTap: working ? null : onWhatsAppApiSend,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _ChannelButton(
                          label: 'Email',
                          status: _statusOf(notif, 'email'),
                          tooltip:
                              'Envoyer les identifiants par email — boîte de l\'école (SMTP au nom de l\'école)',
                          onTap: working ? null : () => onResendChannel('email'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  // Repli : envoi rapide par lien wa.me pré-rempli (miroir
                  // web « lien » — pattern Finance « Envoi rapide (lien) »).
                  Material(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(9),
                    child: InkWell(
                      onTap: working ? null : onWhatsAppSend,
                      borderRadius: BorderRadius.circular(9),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: _kSlate200),
                        ),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: <Widget>[
                            Icon(Icons.link, size: 13, color: _kSlate500),
                            SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                'Envoi rapide (lien) — ouvre WhatsApp avec le message pré-rempli',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: _kSlate500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _statusOf(Map<String, dynamic> notif, String channel) {
    final dynamic node = notif[channel];
    if (node is Map<String, dynamic>) return node['status']?.toString() ?? '';
    return '';
  }
}

class _ChannelButton extends StatelessWidget {
  const _ChannelButton({
    required this.label,
    required this.status,
    this.onTap,
    this.disabled = false,
    this.accent = false,
    this.tooltip,
  });

  final String label;
  final String status; // sent | failed | skipped | ''
  final VoidCallback? onTap;
  /// ⭐ déc. 2026 — bouton GRISÉ (SMS désactivé, canal non fonctionnel).
  final bool disabled;
  /// ⭐ déc. 2026 — accent WhatsApp (vert API Cloud, bouton principal).
  final bool accent;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    Widget button;
    if (disabled) {
      button = Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: _kSlate100,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: _kSlate200),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Flexible(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Icon(Icons.block, size: 11, color: _kSlate400),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 10.5, fontWeight: FontWeight.w800, color: _kSlate400),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    } else {
      final Color bg = status == 'sent'
          ? _kEmerald100
          : accent
              ? const Color(0xFF25D366).withValues(alpha: 0.10)
              : Colors.white;
      final Color border = status == 'sent'
          ? _kEmerald200
          : accent
              ? const Color(0xFF25D366).withValues(alpha: 0.50)
              : _kSlate200;
      final Color fg = status == 'sent'
          ? _kEmerald700
          : accent
              ? const Color(0xFF128C4A)
              : _kSlate700;
      button = Material(
        color: bg,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(9),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: border),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: fg),
                  ),
                ),
                if (status == 'sent') ...<Widget>[
                  const SizedBox(width: 4),
                  const Text('✓', style: TextStyle(fontSize: 10, color: _kEmerald600)),
                ],
                if (status == 'failed') ...<Widget>[
                  const SizedBox(width: 4),
                  const Text('✗', style: TextStyle(fontSize: 10, color: _kRose700)),
                ],
                if (status == 'skipped') ...<Widget>[
                  const SizedBox(width: 4),
                  Text('—', style: TextStyle(fontSize: 10, color: _kAmber700.withValues(alpha: 0.8))),
                ],
              ],
            ),
          ),
        ),
      );
    }
    if (tooltip != null) {
      return Tooltip(message: tooltip!, triggerMode: TooltipTriggerMode.longPress, child: button);
    }
    return button;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bottom sheet — formulaire responsable (ajout / édition)
// ─────────────────────────────────────────────────────────────────────────────
class _GuardianFormSheet extends StatefulWidget {
  const _GuardianFormSheet({
    required this.student,
    required this.existing,
    required this.repository,
  });

  final StudentsFamiliesStudent student;
  final StudentsFamiliesGuardian? existing;
  final StudentsFamiliesRepository repository;

  @override
  State<_GuardianFormSheet> createState() => _GuardianFormSheetState();
}

class _GuardianFormSheetState extends State<_GuardianFormSheet> {
  late final TextEditingController _firstNameCtrl =
      TextEditingController(text: widget.existing?.firstName ?? '');
  late final TextEditingController _lastNameCtrl =
      TextEditingController(text: widget.existing?.lastName ?? '');
  late final TextEditingController _phoneCtrl =
      TextEditingController(text: widget.existing?.phone ?? '');
  late final TextEditingController _emailCtrl =
      TextEditingController(text: widget.existing?.email ?? '');
  late String _relationship = widget.existing?.relationship ?? 'PÈRE';
  late bool _isPrimary = widget.existing?.isPrimary ?? false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _firstNameCtrl.dispose();
    _lastNameCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    super.dispose();
  }

  InputDecoration _decoration(String label, {String? hint}) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      labelStyle: const TextStyle(fontSize: 11.5, color: _kSlate500),
      filled: true,
      fillColor: _kSlate50,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: HelmPalette.navySite.withValues(alpha: 0.15)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _kBlue600, width: 1.4),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _kRose700),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _kRose700, width: 1.4),
      ),
    );
  }

  Future<void> _save() async {
    final String firstName = _firstNameCtrl.text.trim();
    final String lastName = _lastNameCtrl.text.trim();
    if (firstName.isEmpty || lastName.isEmpty) {
      setState(() => _error = 'Prénom et nom du responsable sont obligatoires');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final StudentsFamiliesGuardian? existing = widget.existing;
    try {
      if (existing != null) {
        // Mise à jour des infos (UpdateGuardianDto : sans relation).
        await widget.repository.updateGuardian(
          widget.student.id,
          existing.guardianId,
          firstName: firstName,
          lastName: lastName,
          phone: _phoneCtrl.text.trim(),
          email: _emailCtrl.text.trim(),
        );
        // Mise à jour de la relation via l'endpoint dédié.
        String? relationError;
        try {
          await widget.repository.updateGuardianRelation(
            widget.student.id,
            existing.junctionId,
            relationship: _relationship,
            isPrimary: _isPrimary,
          );
        } catch (e) {
          relationError = e is _FamiliesApiException ? e.message : 'échec de la mise à jour du lien';
        }
        if (mounted) {
          Navigator.of(context).pop((ok: true, warning: relationError));
        }
      } else {
        await widget.repository.addGuardian(
          widget.student.id,
          firstName: firstName,
          lastName: lastName,
          relationship: _relationship,
          phone: _phoneCtrl.text.trim(),
          email: _emailCtrl.text.trim(),
          isPrimary: _isPrimary,
        );
        if (mounted) Navigator.of(context).pop((ok: true, warning: null));
      }
    } on _FamiliesApiException catch (e) {
      setState(() {
        _saving = false;
        _error = e.message;
      });
    } catch (_) {
      setState(() {
        _saving = false;
        _error = 'Une erreur est survenue. Veuillez réessayer.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: _kSlate100)),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      widget.existing != null
                          ? 'Modifier le responsable'
                          : 'Ajouter un responsable',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: _kSlate700,
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => Navigator.of(context).pop(),
                    child: const Icon(Icons.close, size: 20, color: _kSlate500),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text.rich(
                    TextSpan(
                      text: 'Pour : ',
                      style: const TextStyle(fontSize: 12, color: _kSlate500),
                      children: <InlineSpan>[
                        TextSpan(
                          text: widget.student.displayName,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: _kSlate700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: TextField(
                          controller: _firstNameCtrl,
                          decoration: _decoration('Prénom *'),
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _lastNameCtrl,
                          decoration: _decoration('Nom *'),
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: TextField(
                          controller: _phoneCtrl,
                          keyboardType: TextInputType.phone,
                          decoration: _decoration('Téléphone'),
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _emailCtrl,
                          keyboardType: TextInputType.emailAddress,
                          decoration: _decoration('Email'),
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: _kRelationships.contains(_relationship)
                        ? _relationship
                        : _kRelationships.first,
                    decoration: _decoration('Lien'),
                    style: const TextStyle(fontSize: 13, color: _kSlate900),
                    items: _kRelationships
                        .map((String r) => DropdownMenuItem<String>(
                              value: r,
                              child: Text(r, style: const TextStyle(fontSize: 13)),
                            ))
                        .toList(),
                    onChanged: (String? v) {
                      if (v != null) setState(() => _relationship = v);
                    },
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 34,
                    child: Row(
                      children: <Widget>[
                        SizedBox(
                          width: 32,
                          child: Checkbox(
                            value: _isPrimary,
                            activeColor: _kBlue600,
                            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            onChanged: (bool? v) =>
                                setState(() => _isPrimary = v ?? false),
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Text(
                          'Responsable principal',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: _kSlate700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_error != null) ...<Widget>[
                    const SizedBox(height: 10),
                    Text(
                      _error!,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: _kRose700,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                ],
              ),
            ),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
              decoration: const BoxDecoration(color: _kSlate50),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _saving
                          ? null
                          : () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: _kSlate200),
                        backgroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        'Annuler',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: _kSlate500,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: GradientButton(
                      label: _saving ? 'Enregistrement...' : 'Enregistrer',
                      onPressed: _saving ? null : _save,
                      height: 44,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
