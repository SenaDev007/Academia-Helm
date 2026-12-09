// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Frais généraux » — module Finances & Économat (mobile Flutter).
// Réplique 1:1 de `GeneralExamFeesContent.tsx` (web, route
// /app/finance/general-fees) : DEUX sous-onglets fusionnés à la demande du
// promoteur (nov. 2026) :
//   • « Frais généraux »    → GeneralFeesContent (listing par élève) ;
//   • « Frais des examens » → ExamFeesContent (CEP / BEPC / BAC / CAP),
//     visible SEULEMENT si l'école a un examen éligible (niveau activé +
//     classe à examen) ou des frais d'examen paramétrés.
//
// Endpoints NestJS identiques au web (routes BFF `/api/*` = proxy pur) :
//  • GET /finance/accounts/general-fees?academicYearId=&page=&limit=
//        [&classId=&schoolLevelId=&search=&feeType=EXAMEN&examType=CEP|BEPC|BAC|CAP]
//        → { data, total, totalPages, sums { due, paid, remaining,
//           studentsWithGeneralFees } }
//  • GET /school-levels                        (visibilité examens + filtre)
//  • GET /classes?academicYearId=              (filtre + classes à examen)
//  • GET /finance/fee-structures?academicYearId=&feeType=EXAMEN
//        (visibilité de l'onglet examens — cf. useExamFeesTab.ts)
// ═══════════════════════════════════════════════════════════════════════════
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';

final NumberFormat _kNum = NumberFormat.decimalPattern('fr');
String _money(num? v) => '${_kNum.format(v ?? 0)} F CFA';

const Color _kSlate50 = Color(0xFFF8FAFC);
const Color _kSlate100 = Color(0xFFF1F5F9);
const Color _kSlate300 = Color(0xFFCBD5E1);
const Color _kSlate400 = Color(0xFF94A3B8);
const Color _kSlate500 = Color(0xFF64748B);
const Color _kSlate600 = Color(0xFF475569);
const Color _kSlate700 = Color(0xFF334155);
const Color _kSlate800 = Color(0xFF1E293B);
const Color _kSlate900 = Color(0xFF0F172A);
const Color _kBlue600 = HelmPalette.navy600;
const Color _kIndigo800 = Color(0xFF3730A3);
const Color _kIndigo300 = Color(0xFFA5B4FC);
const Color _kIndigo50 = Color(0xFFEEF2FF);
const Color _kIndigo600 = Color(0xFF4F46E5);
const Color _kEmerald700 = Color(0xFF047857);
const Color _kEmerald600 = Color(0xFF059669);
const Color _kEmerald500 = Color(0xFF10B981);
const Color _kGreen100 = Color(0xFFDCFCE7);
const Color _kGreen800 = Color(0xFF166534);
const Color _kYellow100 = Color(0xFFFEF9C3);
const Color _kYellow800 = Color(0xFF854D0E);
const Color _kOrange100 = Color(0xFFFFEDD5);
const Color _kOrange800 = Color(0xFF9A3412);
const Color _kGray100 = Color(0xFFF3F4F6);
const Color _kGray800 = Color(0xFF1F2937);
const Color _kRose600 = Color(0xFFE11D48);
const Color _kRose500 = Color(0xFFF43F5E);
const Color _kAmber400 = Color(0xFFFBBF24);
const Color _kAmber600 = Color(0xFFD97706);
const Color _kAmber700 = Color(0xFFB45309);
const Color _kAmber50 = Color(0xFFFFFBEB);
const Color _kAmber300 = Color(0xFFFCD34D);
const Color _kAmber800 = Color(0xFF92400E);
const Color _kPurple600 = Color(0xFF9333EA);
const Color _kPurple700 = Color(0xFF7E22CE);
const Color _kPurple50 = Color(0xFFFAF5FF);
const Color _kPurple300 = Color(0xFFD8B4FE);

// ── Catalogue des examens nationaux (port de lib/finance/exam-fees.ts) ──────
class _ExamDef {
  const _ExamDef({
    required this.code,
    required this.label,
    required this.classHint,
    required this.levelCodes,
    required this.pattern,
  });

  final String code; // CEP | BEPC | BAC | CAP
  final String label;
  final String classHint;
  final List<String> levelCodes;
  final RegExp pattern;

  bool matches(String className) =>
      pattern.hasMatch(_normalizeClass(className));
}

