// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Dépenses » — miroir de la page LIVE web
// `apps/web-app/src/app/app/finance/expenses/page.tsx` (4 sous-onglets
// L684-717) : « Tableau de bord » | « Dépenses » | « Budget » | « Catégories ».
//
// Endpoints (vérifiés côté NestJS) :
//   • GET    /finance/expenses-v2?academicYearId=…          (finance-expense.controller.ts L63)
//   • POST   /finance/expenses-v2                           (L24 — CreateFinanceExpenseDto)
//   • GET    /finance/expenses-v2/monthly-stats             (L82)
//   • GET    /finance/expenses-v2/budgets                   (L91)
//   • POST   /finance/expenses-v2/budgets                   (L100 — upsert par catégorie :
//            « modifier un budget » = POST avec le même categoryId)
//   • DELETE /finance/expenses-v2/budgets/:id               (L114)
//   • PATCH  /finance/expenses-v2/:id/approve · …/reject    (L137 · L149)
//   • DELETE /finance/expenses-v2/:id                       (L128)
//   • GET/POST/PUT/DELETE /finance/expenses/categories(/:id) (expenses-prisma.controller.ts
//            L31/39/60/69 — PUT pour la modification, DELETE = désactivation)
//   • PUT    /finance/expenses/:id                          (expenses-prisma.controller.ts L135 —
//            UpdateExpenseDto : description, amount, expenseDate, paymentMethod,
//            reference, status). ⚠ La page web envoie aussi categoryId/vendor/
//            invoiceRef (L272-297) mais le NestJS ValidationPipe global est
//            `whitelist + forbidNonWhitelisted` (main.ts L202-210) → le mobile
//            n'envoie que les champs whitelistés (description, amount,
//            expenseDate).
//
// Écarts documentés vs web : les sélecteurs « Demandé par / À approuver par »
// (GET /settings/users), « Caisse source » (GET /finance/cash-registers) et
// l'upload de justificatif (/api/uploads) ne sont pas répliqués — le backend
// détermine automatiquement requestedById (utilisateur connecté) et
// pendingApproverId (promoteur du tenant) quand ils sont absents
// (finance-expense.controller.ts L33-49).
// ═══════════════════════════════════════════════════════════════════════════
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_motion.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../../../shared/widgets/zoomable_table.dart';
import 'finance_excel_exports.dart';
import 'finance_pdf_exports.dart';

// ── Formatage monétaire (identique au web : formatCurrency + « F CFA ») ────
final NumberFormat _nf = NumberFormat.decimalPattern('fr');
String _money(num? v) => '${_nf.format(v ?? 0)} F CFA';

// Couleurs Tailwind du web, recopiées à l'identique.
const Color _kIndigo600 = Color(0xFF4F46E5);
const Color _kIndigo100 = Color(0xFFE0E7FF);
const Color _kIndigo50 = Color(0xFFEEF2FF);
const Color _kIndigo700 = Color(0xFF4338CA);
const Color _kRose50 = Color(0xFFFFF1F2);
const Color _kRose100 = Color(0xFFFFE4E6);
const Color _kRose600 = Color(0xFFE11D48);
const Color _kRose700 = Color(0xFFBE123C);
const Color _kEmerald600 = Color(0xFF059669);
const Color _kEmerald700 = Color(0xFF047857);
const Color _kEmerald100 = Color(0xFFD1FAE5);
const Color _kEmerald50 = Color(0xFFECFDF5);
const Color _kBlue600 = HelmPalette.navy600;
const Color _kAmber600 = Color(0xFFD97706);
const Color _kAmber700 = Color(0xFFB45309);
const Color _kAmber100 = Color(0xFFFEF3C7);
const Color _kAmber50 = Color(0xFFFFFBEB);
const Color _kViolet700 = Color(0xFF7E22CE);
const Color _kViolet100 = Color(0xFFEDE9FE);
const Color _kSlate100 = Color(0xFFF1F5F9);
const Color _kSlate200 = Color(0xFFE2E8F0);
const Color _kSlate300 = Color(0xFFCBD5E1);
const Color _kSlate400 = Color(0xFF94A3B8);
const Color _kSlate500 = Color(0xFF64748B);
const Color _kSlate600 = Color(0xFF475569);
const Color _kSlate700 = Color(0xFF334155);
const Color _kSlate800 = Color(0xFF1E293B);
const Color _kSlate900 = Color(0xFF0F172A);
const Color _kBlue500 = Color(0xFF3B82F6);
const Color _kEmerald500 = Color(0xFF10B981);
const Color _kAmber500 = Color(0xFFF59E0B);
const Color _kRed500 = Color(0xFFEF4444);

const Color _kChartIndigo = Color(0xFF6366F1);

// Couleurs du camembert « Répartition par catégorie » (web L234).
const List<Color> _kChartColors = <Color>[
  _kChartIndigo, Color(0xFF10B981), Color(0xFFF59E0B), Color(0xFFEF4444),
  Color(0xFF8B5CF6), Color(0xFF06B6D4), Color(0xFFEC4899), Color(0xFF84CC16),
];

// ═══════════════════════════════════════════════════════════════════════════
// Modèles
// ═══════════════════════════════════════════════════════════════════════════
class FinanceExpensesExpense {
  const FinanceExpensesExpense({
    required this.id,
    required this.description,
    required this.amount,
    required this.category,
    required this.categoryId,
    required this.date,
    required this.expenseDate,
    required this.status,
    required this.requesterName,
    required this.approverName,
    required this.vendor,
    required this.invoiceRef,
    required this.rejectReason,
    required this.overBudget,
  });

  final String id;
  final String description;
  final double amount;
  final String category;
  final String categoryId;
  final String date;
  final String expenseDate;
  final String status;
  final String requesterName;
  final String approverName;
  final String vendor;
  final String invoiceRef;
  final String rejectReason;
  final bool overBudget;

  factory FinanceExpensesExpense.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> cat = json['category'] is Map<String, dynamic>
        ? json['category'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final Map<String, dynamic> requester =
        json['requester'] is Map<String, dynamic>
            ? json['requester'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final Map<String, dynamic> approver =
        json['approver'] is Map<String, dynamic>
            ? json['approver'] as Map<String, dynamic>
            : const <String, dynamic>{};
    return FinanceExpensesExpense(
      id: '${json['id'] ?? ''}',
      description: '${json['description'] ?? '—'}',
      amount: _toDouble(json['amount']),
      category: cat.isNotEmpty
          ? '${cat['name'] ?? json['categoryName'] ?? '—'}'
          : '${json['categoryName'] ?? json['category'] ?? '—'}',
      categoryId: '${json['categoryId'] ?? ''}',
      date: '${json['createdAt'] ?? json['date'] ?? ''}',
      expenseDate: '${json['expenseDate'] ?? json['date'] ?? ''}',
      status: '${json['status'] ?? ''}',
      requesterName: '${requester['firstName'] ?? ''} '
          '${requester['lastName'] ?? ''}'.trim(),
      approverName: '${approver['firstName'] ?? ''} '
          '${approver['lastName'] ?? ''}'.trim(),
      vendor: '${json['vendor'] ?? ''}',
      invoiceRef: '${json['invoiceRef'] ?? ''}',
      rejectReason: '${json['rejectReason'] ?? ''}',
      overBudget: json['overBudget'] == true,
    );
  }

  static double _toDouble(dynamic v) {
    if (v is num) return v.toDouble();
    return double.tryParse('${v ?? ''}') ?? 0;
  }
}

/// Catégorie de dépenses (GET /finance/expenses/categories).
class _ExpenseCategory {
  final String id;
  final String name;
  final String description;
  final String code;
  final String compteOhada;
  final String compteOhadaLib;
  final bool isActive;

  const _ExpenseCategory({
    required this.id,
    required this.name,
    required this.description,
    required this.code,
    required this.compteOhada,
    required this.compteOhadaLib,
    required this.isActive,
  });

  factory _ExpenseCategory.fromJson(Map<String, dynamic> json) =>
      _ExpenseCategory(
        id: '${json['id'] ?? ''}',
        name: '${json['name'] ?? ''}',
        description: '${json['description'] ?? ''}',
        code: '${json['code'] ?? ''}',
        compteOhada: '${json['compteOhada'] ?? ''}',
        compteOhadaLib: '${json['compteOhadaLib'] ?? ''}',
        isActive: json['isActive'] != false,
      );
}

/// Budget par catégorie (GET /finance/expenses-v2/budgets — service L238-258 :
/// spent = somme des dépenses APPROVED, remaining, percentUsed arrondi).
class _Budget {
  final String id;
  final String categoryId;
  final String categoryName;
  final num allocatedAmount;
  final num spent;
  final num remaining;
  final int percentUsed;

  const _Budget({
    required this.id,
    required this.categoryId,
    required this.categoryName,
    required this.allocatedAmount,
    required this.spent,
    required this.remaining,
    required this.percentUsed,
  });

  factory _Budget.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> cat = json['category'] is Map<String, dynamic>
        ? json['category'] as Map<String, dynamic>
        : const <String, dynamic>{};
    return _Budget(
      id: '${json['id'] ?? ''}',
      categoryId: '${json['categoryId'] ?? ''}',
      categoryName: cat.isNotEmpty
          ? '${cat['name'] ?? json['categoryId']}'
          : '${json['categoryId']}',
      allocatedAmount: _num(json['allocatedAmount']),
      spent: _num(json['spent']),
      remaining: _num(json['remaining']),
      percentUsed: json['percentUsed'] is num
          ? (json['percentUsed'] as num).toInt()
          : 0,
    );
  }
}

/// Statistique mensuelle (GET /finance/expenses-v2/monthly-stats — service
/// L315-340 : month 'YYYY-MM', monthLabel FR, total APPROVED, count).
class _MonthlyStat {
  final String month;
  final String monthLabel;
  final num total;
  final int count;

  const _MonthlyStat({
    required this.month,
    required this.monthLabel,
    required this.total,
    required this.count,
  });

