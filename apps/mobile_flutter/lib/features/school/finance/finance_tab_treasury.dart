// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Clôture & Trésorerie » — miroir de la page LIVE web
// `apps/web-app/src/app/app/finance/treasury/page.tsx`.
// L'ancienne réplique visait `BankTreasury.tsx` (composant web MORT).
//
// 2 sous-onglets (web L280-302) : « Tableau de bord » | « Clôture journalière ».
//
// Endpoints réels utilisés par le web LIVE (vérifiés côté NestJS) :
//   • GET   /finance/daily-closures?academicYearId=&from=&to=
//           (finance-daily-closure.controller.ts L18 — le BFF
//            /api/finance/treasury/daily-closures y proxifie)
//   • GET   /finance/daily-closures/preview?academicYearId=&date=  (L34)
//   • POST  /finance/daily-closures { academicYearId, date, physicalAmount?,
//           validate: true }                                        (L45)
//   • PATCH /finance/daily-closures/:id/validate                    (L64)
//     (le front web envoie POST au BFF qui convertit en PATCH NestJS — le
//      mobile appelle le NestJS direct en PATCH.)
//   • GET /finance/treasury/statistics existe (treasury-prisma.controller L72)
//     mais la page LIVE ne l'appelle PAS : les KPIs sont calculés côté client
//     depuis la liste des clôtures (web L102-110) — miroir respecté.
//
// Écart noté : le web bloque création/validation hors ligne
// (networkDetectionService) — le mobile tente l'appel et affiche l'erreur
// réseau renvoyée par Dio.
// ═══════════════════════════════════════════════════════════════════════════
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../../../shared/widgets/zoomable_table.dart';
import 'finance_excel_exports.dart';
import 'finance_pdf_exports.dart';

final NumberFormat _nf = NumberFormat.decimalPattern('fr');
String _money(num? v) => '${_nf.format(v ?? 0)} F CFA';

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

// ── Couleurs Tailwind de la page web recopiées ──────────────────────────────
const Color _kIndigo600 = Color(0xFF4F46E5);
const Color _kIndigo50 = Color(0xFFEEF2FF);
const Color _kIndigo700 = Color(0xFF4338CA);
const Color _kEmerald100 = Color(0xFFD1FAE5);
const Color _kEmerald700 = Color(0xFF047857);
const Color _kEmerald50 = Color(0xFFECFDF5);
const Color _kRose100 = Color(0xFFFFE4E6);
const Color _kRose600 = Color(0xFFE11D48);
const Color _kRose700 = Color(0xFFBE123C);
const Color _kRose50 = Color(0xFFFFF1F2);
const Color _kAmber100 = Color(0xFFFEF3C7);
const Color _kAmber700 = Color(0xFFB45309);
const Color _kAmber50 = Color(0xFFFFFBEB);
const Color _kRed500 = Color(0xFFEF4444);
const Color _kSlate50 = Color(0xFFF8FAFC);
const Color _kSlate100 = Color(0xFFF1F5F9);
const Color _kSlate200 = Color(0xFFE2E8F0);
const Color _kSlate300 = Color(0xFFCBD5E1);
const Color _kSlate400 = Color(0xFF94A3B8);
const Color _kSlate500 = Color(0xFF64748B);
const Color _kSlate600 = Color(0xFF475569);
const Color _kSlate700 = Color(0xFF334155);
const Color _kSlate800 = Color(0xFF1E293B);
const Color _kSlate900 = Color(0xFF0F172A);

// ═══════════════════════════════════════════════════════════════════════════
// Modèle — clôture journalière (réponse GET /finance/daily-closures,
// modèle Prisma financeDailyClosure + include validator)
// ═══════════════════════════════════════════════════════════════════════════
class _Closure {
  final String id;
  final String date;
  final num totalIncome;
  final num totalExpense;
  final num netBalance;
  final String closureType; // AUTO | MANUAL
  final num? physicalAmount;
  final num? discrepancy;
  final bool anomalyDetected;
  final String anomalyNote;
  final String validatedById;
  final String validatedAt;
  final String validatorName;

  const _Closure({
    required this.id,
    required this.date,
    required this.totalIncome,
    required this.totalExpense,
    required this.netBalance,
    required this.closureType,
    required this.physicalAmount,
    required this.discrepancy,
    required this.anomalyDetected,
    required this.anomalyNote,
    required this.validatedById,
    required this.validatedAt,
    required this.validatorName,
  });

  bool get isValidated => validatedById.isNotEmpty;

  factory _Closure.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> validator =
        json['validator'] is Map<String, dynamic>
            ? json['validator'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final String vFirst = '${validator['firstName'] ?? ''}';
    final String vLast = '${validator['lastName'] ?? ''}';
    return _Closure(
      id: '${json['id'] ?? ''}',
      date: '${json['date'] ?? ''}',
      totalIncome: _num(json['totalIncome']),
      totalExpense: _num(json['totalExpense']),
      netBalance: _num(json['netBalance']),
      closureType: '${json['closureType'] ?? 'MANUAL'}',
      physicalAmount: json['physicalAmount'] == null
          ? null
          : _num(json['physicalAmount']),
      discrepancy:
          json['discrepancy'] == null ? null : _num(json['discrepancy']),
      anomalyDetected: json['anomalyDetected'] == true,
      anomalyNote: '${json['anomalyNote'] ?? ''}',
      validatedById: '${json['validatedById'] ?? ''}',
      validatedAt: '${json['validatedAt'] ?? ''}',
      validatorName: '$vFirst $vLast'.trim(),
    );
  }
}

