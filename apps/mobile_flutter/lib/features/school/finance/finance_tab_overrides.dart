// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Personnalisations » — module Finances & Économat (mobile Flutter).
// Réplique 1:1 de `FeeOverridesContent.tsx` (web, route /app/finance/overrides).
//
// Endpoints NestJS identiques au web (routes BFF `/api/*` = proxy pur) :
//  • GET    /finance/fee-structures/overrides?academicYearId=&page=&limit=
//           [&feeType=&classId=&schoolLevelId=&search=]
//           → { data, total, page, totalPages, sums { totalOriginal,
//              totalCustom, totalReduction } }
//  • POST   /finance/fee-structures/override        (création élève)
//  • PATCH  /finance/fee-structures/overrides/:id   (édition montant + motif)
//  • DELETE /finance/fee-structures/overrides/:id
//  • POST   /finance/fee-structures/overrides/bulk-delete  { ids }
//  • POST   /finance/fee-structures/overrides/bulk-class   (classe entière)
//  • GET    /finance/fee-structures?academicYearId=  (frais du modal)
//  • GET    /school-levels + /classes?academicYearId= (filtres + modales)
//  • GET    /finance/accounts?academicYearId=&limit=9999 (sélecteur élève)
//  • GET    /finance/fee-structures/overrides/import/template?academicYearId=
//  • POST   /finance/fee-structures/overrides/import/preview { fileDataUrl }
//  • POST   /finance/fee-structures/overrides/import/run { fileDataUrl }
// ═══════════════════════════════════════════════════════════════════════════
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../students/students_widgets.dart';

final NumberFormat _kNum = NumberFormat.decimalPattern('fr');
String _money(num? v) => '${_kNum.format(v ?? 0)} F CFA';

// Couleurs Tailwind du web, recopiées à l'identique.
const Color _kSlate50 = Color(0xFFF8FAFC);
const Color _kRed600 = Color(0xFFE11D48);
const Color _kSlate100 = Color(0xFFF1F5F9);
const Color _kSlate400 = Color(0xFF94A3B8);
const Color _kSlate500 = Color(0xFF64748B);
const Color _kSlate600 = Color(0xFF475569);
const Color _kSlate700 = Color(0xFF334155);
const Color _kSlate800 = Color(0xFF1E293B);
const Color _kSlate900 = Color(0xFF0F172A);
const Color _kBlue600 = HelmPalette.navy600;
const Color _kEmerald700 = Color(0xFF047857);
const Color _kRose600 = Color(0xFFE11D48);
const Color _kAmber50 = Color(0xFFFFFBEB);
const Color _kAmber200 = Color(0xFFFDE68A);
const Color _kAmber700 = Color(0xFFB45309);
const Color _kAmber800 = Color(0xFF92400E);
const Color _kPurple600 = Color(0xFF9333EA);
const Color _kPurple50 = Color(0xFFFAF5FF);
const Color _kRed50 = Color(0xFFFFF1F2);
const Color _kRed300 = Color(0xFFFDA4AF);
const Color _kRed700 = Color(0xFFB91C1C);
const Color _kViolet600 = Color(0xFF7C3AED);

const String _kTemplateFileName = 'template-personnalisations-academia-helm.xlsx';

// Libellés d'affichage — inclut les types retirés (données legacy lisibles),
// mêmes libellés que FEE_TYPE_LABELS du web.
const Map<String, String> _kFeeTypeLabels = <String, String>{
  'INSCRIPTION': 'Inscription',
  'REINSCRIPTION': 'Réinscription',
  'TUITION': 'Scolarité',
  'CANTEEN': 'Cantine',
  'EXAMEN': "Frais d'examen",
  'GENERAL': 'Frais généraux',
  'OTHER': 'Autre',
};

// ⭐ Oct. 2026 : CANTEEN et OTHER retirés du filtre (uniforme avec le modal
//    « Nouveau frais » du web) — plus créables côté plateforme.
const List<({String value, String label})> _kFeeTypes =
    <({String value, String label})>[
  (value: 'INSCRIPTION', label: 'Inscription'),
  (value: 'REINSCRIPTION', label: 'Réinscription'),
  (value: 'TUITION', label: 'Scolarité'),
  (value: 'EXAMEN', label: "Frais d'examen"),
  (value: 'GENERAL', label: 'Frais généraux'),
];

String _feeTypeLabel(String raw) => _kFeeTypeLabels[raw] ?? raw;

// ── Ordre pédagogique des classes (même mapping que le web) ──
int _classOrder(String name) {
  final String n = (name).trim().toUpperCase();
  if (n == 'MATERNELLE 1' || n == 'M1') return 0;
  if (n == 'MATERNELLE 2' || n == 'M2') return 1;
  if (n == 'CI') return 10;
  if (n == 'CP') return 11;
  if (n == 'CE1') return 12;
  if (n == 'CE2') return 13;
  if (n == 'CM1') return 14;
  if (n == 'CM2') return 15;
  if (n == '6E' || n == '6ÈME') return 20;
  if (n == '5E' || n == '5ÈME') return 21;
  if (n == '4E' || n == '4ÈME') return 22;
  if (n == '3E' || n == '3ÈME') return 23;
  if (n == '2NDE') return 24;
  if (n == '1ERE' || n == '1ÈRE') return 25;
  if (n == 'TERMINALE' || n == 'TLE') return 26;
  return 100 + (name.isEmpty ? 0 : name.codeUnitAt(0));
}

/// Nom intelligent du frais (enrichi avec la classe si manquante) —
/// même logique que `feeDisplayName` du web.
String _feeDisplayName(Map<String, dynamic>? s, List<_ClassOpt> classes) {
  if (s == null) return '';
  final String baseName = '${s['name'] ?? ''}';
  final String classId = '${s['academicClassId'] ?? s['classId'] ?? ''}';
  if (classId.isEmpty) return baseName;
  String? className;
  final dynamic ac = s['academicClass'];
  final dynamic c = s['class'];
  if (ac is Map && '${ac['name'] ?? ''}'.isNotEmpty) {
    className = '${ac['name']}';
  } else if (c is Map && '${c['name'] ?? ''}'.isNotEmpty) {
    className = '${c['name']}';
  } else {
    for (final _ClassOpt opt in classes) {
      if (opt.id == classId) className = opt.name;
    }
  }
  if (className == null || className.isEmpty) return baseName;
  if (baseName.contains(className)) return baseName;
  return '$baseName — $className';
}

// ═══════════════════════════════════════════════════════════════════════════
// Modèles (parsing JSON tolérant, null-safe)
// ═══════════════════════════════════════════════════════════════════════════

Map<String, dynamic> _m(dynamic v) =>
    v is Map<String, dynamic> ? v : const <String, dynamic>{};
List<dynamic> _l(dynamic v) => v is List ? v : const <dynamic>[];
String _s(dynamic v) => v == null ? '' : v.toString();
double _d(dynamic v) {
  if (v is num) return v.toDouble();
  return double.tryParse('${v ?? ''}') ?? 0;
}

class _OvrItem {
  const _OvrItem({
    required this.id,
    required this.studentId,
    required this.studentName,
    required this.matricule,
    required this.structure,
    required this.customAmount,
    required this.reason,
    required this.creator,
    required this.createdAt,
  });

  final String id;
  final String studentId;
  final String studentName;
  final String matricule;
  final Map<String, dynamic>? structure;
  final double customAmount;
  final String reason;
  final String creator;
  final String createdAt;

  static String _stName(dynamic st) {
    if (st is! Map) return '';
    final dynamic last = st['lastName'];
    final dynamic first = st['firstName'];
    final String out = '${last ?? ''} ${first ?? ''}'.trim();
    return out;
  }

  factory _OvrItem.fromJson(Map<String, dynamic> json) {
    final dynamic st = json['student'];
    String matricule = '';
    if (st is Map) {
      matricule = _s(st['matricule'] ?? st['studentCode']);
    }
    String creator = 'Système';
    final dynamic cr = json['creator'];
    if (cr is Map) {
      final String n =
          '${cr['firstName'] ?? ''} ${cr['lastName'] ?? ''}'.trim();
      if (n.isNotEmpty) creator = n;
    }
    return _OvrItem(
      id: _s(json['id']),
      studentId: _s(json['studentId']),
      studentName: _stName(st),
      matricule: matricule,
      structure: _m(json['feeStructure']),
      customAmount: _d(json['customAmount']),
      reason: _s(json['reason']),
      creator: creator,
      createdAt: _s(json['createdAt']),
    );
  }
}

class _Structure {
  const _Structure({required this.id, required this.name, required this.totalAmount, this.raw});

  final String id;
  final String name;
  final double totalAmount;
  final Map<String, dynamic>? raw;

  factory _Structure.fromJson(Map<String, dynamic> json) => _Structure(
        id: _s(json['id']),
        name: _s(json['name']),
        totalAmount: _d(json['totalAmount'] ?? json['amount']),
        raw: json,
      );
}

class _Level {
  const _Level({
    required this.id,
    required this.label,
    required this.schoolLevelId,
    required this.code,
  });

  final String id; // education_levels UUID
  final String label;
  final String schoolLevelId; // school_levels UUID (mapping web)
  final String code;

  factory _Level.fromJson(Map<String, dynamic> json) => _Level(
        id: _s(json['id']),
        label: _s(json['label'] ?? json['code'] ?? json['name']),
        schoolLevelId: _s(json['schoolLevelId'] ?? json['id']),
        code: _s(json['code']),
      );
}

