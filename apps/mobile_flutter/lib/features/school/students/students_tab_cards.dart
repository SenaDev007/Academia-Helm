import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_motion.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'students_models.dart';
import 'students_tab_cards_visual.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Cartes Scolaires » — Module Élèves & Scolarité (mobile Flutter).
// Réplique 1:1 de `StudentIdCardsSection.tsx` (web) :
//   • sous-onglets « Liste & Génération » / « Paramètres Design » ;
//   • stats compactes (Total, Actives, Sans carte, Révoquées, Expirées) ;
//   • arborescence pliable niveau → classe (badges carte(s)/active(s)/sans
//     carte), élèves actifs sans carte listés par classe ;
//   • pour chaque carte : rendu visuel recto/verso (StudentsIdCardVisual),
//     « Visualiser », « PDF » (lien copiable), « Révoquer » (motif oblig.) ;
//   • génération par portée (tous / niveau / classe) — mêmes endpoints que
//     le web ; suppression globale / par niveau / par classe ;
//   • « Paramètres Design » : bottom sheet avec aperçu live (palettes
//     Classique/Moderne/Minimaliste/Bilingue, palette auto logo, éléments
//     affichés, conditions, heures maternelle) → PUT card-settings.
//
// Endpoints (identiques au web, BFF `/api` = base Dio) :
//   GET  /settings/identity                       → identité école
//   PUT  /settings/identity/card-settings         → design des cartes
//   GET  /students/id-cards/stats                 → stats
//   GET  /students/id-cards/grouped-by-class      → cartes + élèves sans carte
//   GET  /students/id-cards/director-seals        → cachet/signature/niveau
//   POST /students/id-cards/generate-bulk         → génération par lot
//   PUT  /students/id-cards/:id/revoke            → révocation
//   DELETE /students/id-cards/all|by-level/:id|by-class/:id
//   GET  /students/id-cards/:id/download          → PDF individuel
//   GET  /students/id-cards/class/:id/bundle-pdf  → PDF groupé par classe
//   GET  /all-classes                             → sélecteurs niveau/classe
//   GET  /students                                → secours (liste élèves)
// ═══════════════════════════════════════════════════════════════════════════

// ── Couleurs tailwind du web (statuts, boutons, badges) ──────────────────────
const Color _kGreen600 = Color(0xFF16A34A);
const Color _kGreen700 = Color(0xFF15803D);
const Color _kBlue600 = Color(0xFF2563EB);
const Color _kBlue700 = Color(0xFF1D4ED8);
const Color _kBlue100 = Color(0xFFDBEAFE);
const Color _kBlue200 = Color(0xFFBFDBFE);
const Color _kBlue50 = Color(0xFFEFF6FF);
const Color _kEmerald600 = Color(0xFF059669);
const Color _kEmerald700 = Color(0xFF047857);
const Color _kEmerald100 = Color(0xFFD1FAE5);
const Color _kEmerald50 = Color(0xFFECFDF5);
const Color _kAmber600 = Color(0xFFD97706);
const Color _kAmber700 = Color(0xFFB45309);
const Color _kAmber800 = Color(0xFF92400E);
const Color _kAmber100 = Color(0xFFFEF3C7);
const Color _kAmber200 = Color(0xFFFDE68A);
const Color _kAmber50 = Color(0xFFFFFBEB);
const Color _kRose600 = Color(0xFFE11D48);
const Color _kRose700 = Color(0xFFBE123C);
const Color _kRose200 = Color(0xFFFECDD3);
const Color _kRose50 = Color(0xFFFFF1F2);
const Color _kIndigo700 = Color(0xFF4338CA);
const Color _kIndigo200 = Color(0xFFC7D2FE);
const Color _kIndigo50 = Color(0xFFEEF2FF);
const Color _kCrimson600 = Color(0xFFDC2626);
const Color _kCrimsonDeep = Color(0xFFB91C1C);
const Color _kSlate800 = Color(0xFF1E293B);
const Color _kSlate700 = Color(0xFF334155);
const Color _kSlate500 = Color(0xFF64748B);
const Color _kSlate400 = Color(0xFF94A3B8);
const Color _kSlate200 = Color(0xFFE2E8F0);
const Color _kSlate100 = Color(0xFFF1F5F9);
const Color _kSlate50 = Color(0xFFF8FAFC);

/// Présentation des 4 presets système — réplique `SYSTEM_PRESETS_META` web.
const List<({String key, String name, String description, String primary, String secondary})>
    _kDesignPresets = <({String key, String name, String description, String primary, String secondary})>[
  (
    key: 'CLASSIQUE',
    name: 'Classique',
    description: 'Bleu marine institutionnel',
    primary: '#0D1F6E',
    secondary: '#1A237E',
  ),
  (
    key: 'MODERNE',
    name: 'Moderne',
    description: 'Vert émeraude contemporain',
    primary: '#0F766E',
    secondary: '#14B8A6',
  ),
  (
    key: 'MINIMALISTE',
    name: 'Minimaliste',
    description: 'Gris anthracite épuré',
    primary: '#1F2937',
    secondary: '#374151',
  ),
  (
    key: 'BILINGUE',
    name: 'Bilingue',
    description: 'Bordeaux francophone',
    primary: '#7C2D12',
    secondary: '#B91C1C',
  ),
];

// ─────────────────────────────────────────────────────────────────────────────
// Modèles de réponse (parse JSON tolérant, null-safe)
// ─────────────────────────────────────────────────────────────────────────────

/// GET /students/id-cards/stats
class StudentsCardsStats {
  final int total;
  final int active;
  final int revoked;
  final int expired;
  final double expiredRate;

  const StudentsCardsStats({
    required this.total,
    required this.active,
    required this.revoked,
    required this.expired,
    required this.expiredRate,
  });

  factory StudentsCardsStats.fromJson(Map<String, dynamic> json) =>
      StudentsCardsStats(
        total: _i(json['total']),
        active: _i(json['active']),
        revoked: _i(json['revoked']),
        expired: _i(json['expired']),
        expiredRate: _d(json['expiredRate']),
      );
}

/// Élève actif de la classe SANS carte (`PendingStudent` web).
class StudentsCardsPendingStudent {
  final String id;
  final String firstName;
  final String lastName;
  final String? matricule;
  final String? studentCode;
  final String? photoUrl;

  const StudentsCardsPendingStudent({
    required this.id,
    required this.firstName,
    required this.lastName,
    this.matricule,
    this.studentCode,
    this.photoUrl,
  });

  factory StudentsCardsPendingStudent.fromJson(Map<String, dynamic> json) =>
      StudentsCardsPendingStudent(
        id: _s(json['id']) ?? '',
        firstName: _s(json['firstName']) ?? '',
        lastName: _s(json['lastName']) ?? '',
        matricule: _s(json['matricule']),
        studentCode: _s(json['studentCode']),
        photoUrl: _s(json['photoUrl']),
      );

  String get code =>
      (matricule?.isNotEmpty ?? false) ? matricule! : (studentCode ?? '—');
}

/// Carte d'un élève (`GroupedCard` web + champs `(card as any)` réels).
class StudentsCardsGroupedCard {
  final String id;
  final String cardNumber;
  final String? qrPayload;
  final String? qrHash;
  final bool isActive;
  final bool isRevoked;
  final String? generatedAt;
  final String? validUntil;
  final String? pdfPath;
  final StudentsCardsCardStudent student;
  final StudentsCardsGuardian? guardian;
  final String className;
  final String levelName;
  final String? levelId;
  final String? levelCode;

  const StudentsCardsGroupedCard({
    required this.id,
    required this.cardNumber,
    this.qrPayload,
    this.qrHash,
    required this.isActive,
    required this.isRevoked,
    this.generatedAt,
    this.validUntil,
    this.pdfPath,
    required this.student,
    this.guardian,
    required this.className,
    required this.levelName,
    this.levelId,
    this.levelCode,
  });

  factory StudentsCardsGroupedCard.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> studentNode =
        json['student'] is Map<String, dynamic>
            ? json['student'] as Map<String, dynamic>
            : const <String, dynamic>{};
    return StudentsCardsGroupedCard(
      id: _s(json['id']) ?? '',
      cardNumber: _s(json['cardNumber']) ?? '',
      qrPayload: _s(json['qrPayload']),
      qrHash: _s(json['qrHash']),
      isActive: json['isActive'] == true,
      isRevoked: json['isRevoked'] == true,
      generatedAt: _s(json['generatedAt'] ?? json['createdAt']),
      validUntil: _s(json['validUntil']),
      pdfPath: _s(json['pdfPath']),
      student: StudentsCardsCardStudent.fromJson(studentNode),
      guardian: json['guardian'] is Map<String, dynamic>
          ? StudentsCardsGuardian.fromJson(
              json['guardian'] as Map<String, dynamic>)
          : null,
      className: _s(json['className']) ?? '',
      levelName: _s(json['levelName']) ?? '',
      levelId: _s(json['levelId']),
      levelCode: _s(json['levelCode']),
    );
  }

  /// Conversion vers le modèle consommé par [StudentsIdCardVisual]
  /// (interface `CardData` du web) — tous les champs portés, statuts inclus.
  StudentsCardsCardData toCardData() => StudentsCardsCardData(
        id: id,
        cardNumber: cardNumber,
        qrPayload: qrPayload,
        qrHash: qrHash,
        isActive: isActive,
        isRevoked: isRevoked,
        generatedAt: generatedAt,
        validUntil: validUntil,
        student: student,
        guardian: guardian,
        className: className,
        levelName: levelName,
        levelId: levelId,
        levelCode: levelCode,
      );
}

/// Classe d'un niveau (`GroupedClass` web).
class StudentsCardsGroupedClass {
  final String classId;
  final String className;
  final int cardsCount;
  final int activeCount;
  final int pendingCount;
  final List<StudentsCardsPendingStudent> pendingStudents;
  final List<StudentsCardsGroupedCard> cards;

  const StudentsCardsGroupedClass({
    required this.classId,
    required this.className,
    required this.cardsCount,
    required this.activeCount,
    required this.pendingCount,
    required this.pendingStudents,
    required this.cards,
  });