/// Ligne du preview de rapprochement par caisse (service computeDay).
class _PreviewRegister {
  final String cashRegisterId;
  final String code;
  final String name;
  final num income;
  final num expense;
  final num net;

  const _PreviewRegister({
    required this.cashRegisterId,
    required this.code,
    required this.name,
    required this.income,
    required this.expense,
    required this.net,
  });

  factory _PreviewRegister.fromJson(Map<String, dynamic> json) =>
      _PreviewRegister(
        cashRegisterId: '${json['cashRegisterId'] ?? ''}',
        code: '${json['code'] ?? ''}',
        name: '${json['name'] ?? ''}',
        income: _num(json['income']),
        expense: _num(json['expense']),
        net: _num(json['net']),
      );
}

class _Preview {
  final num totalIncome;
  final num totalExpense;
  final num netBalance;
  final List<_PreviewRegister> byRegister;

  const _Preview({
    required this.totalIncome,
    required this.totalExpense,
    required this.netBalance,
    required this.byRegister,
  });

  factory _Preview.fromJson(Map<String, dynamic> json) {
    final dynamic regs = json['byRegister'];
    return _Preview(
      totalIncome: _num(json['totalIncome']),
      totalExpense: _num(json['totalExpense']),
      netBalance: _num(json['netBalance']),
      byRegister: regs is List
          ? regs
              .whereType<Map<String, dynamic>>()
              .map(_PreviewRegister.fromJson)
              .toList()
          : const <_PreviewRegister>[],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Repository privé — endpoints NestJS directs (mêmes chemins relatifs que les
// autres finance_tab_*.dart)
// ═══════════════════════════════════════════════════════════════════════════
class _Repo {
  _Repo(this._dio);

  final Dio _dio;

  /// GET /finance/daily-closures?academicYearId=&from=&to=
  Future<List<_Closure>?> closures(String academicYearId,
      {String? from, String? to}) async {
    final dynamic data = await _getRaw(
      '/finance/daily-closures',
      query: <String, dynamic>{
        'academicYearId': academicYearId,
        'from': from,
        'to': to,
      },
    );
    if (data == null) return null;
    final List<dynamic> list = data is List
        ? data
        : (data is Map
            ? data['data'] as List<dynamic>? ?? const <dynamic>[]
            : const <dynamic>[]);
    return list
        .whereType<Map<String, dynamic>>()
        .map(_Closure.fromJson)
        .toList();
  }

  /// GET /finance/daily-closures/preview?academicYearId=&date=
  Future<_Preview?> preview(String academicYearId, String date) async {
    final Map<String, dynamic>? data = await _get(
      '/finance/daily-closures/preview',
      query: <String, dynamic>{'academicYearId': academicYearId, 'date': date},
    );
    return data == null ? null : _Preview.fromJson(data);
  }

  /// POST /finance/daily-closures — { academicYearId, date, physicalAmount?,
  /// validate: true } (le web valide directement à la création).
  Future<void> create(Map<String, dynamic> payload) async {
    try {
      await _dio.post<dynamic>('/finance/daily-closures', data: payload);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  /// PATCH /finance/daily-closures/:id/validate — le web passe par le BFF
  /// (POST → PATCH NestJS).
  Future<void> validate(String id) async {
    try {
      await _dio.patch<dynamic>('/finance/daily-closures/$id/validate');
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  /// Année académique active de secours.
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
class FinanceTreasuryTab extends ConsumerStatefulWidget {
  const FinanceTreasuryTab({super.key});

  @override
  ConsumerState<FinanceTreasuryTab> createState() => _FinanceTreasuryTabState();
}

class _FinanceTreasuryTabState extends ConsumerState<FinanceTreasuryTab> {
  late final _Repo _repo = _Repo(ref.read(apiClientProvider).dio);

  bool _loading = true;
  bool _error = false;
  String? _yearId;
  String _subTab = 'dashboard'; // dashboard | cloture (web L54)
  List<_Closure> _closures = const <_Closure>[];
  String? _validatingId;
  String? _filterFrom;
  String? _filterTo;
  bool _exporting = false;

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
    String? yearId = ref.read(authControllerProvider).tenant?.academicYearId;
    if (yearId == null || yearId.isEmpty) {
      yearId = await _repo.currentYearId();
    }
    if (yearId == null || yearId.isEmpty) {
      // Comme le web : sans année scolaire, la liste reste vide.
      if (!mounted) return;
      setState(() {
        _yearId = yearId;
        _closures = const <_Closure>[];
        _loading = false;
      });
      return;
    }
    final List<_Closure>? list = await _repo.closures(
      yearId,
      from: _filterFrom,
      to: _filterTo,
    );
    if (!mounted) return;
    setState(() {
      _yearId = yearId;
      _closures = list ?? const <_Closure>[];
      _loading = false;
      _error = list == null;
    });
  }

  // ── KPIs (web useMemo L102-110) ──
  num get _totalIncome =>
      _closures.fold<num>(0, (num s, _Closure c) => s + c.totalIncome);
  num get _totalExpense =>
      _closures.fold<num>(0, (num s, _Closure c) => s + c.totalExpense);
  num get _totalNet =>
      _closures.fold<num>(0, (num s, _Closure c) => s + c.netBalance);
  int get _anomalies =>
      _closures.where((_Closure c) => c.anomalyDetected).length;
  int get _autoCount =>
      _closures.where((_Closure c) => c.closureType == 'AUTO').length;
  int get _unvalidated =>
      _closures.where((_Closure c) => !c.isValidated).length;

  void _toast(String title, {String? detail, bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          detail == null || detail.isEmpty ? title : '$title — $detail',
        ),
        backgroundColor: error ? const Color(0xFFDC2626) : HelmPalette.navySite,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  Future<void> _validate(_Closure c) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Valider la clôture',
          style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: _kSlate900),
        ),
        content: Text(
          'La clôture du ${_shortDate(c.date)} sera validée définitivement.',
          style: const TextStyle(fontSize: 12.5),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _kEmerald700),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Valider'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _validatingId = c.id);
    try {
      await _repo.validate(c.id);
      if (!mounted) return;
      _toast('Clôture validée',
          detail: 'La clôture du ${_shortDate(c.date)} a été validée.');
      _load();
    } on ApiException catch (e) {
      if (mounted) _toast('Erreur', detail: e.message, error: true);
    } catch (_) {
      if (mounted) _toast('Erreur', detail: 'Impossible de valider la clôture', error: true);
    } finally {
      if (mounted) setState(() => _validatingId = null);
    }
  }

  /// Bouton « Clôturer la journée » (web L386) → modal de rapprochement caisse
  /// (preview + montant physique → POST validate:true, web L122-142).
  Future<void> _openClosureSheet() async {
    final String today = _dateIso(DateTime.now());
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _ClosureSheet(
        yearId: _yearId,
        initialDate: today,
        loadPreview: (String date) async {
          final String? yearId = _yearId;
          if (yearId == null || yearId.isEmpty) return null;
          return _repo.preview(yearId, date);
        },
        onSubmit: (Map<String, dynamic> payload) async {
          try {
            await _repo.create(payload);
            if (mounted) {
              Navigator.of(context).pop();
              _toast('Clôture validée',
                  detail:
                      'La journée du ${_shortDate('${payload['date']}')} a été clôturée.');
              _load();
            }
          } on ApiException catch (e) {
            if (mounted) _toast('Erreur clôture', detail: e.message, error: true);
          } catch (_) {
            if (mounted) {
              _toast('Erreur clôture',
                  detail: 'Impossible de clôturer la journée', error: true);
            }
          }
        },
      ),
    );
  }

  /// Détail en modal (web L598-674 : œil du tableau).
  Future<void> _openDetailSheet(_Closure c) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _DetailSheet(
        closure: c,
        onValidate: c.isValidated
            ? null
            : () {
                Navigator.of(context).pop();
                _validate(c);
              },
      ),
    );
  }

  // ── Exports Excel + PDF (web handleExportExcel L155 / handleExportPdf L194) ─
  String? get _yearLabel =>
      ref.read(authControllerProvider).tenant?.academicYearName;

  Future<void> _exportExcel() async {
    setState(() => _exporting = true);
    await ExportService.runWithLoader(
        context, 'Génération du classeur Excel…', 'Enregistré dans Téléchargements.',
        () async {
      return FinanceExcelExports.treasuryDailyClosures(
        rows: _rowsForExport(),
        yearLabel: _yearLabel,
      );
    });
    if (mounted) setState(() => _exporting = false);
  }

  Future<void> _exportPdf() async {
    setState(() => _exporting = true);
    await ExportService.runWithLoader(
        context, 'Génération du PDF…', 'Enregistré dans Téléchargements.', () async {
      return FinancePdfExports.treasuryDailyClosures(
        rows: _rowsForExport(),
        yearLabel: _yearLabel,
      );
    });
    if (mounted) setState(() => _exporting = false);
  }

  List<({String date, String type, num income, num expense, num solde,
      String physique, String ecart, String anomalie, String statut,
      String validateur})> _rowsForExport() {
    return _closures
        .map((_Closure c) => (
              date: _shortDate(c.date),
              type: c.closureType == 'AUTO' ? 'Auto' : 'Manuel',
              income: c.totalIncome,
              expense: c.totalExpense,
              solde: c.netBalance,
              physique: c.physicalAmount == null
                  ? '—'
                  : _money(c.physicalAmount),
              ecart: c.discrepancy == null
                  ? '—'
                  : _money(c.discrepancy),
              anomalie: c.anomalyDetected ? 'Oui' : 'Non',
              statut: c.isValidated ? 'Validée' : 'En attente',
              validateur: c.validatorName.isEmpty ? '—' : c.validatorName,
            ))
        .toList();
  }

  Future<void> _pickFilterDate({required bool isFrom}) async {
    final DateTime? picked = await showModalBottomSheet<DateTime>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _FrenchCalendar(
        initial: DateTime.tryParse(isFrom ? (_filterFrom ?? '') : (_filterTo ?? '')) ??
            DateTime.now(),
      ),
    );
    if (picked != null) {
      setState(() {
        if (isFrom) {
          _filterFrom = _dateIso(picked);
        } else {
          _filterTo = _dateIso(picked);
        }
      });
      _load();
    }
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
            // ── Sous-onglets (web L283-302) ──
            _SubTabBar(
              active: _subTab,
              onSelect: (String id) => setState(() => _subTab = id),
            ),
            const SizedBox(height: 14),
            if (_loading) ...<Widget>[
              const ShimmerBox(width: double.infinity, height: 84, radius: 14),
              const SizedBox(height: 10),
              const ShimmerBox(width: double.infinity, height: 84, radius: 14),
              const SizedBox(height: 10),
              const ShimmerBox(width: double.infinity, height: 220, radius: 14),
            ] else if (_error) ...<Widget>[
              ErrorPanel(
                message: 'Impossible de charger les clôtures.',
                onRetry: _load,
              ),
            ] else if (_subTab == 'dashboard') ...<Widget>[
              _buildDashboard(),
            ] else ...<Widget>[
              _buildCloture(),
            ],
          ],
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Sous-onglet TABLEAU DE BORD (web L304-361)
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildDashboard() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: _Kpi(
                label: 'TOTAL ENCAISSÉ',
                value: _money(_totalIncome),
                sub: '${_closures.length} clôture(s)',
                icon: Icons.trending_up,
                iconBg: _kEmerald100,
                iconFg: _kEmerald700,
                valueColor: _kEmerald700,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _Kpi(
                label: 'TOTAL DÉPENSÉ',
                value: _money(_totalExpense),
                sub: '$_anomalies anomalie(s)',
                icon: Icons.trending_down,
                iconBg: _kRose100,
                iconFg: _kRose600,
                valueColor: _kRose700,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: _Kpi(
                label: 'SOLDE CUMULÉ',
                value: _money(_totalNet),
                sub: 'Trésorerie globale',
                icon: Icons.account_balance_wallet,
                iconBg: _kIndigo50,
                iconFg: _kIndigo600,
                valueColor: _totalNet >= 0 ? _kIndigo700 : _kRose700,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _Kpi(
                label: 'NON VALIDÉES',
                value: '${_unvalidated}',
                sub: '$_autoCount auto / ${_closures.length - _autoCount} manuel',
                icon: Icons.lock_outline,
                iconBg: _kAmber100,
                iconFg: _kAmber700,
                valueColor: _kAmber700,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _EvolutionChartCard(closures: _closures),
      ],
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Sous-onglet CLÔTURE JOURNALIÈRE (web L363-497)
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildCloture() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // ── Filtre période (web L368-378) ──
        HelmCard(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: _DateField(
                      label: _filterFrom == null
                          ? 'Du'
                          : _shortDate(_filterFrom!),
                      onTap: () => _pickFilterDate(isFrom: true),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text('→',
                        style: TextStyle(
                            fontSize: 13, color: _kSlate400)),
                  ),
                  Expanded(
                    child: _DateField(
                      label:
                          _filterTo == null ? 'Au' : _shortDate(_filterTo!),
                      onTap: () => _pickFilterDate(isFrom: false),
                    ),
                  ),
                  if (_filterFrom != null || _filterTo != null) ...<Widget>[
                    const SizedBox(width: 8),
                    IconButton(
                      onPressed: () {
                        setState(() {
                          _filterFrom = null;
                          _filterTo = null;
                        });
                        _load();
                      },
                      icon: Icon(Icons.close, size: 18, color: _kSlate500),
                      tooltip: 'Effacer la période',
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _closures.isEmpty || _exporting
                          ? null
                          : _exportExcel,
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
                      onPressed:
                          _closures.isEmpty || _exporting ? null : _exportPdf,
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
                      label: 'Clôturer la journée',
                      icon: Icons.lock_outline,
                      height: 40,
                      onPressed: _openClosureSheet,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        // ── Tableau des clôtures ──
        HelmCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // ⭐ 2026-12-12 — VRAI TABLEAU scrollable horizontalement :
              //    plus de colonnes comprimées/débordantes (retour promoteur
              //    « le tableau est fixe, les éléments débordent, tout est
              //    collé ») — largeurs minimales garanties, tout sur UNE
              //    ligne, miroir du <table> web.
                            ZoomableTable(  // ⭐ pinch-zoom
                child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: 880,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
              Container(
                color: _kSlate50,
                padding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 8),
                child: Row(
                  children: <Widget>[
                    const SizedBox(width: 92, child: _Head('Date')),
                    const SizedBox(width: 86, child: _Head('Type')),
                    const SizedBox(
                        width: 136,
                        child: _Head('Encaissements', right: true)),
                    const SizedBox(
                        width: 136,
                        child: _Head('Dépenses', right: true)),
                    const SizedBox(
                        width: 136, child: _Head('Solde', right: true)),
                    SizedBox(width: 112, child: _Head('Statut', center: true)),
                    SizedBox(width: 152, child: _Head('Actions', center: true)),
                  ],
                ),
              ),
              if (_closures.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(
                      vertical: 44, horizontal: 16),
                  child: Column(
                    children: <Widget>[
                      Icon(Icons.lock_outline,
                          size: 44, color: _kSlate300),
                      const SizedBox(height: 10),
                      Text(
                        'Aucune clôture. Cliquez sur « Clôturer la journée » pour commencer.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 12.5, color: _kSlate400),
                      ),
                    ],
                  ),
                )
              else
                for (int i = 0; i < _closures.length; i++)
                  _closureRow(_closures[i], i == _closures.length - 1),
              // Ligne TOTAUX (web tfoot L483-493).
              if (_closures.isNotEmpty)
                Container(
                  color: _kSlate50,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 10),
                  child: Row(
                    children: <Widget>[
                      const SizedBox(
                        width: 178,
                        child: Text(
                          'TOTAUX',
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: _kSlate700,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 136,
                        child: Text(
                          _money(_totalIncome),
                          textAlign: TextAlign.right,
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: _kEmerald700,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 136,
                        child: Text(
                          _money(_totalExpense),
                          textAlign: TextAlign.right,
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: _kRose700,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 136,
                        child: Text(
                          _money(_totalNet),
                          textAlign: TextAlign.right,
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color:
                                _totalNet >= 0 ? _kIndigo700 : _kRose700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 112),
                      const SizedBox(width: 152),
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

  Widget _closureRow(_Closure c, bool last) {
    return InkWell(
      onTap: () => _openDetailSheet(c),
      child: Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          border: last
              ? null
              : Border(bottom: BorderSide(color: _kSlate100, width: 1)),
        ),
        // ⭐ 2026-12-12 — UNE seule ligne à largeurs fixes (scroll
        //    horizontal), montants jamais coupés.
        child: Row(
              children: <Widget>[
                SizedBox(
                  width: 92,
                  child: Text(
                    _shortDate(c.date),
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: _kSlate700,
                    ),
                  ),
                ),
                SizedBox(width: 86, child: _typeBadge(c)),
                SizedBox(
                  width: 136,
                  child: Text(
                    _money(c.totalIncome),
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: _kEmerald700,
                    ),
                  ),
                ),
                SizedBox(
                  width: 136,
                  child: Text(
                    _money(c.totalExpense),
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: _kRose700,
                    ),
                  ),
                ),
                SizedBox(
                  width: 136,
                  child: Text(
                    _money(c.netBalance),
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: c.netBalance >= 0 ? _kIndigo700 : _kRose700,
                    ),
                  ),
                ),
                SizedBox(width: 112, child: Center(child: _statusBadge(c))),
                SizedBox(
                  width: 152,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      IconButton(
                        onPressed: () => _openDetailSheet(c),
                        icon: Icon(Icons.visibility_outlined,
                            size: 17, color: _kSlate500),
                        tooltip: 'Voir détails',
                        visualDensity: VisualDensity.compact,
                      ),
                      if (!c.isValidated)
                        IconButton(
                          onPressed: _validatingId == c.id
                              ? null
                              : () => _validate(c),
                          icon: Icon(Icons.check_circle_outline,
                              size: 17, color: _kEmerald700),
                          tooltip: 'Valider',
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                ),
              ],
        ),
      ),
    );
  }

  Widget _typeBadge(_Closure c) {
    if (c.closureType == 'AUTO') {
      final bool anomaly = c.anomalyDetected;
      return Align(
        alignment: Alignment.centerLeft,
        child: Container(
          padding:
              const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: anomaly ? _kRose50 : _kAmber50,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(
              color: anomaly
                  ? _kRose600.withValues(alpha: 0.3)
                  : _kAmber700.withValues(alpha: 0.3),
            ),
          ),
          child: Text(
            anomaly ? 'Auto ⚠' : 'Auto',
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
              color: anomaly ? _kRose700 : _kAmber700,
            ),
          ),
        ),
      );
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: _kEmerald50,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: _kEmerald700.withValues(alpha: 0.3)),
        ),
        child: Text(
          'Manuel',
          style: TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
            color: _kEmerald700,
          ),
        ),
      ),
    );
  }

  Widget _statusBadge(_Closure c) {
    if (c.isValidated) {
      return Container(
        padding:
            const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: _kEmerald50,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: _kEmerald700.withValues(alpha: 0.35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.check_circle_outline,
                size: 10, color: _kEmerald700),
            const SizedBox(width: 4),
            Text(
              'Validée',
              style: TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
                color: _kEmerald700,
              ),
            ),
          ],
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: _kAmber50,
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: _kAmber700.withValues(alpha: 0.35)),
      ),
      child: Text(
        'En attente',
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          color: _kAmber700,
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Widgets internes
// ─────────────────────────────────────────────────────────────────────────────
class _SubTabBar extends StatelessWidget {
  const _SubTabBar({required this.active, required this.onSelect});

  final String active;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: _kSlate200, width: 1),
        ),
      ),
      // ⭐ 2026-12-12 — Wrap au lieu de Row : jamais de débordement sur
      //    petits écrans (« Clôture journalière » reste sur UNE ligne).
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: <Widget>[
          _chip(
            id: 'dashboard',
            label: 'Tableau de bord',
            icon: Icons.insert_chart_outlined,
          ),
          _chip(
            id: 'cloture',
            label: 'Clôture journalière',
            icon: Icons.lock_outline,
          ),
        ],
      ),
    );
  }

  Widget _chip({
    required String id,
    required String label,
    required IconData icon,
  }) {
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
                const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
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
                    size: 15,
                    color: isActive ? Colors.white : _kSlate600),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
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
    required this.label,
    required this.value,
    required this.sub,
    required this.icon,
    required this.iconBg,
    required this.iconFg,
    required this.valueColor,
  });

  final String label;
  final String value;
  final String sub;
  final IconData icon;
  final Color iconBg;
  final Color iconFg;
  final Color valueColor;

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
            style: TextStyle(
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
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w800,
                color: valueColor,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            sub,
            style: TextStyle(fontSize: 9.5, color: _kSlate500),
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
    // ⭐ 2026-12-12 — UNE ligne obligatoire (scroll horizontal porte
    //    l'espace nécessaire).
    return Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: right
          ? TextAlign.right
          : (center ? TextAlign.center : TextAlign.left),
      style: TextStyle(
        fontSize: 9.5,
        fontWeight: FontWeight.w700,
        color: _kSlate600,
      ),
    );
  }
}