class _ClassOpt {
  const _ClassOpt({required this.id, required this.name, required this.schoolLevelId, required this.levelCode});

  final String id;
  final String name;
  final String schoolLevelId;
  final String levelCode;

  factory _ClassOpt.fromJson(Map<String, dynamic> json) {
    final dynamic sl = json['schoolLevel'];
    return _ClassOpt(
      id: _s(json['id']),
      name: _s(json['name']),
      schoolLevelId: _s(json['schoolLevelId'] ?? (sl is Map ? sl['id'] : null)),
      levelCode: sl is Map ? _s(sl['code']) : '',
    );
  }
}

/// Compte élève (sélecteur des modales) — shape web StudentAccounts.
class _AccOpt {
  const _AccOpt({
    required this.accountId,
    required this.studentId,
    required this.name,
    required this.matricule,
    required this.classId,
    required this.className,
  });

  final String accountId;
  final String studentId;
  final String name;
  final String matricule;
  final String classId;
  final String className;

  factory _AccOpt.fromJson(Map<String, dynamic> json) {
    final dynamic st = json['student'];
    final dynamic en = st is Map && st['studentEnrollments'] is List && (st['studentEnrollments'] as List).isNotEmpty
        ? (st['studentEnrollments'] as List).first
        : null;
    String className = '';
    String classId = '';
    if (en is Map) {
      if (en['class'] is Map) className = _s((en['class'] as Map)['name']);
      classId = en['class'] is Map ? _s((en['class'] as Map)['id']) : _s(en['classId']);
    }
    return _AccOpt(
      accountId: _s(json['id']),
      studentId: _s(json['studentId'] ?? (st is Map ? st['id'] : null)),
      name: st is Map ? '${st['lastName'] ?? ''} ${st['firstName'] ?? ''}'.trim() : '',
      matricule: st is Map ? _s(st['matricule'] ?? st['studentCode']) : '',
      classId: classId,
      className: className,
    );
  }
}

class _OvrPage {
  const _OvrPage({
    required this.items,
    required this.total,
    required this.totalPages,
    required this.sums,
  });

  final List<_OvrItem> items;
  final int total;
  final int totalPages;
  final ({double original, double custom, double reduction}) sums;
}

class _PreviewRow {
  const _PreviewRow({
    required this.rowIndex,
    required this.studentName,
    required this.feeType,
    required this.customAmount,
    required this.reason,
    required this.errors,
    required this.isValid,
  });

  final int rowIndex;
  final String studentName;
  final String feeType;
  final double customAmount;
  final String reason;
  final List<String> errors;
  final bool isValid;

  factory _PreviewRow.fromJson(Map<String, dynamic> json) => _PreviewRow(
        rowIndex: _d(json['rowIndex']).toInt(),
        studentName: _s(json['studentName']),
        feeType: _s(json['feeType']),
        customAmount: _d(json['customAmount']),
        reason: _s(json['reason']),
        errors: _l(json['errors']).map(_s).toList(),
        isValid: json['isValid'] == true,
      );
}

// ═══════════════════════════════════════════════════════════════════════════
// Repository — échec silencieux en lecture, erreur explicite en écriture.
// ═══════════════════════════════════════════════════════════════════════════
class _Repo {
  _Repo(this._dio);

  final Dio _dio;

  Map<String, dynamic> _clean(Map<String, dynamic> q) {
    final Map<String, dynamic> out = <String, dynamic>{};
    q.forEach((String k, dynamic v) {
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    });
    return out;
  }

  Future<dynamic> _getRaw(String path,
      {Map<String, dynamic> query = const <String, dynamic>{}}) async {
    try {
      final Response<dynamic> res =
          await _dio.get<dynamic>(path, queryParameters: _clean(query));
      return res.data;
    } catch (_) {
      return null;
    }
  }

  Future<dynamic> _mutate(String path, String method,
      {Map<String, dynamic>? body}) async {
    try {
      final Response<dynamic> res = await _dio.request<dynamic>(
        path,
        data: body,
        options: Options(method: method),
      );
      return res.data;
    } on DioException catch (e) {
      final dynamic d = e.response?.data;
      String msg = e.message ?? 'Erreur réseau';
      if (d is Map) {
        msg = '${d['message'] ?? d['error'] ?? msg}';
      }
      throw Exception(msg);
    }
  }

  /// GET /finance/fee-structures/overrides — page paginée + KPIs globaux.
  Future<_OvrPage?> overrides(
    String yearId,
    int page,
    int limit, {
    String? feeType,
    String? classId,
    String? schoolLevelId,
    String? search,
  }) async {
    final dynamic data = await _getRaw('/finance/fee-structures/overrides',
        query: <String, dynamic>{
          'academicYearId': yearId,
          'page': '$page',
          'limit': '$limit',
          'feeType': feeType,
          'classId': classId,
          'schoolLevelId': schoolLevelId,
          'search': search,
        });
    if (data == null) return null;
    if (data is List) {
      final List<_OvrItem> items = _l(data)
          .whereType<Map<String, dynamic>>()
          .map(_OvrItem.fromJson)
          .toList();
      return _OvrPage(
        items: items,
        total: items.length,
        totalPages: 1,
        sums: _fallbackSums(items),
      );
    }
    final Map<String, dynamic> node = _m(data);
    final List<_OvrItem> items = _l(node['data'])
        .whereType<Map<String, dynamic>>()
        .map(_OvrItem.fromJson)
        .toList();
    final Map<String, dynamic> sums = _m(node['sums']);
    return _OvrPage(
      items: items,
      total: _d(node['total']).toInt(),
      totalPages: _d(node['totalPages']).toInt(),
      sums: sums.isEmpty
          ? _fallbackSums(items)
          : (
              original: _d(sums['totalOriginal']),
              custom: _d(sums['totalCustom']),
              reduction: _d(sums['totalReduction']),
            ),
    );
  }

  ({double original, double custom, double reduction}) _fallbackSums(
      List<_OvrItem> items) {
    double original = 0, custom = 0;
    for (final _OvrItem it in items) {
      original += _d(it.structure?['totalAmount']);
      custom += it.customAmount;
    }
    return (original: original, custom: custom, reduction: (original - custom) < 0 ? 0 : original - custom);
  }

  Future<List<_Structure>> structures(String yearId) async {
    final dynamic data = await _getRaw('/finance/fee-structures',
        query: <String, dynamic>{'academicYearId': yearId});
    return _l(data is List ? data : _m(data)['data'])
        .whereType<Map<String, dynamic>>()
        .map(_Structure.fromJson)
        .toList();
  }

  Future<List<_Level>> schoolLevels() async {
    final dynamic data = await _getRaw('/school-levels');
    return _l(data)
        .whereType<Map<String, dynamic>>()
        .map(_Level.fromJson)
        .where((_Level l) => l.id.isNotEmpty && l.id != 'ALL')
        .toList();
  }

  Future<List<_ClassOpt>> classes(String yearId) async {
    final dynamic data = await _getRaw('/classes',
        query: <String, dynamic>{'academicYearId': yearId, 'limit': '9999'});
    return _l(data is List ? data : _m(data)['data'])
        .whereType<Map<String, dynamic>>()
        .map(_ClassOpt.fromJson)
        .toList();
  }

  Future<List<_AccOpt>> studentAccounts(String yearId) async {
    final dynamic data = await _getRaw('/finance/accounts',
        query: <String, dynamic>{'academicYearId': yearId, 'limit': '9999'});
    return _l(data is List ? data : _m(data)['data'])
        .whereType<Map<String, dynamic>>()
        .map(_AccOpt.fromJson)
        .toList();
  }

  Future<void> createOverride(Map<String, dynamic> body) =>
      _mutate('/finance/fee-structures/override', 'POST', body: body);

  Future<void> updateOverride(String id, double customAmount, String reason) =>
      _mutate('/finance/fee-structures/overrides/$id', 'PATCH',
          body: <String, dynamic>{
            'customAmount': customAmount,
            'reason': reason,
          });

  Future<void> deleteOverride(String id) =>
      _mutate('/finance/fee-structures/overrides/$id', 'DELETE');

  /// POST bulk-delete → { deleted: string[], blocked: {id, reason}[] }.
  Future<List<String>> bulkDelete(List<String> ids) async {
    final dynamic data = await _mutate(
        '/finance/fee-structures/overrides/bulk-delete', 'POST',
        body: <String, dynamic>{'ids': ids});
    final List<String> deleted = _l(_m(data)['deleted']).map(_s).toList();
    return deleted;
  }

  /// POST bulk-class — personnalisation en masse pour toute une classe.
  Future<void> bulkClass(Map<String, dynamic> body) =>
      _mutate('/finance/fee-structures/overrides/bulk-class', 'POST', body: body);