  factory StudentsCardsGroupedClass.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> classNode = json['class'] is Map<String, dynamic>
        ? json['class'] as Map<String, dynamic>
        : const <String, dynamic>{};
    return StudentsCardsGroupedClass(
      classId: _s(classNode['id']) ?? '',
      className: _s(classNode['name']) ?? '',
      cardsCount: _i(json['cardsCount']),
      activeCount: _i(json['activeCount']),
      pendingCount:
          json['pendingCount'] == null ? 0 : _i(json['pendingCount']),
      pendingStudents: (json['pendingStudents'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(StudentsCardsPendingStudent.fromJson)
          .toList(),
      cards: (json['cards'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(StudentsCardsGroupedCard.fromJson)
          .toList(),
    );
  }
}

/// Niveau scolaire (`GroupedLevel` web).
class StudentsCardsGroupedLevel {
  final String levelId;
  final String levelName;
  final String levelCode;
  final List<StudentsCardsGroupedClass> classes;

  const StudentsCardsGroupedLevel({
    required this.levelId,
    required this.levelName,
    required this.levelCode,
    required this.classes,
  });

  factory StudentsCardsGroupedLevel.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> levelNode =
        json['level'] is Map<String, dynamic>
            ? json['level'] as Map<String, dynamic>
            : const <String, dynamic>{};
    return StudentsCardsGroupedLevel(
      levelId: _s(levelNode['id']) ?? '',
      levelName: _s(levelNode['name']) ?? '',
      levelCode: _s(levelNode['code']) ?? '',
      classes: (json['classes'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(StudentsCardsGroupedClass.fromJson)
          .toList(),
    );
  }
}

/// Résultat groupé (`GroupedResult` web).
class StudentsCardsGroupedResult {
  final String academicYearId;
  final List<StudentsCardsGroupedLevel> levels;
  final int totalCards;
  final int totalPending;
  final int? totalEligible;

  const StudentsCardsGroupedResult({
    required this.academicYearId,
    required this.levels,
    required this.totalCards,
    required this.totalPending,
    this.totalEligible,
  });

  factory StudentsCardsGroupedResult.fromJson(Map<String, dynamic> json) =>
      StudentsCardsGroupedResult(
        academicYearId: _s(json['academicYearId']) ?? '',
        levels: (json['levels'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(StudentsCardsGroupedLevel.fromJson)
            .toList(),
        totalCards: _i(json['totalCards']),
        totalPending:
            json['totalPending'] == null ? 0 : _i(json['totalPending']),
        totalEligible: json['totalEligible'] == null
            ? null
            : _i(json['totalEligible']),
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Helpers de parsing tolérants (symboles privés d'autres fichiers
// inaccessibles — recopiés localement)
// ─────────────────────────────────────────────────────────────────────────────

int _i(dynamic v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? fallback;
  return fallback;
}

double _d(dynamic v, [double fallback = 0]) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v) ?? fallback;
  return fallback;
}

String? _s(dynamic v) => v is String ? v : (v == null ? null : '$v');

// ─────────────────────────────────────────────────────────────────────────────
// Repository privé — pattern _getRaw/_get/_clean (Dio), échec silencieux,
// timeouts étendus identiques au web (génération 5 min, grouped 2 min).
// ─────────────────────────────────────────────────────────────────────────────
class _CardsRepository {
  _CardsRepository(this._dio);

  final Dio _dio;

  Future<dynamic> _getRaw(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
    Duration? timeout,
  }) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(
        path,
        queryParameters: _clean(query),
        options: timeout == null
            ? null
            : Options(receiveTimeout: timeout, sendTimeout: timeout),
      );
      return res.data;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _get(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
    Duration? timeout,
  }) async {
    final dynamic data = await _getRaw(path, query: query, timeout: timeout);
    return data is Map<String, dynamic> ? data : null;
  }

  Future<Map<String, dynamic>?> _send(
    String method,
    String path, {
    Map<String, dynamic>? data,
    Map<String, dynamic> query = const <String, dynamic>{},
    Duration? timeout,
  }) async {
    try {
      final Response<dynamic> res = await _dio.request<dynamic>(
        path,
        data: data,
        queryParameters: _clean(query),
        options: Options(
          method: method,
          receiveTimeout: timeout,
          sendTimeout: timeout,
        ),
      );
      return res.data is Map<String, dynamic>
          ? res.data as Map<String, dynamic>
          : const <String, dynamic>{};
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

  /// Identité école — GET /settings/identity (objet OU tableau, comme le web).
  Future<StudentsCardsIdentity?> identity() async {
    final dynamic raw = await _getRaw('/settings/identity');
    Map<String, dynamic>? node;
    if (raw is List<dynamic>) {
      for (final dynamic item in raw) {
        if (item is Map<String, dynamic>) {
          node = item;
          break;
        }
      }
    } else if (raw is Map<String, dynamic>) {
      node = raw['data'] is Map<String, dynamic>
          ? raw['data'] as Map<String, dynamic>
          : raw;
    }
    return node == null ? null : StudentsCardsIdentity.fromJson(node);
  }

  /// GET /students/id-cards/stats (timeout 60 s comme le web).
  Future<StudentsCardsStats?> stats(String academicYearId) async {
    final Map<String, dynamic>? data = await _get(
      '/students/id-cards/stats',
      query: <String, dynamic>{'academicYearId': academicYearId},
      timeout: const Duration(seconds: 60),
    );
    return data == null ? null : StudentsCardsStats.fromJson(data);
  }

  /// GET /students/id-cards/grouped-by-class (timeout 120 s comme le web).
  Future<StudentsCardsGroupedResult?> grouped(String academicYearId) async {
    final Map<String, dynamic>? data = await _get(
      '/students/id-cards/grouped-by-class',
      query: <String, dynamic>{'academicYearId': academicYearId},
      timeout: const Duration(seconds: 120),
    );
    return data == null ? null : StudentsCardsGroupedResult.fromJson(data);
  }

  /// GET /all-classes — sélecteurs niveau/classe du modal de génération.
  Future<List<ClassOption>?> allClasses(String academicYearId) async {
    final dynamic data = await _getRaw(
      '/all-classes',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    final List<dynamic> list = data is List
        ? data
        : (data is Map
            ? data['data'] as List<dynamic>? ?? const <dynamic>[]
            : const <dynamic>[]);
    return list
        .whereType<Map<String, dynamic>>()
        .map(ClassOption.fromJson)
        .where((ClassOption c) => c.id.isNotEmpty)
        .toList();
  }

  /// GET /students/id-cards/director-seals?schoolLevelId=… (par niveau).
  Future<StudentsCardsSeals?> directorSeals(String schoolLevelId) async {
    final Map<String, dynamic>? data = await _get(
      '/students/id-cards/director-seals',
      query: <String, dynamic>{'schoolLevelId': schoolLevelId},
    );
    return data == null ? null : StudentsCardsSeals.fromJson(data);
  }

  /// POST /students/id-cards/generate-bulk (timeout 5 min comme le web).
  Future<Map<String, dynamic>?> generateBulk(
          Map<String, dynamic> payload) =>
      _send(
        'POST',
        '/students/id-cards/generate-bulk',
        data: payload,
        timeout: const Duration(minutes: 5),
      );

  /// PUT /students/id-cards/:cardId/revoke {reason}.
  Future<bool> revokeCard(String cardId, String reason) async {
    final Map<String, dynamic>? res = await _send(
      'PUT',
      '/students/id-cards/$cardId/revoke',
      data: <String, dynamic>{'reason': reason},
    );
    return res != null;
  }

  /// DELETE /students/id-cards/all (timeout 60 s).
  Future<Map<String, dynamic>?> deleteAll(String? academicYearId) => _send(
        'DELETE',
        '/students/id-cards/all',
        query: <String, dynamic>{'academicYearId': academicYearId},
        timeout: const Duration(seconds: 60),
      );

  /// DELETE /students/id-cards/by-level/:levelId.
  Future<Map<String, dynamic>?> deleteByLevel(
          String levelId, String? academicYearId) =>
      _send(
        'DELETE',
        '/students/id-cards/by-level/$levelId',
        query: <String, dynamic>{'academicYearId': academicYearId},
        timeout: const Duration(seconds: 60),
      );

  /// DELETE /students/id-cards/by-class/:classId.
  Future<Map<String, dynamic>?> deleteByClass(
          String classId, String? academicYearId) =>
      _send(
        'DELETE',
        '/students/id-cards/by-class/$classId',
        query: <String, dynamic>{'academicYearId': academicYearId},
        timeout: const Duration(seconds: 60),
      );

  /// PUT /settings/identity/card-settings.
  Future<bool> saveCardSettings(Map<String, dynamic> settings) async {
    final Map<String, dynamic>? res = await _send(
      'PUT',
      '/settings/identity/card-settings',
      data: settings,
    );
    return res != null;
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

  /// Secours : GET /students (liste paginée du module — mêmes paramètres que
  /// le web : academicYearId, page, limit, search) quand l'endpoint cartes
  /// groupées est indisponible.
  Future<List<StudentListItem>?> students({
    required String academicYearId,
    int page = 1,
    int limit = 200,
    String? search,
  }) async {
    final Map<String, dynamic>? data = await _get(
      '/students',
      query: <String, dynamic>{
        'academicYearId': academicYearId,
        'page': '$page',
        'limit': '$limit',
        'search': search,
      },
    );
    if (data == null) return null;
    final List<dynamic> list =
        data['data'] as List<dynamic>? ?? const <dynamic>[];
    return list
        .whereType<Map<String, dynamic>>()
        .map(StudentListItem.fromJson)
        .where((StudentListItem s) => s.id.isNotEmpty)
        .toList();
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Onglet principal
// ═══════════════════════════════════════════════════════════════════════════
class StudentsCardsTab extends ConsumerStatefulWidget {
  const StudentsCardsTab({super.key});

  @override
  ConsumerState<StudentsCardsTab> createState() => _StudentsCardsTabState();
}

class _StudentsCardsTabState extends ConsumerState<StudentsCardsTab> {
  final TextEditingController _searchCtrl = TextEditingController();

  bool _loading = true;
  bool _failed = false;
  String? _yearId;
  StudentsCardsIdentity? _identity;
  StudentsCardsStats? _stats;
  StudentsCardsGroupedResult? _grouped;
  List<StudentListItem> _fallbackStudents = const <StudentListItem>[];
  bool _fallbackMode = false;
  final Map<String, StudentsCardsSeals> _sealsByLevel =
      <String, StudentsCardsSeals>{};
  final Set<String> _expandedLevels = <String>{};
  final Set<String> _expandedClasses = <String>{};
  final Map<String, StudentsCardFace> _faces = <String, StudentsCardFace>{};
  final List<ClassOption> _allClasses = <ClassOption>[];
  bool _generating = false;
  bool _deletingAll = false;
  String? _deletingLevelId;
  String? _deletingClassId;
  String _subTab = 'list';
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  _CardsRepository get _repo =>
      _CardsRepository(ref.read(apiClientProvider).dio);

  // ── Chargement (stats + cartes groupées + identité + classes + seals) ─────

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    final String? tenantYear =
        ref.read(authControllerProvider).tenant?.academicYearId;
    final String? yearId = tenantYear ?? await _repo.activeYearId();
    if (!mounted) return;
    if (yearId == null || yearId.isEmpty) {
      setState(() {
        _loading = false;
        _failed = true;
      });
      return;
    }
    _yearId = yearId;

    final StudentsCardsStats? stats = await _repo.stats(yearId);
    final StudentsCardsGroupedResult? grouped = await _repo.grouped(yearId);
    final StudentsCardsIdentity? identity = await _repo.identity();
    final List<ClassOption>? classes = await _repo.allClasses(yearId);
    if (!mounted) return;

    setState(() {
      _identity = identity;
      _allClasses
        ..clear()
        ..addAll(classes ?? const <ClassOption>[]);
      _stats = stats;
      _grouped = grouped;
    });

    if (_grouped != null) {
      // Seals (signature + cachet + directeur) par niveau — non bloquant.
      final Map<String, StudentsCardsSeals> seals =
          <String, StudentsCardsSeals>{};
      for (final StudentsCardsGroupedLevel lvl in _grouped!.levels) {
        if (lvl.levelId.isEmpty) continue;
        final StudentsCardsSeals? s = await _repo.directorSeals(lvl.levelId);
        if (s != null) seals[lvl.levelId] = s;
      }
      if (!mounted) return;
      setState(() {
        _sealsByLevel
          ..clear()
          ..addAll(seals);
        _fallbackMode = false;
        _fallbackStudents = const <StudentListItem>[];
        if (_expandedLevels.isEmpty && _grouped!.levels.isNotEmpty) {
          _expandedLevels.add(_grouped!.levels.first.levelId);
        }
        _loading = false;
      });
    } else {
      // Endpoint groupées indisponible → secours : liste des élèves
      // (GET /students, mêmes paramètres que le module web).
      final List<StudentListItem>? students =
          await _repo.students(academicYearId: yearId);
      if (!mounted) return;
      setState(() {
        _fallbackMode = true;
        _fallbackStudents = students ?? const <StudentListItem>[];
        _failed = students == null && _stats == null;
        _loading = false;
      });
    }
  }

  // ── Identité école + seals du niveau (équivalent identityForLevel web) ────

  StudentsCardsIdentity? identityForLevel(String? levelId) {
    final StudentsCardsIdentity? base = _identity;
    if (base == null) return null;
    final StudentsCardsSeals? seals =
        (levelId == null || levelId.isEmpty) ? null : _sealsByLevel[levelId];
    return base.withSeals(seals);
  }

  /// Carte provisoire construite depuis GET /students (secours, sans carte
  /// générée : numéro = matricule, dates « — », QR stylisé).
  StudentsCardsCardData _cardFromStudent(StudentListItem s) {
    return StudentsCardsCardData(
      id: s.id,
      cardNumber: s.code,
      student: StudentsCardsCardStudent(
        id: s.id,
        firstName: s.firstName,
        lastName: s.lastName,
        matricule: s.matricule,
        studentCode: s.studentCode,
        photoUrl: s.photoUrl,
        dateOfBirth: s.dateOfBirth,
      ),
      className: s.className ?? '',
      levelName: s.levelLabel ?? '',
    );
  }

  StudentsCardsCardData? _firstPreviewCard() {
    final StudentsCardsGroupedResult? grouped = _grouped;
    if (grouped != null) {
      for (final StudentsCardsGroupedLevel lvl in grouped.levels) {
        for (final StudentsCardsGroupedClass cls in lvl.classes) {
          if (cls.cards.isNotEmpty) return cls.cards.first.toCardData();
        }
      }
    }
    if (_fallbackStudents.isNotEmpty) {
      return _cardFromStudent(_fallbackStudents.first);
    }
    return null;
  }

  // ── Filtrage recherche (cartes ET élèves sans carte — logique web) ────────

  List<StudentsCardsGroupedLevel> _filteredLevels(
      StudentsCardsGroupedResult grouped) {
    final String q = _search.trim().toLowerCase();
    if (q.isEmpty) return grouped.levels;
    final List<StudentsCardsGroupedLevel> out = <StudentsCardsGroupedLevel>[];
    for (final StudentsCardsGroupedLevel lvl in grouped.levels) {
      final List<StudentsCardsGroupedClass> classes =
          <StudentsCardsGroupedClass>[];
      for (final StudentsCardsGroupedClass cls in lvl.classes) {
        final List<StudentsCardsGroupedCard> cards = cls.cards
            .where((StudentsCardsGroupedCard card) {
              final String name =
                  '${card.student.firstName} ${card.student.lastName}'
                      .toLowerCase();
              return name.contains(q) ||
                  (card.student.matricule ?? '').toLowerCase().contains(q) ||
                  card.cardNumber.toLowerCase().contains(q);
            })
            .toList();
        final List<StudentsCardsPendingStudent> pending = cls.pendingStudents
            .where((StudentsCardsPendingStudent s) {
              final String name =
                  '${s.firstName} ${s.lastName}'.toLowerCase();
              return name.contains(q) ||
                  (s.matricule ?? '').toLowerCase().contains(q);
            })
            .toList();
        if (cards.isNotEmpty || pending.isNotEmpty) {
          classes.add(StudentsCardsGroupedClass(
            classId: cls.classId,
            className: cls.className,
            cardsCount: cards.length,
            activeCount: cls.activeCount,
            pendingCount: pending.length,
            pendingStudents: pending,
            cards: cards,
          ));
        }
      }
      if (classes.isNotEmpty) {
        out.add(StudentsCardsGroupedLevel(
          levelId: lvl.levelId,
          levelName: lvl.levelName,
          levelCode: lvl.levelCode,
          classes: classes,
        ));
      }
    }
    return out;
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final branding = ref.watch(tenantBrandingProvider);
    return RefreshIndicator(
      color: HelmPalette.navySite,
      onRefresh: _load,
      child: _loading
          ? _buildLoadingView()
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              children: _buildChildren(
                brandPrimary: branding?.primary,
                brandSecondary: branding?.secondary,
              ),
            ),
    );
  }

  Widget _buildLoadingView() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        const ShimmerBox(width: double.infinity, height: 44, radius: 12),
        const SizedBox(height: 10),
        const ShimmerBox(width: double.infinity, height: 96, radius: 14),
        const SizedBox(height: 10),
        for (int i = 0; i < 3; i++)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: ShimmerBox(width: double.infinity, height: 220, radius: 14),
          ),
      ],
    );
  }

  List<Widget> _buildChildren({
    required Color? brandPrimary,
    required Color? brandSecondary,
  }) {
    return <Widget>[
      // ── En-tête : titre + sous-onglets (web switch) ──
      Row(
        children: <Widget>[
          const Icon(Icons.credit_card, size: 18, color: _kBlue600),
          const SizedBox(width: 8),
          const Text(
            'Cartes Scolaires',
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w800,
              color: HelmPalette.navy900,
              letterSpacing: -0.2,
            ),
          ),
        ],
      ),
      const SizedBox(height: 10),
      _SubTabSwitch(active: _subTab, onSelect: _onSubTab),
      const SizedBox(height: 14),

      if (_failed)
        ErrorPanel(
          message:
              'Impossible de charger les cartes scolaires. Vérifiez votre '
              'connexion puis réessayez.',
          onRetry: _load,
        )
      else ...<Widget>[
        _buildActionBar(),
        const SizedBox(height: 10),
        if (_stats != null) ...<Widget>[
          _buildStats(),
          const SizedBox(height: 10),
        ],
        _buildSearchField(),
        const SizedBox(height: 12),
        ..._buildBody(
          brandPrimary: brandPrimary,
          brandSecondary: brandSecondary,
        ),
      ],
    ];
  }

  Future<void> _onSubTab(String id) async {
    if (id == 'design') {
      await _openSettingsSheet();
      if (mounted) setState(() => _subTab = 'list');
    } else {
      setState(() => _subTab = 'list');
    }
  }

  // ── Barre d'actions : Générer → Supprimer → Paramétrage (ordre web) ───────

  Widget _buildActionBar() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        GradientButton(
          label: _generating ? 'Génération...' : 'Générer les cartes',
          icon: Icons.groups,
          height: 40,
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[_kGreen600, _kGreen700],
          ),
          onPressed: (_generating || _loading) ? null : _openGenerateSheet,
        ),
        if ((_stats?.total ?? 0) > 0)
          _GhostButton(
            label: _deletingAll ? 'Suppression...' : 'Supprimer toutes les cartes',
            icon: Icons.delete_outline,
            color: _kRose700,
            background: _kRose50,
            borderColor: _kRose200,
            loading: _deletingAll,
            onPressed: (_deletingAll || _generating) ? null : _confirmDeleteAll,
          ),
        _GhostButton(
          label: 'Paramétrage',
          icon: Icons.settings_outlined,
          color: _kSlate700,
          background: _kSlate100,
          borderColor: _kSlate200,
          onPressed: _openSettingsSheet,
        ),
      ],
    );
  }