/// Normalisation d'un nom de classe : majuscules sans accents (web).
String _normalizeClass(String name) {
  final String noAccent = name
      .replaceAll('À', 'A').replaceAll('Á', 'A').replaceAll('Â', 'A')
      .replaceAll('Ä', 'A').replaceAll('Ä', 'A').replaceAll('Å', 'A')
      .replaceAll('à', 'A').replaceAll('á', 'A').replaceAll('â', 'A')
      .replaceAll('ä', 'A').replaceAll('ã', 'A')
      .replaceAll('È', 'E').replaceAll('É', 'E').replaceAll('Ê', 'E')
      .replaceAll('Ë', 'E')
      .replaceAll('è', 'E').replaceAll('é', 'E').replaceAll('ê', 'E')
      .replaceAll('ë', 'E')
      .replaceAll('Ì', 'I').replaceAll('Í', 'I').replaceAll('Î', 'I')
      .replaceAll('Ï', 'I')
      .replaceAll('ì', 'I').replaceAll('í', 'I').replaceAll('î', 'I')
      .replaceAll('ï', 'I')
      .replaceAll('Ò', 'O').replaceAll('Ó', 'O').replaceAll('Ô', 'O')
      .replaceAll('Ö', 'O')
      .replaceAll('ò', 'O').replaceAll('ó', 'O').replaceAll('ô', 'O')
      .replaceAll('ö', 'O')
      .replaceAll('Ù', 'U').replaceAll('Ú', 'U').replaceAll('Û', 'U')
      .replaceAll('Ü', 'U')
      .replaceAll('ù', 'U').replaceAll('ú', 'U').replaceAll('û', 'U')
      .replaceAll('ü', 'U')
      .replaceAll('Ç', 'C').replaceAll('ç', 'C')
      .replaceAll('Ñ', 'N').replaceAll('ñ', 'N');
  return noAccent.toUpperCase().trim();
}

const List<_ExamDef> _kExamTypes = <_ExamDef>[
  _ExamDef(
    code: 'CEP',
    label: 'CEP',
    classHint: 'CM2',
    levelCodes: <String>['PRIMAIRE', 'PRIMARY'],
    pattern: RegExp(r'(^|[^A-Z0-9])CM2([^A-Z0-9]|$)'),
  ),
  _ExamDef(
    code: 'BEPC',
    label: 'BEPC',
    classHint: '3ème',
    levelCodes: <String>['SECONDAIRE', 'SECONDARY'],
    pattern: RegExp(r'(^|[^A-Z0-9])(3E|3EME|3IEME|TROISIEME)([^A-Z0-9]|$)'),
  ),
  _ExamDef(
    code: 'BAC',
    label: 'Baccalauréat',
    classHint: 'Terminale',
    levelCodes: <String>['SECONDAIRE', 'SECONDARY'],
    pattern: RegExp(r'(^|[^A-Z0-9])(TERMINALE|TLE|BACCALAUREAT)([^A-Z0-9]|$)'),
  ),
  _ExamDef(
    code: 'CAP',
    label: 'CAP',
    classHint: 'Filières techniques',
    levelCodes: <String>['SECONDAIRE', 'SECONDARY', 'TECHNIQUE'],
    pattern: RegExp(r'(^|[^A-Z0-9])CAP([^A-Z0-9]|$)'),
  ),
];

/// Sous-onglets d'examen visibles : niveau activé ET ≥1 classe à examen
/// (port de getVisibleExamSubTabs).
List<_ExamDef> _visibleExamSubTabs(List<String> levelCodes, List<_GFClass> classes) {
  final Set<String> enabled = levelCodes.map(_normalizeClass).toSet();
  return _kExamTypes.where((_ExamDef exam) {
    final bool levelOk = exam.levelCodes.any((String lc) => enabled.contains(_normalizeClass(lc)));
    if (!levelOk) return false;
    return classes.any((_GFClass c) => exam.matches(c.name));
  }).toList();
}