  /// GET import/template — binaire .xlsx partagé via la feuille système.
  Future<Uint8List?> downloadTemplate(String yearId) async {
    try {
      final Response<dynamic> res = await _dio.get<List<int>>(
        '/finance/fee-structures/overrides/import/template',
        queryParameters: <String, dynamic>{'academicYearId': yearId},
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 120),
        ),
      );
      final dynamic d = res.data;
      if (d is Uint8List) return d;
      if (d is List<int>) return Uint8List.fromList(d);
      return null;
    } catch (_) {
      return null;
    }
  }

  /// POST import/preview — { totalRows, validRows, invalidRows, rows[], summary }.
  Future<Object?> importPreview(String fileDataUrl, String yearId) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
        '/finance/fee-structures/overrides/import/preview',
        data: <String, dynamic>{
          'fileDataUrl': fileDataUrl,
          'academicYearId': yearId,
        },
        options: Options(
          sendTimeout: const Duration(seconds: 90),
          receiveTimeout: const Duration(seconds: 60),
        ),
      );
      return res.data;
    } on DioException catch (e) {
      throw Exception(_dioMessage(e));
    }
  }

  /// POST import/run — { total, created, updated, errors, results[] }.
  Future<Object?> importRun(String fileDataUrl, String yearId) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>(
        '/finance/fee-structures/overrides/import/run',
        data: <String, dynamic>{
          'fileDataUrl': fileDataUrl,
          'academicYearId': yearId,
        },
        options: Options(
          sendTimeout: const Duration(seconds: 120),
          receiveTimeout: const Duration(seconds: 180),
        ),
      );
      return res.data;
    } on DioException catch (e) {
      throw Exception(_dioMessage(e));
    }
  }

  String _dioMessage(DioException e) {
    final dynamic d = e.response?.data;
    if (d is Map) return '${d['message'] ?? d['error'] ?? e.message}';
    return e.message ?? 'Erreur réseau';
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Onglet public
// ═══════════════════════════════════════════════════════════════════════════
class FinanceOverridesTab extends ConsumerStatefulWidget {
  const FinanceOverridesTab({super.key});

  @override
  ConsumerState<FinanceOverridesTab> createState() =>
      _FinanceOverridesTabState();
}

class _FinanceOverridesTabState extends ConsumerState<FinanceOverridesTab> {
  static const int _kPageSize = 25; // PAGE_SIZE du web

  late final _Repo _repo = _Repo(ref.read(apiClientProvider).dio);

  bool _loading = true;
  bool _error = false;
  String? _yearId;
  List<_Level> _levels = const <_Level>[];
  List<_ClassOpt> _classes = const <_ClassOpt>[];

  // Filtres (comme le web)
  String _filterLevelId = '';
  String _filterClassId = '';
  String _filterFeeType = '';
  String _search = '';

  // Données + pagination serveur + KPIs globaux
  _OvrPage? _page;
  int _currentPage = 1;
  int _totalPages = 1;
  int _total = 0;
  double _sumOriginal = 0, _sumCustom = 0, _sumReduction = 0;

  // Sélection multiple (bulk delete)
  final Set<String> _selectedIds = <String>{};
  bool _bulkDeleting = false;

  @override
  void initState() {
    super.initState();
    _loadStatic();
  }

  Future<void> _loadStatic() async {
    String? yearId = ref.read(authControllerProvider).tenant?.academicYearId;
    if (yearId == null || yearId.isEmpty) {
      final dynamic cur = await _repo._getRaw('/academic-years/current');
      final Map<String, dynamic> node = _m(cur is Map ? _m(cur)['year'] ?? cur : cur);
      yearId = _s(node['id']);
    }
    final List<_Level> levels = await _repo.schoolLevels();
    if (!mounted) return;
    setState(() {
      _yearId = (yearId != null && yearId.isNotEmpty) ? yearId : null;
      _levels = levels;
    });
    await _loadClasses();
    _load();
  }

  Future<void> _loadClasses() async {
    if (_yearId == null) return;
    final List<_ClassOpt> cls = await _repo.classes(_yearId!);
    if (!mounted) return;
    setState(() => _classes = cls);
  }

  Future<void> _load() async {
    if (_yearId == null) {
      if (mounted) setState(() { _loading = false; _error = false; });
      return;
    }
    setState(() { _loading = true; _error = false; });
    final _OvrPage? page = await _repo.overrides(
      _yearId!,
      _currentPage,
      _kPageSize,
      feeType: _filterFeeType,
      classId: _filterClassId,
      schoolLevelId: _resolvedSchoolLevelId(),
      search: _search.trim(),
    );
    if (!mounted) return;
    if (page == null) {
      setState(() { _loading = false; _error = true; });
      return;
    }
    setState(() {
      _page = page;
      _total = page.total;
      _totalPages = page.totalPages < 1 ? 1 : page.totalPages;
      _sumOriginal = page.sums.original;
      _sumCustom = page.sums.custom;
      _sumReduction = page.sums.reduction;
      // Élaguer la sélection aux lignes toujours présentes (web).
      _selectedIds.removeWhere((String id) =>
          !page.items.any((_OvrItem it) => it.id == id));
      _loading = false;
    });
  }

  // Mapping education_levels → school_levels (comme le web : une classe du
  // même code fournit le schoolLevelId du niveau sélectionné).
  String _resolvedSchoolLevelId() {
    if (_filterLevelId.isEmpty) return '';
    for (final _ClassOpt c in _classes) {
      for (final _Level l in _levels) {
        if (l.id == _filterLevelId &&
            (c.schoolLevelId == l.schoolLevelId || c.levelCode == l.code)) {
          return c.schoolLevelId;
        }
      }
    }
    final _Level sel =
        _levels.firstWhere((_Level l) => l.id == _filterLevelId, orElse: () => _levels.first);
    return sel.schoolLevelId;
  }

  List<_ClassOpt> get _filteredClasses {
    final List<_ClassOpt> sorted = <_ClassOpt>[..._classes]
      ..sort((_ClassOpt a, _ClassOpt b) =>
          _classOrder(a.name).compareTo(_classOrder(b.name)));
    if (_filterLevelId.isEmpty) return sorted;
    final _Level sel = _levels.firstWhere(
        (_Level l) => l.id == _filterLevelId,
        orElse: () => _levels.first);
    return sorted
        .where((_ClassOpt c) =>
            c.schoolLevelId == sel.schoolLevelId || c.levelCode == sel.code)
        .toList();
  }

  void _toast(String message, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? const Color(0xFFDC2626) : HelmPalette.navySite,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  void _onFilterChanged() {
    setState(() => _currentPage = 1);
    _load();
  }

  // ── Actions ──
  Future<void> _confirmDelete(_OvrItem it) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Supprimer la personnalisation ?',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: Text(
          'La personnalisation de ${it.studentName.isEmpty ? 'cet élève' : it.studentName} '
          'sera supprimée. Le compte élève sera recalculé avec le montant initial.',
          style: const TextStyle(fontSize: 13, color: _kSlate600, height: 1.5),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler', style: TextStyle(color: _kSlate500)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Supprimer',
                style: TextStyle(color: _kRed600, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _repo.deleteOverride(it.id);
      _selectedIds.remove(it.id);
      if (mounted) {
        _toast('Personnalisation supprimée. Le compte élève a été recalculé.');
        _load();
      }
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''), error: true);
    }
  }

  Future<void> _confirmBulkDelete() async {
    if (_selectedIds.isEmpty) return;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Supprimer ${_selectedIds.length} personnalisation(s) ?',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: const Text(
          'Les personnalisations sélectionnées seront supprimées. Les comptes '
          'élèves seront recalculés avec les montants initiaux.',
          style: TextStyle(fontSize: 13, color: _kSlate600, height: 1.5),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler', style: TextStyle(color: _kSlate500)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Supprimer la sélection',
                style: TextStyle(color: _kRed600, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _bulkDeleting = true);
    try {
      await _repo.bulkDelete(_selectedIds.toList());
      if (mounted) {
        _toast('${_selectedIds.length} personnalisation(s) supprimée(s).');
        _selectedIds.clear();
        _load();
      }
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''), error: true);
    } finally {
      if (mounted) setState(() => _bulkDeleting = false);
    }
  }

  Future<void> _openCreateSheet() async {
    if (_yearId == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _OverrideSheet(
        repo: _repo,
        yearId: _yearId!,
        levels: _levels,
        classes: _classes,
        onSubmit: (Map<String, dynamic> payload) async {
          try {
            await _repo.createOverride(payload);
            if (mounted) {
              Navigator.of(context).pop();
              _toast('Personnalisation créée.');
              _load();
            }
          } on ApiException catch (e) {
            if (mounted) _toast(e.message, error: true);
          } catch (e) {
            if (mounted) {
              _toast(e.toString().replaceFirst('Exception: ', ''), error: true);
            }
          }
        },
      ),
    );
  }

  Future<void> _openEditSheet(_OvrItem it) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _OverrideEditSheet(
        item: it,
        onSubmit: (double amount, String reason) async {
          try {
            await _repo.updateOverride(it.id, amount, reason);
            if (mounted) {
              Navigator.of(context).pop();
              _toast('Personnalisation mise à jour.');
              _load();
            }
          } on ApiException catch (e) {
            if (mounted) _toast(e.message, error: true);
          } catch (e) {
            if (mounted) {
              _toast(e.toString().replaceFirst('Exception: ', ''), error: true);
            }
          }
        },
      ),
    );
  }

  Future<void> _openBulkSheet() async {
    if (_yearId == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _BulkClassSheet(
        repo: _repo,
        yearId: _yearId!,
        levels: _levels,
        classes: _classes,
        onSubmit: (Map<String, dynamic> payload) async {
          try {
            await _repo.bulkClass(payload);
            if (mounted) {
              Navigator.of(context).pop();
              _toast('Personnalisation en masse appliquée.');
              _load();
            }
          } on ApiException catch (e) {
            if (mounted) _toast(e.message, error: true);
          } catch (e) {
            if (mounted) {
              _toast(e.toString().replaceFirst('Exception: ', ''), error: true);
            }
          }
        },
      ),
    );
  }

  // ── Import Excel (template → preview → run) ──
  Future<void> _openImportSheet() async {
    if (_yearId == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _ImportOverridesSheet(
        repo: _repo,
        yearId: _yearId!,
        onDone: () {
          _toast('Import terminé.');
          _load();
        },
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // Build
  // ═════════════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      color: HelmPalette.navySite,
      onRefresh: _load,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _buildActions(),
            const SizedBox(height: 12),
            _buildKpis(),
            const SizedBox(height: 12),
            _buildFilters(),
            const SizedBox(height: 12),
            if (_selectedIds.isNotEmpty) ...<Widget>[
              _buildBulkBar(),
              const SizedBox(height: 12),
            ],
            if (_loading)
              ...List<Widget>.generate(4, (int i) => const Padding(
                    padding: EdgeInsets.only(bottom: 10),
                    child: ShimmerBox(width: double.infinity, height: 84, radius: 14),
                  ))
            else if (_error)
              ErrorPanel(message: 'Impossible de charger les personnalisations.', onRetry: _load)
            else if (_page == null || _page!.items.isEmpty)
              _buildEmpty()
            else ...<Widget>[
              ...List<Widget>.generate(_page!.items.length, (int i) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _overrideCard(_page!.items[i]),
                );
              }),
              _buildPagination(),
              _buildTotalsFooter(),
            ],
          ],
        ),
      ),
    );
  }

  // ── Barre d'actions (Importer / Pers. en masse / Nouvelle personnalisation) ──
  Widget _buildActions() {
    return HelmCard(
      padding: const EdgeInsets.all(12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: <Widget>[
          PillButton(
            label: 'Importer',
            icon: Icons.upload_outlined,
            onPressed: _openImportSheet,
            color: _kSlate700,
            bg: Colors.white,
            border: HelmPalette.borderInput,
          ),
          PillButton(
            label: 'Personnalisation en masse',
            icon: Icons.groups_outlined,
            onPressed: _openBulkSheet,
            color: _kSlate700,
            bg: Colors.white,
            border: HelmPalette.borderInput,
          ),
          SolidButton(
            label: 'Nouvelle personnalisation',
            icon: Icons.add,
            height: 40,
            onPressed: _openCreateSheet,
          ),
        ],
      ),
    );
  }

  // ── 4 KPIs — calculés sur le TOTAL serveur (pas la page active) ──
  Widget _buildKpis() {
    final String pct = _sumOriginal > 0
        ? '${((_sumReduction / _sumOriginal) * 100).round()}% du montant initial'
        : '—';
    final String yearLabel = _yearId ?? '—';
    return LayoutBuilder(
      builder: (BuildContext ctx, BoxConstraints c) {
        final int cols = c.maxWidth >= 900 ? 4 : 2;
        final List<_KpiData> kpis = <_KpiData>[
          _KpiData(
              label: 'Personnalisations actives',
              value: '$_total',
              sub: 'sur $_totalPages page(s) · année $yearLabel',
              valueColor: _kSlate800),
          _KpiData(
              label: 'Montant initial cumulé',
              value: _money(_sumOriginal),
              sub: 'somme des tarifs standards',
              valueColor: _kSlate700),
          _KpiData(
              label: 'Montant personnalisé cumulé',
              value: _money(_sumCustom),
              sub: 'somme des tarifs personnalisés',
              valueColor: _kEmerald700),
          _KpiData(
              label: 'Réduction totale accordée',
              value: _money(_sumReduction),
              sub: pct,
              valueColor: _kRose600),
        ];
        return Column(
          children: <Widget>[
            for (int i = 0; i < kpis.length; i += cols)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: <Widget>[
                    for (int j = i; j < kpis.length && j < i + cols; j++)
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(left: j == i ? 0 : 6),
                          child: _kpiCard(kpis[j]),
                        ),
                      ),
                    for (int j = kpis.length; j < i + cols; j++)
                      const Expanded(child: SizedBox.shrink()),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _kpiCard(_KpiData data) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            data.label.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 9.5, fontWeight: FontWeight.w800, color: _kSlate500,
                letterSpacing: 0.6),
          ),
          const SizedBox(height: 6),
          Text(
            data.value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 16, fontWeight: FontWeight.w900, color: data.valueColor),
          ),
          const SizedBox(height: 3),
          Text(
            data.sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 9.5, color: _kSlate400),
          ),
        ],
      ),
    );
  }

  // ── Filtres : recherche + niveau → classe + type de frais ──
  Widget _buildFilters() {
    return HelmCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          TextField(
            onChanged: (String v) {
              _search = v;
              _onFilterChanged();
            },
            decoration: InputDecoration(
              hintText: 'Nom, prénom ou matricule...',
              prefixIcon: const Icon(Icons.search, size: 20, color: _kSlate400),
              filled: true,
              fillColor: HelmPalette.cloud,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: HelmPalette.borderInput),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: _kBlue600),
              ),
            ),
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (BuildContext ctx, BoxConstraints c) {
              final bool wide = c.maxWidth >= 680;
              final List<_Level> levels = <_Level>[
                const _Level(id: '', label: 'Tous les niveaux', schoolLevelId: '', code: ''),
                ..._levels,
              ];
              final List<_ClassOpt> classes = <_ClassOpt>[
                const _ClassOpt(id: '', name: 'Toutes les classes', schoolLevelId: '', levelCode: ''),
                ..._filteredClasses,
              ];
              // Filtres cascade : Niveau → Classe + Type de frais
              // (3 champs sur une ligne en tablette, en pile sur téléphone).
              Widget levelField() => _DropdownField<_Level>(
                    label: 'Niveau',
                    value: _filterLevelId,
                    items: <MapEntry<String, String>>[
                      for (final _Level l in levels)
                        MapEntry<String, String>(l.label, l.id),
                    ],
                    onChanged: (String v) {
                      setState(() {
                        _filterLevelId = v;
                        _filterClassId = '';
                      });
                      _onFilterChanged();
                    },
                  );
              Widget classField() => _DropdownField<_ClassOpt>(
                    label: 'Classe',
                    value: _filterClassId,
                    items: <MapEntry<String, String>>[
                      for (final _ClassOpt cl in classes)
                        MapEntry<String, String>(cl.name, cl.id),
                    ],
                    onChanged: (String v) {
                      setState(() => _filterClassId = v);
                      _onFilterChanged();
                    },
                  );
              Widget typeField() => _DropdownField<String>(
                    label: 'Type de frais',
                    value: _filterFeeType,
                    items: <MapEntry<String, String>>[
                      const MapEntry<String, String>('Tous les types', ''),
                      for (final ({String value, String label}) t in _kFeeTypes)
                        MapEntry<String, String>(t.label, t.value),
                    ],
                    onChanged: (String v) {
                      setState(() => _filterFeeType = v);
                      _onFilterChanged();
                    },
                  );

              if (!wide) {
                return Column(
                  children: <Widget>[
                    levelField(),
                    const SizedBox(height: 8),
                    classField(),
                    const SizedBox(height: 8),
                    typeField(),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(child: levelField()),
                  const SizedBox(width: 8),
                  Expanded(child: classField()),
                  const SizedBox(width: 8),
                  Expanded(child: typeField()),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  // ── Barre de suppression multiple ──
  Widget _buildBulkBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: _kAmber50,
        border: Border.all(color: _kAmber200),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              '${_selectedIds.length} sélectionnée(s)',
              style: const TextStyle(
                  fontSize: 12.5, fontWeight: FontWeight.w800, color: _kAmber800),
            ),
          ),
          TextButton(
            onPressed: _bulkDeleting
                ? null
                : () => setState(_selectedIds.clear),
            child: const Text('Annuler', style: TextStyle(fontSize: 12, color: _kSlate500)),
          ),
          const SizedBox(width: 6),
          Material(
            color: _kRed600,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: _bulkDeleting ? null : _confirmBulkDelete,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Text(
                  _bulkDeleting ? 'Suppression…' : 'Supprimer (${_selectedIds.length})',
                  style: const TextStyle(
                      color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Carte personnalisation (miroir de la ligne du tableau web) ──
  Widget _overrideCard(_OvrItem it) {
    final double original = _d(it.structure?['totalAmount']);
    final double custom = it.customAmount;
    final double reduction = (original - custom) > 0 ? original - custom : 0;
    final int reductionPct = original > 0 ? ((reduction / original) * 100).round() : 0;
    final bool selected = _selectedIds.contains(it.id);
    final String feeName = _feeDisplayName(it.structure, _classes);
    final String typeLabel = _feeTypeLabel(_s(it.structure?['feeType']));
    final String dateStr = _shortDate(it.createdAt);

    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              GestureDetector(
                onTap: () => setState(() => selected
                    ? _selectedIds.remove(it.id)
                    : _selectedIds.add(it.id)),
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: selected ? _kBlue600 : Colors.white,
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(
                        color: selected ? _kBlue600 : HelmPalette.borderInput,
                        width: 1.6),
                  ),
                  child: selected
                      ? const Icon(Icons.check, size: 15, color: Colors.white)
                      : null,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      it.studentName.isEmpty ? '—' : it.studentName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13.5, fontWeight: FontWeight.w800, color: _kSlate900),
                    ),
                    if (it.matricule.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          it.matricule,
                          style: const TextStyle(fontSize: 10.5, color: _kSlate500),
                        ),
                      ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _kPurple50,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: _kPurple600.withValues(alpha: 0.35)),
                ),
                child: Text(
                  typeLabel,
                  style: const TextStyle(
                      fontSize: 9, fontWeight: FontWeight.w800, color: _kPurple600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            feeName,
            style: const TextStyle(fontSize: 12.5, color: _kSlate700, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 10),
          // Montants — 3 colonnes aérées (initial / perso / réduction)
          Row(
            children: <Widget>[
              Expanded(
                child: _amountCell('Montant initial', _money(original),
                    color: _kSlate500, strike: true),
              ),
              Expanded(
                child: _amountCell('Montant perso.', _money(custom),
                    color: _kEmerald700),
              ),
              Expanded(
                child: reduction > 0
                    ? _amountCell('Réduction',
                        '-${_money(reduction)} ($reductionPct%)',
                        color: _kRose600)
                    : _amountCell('Réduction', '—', color: _kSlate400),
              ),
            ],
          ),
          if (it.reason.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Icon(Icons.notes_outlined, size: 13, color: _kSlate400),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    it.reason,
                    style: const TextStyle(fontSize: 11.5, color: _kSlate600),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '${it.creator}${dateStr.isEmpty ? '' : ' · $dateStr'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10.5, color: _kSlate400),
                ),
              ),
              _iconBtn(Icons.edit_outlined, _kBlue600, 'Modifier',
                  () => _openEditSheet(it)),
              const SizedBox(width: 8),
              _iconBtn(Icons.delete_outline, _kRed600, 'Supprimer',
                  () => _confirmDelete(it)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _amountCell(String label, String value, {required Color color, bool strike = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label.toUpperCase(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
              fontSize: 8.5, fontWeight: FontWeight.w800, color: _kSlate400,
              letterSpacing: 0.5),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            color: color,
            decoration: strike ? TextDecoration.lineThrough : TextDecoration.none,
          ),
        ),
      ],
    );
  }

  Widget _iconBtn(IconData icon, Color color, String tooltip, VoidCallback onTap) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          borderRadius: BorderRadius.circular(9),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, size: 16, color: color),
          ),
        ),
      ),
    );
  }

  // ── Pagination serveur ──
  Widget _buildPagination() {
    if (_totalPages <= 1) return const SizedBox.shrink();
    final int start = (_currentPage - 1) * _kPageSize + 1;
    final int end = (_currentPage * _kPageSize) < _total ? _currentPage * _kPageSize : _total;
    final List<int> pages = _pageWindow(_currentPage, _totalPages);
    return HelmCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Column(
        children: <Widget>[
          Text(
            'Affichage $start-$end sur $_total personnalisation(s)',
            style: const TextStyle(fontSize: 11, color: _kSlate500),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              _pageBtn(
                Icons.chevron_left,
                enabled: _currentPage > 1,
                onTap: () { setState(() => _currentPage--); _load(); },
              ),
              const SizedBox(width: 4),
              for (final int p in pages)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: p == -1
                      ? const Text('…', style: TextStyle(color: _kSlate400))
                      : GestureDetector(
                          onTap: p == _currentPage
                              ? null
                              : () { setState(() => _currentPage = p); _load(); },
                          child: Container(
                            constraints: const BoxConstraints(minWidth: 30),
                            height: 30,
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: p == _currentPage ? _kBlue600 : _kSlate50,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: HelmPalette.borderLight),
                            ),
                            child: Text(
                              '$p',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: p == _currentPage ? Colors.white : _kSlate600,
                              ),
                            ),
                          ),
                        ),
                ),
              const SizedBox(width: 4),
              _pageBtn(
                Icons.chevron_right,
                enabled: _currentPage < _totalPages,
                onTap: () { setState(() => _currentPage++); _load(); },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _pageBtn(IconData icon, {required bool enabled, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Container(
        width: 30,
        height: 30,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: enabled ? _kSlate50 : Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: HelmPalette.borderLight),
        ),
        child: Icon(icon, size: 16, color: enabled ? _kSlate600 : _kSlate100),
      ),
    );
  }

  // Fenêtre de pages 1 … 4 5 6 7 8 … 12 (comme le web).
  List<int> _pageWindow(int current, int total) {
    final List<int> out = <int>[];
    final int span = 2;
    for (int p = 1; p <= total; p++) {
      if (p == 1 || p == total || (p - current).abs() <= span) {
        out.add(p);
      } else if (out.isNotEmpty && out.last != -1) {
        out.add(-1);
      }
    }
    return out;
  }

  // ── Ligne TOTAUX rouge (miroir du pied de tableau web) ──
  Widget _buildTotalsFooter() {
    final List<_OvrItem> items = _page?.items ?? const <_OvrItem>[];
    double orig = 0, cust = 0, red = 0;
    for (final _OvrItem it in items) {
      final double o = _d(it.structure?['totalAmount']);
      orig += o;
      cust += it.customAmount;
      red += (o - it.customAmount) > 0 ? o - it.customAmount : 0;
    }
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _kRed50,
        border: Border(top: BorderSide(color: _kRed300, width: 2)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            flex: 2,
            child: Text(
              'TOTAUX (${items.length} personnalisation(s))',
              style: const TextStyle(
                  fontSize: 10.5, fontWeight: FontWeight.w900, color: _kRed700),
            ),
          ),
          Expanded(
            child: _amountCell('Initial', _money(orig), color: _kRed700),
          ),
          Expanded(
            child: _amountCell('Perso.', _money(cust), color: _kRed700),
          ),
          Expanded(
            child: _amountCell('Réduction', _money(red), color: _kRed700),
          ),
        ],
      ),
    );
  }

  Widget _buildEmpty() {
    return HelmCard(
      padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 16),
      child: Column(
        children: <Widget>[
          const Icon(Icons.person_off_outlined, size: 44, color: _kSlate400),
          const SizedBox(height: 10),
          const Text(
            'Aucune personnalisation trouvée.',
            style: TextStyle(fontSize: 13.5, color: _kSlate500),
          ),
          const SizedBox(height: 14),
          SolidButton(
            label: 'Créer une personnalisation',
            icon: Icons.add,
            height: 40,
            onPressed: _openCreateSheet,
          ),
        ],
      ),
    );
  }
}