class _DateField extends StatelessWidget {
  const _DateField({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: _kSlate50,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _kSlate200),
        ),
        child: Row(
          children: <Widget>[
            Icon(Icons.calendar_today, size: 13, color: _kSlate500),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: _kSlate600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Graphique « Évolution des clôtures (30 derniers jours) » (web L343-359) ──
class _EvolutionChartCard extends StatelessWidget {
  const _EvolutionChartCard({required this.closures});

  final List<_Closure> closures;

  @override
  Widget build(BuildContext context) {
    // Web : closures.slice(0, 30).reverse().
    final List<_Closure> last30 =
        closures.take(30).toList().reversed.toList();
    if (last30.isEmpty) return const SizedBox.shrink();
    num maxV = 1;
    for (final _Closure c in last30) {
      if (c.totalIncome > maxV) maxV = c.totalIncome;
      if (c.totalExpense > maxV) maxV = c.totalExpense;
    }
    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'Évolution des clôtures (30 derniers jours)',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: _kSlate700,
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 180,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: last30.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (BuildContext ctx, int i) {
                final _Closure c = last30[i];
                return Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: <Widget>[
                    SizedBox(
                      height: 130,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: <Widget>[
                          _bar(c.totalIncome / maxV, _kEmerald700),
                          const SizedBox(width: 3),
                          _bar(c.totalExpense / maxV, _kRed500),
                        ],
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      _dayMonth(c.date),
                      style: TextStyle(fontSize: 8, color: _kSlate400),
                    ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              _legend(_kEmerald700, 'Encaissements'),
              const SizedBox(width: 16),
              _legend(_kRed500, 'Dépenses'),
            ],
          ),
        ],
      ),
    );
  }

  static Widget _bar(num ratio, Color color) {
    final double t = ratio <= 0 ? 0 : (ratio > 1 ? 1 : ratio.toDouble());
    return SizedBox(
      width: 8,
      height: 130,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: FractionallySizedBox(
          heightFactor: t < 0.02 ? 0.02 : t,
          child: Container(
            decoration: BoxDecoration(
              color: color,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(3)),
            ),
          ),
        ),
      ),
    );
  }

  static Widget _legend(Color color, String label) {
    return Row(
      children: <Widget>[
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 5),
        Text(label, style: TextStyle(fontSize: 10.5, color: _kSlate600)),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bottom sheet « Clôture journalière » (modal web L501-596) — date, preview de
// rapprochement (totaux + par caisse), montant physique, avertissement
// verrouillage, bouton « Valider clôture ».
// ─────────────────────────────────────────────────────────────────────────────
class _ClosureSheet extends StatefulWidget {
  const _ClosureSheet({
    required this.yearId,
    required this.initialDate,
    required this.loadPreview,
    required this.onSubmit,
  });

  final String? yearId;
  final String initialDate;
  final Future<_Preview?> Function(String date) loadPreview;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_ClosureSheet> createState() => _ClosureSheetState();
}

class _ClosureSheetState extends State<_ClosureSheet> {
  late DateTime _date =
      DateTime.tryParse(widget.initialDate) ?? DateTime.now();
  final TextEditingController _physical = TextEditingController();
  _Preview? _preview;
  bool _previewLoading = true;
  bool _submitting = false;
  String? _fieldError;

  @override
  void initState() {
    super.initState();
    _loadPreview();
  }

  @override
  void dispose() {
    _physical.dispose();
    super.dispose();
  }

  Future<void> _loadPreview() async {
    setState(() => _previewLoading = true);
    final _Preview? p = await widget.loadPreview(_dateIso(_date));
    if (!mounted) return;
    setState(() {
      _preview = p;
      _previewLoading = false;
    });
  }

  Future<void> _pickDate() async {
    final DateTime? picked = await showModalBottomSheet<DateTime>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _FrenchCalendar(initial: _date),
    );
    if (picked != null) {
      setState(() => _date = picked);
      _loadPreview();
    }
  }

  Future<void> _submit() async {
    if (widget.yearId == null || widget.yearId!.isEmpty) {
      setState(() => _fieldError = 'Aucune année scolaire sélectionnée.');
      return;
    }
    setState(() {
      _submitting = true;
      _fieldError = null;
    });
    final String physical = _physical.text.trim().replaceAll(' ', '');
    final double? physicalAmount =
        physical.isEmpty ? null : double.tryParse(physical.replaceAll(',', '.'));
    // Payload identique au web (CreateDailyClosureDto NestJS : academicYearId,
    // date, physicalAmount?, validate?).
    final Map<String, dynamic> payload = <String, dynamic>{
      'date': _dateIso(_date),
      'validate': true,
    };
    if (widget.yearId != null && widget.yearId!.isNotEmpty) {
      payload['academicYearId'] = widget.yearId;
    }
    if (physicalAmount != null) {
      payload['physicalAmount'] = physicalAmount;
    }
    await widget.onSubmit(payload);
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
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: <Color>[_kIndigo600, Color(0xFF1D4ED8)],
                      ),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child:
                        const Icon(Icons.lock_outline, size: 18, color: Colors.white),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Clôture journalière',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: _kSlate900,
                          ),
                        ),
                        Text(
                          'Les encaissements et dépenses du jour sont calculés automatiquement.',
                          style:
                              TextStyle(fontSize: 10.5, color: _kSlate500),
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
              const SizedBox(height: 14),
              Text('DATE', style: _kLabelStyle),
              const SizedBox(height: 6),
              InkWell(
                onTap: _pickDate,
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  height: 46,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: HelmPalette.navySite.withValues(alpha: 0.15),
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _dateIso(_date),
                    style: TextStyle(fontSize: 13, color: _kSlate800),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              // ── Rapprochement de la journée (preview, web L520-570) ──
              if (_previewLoading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.4),
                    ),
                  ),
                )
              else if (_preview != null) ...<Widget>[
                Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: _kSlate200),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Container(
                        color: _kSlate50,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                        child: Text(
                          'RAPPROCHEMENT DE LA JOURNÉE',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.5,
                            color: _kSlate700,
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: _PreviewCell(
                                    label: 'ENCAISSÉ',
                                    value: _money(_preview!.totalIncome),
                                    bg: _kEmerald50,
                                    fg: _kEmerald700,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: _PreviewCell(
                                    label: 'DÉPENSÉ',
                                    value: _money(_preview!.totalExpense),
                                    bg: _kRose50,
                                    fg: _kRose700,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: _PreviewCell(
                                    label: 'SOLDE',
                                    value: _money(_preview!.netBalance),
                                    bg: _preview!.netBalance >= 0
                                        ? _kIndigo50
                                        : _kRose50,
                                    fg: _preview!.netBalance >= 0
                                        ? _kIndigo700
                                        : _kRose700,
                                  ),
                                ),
                              ],
                            ),
                            if (_preview!.byRegister.isNotEmpty) ...<Widget>[
                              const SizedBox(height: 12),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  'PAR CAISSE',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.5,
                                    color: _kSlate500,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              for (final _PreviewRegister r
                                  in _preview!.byRegister)
                                Container(
                                  margin:
                                      const EdgeInsets.only(bottom: 5),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 7),
                                  decoration: BoxDecoration(
                                    color: _kSlate50,
                                    borderRadius:
                                        BorderRadius.circular(8),
                                  ),
                                  child: Row(
                                    children: <Widget>[
                                      Container(
                                        padding:
                                            const EdgeInsets.symmetric(
                                                horizontal: 6,
                                                vertical: 2),
                                        decoration: BoxDecoration(
                                          color: _kIndigo50,
                                          borderRadius:
                                              BorderRadius.circular(5),
                                        ),
                                        child: Text(
                                          r.code,
                                          style: TextStyle(
                                            fontSize: 9,
                                            fontWeight: FontWeight.w800,
                                            color: _kIndigo700,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 7),
                                      Expanded(
                                        child: Text(
                                          r.name,
                                          overflow:
                                              TextOverflow.ellipsis,
                                          style: TextStyle(
                                              fontSize: 11.5,
                                              color: _kSlate700),
                                        ),
                                      ),
                                      Text(
                                        '+${_money(r.income)}',
                                        style: TextStyle(
                                            fontSize: 9.5,
                                            color: _kEmerald700),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        '-${_money(r.expense)}',
                                        style: TextStyle(
                                            fontSize: 9.5,
                                            color: _kRose600),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        _money(r.net),
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w800,
                                          color: r.net >= 0
                                              ? _kSlate700
                                              : _kRose700,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Text('MONTANT PHYSIQUE CAISSE (FCFA)', style: _kLabelStyle),
              const SizedBox(height: 6),
              TextField(
                controller: _physical,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: _kDecoration('Pour rapprochement (optionnel)'),
              ),
              const SizedBox(height: 6),
              Text(
                'Saisissez le montant compté physiquement. L\u2019écart avec le solde théorique sera calculé automatiquement.',
                style: TextStyle(fontSize: 10, color: _kSlate500),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _kAmber50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: _kAmber700.withValues(alpha: 0.3)),
                ),
                child: Text(
                  'Verrouillage : après validation, les transactions de cette journée ne pourront plus être modifiées.',
                  style: TextStyle(fontSize: 11, color: Color(0xFF92400E)),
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
                      label: 'Valider clôture',
                      icon: Icons.lock_outline,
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

class _PreviewCell extends StatelessWidget {
  const _PreviewCell({
    required this.label,
    required this.value,
    required this.bg,
    required this.fg,
  });

  final String label;
  final String value;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: <Widget>[
          Text(
            label,
            style: TextStyle(
              fontSize: 8.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.4,
              color: fg,
            ),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bottom sheet détail d'une clôture (modal web L598-674)
// ─────────────────────────────────────────────────────────────────────────────
class _DetailSheet extends StatelessWidget {
  const _DetailSheet({required this.closure, this.onValidate});

  final _Closure closure;
  final VoidCallback? onValidate;

  @override
  Widget build(BuildContext context) {
    final bool hasDiscrepancy = closure.discrepancy != null &&
        closure.discrepancy!.abs() > 0.01;
    final Color headerBg = closure.anomalyDetected
        ? _kRose50
        : closure.closureType == 'AUTO'
            ? _kAmber50
            : _kEmerald50;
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
                  const Icon(Icons.lock_outline,
                      size: 18, color: _kSlate900),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Clôture du ${_shortDate(closure.date)}',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: _kSlate900,
                          ),
                        ),
                        Text(
                          closure.closureType == 'AUTO'
                              ? 'Clôture automatique · ${closure.isValidated ? 'Validée' : 'En attente de validation'}'
                              : 'Clôture manuelle · ${closure.isValidated ? 'Validée' : 'En attente de validation'}',
                          style: TextStyle(
                              fontSize: 10.5, color: _kSlate500),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: <Widget>[
                Expanded(
                  child: _PreviewCell(
                    label: 'ENCAISSÉ',
                    value: _money(closure.totalIncome),
                    bg: _kEmerald50,
                    fg: _kEmerald700,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _PreviewCell(
                    label: 'DÉPENSÉ',
                    value: _money(closure.totalExpense),
                    bg: _kRose50,
                    fg: _kRose700,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _PreviewCell(
                    label: 'SOLDE',
                    value: _money(closure.netBalance),
                    bg:
                        closure.netBalance >= 0 ? _kIndigo50 : _kRose50,
                    fg: closure.netBalance >= 0
                        ? _kIndigo700
                        : _kRose700,
                  ),
                ),
              ],
            ),
            if (closure.physicalAmount != null) ...<Widget>[
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _PreviewCell(
                      label: 'MONTANT PHYSIQUE',
                      value: _money(closure.physicalAmount),
                      bg: _kSlate50,
                      fg: _kSlate800,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _PreviewCell(
                      label: 'ÉCART',
                      value: closure.discrepancy == null
                          ? '—'
                          : _money(closure.discrepancy),
                      bg: hasDiscrepancy ? _kRose50 : _kEmerald50,
                      fg: hasDiscrepancy ? _kRose700 : _kEmerald700,
                    ),
                  ),
                ],
              ),
            ],
            if (closure.anomalyDetected &&
                closure.anomalyNote.isNotEmpty) ...<Widget>[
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
                      'ANOMALIE DÉTECTÉE',
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.4,
                        color: _kRose600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      closure.anomalyNote,
                      style: TextStyle(fontSize: 12, color: _kSlate800),
                    ),
                  ],
                ),
              ),
            ],
            if (closure.isValidated && closure.validatorName.isNotEmpty) ...<Widget>[
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Icon(Icons.check_circle_outline,
                      size: 14, color: _kEmerald700),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Validée par ${closure.validatorName}'
                      '${closure.validatedAt.isEmpty ? '' : ' le ${_shortDate(closure.validatedAt)}'}',
                      style: TextStyle(fontSize: 11, color: _kSlate500),
                    ),
                  ),
                ],
              ),
            ],
            if (!closure.isValidated && onValidate != null) ...<Widget>[
              const SizedBox(height: 14),
              GradientButton(
                label: 'Valider',
                icon: Icons.check_circle_outline,
                height: 44,
                onPressed: onValidate,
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

// ── Styles & helpers partagés du fichier ────────────────────────────────────
const TextStyle _kLabelStyle = TextStyle(
  fontSize: 11,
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

String _dateIso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String _shortDate(String raw) {
  final DateTime? d = DateTime.tryParse(raw);
  if (d == null) return raw.isEmpty ? '—' : raw;
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

String _dayMonth(String raw) {
  final DateTime? d = DateTime.tryParse(raw);
  if (d == null) return raw.isEmpty ? '—' : raw;
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';
}

// ═══════════════════════════════════════════════════════════════════════════
// Sélecteur de date FR (calendrier compact) — copie locale du pattern
// expenses (symboles privés non partageables entre fichiers).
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
    final int firstWeekday = _month.weekday - 1;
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
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                        color: _kSlate800,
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
                        style: TextStyle(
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
                                : _kSlate800,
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
