// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Dépenses » — module Finances & Économat (mobile natif Flutter).
// Réplique 1:1 de `ExpensesManagement.tsx` (web) :
//   • Liste des dépenses        → GET  /finance/expenses-v2?academicYearId=…
//   • Nouvel engagement         → POST /finance/expenses-v2
// Les routes BFF web `/api/finance/*` sont des proxy purs vers NestJS :
// le mobile appelle le NestJS direct (préfixe `/api` déjà porté par la base Dio).
// Écart noté : le bouton « filtre » du web était purement décoratif (aucun
// handler) → non répliqué ; la recherche web (input sans handler) est ici
// fonctionnelle en filtrage local.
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
import 'finance_excel_exports.dart';
import 'finance_pdf_exports.dart';

// ── Formatage monétaire (identique au web : formatCurrency + « F CFA ») ────
final NumberFormat _nf = NumberFormat.decimalPattern('fr');
String _money(num? v) => '${_nf.format(v ?? 0)} F CFA';

// Couleurs Tailwind du web, recopiées à l'identique.
const Color _kRose50 = Color(0xFFFFF1F2);
const Color _kRose600 = Color(0xFFE11D48);
const Color _kEmerald600 = Color(0xFF059669);
const Color _kEmerald700 = Color(0xFF047857);
const Color _kEmerald50 = Color(0xFFECFDF5);
const Color _kBlue600 = HelmPalette.navy600;
const Color _kAmber600 = Color(0xFFD97706);
const Color _kSlate100 = Color(0xFFF1F5F9);
const Color _kSlate400 = Color(0xFF94A3B8);
const Color _kSlate500 = Color(0xFF64748B);
const Color _kSlate900 = Color(0xFF0F172A);
const Color _kBlue500 = Color(0xFF3B82F6);
const Color _kEmerald500 = Color(0xFF10B981);
const Color _kAmber500 = Color(0xFFF59E0B);

// Libellés FR des catégories (mêmes options que le <Select> web).
const List<({String value, String label})> _kCategories =
    <({String value, String label})>[
  (value: 'FOURNITURES', label: 'Fournitures'),
  (value: 'MAINTENANCE', label: 'Maintenance'),
  (value: 'ENERGIE', label: 'Énergie / Eau'),
  (value: 'PERSONNEL', label: 'Personnel'),
];

String _categoryLabel(String raw) {
  for (final ({String value, String label}) c in _kCategories) {
    if (c.value == raw) return c.label;
  }
  return raw;
}

// ═══════════════════════════════════════════════════════════════════════════
// Modèle — dépense (expenses-v2)
// ═══════════════════════════════════════════════════════════════════════════
class FinanceExpensesExpense {
  const FinanceExpensesExpense({
    required this.id,
    required this.description,
    required this.amount,
    required this.category,
    required this.date,
    required this.status,
  });

  final String id;
  final String description;
  final double amount;
  final String category;
  final String date;
  final String status;

  factory FinanceExpensesExpense.fromJson(Map<String, dynamic> json) {
    return FinanceExpensesExpense(
      id: '${json['id'] ?? ''}',
      description: '${json['description'] ?? '—'}',
      amount: _toDouble(json['amount']),
      category: '${json['category'] ?? json['categoryName'] ?? '—'}',
      date: '${json['date'] ?? json['expenseDate'] ?? ''}',
      status: '${json['status'] ?? ''}',
    );
  }

