// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Agrégation & Bilan Global » — miroir de la page LIVE web
// `apps/web-app/src/app/app/finance/aggregation/page.tsx`.
//
// Endpoint (V1 audit, web L42-50) : GET /finance/reports/by-level
// ?academicYearId=… (finance-reports.controller.ts L85-94 → service
// getKpiByLevel L104). Le web transmet aussi tenantId au BFF, mais le
// contrôleur NestJS l'ignore (le TenantId vient du décorateur/JWT) → le
// mobile n'envoie que academicYearId.
//
// Mapping des lignes (web L56-65) :
//   totalEncaissements  ← totalPaid ?? totalEncaissement
//   totalRecouvrements  ← 0 (constant web, colonne conservée)
//   totalDecaissements  ← totalDepenses ?? totalExpenses
//   tresorerie          ← soldeNet
//   impayes             ← max(0, totalDue - totalPaid)
// Les 5 KPIs = sommes des lignes (web L75-84) + ligne « TOTAL TOUS NIVEAUX ».
//
// ⚠ Écart serveur noté : l'ancien appel GET /finance/reports (racine) n'existe
// ni côté BFF ni côté NestJS — c'est bien by-level qui est utilisé, comme le
// web LIVE.
// ═══════════════════════════════════════════════════════════════════════════
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../../../shared/widgets/zoomable_table.dart';

final NumberFormat _nf = NumberFormat.decimalPattern('fr');
String _money(num? v) => '${_nf.format(v ?? 0)} F CFA';

// ── Couleurs Tailwind de la page web recopiées ──────────────────────────────
const Color _kEmerald700 = Color(0xFF047857);
const Color _kEmerald600 = Color(0xFF059669);
const Color _kAmber700 = Color(0xFFB45309);
const Color _kAmber600 = Color(0xFFD97706);
const Color _kRose700 = Color(0xFFBE123C);
const Color _kRose600 = Color(0xFFE11D48);
const Color _kBlue700 = Color(0xFF1D4ED8);
const Color _kBlue600 = Color(0xFF2563EB);
const Color _kRed700 = Color(0xFFB91C1C);
const Color _kRed600 = Color(0xFFDC2626);
const Color _kBlue50 = Color(0xFFEFF6FF);
const Color _kBlue200 = Color(0xFFBFDBFE);
const Color _kBlue900 = Color(0xFF1E3A8A);
const Color _kSlate50 = Color(0xFFF8FAFC);
const Color _kSlate100 = Color(0xFFF1F5F9);
const Color _kSlate200 = Color(0xFFE2E8F0);
const Color _kSlate400 = Color(0xFF94A3B8);
const Color _kSlate500 = Color(0xFF64748B);
const Color _kSlate700 = Color(0xFF334155);
const Color _kSlate900 = Color(0xFF0F172A);

/// Libellés FR par code de niveau (web LEVEL_LABELS L9-13, fallback serveur).
const Map<String, String> _kLevelLabels = <String, String>{
  'MATERNELLE': 'Maternelle',
  'PRIMAIRE': 'Primaire',
  'SECONDAIRE': 'Secondaire',
};

// ═══════════════════════════════════════════════════════════════════════════
// Modèle — LevelFinanceStats (web L15-24)
// ═══════════════════════════════════════════════════════════════════════════
class _LevelFinanceStats {
  final String levelId;
  final String levelCode;
  final String levelLabel;
  final num totalEncaissements;
  final num totalRecouvrements;
  final num totalDecaissements;
  final num tresorerie;
  final num impayes;

  const _LevelFinanceStats({
    required this.levelId,
    required this.levelCode,
    required this.levelLabel,
    required this.totalEncaissements,
    required this.totalRecouvrements,
    required this.totalDecaissements,
    required this.tresorerie,
    required this.impayes,
  });

