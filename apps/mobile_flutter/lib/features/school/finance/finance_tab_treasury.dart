// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Clôture & Trésorerie » — module Finances & Économat (mobile natif).
// Réplique 1:1 de `BankTreasury.tsx` (web) :
//   • Historique des clôtures   → GET  /finance/treasury/daily-closures?academicYearId=…
//   • Nouvelle clôture          → POST /finance/treasury/daily-closures
//   • Valider une clôture       → POST /finance/treasury/daily-closures/{id}/validate
// Routes BFF web `/api/finance/*` = proxy pur → NestJS direct sur mobile.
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
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';

final NumberFormat _nf = NumberFormat.decimalPattern('fr');
String _money(num? v) => '${_nf.format(v ?? 0)} F CFA';

// ── Couleurs Tailwind du web recopiées ──────────────────────────────────────
const Color _kAmber100 = Color(0xFFFEF3C7);
const Color _kAmber700 = Color(0xFFB45309);
const Color _kGreen100 = Color(0xFFDCFCE7);
const Color _kGreen700 = Color(0xFF15803D);
const Color _kSlate100 = Color(0xFFF1F5F9);
const Color _kSlate400 = Color(0xFF94A3B8);
const Color _kSlate500 = Color(0xFF64748B);
const Color _kSlate600 = Color(0xFF475569);
const Color _kSlate700 = Color(0xFF334155);
const Color _kSlate800 = Color(0xFF1E293B);
const Color _kBlue600 = HelmPalette.navy600;

// ═══════════════════════════════════════════════════════════════════════════
// Modèle — clôture journalière
// ═══════════════════════════════════════════════════════════════════════════
class FinanceTreasuryClosure {
  const FinanceTreasuryClosure({
    required this.id,
    required this.date,
    required this.status,
    required this.closingBalance,
    required this.notes,
  });

  final String id;
  final String date;
  final String status;
  final double closingBalance;
  final String notes;