class _KpiData {
  const _KpiData({
    required this.label,
    required this.value,
    required this.sub,
    required this.valueColor,
  });

  final String label;
  final String value;
  final String sub;
  final Color valueColor;
}

String _shortDate(String iso) {
  if (iso.isEmpty) return '';
  final DateTime? d = DateTime.tryParse(iso);
  if (d == null) return '';
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

// ═══════════════════════════════════════════════════════════════════════════
// Dropdown stylisé (Select web) — identique au pattern du module Comptes.
// ═══════════════════════════════════════════════════════════════════════════
class _DropdownField<T> extends StatelessWidget {
  const _DropdownField({
    required this.label,
    required this.value,
    required this.items,
    this.onChanged,
    this.enabled = true,
  });

  final String label;
  final String value;
  final List<MapEntry<String, String>> items;
  final ValueChanged<String>? onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label.toUpperCase(),
          style: const TextStyle(
              fontSize: 9.5, fontWeight: FontWeight.w800, color: _kSlate600,
              letterSpacing: 0.5),
        ),
        const SizedBox(height: 5),
        Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: enabled ? Colors.white : _kSlate100,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: HelmPalette.borderInput),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: value,
              isExpanded: true,
              icon: const Icon(Icons.keyboard_arrow_down,
                  size: 18, color: _kSlate500),
              dropdownColor: Colors.white,
              borderRadius: BorderRadius.circular(12),
              style: const TextStyle(fontSize: 12.5, color: _kSlate900),
              items: items
                  .map((MapEntry<String, String> e) => DropdownMenuItem<String>(
                        value: e.value,
                        child: Text(e.key,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5)),
                      ))
                  .toList(),
              onChanged: enabled
                  ? (String? v) => onChanged?.call(v ?? '')
                  : null,
            ),
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Modale création — cascade Niveau → Classe → Élève (recherche), frais,
// réduction (% ou XOF) OU montant personnalisé + motif (FeeOverrideModal).
// ═══════════════════════════════════════════════════════════════════════════
class _OverrideSheet extends ConsumerStatefulWidget {
  const _OverrideSheet({
    required this.repo,
    required this.yearId,
    required this.levels,
    required this.classes,
    required this.onSubmit,
  });