  factory _LevelFinanceStats.fromJson(Map<String, dynamic> d) {
    final String code = '${d['levelCode'] ?? ''}';
    return _LevelFinanceStats(
      levelId: '${d['levelId'] ?? ''}',
      levelCode: code,
      levelLabel: _kLevelLabels[code] ??
          '${d['levelLabel'] ?? (code.isEmpty ? '—' : code)}',
      totalEncaissements:
          _num(d['totalPaid'] ?? d['totalEncaissement']),
      totalRecouvrements: 0,
      totalDecaissements:
          _num(d['totalDepenses'] ?? d['totalExpenses']),
      tresorerie: _num(d['soldeNet']),
      impayes: _max0(_num(d['totalDue']) - _num(d['totalPaid'])),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Repository privé (pattern _Repo des autres finance_tab_*.dart)
// ═══════════════════════════════════════════════════════════════════════════
class _Repo {
  _Repo(this._dio);

  final Dio _dio;

  /// GET /finance/reports/by-level?academicYearId=…
  Future<List<_LevelFinanceStats>?> byLevel(String academicYearId) async {
    final dynamic data = await _getRaw(
      '/finance/reports/by-level',
      query: <String, dynamic>{'academicYearId': academicYearId},
    );
    if (data == null) return null;
    final List<dynamic> list = data is List
        ? data
        : (data is Map
            ? data['data'] as List<dynamic>? ?? const <dynamic>[]
            : const <dynamic>[]);
    return list
        .whereType<Map<String, dynamic>>()
        .map(_LevelFinanceStats.fromJson)
        .toList();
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
class FinanceAggregationTab extends ConsumerStatefulWidget {
  const FinanceAggregationTab({super.key});

  @override
  ConsumerState<FinanceAggregationTab> createState() =>
      _FinanceAggregationTabState();
}

class _FinanceAggregationTabState
    extends ConsumerState<FinanceAggregationTab> {
  late final _Repo _repo = _Repo(ref.read(apiClientProvider).dio);

  bool _loading = true;
  bool _error = false;
  String? _yearId;
  String? _yearName;
  List<_LevelFinanceStats> _stats = const <_LevelFinanceStats>[];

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
    _yearName = ref.read(authControllerProvider).tenant?.academicYearName;
    if (yearId == null || yearId.isEmpty) {
      yearId = await _repo.currentYearId();
    }
    if (yearId == null || yearId.isEmpty) {
      if (!mounted) return;
      setState(() {
        _yearId = yearId;
        _stats = const <_LevelFinanceStats>[];
        _loading = false;
      });
      return;
    }
    final List<_LevelFinanceStats>? rows = await _repo.byLevel(yearId);
    if (!mounted) return;
    setState(() {
      _yearId = yearId;
      _stats = rows ?? const <_LevelFinanceStats>[];
      _loading = false;
      _error = rows == null;
    });
  }

  // ── Totaux (web reduce L75-84) ──
  num get _totalEncaissements => _stats.fold<num>(
      0, (num s, _LevelFinanceStats x) => s + x.totalEncaissements);
  num get _totalRecouvrements => _stats.fold<num>(
      0, (num s, _LevelFinanceStats x) => s + x.totalRecouvrements);
  num get _totalDecaissements => _stats.fold<num>(
      0, (num s, _LevelFinanceStats x) => s + x.totalDecaissements);
  num get _tresorerie =>
      _stats.fold<num>(0, (num s, _LevelFinanceStats x) => s + x.tresorerie);
  num get _impayes =>
      _stats.fold<num>(0, (num s, _LevelFinanceStats x) => s + x.impayes);

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: <Widget>[
          const ShimmerBox(width: double.infinity, height: 90, radius: 14),
          const SizedBox(height: 12),
          const ShimmerBox(width: double.infinity, height: 90, radius: 14),
          const SizedBox(height: 12),
          const ShimmerBox(width: double.infinity, height: 90, radius: 14),
          const SizedBox(height: 12),
          const ShimmerBox(width: double.infinity, height: 260, radius: 14),
        ],
      );
    }
    if (_error) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[
          ErrorPanel(
            message: 'Erreur lors du chargement du bilan global.',
            onRetry: _load,
          ),
        ],
      );
    }
    return RefreshIndicator(
      color: HelmPalette.navySite,
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── En-tête (web L96-104) ──
          Row(
            children: <Widget>[
              Icon(Icons.insert_chart_outlined,
                  size: 24, color: _kBlue600),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      'Agrégation & Bilan Global',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: _kSlate900,
                        letterSpacing: -0.3,
                      ),
                    ),
                    Text(
                      'Bilan financier de tous les niveaux scolaires confondus — ${_yearName ?? 'Année courante'}',
                      style: TextStyle(
                          fontSize: 11.5, color: _kSlate500),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // ── 5 cartes KPI (web L112-151) ──
          Row(
            children: <Widget>[
              Expanded(
                child: _KpiCard(
                  label: 'Total Encaissements',
                  value: _money(_totalEncaissements),
                  icon: Icons.trending_up,
                  color: _kEmerald600,
                  valueColor: _kEmerald700,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _KpiCard(
                  label: 'Recouvrements',
                  value: _money(_totalRecouvrements),
                  icon: Icons.error_outline,
                  color: _kAmber600,
                  valueColor: _kAmber700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: _KpiCard(
                  label: 'Décaissements',
                  value: _money(_totalDecaissements),
                  icon: Icons.trending_down,
                  color: _kRose600,
                  valueColor: _kRose700,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _KpiCard(
                  label: 'Trésorerie Globale',
                  value: _money(_tresorerie),
                  icon: Icons.account_balance_wallet,
                  color: _kBlue600,
                  valueColor: _tresorerie >= 0 ? _kBlue700 : _kRed600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _KpiCard(
            label: 'Impayés',
            value: _money(_impayes),
            icon: Icons.error_outline,
            color: _kRed600,
            valueColor: _kRed700,
          ),
          const SizedBox(height: 16),

          // ── Tableau « Répartition par niveau scolaire » (web L153-193) ──
          HelmCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  child: Text(
                    'Répartition par niveau scolaire',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: _kSlate900,
                    ),
                  ),
                ),
                // ⭐ 2026-12-12 — VRAI TABLEAU scrollable horizontalement :
                //    plus de cellules Expanded comprimées (« tests tronqués,
                //    sur 2 lignes » — retour promoteur) : largeurs fixes par
                //    colonne, textes complets sur UNE ligne, bien espacés.
                                ZoomableTable(  // ⭐ pinch-zoom
                  child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: 780,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                Container(
                  color: _kSlate50,
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 9),
                  child: const Row(
                    children: <Widget>[
                      SizedBox(width: 150, child: _Head('Niveau')),
                      SizedBox(
                          width: 126,
                          child: _Head('Encaissements', right: true)),
                      SizedBox(
                          width: 126,
                          child: _Head('Recouvrements', right: true)),
                      SizedBox(
                          width: 126,
                          child: _Head('Décaissements', right: true)),
                      SizedBox(
                          width: 126,
                          child: _Head('Trésorerie', right: true)),
                      SizedBox(
                          width: 126, child: _Head('Impayés', right: true)),
                    ],
                  ),
                ),
                if (_stats.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        vertical: 40, horizontal: 16),
                    child: Column(
                      children: <Widget>[
                        Icon(Icons.school, size: 44, color: _kSlate400),
                        const SizedBox(height: 10),
                        Text(
                          'Aucun niveau scolaire activé. Activez au moins un niveau dans Paramètres → Structure.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 12.5, color: _kSlate500),
                        ),
                      ],
                    ),
                  )
                else ...<Widget>[
                  for (int i = 0; i < _stats.length; i++)
                    _levelRow(_stats[i], i == _stats.length - 1),
                  // Ligne des totaux (web L182-189).
                  Container(
                    color: _kBlue50,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 12),
                    child: Row(
                      children: <Widget>[
                        const SizedBox(
                          width: 150,
                          child: Text(
                            'TOTAL TOUS NIVEAUX',
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w900,
                              color: _kBlue900,
                            ),
                          ),
                        ),
                        _TotalCell(
                            _money(_totalEncaissements), _kEmerald700),
                        _TotalCell(
                            _money(_totalRecouvrements), _kAmber700),
                        _TotalCell(
                            _money(_totalDecaissements), _kRose700),
                        _TotalCell(
                          _money(_tresorerie),
                          _tresorerie >= 0 ? _kBlue700 : _kRed700,
                        ),
                        _TotalCell(_money(_impayes), _kRed700),
                      ],
                    ),
                  ),
                ],
                      ],
                    ),
                  ),
                ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _levelRow(_LevelFinanceStats s, bool last) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        border: last
            ? Border(
                top: BorderSide(color: _kBlue200, width: 2),
              )
            : Border(bottom: BorderSide(color: _kSlate100, width: 1)),
      ),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 150,
            child: Text(
              s.levelLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: _kSlate900,
              ),
            ),
          ),
          _Cell(_money(s.totalEncaissements), _kEmerald700),
          _Cell(_money(s.totalRecouvrements), _kAmber700),
          _Cell(_money(s.totalDecaissements), _kRose700),
          _Cell(
            _money(s.tresorerie),
            s.tresorerie >= 0 ? _kBlue700 : _kRed700,
            bold: true,
          ),
          _Cell(_money(s.impayes), _kRed700),
        ],
      ),
    );
  }
}