  static double _toDouble(dynamic v) {
    if (v is num) return v.toDouble();
    return double.tryParse('${v ?? ''}') ?? 0;
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Repository privé — mêmes helpers que `students_repository.dart`
// (échec silencieux en lecture, erreur explicite en écriture).
// ═══════════════════════════════════════════════════════════════════════════
class _Repo {
  _Repo(this._dio);

  final Dio _dio;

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
  String? _yearId;
  List<FinanceExpensesExpense> _expenses = const <FinanceExpensesExpense>[];
  String _search = '';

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
    final List<FinanceExpensesExpense>? list = await _repo.expenses(yearId);
    if (!mounted) return;
    setState(() {
      _yearId = yearId;
      _expenses = list ?? const <FinanceExpensesExpense>[];
      _loading = false;
      _error = list == null;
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

  List<FinanceExpensesExpense> get _filtered {
    final String q = _search.trim().toLowerCase();
    if (q.isEmpty) return _expenses;
    return _expenses
        .where((FinanceExpensesExpense e) =>
            e.description.toLowerCase().contains(q) ||
            e.category.toLowerCase().contains(q))
        .toList();
  }

  // ── Actions dépense (parité web page /app/finance/expenses) ──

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
            style: FilledButton.styleFrom(
                backgroundColor: _kEmerald600),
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

  Future<void> _openCreationSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _CreationSheet(
        yearId: _yearId,
        onSubmit: (Map<String, dynamic> payload) async {
          try {
            await _repo.create(payload);
            if (mounted) {
              Navigator.of(context).pop();
              _toast('Dépense enregistrée.');
              _load();
            }
          } on ApiException catch (e) {
            if (mounted) _toast(e.message, error: true);
          } catch (_) {
            if (mounted) _toast('Erreur lors de la création', error: true);
          }
        },
      ),
    );
  }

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
            _buildHeader(),
            const SizedBox(height: 16),
            if (_loading) ...<Widget>[
              const ShimmerBox(width: double.infinity, height: 92, radius: 16),
              const SizedBox(height: 12),
              const ShimmerBox(width: double.infinity, height: 92, radius: 16),
              const SizedBox(height: 12),
              const ShimmerBox(width: double.infinity, height: 92, radius: 16),
            ] else if (_error) ...<Widget>[
              ErrorPanel(
                message: 'Impossible de charger les dépenses.',
                onRetry: _load,
              ),
            ] else if (_filtered.isEmpty) ...<Widget>[
              const HelmCard(
                padding:
                    EdgeInsets.symmetric(vertical: 32, horizontal: 16),
                child: Column(
                  children: <Widget>[
                    Icon(Icons.trending_down, size: 44, color: _kSlate400),
                    SizedBox(height: 10),
                    Text(
                      'Aucune dépense trouvée.',
                      style: TextStyle(fontSize: 13.5, color: _kSlate500),
                    ),
                  ],
                ),
              ),
            ] else ...<Widget>[
              ...List<Widget>.generate(_filtered.length, (int i) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: FadeSlideIn(
                    delay: Duration(milliseconds: 30 * (i > 8 ? 8 : i)),
                    child: _expenseCard(_filtered[i]),
                  ),
                );
              }),
            ],
            const SizedBox(height: 4),
            _buildBudgetCard(),
          ],
        ),
      ),
    );
  }

  // ── Barre de recherche + CTA « Nouvel Engagement » (comme le web) ────────
  Widget _buildHeader() {
    return HelmCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        children: <Widget>[
          TextField(
            onChanged: (String v) => setState(() => _search = v),
            decoration: InputDecoration(
              hintText: 'Rechercher une dépense...',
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
          SizedBox(
            width: double.infinity,
            child: Material(
              color: _kSlate900,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                onTap: _openCreationSheet,
                borderRadius: BorderRadius.circular(12),
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Icon(Icons.add, size: 18, color: Colors.white),
                      SizedBox(width: 8),
                      Text(
                        'Nouvel Engagement',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _expenses.isEmpty ? null : _exportExcel,
                  icon: const Icon(Icons.grid_on_outlined,
                      size: 16, color: _kEmerald700),
                  label: const Text(
                    'Exporter Excel',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: _kEmerald700,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: _kEmerald50,
                    side: BorderSide(color: _kEmerald600.withValues(alpha: 0.4)),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _expenses.isEmpty ? null : _exportPdf,
                  icon: const Icon(Icons.picture_as_pdf_outlined,
                      size: 16, color: Color(0xFFB91C1C)),
                  label: const Text(
                    'Exporter PDF',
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

  // ── Export Excel natif (miroir exportExpensesToExcel web) ────────────────
  Future<void> _exportExcel() async {
    await ExportService.runWithLoader(
        context, 'Génération du classeur Excel…', 'Fichier partagé.',
        () async {
      return FinanceExcelExports.expenses(
        rows: _expenses
            .map((FinanceExpensesExpense e) => (
                  date: _shortDate(e.date),
                  categorie: e.category,
                  description: e.description,
                  amount: e.amount,
                  status: e.status,
                ))
            .toList(),
      );
    });
  }

  // ── Export PDF natif (miroir exportExpensesToPdf web) ─────────────────────
  Future<void> _exportPdf() async {
    await ExportService.runWithLoader(
        context, 'Génération du PDF…', 'Fichier partagé.', () async {
      return FinancePdfExports.expenses(
        rows: _expenses
            .map((FinanceExpensesExpense e) => (
                  date: _shortDate(e.date),
                  categorie: e.category,
                  description: e.description,
                  amount: e.amount,
                  status: e.status,
                ))
            .toList(),
      );
    });
  }

  static String _shortDate(String iso) {
    final DateTime? d = DateTime.tryParse(iso);
    if (d == null) return iso.isEmpty ? '—' : iso;
    return '${d.day.toString().padLeft(2, '0')}/'
        '${d.month.toString().padLeft(2, '0')}/${d.year}';
  }

  // ── Carte dépense (web : icône rose, description, badge catégorie, date,
  //    montant + statut Payé / Approuvé / En attente) ──────────────────────
  Widget _expenseCard(FinanceExpensesExpense exp) {
    final Color statusColor;
    final IconData statusIcon;
    final String statusLabel;
    if (exp.status == 'PAID') {
      statusColor = _kEmerald600;
      statusIcon = Icons.check_circle_outline;
      statusLabel = 'Payé';
    } else if (exp.status == 'APPROVED') {
      statusColor = _kEmerald600;
      statusIcon = Icons.check;
      statusLabel = 'Approuvé';
    } else if (exp.status == 'REJECTED') {
      statusColor = _kRose600;
      statusIcon = Icons.cancel_outlined;
      statusLabel = 'Rejeté';
    } else {
      statusColor = _kAmber600;
      statusIcon = Icons.error_outline;
      statusLabel = 'En attente';
    }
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
                child: const Icon(Icons.trending_down, size: 20, color: _kRose600),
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
                            _categoryLabel(exp.category).toUpperCase(),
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
                            exp.date,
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
                      Icon(statusIcon, size: 11, color: statusColor),
                      const SizedBox(width: 3),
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
          // ── Actions (web : icônes Approuver / Rejeter / Supprimer sur les
          //    dépenses PENDING — détails sur toutes) ──
          if (exp.status == 'PENDING') ...<Widget>[
            const Divider(height: 16, color: _kSlate100),
            Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _kEmerald600,
                      side: const BorderSide(color: _kEmerald600),
                      padding: const EdgeInsets.symmetric(vertical: 6),
                    ),
                    onPressed: () => _approveExpense(exp),
                    icon: const Icon(Icons.check_circle_outline, size: 15),
                    label: const Text('Approuver',
                        style: TextStyle(
                            fontSize: 11, fontWeight: FontWeight.w700)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _kAmber600,
                      side: const BorderSide(color: _kAmber600),
                      padding: const EdgeInsets.symmetric(vertical: 6),
                    ),
                    onPressed: () => _rejectExpense(exp),
                    icon: const Icon(Icons.cancel_outlined, size: 15),
                    label: const Text('Rejeter',
                        style: TextStyle(
                            fontSize: 11, fontWeight: FontWeight.w700)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _kRose600,
                      side: const BorderSide(color: _kRose600),
                      padding: const EdgeInsets.symmetric(vertical: 6),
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
          ],
        ],
      ),
    );
  }

  // ── Carte « Répartition Budgétaire » — le web affichait des pourcentages
  //    codés en dur (65/20/15, données fictives) ; ici la répartition est
  //    calculée sur les dépenses réellement chargées, même habillage sombre.
  Widget _buildBudgetCard() {
    final Map<String, double> totals = <String, double>{};
    for (final FinanceExpensesExpense e in _expenses) {
      totals[e.category] = (totals[e.category] ?? 0) + e.amount;
    }
    final List<MapEntry<String, double>> entries = totals.entries.toList()
      ..sort((MapEntry<String, double> a, MapEntry<String, double> b) =>
          b.value.compareTo(a.value));
    final double sum = entries.fold<double>(
        0, (double s, MapEntry<String, double> e) => s + e.value);
    const List<Color> barColors = <Color>[_kBlue500, _kEmerald500, _kAmber500];

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _kSlate900,
        borderRadius: BorderRadius.circular(24),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Row(
            children: <Widget>[
              Icon(Icons.trending_down, size: 16, color: _kRose600),
              SizedBox(width: 8),
              Text(
                'Répartition Budgétaire',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                  fontSize: 13.5,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (sum <= 0)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'Aucune dépense enregistrée sur la période.',
                style: TextStyle(fontSize: 12, color: _kSlate400),
              ),
            )
          else
            ...List<Widget>.generate(
              entries.length > 3 ? 3 : entries.length,
              (int i) {
                final MapEntry<String, double> e = entries[i];
                final double pct = (e.value / sum) * 100;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              '${_categoryLabel(e.key)} · ${_money(e.value)}',
                              style: const TextStyle(
                                  fontSize: 11, color: _kSlate400),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${pct.toStringAsFixed(0)}%',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: Container(
                          height: 6,
                          color: Colors.white.withValues(alpha: 0.10),
                          child: TweenAnimationBuilder<double>(
                            tween: Tween<double>(begin: 0, end: pct / 100),
                            duration: HelmMotion.slow,
                            curve: HelmMotion.ease,
                            builder: (BuildContext c, double t, _) =>
                                FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: t,
                              child: Container(
                                decoration: BoxDecoration(
                                  color: barColors[i % barColors.length],
                                  borderRadius: BorderRadius.circular(99),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Bottom sheet de création — « Nouvel engagement de dépense »
// (modal web > 3 champs → bottom sheet radius 20, Scrollable)
// ═══════════════════════════════════════════════════════════════════════════
class _CreationSheet extends StatefulWidget {
  const _CreationSheet({required this.yearId, required this.onSubmit});

  final String? yearId;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_CreationSheet> createState() => _CreationSheetState();
}

class _CreationSheetState extends State<_CreationSheet> {
  final TextEditingController _description = TextEditingController();
  final TextEditingController _amount = TextEditingController();
  DateTime? _date;
  String _category = 'FOURNITURES';
  bool _submitting = false;
  String? _fieldError;

  @override
  void dispose() {
    _description.dispose();
    _amount.dispose();
    super.dispose();
  }

  InputDecoration _decoration(String hint) => InputDecoration(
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

  Future<void> _pickDate() async {
    final DateTime? picked = await showModalBottomSheet<DateTime>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _FrenchCalendar(initial: _date ?? DateTime.now()),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _submit() async {
    // Validations identiques au web.
    if (_description.text.trim().isEmpty || _amount.text.trim().isEmpty) {
      setState(() => _fieldError = 'Veuillez remplir les champs obligatoires.');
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
    await widget.onSubmit(<String, dynamic>{
      'description': _description.text.trim(),
      'amount': double.tryParse(_amount.text.replaceAll(',', '.')) ?? 0,
      'category': _category,
      'date': _date?.toIso8601String().split('T').first ?? today,
      'academicYearId': widget.yearId,
    });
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
                  const Expanded(
                    child: Text(
                      'Nouvel engagement de dépense',
                      style: TextStyle(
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
              const SizedBox(height: 6),
              const Text('Description', style: _kLabelStyle),
              const SizedBox(height: 6),
              TextField(
                controller: _description,
                decoration: _decoration('Description de la dépense'),
              ),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text('Montant (XOF)', style: _kLabelStyle),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _amount,
                          keyboardType:
                              const TextInputType.numberWithOptions(decimal: true),
                          decoration: _decoration('0'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text('Date', style: _kLabelStyle),
                        const SizedBox(height: 6),
                        InkWell(
                          onTap: _pickDate,
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            height: 48,
                            padding:
                                const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: HelmPalette.navySite
                                    .withValues(alpha: 0.15),
                              ),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            alignment: Alignment.centerLeft,
                            child: Text(
                              _date == null ? 'Choisir' : _fmtDate(_date!),
                              style: TextStyle(
                                fontSize: 13,
                                color:
                                    _date == null ? _kSlate400 : _kSlate900,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Text('Catégorie', style: _kLabelStyle),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final ({String value, String label}) c in _kCategories)
                    GestureDetector(
                      onTap: () => setState(() => _category = c.value),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: _category == c.value
                              ? HelmPalette.navySite
                              : Colors.white,
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: _category == c.value
                                ? HelmPalette.navySite
                                : HelmPalette.navySite.withValues(alpha: 0.15),
                          ),
                        ),
                        child: Text(
                          c.label,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: _category == c.value
                                ? Colors.white
                                : _kSlate500,
                          ),
                        ),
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
              const SizedBox(height: 18),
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
                      label: 'Enregistrer',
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
  fontSize: 12.5,
  fontWeight: FontWeight.w600,
  color: _kSlate900,
);

// ── Format date court FR (sans dépendance de locale) ──────────────────────
String _fmtDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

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
  late DateTime _month = DateTime(widget.initial.year, widget.initial.month, 1);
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