  factory FinanceTreasuryClosure.fromJson(Map<String, dynamic> json) {
    final dynamic amount = json['closingBalance'];
    return FinanceTreasuryClosure(
      id: '${json['id'] ?? ''}',
      date: '${json['date'] ?? ''}',
      status: '${json['status'] ?? 'PENDING'}',
      closingBalance: amount is num
          ? amount.toDouble()
          : (double.tryParse('$amount') ?? 0),
      notes: '${json['notes'] ?? ''}',
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Repository privé
// ═══════════════════════════════════════════════════════════════════════════
class _Repo {
  _Repo(this._dio);

  final Dio _dio;

  Future<List<FinanceTreasuryClosure>?> closures(String academicYearId) async {
    final dynamic data = await _getRaw(
      '/finance/treasury/daily-closures',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    if (data == null) return null;
    final List<dynamic> list = data is List
        ? data
        : (data is Map ? data['data'] as List<dynamic>? ?? const <dynamic>[] : const <dynamic>[]);
    return list
        .whereType<Map<String, dynamic>>()
        .map(FinanceTreasuryClosure.fromJson)
        .toList();
  }

  Future<void> create(Map<String, dynamic> payload) async {
    try {
      await _dio.post<dynamic>('/finance/treasury/daily-closures', data: payload);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<void> validate(String id) async {
    try {
      await _dio.post<dynamic>('/finance/treasury/daily-closures/$id/validate');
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
  List<FinanceTreasuryClosure> _closures = const <FinanceTreasuryClosure>[];
  String? _validatingId;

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
        _closures = const <FinanceTreasuryClosure>[];
        _loading = false;
      });
      return;
    }
    final List<FinanceTreasuryClosure>? list = await _repo.closures(yearId);
    if (!mounted) return;
    setState(() {
      _yearId = yearId;
      _closures = list ?? const <FinanceTreasuryClosure>[];
      _loading = false;
      _error = list == null;
    });
  }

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

  Future<void> _validate(FinanceTreasuryClosure c) async {
    setState(() => _validatingId = c.id);
    try {
      await _repo.validate(c.id);
      if (!mounted) return;
      _toast('Clôture validée', detail: 'La clôture a été validée avec succès.');
      _load();
    } on ApiException catch (e) {
      if (mounted) _toast('Erreur', detail: e.message, error: true);
    } catch (_) {
      if (mounted) _toast('Erreur', detail: 'Impossible de valider la clôture', error: true);
    } finally {
      if (mounted) setState(() => _validatingId = null);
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
      builder: (_) => _ClosureSheet(
        yearId: _yearId,
        onSubmit: (Map<String, dynamic> payload) async {
          try {
            await _repo.create(payload);
            if (mounted) {
              Navigator.of(context).pop();
              _toast('Clôture créée',
                  detail: 'La clôture journalière a été enregistrée.');
              _load();
            }
          } on ApiException catch (e) {
            if (mounted) _toast('Erreur', detail: e.message, error: true);
          } catch (_) {
            if (mounted) {
              _toast('Erreur', detail: 'Impossible de créer la clôture', error: true);
            }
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
            // ── En-tête (titre + bouton) ──
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          const Icon(Icons.account_balance_wallet,
                              size: 18, color: _kBlue600),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'Trésorerie & Clôtures Journalières',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: _kSlate800,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      const Padding(
                        padding: EdgeInsets.only(left: 26),
                        child: Text(
                          'Gestion des clôtures de caisse par journée',
                          style: TextStyle(fontSize: 12, color: _kSlate500),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            GradientButton(
              label: 'Nouvelle clôture',
              icon: Icons.add,
              onPressed: _openCreationSheet,
            ),
            const SizedBox(height: 16),
            // ── Carte historique ──
            HelmCard(
              padding: EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    decoration: BoxDecoration(
                      color: HelmPalette.cloud,
                      border: Border(
                        bottom: BorderSide(color: _kSlate100, width: 1),
                      ),
                    ),
                    child: Row(
                      children: <Widget>[
                        const Icon(Icons.account_balance,
                            size: 16, color: _kBlue600),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Historique des clôtures — ${_yearLabel()}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 12.5,
                              color: _kSlate800,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_loading) ...<Widget>[
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Column(
                        children: <Widget>[
                          ShimmerBox(width: double.infinity, height: 48, radius: 12),
                          SizedBox(height: 8),
                          ShimmerBox(width: double.infinity, height: 48, radius: 12),
                          SizedBox(height: 8),
                          ShimmerBox(width: double.infinity, height: 48, radius: 12),
                        ],
                      ),
                    ),
                  ] else if (_error) ...<Widget>[
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: ErrorPanel(
                        message: 'Impossible de charger les clôtures.',
                        onRetry: _load,
                      ),
                    ),
                  ] else if (_closures.isEmpty) ...<Widget>[
                    const Padding(
                      padding:
                          EdgeInsets.symmetric(vertical: 44, horizontal: 16),
                      child: Column(
                        children: <Widget>[
                          Icon(Icons.account_balance_wallet,
                              size: 44, color: _kSlate400),
                          SizedBox(height: 10),
                          Text(
                            'Aucune clôture enregistrée pour cette année.',
                            style: TextStyle(fontSize: 12.5, color: _kSlate400),
                          ),
                        ],
                      ),
                    ),
                  ] else ...<Widget>[
                    for (int i = 0; i < _closures.length; i++)
                      _closureRow(_closures[i], i == _closures.length - 1),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _yearLabel() {
    final String? label =
        ref.read(authControllerProvider).tenant?.academicYearName;
    return (label == null || label.isEmpty) ? '—' : label;
  }

  // ── Ligne de clôture (web : icône statut, date longue FR, « Clôture: X »,
  //    note italique, badge + bouton Valider si PENDING) ─────────────────────
  Widget _closureRow(FinanceTreasuryClosure c, bool last) {
    // STATUS_MAP web — libellés et couleurs recopiés.
    Color bg = _kAmber100;
    Color fg = _kAmber700;
    String label = 'En attente';
    IconData icon = Icons.schedule;
    if (c.status == 'VALIDATED') {
      bg = _kGreen100;
      fg = _kGreen700;
      label = 'Validée';
      icon = Icons.check_circle_outline;
    } else if (c.status == 'LOCKED') {
      bg = _kSlate100;
      fg = _kSlate600;
      label = 'Verrouillée';
      icon = Icons.lock_outline;
    }
    final String dateLabel = _longDate(c.date);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        border: last
            ? null
            : Border(bottom: BorderSide(color: _kSlate100, width: 1)),
      ),
      child: Row(
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: _kSlate100,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, size: 16, color: _kSlate600),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  dateLabel,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5,
                    color: _kSlate800,
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  children: <Widget>[
                    Flexible(
                      child: RichText(
                        overflow: TextOverflow.ellipsis,
                        text: TextSpan(
                          style: const TextStyle(
                              fontSize: 11.5, color: _kSlate500),
                          children: <InlineSpan>[
                            const TextSpan(text: 'Clôture: '),
                            TextSpan(
                              text: _money(c.closingBalance),
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                color: _kSlate700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (c.notes.isNotEmpty) ...<Widget>[
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          c.notes,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            fontStyle: FontStyle.italic,
                            color: _kSlate500,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: fg,
                  ),
                ),
              ),
              if (c.status == 'PENDING') ...<Widget>[
                const SizedBox(height: 8),
                SizedBox(
                  height: 30,
                  child: OutlinedButton(
                    onPressed: _validatingId == c.id ? null : () => _validate(c),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      side: BorderSide(color: _kSlate500.withValues(alpha: 0.4)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      textStyle: const TextStyle(fontSize: 11),
                    ),
                    child: Text(
                      _validatingId == c.id ? 'Validation...' : 'Valider',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: _kSlate700,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

// ── Date longue FR : « lundi 3 février 2025 » (web : toLocaleDateString
//    fr-FR avec weekday long) — libellés FR embarqués, pas de locale iOS/Android.
String _longDate(String raw) {
  final DateTime? d = DateTime.tryParse(raw);
  if (d == null) return raw.isEmpty ? '—' : raw;
  const List<String> jours = <String>[
    'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche',
  ];
  const List<String> mois = <String>[
    'janvier', 'février', 'mars', 'avril', 'mai', 'juin',
    'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre',
  ];
  return '${jours[d.weekday - 1]} ${d.day} ${mois[d.month - 1]} ${d.year}';
}

// ═══════════════════════════════════════════════════════════════════════════
// Bottom sheet — « Nouvelle clôture journalière »
// Champs web : Date*, Solde ouverture, Solde clôture*, Total encaissements,
// Total dépenses, Notes / Observations.
// ═══════════════════════════════════════════════════════════════════════════
class _ClosureSheet extends StatefulWidget {
  const _ClosureSheet({required this.yearId, required this.onSubmit});

  final String? yearId;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_ClosureSheet> createState() => _ClosureSheetState();
}

class _ClosureSheetState extends State<_ClosureSheet> {
  late DateTime _date = DateTime.now();
  final TextEditingController _opening = TextEditingController();
  final TextEditingController _closing = TextEditingController();
  final TextEditingController _receipts = TextEditingController();
  final TextEditingController _expenses = TextEditingController();
  final TextEditingController _notes = TextEditingController();
  bool _submitting = false;
  String? _fieldError;

  @override
  void dispose() {
    _opening.dispose();
    _closing.dispose();
    _receipts.dispose();
    _expenses.dispose();
    _notes.dispose();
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
      builder: (_) => _FrenchCalendar(initial: _date),
    );
    if (picked != null) setState(() => _date = picked);
  }

  double? _parse(String raw) {
    final String cleaned = raw.trim().replaceAll(' ', '');
    if (cleaned.isEmpty) return null;
    return double.tryParse(cleaned.replaceAll(',', '.'));
  }

  Future<void> _submit() async {
    if (_closing.text.trim().isEmpty) {
      setState(() =>
          _fieldError = 'La date et le solde de clôture sont obligatoires.');
      return;
    }
    setState(() {
      _submitting = true;
      _fieldError = null;
    });
    // Payload identique au web (Number(x) || 0 pour les champs optionnels).
    final Map<String, dynamic> payload = <String, dynamic>{
      'date': '${_date.year.toString().padLeft(4, '0')}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}',
      'openingBalance': _parse(_opening.text) ?? 0,
      'closingBalance': _parse(_closing.text) ?? 0,
      'totalReceipts': _parse(_receipts.text) ?? 0,
      'totalExpenses': _parse(_expenses.text) ?? 0,
      'notes': _notes.text,
    };
    if (widget.yearId != null && widget.yearId!.isNotEmpty) {
      payload['academicYearId'] = widget.yearId;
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
                  const Expanded(
                    child: Text(
                      'Nouvelle clôture journalière',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: _kSlate800,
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
              const Row(
                children: <Widget>[
                  Text('Date de clôture', style: _kLabelStyle),
                  Text(' *', style: TextStyle(color: Color(0xFFDC2626))),
                ],
              ),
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
                    style: const TextStyle(fontSize: 13, color: _kSlate800),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text('Solde ouverture (XOF)',
                            style: _kLabelStyle),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _opening,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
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
                        const Row(
                          children: <Widget>[
                            Text('Solde clôture (XOF)', style: _kLabelStyle),
                            Text(' *',
                                style: TextStyle(color: Color(0xFFDC2626))),
                          ],
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _closing,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: _decoration('0'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text('Total encaissements', style: _kLabelStyle),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _receipts,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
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
                        const Text('Total dépenses', style: _kLabelStyle),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _expenses,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: _decoration('0'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Text('Notes / Observations', style: _kLabelStyle),
              const SizedBox(height: 6),
              TextField(
                controller: _notes,
                decoration: _decoration('Optionnel'),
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
                          color: HelmPalette.navySite.withValues(alpha: 0.25),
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
                      label: _submitting ? 'Enregistrement...' : 'Créer la clôture',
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

const TextStyle _kLabelStyle = TextStyle(
  fontSize: 12.5,
  fontWeight: FontWeight.w600,
  color: _kSlate800,
);

String _dateIso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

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
                      style: const TextStyle(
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
                            color:
                                _selectedDay == day ? Colors.white : _kSlate800,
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