  // ── Stats compactes (Total / Actives / Sans carte / Révoquées / Expirées) ─

  Widget _buildStats() {
    final StudentsCardsStats stats = _stats!;
    final int pending = _grouped?.totalPending ?? 0;
    final List<({String label, int value, IconData icon, Color fg, Color bg})>
        items = <({String label, int value, IconData icon, Color fg, Color bg})>[
      (
        label: 'Total',
        value: stats.total,
        icon: Icons.credit_card,
        fg: _kBlue600,
        bg: _kBlue50,
      ),
      (
        label: 'Actives',
        value: stats.active,
        icon: Icons.check_circle,
        fg: _kEmerald600,
        bg: _kEmerald50,
      ),
      (
        label: 'Sans carte',
        value: pending,
        icon: Icons.error_outline,
        fg: _kAmber600,
        bg: _kAmber50,
      ),
      (
        label: 'Révoquées',
        value: stats.revoked,
        icon: Icons.cancel_outlined,
        fg: _kRose600,
        bg: _kRose50,
      ),
      (
        label: 'Expirées',
        value: stats.expired,
        icon: Icons.error_outline,
        fg: _kAmber600,
        bg: _kAmber50,
      ),
    ];
    final List<Widget> rows = <Widget>[];
    for (int i = 0; i < items.length; i += 2) {
      final List<Widget> rowChildren = <Widget>[
        Expanded(
          child: _MiniStat(
            label: items[i].label,
            value: items[i].value,
            icon: items[i].icon,
            fg: items[i].fg,
            bg: items[i].bg,
          ),
        ),
      ];
      if (i + 1 < items.length) {
        rowChildren.add(
          Expanded(
            child: _MiniStat(
              label: items[i + 1].label,
              value: items[i + 1].value,
              icon: items[i + 1].icon,
              fg: items[i + 1].fg,
              bg: items[i + 1].bg,
            ),
          ),
        );
      } else {
        rowChildren.add(const Spacer());
      }
      rows
        ..add(Row(children: rowChildren))
        ..add(const SizedBox(height: 8));
    }
    return Column(children: rows);
  }