class _Head extends StatelessWidget {
  const _Head(this.label, {this.right = false});

  final String label;
  final bool right;

  @override
  Widget build(BuildContext context) {
    // ⭐ 2026-12-12 — UNE ligne obligatoire.
    return Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: right ? TextAlign.right : TextAlign.left,
      style: const TextStyle(
        fontSize: 9,
        fontWeight: FontWeight.w900,
        letterSpacing: 0.6,
        color: _kSlate500,
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell(this.text, this.color, {this.bold = false});

  final String text;
  final Color color;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    // ⭐ 2026-12-12 — largeur fixe + UNE ligne (scroll horizontal).
    return SizedBox(
      width: 126,
      child: Text(
        text,
        textAlign: TextAlign.right,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _TotalCell extends StatelessWidget {
  const _TotalCell(this.text, this.color);

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    // ⭐ 2026-12-12 — largeur fixe + UNE ligne (scroll horizontal).
    return SizedBox(
      width: 126,
      child: Text(
        text,
        textAlign: TextAlign.right,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w900,
          color: color,
        ),
      ),
    );
  }
}

class _KpiCard extends StatelessWidget {
  const _KpiCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
    required this.valueColor,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color color;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: HelmPalette.borderLight),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: _kSlate500),
                ),
              ),
              Icon(icon, size: 18, color: color),
            ],
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w900,
                color: valueColor,
                letterSpacing: -0.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Helpers de parsing tolérant ─────────────────────────────────────────────
num _num(dynamic v, [num def = 0]) {
  if (v is num) return v;
  if (v is String) {
    final num? parsed =
        num.tryParse(v.replaceAll(' ', '').replaceAll(',', '.'));
    if (parsed != null) return parsed;
  }
  return def;
}

num _max0(num v) => v > 0 ? v : 0;