  factory _MonthlyStat.fromJson(Map<String, dynamic> json) => _MonthlyStat(
        month: '${json['month'] ?? ''}',
        monthLabel: '${json['monthLabel'] ?? json['month'] ?? ''}',
        total: _num(json['total']),
        count: json['count'] is num ? (json['count'] as num).toInt() : 0,
      );
}

// ═══════════════════════════════════════════════════════════════════════════
// Repository privé — mêmes helpers que `students_repository.dart`
// (échec silencieux en lecture, erreur explicite en écriture).
// ═══════════════════════════════════════════════════════════════════════════
class _Repo {
  _Repo(this._dio);

  final Dio _dio;

  // ── Dépenses (expenses-v2) ──

  Future<List<FinanceExpensesExpense>?> expenses(String? academicYearId) async {
    final dynamic data = await _getRaw(
      '/finance/expenses-v2',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    if (data == null) return null;
    final List<dynamic> list = data is List
        ? data
        : (data is Map ? data['data'] as List<dynamic>? ?? const <dynamic>[] : const <dynamic>[]);
    return list
        .whereType<Map<String, dynamic>>()
        .map(FinanceExpensesExpense.fromJson)
        .toList();
  }

  Future<void> create(Map<String, dynamic> payload) async {
    try {
      await _dio.post<dynamic>('/finance/expenses-v2', data: payload);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  /// PUT /finance/expenses/:id — édition (web L292-303). Le NestJS n'accepte
  /// que description / amount / expenseDate / paymentMethod / reference /
  /// status (UpdateExpenseDto + forbidNonWhitelisted) → payload filtré.
  Future<void> update(String id, Map<String, dynamic> payload) async {
    try {
      await _dio.put<dynamic>('/finance/expenses/$id', data: payload);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  /// PATCH /finance/expenses-v2/:id/approve — web : bouton Approuver
  /// (confirmDialog.warning « ne pourra plus être modifiée »).
  Future<void> approve(String id) async {
    try {
      await _dio.patch<dynamic>('/finance/expenses-v2/$id/approve');
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  /// PATCH /finance/expenses-v2/:id/reject — web : modal motif obligatoire.
  Future<void> reject(String id, String rejectReason) async {
    try {
      await _dio.patch<dynamic>(
        '/finance/expenses-v2/$id/reject',
        data: <String, dynamic>{'rejectReason': rejectReason},
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  /// DELETE /finance/expenses-v2/:id — web : bouton Supprimer
  /// (confirmDialog.danger « définitivement supprimée »).
  Future<void> delete(String id) async {
    try {
      await _dio.delete<dynamic>('/finance/expenses-v2/$id');
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  /// GET /finance/expenses-v2/monthly-stats?academicYearId=…
  Future<List<_MonthlyStat>> monthlyStats(String? academicYearId) async {
    final dynamic data = await _getRaw(
      '/finance/expenses-v2/monthly-stats',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    return _asList(data)
        .whereType<Map<String, dynamic>>()
        .map(_MonthlyStat.fromJson)
        .toList();
  }

  // ── Budgets (expenses-v2) ──

  Future<List<_Budget>> budgets(String? academicYearId) async {
    final dynamic data = await _getRaw(
      '/finance/expenses-v2/budgets',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    return _asList(data)
        .whereType<Map<String, dynamic>>()
        .map(_Budget.fromJson)
        .toList();
  }

  /// POST /finance/expenses-v2/budgets — upsert (le web « modifie » un budget
  /// en repostant categoryId + allocatedAmount, L350-376).
  Future<void> setBudget(String academicYearId, String categoryId,
      num allocatedAmount) async {
    try {
      await _dio.post<dynamic>(
        '/finance/expenses-v2/budgets',
        data: <String, dynamic>{
          'academicYearId': academicYearId,
          'categoryId': categoryId,
          'allocatedAmount': allocatedAmount,
        },
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<void> deleteBudget(String id) async {
    try {
      await _dio.delete<dynamic>('/finance/expenses-v2/budgets/$id');
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  // ── Catégories (finance/expenses — contrôleur v1) ──

  Future<List<_ExpenseCategory>> categories() async {
    final dynamic data = await _getRaw('/finance/expenses/categories');
    return _asList(data)
        .whereType<Map<String, dynamic>>()
        .map(_ExpenseCategory.fromJson)
        .toList();
  }

  Future<void> createCategory(Map<String, dynamic> payload) async {
    try {
      await _dio.post<dynamic>('/finance/expenses/categories', data: payload);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  /// PUT /finance/expenses/categories/:id — modification (web L384-393).
  Future<void> updateCategory(String id, Map<String, dynamic> payload) async {
    try {
      await _dio.put<dynamic>('/finance/expenses/categories/$id',
          data: payload);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  /// DELETE /finance/expenses/categories/:id — soft delete (isActive=false).
  Future<void> deleteCategory(String id) async {
    try {
      await _dio.delete<dynamic>('/finance/expenses/categories/$id');
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  /// Année académique active de secours (session sans année enrichie).
  Future<String?> currentYearId() async {
    final Map<String, dynamic>? data = await _get('/academic-years/current');
    if (data == null) return null;
    final Map<String, dynamic> node = data['year'] is Map<String, dynamic>
        ? data['year'] as Map<String, dynamic>
        : data;
    final String? id = (data['id'] ?? node['id'])?.toString();
    return (id == null || id.isEmpty) ? null : id;
  }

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

  List<dynamic> _asList(dynamic data) {
    if (data is List) return data;
    if (data is Map) {
      final dynamic d = data['data'];
      if (d is List) return d;
    }
    return const <dynamic>[];
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Onglet public
// ═══════════════════════════════════════════════════════════════════════════
class FinanceExpensesTab extends ConsumerStatefulWidget {
  const FinanceExpensesTab({super.key});

  @override
  ConsumerState<FinanceExpensesTab> createState() => _FinanceExpensesTabState();
}

class _FinanceExpensesTabState extends ConsumerState<FinanceExpensesTab> {
  late final _Repo _repo = _Repo(ref.read(apiClientProvider).dio);

  bool _loading = true;
  bool _error = false;
  bool _exporting = false;
  String? _yearId;
  String _subTab = 'dashboard'; // dashboard | expenses | budget | categories
  List<FinanceExpensesExpense> _expenses = const <FinanceExpensesExpense>[];
  List<_ExpenseCategory> _categories = const <_ExpenseCategory>[];
  List<_Budget> _budgets = const <_Budget>[];
  List<_MonthlyStat> _monthlyStats = const <_MonthlyStat>[];
  String _search = '';
  String _filterStatus = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = false;
    });
    // Année : tenant enrichi, sinon /academic-years/current.
    String? yearId = ref.read(authControllerProvider).tenant?.academicYearId;
    if (yearId == null || yearId.isEmpty) {
      yearId = await _repo.currentYearId();
    }
    final List<dynamic> res = await Future.wait(<Future<dynamic>>[
      _repo.expenses(yearId),
      _repo.categories(),
      _repo.budgets(yearId),
      _repo.monthlyStats(yearId),
    ]);
    if (!mounted) return;
    final List<FinanceExpensesExpense>? list =
        res[0] as List<FinanceExpensesExpense>?;
    setState(() {
      _yearId = yearId;
      _expenses = list ?? const <FinanceExpensesExpense>[];
      _categories = res[1] as List<_ExpenseCategory>;
      _budgets = res[2] as List<_Budget>;
      _monthlyStats = res[3] as List<_MonthlyStat>;
      _loading = false;
      _error = list == null;
    });
  }

  // ⭐ FIX : paramètre nommé `detail` ajouté (miroir de _toast dans
  // finance_tab_treasury.dart) — les call sites l'utilisaient sans le déclarer.
  void _toast(String message, {String? detail, bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          detail == null || detail.isEmpty ? message : '$message — $detail',
        ),
        backgroundColor: error ? const Color(0xFFDC2626) : HelmPalette.navySite,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  String? get _yearLabel =>
      ref.read(authControllerProvider).tenant?.academicYearName;

  // ── KPIs (web useMemo L207-224) ──
  num get _totalAmount =>
      _expenses.fold<num>(0, (num s, FinanceExpensesExpense e) => s + e.amount);
  List<FinanceExpensesExpense> get _pending =>
      _expenses.where((FinanceExpensesExpense e) => e.status == 'PENDING').toList();
  List<FinanceExpensesExpense> get _approved =>
      _expenses.where((FinanceExpensesExpense e) => e.status == 'APPROVED').toList();
  List<FinanceExpensesExpense> get _rejected =>
      _expenses.where((FinanceExpensesExpense e) => e.status == 'REJECTED').toList();
  num get _pendingAmount =>
      _pending.fold<num>(0, (num s, FinanceExpensesExpense e) => s + e.amount);
  num get _approvedAmount =>
      _approved.fold<num>(0, (num s, FinanceExpensesExpense e) => s + e.amount);
  num get _rejectedAmount =>
      _rejected.fold<num>(0, (num s, FinanceExpensesExpense e) => s + e.amount);

  /// Répartition par catégorie des dépenses APPROVED (web categoryStats
  /// L228-238) — triée décroissante.
  List<({String name, num value})> get _categoryStats {
    final Map<String, num> byCat = <String, num>{};
    for (final FinanceExpensesExpense e in _approved) {
      final String name = e.category.isEmpty ? 'Autre' : e.category;
      byCat[name] = (byCat[name] ?? 0) + e.amount;
    }
    final List<MapEntry<String, num>> entries = byCat.entries.toList()
      ..sort((MapEntry<String, num> a, MapEntry<String, num> b) =>
          b.value.compareTo(a.value));
    return entries
        .map((MapEntry<String, num> e) => (name: e.key, value: e.value))
        .toList();
  }

  List<FinanceExpensesExpense> get _filtered {
    final String q = _search.trim().toLowerCase();
    Iterable<FinanceExpensesExpense> out = _expenses;
    if (_filterStatus.isNotEmpty) {
      out = out.where((FinanceExpensesExpense e) =>
          e.status == _filterStatus);
    }
    if (q.isEmpty) return out.toList();
    return out
        .where((FinanceExpensesExpense e) =>
            e.description.toLowerCase().contains(q) ||
            e.category.toLowerCase().contains(q) ||
            e.requesterName.toLowerCase().contains(q))
        .toList();
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Actions dépense (parité web page /app/finance/expenses)
  // ─────────────────────────────────────────────────────────────────────────

  /// PATCH …/approve — web : confirmDialog.warning puis toast succès.
  Future<void> _approveExpense(FinanceExpensesExpense exp) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Approuver la dépense',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: const Text(
          'Cette dépense sera approuvée et ne pourra plus être modifiée.',
          style: TextStyle(fontSize: 12.5),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _kEmerald600),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Approuver'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _repo.approve(exp.id);
      if (!mounted) return;
      _toast('Dépense approuvée');
      await _load();
    } catch (e) {
      if (mounted) _toast('Erreur lors de l\'approbation : $e', error: true);
    }
  }

  /// PATCH …/reject — web : modal avec motif OBLIGATOIRE.
  Future<void> _rejectExpense(FinanceExpensesExpense exp) async {
    final TextEditingController reasonCtrl = TextEditingController();
    final String? reason = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Rejeter la dépense',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(exp.description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: _kSlate500)),
            const SizedBox(height: 10),
            TextField(
              controller: reasonCtrl,
              maxLines: 3,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'Motif du rejet (obligatoire)…',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Annuler'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _kRose600),
            onPressed: () => Navigator.of(ctx)
                .pop(reasonCtrl.text.trim().isEmpty ? null : reasonCtrl.text.trim()),
            child: const Text('Rejeter'),
          ),
        ],
      ),
    );
    if (reason == null) return;
    try {
      await _repo.reject(exp.id, reason);
      if (!mounted) return;
      _toast('Dépense rejetée');
      await _load();
    } catch (e) {
      if (mounted) _toast('Erreur lors du rejet : $e', error: true);
    }
  }

  /// DELETE /finance/expenses-v2/:id — web : confirmDialog.danger.
  Future<void> _deleteExpense(FinanceExpensesExpense exp) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Supprimer la dépense',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: const Text(
          'Cette dépense sera définitivement supprimée.',
          style: TextStyle(fontSize: 12.5),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _kRose600),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _repo.delete(exp.id);
      if (!mounted) return;
      _toast('Dépense supprimée');
      await _load();
    } catch (e) {
      if (mounted) _toast('Erreur lors de la suppression : $e', error: true);
    }
  }

  /// Détail d'une dépense (web modal détail L1562-1711).
  Future<void> _openDetailSheet(FinanceExpensesExpense exp) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _DetailSheet(
        expense: exp,
        statusLabel: _statusLabel(exp.status),
        statusColor: _statusColor(exp.status),
        onApprove: exp.status == 'PENDING'
            ? () {
                Navigator.of(context).pop();
                _approveExpense(exp);
              }
            : null,
        onReject: exp.status == 'PENDING'
            ? () {
                Navigator.of(context).pop();
                _rejectExpense(exp);
              }
            : null,
      ),
    );
  }

  static String _statusLabel(String status) {
    if (status == 'APPROVED') return 'Approuvé';
    if (status == 'REJECTED') return 'Rejeté';
    if (status == 'PAID') return 'Payé';
    return 'En attente';
  }

  static Color _statusColor(String status) {
    if (status == 'APPROVED' || status == 'PAID') return _kEmerald600;
    if (status == 'REJECTED') return _kRose600;
    return _kAmber600;
  }

  /// Création / édition de dépense (modal web L1358-1559). Édition :
  /// préremplie, envoi PUT /finance/expenses/:id avec les champs whitelistés.
  Future<void> _openExpenseSheet({FinanceExpensesExpense? editing}) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _ExpenseSheet(
        yearId: _yearId,
        categories: _categories,
        editing: editing,
        onSubmit: (Map<String, dynamic> payload) async {
          try {
            if (editing != null) {
              // Modification — champs whitelistés UpdateExpenseDto seulement.
              await _repo.update(editing.id, <String, dynamic>{
                'description': payload['description'],
                'amount': payload['amount'],
                'expenseDate': payload['expenseDate'],
              });
              if (mounted) {
                Navigator.of(context).pop();
                _toast('Dépense modifiée');
                _load();
              }
            } else {
              await _repo.create(payload);
              if (mounted) {
                Navigator.of(context).pop();
                _toast('Dépense enregistrée.');
                _load();
              }
            }
          } on ApiException catch (e) {
            if (mounted) _toast(e.message, error: true);
          } catch (_) {
            if (mounted) {
              _toast(
                editing == null
                    ? 'Erreur lors de la création'
                    : 'Erreur lors de la modification',
                error: true,
              );
            }
          }
        },
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Actions budget (web handleSetBudget L350-376 + delete L1204-1221)
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> _openBudgetSheet({_Budget? editing}) async {
    if (_categories.isEmpty) {
      _toast('Créez d\u2019abord une catégorie de dépenses.', error: true);
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _BudgetSheet(
        categories: _categories,
        editing: editing,
        onSubmit: (String categoryId, num allocatedAmount) async {
          try {
            await _repo.setBudget(_yearId ?? '', categoryId, allocatedAmount);
            if (mounted) {
              Navigator.of(context).pop();
              _toast('Budget enregistré',
                  detail: 'Le budget a été défini pour cette catégorie.');
              _load();
            }
          } on ApiException catch (e) {
            if (mounted) _toast('Erreur', detail: e.message, error: true);
          } catch (_) {
            if (mounted) {
              _toast('Erreur lors de l\u2019enregistrement du budget',
                  error: true);
            }
          }
        },
      ),
    );
  }

  Future<void> _deleteBudget(_Budget b) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Supprimer le budget',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: Text(
          'Le budget pour « ${b.categoryName} » sera définitivement supprimé.',
          style: const TextStyle(fontSize: 12.5),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _kRose600),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _repo.deleteBudget(b.id);
      if (!mounted) return;
      _toast('Budget supprimé');
      _load();
    } catch (e) {
      if (mounted) _toast('Erreur : $e', error: true);
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Actions catégories (web handleSaveCategory L379-407 + delete L433-451)
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> _openCategorySheet({_ExpenseCategory? editing}) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _CategorySheet(
        editing: editing,
        onSubmit: (Map<String, dynamic> payload) async {
          try {
            if (editing != null) {
              await _repo.updateCategory(editing.id, payload);
            } else {
              await _repo.createCategory(payload);
            }
            if (mounted) {
              Navigator.of(context).pop();
              _toast(editing == null
                  ? 'Catégorie créée'
                  : 'Catégorie modifiée');
              _load();
            }
          } on ApiException catch (e) {
            if (mounted) _toast('Erreur', detail: e.message, error: true);
          } catch (_) {
            if (mounted) _toast('Erreur lors de l\u2019enregistrement', error: true);
          }
        },
      ),
    );
  }

  Future<void> _deleteCategory(_ExpenseCategory cat) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Supprimer la catégorie',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: Text(
          'La catégorie « ${cat.name} » sera supprimée définitivement.',
          style: const TextStyle(fontSize: 12.5),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _kRose600),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _repo.deleteCategory(cat.id);
      if (!mounted) return;
      _toast('Catégorie supprimée',
          detail: '« ${cat.name} » a été supprimée.');
      _load();
    } catch (e) {
      if (mounted) _toast('Erreur : $e', error: true);
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Exports (dépenses : existants ; budget : nouveaux)
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> _exportExcel() async {
    setState(() => _exporting = true);
    await ExportService.runWithLoader(
        context, 'Génération du classeur Excel…', 'Enregistré dans Téléchargements.',
        () async {
      return FinanceExcelExports.expenses(rows: _rowsForExport(_filtered));
    });
    if (mounted) setState(() => _exporting = false);
  }

  Future<void> _exportPdf() async {
    setState(() => _exporting = true);
    await ExportService.runWithLoader(
        context, 'Génération du PDF…', 'Enregistré dans Téléchargements.', () async {
      return FinancePdfExports.expenses(rows: _rowsForExport(_filtered));
    });
    if (mounted) setState(() => _exporting = false);
  }

  Future<void> _exportBudgetExcel() async {
    setState(() => _exporting = true);
    await ExportService.runWithLoader(
        context, 'Génération du classeur Excel…', 'Enregistré dans Téléchargements.',
        () async {
      return FinanceExcelExports.expenseBudgets(
        rows: _budgetRows(),
        yearLabel: _yearLabel ?? '',
      );
    });
    if (mounted) setState(() => _exporting = false);
  }

  Future<void> _exportBudgetPdf() async {
    setState(() => _exporting = true);
    await ExportService.runWithLoader(
        context, 'Génération du PDF…', 'Enregistré dans Téléchargements.', () async {
      return FinancePdfExports.expenseBudgets(
        rows: _budgetRows(),
        yearLabel: _yearLabel ?? '',
      );
    });
    if (mounted) setState(() => _exporting = false);
  }

  List<({String date, String categorie, String description, num amount,
      String status})> _rowsForExport(List<FinanceExpensesExpense> list) {
    return list
        .map((FinanceExpensesExpense e) => (
              date: _shortDate(e.expenseDate.isEmpty ? e.date : e.expenseDate),
              categorie: e.category,
              description: e.description,
              amount: e.amount,
              status: e.status,
            ))
        .toList();
  }

  List<({String categorie, num alloue, num depense, num restant, int pct,
      String statut})> _budgetRows() {
    return _budgets
        .map((_Budget b) => (
              categorie: b.categoryName,
              alloue: b.allocatedAmount,
              depense: b.spent,
              restant: b.remaining,
              pct: b.percentUsed,
              statut: _budgetStatusLabel(b.percentUsed),
            ))
        .toList();
  }

  static String _budgetStatusLabel(int pct) {
    if (pct >= 100) return 'Dépassé';
    if (pct >= 85) return 'Critique';
    if (pct >= 60) return 'Attention';
    return 'Sous contrôle';
  }

  static Color _budgetStatusColor(int pct) {
    if (pct >= 100) return _kRose600;
    if (pct >= 85) return _kRose700;
    if (pct >= 60) return _kAmber600;
    return _kEmerald700;
  }

  static String _shortDate(String iso) {
    final DateTime? d = DateTime.tryParse(iso);
    if (d == null) return iso.isEmpty ? '—' : iso;
    return '${d.day.toString().padLeft(2, '0')}/'
        '${d.month.toString().padLeft(2, '0')}/${d.year}';
  }

  // ═════════════════════════════════════════════════════════════════════════
  // BUILD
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
            // ── Sous-onglets (web L682-719) ──
            _SubTabBar(
              active: _subTab,
              onSelect: (String id) => setState(() => _subTab = id),
            ),
            const SizedBox(height: 14),
            if (_loading) ...<Widget>[
              const ShimmerBox(width: double.infinity, height: 92, radius: 16),
              const SizedBox(height: 12),
              const ShimmerBox(width: double.infinity, height: 92, radius: 16),
              const SizedBox(height: 12),
              const ShimmerBox(width: double.infinity, height: 220, radius: 16),
            ] else if (_error) ...<Widget>[
              ErrorPanel(
                message: 'Impossible de charger les dépenses.',
                onRetry: _load,
              ),
            ] else if (_subTab == 'dashboard') ...<Widget>[
              _buildDashboard(),
            ] else if (_subTab == 'expenses') ...<Widget>[
              _buildExpensesList(),
            ] else if (_subTab == 'budget') ...<Widget>[
              _buildBudget(),
            ] else ...<Widget>[
              _buildCategories(),
            ],
          ],
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Sous-onglet TABLEAU DE BORD (web L722-888)
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildDashboard() {
    final List<({String name, num value})> catStats = _categoryStats;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: _Kpi(
                icon: Icons.trending_down,
                iconBg: _kIndigo100,
                iconFg: _kIndigo600,
                label: 'TOTAL DÉPENSES',
                value: _money(_totalAmount),
                sub: '${_expenses.length} dépense(s)',
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _Kpi(
                icon: Icons.schedule,
                iconBg: _kAmber100,
                iconFg: _kAmber600,
                label: 'EN ATTENTE',
                value: _money(_pendingAmount),
                sub: '${_pending.length} à valider',
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: _Kpi(
                icon: Icons.check_circle_outline,
                iconBg: _kEmerald100,
                iconFg: _kEmerald600,
                label: 'APPROUVÉES',
                value: _money(_approvedAmount),
                sub: '${_approved.length} validée(s)',
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _Kpi(
                icon: Icons.cancel_outlined,
                iconBg: _kRose100,
                iconFg: _kRose600,
                label: 'REJETÉES',
                value: _money(_rejectedAmount),
                sub: '${_rejected.length} rejetée(s)',
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        // ── Évolution mensuelle (dépensé) — GET …/monthly-stats ──
        if (_monthlyStats.isNotEmpty)
          HelmCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(Icons.trending_down, size: 15, color: _kChartIndigo),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Évolution mensuelle (dépensé)',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: _kSlate700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                ...List<Widget>.generate(_monthlyStats.length, (int i) {
                  final _MonthlyStat m = _monthlyStats[i];
                  num maxV = 1;
                  for (final _MonthlyStat s in _monthlyStats) {
                    if (s.total > maxV) maxV = s.total;
                  }
                  final Color barColor = m.total > 500000
                      ? _kRed500
                      : m.total > 200000
                          ? _kAmber500
                          : _kChartIndigo;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: <Widget>[
                        SizedBox(
                          width: 76,
                          child: Text(
                            m.monthLabel,
                            style: TextStyle(
                                fontSize: 10.5, color: _kSlate600),
                          ),
                        ),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(99),
                            child: Container(
                              height: 12,
                              color: _kSlate100,
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: TweenAnimationBuilder<double>(
                                  tween: Tween<double>(
                                    begin: 0,
                                    end: (m.total / maxV).clamp(0.02, 1.0).toDouble(),
                                  ),
                                  duration: HelmMotion.slow,
                                  curve: HelmMotion.ease,
                                  builder: (BuildContext c, double t, _) =>
                                      FractionallySizedBox(
                                    widthFactor: t,
                                    child: Container(color: barColor),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 92,
                          child: Text(
                            _money(m.total),
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: _kSlate700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
        if (_monthlyStats.isEmpty)
          _emptyChartCard(
            icon: Icons.trending_down,
            label: 'Aucune dépense approuvée sur la période.',
          ),
        const SizedBox(height: 16),
        // ── Répartition par catégorie (web L798-816) ──
        HelmCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(Icons.grid_on_outlined,
                      size: 15, color: _kChartIndigo),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Répartition par catégorie',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: _kSlate700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (catStats.isEmpty)
                Text(
                  'Les graphiques apparaîtront dès qu\u2019une dépense sera approuvée.',
                  style: TextStyle(fontSize: 11.5, color: _kSlate400),
                )
              else
                ...List<Widget>.generate(catStats.length, (int i) {
                  final ({String name, num value}) s = catStats[i];
                  final num sum = catStats.fold<num>(
                      0, (num acc, x) => acc + x.value);
                  final double pct =
                      sum > 0 ? (s.value / sum * 100).toDouble() : 0;
                  final Color color =
                      _kChartColors[i % _kChartColors.length];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 9),
                    child: Row(
                      children: <Widget>[
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            s.name,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 11.5, color: _kSlate700),
                          ),
                        ),
                        Text(
                          _money(s.value),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: _kSlate600,
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 38,
                          child: Text(
                            '${pct.round()}%',
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: color,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
        const SizedBox(height: 16),
        // ── Budget — synthèse par catégorie (web L862-886) ──
        if (_budgets.isNotEmpty)
          HelmCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(Icons.account_balance_wallet,
                        size: 15, color: _kChartIndigo),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Budget ${_yearLabel ?? ''} — Synthèse par catégorie',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: _kSlate700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                for (final _Budget b in _budgets)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 11),
                    child: Row(
                      children: <Widget>[
                        SizedBox(
                          width: 92,
                          child: Text(
                            b.categoryName,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: _kSlate700,
                            ),
                          ),
                        ),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(99),
                            child: Container(
                              height: 8,
                              color: _kSlate100,
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: TweenAnimationBuilder<double>(
                                  tween: Tween<double>(
                                    begin: 0,
                                    end: (b.percentUsed / 100)
                                        .clamp(0.0, 1.0)
                                        .toDouble(),
                                  ),
                                  duration: HelmMotion.slow,
                                  curve: HelmMotion.ease,
                                  builder: (BuildContext c, double t, _) =>
                                      FractionallySizedBox(
                                    widthFactor: t,
                                    child: Container(
                                      color: _budgetBarColor(b.percentUsed),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 110,
                          child: Text(
                            '${_money(b.spent)} / ${_money(b.allocatedAmount)}',
                            textAlign: TextAlign.right,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 9.5, color: _kSlate600),
                          ),
                        ),
                        const SizedBox(width: 6),
                        SizedBox(
                          width: 34,
                          child: Text(
                            '${b.percentUsed}%',
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: _budgetStatusColor(b.percentUsed),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  static Color _budgetBarColor(int pct) {
    if (pct >= 100) return _kRose600;
    if (pct >= 85) return Color(0xFFFB7185);
    if (pct >= 60) return _kAmber500;
    return _kEmerald500;
  }

  Widget _emptyChartCard({required IconData icon, required String label}) {
    return HelmCard(
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
      child: Column(
        children: <Widget>[
          Icon(icon, size: 38, color: _kSlate300),
          const SizedBox(height: 10),
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: _kSlate500),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Sous-onglet DÉPENSES (web L890-1096)
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildExpensesList() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildHeader(),
        const SizedBox(height: 14),
        if (_filtered.isEmpty)
          HelmCard(
            padding:
                const EdgeInsets.symmetric(vertical: 32, horizontal: 16),
            child: Column(
              children: <Widget>[
                Icon(Icons.trending_down, size: 44, color: _kSlate400),
                const SizedBox(height: 10),
                Text(
                  _search.isEmpty && _filterStatus.isEmpty
                      ? 'Aucune dépense enregistrée. Cliquez sur « Nouvelle dépense » pour commencer.'
                      : 'Aucune dépense ne correspond aux filtres.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: _kSlate500),
                ),
              ],
            ),
          )
        else ...<Widget>[
          ...List<Widget>.generate(_filtered.length, (int i) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: FadeSlideIn(
                delay: Duration(milliseconds: 30 * (i > 8 ? 8 : i)),
                child: _expenseCard(_filtered[i]),
              ),
            );
          }),
          // Ligne de totaux (web tfoot L1079-1091).
          HelmCard(
            padding: const EdgeInsets.symmetric(
                horizontal: 14, vertical: 12),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    'TOTAUX (${_filtered.length} dépense${_filtered.length > 1 ? 's' : ''})',
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: _kSlate600,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  _money(_totalOf(_filtered)),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: _kIndigo700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  num _totalOf(List<FinanceExpensesExpense> list) =>
      list.fold<num>(0, (num s, FinanceExpensesExpense e) => s + e.amount);

  // ── Barre de recherche + filtres + CTA « Nouvelle dépense » + exports ─────
  Widget _buildHeader() {
    return HelmCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        children: <Widget>[
          TextField(
            onChanged: (String v) => setState(() => _search = v),
            decoration: InputDecoration(
              hintText: 'Rechercher…',
              prefixIcon: const Icon(Icons.search, size: 20, color: _kSlate400),
              filled: true,
              fillColor: HelmPalette.cloud,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: HelmPalette.navySite.withValues(alpha: 0.15),
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: _kBlue600),
              ),
            ),
          ),
          const SizedBox(height: 10),
          // Filtre statut (web select L913-922).
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              _statusChip('', 'Tous les statuts'),
              _statusChip('PENDING', 'En attente'),
              _statusChip('APPROVED', 'Approuvées'),
              _statusChip('REJECTED', 'Rejetées'),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: GradientButton(
              label: 'Nouvelle dépense',
              icon: Icons.add,
              height: 44,
              onPressed: () => _openExpenseSheet(),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _filtered.isEmpty || _exporting
                      ? null
                      : _exportExcel,
                  icon: const Icon(Icons.grid_on_outlined,
                      size: 16, color: _kEmerald700),
                  label: const Text(
                    'Excel',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: _kEmerald700,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: _kEmerald50,
                    side: BorderSide(
                        color: _kEmerald600.withValues(alpha: 0.4)),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed:
                      _filtered.isEmpty || _exporting ? null : _exportPdf,
                  icon: const Icon(Icons.picture_as_pdf_outlined,
                      size: 16, color: Color(0xFFB91C1C)),
                  label: const Text(
                    'PDF',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFB91C1C),
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: const Color(0xFFFEF2F2),
                    side: const BorderSide(color: Color(0xFFFECACA)),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statusChip(String value, String label) {
    final bool active = _filterStatus == value;
    return GestureDetector(
      onTap: () => setState(() => _filterStatus = value),
      child: Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: active ? _kIndigo600 : Colors.white,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: active
                ? _kIndigo600
                : HelmPalette.navySite.withValues(alpha: 0.2),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: active ? Colors.white : _kSlate600,
          ),
        ),
      ),
    );
  }

  // ── Carte dépense (web row L986-1074 : icône rose, description, badge
  //    catégorie, date, montant, statut + actions Modifier/Approuver/Rejeter/
  //    Supprimer sur les PENDING) ──
  Widget _expenseCard(FinanceExpensesExpense exp) {
    final Color statusColor = _statusColor(exp.status);
    final String statusLabel = _statusLabel(exp.status);
    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: _kRose50,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.trending_down,
                    size: 20, color: _kRose600),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      exp.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13.5,
                        color: _kSlate900,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: <Widget>[
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: _kSlate100,
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            exp.category.toUpperCase(),
                            style: const TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                              color: _kSlate500,
                              letterSpacing: 1.2,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            _shortDate(
                                exp.expenseDate.isEmpty ? exp.date : exp.expenseDate),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              color: _kSlate400,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Text(
                    _money(exp.amount),
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w900,
                      color: _kSlate900,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: <Widget>[
                      if (exp.overBudget) ...<Widget>[
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: _kRose50,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                                color:
                                    _kRose600.withValues(alpha: 0.4)),
                          ),
                          child: Text(
                            'Dépassement',
                            style: TextStyle(
                              fontSize: 8.5,
                              fontWeight: FontWeight.w800,
                              color: _kRose700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                      ],
                      Text(
                        statusLabel,
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: statusColor,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          // ── Actions (web : Modifier / Approuver / Rejeter / Supprimer) ──
          if (exp.status == 'PENDING') ...<Widget>[
            const Divider(height: 16, color: _kSlate100),
            Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _kIndigo600,
                      side: const BorderSide(color: _kIndigo600),
                      // ⭐ 2026-12-12 — padding complet (h+v) : libellés jamais collés.
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 8),
                    ),
                    onPressed: () => _openExpenseSheet(editing: exp),
                    icon: const Icon(Icons.edit_outlined, size: 15),
                    label: const Text('Modifier',
                        style: TextStyle(
                            fontSize: 11, fontWeight: FontWeight.w700)),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _kEmerald600,
                      side: const BorderSide(color: _kEmerald600),
                      // ⭐ 2026-12-12 — padding complet (h+v) : libellés jamais collés.
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 8),
                    ),
                    onPressed: () => _approveExpense(exp),
                    icon: const Icon(Icons.check_circle_outline, size: 15),
                    label: const Text('Approuver',
                        style: TextStyle(
                            fontSize: 11, fontWeight: FontWeight.w700)),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _kAmber600,
                      side: const BorderSide(color: _kAmber600),
                      // ⭐ 2026-12-12 — padding complet (h+v) : libellés jamais collés.
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 8),
                    ),
                    onPressed: () => _rejectExpense(exp),
                    icon: const Icon(Icons.cancel_outlined, size: 15),
                    label: const Text('Rejeter',
                        style: TextStyle(
                            fontSize: 11, fontWeight: FontWeight.w700)),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _kRose600,
                      side: const BorderSide(color: _kRose600),
                      // ⭐ 2026-12-12 — padding complet (h+v) : libellés jamais collés.
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 8),
                    ),
                    onPressed: () => _deleteExpense(exp),
                    icon: const Icon(Icons.delete_outline, size: 15),
                    label: const Text('Supprimer',
                        style: TextStyle(
                            fontSize: 11, fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ),
          ] else ...<Widget>[
            const Divider(height: 16, color: _kSlate100),
            Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _kSlate600,
                      side: BorderSide(color: _kSlate300),
                      // ⭐ 2026-12-12 — padding complet (h+v) : libellés jamais collés.
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 8),
                    ),
                    onPressed: () => _openDetailSheet(exp),
                    icon: const Icon(Icons.visibility_outlined, size: 15),
                    label: const Text('Détails',
                        style: TextStyle(
                            fontSize: 11, fontWeight: FontWeight.w700)),
                  ),
                ),
                const SizedBox(width: 8),
                if (exp.requesterName.isNotEmpty)
                  Expanded(
                    child: Text(
                      'Demandé par ${exp.requesterName}',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 10.5, color: _kSlate500),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Sous-onglet BUDGET (web L1098-1248)
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildBudget() {
    final num totalAllocated = _budgets.fold<num>(
        0, (num s, _Budget b) => s + b.allocatedAmount);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        HelmCard(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: <Widget>[
              Align(
                alignment: Alignment.centerLeft,
                child: RichText(
                  text: TextSpan(
                    style: TextStyle(fontSize: 12.5, color: _kSlate600),
                    children: <InlineSpan>[
                      TextSpan(
                        text: '${_budgets.length}',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: _kSlate900,
                        ),
                      ),
                      TextSpan(
                        text: _budgets.length > 1
                            ? ' budgets configurés'
                            : ' budget configuré',
                      ),
                      const TextSpan(text: '  ·  Total alloué : '),
                      TextSpan(
                        text: _money(totalAllocated),
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: _kIndigo700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _budgets.isEmpty || _exporting
                          ? null
                          : _exportBudgetExcel,
                      icon: Icon(Icons.grid_on_outlined,
                          size: 16, color: _kEmerald700),
                      label: Text('Excel',
                          style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: _kEmerald700)),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: _kEmerald50,
                        side: BorderSide(
                            color: _kEmerald700.withValues(alpha: 0.4)),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _budgets.isEmpty || _exporting
                          ? null
                          : _exportBudgetPdf,
                      icon: Icon(Icons.picture_as_pdf_outlined,
                          size: 16, color: const Color(0xFFB91C1C)),
                      label: Text('PDF',
                          style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFFB91C1C))),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: const Color(0xFFFEF2F2),
                        side: const BorderSide(color: Color(0xFFFECACA)),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: GradientButton(
                      label: 'Définir un budget',
                      icon: Icons.add,
                      height: 40,
                      onPressed: () => _openBudgetSheet(),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        HelmCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // ⭐ 2026-12-12 — VRAI TABLEAU scrollable horizontalement
              //    (colonnes à largeur fixe, tout visible sans troncature).
                            ZoomableTable(  // ⭐ pinch-zoom
                child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: 842,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
              Container(
                color: _kSlate100,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: const Row(
                  children: <Widget>[
                    SizedBox(width: 150, child: _Head('Catégorie')),
                    SizedBox(
                        width: 118,
                        child: _Head('Budget alloué', right: true)),
                    SizedBox(
                        width: 118, child: _Head('Dépensé', right: true)),
                    SizedBox(
                        width: 118, child: _Head('Restant', right: true)),
                    SizedBox(width: 158, child: _Head('Utilisation')),
                    SizedBox(width: 92, child: _Head('Statut', center: true)),
                    SizedBox(width: 88, child: _Head('Actions', center: true)),
                  ],
                ),
              ),
              if (_budgets.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(
                      vertical: 44, horizontal: 16),
                  child: Column(
                    children: <Widget>[
                      Icon(Icons.account_balance_wallet,
                          size: 44, color: _kSlate300),
                      const SizedBox(height: 10),
                      Text(
                        'Aucun budget configuré. Cliquez sur « Définir un budget » pour commencer.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 12.5, color: _kSlate400),
                      ),
                    ],
                  ),
                )
              else
                for (int i = 0; i < _budgets.length; i++)
                  _budgetRow(_budgets[i], i == _budgets.length - 1),
              // Ligne TOTAL (web tfoot L1233-1243).
              if (_budgets.isNotEmpty)
                Container(
                  color: _kSlate100,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 10),
                  child: Row(
                    children: <Widget>[
                      const SizedBox(
                        width: 150,
                        child: Text(
                          'TOTAL',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: _kSlate900,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 118,
                        child: Text(
                          _money(totalAllocated),
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: _kIndigo700,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 118,
                        child: Text(
                          _money(_budgets.fold<num>(
                              0, (num s, _Budget b) => s + b.spent)),
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: _kSlate600,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 118,
                        child: Text(
                          _money(_budgets.fold<num>(
                              0, (num s, _Budget b) => s + b.remaining)),
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: _kEmerald700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 158),
                      const SizedBox(width: 92),
                      const SizedBox(width: 88),
                    ],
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
    );
  }

  Widget _budgetRow(_Budget b, bool last) {
    // ⭐ 2026-12-12 — ligne UNIQUE à largeurs fixes (alignée sur l'en-tête,
    //    scroll horizontal) : plus de textes coupés ni de colonnes collées.
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        border: last
            ? null
            : Border(bottom: BorderSide(color: _kSlate100, width: 1)),
      ),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 150,
            child: Row(
              children: <Widget>[
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: _kIndigo600,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    b.categoryName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: _kSlate900,
                    ),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 118,
            child: Text(
              _money(b.allocatedAmount),
              textAlign: TextAlign.right,
              maxLines: 1,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: _kSlate700,
              ),
            ),
          ),
          SizedBox(
            width: 118,
            child: Text(
              _money(b.spent),
              textAlign: TextAlign.right,
              maxLines: 1,
              style: TextStyle(fontSize: 11, color: _kSlate600),
            ),
          ),
          SizedBox(
            width: 118,
            child: Text(
              _money(b.remaining),
              textAlign: TextAlign.right,
              maxLines: 1,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: b.remaining < 0 ? _kRose600 : _kEmerald700,
              ),
            ),
          ),
          SizedBox(
            width: 158,
            child: Row(
                  children: <Widget>[
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: Container(
                          height: 7,
                          color: _kSlate100,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: TweenAnimationBuilder<double>(
                              tween: Tween<double>(
                                begin: 0,
                                end: (b.percentUsed / 100)
                                    .clamp(0.0, 1.0)
                                    .toDouble(),
                              ),
                              duration: HelmMotion.slow,
                              curve: HelmMotion.ease,
                              builder: (BuildContext c, double t, _) =>
                                  FractionallySizedBox(
                                widthFactor: t,
                                child: Container(
                                  color:
                                      _budgetBarColor(b.percentUsed),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 34,
                      child: Text(
                        '${b.percentUsed}%',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: _budgetStatusColor(b.percentUsed),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          SizedBox(
            width: 92,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: _budgetStatusColor(b.percentUsed)
                      .withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  _budgetStatusLabel(b.percentUsed),
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w800,
                    color: _budgetStatusColor(b.percentUsed),
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            width: 88,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                IconButton(
                  onPressed: () => _openBudgetSheet(editing: b),
                  icon: Icon(Icons.edit_outlined,
                      size: 16, color: _kIndigo600),
                  tooltip: 'Modifier le budget',
                  visualDensity: VisualDensity.compact,
                ),
                IconButton(
                  onPressed: () => _deleteBudget(b),
                  icon: Icon(Icons.delete_outline,
                      size: 16, color: _kRose600),
                  tooltip: 'Supprimer le budget',
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Sous-onglet CATÉGORIES (web L1250-1354)
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildCategories() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        HelmCard(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: <Widget>[
              Expanded(
                child: RichText(
                  text: TextSpan(
                    style: TextStyle(fontSize: 12.5, color: _kSlate600),
                    children: <InlineSpan>[
                      TextSpan(
                        text: '${_categories.length}',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: _kSlate900,
                        ),
                      ),
                      const TextSpan(text: ' catégorie(s) de dépenses'),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              GradientButton(
                label: 'Nouvelle catégorie',
                icon: Icons.add,
                height: 40,
                onPressed: () => _openCategorySheet(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        HelmCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // ⭐ 2026-12-12 — VRAI TABLEAU scrollable horizontalement :
              //    colonnes à largeur fixe, libellés complets sur UNE ligne
              //    (plus de « Compte OHA… » sur 2 lignes, plus de colonnes
              //    collées — miroir du <table> web).
                            ZoomableTable(  // ⭐ pinch-zoom
                child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: 812,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Container(
                        color: _kSlate100,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        child: const Row(
                          children: <Widget>[
                            SizedBox(width: 150, child: _Head('Nom')),
                            SizedBox(width: 72, child: _Head('Code')),
                            SizedBox(
                                width: 172,
                                child: _Head('Compte OHADA')),
                            SizedBox(width: 190, child: _Head('Description')),
                            SizedBox(
                                width: 92,
                                child: _Head('Statut', center: true)),
                            SizedBox(
                                width: 96,
                                child: _Head('Actions', center: true)),
                          ],
                        ),
                      ),
                      if (_categories.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              vertical: 44, horizontal: 16),
                          child: Column(
                            children: <Widget>[
                              Icon(Icons.grid_on_outlined,
                                  size: 44, color: _kSlate300),
                              const SizedBox(height: 10),
                              Text(
                                'Aucune catégorie. Cliquez sur « Nouvelle catégorie » pour commencer.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    fontSize: 12.5, color: _kSlate400),
                              ),
                            ],
                          ),
                        )
                      else
                        for (int i = 0; i < _categories.length; i++)
                          _categoryRow(
                              _categories[i], i == _categories.length - 1),
                    ],
                  ),
                ),
              ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _categoryRow(_ExpenseCategory cat, bool last) {
    // ⭐ 2026-12-12 — largeurs fixes alignées sur l'en-tête (scroll
    //    horizontal), libellés sur une seule ligne.
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        border: last
            ? null
            : Border(bottom: BorderSide(color: _kSlate100, width: 1)),
      ),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 150,
            child: Text(
              cat.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: _kSlate900,
              ),
            ),
          ),
          SizedBox(
            width: 72,
            child: Container(
              margin: const EdgeInsets.only(right: 8),
              padding:
                  const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: _kSlate100,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                cat.code.isEmpty ? '—' : cat.code,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 9.5, color: _kSlate600),
              ),
            ),
          ),
          SizedBox(
            width: 172,
            child: cat.compteOhada.isEmpty
                ? Text(
                    'Non mappé',
                    style: TextStyle(
                      fontSize: 9.5,
                      fontStyle: FontStyle.italic,
                      color: _kAmber700,
                    ),
                  )
                : Row(
                    children: <Widget>[
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: _kViolet100,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          cat.compteOhada,
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            color: _kViolet700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          cat.compteOhadaLib,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 9, color: _kSlate500),
                        ),
                      ),
                    ],
                  ),
          ),
          SizedBox(
            width: 190,
            child: Text(
              cat.description.isEmpty ? '—' : cat.description,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.5, color: _kSlate600),
            ),
          ),
          SizedBox(
            width: 92,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: cat.isActive ? _kEmerald100 : _kSlate100,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  cat.isActive ? 'Active' : 'Inactive',
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w800,
                    color: cat.isActive ? _kEmerald700 : _kSlate500,
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            width: 96,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                IconButton(
                  onPressed: () => _openCategorySheet(editing: cat),
                  icon: Icon(Icons.edit_outlined,
                      size: 16, color: _kIndigo600),
                  tooltip: 'Modifier',
                  visualDensity: VisualDensity.compact,
                ),
                IconButton(
                  onPressed: () => _deleteCategory(cat),
                  icon: Icon(Icons.delete_outline,
                      size: 16, color: _kRose600),
                  tooltip: 'Supprimer',
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Widgets internes — KPI, sous-onglets, en-tête de colonne
// ─────────────────────────────────────────────────────────────────────────────
class _SubTabBar extends StatelessWidget {
  const _SubTabBar({required this.active, required this.onSelect});

  final String active;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        border: Border(
          bottom: BorderSide(color: _kSlate200, width: 1),
        ),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: <Widget>[
          _chip('dashboard', 'Tableau de bord', Icons.trending_down),
          _chip('expenses', 'Dépenses', Icons.receipt_long_outlined),
          _chip('budget', 'Budget', Icons.account_balance_wallet),
          _chip('categories', 'Catégories', Icons.grid_on_outlined),
        ],
      ),
    );
  }

  Widget _chip(String id, String label, IconData icon) {
    final bool isActive = id == active;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: isActive ? _kIndigo600 : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: () => onSelect(id),
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isActive ? _kIndigo600 : Colors.transparent,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(icon,
                    size: 14,
                    color: isActive ? Colors.white : _kSlate600),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: isActive ? Colors.white : _kSlate600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Kpi extends StatelessWidget {
  const _Kpi({
    required this.icon,
    required this.iconBg,
    required this.iconFg,
    required this.label,
    required this.value,
    required this.sub,
  });

  final IconData icon;
  final Color iconBg;
  final Color iconFg;
  final String label;
  final String value;
  final String sub;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _kSlate200),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: iconBg,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 17, color: iconFg),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: const TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
              color: _kSlate500,
            ),
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w800,
                color: _kSlate900,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            sub,
            style: const TextStyle(fontSize: 9.5, color: _kSlate500),
          ),
        ],
      ),
    );
  }
}

class _Head extends StatelessWidget {
  const _Head(this.label, {this.right = false, this.center = false});

  final String label;
  final bool right;
  final bool center;

  @override
  Widget build(BuildContext context) {
    // ⭐ 2026-12-12 — UNE ligne obligatoire (plus de « Compte OHA… » sur
    //    deux lignes) ; le scroll horizontal porte l'espace nécessaire.
    return Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: right
          ? TextAlign.right
          : (center ? TextAlign.center : TextAlign.left),
      style: const TextStyle(
        fontSize: 9.5,
        fontWeight: FontWeight.w700,
        color: _kSlate600,
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Bottom sheet détail dépense (modal web L1562-1711)
// ═══════════════════════════════════════════════════════════════════════════
class _DetailSheet extends StatelessWidget {
  const _DetailSheet({
    required this.expense,
    required this.statusLabel,
    required this.statusColor,
    this.onApprove,
    this.onReject,
  });

  final FinanceExpensesExpense expense;
  final String statusLabel;
  final Color statusColor;
  final VoidCallback? onApprove;
  final VoidCallback? onReject;

  @override
  Widget build(BuildContext context) {
    final Color headerBg = expense.status == 'APPROVED'
        ? _kEmerald50
        : expense.status == 'PENDING'
            ? _kAmber50
            : _kRose50;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: headerBg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      expense.description,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: _kSlate900,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    statusLabel,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: statusColor,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: <Widget>[
                Expanded(
                  child: _InfoCell(
                    label: 'DATE',
                    value: expense.date.isEmpty
                        ? '—'
                        : expense.date.split('T').first,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _InfoCell(
                    label: 'MONTANT',
                    value: _money(expense.amount),
                    valueColor: _kIndigo700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Expanded(
                  child: _InfoCell(
                    label: 'DEMANDÉ PAR',
                    value: expense.requesterName.isEmpty
                        ? '—'
                        : expense.requesterName,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _InfoCell(
                    label: 'APPROUVÉ PAR',
                    value: expense.approverName.isEmpty
                        ? '—'
                        : expense.approverName,
                  ),
                ),
              ],
            ),
            if (expense.vendor.isNotEmpty || expense.invoiceRef.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  if (expense.vendor.isNotEmpty)
                    Expanded(
                      child: _InfoCell(
                          label: 'FOURNISSEUR', value: expense.vendor),
                    ),
                  if (expense.vendor.isNotEmpty && expense.invoiceRef.isNotEmpty)
                    const SizedBox(width: 8),
                  if (expense.invoiceRef.isNotEmpty)
                    Expanded(
                      child: _InfoCell(
                          label: 'RÉF. FACTURE', value: expense.invoiceRef),
                    ),
                ],
              ),
            ],
            if (expense.rejectReason.isNotEmpty) ...<Widget>[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _kRose50,
                  borderRadius: BorderRadius.circular(10),
                  border:
                      Border.all(color: _kRose600.withValues(alpha: 0.3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'MOTIF DU REJET',
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.4,
                        color: _kRose600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      expense.rejectReason,
                      style: TextStyle(fontSize: 12, color: _kSlate800),
                    ),
                  ],
                ),
              ),
            ],
            if (expense.overBudget) ...<Widget>[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _kRose50,
                  borderRadius: BorderRadius.circular(10),
                  border:
                      Border.all(color: _kRose600.withValues(alpha: 0.3)),
                ),
                child: Text(
                  'Dépassement de budget : cette dépense dépasse le budget alloué à sa catégorie. Seul le Promoteur peut l\u2019approuver.',
                  style: TextStyle(fontSize: 11, color: _kRose700),
                ),
              ),
            ],
            if (expense.status == 'PENDING' &&
                (onApprove != null || onReject != null)) ...<Widget>[
              const SizedBox(height: 14),
              Row(
                children: <Widget>[
                  if (onApprove != null)
                    Expanded(
                      child: GradientButton(
                        label: 'Approuver',
                        icon: Icons.check_circle_outline,
                        height: 44,
                        onPressed: onApprove,
                      ),
                    ),
                  if (onApprove != null && onReject != null)
                    const SizedBox(width: 10),
                  if (onReject != null)
                    Expanded(
                      child: OutlinedButton(
                        onPressed: onReject,
                        style: OutlinedButton.styleFrom(
                          padding:
                              const EdgeInsets.symmetric(vertical: 13),
                          side: const BorderSide(color: _kRose600),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Text('Rejeter',
                            style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: _kRose600)),
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () => Navigator.of(context).pop(),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  side: BorderSide(
                      color: HelmPalette.navySite.withValues(alpha: 0.25)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text('Fermer'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoCell extends StatelessWidget {
  const _InfoCell({required this.label, required this.value, this.valueColor});

  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: _kSlate100,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: const TextStyle(
              fontSize: 8.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.4,
              color: _kSlate500,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: valueColor ?? _kSlate800,
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Bottom sheet création / édition de dépense (modal web L1358-1559) —
// Catégorie (réelle, via GET /finance/expenses/categories), Date de dépense,
// Description, Montant, Fournisseur, Réf. facture.
// ═══════════════════════════════════════════════════════════════════════════
class _ExpenseSheet extends StatefulWidget {
  const _ExpenseSheet({
    required this.yearId,
    required this.categories,
    required this.editing,
    required this.onSubmit,
  });

  final String? yearId;
  final List<_ExpenseCategory> categories;
  final FinanceExpensesExpense? editing;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_ExpenseSheet> createState() => _ExpenseSheetState();
}

class _ExpenseSheetState extends State<_ExpenseSheet> {
  late final TextEditingController _description = TextEditingController(
      text: widget.editing?.description ?? '');
  late final TextEditingController _amount = TextEditingController(
      text: widget.editing == null
          ? ''
          : _numText(widget.editing!.amount));
  late final TextEditingController _vendor =
      TextEditingController(text: widget.editing?.vendor ?? '');
  late final TextEditingController _invoiceRef =
      TextEditingController(text: widget.editing?.invoiceRef ?? '');
  late String? _categoryId =
      widget.editing?.categoryId.isNotEmpty == true
          ? widget.editing!.categoryId
          : null;
  late DateTime? _date = _parseDate(
      widget.editing?.expenseDate ?? widget.editing?.date ?? '');
  bool _submitting = false;
  String? _fieldError;

  static DateTime? _parseDate(String raw) {
    final DateTime? d = DateTime.tryParse(raw);
    if (d == null) return null;
    return DateTime(d.year, d.month, d.day);
  }

  @override
  void dispose() {
    _description.dispose();
    _amount.dispose();
    _vendor.dispose();
    _invoiceRef.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final DateTime? picked = await showModalBottomSheet<DateTime>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _FrenchCalendar(initial: _date ?? DateTime.now()),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _submit() async {
    if (_categoryId == null ||
        _description.text.trim().isEmpty ||
        _amount.text.trim().isEmpty) {
      setState(() => _fieldError =
          'Catégorie, description et montant sont obligatoires.');
      return;
    }
    if (widget.yearId == null || widget.yearId!.isEmpty) {
      setState(() => _fieldError = 'Aucune année scolaire sélectionnée.');
      return;
    }
    setState(() {
      _submitting = true;
      _fieldError = null;
    });
    final String today = DateTime.now().toIso8601String().split('T').first;
    // Payload identique au web (L272-288) : academicYearId, categoryId,
    // description, amount, expenseDate?, vendor?, invoiceRef?.
    final Map<String, dynamic> payload = <String, dynamic>{
      'academicYearId': widget.yearId,
      'categoryId': _categoryId,
      'description': _description.text.trim(),
      'amount': double.tryParse(_amount.text.replaceAll(',', '.')) ?? 0,
      'expenseDate': _date == null
          ? today
          : '${_date!.year.toString().padLeft(4, '0')}-'
              '${_date!.month.toString().padLeft(2, '0')}-'
              '${_date!.day.toString().padLeft(2, '0')}',
    };
    if (_vendor.text.trim().isNotEmpty) {
      payload['vendor'] = _vendor.text.trim();
    }
    if (_invoiceRef.text.trim().isNotEmpty) {
      payload['invoiceRef'] = _invoiceRef.text.trim();
    }
    await widget.onSubmit(payload);
    if (mounted) setState(() => _submitting = false);
  }

  @override
  Widget build(BuildContext context) {
    final bool isEdit = widget.editing != null;
    return SafeArea(
      child: Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(Icons.trending_down,
                      size: 20, color: _kIndigo600),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          isEdit
                              ? 'Modifier la dépense'
                              : 'Nouvelle dépense',
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: _kSlate900,
                          ),
                        ),
                        if (!isEdit)
                          Text(
                            'La dépense sera enregistrée avec le statut « En attente » et devra être approuvée.',
                            style: TextStyle(
                                fontSize: 10.5, color: _kSlate500),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text('CATÉGORIE *', style: _kLabelStyle),
              const SizedBox(height: 6),
              if (widget.categories.isEmpty)
                Text(
                  'Aucune catégorie disponible — créez-en une dans l\u2019onglet Catégories.',
                  style: TextStyle(
                      fontSize: 11.5, color: _kAmber700),
                )
              else
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    for (final _ExpenseCategory c in widget.categories)
                      GestureDetector(
                        onTap: () => setState(() => _categoryId = c.id),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 7),
                          decoration: BoxDecoration(
                            color: _categoryId == c.id
                                ? _kIndigo600
                                : Colors.white,
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(
                              color: _categoryId == c.id
                                  ? _kIndigo600
                                  : _kSlate300,
                            ),
                          ),
                          child: Text(
                            c.name,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: _categoryId == c.id
                                  ? Colors.white
                                  : _kSlate600,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              const SizedBox(height: 12),
              Text('DATE DE DÉPENSE', style: _kLabelStyle),
              const SizedBox(height: 6),
              InkWell(
                onTap: _pickDate,
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  height: 46,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    border: Border.all(
                      color:
                          HelmPalette.navySite.withValues(alpha: 0.15),
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _date == null
                        ? 'Aujourd\u2019hui'
                        : _fmtDate(_date!),
                    style: TextStyle(
                        fontSize: 13,
                        color: _date == null ? _kSlate400 : _kSlate900),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text('DESCRIPTION *', style: _kLabelStyle),
              const SizedBox(height: 6),
              TextField(
                controller: _description,
                maxLines: 2,
                decoration: _kDecoration('Motif de la dépense…'),
              ),
              const SizedBox(height: 12),
              Text('MONTANT (FCFA) *', style: _kLabelStyle),
              const SizedBox(height: 6),
              TextField(
                controller: _amount,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: _kDecoration('ex : 50000'),
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('FOURNISSEUR', style: _kLabelStyle),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _vendor,
                          decoration: _kDecoration('Optionnel'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('RÉF. FACTURE', style: _kLabelStyle),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _invoiceRef,
                          decoration: _kDecoration('Optionnel'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (_fieldError != null) ...<Widget>[
                const SizedBox(height: 12),
                Text(
                  _fieldError!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: Color(0xFFDC2626),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _submitting
                          ? null
                          : () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        side: BorderSide(
                          color:
                              HelmPalette.navySite.withValues(alpha: 0.25),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text('Annuler'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: GradientButton(
                      label: isEdit
                          ? 'Enregistrer'
                          : 'Soumettre la dépense',
                      loading: _submitting,
                      onPressed: _submitting ? null : _submit,
                      height: 44,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Bottom sheet « Définir un budget » (modal web L1713-1764) — POST upsert :
// si un budget existe déjà pour la catégorie, il est mis à jour.
// ═══════════════════════════════════════════════════════════════════════════
class _BudgetSheet extends StatefulWidget {
  const _BudgetSheet({
    required this.categories,
    required this.editing,
    required this.onSubmit,
  });

  final List<_ExpenseCategory> categories;
  final _Budget? editing;
  final Future<void> Function(String categoryId, num allocatedAmount)
      onSubmit;

  @override
  State<_BudgetSheet> createState() => _BudgetSheetState();
}

class _BudgetSheetState extends State<_BudgetSheet> {
  late String? _categoryId = widget.editing?.categoryId;
  late final TextEditingController _amount = TextEditingController(
      text: widget.editing == null
          ? ''
          : _numText(widget.editing!.allocatedAmount));
  bool _submitting = false;
  String? _fieldError;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_categoryId == null || _amount.text.trim().isEmpty) {
      setState(() => _fieldError =
          'Catégorie et montant alloué sont obligatoires.');
      return;
    }
    setState(() {
      _submitting = true;
      _fieldError = null;
    });
    await widget.onSubmit(
      _categoryId!,
      double.tryParse(_amount.text.replaceAll(',', '.')) ?? 0,
    );
    if (mounted) setState(() => _submitting = false);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(Icons.account_balance_wallet,
                      size: 20, color: _kIndigo600),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          widget.editing == null
                              ? 'Définir un budget'
                              : 'Modifier le budget',
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: _kSlate900,
                          ),
                        ),
                        Text(
                          'Allouez un budget annuel pour une catégorie de dépenses.',
                          style: TextStyle(
                              fontSize: 10.5, color: _kSlate500),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text('CATÉGORIE *', style: _kLabelStyle),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  for (final _ExpenseCategory c in widget.categories)
                    GestureDetector(
                      onTap: () => setState(() => _categoryId = c.id),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 7),
                        decoration: BoxDecoration(
                          color: _categoryId == c.id
                              ? _kIndigo600
                              : Colors.white,
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: _categoryId == c.id
                                ? _kIndigo600
                                : _kSlate300,
                          ),
                        ),
                        child: Text(
                          c.name,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: _categoryId == c.id
                                ? Colors.white
                                : _kSlate600,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text('MONTANT ALLOUÉ (FCFA) *', style: _kLabelStyle),
              const SizedBox(height: 6),
              TextField(
                controller: _amount,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: _kDecoration('ex : 500000'),
              ),
              const SizedBox(height: 6),
              Text(
                'Si un budget existe déjà pour cette catégorie, il sera mis à jour.',
                style: TextStyle(fontSize: 10, color: _kSlate500),
              ),
              if (_fieldError != null) ...<Widget>[
                const SizedBox(height: 12),
                Text(
                  _fieldError!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: Color(0xFFDC2626),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _submitting
                          ? null
                          : () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        side: BorderSide(
                          color:
                              HelmPalette.navySite.withValues(alpha: 0.25),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text('Annuler'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: GradientButton(
                      label: 'Enregistrer le budget',
                      loading: _submitting,
                      onPressed: _submitting ? null : _submit,
                      height: 44,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Bottom sheet catégorie (création/modification — modal web L1766-1859) :
// Nom, Code, Description, Mapping comptable OHADA (N° compte + libellé).
// ═══════════════════════════════════════════════════════════════════════════
class _CategorySheet extends StatefulWidget {
  const _CategorySheet({required this.editing, required this.onSubmit});

  final _ExpenseCategory? editing;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_CategorySheet> createState() => _CategorySheetState();
}

class _CategorySheetState extends State<_CategorySheet> {
  late final TextEditingController _name =
      TextEditingController(text: widget.editing?.name ?? '');
  late final TextEditingController _code =
      TextEditingController(text: widget.editing?.code ?? '');
  late final TextEditingController _description =
      TextEditingController(text: widget.editing?.description ?? '');
  late final TextEditingController _compteOhada =
      TextEditingController(text: widget.editing?.compteOhada ?? '');
  late final TextEditingController _compteOhadaLib =
      TextEditingController(text: widget.editing?.compteOhadaLib ?? '');
  bool _submitting = false;
  String? _fieldError;

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    _description.dispose();
    _compteOhada.dispose();
    _compteOhadaLib.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_name.text.trim().isEmpty) {
      setState(() => _fieldError = 'Le nom est obligatoire.');
      return;
    }
    setState(() {
      _submitting = true;
      _fieldError = null;
    });
    final Map<String, dynamic> payload = <String, dynamic>{
      'name': _name.text.trim(),
      'description': _description.text.trim(),
      'code': _code.text.trim(),
      'compteOhada': _compteOhada.text.trim(),
      'compteOhadaLib': _compteOhadaLib.text.trim(),
    };
    await widget.onSubmit(payload);
    if (mounted) setState(() => _submitting = false);
  }

  @override
  Widget build(BuildContext context) {
    final bool isEdit = widget.editing != null;
    return SafeArea(
      child: Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(Icons.grid_on_outlined,
                      size: 20, color: _kIndigo600),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      isEdit
                          ? 'Modifier la catégorie'
                          : 'Nouvelle catégorie',
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: _kSlate900,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text('NOM *', style: _kLabelStyle),
              const SizedBox(height: 6),
              TextField(
                controller: _name,
                decoration:
                    _kDecoration('ex : Maintenance, Fournitures, Salaires…'),
              ),
              const SizedBox(height: 12),
              Text('CODE', style: _kLabelStyle),
              const SizedBox(height: 6),
              TextField(
                controller: _code,
                decoration:
                    _kDecoration('ex : MAINT, FOURN, SAL (optionnel)'),
              ),
              const SizedBox(height: 12),
              Text('DESCRIPTION', style: _kLabelStyle),
              const SizedBox(height: 6),
              TextField(
                controller: _description,
                maxLines: 2,
                decoration: _kDecoration('Description optionnelle'),
              ),
              const SizedBox(height: 16),
              Row(
                children: <Widget>[
                  Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: _kViolet100,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Icon(Icons.grid_on_outlined,
                        size: 13, color: _kViolet700),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'MAPPING COMPTABLE OHADA',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.4,
                        color: _kViolet700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Numéro de compte OHADA (classe 6) pour l\u2019export comptable FEC / OHADA. Laisser vide pour utiliser le compte par défaut « 607000 — Autres achats ».',
                style: TextStyle(fontSize: 10.5, color: _kSlate500),
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('N° COMPTE', style: _kLabelStyle),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _compteOhada,
                          decoration: _kDecoration('ex : 605000'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('LIBELLÉ COMPTE', style: _kLabelStyle),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _compteOhadaLib,
                          decoration:
                              _kDecoration('ex : Achats matériel pédagogique'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: _kViolet100,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'Comptes courants : 601 (fournitures), 605 (matériel pédag.), 613 (loyer), 614 (entretien), 615 (eau/élec), 621 (transport), 631 (frais financiers), 641 (salaires), 645 (charges sociales).',
                  style: TextStyle(fontSize: 9.5, color: _kViolet700),
                ),
              ),
              if (_fieldError != null) ...<Widget>[
                const SizedBox(height: 12),
                Text(
                  _fieldError!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: Color(0xFFDC2626),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _submitting
                          ? null
                          : () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        side: BorderSide(
                          color:
                              HelmPalette.navySite.withValues(alpha: 0.25),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text('Annuler'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: GradientButton(
                      label: isEdit ? 'Modifier' : 'Créer',
                      loading: _submitting,
                      onPressed: _submitting ? null : _submit,
                      height: 44,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Petit style de label partagé ────────────────────────────────────────────
const TextStyle _kLabelStyle = TextStyle(
  fontSize: 10.5,
  fontWeight: FontWeight.w700,
  letterSpacing: 0.5,
  color: _kSlate700,
);

InputDecoration _kDecoration(String hint) => InputDecoration(
      hintText: hint,
      filled: true,
      fillColor: Colors.white,
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(
          color: HelmPalette.navySite.withValues(alpha: 0.15),
        ),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: HelmPalette.navySite),
      ),
    );

// ── Format date court FR (sans dépendance de locale) ──────────────────────
String _fmtDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

// ── Numérique sans « .0 » traînant (préremplissage des sheets) ──────────
String _numText(num v) =>
    v == v.roundToDouble() ? v.toInt().toString() : '$v';

// ── Parsing numérique tolérant (copie exacte de finance_tab_aggregation.dart,
//    les symboles privés ne sont pas partageables entre fichiers) ───────────
num _num(dynamic v, [num def = 0]) {
  if (v is num) return v;
  if (v is String) {
    final num? parsed =
        num.tryParse(v.replaceAll(' ', '').replaceAll(',', '.'));
    if (parsed != null) return parsed;
  }
  return def;
}

// ═══════════════════════════════════════════════════════════════════════════
// Sélecteur de date FR (remplace <input type="date"> du web) — calendrier
// mensuel compact, libellés français, sans package supplémentaire.
// ═══════════════════════════════════════════════════════════════════════════
class _FrenchCalendar extends StatefulWidget {
  const _FrenchCalendar({required this.initial});

  final DateTime initial;

  @override
  State<_FrenchCalendar> createState() => _FrenchCalendarState();
}

class _FrenchCalendarState extends State<_FrenchCalendar> {
  late DateTime _month =
      DateTime(widget.initial.year, widget.initial.month, 1);
  late int _selectedDay = widget.initial.day;

  static const List<String> _months = <String>[
    'janvier', 'février', 'mars', 'avril', 'mai', 'juin',
    'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre',
  ];

  void _shift(int months) {
    setState(() {
      _month = DateTime(_month.year, _month.month + months, 1);
    });
  }

  @override
  Widget build(BuildContext context) {
    final int firstWeekday = _month.weekday - 1; // lundi = 0
    final int daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                IconButton(
                  onPressed: () => _shift(-1),
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: Center(
                    child: Text(
                      '${_months[_month.month - 1]} ${_month.year}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                        color: _kSlate900,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => _shift(1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: <Widget>[
                for (final String d
                    in const <String>['L', 'M', 'M', 'J', 'V', 'S', 'D'])
                  Expanded(
                    child: Center(
                      child: Text(
                        d,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: _kSlate500,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            GridView.count(
              crossAxisCount: 7,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              childAspectRatio: 1.15,
              children: <Widget>[
                for (int i = 0; i < firstWeekday; i++) const SizedBox(),
                for (int day = 1; day <= daysInMonth; day++)
                  Center(
                    child: InkWell(
                      onTap: () => setState(() => _selectedDay = day),
                      borderRadius: BorderRadius.circular(99),
                      child: Container(
                        width: 34,
                        height: 34,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _selectedDay == day
                              ? HelmPalette.navySite
                              : Colors.transparent,
                        ),
                        child: Text(
                          '$day',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: _selectedDay == day
                                ? Colors.white
                                : _kSlate900,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text('Annuler'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: GradientButton(
                    label: 'OK',
                    height: 44,
                    onPressed: () => Navigator.of(context)
                        .pop(DateTime(_month.year, _month.month, _selectedDay)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