  final _Repo repo;
  final String yearId;
  final List<_Level> levels;
  final List<_ClassOpt> classes;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  ConsumerState<_OverrideSheet> createState() => _OverrideSheetState();
}

class _OverrideSheetState extends ConsumerState<_OverrideSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _levelId = '';
  String _classId = '';
  String _studentId = '';
  String _structureId = '';
  // Mode de tarification : 'percent' | 'amount' | 'direct'
  String _mode = 'direct';
  final TextEditingController _percentCtrl = TextEditingController();
  final TextEditingController _amountCtrl = TextEditingController();
  final TextEditingController _customCtrl = TextEditingController();
  final TextEditingController _reasonCtrl = TextEditingController();

  bool _loading = true;
  List<_AccOpt> _accounts = const <_AccOpt>[];
  List<_Structure> _structures = const <_Structure>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _percentCtrl.dispose();
    _amountCtrl.dispose();
    _customCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final List<_AccOpt> accs = await widget.repo.studentAccounts(widget.yearId);
    final List<_Structure> st = await widget.repo.structures(widget.yearId);
    if (!mounted) return;
    setState(() {
      _accounts = accs;
      _structures = st;
      _loading = false;
    });
  }

  double get _originalAmount {
    for (final _Structure s in _structures) {
      if (s.id == _structureId) return s.totalAmount;
    }
    return 0;
  }

  double get _computedCustom {
    if (_mode == 'direct') {
      return double.tryParse(_customCtrl.text.replaceAll(',', '.')) ?? 0;
    }
    final double orig = _originalAmount;
    if (orig <= 0) return 0;
    if (_mode == 'percent') {
      final double? pct =
          double.tryParse(_percentCtrl.text.replaceAll(',', '.'));
      if (pct == null) return 0;
      return (orig * (1 - pct / 100)).roundToDouble().clamp(0, double.maxFinite);
    }
    final double? amt =
        double.tryParse(_amountCtrl.text.replaceAll(',', '.'));
    if (amt == null) return 0;
    return (orig - amt).roundToDouble().clamp(0, double.maxFinite);
  }

  List<_AccOpt> get _filteredAccounts {
    final String q = _searchCtrl.text.trim().toLowerCase();
    Iterable<_AccOpt> out = _accounts;
    if (_classId.isNotEmpty) {
      // Cascade Classe → Élèves (studentEnrollments[0].classId — web).
      out = out.where((_AccOpt a) => a.classId == _classId);
    }
    if (q.isNotEmpty) {
      out = out.where((_AccOpt a) =>
          a.name.toLowerCase().contains(q) ||
          a.matricule.toLowerCase().contains(q));
    }
    return out.toList();
  }

  List<_ClassOpt> get _cascadeClasses {
    if (_levelId.isEmpty) return widget.classes;
    final _Level sel = widget.levels.firstWhere(
        (_Level l) => l.id == _levelId,
        orElse: () => widget.levels.first);
    return widget.classes
        .where((_ClassOpt c) =>
            c.schoolLevelId == sel.schoolLevelId || c.levelCode == sel.code)
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Expanded(
                  child: Text(
                    'Personnalisation élève',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800,
                        color: _kSlate900),
                  ),
                ),
                GestureDetector(
                  onTap: () => Navigator.of(context).pop(),
                  child: const Icon(Icons.close, size: 20, color: _kSlate400),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (_loading) ...<Widget>[
              const ShimmerBox(width: double.infinity, height: 44, radius: 10),
              const SizedBox(height: 8),
              const ShimmerBox(width: double.infinity, height: 44, radius: 10),
            ] else ...<Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: _DropdownField<_Level>(
                      label: 'Niveau scolaire',
                      value: _levelId,
                      items: <MapEntry<String, String>>[
                        const MapEntry<String, String>('Tous les niveaux', ''),
                        for (final _Level l in widget.levels)
                          MapEntry<String, String>(l.label, l.id),
                      ],
                      onChanged: (String v) =>
                          setState(() { _levelId = v; _classId = ''; _studentId = ''; }),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _DropdownField<_ClassOpt>(
                      label: 'Classe',
                      value: _classId,
                      items: <MapEntry<String, String>>[
                        const MapEntry<String, String>('Toutes les classes', ''),
                        for (final _ClassOpt cl in _cascadeClasses)
                          MapEntry<String, String>(cl.name, cl.id),
                      ],
                      onChanged: (String v) =>
                          setState(() { _classId = v; _studentId = ''; }),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Élève *'.toUpperCase(),
                style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800,
                    color: _kSlate600, letterSpacing: 0.5),
              ),
              const SizedBox(height: 5),
              TextField(
                controller: _searchCtrl,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: 'Rechercher par nom ou matricule...',
                  prefixIcon: const Icon(Icons.search, size: 18, color: _kSlate400),
                  isDense: true,
                  filled: true,
                  fillColor: HelmPalette.cloud,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: HelmPalette.borderInput),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: _kBlue600),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              ..._filteredAccounts
                  .take(6)
                  .map(_accountRow),
              const SizedBox(height: 10),
              _DropdownField<_Structure>(
                label: 'Frais concerné *',
                value: _structureId,
                items: <MapEntry<String, String>>[
                  const MapEntry<String, String>('-- Sélectionner un frais --', ''),
                  for (final _Structure s in _structures)
                    MapEntry<String, String>(
                        _feeDisplayName(s.raw, widget.classes), s.id),
                ],
                onChanged: (String v) => setState(() => _structureId = v),
              ),
              const SizedBox(height: 10),
              if (_originalAmount > 0)
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _kSlate50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: HelmPalette.borderLight),
                  ),
                  child: Text(
                    'Tarif initial : ${_money(_originalAmount)}',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
                        color: _kSlate700),
                  ),
                ),
              const SizedBox(height: 10),
              // Mode : réduction % / montant / direct (comme le web).
              Row(
                children: <Widget>[
                  _modeChip('direct', 'Montant perso.'),
                  const SizedBox(width: 6),
                  _modeChip('percent', 'Réduction (%)'),
                  const SizedBox(width: 6),
                  _modeChip('amount', 'Réduction (XOF)'),
                ],
              ),
              const SizedBox(height: 8),
              if (_mode == 'direct')
                _numField(_customCtrl, 'Montant personnalisé (XOF) *')
              else if (_mode == 'percent')
                _numField(_percentCtrl, 'Pourcentage de réduction (%)')
              else
                _numField(_amountCtrl, 'Montant de réduction (XOF)'),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: _kPurple50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: _kPurple600.withValues(alpha: 0.3)),
                ),
                child: Row(
                  children: <Widget>[
                    const Icon(Icons.auto_awesome, size: 14, color: _kPurple600),
                    const SizedBox(width: 8),
                    Text(
                      'Montant personnalisé : ${_money(_computedCustom)}',
                      style: const TextStyle(fontSize: 12.5,
                          fontWeight: FontWeight.w800, color: _kPurple600),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              _FieldBox(
                controller: _reasonCtrl,
                label: 'Motif *',
                hint: 'Bourse, cas social, remise famille...',
                maxLines: 2,
              ),
              const SizedBox(height: 14),
              Material(
                color: (_studentId.isEmpty ||
                        _structureId.isEmpty ||
                        _computedCustom <= 0 ||
                        _reasonCtrl.text.trim().isEmpty)
                    ? _kSlate400
                    : HelmPalette.navySite,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: (_studentId.isEmpty ||
                          _structureId.isEmpty ||
                          _computedCustom <= 0 ||
                          _reasonCtrl.text.trim().isEmpty)
                      ? null
                      : () => widget.onSubmit(<String, dynamic>{
                            'studentId': _studentId,
                            'feeStructureId': _structureId,
                            'customAmount': _computedCustom,
                            'reason': _reasonCtrl.text.trim(),
                          }),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 13),
                    child: Center(
                      child: Text(
                        'Enregistrer la personnalisation',
                        style: TextStyle(color: Colors.white,
                            fontWeight: FontWeight.w800, fontSize: 13.5),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _accountRow(_AccOpt a) {
    final bool selected = a.studentId == _studentId;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: GestureDetector(
        onTap: () => setState(() => _studentId = a.studentId),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? _kBlue600.withValues(alpha: 0.08) : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
                color: selected ? _kBlue600 : HelmPalette.borderInput,
                width: selected ? 1.6 : 1),
          ),
          child: Row(
            children: <Widget>[
              Icon(
                selected ? Icons.radio_button_checked : Icons.radio_button_off,
                size: 15,
                color: selected ? _kBlue600 : _kSlate400,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      a.name.isEmpty ? '—' : a.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12,
                          fontWeight: FontWeight.w700, color: _kSlate900),
                    ),
                    Text(
                      '${a.matricule.isEmpty ? 'sans matricule' : a.matricule}'
                      '${a.className.isEmpty ? '' : ' · ${a.className}'}',
                      style: const TextStyle(fontSize: 10, color: _kSlate500),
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

  Widget _modeChip(String value, String label) {
    final bool active = _mode == value;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _mode = value),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? HelmPalette.navySite : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
                color: active ? HelmPalette.navySite : HelmPalette.borderInput),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                color: active ? Colors.white : _kSlate600),
          ),
        ),
      ),
    );
  }

  Widget _numField(TextEditingController ctrl, String label) {
    return _FieldBox(
      controller: ctrl,
      label: label,
      hint: '0',
      keyboardType: const TextInputType.numberWithOptions(decimal: false),
      onChanged: (_) => setState(() {}),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Modale édition — montant personnalisé + motif (PATCH).
// ═══════════════════════════════════════════════════════════════════════════
class _OverrideEditSheet extends StatefulWidget {
  const _OverrideEditSheet({
    required this.item,
    required this.onSubmit,
  });

  final _OvrItem item;
  final Future<void> Function(double amount, String reason) onSubmit;

  @override
  State<_OverrideEditSheet> createState() => _OverrideEditSheetState();
}

class _OverrideEditSheetState extends State<_OverrideEditSheet> {
  late final TextEditingController _amountCtrl = TextEditingController(
      text: widget.item.customAmount == 0 ? '' : '${_trimNum(widget.item.customAmount)}');
  late final TextEditingController _reasonCtrl =
      TextEditingController(text: widget.item.reason);

  @override
  void dispose() {
    _amountCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double original = _d(widget.item.structure?['totalAmount']);
    final double amount =
        double.tryParse(_amountCtrl.text.replaceAll(',', '.')) ?? 0;
    final bool valid = amount > 0 && _reasonCtrl.text.trim().isNotEmpty;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Expanded(
                  child: Text(
                    'Modifier la personnalisation',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800,
                        color: _kSlate900),
                  ),
                ),
                GestureDetector(
                  onTap: () => Navigator.of(context).pop(),
                  child: const Icon(Icons.close, size: 20, color: _kSlate400),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              '${widget.item.studentName} · '
              '${_feeDisplayName(widget.item.structure, const <_ClassOpt>[])}',
              style: const TextStyle(fontSize: 12.5, color: _kSlate600),
            ),
            if (original > 0) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                'Tarif initial : ${_money(original)}',
                style: const TextStyle(fontSize: 12, color: _kSlate500),
              ),
            ],
            const SizedBox(height: 12),
            _FieldBox(
              controller: _amountCtrl,
              label: 'Montant personnalisé (XOF) *',
              hint: '0',
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 10),
            _FieldBox(
              controller: _reasonCtrl,
              label: 'Motif *',
              hint: 'Bourse, cas social, remise famille...',
              maxLines: 2,
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 14),
            Material(
              color: valid ? HelmPalette.navySite : _kSlate400,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: valid
                    ? () => widget.onSubmit(amount, _reasonCtrl.text.trim())
                    : null,
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 13),
                  child: Center(
                    child: Text('Enregistrer les modifications',
                        style: TextStyle(color: Colors.white,
                            fontWeight: FontWeight.w800, fontSize: 13.5)),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Modale personnalisation en masse (BulkClassOverrideModal) — classe entière,
// réduction % ou XOF, motif obligatoire.
// ═══════════════════════════════════════════════════════════════════════════
class _BulkClassSheet extends StatefulWidget {
  const _BulkClassSheet({
    required this.repo,
    required this.yearId,
    required this.levels,
    required this.classes,
    required this.onSubmit,
  });

  final _Repo repo;
  final String yearId;
  final List<_Level> levels;
  final List<_ClassOpt> classes;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_BulkClassSheet> createState() => _BulkClassSheetState();
}

class _BulkClassSheetState extends State<_BulkClassSheet> {
  String _classId = '';
  String _structureId = '';
  String _mode = 'percent'; // percent | amount
  final TextEditingController _percentCtrl = TextEditingController(text: '');
  final TextEditingController _amountCtrl = TextEditingController(text: '');
  final TextEditingController _reasonCtrl = TextEditingController(text: '');

  bool _loading = true;
  List<_Structure> _structures = const <_Structure>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _percentCtrl.dispose();
    _amountCtrl.dispose();
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final List<_Structure> st = await widget.repo.structures(widget.yearId);
    if (!mounted) return;
    setState(() { _structures = st; _loading = false; });
  }

  double get _originalAmount {
    for (final _Structure s in _structures) {
      if (s.id == _structureId) return s.totalAmount;
    }
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    final bool valid = _classId.isNotEmpty &&
        _structureId.isNotEmpty &&
        _reasonCtrl.text.trim().isNotEmpty &&
        ((_mode == 'percent' && (double.tryParse(_percentCtrl.text) ?? -1) > 0) ||
         (_mode == 'amount' && (double.tryParse(_amountCtrl.text) ?? -1) > 0));
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: _kViolet600.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.groups_outlined, size: 18, color: _kViolet600),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Personnalisation en masse',
                    style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800,
                        color: _kSlate900),
                  ),
                ),
                GestureDetector(
                  onTap: () => Navigator.of(context).pop(),
                  child: const Icon(Icons.close, size: 20, color: _kSlate400),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Applique une réduction à TOUS les élèves actifs de la classe, '
              'pour le frais sélectionné. Les comptes sont recalculés immédiatement.',
              style: TextStyle(fontSize: 11.5, color: _kSlate500, height: 1.4),
            ),
            const SizedBox(height: 14),
            if (_loading)
              const ShimmerBox(width: double.infinity, height: 44, radius: 10)
            else ...<Widget>[
              _DropdownField<_ClassOpt>(
                label: 'Classe *',
                value: _classId,
                items: <MapEntry<String, String>>[
                  const MapEntry<String, String>('-- Sélectionner une classe --', ''),
                  for (final _ClassOpt c in widget.classes)
                    MapEntry<String, String>(c.name, c.id),
                ],
                onChanged: (String v) => setState(() => _classId = v),
              ),
              const SizedBox(height: 10),
              _DropdownField<_Structure>(
                label: 'Frais concerné *',
                value: _structureId,
                items: <MapEntry<String, String>>[
                  const MapEntry<String, String>('-- Sélectionner un frais --', ''),
                  for (final _Structure s in _structures)
                    MapEntry<String, String>(
                        _feeDisplayName(s.raw, widget.classes), s.id),
                ],
                onChanged: (String v) => setState(() => _structureId = v),
              ),
              if (_originalAmount > 0) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  'Tarif initial : ${_money(_originalAmount)}',
                  style: const TextStyle(fontSize: 12, color: _kSlate500),
                ),
              ],
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  _bulkModeChip('percent', 'Réduction (%)'),
                  const SizedBox(width: 8),
                  _bulkModeChip('amount', 'Réduction (XOF)'),
                ],
              ),
              const SizedBox(height: 8),
              _mode == 'percent'
                  ? _FieldBox(
                      controller: _percentCtrl,
                      label: 'Pourcentage de réduction (%) *',
                      hint: 'ex. 10',
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setState(() {}),
                    )
                  : _FieldBox(
                      controller: _amountCtrl,
                      label: 'Montant de réduction (XOF) *',
                      hint: 'ex. 5000',
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setState(() {}),
                    ),
              const SizedBox(height: 10),
              _FieldBox(
                controller: _reasonCtrl,
                label: 'Motif *',
                hint: 'Bourse classe entière, mesure promotionnelle...',
                maxLines: 2,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 14),
              Material(
                color: valid ? _kViolet600 : _kSlate400,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: valid
                      ? () => widget.onSubmit(<String, dynamic>{
                            'classId': _classId,
                            'feeStructureId': _structureId,
                            if (_mode == 'percent')
                              'reductionPercent': double.tryParse(_percentCtrl.text),
                            if (_mode == 'amount')
                              'reductionAmount': double.tryParse(_amountCtrl.text),
                            'reason': _reasonCtrl.text.trim(),
                          })
                      : null,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 13),
                    child: Center(
                      child: Text('Appliquer à toute la classe',
                          style: TextStyle(color: Colors.white,
                              fontWeight: FontWeight.w800, fontSize: 13.5)),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _bulkModeChip(String value, String label) {
    final bool active = _mode == value;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _mode = value),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? _kViolet600 : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
                color: active ? _kViolet600 : HelmPalette.borderInput),
          ),
          child: Text(label,
              style: TextStyle(
                  fontSize: 12, fontWeight: FontWeight.w800,
                  color: active ? Colors.white : _kSlate600)),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Modale import (ImportOverridesModal) — template → fichier → preview → run.