// Ordre pédagogique des classes (mapping identique au web).
int _classOrder(String name) {
  final String n = name.trim().toUpperCase();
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

class _GFLevel {
  const _GFLevel({
    required this.id,
    required this.label,
    required this.code,
    required this.schoolLevelId,
  });

  final String id;
  final String label;
  final String code;
  final String schoolLevelId;

  factory _GFLevel.fromJson(Map<String, dynamic> json) => _GFLevel(
        id: _s(json['id']),
        label: _s(json['label'] ?? json['code'] ?? json['name']),
        code: _s(json['code']),
        schoolLevelId: _s(json['schoolLevelId'] ?? json['id']),
      );
}

class _GFClass {
  const _GFClass({
    required this.id,
    required this.name,
    required this.schoolLevelId,
    required this.levelCode,
  });

  final String id;
  final String name;
  final String schoolLevelId;
  final String levelCode;

  factory _GFClass.fromJson(Map<String, dynamic> json) {
    final dynamic sl = json['schoolLevel'];
    return _GFClass(
      id: _s(json['id']),
      name: _s(json['name']),
      schoolLevelId: _s(json['schoolLevelId'] ?? (sl is Map ? sl['id'] : null)),
      levelCode: sl is Map ? _s(sl['code']) : '',
    );
  }
}

/// Ligne « Frais généraux / examens » par élève (getGeneralFeeAccounts).
class _GFRrow {
  const _GFRrow({
    required this.accountId,
    required this.studentName,
    required this.matricule,
    required this.studentCode,
    required this.className,
    required this.due,
    required this.paid,
    required this.balance,
    required this.status,
    required this.breakdowns,
  });

  final String accountId;
  final String studentName;
  final String matricule;
  final String studentCode;
  final String className;
  final double due; // generalDue
  final double paid; // generalPaid
  final double balance; // generalBalance
  final String status; // PAID | PARTIAL | UNPAID | NONE
  final List<_Breakdown> breakdowns;

  factory _GFRrow.fromJson(Map<String, dynamic> json) {
    final dynamic st = json['student'];
    return _GFRrow(
      accountId: _s(json['accountId'] ?? json['id']),
      studentName: st is Map
          ? '${st['lastName'] ?? ''} ${st['firstName'] ?? ''}'.trim()
          : '',
      matricule: st is Map ? _s(st['matricule']) : '',
      studentCode: st is Map ? _s(st['studentCode']) : '',
      className: _s(json['className']),
      due: _d(json['generalDue']),
      paid: _d(json['generalPaid']),
      balance: _d(json['generalBalance']),
      status: _s(json['status']),
      breakdowns: _l(json['breakdowns'])
          .whereType<Map<String, dynamic>>()
          .map(_Breakdown.fromJson)
          .toList(),
    );
  }
}

class _Breakdown {
  const _Breakdown({
    required this.feeName,
    required this.hasOverride,
    required this.initialAmount,
    required this.adjustedAmount,
    required this.paidAmount,
    required this.remainingAmount,
  });

  final String feeName;
  final bool hasOverride;
  final double initialAmount;
  final double adjustedAmount;
  final double paidAmount;
  final double remainingAmount;

  factory _Breakdown.fromJson(Map<String, dynamic> json) {
    final dynamic fs = json['feeStructure'];
    return _Breakdown(
      feeName: fs is Map ? _s(fs['name']) : '',
      hasOverride: json['hasOverride'] == true,
      initialAmount: _d(json['initialAmount']),
      adjustedAmount: _d(json['adjustedAmount']),
      paidAmount: _d(json['paidAmount']),
      remainingAmount: _d(json['remainingAmount']),
    );
  }
}

class _GFPage {
  const _GFPage({
    required this.items,
    required this.total,
    required this.totalPages,
    required this.sums,
  });

  final List<_GFRrow> items;
  final int total;
  final int totalPages;
  final ({double due, double paid, double remaining}) sums;
}

// ═══════════════════════════════════════════════════════════════════════════
// Repository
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

  /// GET /finance/accounts/general-fees — page paginée + KPIs serveur.
  Future<_GFPage?> rows(
    String yearId, {
    required int page,
    required int limit,
    String? feeType, // GENERAL (implicite) ou EXAMEN
    String? examType, // CEP | BEPC | BAC | CAP
    String? classId,
    String? schoolLevelId,
    String? search,
  }) async {
    final dynamic data = await _getRaw('/finance/accounts/general-fees',
        query: <String, dynamic>{
          'academicYearId': yearId,
          'page': '$page',
          'limit': '$limit',
          'feeType': feeType,
          'examType': examType,
          'classId': classId,
          'schoolLevelId': schoolLevelId,
          'search': search,
        });
    if (data == null) return null;
    List<_GFRrow> parseItems(List<dynamic> list) => list
        .whereType<Map<String, dynamic>>()
        .map(_GFRrow.fromJson)
        .toList();
    if (data is List) {
      final List<_GFRrow> items = parseItems(data);
      return _GFPage(
        items: items,
        total: items.length,
        totalPages: 1,
        sums: (
          due: items.fold<double>(0, (double s, _GFRrow r) => s + r.due),
          paid: items.fold<double>(0, (double s, _GFRrow r) => s + r.paid),
          remaining:
              items.fold<double>(0, (double s, _GFRrow r) => s + r.balance),
        ),
      );
    }
    final Map<String, dynamic> node = _m(data);
    final List<_GFRrow> items = parseItems(_l(node['data']));
    final Map<String, dynamic> sums = _m(node['sums']);
    return _GFPage(
      items: items,
      total: _d(node['total']).toInt(),
      totalPages: _d(node['totalPages']).toInt(),
      sums: sums.isEmpty
          ? (
              due: items.fold<double>(0, (double s, _GFRrow r) => s + r.due),
              paid: items.fold<double>(0, (double s, _GFRrow r) => s + r.paid),
              remaining:
                  items.fold<double>(0, (double s, _GFRrow r) => s + r.balance),
            )
          : (
              due: _d(sums['due']),
              paid: _d(sums['paid']),
              remaining: _d(sums['remaining']),
            ),
    );
  }

  Future<List<_GFLevel>> schoolLevels() async {
    final dynamic data = await _getRaw('/school-levels');
    return _l(data)
        .whereType<Map<String, dynamic>>()
        .map(_GFLevel.fromJson)
        .where((_GFLevel l) => l.id.isNotEmpty && l.id != 'ALL')
        .toList();
  }

  Future<List<_GFClass>> classes(String yearId) async {
    final dynamic data = await _getRaw('/classes',
        query: <String, dynamic>{'academicYearId': yearId, 'limit': '9999'});
    return _l(data is List ? data : _m(data)['data'])
        .whereType<Map<String, dynamic>>()
        .map(_GFClass.fromJson)
        .toList();
  }

  /// GET /finance/fee-structures?feeType=EXAMEN — signal de visibilité
  /// (une école sans structure EXAMEN ni classe à examen ne voit pas
  /// le sous-onglet « Frais des examens » — cf. useExamFeesTab).
  Future<bool> hasExamStructures(String yearId) async {
    final dynamic data = await _getRaw('/finance/fee-structures',
        query: <String, dynamic>{'academicYearId': yearId, 'feeType': 'EXAMEN'});
    final List<dynamic> list = _l(data is List ? data : _m(data)['data']);
    return list.isNotEmpty;
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Onglet public — sous-onglets fusionnés « Frais généraux » / « Frais des
// examens ».
// ═══════════════════════════════════════════════════════════════════════════
class FinanceGeneralFeesTab extends ConsumerStatefulWidget {
  const FinanceGeneralFeesTab({super.key});

  @override
  ConsumerState<FinanceGeneralFeesTab> createState() =>
      _FinanceGeneralFeesTabState();
}

class _FinanceGeneralFeesTabState
    extends ConsumerState<FinanceGeneralFeesTab> {
  static const int _kPageSize = 50; // PAGE_SIZE du web

  late final _Repo _repo = _Repo(ref.read(apiClientProvider).dio);

  bool _loading = true;
  bool _error = false;
  String? _yearId;

  // Sous-onglet actif : general | exam
  String _subTab = 'general';
  bool _showExamSubTab = false;

  // Niveaux + classes + visibilité examens
  List<_GFLevel> _levels = const <_GFLevel>[];
  List<_GFClass> _classes = const <_GFClass>[];
  List<_ExamDef> _visibleExams = const <_ExamDef>[];
  String _activeExam = 'CEP';

  // Filtres
  String _filterLevelId = '';
  String _filterClassId = '';
  String _search = '';

  // Données + pagination serveur
  _GFPage? _page;
  int _currentPage = 1;
  int _totalPages = 1;
  double _sumDue = 0, _sumPaid = 0, _sumRemaining = 0;

  // Ligne détail ouverte
  String? _expandedId;

  @override
  void initState() {
    super.initState();
    _loadStatic();
  }

  Future<void> _loadStatic() async {
    String? yearId = ref.read(authControllerProvider).tenant?.academicYearId;
    if (yearId == null || yearId.isEmpty) {
      final dynamic cur = await _repo._getRaw('/academic-years/current');
      final Map<String, dynamic> node =
          _m(cur is Map ? _m(cur)['year'] ?? cur : cur);
      yearId = _s(node['id']);
    }
    final List<_GFLevel> levels = await _repo.schoolLevels();
    if (!mounted) return;
    setState(() {
      _yearId = (yearId != null && yearId.isNotEmpty) ? yearId : null;
      _levels = levels;
    });
    await _loadClasses();
    await _resolveExamVisibility();
    _load();
  }

  Future<void> _loadClasses() async {
    if (_yearId == null) return;
    final List<_GFClass> cls = await _repo.classes(_yearId!);
    if (!mounted) return;
    setState(() => _classes = cls);
  }

  /// Visibilité du sous-onglet « Frais des examens » (useExamFeesTab) :
  /// (≥1 sous-onglet d'examen éligible) OU (≥1 structure EXAMEN pour l'année).
  Future<void> _resolveExamVisibility() async {
    if (_yearId == null) return;
    final List<String> levelCodes = _levels.map((_GFLevel l) => l.code).toList();
    final List<_ExamDef> exams = _visibleExamSubTabs(levelCodes, _classes);
    final bool hasStructures = await _repo.hasExamStructures(_yearId!);
    if (!mounted) return;
    setState(() {
      _visibleExams = exams;
      _showExamSubTab = exams.isNotEmpty || hasStructures;
      if (exams.isNotEmpty && !exams.any((_ExamDef e) => e.code == _activeExam)) {
        _activeExam = exams.first.code;
      }
      // Si l'école n'a AUCUN examen éligible, repli sur « Frais généraux »
      // (valeur dérivée — cf. effectiveSubTab du web).
      if (!_showExamSubTab) _subTab = 'general';
    });
  }

  String _resolvedSchoolLevelId() {
    if (_filterLevelId.isEmpty) return '';
    final _GFLevel sel = _levels.firstWhere(
        (_GFLevel l) => l.id == _filterLevelId,
        orElse: () => _levels.first);
    for (final _GFClass c in _classes) {
      if (c.schoolLevelId == sel.schoolLevelId || c.levelCode == sel.code) {
        return c.schoolLevelId;
      }
    }
    return sel.schoolLevelId;
  }

  /// Classes proposées par le filtre — pour le sous-onglet examens, le filtre
  /// Classe est RESTREINT aux classes à examen du sous-onglet actif.
  List<_GFClass> get _filterClasses {
    final List<_GFClass> sorted = <_GFClass>[..._classes]
      ..sort((_GFClass a, _GFClass b) =>
          _classOrder(a.name).compareTo(_classOrder(b.name)));
    List<_GFClass> out = sorted;
    if (_subTab == 'exam') {
      out = out.where((_GFClass c) => _activeExamDef?.matches(c.name) ?? false).toList();
    }
    if (_filterLevelId.isNotEmpty && _subTab == 'general') {
      final _GFLevel sel = _levels.firstWhere(
          (_GFLevel l) => l.id == _filterLevelId,
          orElse: () => _levels.first);
      out = out
          .where((_GFClass c) =>
              c.schoolLevelId == sel.schoolLevelId || c.levelCode == sel.code)
          .toList();
    }
    return out;
  }

  _ExamDef? get _activeExamDef {
    for (final _ExamDef e in _visibleExams) {
      if (e.code == _activeExam) return e;
    }
    return null;
  }

  Future<void> _load() async {
    if (_yearId == null) {
      if (mounted) setState(() { _loading = false; _error = false; });
      return;
    }
    setState(() { _loading = true; _error = false; });
    final _GFPage? page = await _repo.rows(
      _yearId!,
      page: _currentPage,
      limit: _kPageSize,
      feeType: _subTab == 'exam' ? 'EXAMEN' : null,
      examType: _subTab == 'exam' ? _activeExam : null,
      classId: _filterClassId,
      schoolLevelId: _subTab == 'general' ? _resolvedSchoolLevelId() : '',
      search: _search.trim(),
    );
    if (!mounted) return;
    if (page == null) {
      setState(() { _loading = false; _error = true; });
      return;
    }
    setState(() {
      _page = page;
      _totalPages = page.totalPages < 1 ? 1 : page.totalPages;
      _sumDue = page.sums.due;
      _sumPaid = page.sums.paid;
      _sumRemaining = page.sums.remaining;
      _loading = false;
    });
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
            _buildSubTabs(),
            const SizedBox(height: 12),
            if (_subTab == 'exam') ...<Widget>[
              _buildExamChips(),
              const SizedBox(height: 12),
            ],
            _buildKpis(),
            const SizedBox(height: 12),
            _buildFilters(),
            const SizedBox(height: 12),
            if (_loading)
              ...List<Widget>.generate(4, (int i) => const Padding(
                    padding: EdgeInsets.only(bottom: 10),
                    child: ShimmerBox(width: double.infinity, height: 92, radius: 14),
                  ))
            else if (_error)
              ErrorPanel(message: 'Impossible de charger les frais.', onRetry: _load)
            else if (_page == null || _page!.items.isEmpty)
              _buildEmpty()
            else ...<Widget>[
              ...List<Widget>.generate(_page!.items.length, (int i) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _rowCard(_page!.items[i]),
                );
              }),
              _buildPagination(),
            ],
          ],
        ),
      ),
    );
  }

  // ── Sous-onglets fusionnés (general | exam) ──
  Widget _buildSubTabs() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: <Widget>[
        _subTabChip(
          id: 'general',
          label: 'Frais généraux',
          icon: Icons.layers_outlined,
          activeBg: _kIndigo50,
          activeBorder: _kIndigo300,
          activeText: _kIndigo800,
          activeIcon: _kIndigo600,
        ),
        if (_showExamSubTab)
          _subTabChip(
            id: 'exam',
            label: 'Frais des examens',
            icon: Icons.school_outlined,
            activeBg: _kIndigo50,
            activeBorder: _kIndigo300,
            activeText: _kIndigo800,
            activeIcon: _kIndigo600,
          ),
      ],
    );
  }

  Widget _subTabChip({
    required String id,
    required String label,
    required IconData icon,
    required Color activeBg,
    required Color activeBorder,
    required Color activeText,
    required Color activeIcon,
  }) {
    final bool active = _subTab == id;
    return Material(
      color: active ? activeBg : Colors.white,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () {
          setState(() {
            _subTab = id;
            _filterClassId = '';
            _currentPage = 1;
            _expandedId = null;
          });
          _load();
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
                color: active ? activeBorder : HelmPalette.borderInput),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 15,
                  color: active ? activeIcon : _kSlate400),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                    color: active ? activeText : _kSlate600),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Chips d'examen nationaux (CEP · BEPC · BAC · CAP) ──
  Widget _buildExamChips() {
    if (_visibleExams.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: _kSlate50,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: HelmPalette.borderLight),
        ),
        child: const Text(
          "Aucun niveau à examen national n'est activé pour cette école "
          '(Paramètres > Structure).',
          style: TextStyle(fontSize: 11.5, color: _kSlate500, fontStyle: FontStyle.italic),
        ),
      );
    }
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: <Widget>[
        for (final _ExamDef e in _visibleExams)
          Material(
            color: e.code == _activeExam ? _kAmber50 : Colors.white,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: e.code == _activeExam
                  ? null
                  : () {
                      setState(() {
                        _activeExam = e.code;
                        _filterClassId = '';
                        _search = '';
                        _currentPage = 1;
                        _expandedId = null;
                      });
                      _load();
                    },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                      color: e.code == _activeExam ? _kAmber300 : HelmPalette.borderInput),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(Icons.school_outlined,
                        size: 15,
                        color: e.code == _activeExam ? _kAmber600 : _kSlate400),
                    const SizedBox(width: 6),
                    Text(
                      e.label,
                      style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: e.code == _activeExam ? _kAmber800 : _kSlate600),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      e.classHint,
                      style: TextStyle(
                          fontSize: 9.5,
                          color: e.code == _activeExam ? _kAmber700 : _kSlate400),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  // ── 4 KPIs — totaux serveur (pas la page active) ──
  Widget _buildKpis() {
    final bool examMode = _subTab == 'exam';
    final String examLabel = examMode ? (_activeExamDef?.label ?? _activeExam) : '';
    final int paidCount = (_page?.items ?? const <_GFRrow>[])
        .where((_GFRrow r) => r.status == 'PAID')
        .length;
    final String pct = _sumDue > 0
        ? '${((_sumRemaining / _sumDue) * 100).round()}% du dû'
        : '—';
    return LayoutBuilder(
      builder: (BuildContext ctx, BoxConstraints c) {
        final int cols = c.maxWidth >= 900 ? 4 : 2;
        final List<_Kpi> kpis = <_Kpi>[
          _Kpi(
            icon: Icons.paid_outlined,
            label: examMode ? "Frais d'examen dus ($examLabel)" : 'Frais généraux dus',
            value: _money(_sumDue),
            sub: 'à recouvrer pour l\u2019année',
            iconColor: examMode ? _kAmber600 : _kIndigo600,
            valueColor: _kSlate800,
          ),
          _Kpi(
            icon: Icons.check_circle_outline,
            label: examMode
                ? "Frais d'examen payés ($examLabel)"
                : 'Frais généraux payés',
            value: _money(_sumPaid),
            sub: 'encaissés à ce jour',
            iconColor: _kEmerald500,
            valueColor: _kEmerald700,
          ),
          _Kpi(
            icon: Icons.error_outline,
            label: 'Solde restant',
            value: _money(_sumRemaining),
            sub: pct,
            iconColor: _kRose500,
            valueColor: _kRose600,
          ),
          _Kpi(
            icon: Icons.people_outline,
            label: 'Élèves concernés',
            value: '${_page?.total ?? 0}',
            sub: 'sur $_totalPages page(s) · payés : $paidCount',
            iconColor: _kBlue600,
            valueColor: _kSlate800,
          ),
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

  Widget _kpiCard(_Kpi k) {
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
          Row(
            children: <Widget>[
              Icon(k.icon, size: 14, color: k.iconColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  k.label.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 9, fontWeight: FontWeight.w800,
                      color: _kSlate500, letterSpacing: 0.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            k.value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 16, fontWeight: FontWeight.w900, color: k.valueColor),
          ),
          const SizedBox(height: 3),
          Text(
            k.sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 9.5, color: _kSlate400),
          ),
        ],
      ),
    );
  }

  // ── Filtres ──
  Widget _buildFilters() {
    final bool examMode = _subTab == 'exam';
    final String examLabel = examMode ? (_activeExamDef?.label ?? _activeExam) : '';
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
          if (examMode) ...<Widget>[
            _dropField(
              label: 'Classe ($examLabel)',
              value: _filterClassId,
              items: <MapEntry<String, String>>[
                const MapEntry<String, String>('Toutes les classes', ''),
                for (final _GFClass cl in _filterClasses)
                  MapEntry<String, String>(cl.name, cl.id),
              ],
              onChanged: (String v) {
                setState(() => _filterClassId = v);
                _onFilterChanged();
              },
            ),
          ] else
            LayoutBuilder(
              builder: (BuildContext ctx, BoxConstraints c) {
                final bool wide = c.maxWidth >= 680;
                Widget levelField() => _dropField(
                      label: 'Niveau',
                      value: _filterLevelId,
                      items: <MapEntry<String, String>>[
                        const MapEntry<String, String>('Tous les niveaux', ''),
                        for (final _GFLevel l in _levels)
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
                Widget classField() => _dropField(
                      label: 'Classe',
                      value: _filterClassId,
                      items: <MapEntry<String, String>>[
                        const MapEntry<String, String>('Toutes les classes', ''),
                        for (final _GFClass cl in _filterClasses)
                          MapEntry<String, String>(cl.name, cl.id),
                      ],
                      onChanged: (String v) {
                        setState(() => _filterClassId = v);
                        _onFilterChanged();
                      },
                    );
                if (!wide) {
                  return Column(
                    children: <Widget>[
                      levelField(),
                      const SizedBox(height: 8),
                      classField(),
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(child: levelField()),
                    const SizedBox(width: 8),
                    Expanded(child: classField()),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _dropField({
    required String label,
    required String value,
    required List<MapEntry<String, String>> items,
    required ValueChanged<String> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label.toUpperCase(),
          style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800,
              color: _kSlate600, letterSpacing: 0.5),
        ),
        const SizedBox(height: 5),
        Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: Colors.white,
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
              onChanged: (String? v) => onChanged(v ?? ''),
            ),
          ),
        ),
      ],
    );
  }

  // ── Carte ligne (miroir de la ligne du tableau web) ──
  Widget _rowCard(_GFRrow r) {
    final bool paid = r.status == 'PAID';
    final String statusLabel;
    Color statusBg;
    Color statusFg;
    switch (r.status) {
      case 'PAID':
        statusLabel = 'Payé';
        statusBg = _kGreen100;
        statusFg = _kGreen800;
        break;
      case 'PARTIAL':
        statusLabel = 'Partiel';
        statusBg = _kYellow100;
        statusFg = _kYellow800;
        break;
      case 'UNPAID':
        statusLabel = 'Impayé';
        statusBg = _kOrange100;
        statusFg = _kOrange800;
        break;
      default:
        statusLabel = '—';
        statusBg = _kGray100;
        statusFg = _kGray800;
    }
    final String matricule =
        r.matricule.isNotEmpty ? 'Matricule : ${r.matricule}' : (r.studentCode.isNotEmpty ? 'Code : ${r.studentCode}' : '');
    final bool expanded = _expandedId == r.accountId;
    final bool negative = r.balance <= 0;

    return HelmCard(
      padding: const EdgeInsets.all(14),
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
                    Text(
                      r.studentName.isEmpty ? '—' : r.studentName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5,
                          fontWeight: FontWeight.w800, color: _kSlate900),
                    ),
                    if (matricule.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          matricule,
                          style: const TextStyle(fontSize: 10.5, color: _kSlate500),
                        ),
                      ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: statusBg,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800,
                      color: statusFg),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          if (r.className.isNotEmpty)
            Text(
              r.className,
              style: const TextStyle(fontSize: 11.5, color: _kSlate600),
            ),
          const SizedBox(height: 10),
          // Montants — 3 colonnes aérées (dus / payé / solde), comme le web.
          Row(
            children: <Widget>[
              Expanded(
                child: _amountCell('Frais dus', _money(r.due),
                    color: _kSlate800, bold: true),
              ),
              Expanded(
                child: _amountCell('Payé', _money(r.paid),
                    color: _kEmerald700),
              ),
              Expanded(
                child: _amountCell('Solde', _money(r.balance),
                    color: negative ? _kEmerald600 : _kRose600, bold: true),
              ),
            ],
          ),
          // Détails par frais (inline sous les montants — colonnes web)
          if (r.breakdowns.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            for (final _Breakdown b in r.breakdowns)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Row(
                  children: <Widget>[
                    if (b.hasOverride) ...<Widget>[
                      const Icon(Icons.auto_awesome, size: 10, color: _kPurple600),
                      const SizedBox(width: 3),
                    ],
                    Expanded(
                      child: Text(
                        b.feeName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 9.5, color: _kSlate400),
                      ),
                    ),
                  ],
                ),
              ),
          ],
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(9),
              child: InkWell(
                borderRadius: BorderRadius.circular(9),
                onTap: () =>
                    setState(() => _expandedId = expanded ? null : r.accountId),
                child: Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: _kBlue600.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(
                    expanded ? Icons.expand_less : Icons.receipt_long_outlined,
                    size: 16, color: _kBlue600),
                ),
              ),
            ),
          ),
          if (expanded) _breakdownDetail(r),
        ],
      ),
    );
  }

  // ── Ligne détail — décompte par frais (pct = paid/due, barre web) ──
  Widget _breakdownDetail(_GFRrow r) {
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _kSlate50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            (_subTab == 'exam'
                    ? "Décompte des frais d'examen"
                    : 'Décompte des frais généraux') +
                ' — ${r.studentName.isEmpty ? 'élève' : r.studentName}',
            style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800,
                color: _kSlate600),
          ),
          const SizedBox(height: 8),
          if (r.breakdowns.isEmpty)
            const Text(
              'Aucun détail de frais pour cet élève.',
              style: TextStyle(fontSize: 11.5, color: _kSlate500),
            )
          else
            for (final _Breakdown b in r.breakdowns)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: HelmPalette.borderLight),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              b.feeName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12,
                                  fontWeight: FontWeight.w700, color: _kSlate700),
                            ),
                          ),
                          if (b.hasOverride)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: _kPurple50,
                                borderRadius: BorderRadius.circular(99),
                                border: Border.all(color: _kPurple300),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  const Icon(Icons.auto_awesome,
                                      size: 8, color: _kPurple700),
                                  const SizedBox(width: 3),
                                  Text(
                                    'Pers.',
                                    style: const TextStyle(fontSize: 8.5,
                                        fontWeight: FontWeight.w800,
                                        color: _kPurple700),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: SizedBox(
                          height: 6,
                          child: Stack(
                            children: <Widget>[
                              Container(color: _kSlate100),
                              FractionallySizedBox(
                                widthFactor:
                                    (b.adjustedAmount > 0 ? (b.paidAmount / b.adjustedAmount).clamp(0.0, 1.0) : 0.0),
                                child: Container(
                                  color: (b.adjustedAmount > 0 &&
                                          b.paidAmount >= b.adjustedAmount)
                                      ? _kEmerald500
                                      : _kAmber400,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: _amountCell(
                                'Dû', _money(b.adjustedAmount > 0 ? b.adjustedAmount : b.initialAmount),
                                color: _kSlate500, small: true),
                          ),
                          Expanded(
                            child: _amountCell('Payé', _money(b.paidAmount),
                                color: _kEmerald600, small: true),
                          ),
                          Expanded(
                            child: _amountCell(
                                'Reste',
                                _money(b.remainingAmount > 0
                                    ? b.remainingAmount
                                    : ((b.adjustedAmount > 0 ? b.adjustedAmount : b.initialAmount) -
                                        b.paidAmount)),
                                color: _kRose600, bold: true, small: true),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }

  Widget _amountCell(String label, String value,
      {required Color color, bool bold = false, bool small = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label.toUpperCase(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              fontSize: small ? 8 : 8.5, fontWeight: FontWeight.w800,
              color: _kSlate400, letterSpacing: 0.5),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              fontSize: small ? 10.5 : 11.5,
              fontWeight: bold ? FontWeight.w900 : FontWeight.w800,
              color: color),
        ),
      ],
    );
  }

  // ── Pagination serveur ──
  Widget _buildPagination() {
    if ((_page?.total ?? 0) <= 0) return const SizedBox.shrink();
    final int totalPages = _totalPages;
    return HelmCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              '${_page!.total} élève(s) · page $_currentPage/$totalPages',
              style: const TextStyle(fontSize: 11, color: _kSlate500),
            ),
          ),
          Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(9),
            child: InkWell(
              borderRadius: BorderRadius.circular(9),
              onTap: _currentPage > 1
                  ? () { setState(() => _currentPage--); _load(); }
                  : null,
              child: Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: HelmPalette.borderLight),
                ),
                child: const Icon(Icons.chevron_left, size: 16, color: _kSlate600),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(9),
            child: InkWell(
              borderRadius: BorderRadius.circular(9),
              onTap: _currentPage < totalPages
                  ? () { setState(() => _currentPage++); _load(); }
                  : null,
              child: Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: HelmPalette.borderLight),
                ),
                child: const Icon(Icons.chevron_right, size: 16, color: _kSlate600),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmpty() {
    final bool examMode = _subTab == 'exam';
    final String examLabel = examMode ? (_activeExamDef?.label ?? _activeExam) : '';
    return HelmCard(
      padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 16),
      child: Column(
        children: <Widget>[
          Icon(
            examMode ? Icons.school_outlined : Icons.paid_outlined,
            size: 44,
            color: _kSlate300,
          ),
          const SizedBox(height: 10),
          Text(
            examMode
                ? "Aucun frais d'examen $examLabel pour cette année scolaire."
                : 'Aucun frais général pour cette année scolaire.',
            style: const TextStyle(fontSize: 13, color: _kSlate500),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              examMode
                  ? "Créez un frais de type « Frais d'examen » depuis Configuration "
                      'des frais → Nouveau frais (Appliquer à : Classe spécifique), '
                      'puis suivez ici ce qui doit être recouvré par élève.'
                  : 'Créez un frais de type « Frais généraux » depuis Configuration '
                      'des frais → Nouveau frais, puis suivez ici ce qui doit être '
                      'recouvré par élève.',
              style: const TextStyle(fontSize: 10.5, color: _kSlate400, height: 1.5),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}

class _Kpi {
  const _Kpi({
    required this.icon,
    required this.label,
    required this.value,
    required this.sub,
    required this.iconColor,
    required this.valueColor,
  });

  final IconData icon;
  final String label;
  final String value;
  final String sub;
  final Color iconColor;
  final Color valueColor;
}