  Widget _buildSearchField() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _kSlate200),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: TextField(
        controller: _searchCtrl,
        onChanged: (String v) => setState(() => _search = v),
        style: const TextStyle(fontSize: 12.5, color: HelmPalette.graphite900),
        decoration: const InputDecoration(
          isDense: true,
          border: InputBorder.none,
          prefixIcon: Icon(Icons.search, size: 16, color: _kSlate400),
          hintText: 'Rechercher un élève, matricule, numéro de carte...',
          hintStyle: TextStyle(fontSize: 11.5, color: _kSlate400),
        ),
      ),
    );
  }

  // ── Corps : états vides (textes exacts du web) ou arborescence ────────────

  List<Widget> _buildBody({
    required Color? brandPrimary,
    required Color? brandSecondary,
  }) {
    final StudentsCardsGroupedResult? grouped = _grouped;
    if (grouped == null) {
      if (_fallbackMode && _fallbackStudents.isNotEmpty) {
        return <Widget>[
          const _EmptyPanel(
            icon: Icons.credit_card,
            title: 'Aucune carte scolaire générée',
            subtitle:
                'Cliquez sur « Générer les cartes » pour commencer.',
          ),
          const SizedBox(height: 12),
          for (int i = 0; i < _fallbackStudents.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: FadeSlideIn(
                delay: Duration(milliseconds: 30 * (i % 8)),
                child: _buildCardTile(
                  _cardFromStudent(_fallbackStudents[i]),
                  levelId: null,
                  brandPrimary: brandPrimary,
                  brandSecondary: brandSecondary,
                  provisional: true,
                  index: i,
                ),
              ),
            ),
        ];
      }
      return const <Widget>[
        _EmptyPanel(
          icon: Icons.credit_card,
          title: 'Aucune carte scolaire générée',
          subtitle: 'Cliquez sur « Générer les cartes » pour commencer.',
        ),
      ];
    }

    // Ordre des états identique au web.
    if (grouped.totalCards == 0 && grouped.totalPending == 0) {
      return const <Widget>[
        _EmptyPanel(
          icon: Icons.credit_card,
          title: 'Aucune carte scolaire générée',
          subtitle: 'Cliquez sur « Générer les cartes » pour commencer.',
        ),
      ];
    }
    if (grouped.totalCards == 0) {
      return <Widget>[
        _EmptyPanel(
          icon: Icons.error_outline,
          iconColor: _kAmber600,
          title:
              'Aucune carte générée pour l\u2019instant — ${grouped.totalPending} '
              'élève(s) actif(s) attendent leur carte.',
          subtitle:
              'Cliquez sur « Générer les cartes » pour les créer en lot.',
          action: GradientButton(
            label: _generating ? 'Génération...' : 'Générer les cartes',
            icon: Icons.groups,
            height: 38,
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[_kGreen600, _kGreen700],
            ),
            onPressed: _generating ? null : _openGenerateSheet,
          ),
        ),
      ];
    }

    final List<StudentsCardsGroupedLevel> levels =
        _filteredLevels(grouped);
    if (levels.isEmpty) {
      return const <Widget>[
        _EmptyPanel(
          icon: Icons.search,
          title: 'Aucune carte ne correspond à votre recherche.',
        ),
      ];
    }

    final List<Widget> out = <Widget>[];
    for (int i = 0; i < levels.length; i++) {
      out.add(
        FadeSlideIn(
          delay: Duration(milliseconds: 30 * (i % 6)),
          child: _buildLevelSection(
            levels[i],
            brandPrimary: brandPrimary,
            brandSecondary: brandSecondary,
          ),
        ),
      );
    }
    return out;
  }

  // ── Section niveau scolaire ───────────────────────────────────────────────

  Widget _buildLevelSection(
    StudentsCardsGroupedLevel level, {
    required Color? brandPrimary,
    required Color? brandSecondary,
  }) {
    final bool isLevelExpanded = _expandedLevels.contains(level.levelId);
    final int totalCardsInLevel = level.classes
        .fold(0, (int sum, StudentsCardsGroupedClass c) => sum + c.cardsCount);
    final int totalActiveInLevel = level.classes
        .fold(0, (int sum, StudentsCardsGroupedClass c) => sum + c.activeCount);
    final int totalPendingInLevel = level.classes.fold(
        0, (int sum, StudentsCardsGroupedClass c) => sum + c.pendingCount);

    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Expanded(
                child: InkWell(
                  onTap: () => _toggleLevel(level.levelId),
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          isLevelExpanded
                              ? Icons.expand_more
                              : Icons.chevron_right,
                          size: 17,
                          color: _kSlate400,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            level.levelName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: _kSlate800,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          level.levelCode.toUpperCase(),
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: _kSlate400,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (totalCardsInLevel > 0)
                _GhostButton(
                  label: _deletingLevelId == level.levelId
                      ? '...'
                      : 'Niveau',
                  icon: Icons.delete_outline,
                  color: _kRose700,
                  background: _kRose50,
                  borderColor: _kRose200,
                  loading: _deletingLevelId == level.levelId,
                  onPressed: (_deletingLevelId == level.levelId || _deletingAll)
                      ? null
                      : () => _confirmDeleteByLevel(level),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: <Widget>[
              _Pill(
                '$totalCardsInLevel carte(s)',
                bg: _kBlue100,
                fg: _kBlue700,
              ),
              _Pill(
                '$totalActiveInLevel active(s)',
                bg: _kEmerald100,
                fg: _kEmerald700,
              ),
              if (totalPendingInLevel > 0)
                _Pill(
                  '$totalPendingInLevel sans carte',
                  bg: _kAmber100,
                  fg: _kAmber800,
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (isLevelExpanded)
            Padding(
              padding: const EdgeInsets.only(left: 22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  for (final StudentsCardsGroupedClass cls in level.classes)
                    _buildClassSection(
                      cls,
                      level: level,
                      brandPrimary: brandPrimary,
                      brandSecondary: brandSecondary,
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  void _toggleLevel(String levelId) {
    setState(() {
      if (_expandedLevels.contains(levelId)) {
        _expandedLevels.remove(levelId);
      } else {
        _expandedLevels.add(levelId);
      }
    });
  }

  void _toggleClass(String classId) {
    setState(() {
      if (_expandedClasses.contains(classId)) {
        _expandedClasses.remove(classId);
      } else {
        _expandedClasses.add(classId);
      }
    });
  }

  // ── Section classe ────────────────────────────────────────────────────────

  Widget _buildClassSection(
    StudentsCardsGroupedClass cls, {
    required StudentsCardsGroupedLevel level,
    required Color? brandPrimary,
    required Color? brandSecondary,
  }) {
    final bool isClassExpanded = _expandedClasses.contains(cls.classId);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          InkWell(
            onTap: () => _toggleClass(cls.classId),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: <Widget>[
                  Icon(
                    isClassExpanded ? Icons.expand_more : Icons.chevron_right,
                    size: 15,
                    color: _kSlate400,
                  ),
                  const SizedBox(width: 6),
                  const Icon(Icons.groups, size: 15, color: _kBlue600),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      cls.className,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: _kSlate700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 2),
          Padding(
            padding: const EdgeInsets.only(left: 21),
            child: Text.rich(
              TextSpan(
                style: const TextStyle(
                  fontSize: 10.5,
                  color: _kSlate400,
                ),
                children: <InlineSpan>[
                  TextSpan(
                    text:
                        '${cls.cardsCount} carte(s) · ${cls.activeCount} active(s)',
                  ),
                  if (cls.pendingCount > 0)
                    TextSpan(
                      text: ' · ${cls.pendingCount} sans carte',
                      style: const TextStyle(
                        color: _kAmber800,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              if (cls.pendingCount > 0)
                _GhostButton(
                  label: _generating ? 'Génération...' : 'Générer (${cls.pendingCount})',
                  icon: Icons.groups,
                  color: _kAmber800,
                  background: _kAmber50,
                  borderColor: _kAmber200,
                  loading: _generating,
                  onPressed: (_generating || _loading)
                      ? null
                      : () => _generateForClass(
                            cls.classId,
                            cls.className,
                            level.levelId,
                          ),
                ),
              _GhostButton(
                label: 'PDF classe',
                icon: Icons.picture_as_pdf,
                color: _kIndigo700,
                background: _kIndigo50,
                borderColor: _kIndigo200,
                onPressed: () => _openClassPdfSheet(cls),
              ),
              if (cls.cardsCount > 0)
                _GhostButton(
                  label: _deletingClassId == cls.classId ? '...' : 'Supprimer',
                  icon: Icons.delete_outline,
                  color: _kRose700,
                  background: _kRose50,
                  borderColor: _kRose200,
                  loading: _deletingClassId == cls.classId,
                  onPressed: (_deletingClassId == cls.classId || _deletingAll)
                      ? null
                      : () => _confirmDeleteByClass(cls),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (isClassExpanded) ...<Widget>[
            for (int i = 0; i < cls.cards.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: FadeSlideIn(
                  delay: Duration(milliseconds: 25 * (i % 8)),
                  child: _buildCardTile(
                    cls.cards[i].toCardData(),
                    levelId: level.levelId,
                    brandPrimary: brandPrimary,
                    brandSecondary: brandSecondary,
                    index: i,
                  ),
                ),
              ),
            if (cls.pendingStudents.isNotEmpty)
              _PendingStudentsPanel(students: cls.pendingStudents),
          ],
        ],
      ),
    );
  }

  // ── Tuile carte : en-tête + visuel recto/verso + actions ──────────────────

  Widget _buildCardTile(
    StudentsCardsCardData card, {
    required String? levelId,
    required Color? brandPrimary,
    required Color? brandSecondary,
    bool provisional = false,
    int index = 0,
  }) {
    final StudentsCardFace face = _faces[card.id] ?? StudentsCardFace.recto;
    final bool revoked = card.isRevoked;
    final bool active = card.isActive;
    final StudentsCardsIdentity? tileIdentity = identityForLevel(levelId);

    String statusLabel;
    Color statusBg;
    Color statusFg;
    Color statusBorder;
    if (revoked) {
      statusLabel = 'Révoquée';
      statusBg = _kRose50;
      statusFg = _kRose700;
      statusBorder = _kRose200;
    } else if (active) {
      statusLabel = 'Active';
      statusBg = _kEmerald50;
      statusFg = _kEmerald700;
      statusBorder = _kEmerald100;
    } else {
      statusLabel = 'Inactive';
      statusBg = _kSlate50;
      statusFg = _kSlate500;
      statusBorder = _kSlate200;
    }

    return HelmCard(
      padding: EdgeInsets.zero,
      radius: 14,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // En-tête carte (avatar + nom + n° carte + statut)
          Container(
            padding: const EdgeInsets.all(10),
            decoration: const BoxDecoration(
              border: Border(
                bottom: BorderSide(color: _kSlate100),
              ),
            ),
            child: Row(
              children: <Widget>[
                _StudentAvatar(
                  photoUrl: card.student.photoUrl,
                  initials: card.student.initials,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '${card.student.lastName.toUpperCase()} '
                        '${card.student.firstName}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _kSlate800,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        card.cardNumber.isEmpty ? '—' : card.cardNumber,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 9.5,
                          color: _kSlate400,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _Pill(
                  statusLabel,
                  bg: statusBg,
                  fg: statusFg,
                  borderColor: statusBorder,
                ),
              ],
            ),
          ),
          // Visuel recto/verso + bouton rotation
          Container(
            color: _kSlate100,
            padding: const EdgeInsets.all(12),
            child: Stack(
              children: <Widget>[
                AnimatedSwitcher(
                  duration: HelmMotion.fast,
                  transitionBuilder: (Widget child, Animation<double> a) =>
                      FadeTransition(opacity: a, child: child),
                  child: StudentsIdCardVisual(
                    key: ValueKey<StudentsCardFace>(face),
                    card: card,
                    face: face,
                    identity: tileIdentity,
                    brandPrimary: brandPrimary,
                    brandSecondary: brandSecondary,
                  ),
                ),
                Positioned(
                  top: 4,
                  right: 4,
                  child: Material(
                    color: _kSlate700,
                    borderRadius: BorderRadius.circular(8),
                    child: InkWell(
                      onTap: () => setState(() {
                        _faces[card.id] = face == StudentsCardFace.recto
                            ? StudentsCardFace.verso
                            : StudentsCardFace.recto;
                      }),
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            const Icon(Icons.sync, size: 11, color: Colors.white),
                            const SizedBox(width: 4),
                            Text(
                              face == StudentsCardFace.recto
                                  ? 'Verso'
                                  : 'Recto',
                              style: const TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Actions
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                _MiniAction(
                  label: 'Visualiser',
                  icon: Icons.visibility,
                  fg: _kIndigo700,
                  bg: _kIndigo50,
                  borderColor: _kIndigo200,
                  onTap: () => _openPreviewDialog(card, levelId),
                ),
                const SizedBox(width: 6),
                _MiniAction(
                  label: 'PDF',
                  icon: Icons.download,
                  fg: _kBlue700,
                  bg: _kBlue50,
                  borderColor: _kBlue200,
                  onTap: () => _openCardPdfSheet(card),
                ),
                if (active && !revoked && !provisional) ...<Widget>[
                  const SizedBox(width: 6),
                  _MiniAction(
                    label: 'Révoquer',
                    icon: Icons.block,
                    fg: _kRose700,
                    bg: _kRose50,
                    borderColor: _kRose200,
                    onTap: () => _openRevokeSheet(card),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Génération (portée tous / niveau / classe — modal web) ────────────────

  Future<void> _openGenerateSheet() async {
    final String? yearId = _yearId;
    if (yearId == null || yearId.isEmpty) {
      _toast('Attention',
          description: 'Aucune année scolaire sélectionnée.', error: true);
      return;
    }
    final List<ClassOption> classes = List<ClassOption>.from(_allClasses);
    final Map<String, ClassOption> levelMap = <String, ClassOption>{};
    for (final ClassOption c in classes) {
      final String? lvlId = c.levelId;
      if (lvlId != null && lvlId.isNotEmpty && !levelMap.containsKey(lvlId)) {
        levelMap[lvlId] = c;
      }
    }
    final List<ClassOption> levelOptions = levelMap.values.toList()
      ..sort((ClassOption a, ClassOption b) => (a.levelLabel ?? '')
          .toLowerCase()
          .compareTo((b.levelLabel ?? '').toLowerCase()));

    String scope = 'all';
    String genLevelId = '';
    String genClassId = '';

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (BuildContext sheetCtx) {
        return StatefulBuilder(
          builder:
              (BuildContext sheetCtx, void Function(void Function()) setSheet) {
            final bool canSubmit = scope == 'all' ||
                (scope == 'level' && genLevelId.isNotEmpty) ||
                (scope == 'class' &&
                    genLevelId.isNotEmpty &&
                    genClassId.isNotEmpty);
            final String infoText = _genInfoText(scope, genLevelId, genClassId);
            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(sheetCtx).viewInsets.bottom,
              ),
              child: SafeArea(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          const Icon(Icons.groups, size: 17, color: _kGreen600),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'Générer les cartes scolaires',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.navy900,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Sélectionnez la portée de la génération. Seuls les '
                        'élèves actifs sans carte existante seront traités.',
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.4,
                          color: HelmPalette.graphite500,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: _ScopeButton(
                              icon: Icons.groups,
                              label: 'Tous les niveaux',
                              selected: scope == 'all',
                              onTap: () => setSheet(() {
                                scope = 'all';
                                genLevelId = '';
                                genClassId = '';
                              }),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _ScopeButton(
                              icon: Icons.layers,
                              label: 'Par niveau',
                              selected: scope == 'level',
                              onTap: () => setSheet(() {
                                scope = 'level';
                                genClassId = '';
                              }),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _ScopeButton(
                              icon: Icons.menu_book,
                              label: 'Par classe',
                              selected: scope == 'class',
                              onTap: () => setSheet(() {
                                scope = 'class';
                              }),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      if (scope != 'all') ...<Widget>[
                        const Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'NIVEAU SCOLAIRE',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: _kSlate500,
                              letterSpacing: 0.6,
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        DropdownButtonFormField<String>(
                          value: genLevelId,
                          isDense: true,
                          decoration: _dropdownDecoration(),
                          items: <DropdownMenuItem<String>>[
                            const DropdownMenuItem<String>(
                              value: '',
                              child: Text(
                                '— Sélectionner un niveau —',
                                style: TextStyle(fontSize: 12.5),
                              ),
                            ),
                            for (final ClassOption lvl in levelOptions)
                              DropdownMenuItem<String>(
                                value: lvl.levelId,
                                child: Text(
                                  lvl.levelLabel ?? lvl.levelId ?? '',
                                  style: const TextStyle(fontSize: 12.5),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (String? v) => setSheet(() {
                            genLevelId = v ?? '';
                            genClassId = '';
                          }),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (scope == 'class' && genLevelId.isNotEmpty) ...<Widget>[
                        const Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'CLASSE',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: _kSlate500,
                              letterSpacing: 0.6,
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        DropdownButtonFormField<String>(
                          value: genClassId,
                          isDense: true,
                          decoration: _dropdownDecoration(),
                          items: <DropdownMenuItem<String>>[
                            const DropdownMenuItem<String>(
                              value: '',
                              child: Text(
                                '— Sélectionner une classe —',
                                style: TextStyle(fontSize: 12.5),
                              ),
                            ),
                            for (final ClassOption c in classes)
                              if (c.levelId == genLevelId)
                                DropdownMenuItem<String>(
                                  value: c.id,
                                  child: Text(
                                    c.name,
                                    style: const TextStyle(fontSize: 12.5),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                          ],
                          onChanged: (String? v) =>
                              setSheet(() => genClassId = v ?? ''),
                        ),
                        const SizedBox(height: 12),
                      ],
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: _kBlue50,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: _kBlue200),
                        ),
                        child: Text(
                          infoText,
                          style: const TextStyle(
                            fontSize: 11.5,
                            height: 1.45,
                            color: _kBlue700,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: SizedBox(
                              height: 44,
                              child: TextButton(
                                onPressed: () => Navigator.of(sheetCtx).pop(),
                                style: TextButton.styleFrom(
                                  backgroundColor: _kSlate100,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                child: const Text(
                                  'Annuler',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: _kSlate700,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: GradientButton(
                              label:
                                  _generating ? 'Génération...' : 'Générer',
                              icon: Icons.groups,
                              height: 44,
                              gradient: const LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: <Color>[_kGreen600, _kGreen700],
                              ),
                              onPressed: (canSubmit && !_generating)
                                  ? () {
                                      Navigator.of(sheetCtx).pop();
                                      _confirmGenerate(
                                        scope: scope,
                                        levelId: genLevelId,
                                        classId: genClassId,
                                      );
                                    }
                                  : null,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  InputDecoration _dropdownDecoration() {
    return InputDecoration(
      isDense: true,
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: _kSlate200),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: _kSlate200),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: HelmPalette.navy600),
      ),
    );
  }

  String _genInfoText(String scope, String levelId, String classId) {
    if (scope == 'all') {
      return '🌍 Génération pour TOUS les élèves actifs sans carte (tous '
          'niveaux confondus). Cela peut prendre plusieurs minutes.';
    }
    if (scope == 'level') {
      return levelId.isNotEmpty
          ? '📚 Génération pour le niveau sélectionné uniquement.'
          : '⚠️ Veuillez sélectionner un niveau scolaire.';
    }
    return classId.isNotEmpty
        ? '🏫 Génération pour la classe sélectionnée uniquement.'
        : (levelId.isEmpty
            ? '⚠️ Veuillez d\u2019abord sélectionner un niveau, puis une classe.'
            : '⚠️ Veuillez sélectionner une classe.');
  }

  Future<void> _confirmGenerate({
    required String scope,
    required String levelId,
    required String classId,
  }) async {
    final String? yearId = _yearId;
    if (yearId == null) return;
    if (scope == 'level' && levelId.isEmpty) {
      _toast('Attention',
          description: 'Veuillez sélectionner un niveau scolaire.',
          error: true);
      return;
    }
    if (scope == 'class' && classId.isEmpty) {
      _toast('Attention',
          description: 'Veuillez sélectionner une classe.', error: true);
      return;
    }

    final Map<String, dynamic> payload = <String, dynamic>{
      'academicYearId': yearId,
    };
    String scopeLabel = 'tous les niveaux';
    if (scope == 'level') {
      payload['schoolLevelId'] = levelId;
      String levelName = 'niveau sélectionné';
      for (final ClassOption c in _allClasses) {
        if (c.levelId == levelId && (c.levelLabel ?? '').isNotEmpty) {
          levelName = c.levelLabel!;
          break;
        }
      }
      scopeLabel = 'le niveau $levelName';
    } else if (scope == 'class') {
      payload['classId'] = classId;
      String className = 'sélectionnée';
      String? levelIdOf;
      for (final ClassOption c in _allClasses) {
        if (c.id == classId) {
          className = c.name;
          levelIdOf = c.levelId;
          break;
        }
      }
      if (levelIdOf != null && levelIdOf.isNotEmpty) {
        payload['schoolLevelId'] = levelIdOf; // nécessaire pour le backend
      }
      scopeLabel = 'la classe $className';
    }

    final bool ok = await _confirm(
      'Des cartes seront générées pour les élèves actifs sans carte '
      '($scopeLabel). Cela peut prendre plusieurs minutes. '
      'Voulez-vous continuer ?',
      'Générer les cartes',
    );
    if (!ok) return;
    await _runGenerate(payload: payload, scopeLabel: scopeLabel);
  }

  Future<void> _generateForClass(
    String classId,
    String className,
    String schoolLevelId,
  ) async {
    final String? yearId = _yearId;
    if (yearId == null || schoolLevelId.isEmpty) return;
    final bool ok = await _confirm(
      'Des cartes seront générées pour les élèves actifs sans carte de '
      '$className. Cela peut prendre plusieurs minutes. '
      'Voulez-vous continuer ?',
      'Générer les cartes',
    );
    if (!ok) return;
    await _runGenerate(
      payload: <String, dynamic>{
        'academicYearId': yearId,
        'schoolLevelId': schoolLevelId,
        'classId': classId,
      },
      scopeLabel: className,
    );
  }

  Future<void> _runGenerate({
    required Map<String, dynamic> payload,
    required String scopeLabel,
  }) async {
    setState(() => _generating = true);
    final Map<String, dynamic>? data = await _repo.generateBulk(payload);
    if (!mounted) return;
    setState(() => _generating = false);
    if (data == null) {
      _toast('Erreur', description: 'Échec génération', error: true);
      return;
    }
    final int total = _i(data['total']);
    final int succeeded = _i(data['succeeded']);
    if (total == 0) {
      _toast(
        'ℹ️ Aucune carte à générer',
        description:
            'Tous les élèves de $scopeLabel ont déjà une carte active.',
      );
    } else {
      _toast(
        '✅ Génération terminée',
        description:
            '$succeeded carte(s) générée(s) sur $total élève(s) — $scopeLabel.',
      );
    }
    _load();
  }

  // ── Suppressions (global / niveau / classe — textes web exacts) ───────────

  Future<void> _confirmDeleteAll() async {
    final int total = _stats?.total ?? 0;
    if (total == 0) {
      _toast('Aucune carte à supprimer', info: true);
      return;
    }
    final bool ok = await _confirm(
      '⚠️ Cette action va SUPPRIMER DÉFINITIVEMENT les $total carte(s) '
      'scolaire(s) actuellement générées pour l\u2019année en cours. '
      'L\u2019historique sera perdu. Vous pourrez ensuite régénérer les '
      'cartes avec le nouveau template. Voulez-vous continuer ?',
      'Supprimer toutes les cartes',
      danger: true,
      confirmLabel: 'Supprimer',
    );
    if (!ok) return;
    setState(() => _deletingAll = true);
    final Map<String, dynamic>? result = await _repo.deleteAll(_yearId);
    if (!mounted) return;
    setState(() => _deletingAll = false);
    if (result == null) {
      _toast('Erreur', description: 'Suppression échouée', error: true);
      return;
    }
    _toast(
      '✅ Cartes supprimées',
      description:
          '${_i(result['deleted'])} carte(s) supprimée(s). Vous pouvez '
          'maintenant régénérer avec le nouveau template.',
    );
    _load();
  }

  Future<void> _confirmDeleteByLevel(StudentsCardsGroupedLevel level) async {
    final bool ok = await _confirm(
      '⚠️ Supprimer toutes les cartes du niveau "${level.levelName}" ? '
      'Cette action est irréversible.',
      'Supprimer cartes - ${level.levelName}',
      danger: true,
      confirmLabel: 'Supprimer',
    );
    if (!ok) return;
    setState(() => _deletingLevelId = level.levelId);
    final Map<String, dynamic>? result =
        await _repo.deleteByLevel(level.levelId, _yearId);
    if (!mounted) return;
    setState(() => _deletingLevelId = null);
    if (result == null) {
      _toast('Erreur', description: 'Suppression échouée', error: true);
      return;
    }
    _toast(
      '✅ Cartes supprimées',
      description:
          '${_i(result['deleted'])} carte(s) supprimée(s) pour le niveau '
          '${level.levelName}.',
    );
    _load();
  }

  Future<void> _confirmDeleteByClass(StudentsCardsGroupedClass cls) async {
    final bool ok = await _confirm(
      '⚠️ Supprimer toutes les cartes de la classe "${cls.className}" ? '
      'Cette action est irréversible.',
      'Supprimer cartes - ${cls.className}',
      danger: true,
      confirmLabel: 'Supprimer',
    );
    if (!ok) return;
    setState(() => _deletingClassId = cls.classId);
    final Map<String, dynamic>? result =
        await _repo.deleteByClass(cls.classId, _yearId);
    if (!mounted) return;
    setState(() => _deletingClassId = null);
    if (result == null) {
      _toast('Erreur', description: 'Suppression échouée', error: true);
      return;
    }
    _toast(
      '✅ Cartes supprimées',
      description:
          '${_i(result['deleted'])} carte(s) supprimée(s) pour la classe '
          '${cls.className}.',
    );
    _load();
  }

  // ── Révocation (motif obligatoire) ────────────────────────────────────────

  Future<void> _openRevokeSheet(StudentsCardsCardData card) async {
    final TextEditingController reasonCtrl = TextEditingController();
    bool submitting = false;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (BuildContext sheetCtx) {
        return StatefulBuilder(
          builder:
              (BuildContext sheetCtx, void Function(void Function()) setSheet) {
            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(sheetCtx).viewInsets.bottom,
              ),
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Révoquer la carte ${card.cardNumber}',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text.rich(
                        TextSpan(
                          style: const TextStyle(
                            fontSize: 12,
                            color: _kSlate500,
                          ),
                          children: <InlineSpan>[
                            const TextSpan(text: 'Élève : '),
                            TextSpan(
                              text:
                                  '${card.student.firstName} ${card.student.lastName}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                color: _kSlate800,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'Motif de révocation (obligatoire)',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: _kSlate700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: reasonCtrl,
                        maxLines: 3,
                        onChanged: (_) => setSheet(() {}),
                        style: const TextStyle(fontSize: 12.5),
                        decoration: InputDecoration(
                          hintText:
                              'Ex: Carte perdue, carte volée, carte endommagée...',
                          hintStyle:
                              const TextStyle(fontSize: 11.5, color: _kSlate400),
                          filled: true,
                          fillColor: _kSlate50,
                          contentPadding: const EdgeInsets.all(12),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(color: _kSlate200),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(color: _kSlate200),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide:
                                const BorderSide(color: _kCrimson600),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: SizedBox(
                              height: 44,
                              child: TextButton(
                                onPressed: () => Navigator.of(sheetCtx).pop(),
                                style: TextButton.styleFrom(
                                  backgroundColor: _kSlate100,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                                child: const Text(
                                  'Annuler',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: _kSlate700,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: GradientButton(
                              label: 'Révoquer',
                              height: 44,
                              gradient: const LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: <Color>[_kCrimson600, _kCrimsonDeep],
                              ),
                              onPressed:
                                  reasonCtrl.text.trim().isEmpty || submitting
                                      ? null
                                      : () async {
                                          setSheet(() => submitting = true);
                                          final bool okRevoked =
                                              await _repo.revokeCard(
                                            card.id,
                                            reasonCtrl.text.trim(),
                                          );
                                          if (!sheetCtx.mounted) return;
                                          Navigator.of(sheetCtx).pop();
                                          if (okRevoked) {
                                            _toast('✅ Carte révoquée');
                                            _load();
                                          } else {
                                            _toast(
                                              'Erreur',
                                              description:
                                                  'Échec de la révocation',
                                              error: true,
                                            );
                                          }
                                        },
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
    reasonCtrl.dispose();
  }

  // ── Visualiser (recto + verso — modal web en disposition paysage) ─────────

  Future<void> _openPreviewDialog(
    StudentsCardsCardData card,
    String? levelId,
  ) async {
    final branding = ref.read(tenantBrandingProvider);
    final StudentsCardsIdentity? identity = identityForLevel(levelId);
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.8),
      builder: (BuildContext dialogCtx) {
        return Dialog(
          backgroundColor: Colors.white,
          insetPadding: const EdgeInsets.all(16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
                    child: Row(
                      children: <Widget>[
                        const Icon(Icons.visibility,
                            size: 15, color: _kIndigo700),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Carte scolaire — '
                            '${card.student.lastName.toUpperCase()} '
                            '${card.student.firstName}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: _kSlate800,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close,
                              size: 16, color: _kSlate400),
                          onPressed: () => Navigator.of(dialogCtx).pop(),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1, color: _kSlate100),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: <Widget>[
                        const Text(
                          'RECTO',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: _kSlate400,
                            letterSpacing: 1.2,
                          ),
                        ),
                        const SizedBox(height: 8),
                        StudentsIdCardVisual(
                          card: card,
                          face: StudentsCardFace.recto,
                          identity: identity,
                          brandPrimary: branding?.primary,
                          brandSecondary: branding?.secondary,
                        ),
                        const SizedBox(height: 18),
                        const Text(
                          'VERSO',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: _kSlate400,
                            letterSpacing: 1.2,
                          ),
                        ),
                        const SizedBox(height: 8),
                        StudentsIdCardVisual(
                          card: card,
                          face: StudentsCardFace.verso,
                          identity: identity,
                          brandPrimary: branding?.primary,
                          brandSecondary: branding?.secondary,
                        ),
                      ],
                    ),
                  ),
                  Container(
                    decoration: const BoxDecoration(
                      border: Border(top: BorderSide(color: _kSlate100)),
                    ),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: <Widget>[
                        TextButton(
                          onPressed: () => Navigator.of(dialogCtx).pop(),
                          child: const Text(
                            'Fermer',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: _kSlate700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _MiniAction(
                          label: 'Télécharger PDF',
                          icon: Icons.download,
                          fg: _kBlue700,
                          bg: _kBlue50,
                          borderColor: _kBlue200,
                          onTap: () {
                            Navigator.of(dialogCtx).pop();
                            _openCardPdfSheet(card);
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // ── PDF — mêmes endpoints que le web (réponse binaire) : lien copiable ────

  String get _apiBase => ref.read(apiClientProvider).dio.options.baseUrl;

  Future<void> _openCardPdfSheet(StudentsCardsCardData card) async {
    final String url =
        '$_apiBase/students/id-cards/${card.id}/download';
    await _openPdfSheet(title: 'PDF de la carte ${card.cardNumber}', url: url);
  }

  Future<void> _openClassPdfSheet(StudentsCardsGroupedClass cls) async {
    final String url =
        '$_apiBase/students/id-cards/class/${cls.classId}/bundle-pdf'
        '?academicYearId=$_yearId';
    await _openPdfSheet(title: 'PDF groupé — ${cls.className}', url: url);
  }

  Future<void> _openPdfSheet({
    required String title,
    required String url,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (BuildContext sheetCtx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const Icon(Icons.picture_as_pdf,
                        size: 16, color: _kBlue700),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text(
                  'Le PDF est généré par le serveur à la demande (mêmes '
                  'endpoints que le web). Copiez le lien ci-dessous pour '
                  'l\u2019ouvrir avec une session active.',
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.45,
                    color: HelmPalette.graphite700,
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _kSlate50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: _kSlate200),
                  ),
                  child: Text(
                    url,
                    style: const TextStyle(
                      fontSize: 10.5,
                      height: 1.35,
                      color: HelmPalette.navy800,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                GradientButton(
                  label: 'Copier le lien',
                  icon: Icons.copy,
                  height: 42,
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: url));
                    Navigator.of(sheetCtx).pop();
                    _toast(
                      'Lien copié',
                      description:
                          'Collez-le dans un navigateur avec votre session '
                          'active.',
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ── Paramétrage des cartes (design + éléments + textes + heures) ──────────

  Future<void> _openSettingsSheet() async {
    final StudentsCardsIdentity? identity = _identity;
    if (identity == null) {
      _toast(
        'Information',
        description:
            'Identité de l\u2019école indisponible pour le moment.',
        info: true,
      );
      return;
    }
    final branding = ref.read(tenantBrandingProvider);
    final StudentsCardsCardData? preview = _firstPreviewCard();
    final dynamic result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (BuildContext sheetCtx) {
        return _SettingsSheet(
          identity: identity,
          previewCard: preview,
          brandPrimary: branding?.primary,
          brandSecondary: branding?.secondary,
          onSave: (StudentsCardsIdentity settings) async {
            final bool ok = await _repo
                .saveCardSettings(settings.toCardSettingsJson());
            if (!ok) return false;
            if (mounted) setState(() => _identity = settings);
            return true;
          },
        );
      },
    );
    if (result == true && mounted) {
      _toast('✅ Paramètres enregistrés');
    }
    if (mounted) setState(() => _subTab = 'list');
  }

  // ── Boîte de dialogue de confirmation (style confirmDialog web) ───────────

  Future<bool> _confirm(
    String message,
    String title, {
    bool danger = false,
    String confirmLabel = 'Continuer',
  }) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogCtx) {
        return AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Text(
            title,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: danger ? HelmPalette.crimson600 : HelmPalette.navy900,
            ),
          ),
          content: Text(
            message,
            style: const TextStyle(
              fontSize: 12.5,
              height: 1.45,
              color: HelmPalette.graphite700,
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(false),
              child: const Text(
                'Annuler',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: _kSlate700,
                ),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(true),
              child: Text(
                confirmLabel,
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: danger
                      ? HelmPalette.crimson600
                      : HelmPalette.navy700,
                ),
              ),
            ),
          ],
        );
      },
    );
    return ok ?? false;
  }

  // ── Toast (équivalent toast web : success / error / info) ─────────────────

  void _toast(String title, {String? description, bool error = false, bool info = false}) {
    if (!mounted) return;
    final Color bg = error
        ? HelmPalette.crimson600
        : info
            ? HelmPalette.navySite
            : HelmPalette.emeraldDeep;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          duration: const Duration(seconds: 4),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                  fontSize: 13,
                ),
              ),
              if (description != null && description.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    description,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.85),
                      fontSize: 11.5,
                      height: 1.35,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sous-onglets internes (switch web : Liste & Génération | Paramètres Design)
// ─────────────────────────────────────────────────────────────────────────────
class _SubTabSwitch extends StatelessWidget {
  const _SubTabSwitch({required this.active, required this.onSelect});

  final String active;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: _kSlate100,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _kSlate200),
      ),
      padding: const EdgeInsets.all(3),
      child: Row(
        children: <Widget>[
          Expanded(child: _chip('list', Icons.layers, 'Liste & Génération')),
          const SizedBox(width: 4),
          Expanded(
              child: _chip('design', Icons.palette_outlined, 'Paramètres Design')),
        ],
      ),
    );
  }

  Widget _chip(String id, IconData icon, String label) {
    final bool isActive = id == active;
    return Material(
      color: isActive ? Colors.white : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: () => onSelect(id),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(
                icon,
                size: 13,
                color: isActive ? HelmPalette.graphite900 : _kSlate500,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: isActive ? HelmPalette.graphite900 : _kSlate500,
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

// ─────────────────────────────────────────────────────────────────────────────
// Mini-stat (carte blanche + pastille icône — grid web)
// ─────────────────────────────────────────────────────────────────────────────
class _MiniStat extends StatelessWidget {
  const _MiniStat({
    required this.label,
    required this.value,
    required this.icon,
    required this.fg,
    required this.bg,
  });

  final String label;
  final int value;
  final IconData icon;
  final Color fg;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _kSlate200),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Row(
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 14, color: fg),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                label.toUpperCase(),
                style: const TextStyle(
                  fontSize: 8.5,
                  fontWeight: FontWeight.w600,
                  color: _kSlate500,
                  letterSpacing: 0.5,
                ),
              ),
              Text(
                '$value',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: _kSlate800,
                  height: 1.1,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bouton compact « ghost » (tailwind : bg-xx-50 text-xx-700 border-xx-200)
// ─────────────────────────────────────────────────────────────────────────────
class _GhostButton extends StatelessWidget {
  const _GhostButton({
    required this.label,
    required this.icon,
    required this.color,
    required this.background,
    required this.borderColor,
    this.onPressed,
    this.loading = false,
  });

  final String label;
  final IconData icon;
  final Color color;
  final Color background;
  final Color borderColor;
  final VoidCallback? onPressed;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final bool disabled = onPressed == null || loading;
    return Material(
      color: background,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: disabled ? null : onPressed,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: borderColor),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              loading
                  ? SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        valueColor: AlwaysStoppedAnimation<Color>(color),
                      ),
                    )
                  : Icon(icon, size: 13, color: color),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: disabled ? color.withValues(alpha: 0.55) : color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bouton d'action compact de tuile (px-2 py-1 text-[10px] web)
// ─────────────────────────────────────────────────────────────────────────────
class _MiniAction extends StatelessWidget {
  const _MiniAction({
    required this.label,
    required this.icon,
    required this.fg,
    required this.bg,
    required this.borderColor,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color fg;
  final Color bg;
  final Color borderColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: borderColor),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 12, color: fg),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bouton de portée du modal de génération (sélection visuelle web)
// ─────────────────────────────────────────────────────────────────────────────
class _ScopeButton extends StatelessWidget {
  const _ScopeButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color border = selected ? _kGreen600 : _kSlate200;
    return Material(
      color: selected ? const Color(0xFFF0FDF4) : Colors.white,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: border, width: selected ? 1.6 : 1),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                icon,
                size: 15,
                color: selected ? _kGreen700 : _kSlate500,
              ),
              const SizedBox(height: 4),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  color: selected ? _kGreen700 : _kSlate500,
                  height: 1.15,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Avatar élève (photo réseau sinon initiales — règle web StudentAvatar)
// ─────────────────────────────────────────────────────────────────────────────
class _StudentAvatar extends StatelessWidget {
  const _StudentAvatar({required this.photoUrl, required this.initials});

  final String? photoUrl;
  final String initials;

  @override
  Widget build(BuildContext context) {
    Widget inner;
    if (photoUrl != null && photoUrl!.isNotEmpty) {
      inner = ClipOval(
        child: Image.network(
          photoUrl!,
          width: 28,
          height: 28,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _initialsTile(),
          loadingBuilder: (BuildContext c, Widget child, ImageChunkEvent? p) =>
              p == null ? child : _initialsTile(),
        ),
      );
    } else {
      inner = _initialsTile();
    }
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: _kSlate200),
      ),
      clipBehavior: Clip.antiAlias,
      child: inner,
    );
  }

  Widget _initialsTile() {
    return Container(
      width: 28,
      height: 28,
      alignment: Alignment.center,
      color: _kSlate100,
      child: Text(
        initials,
        style: const TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w800,
          color: _kSlate500,
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Badge pill (bg/fg/border — mêmes hex tailwind que le web)
// ─────────────────────────────────────────────────────────────────────────────
class _Pill extends StatelessWidget {
  const _Pill(this.label, {required this.bg, required this.fg, this.borderColor});

  final String label;
  final Color bg;
  final Color fg;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        border: borderColor == null ? null : Border.all(color: borderColor!),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          color: fg,
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// État vide (icones/textes du web)
// ─────────────────────────────────────────────────────────────────────────────
class _EmptyPanel extends StatelessWidget {
  const _EmptyPanel({
    required this.icon,
    required this.title,
    this.subtitle,
    this.action,
    this.iconColor,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? action;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 28),
      child: Column(
        children: <Widget>[
          Icon(icon, size: 40, color: iconColor ?? const Color(0xFFCBD5E1)),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: _kSlate500,
              height: 1.4,
            ),
          ),
          if (subtitle != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              subtitle!,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 11.5,
                color: _kSlate400,
                height: 1.4,
              ),
            ),
          ],
          if (action != null) ...<Widget>[
            const SizedBox(height: 14),
            action!,
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Panneau « élèves actifs sans carte » d'une classe (bloc ambre web)
// ─────────────────────────────────────────────────────────────────────────────
class _PendingStudentsPanel extends StatelessWidget {
  const _PendingStudentsPanel({required this.students});

  final List<StudentsCardsPendingStudent> students;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 4),
      decoration: BoxDecoration(
        color: _kAmber50.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _kAmber200),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: _kAmber100)),
            ),
            child: Row(
              children: <Widget>[
                const Icon(Icons.error_outline, size: 14, color: _kAmber600),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${students.length} élève(s) actif(s) sans carte',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: _kAmber800,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
            child: Text(
              '— cliquez sur « Générer » ci-dessus pour les créer',
              style: TextStyle(
                fontSize: 9.5,
                color: _kAmber700.withValues(alpha: 0.9),
              ),
            ),
          ),
          Container(
            constraints: const BoxConstraints(maxHeight: 176),
            child: SingleChildScrollView(
              child: Column(
                children: <Widget>[
                  for (final StudentsCardsPendingStudent s in students)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 5),
                      child: Row(
                        children: <Widget>[
                          Container(
                            width: 24,
                            height: 24,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: _kAmber100,
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: (s.photoUrl ?? '').isNotEmpty
                                ? Image.network(
                                    s.photoUrl!,
                                    width: 24,
                                    height: 24,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => _initials(s),
                                  )
                                : _initials(s),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${s.lastName.toUpperCase()} ${s.firstName}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: _kSlate700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            s.code,
                            style: const TextStyle(
                              fontSize: 9,
                              color: _kSlate400,
                              letterSpacing: 0.3,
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

  Widget _initials(StudentsCardsPendingStudent s) {
    final String a = s.lastName.isNotEmpty ? s.lastName[0] : '?';
    final String b = s.firstName.isNotEmpty ? s.firstName[0] : '';
    return Text(
      (a + b).toUpperCase(),
      style: const TextStyle(
        fontSize: 8,
        fontWeight: FontWeight.w800,
        color: _kAmber700,
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bottom sheet « Paramétrage des cartes scolaires » — réplique du modal
// Paramétrage web + aperçu live de la carte Flutter (CardDesignPreview).
// Sauvegarde : PUT /settings/identity/card-settings.
// ─────────────────────────────────────────────────────────────────────────────
class _SettingsSheet extends StatefulWidget {
  const _SettingsSheet({
    required this.identity,
    required this.onSave,
    this.previewCard,
    this.brandPrimary,
    this.brandSecondary,
  });

  final StudentsCardsIdentity identity;
  final StudentsCardsCardData? previewCard;
  final Color? brandPrimary;
  final Color? brandSecondary;
  final Future<bool> Function(StudentsCardsIdentity settings) onSave;

  @override
  State<_SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<_SettingsSheet> {
  late bool _useBrand = widget.identity.cardUseBrandPalette;
  late String _primaryHex = widget.identity.cardPrimaryColor;
  late bool _showPhoto = widget.identity.cardShowPhoto;
  late bool _showQR = widget.identity.cardShowQRCode;
  late bool _showGuardian = widget.identity.cardShowGuardian;
  late bool _showEmergency = widget.identity.cardShowEmergencyCall;
  late bool _showAddress = widget.identity.cardShowSchoolAddress;
  late String _conditions = widget.identity.cardConditionsText;
  late bool _singleExit = widget.identity.maternelleSingleExit;
  late String _morning = widget.identity.maternellePickupMorning;
  late String _afternoon = widget.identity.maternellePickupAfternoon;
  late String _singleExitTime = widget.identity.maternelleSingleExitTime;
  bool _saving = false;
  StudentsCardFace _face = StudentsCardFace.recto;

  late final TextEditingController _hexCtrl =
      TextEditingController(text: _primaryHex);
  late final TextEditingController _conditionsCtrl =
      TextEditingController(text: _conditions);
  late final TextEditingController _morningCtrl =
      TextEditingController(text: _morning);
  late final TextEditingController _afternoonCtrl =
      TextEditingController(text: _afternoon);
  late final TextEditingController _singleExitTimeCtrl =
      TextEditingController(text: _singleExitTime);

  @override
  void dispose() {
    _hexCtrl.dispose();
    _conditionsCtrl.dispose();
    _morningCtrl.dispose();
    _afternoonCtrl.dispose();
    _singleExitTimeCtrl.dispose();
    super.dispose();
  }

  StudentsCardsIdentity get _liveIdentity => widget.identity.copyWith(
        cardUseBrandPalette: _useBrand,
        cardPrimaryColor: _primaryHex,
        cardShowPhoto: _showPhoto,
        cardShowQRCode: _showQR,
        cardShowGuardian: _showGuardian,
        cardShowEmergencyCall: _showEmergency,
        cardShowSchoolAddress: _showAddress,
        cardConditionsText: _conditions,
        maternelleSingleExit: _singleExit,
        maternellePickupMorning: _morning,
        maternellePickupAfternoon: _afternoon,
        maternelleSingleExitTime: _singleExitTime,
      );

  Future<void> _save() async {
    setState(() => _saving = true);
    final bool ok = await widget.onSave(_liveIdentity);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final StudentsCardsCardData? preview = widget.previewCard;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.92,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // ── En-tête ──
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 6, 10),
                child: Row(
                  children: <Widget>[
                    const Icon(Icons.settings_outlined,
                        size: 16, color: _kSlate700),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Paramétrage des cartes scolaires',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 16, color: _kSlate400),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: _kSlate100),
              // ── Corps scrollable ──
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Personnalisez le design et les informations affichées '
                        'sur les cartes.',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: _kSlate500,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 14),

                      // ── Aperçu live (recto/verso) ──
                      if (preview != null) ...<Widget>[
                        Row(
                          children: <Widget>[
                            const Icon(Icons.visibility,
                                size: 14, color: _kIndigo700),
                            const SizedBox(width: 6),
                            const Text(
                              'Aperçu live',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: _kSlate800,
                              ),
                            ),
                            const SizedBox(width: 8),
                            _FaceSwitch(
                              face: _face,
                              onSelect: (StudentsCardFace f) =>
                                  setState(() => _face = f),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        StudentsIdCardVisual(
                          key: ValueKey<StudentsCardFace>(_face),
                          card: preview,
                          face: _face,
                          identity: _liveIdentity,
                          brandPrimary: widget.brandPrimary,
                          brandSecondary: widget.brandSecondary,
                        ),
                        const SizedBox(height: 18),
                      ],

                      // ── Heures de sortie (maternelle) ──
                      _sectionTitle(
                        Icons.schedule,
                        _kAmber600,
                        'Heures de sortie (Maternelle uniquement)',
                      ),
                      const SizedBox(height: 8),
                      _CheckTile(
                        label:
                            'Sortie unique (école bilingue — cours jusqu\u2019à 15h30)',
                        value: _singleExit,
                        onChanged: (bool v) => setState(() => _singleExit = v),
                      ),
                      const SizedBox(height: 8),
                      if (_singleExit)
                        _timeField(
                          'Heure de sortie unique',
                          _singleExitTimeCtrl,
                          (String v) => _singleExitTime = v,
                        )
                      else
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: _timeField(
                                'Sortie du matin',
                                _morningCtrl,
                                (String v) => _morning = v,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _timeField(
                                'Sortie de l\u2019après-midi',
                                _afternoonCtrl,
                                (String v) => _afternoon = v,
                              ),
                            ),
                          ],
                        ),
                      const SizedBox(height: 4),
                      const Text(
                        'Ces heures s\u2019affichent uniquement sur les cartes '
                        'des élèves de maternelle.',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontStyle: FontStyle.italic,
                          color: _kSlate400,
                        ),
                      ),
                      const SizedBox(height: 16),

                      // ── Design ──
                      _sectionTitle(
                        Icons.palette_outlined,
                        _kBlue600,
                        'Design',
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: _kBlue50.withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: _kBlue200),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            _CheckTile(
                              label:
                                  'Palette automatique (logo de l\u2019école)',
                              value: _useBrand,
                              onChanged: (bool v) =>
                                  setState(() => _useBrand = v),
                              bold: true,
                            ),
                            const SizedBox(height: 2),
                            const Text(
                              'La carte suit la palette de couleurs du logo / '
                              'du site institutionnel, avec contraste garanti. '
                              'Décochez pour choisir manuellement les couleurs.',
                              style: TextStyle(
                                fontSize: 9.5,
                                height: 1.4,
                                color: _kSlate500,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      Opacity(
                        opacity: _useBrand ? 0.5 : 1,
                        child: IgnorePointer(
                          ignoring: _useBrand,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              const Text(
                                'COULEUR PRINCIPALE (BANDEAUX)',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  color: _kSlate500,
                                  letterSpacing: 0.6,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: <Widget>[
                                  for (final ({String key, String name, String description, String primary, String secondary}) preset
                                      in _kDesignPresets)
                                      Padding(
                                        padding:
                                            const EdgeInsets.only(right: 8),
                                        child: _PresetSwatch(
                                          color: HelmPalette.parseHex(
                                              preset.primary, _kBlue600),
                                          name: preset.name,
                                          selected:
                                              _primaryHex.toUpperCase() ==
                                                  preset.primary.toUpperCase(),
                                          onTap: () => setState(() {
                                            _primaryHex = preset.primary;
                                            _hexCtrl.text = preset.primary;
                                          }),
                                        ),
                                      ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              TextField(
                                controller: _hexCtrl,
                                onChanged: (String v) =>
                                    setState(() => _primaryHex = v),
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  letterSpacing: 0.5,
                                ),
                                decoration: InputDecoration(
                                  isDense: true,
                                  prefixIcon: Container(
                                    margin: const EdgeInsets.all(6),
                                    width: 18,
                                    height: 18,
                                    decoration: BoxDecoration(
                                      color: HelmPalette.parseHex(
                                          _primaryHex, _kBlue600),
                                      shape: BoxShape.circle,
                                      border:
                                          Border.all(color: _kSlate200),
                                    ),
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide: const BorderSide(
                                        color: _kSlate200),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide: const BorderSide(
                                        color: _kSlate200),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide: const BorderSide(
                                        color: HelmPalette.navy600),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // ── Éléments affichés ──
                      _sectionTitle(
                        Icons.visibility,
                        _kIndigo700,
                        'Éléments affichés',
                      ),
                      const SizedBox(height: 6),
                      _CheckTile(
                        label: 'Photo de l\u2019élève',
                        value: _showPhoto,
                        onChanged: (bool v) => setState(() => _showPhoto = v),
                      ),
                      _CheckTile(
                        label: 'QR code de vérification',
                        value: _showQR,
                        onChanged: (bool v) => setState(() => _showQR = v),
                      ),
                      _CheckTile(
                        label: 'Parent / Tuteur',
                        value: _showGuardian,
                        onChanged: (bool v) => setState(() => _showGuardian = v),
                      ),
                      _CheckTile(
                        label: 'Téléphone urgence',
                        value: _showEmergency,
                        onChanged: (bool v) =>
                            setState(() => _showEmergency = v),
                      ),
                      _CheckTile(
                        label: 'Adresse école',
                        value: _showAddress,
                        onChanged: (bool v) => setState(() => _showAddress = v),
                      ),
                      const SizedBox(height: 16),

                      // ── Textes personnalisables ──
                      _sectionTitle(
                        Icons.picture_as_pdf,
                        _kEmerald600,
                        'Textes personnalisables',
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'CONDITIONS D\u2019UTILISATION',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: _kSlate500,
                          letterSpacing: 0.6,
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _conditionsCtrl,
                        maxLines: 4,
                        onChanged: (String v) => setState(() => _conditions = v),
                        style: const TextStyle(fontSize: 12.5, height: 1.4),
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: _kSlate50,
                          contentPadding: const EdgeInsets.all(12),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(color: _kSlate200),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(color: _kSlate200),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(
                                color: _kEmerald600),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // ── Pied : Annuler / Enregistrer ──
              Container(
                decoration: const BoxDecoration(
                  color: _kSlate50,
                  border: Border(top: BorderSide(color: _kSlate200)),
                ),
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: SizedBox(
                        height: 44,
                        child: TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          style: TextButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: const Text(
                            'Annuler',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: _kSlate700,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: GradientButton(
                        label: _saving ? 'Sauvegarde...' : 'Enregistrer',
                        icon: Icons.save_outlined,
                        height: 44,
                        onPressed: _saving ? null : _save,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionTitle(IconData icon, Color color, String label) {
    return Row(
      children: <Widget>[
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 6),
        Text(
          label.toUpperCase(),
          style: const TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w800,
            color: _kSlate700,
            letterSpacing: 0.5,
          ),
        ),
      ],
    );
  }

  Widget _timeField(
    String label,
    TextEditingController ctrl,
    ValueChanged<String> onChanged,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label.toUpperCase(),
          style: const TextStyle(
            fontSize: 9,
            fontWeight: FontWeight.w800,
            color: _kSlate500,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 4),
        TextField(
          controller: ctrl,
          onChanged: onChanged,
          style: const TextStyle(fontSize: 12.5),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: Colors.white,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: _kSlate200),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: _kSlate200),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: _kAmber600),
            ),
          ),
        ),
      ],
    );
  }
}

// ── Switch Recto / Verso de l'aperçu live ────────────────────────────────────
class _FaceSwitch extends StatelessWidget {
  const _FaceSwitch({required this.face, required this.onSelect});

  final StudentsCardFace face;
  final ValueChanged<StudentsCardFace> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: _kSlate100,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _kSlate200),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _item(StudentsCardFace.recto, 'Recto'),
          _item(StudentsCardFace.verso, 'Verso'),
        ],
      ),
    );
  }

  Widget _item(StudentsCardFace value, String label) {
    final bool active = face == value;
    return Material(
      color: active ? Colors.white : Colors.transparent,
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        onTap: () => onSelect(value),
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: active ? HelmPalette.graphite900 : _kSlate500,
            ),
          ),
        ),
      ),
    );
  }
}

// ── Pastille de preset couleur (Classique / Moderne / Minimaliste / Bilingue)
class _PresetSwatch extends StatelessWidget {
  const _PresetSwatch({
    required this.color,
    required this.name,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final String name;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? HelmPalette.navy900 : _kSlate200,
                  width: selected ? 2.2 : 1,
                ),
              ),
              child: selected
                  ? const Icon(Icons.check, size: 13, color: Colors.white)
                  : null,
            ),
            const SizedBox(height: 2),
            Text(
              name,
              style: TextStyle(
                fontSize: 8,
                fontWeight: FontWeight.w700,
                color: selected ? HelmPalette.navy900 : _kSlate500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Case à cocher compacte ───────────────────────────────────────────────────
class _CheckTile extends StatelessWidget {
  const _CheckTile({
    required this.label,
    required this.value,
    required this.onChanged,
    this.bold = false,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 22,
              height: 22,
              child: Checkbox(
                value: value,
                onChanged: (bool? v) => onChanged(v ?? false),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
                activeColor: HelmPalette.navy600,
                side: const BorderSide(color: _kSlate400, width: 1.4),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.35,
                  color: _kSlate700,
                  fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