// ═══════════════════════════════════════════════════════════════════════════
class _ImportOverridesSheet extends StatefulWidget {
  const _ImportOverridesSheet({
    required this.repo,
    required this.yearId,
    required this.onDone,
  });

  final _Repo repo;
  final String yearId;
  final VoidCallback onDone;

  @override
  State<_ImportOverridesSheet> createState() => _ImportOverridesSheetState();
}

class _ImportOverridesSheetState extends State<_ImportOverridesSheet> {
  String _step = 'upload'; // upload | preview | importing | done
  String? _fileName;
  String? _fileDataUrl;
  bool _loading = false;
  List<_PreviewRow> _rows = const <_PreviewRow>[];
  int _validRows = 0, _invalidRows = 0, _totalRows = 0;
  Map<String, dynamic>? _summary;
  Map<String, dynamic>? _runResult;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        minChildSize: 0.5,
        builder: (BuildContext ctx, ScrollController sc) {
          return Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              children: <Widget>[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(colors: <Color>[_kViolet600, _kPurple600]),
                    borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                  ),
                  child: Row(
                    children: <Widget>[
                      const Icon(Icons.auto_awesome, color: Colors.white, size: 18),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Import de personnalisations',
                          style: TextStyle(color: Colors.white,
                              fontSize: 14.5, fontWeight: FontWeight.w800),
                        ),
                      ),
                      GestureDetector(
                        onTap: () => Navigator.of(context).pop(),
                        child: const Icon(Icons.close, size: 20, color: Colors.white),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    controller: sc,
                    padding: const EdgeInsets.all(16),
                    children: _buildSteps(sc),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  List<Widget> _buildSteps(ScrollController sc) {
    switch (_step) {
      case 'preview':
        return _buildPreview();
      case 'done':
        return _buildDone();
      default:
        return _buildUpload();
    }
  }

  List<Widget> _buildUpload() {
    return <Widget>[
      const Text(
        'Importez en masse des personnalisations de frais par élève '
        '(bourses, réductions, cas sociaux) depuis un fichier Excel.',
        style: TextStyle(fontSize: 12, color: _kSlate600, height: 1.5),
      ),
      const SizedBox(height: 12),
      // Étape 1 : template
      Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: _downloadTemplate,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: HelmPalette.borderInput),
            ),
            child: Row(
              children: <Widget>[
                const Icon(Icons.download_outlined, size: 20, color: _kViolet600),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    '1. Télécharger le template Excel',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700,
                        color: _kSlate800),
                  ),
                ),
                if (_loading)
                  const SizedBox(
                    width: 14, height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: _kViolet600),
                  ),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 10),
      // Étape 2 : fichier
      Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: _pickFile,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: HelmPalette.borderInput),
            ),
            child: Row(
              children: <Widget>[
                const Icon(Icons.upload_file_outlined, size: 20, color: _kBlue600),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _fileName ?? '2. Sélectionner le fichier .xlsx rempli',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5,
                        fontWeight: FontWeight.w700, color: _kSlate800),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 6),
      const Text(
        'Formats acceptés : .xlsx, .xls',
        style: TextStyle(fontSize: 10.5, color: _kSlate400),
      ),
      const SizedBox(height: 14),
      Material(
        color: _fileDataUrl != null ? _kViolet600 : _kSlate400,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: _fileDataUrl != null && !_loading ? _runPreview : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 13),
            child: Center(
              child: Text(_loading ? 'Validation...' : 'Valider le fichier',
                  style: const TextStyle(color: Colors.white,
                      fontWeight: FontWeight.w800, fontSize: 13.5)),
            ),
          ),
        ),
      ),
    ];
  }

  List<Widget> _buildPreview() {
    return <Widget>[
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: _invalidRows > 0 ? _kAmber50 : _kSlate50,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: _invalidRows > 0 ? _kAmber200 : HelmPalette.borderLight),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              _invalidRows > 0
                  ? 'Validation terminée : $_validRows ligne(s) valide(s), '
                      '$_invalidRows avec erreur(s).'
                  : 'Validation réussie : $_validRows ligne(s) valide(s).',
              style: TextStyle(
                  fontSize: 12.5, fontWeight: FontWeight.w800,
                  color: _invalidRows > 0 ? _kAmber800 : _kEmerald700),
            ),
            if (_summary != null) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                'Total : $_totalRows ligne(s) · '
                'créations : ${_d(_summary!['willBeCreated']).toInt()} · '
                'mises à jour : ${_d(_summary!['willBeUpdated']).toInt()} · '
                'élèves concernés : ${_d(_summary!['studentsAffected']).toInt()}',
                style: const TextStyle(fontSize: 11, color: _kSlate600),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 10),
      ..._rows.map(_previewRow),
      const SizedBox(height: 12),
      Material(
        color: _loading ? _kSlate400 : _kViolet600,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: _loading ? null : _runImport,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 13),
            child: Center(
              child: Text(_loading ? 'Import en cours...' : 'Lancer l\u2019import',
                  style: const TextStyle(color: Colors.white,
                      fontWeight: FontWeight.w800, fontSize: 13.5)),
            ),
          ),
        ),
      ),
      const SizedBox(height: 8),
      Center(
        child: TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Fermer', style: TextStyle(color: _kSlate500)),
        ),
      ),
    ];
  }

  Widget _previewRow(_PreviewRow r) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: r.isValid ? Colors.white : _kRed50,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
            color: r.isValid ? HelmPalette.borderLight : _kRed300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Ligne ${r.rowIndex} · ${r.studentName.isEmpty ? '—' : r.studentName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800,
                      color: _kSlate900),
                ),
              ),
              Icon(
                r.isValid ? Icons.check_circle_outline : Icons.error_outline,
                size: 15,
                color: r.isValid ? _kEmerald700 : _kRed600,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${_feeTypeLabel(r.feeType)} · ${_money(r.customAmount)}'
            '${r.reason.isEmpty ? '' : ' · ${r.reason}'}',
            style: const TextStyle(fontSize: 11, color: _kSlate600),
          ),
          if (r.errors.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                r.errors.join(' · '),
                style: const TextStyle(fontSize: 10.5, color: _kRed600),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _buildDone() {
    final int created = _d(_runResult?['created']).toInt();
    final int updated = _d(_runResult?['updated']).toInt();
    final int errors = _d(_runResult?['errors']).toInt();
    return <Widget>[
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: errors > 0 ? _kAmber50 : _kSlate50,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: errors > 0 ? _kAmber200 : HelmPalette.borderLight),
        ),
        child: Column(
          children: <Widget>[
            Icon(
              errors > 0 ? Icons.warning_amber_outlined : Icons.check_circle_outline,
              size: 40,
              color: errors > 0 ? _kAmber700 : _kEmerald700,
            ),
            const SizedBox(height: 8),
            Text(
              errors > 0 ? 'Import terminé avec erreurs' : 'Import terminé',
              style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800,
                  color: errors > 0 ? _kAmber800 : _kEmerald700),
            ),
            const SizedBox(height: 4),
            Text(
              '$created créé(s), $updated mis à jour, $errors échec(s).',
              style: const TextStyle(fontSize: 12.5, color: _kSlate600),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      Material(
        color: HelmPalette.navySite,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => Navigator.of(context).pop(),
          child: const Padding(
            padding: EdgeInsets.symmetric(vertical: 13),
            child: Center(
              child: Text('Terminer',
                  style: TextStyle(color: Colors.white,
                      fontWeight: FontWeight.w800, fontSize: 13.5)),
            ),
          ),
        ),
      ),
    ];
  }

  // ── Téléchargement du template (partage système, pattern wizard élèves) ──
  Future<void> _downloadTemplate() async {
    setState(() => _loading = true);
    final Uint8List? bytes = await widget.repo.downloadTemplate(widget.yearId);
    if (!mounted) return;
    setState(() => _loading = false);
    if (bytes == null || bytes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Erreur téléchargement template'),
          backgroundColor: Color(0xFFDC2626)));
      return;
    }
    try {
      final Directory dir = await getTemporaryDirectory();
      final File file = File('${dir.path}/$_kTemplateFileName');
      await file.writeAsBytes(bytes, flush: true);
      await Share.shareXFiles(<XFile>[XFile(file.path)],
          text: 'Template d\u2019import des personnalisations — Academia Helm');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Impossible de préparer le fichier : $e'),
            backgroundColor: const Color(0xFFDC2626)));
      }
    }
  }

  // ── Sélection du fichier (FilePicker, même pattern que le wizard élèves) ──
  Future<void> _pickFile() async {
    try {
      // ⭐ file_picker 13 — API statique, retour non-nullable List<PlatformFile>
      //    (annulation = liste vide) ; octets via readAsBytes() (couvre chemin
      //    local ET URI sans chemin — les getters .bytes/.size n'existent plus).
      final List<PlatformFile> result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const <String>['xlsx', 'xls'],
      );
      if (result.isEmpty) return;
      final PlatformFile pf = result.single;
      String? path = pf.path;
      if ((path ?? '').isEmpty) path = pf.name;
      final List<int> bytes = await pf.readAsBytes();
      if (bytes.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Fichier vide ou illisible.'),
              backgroundColor: Color(0xFFDC2626)));
        }
        return;
      }
      final String ext =
          (pf.extension ?? path?.split('.').last ?? 'xlsx').toLowerCase();
      final String mime = ext == 'xls'
          ? 'application/vnd.ms-excel'
          : 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
      if (!mounted) return;
      setState(() {
        _fileName = pf.name;
        _fileDataUrl = 'data:$mime;base64,${base64Encode(bytes)}';
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Sélection impossible : $e'),
            backgroundColor: const Color(0xFFDC2626)));
      }
    }
  }

  Future<void> _runPreview() async {
    if (_fileDataUrl == null) return;
    setState(() => _loading = true);
    try {
      final dynamic raw =
          await widget.repo.importPreview(_fileDataUrl!, widget.yearId);
      final Map<String, dynamic> json = _m(raw);
      final List<_PreviewRow> rows = _l(json['rows'])
          .whereType<Map<String, dynamic>>()
          .map(_PreviewRow.fromJson)
          .toList();
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _totalRows = _d(json['totalRows']).toInt();
        _validRows = _d(json['validRows']).toInt();
        _invalidRows = _d(json['invalidRows']).toInt();
        _summary = json['summary'] is Map<String, dynamic>
            ? json['summary'] as Map<String, dynamic>
            : null;
        _step = 'preview';
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Erreur validation : ${e.toString().replaceFirst('Exception: ', '')}'),
          backgroundColor: const Color(0xFFDC2626)));
    }
  }

  Future<void> _runImport() async {
    if (_fileDataUrl == null) return;
    setState(() { _loading = true; _step = 'importing'; });
    try {
      final dynamic raw =
          await widget.repo.importRun(_fileDataUrl!, widget.yearId);
      if (!mounted) return;
      setState(() {
        _runResult = _m(raw);
        _step = 'done';
        _loading = false;
      });
      widget.onDone();
    } catch (e) {
      if (!mounted) return;
      setState(() { _step = 'preview'; _loading = false; });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Erreur import : ${e.toString().replaceFirst('Exception: ', '')}'),
          backgroundColor: const Color(0xFFDC2626)));
    }
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Champ texte générique (label + contrôleur)
// ═══════════════════════════════════════════════════════════════════════════
class _FieldBox extends StatelessWidget {
  const _FieldBox({
    required this.controller,
    required this.label,
    required this.hint,
    this.maxLines = 1,
    this.keyboardType,
    this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final String hint;
  final int maxLines;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label.toUpperCase(),
          style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800,
              color: _kSlate600, letterSpacing: 0.5),
        ),
        const SizedBox(height: 5),
        TextField(
          controller: controller,
          maxLines: maxLines,
          keyboardType: keyboardType,
          onChanged: onChanged,
          decoration: InputDecoration(
            hintText: hint,
            isDense: true,
            filled: true,
            fillColor: Colors.white,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: HelmPalette.borderInput),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: _kBlue600),
            ),
          ),
        ),
      ],
    );
  }
}

String _trimNum(double v) {
  final String s = v.toStringAsFixed(2);
  return s.endsWith('.00') ? s.substring(0, s.length - 3) : s;
}
