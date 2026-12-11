// ═══════════════════════════════════════════════════════════════════════════
// Onglet « Tableau de Bord » — miroir de `FinanceDashboardV2.tsx` (web LIVE).
// L'ancienne réplique visait `FinanceDashboard.tsx` (V1, composant web MORT).
//
// Agrégation calculée CÔTÉ CLIENT (commentaire L8-18 du web) à partir de :
//   • GET /finance/reports/kpi?academicYearId=…            (totaux globaux)
//   • GET /finance/accounts?academicYearId=…&exportAll=true (comptes élèves)
//   • GET /finance/fee-structures/overrides?academicYearId=…&limit=10000
// Le web fetch en plus `/api/students/statistics` mais n'exploite JAMAIS la
// réponse (FinanceDashboardV2.tsx L147-148, variable `studentsStats` morte) :
// le mobile n'appelle donc pas ce endpoint (effectifs issus des comptes).
//
// Sections produites (mêmes libellés FR que le web) :
//   • 4 KPIs « Montant dû (standard) / Après personnalisations / Montant perçu
//     / Reste à recouvrer » (calculs L316-321 du web)
//   • Graphiques : Évolution mensuelle des recettes · Comparaison par niveau ·
//     Recouvrement par classe (top 10 à risque) · Donut Perçu/Restant
//   • Tableau « Récapitulatif par niveau scolaire » (colonnes L340-348) avec
//     lignes de classes DÉPLIABLES + ligne TOTAL (L394-406)
//
// Routes BFF web `/api/*` = proxy pur → NestJS direct sur mobile (sans /api).
// Écart documenté : le web construit l'axe mensuel Sep→Août avec `amount: 0`
// (squelette jamais rempli) ; le mobile remplit le MÊME axe avec GET
// /finance/reports/monthly-encaissements pour un graphique exploitable.
// ═══════════════════════════════════════════════════════════════════════════
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_motion.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';

final NumberFormat _kNum = NumberFormat.decimalPattern('fr');

String _fmtMoney(num v) => '${_kNum.format(v.round())} F CFA';

/// Tokens Tailwind exacts du composant web FinanceDashboardV2.
class _Tw {
  static const Color indigo600 = Color(0xFF4F46E5);
  static const Color indigo400 = Color(0xFF818CF8);
  static const Color purple600 = Color(0xFF9333EA);
  static const Color purple400 = Color(0xFFC084FC);
  static const Color emerald600 = Color(0xFF059669);
  static const Color emerald500 = Color(0xFF10B981);
  static const Color emerald400 = Color(0xFF34D399);
  static const Color orange600 = Color(0xFFEA580C);
  static const Color orange700 = Color(0xFFC2410C);
  static const Color orange400 = Color(0xFFFB923C);
  static const Color red600 = Color(0xFFDC2626);
  static const Color red500 = Color(0xFFEF4444);
  static const Color red700 = Color(0xFFB91C1C);
  static const Color amber700 = Color(0xFFB45309);
  static const Color slate50 = Color(0xFFF8FAFC);
  static const Color slate100 = Color(0xFFF1F5F9);
  static const Color slate400 = Color(0xFF94A3B8);
  static const Color slate500 = Color(0xFF64748B);
  static const Color slate600 = Color(0xFF475569);
  static const Color slate700 = Color(0xFF334155);
  static const Color slate900 = Color(0xFF0F172A);
}

/// Ordre et couleurs des niveaux scolaires (web L63-67).
const List<String> _kLevelOrder = <String>[
  'MATERNELLE', 'PRIMAIRE', 'SECONDAIRE', 'COLLEGE', 'LYCEE',
];

const Map<String, Color> _kLevelColors = <String, Color>{
  'MATERNELLE': Color(0xFFEC4899),
  'PRIMAIRE': Color(0xFF3B82F6),
  'SECONDAIRE': Color(0xFF8B5CF6),
  'COLLEGE': Color(0xFF10B981),
  'LYCEE': Color(0xFFF59E0B),
};

String _levelLabel(String code) {
  const Map<String, String> map = <String, String>{
    'MATERNELLE': 'Maternelle',
    'PRIMAIRE': 'Primaire',
    'SECONDAIRE': 'Secondaire',
    'COLLEGE': 'Collège',
    'LYCEE': 'Lycée',
  };
  return map[code] ?? code;
}

/// Ordre pédagogique des classes (web CLASS_ORDER L87-92) — comparaison par
/// inclusion sur le nom de classe en majuscules.
const List<String> _kClassOrder = <String>[
  'MATERNELLE 1', 'MATERNELLE 2', 'PETITE SECTION', 'MOYENNE SECTION',
  'GRANDE SECTION',
  'CI', 'CP', 'CE1', 'CE2', 'CM1', 'CM2', 'CM',
  '6E', '6ÈME', '5E', '5ÈME', '4E', '4ÈME', '3E', '3ÈME',
  'SECONDE', '2NDE', 'PREMIERE', '1ÈRE', '1ERE', 'TERMINALE', 'TLE',
];

int _classRank(String name) {
  final String n = name.toUpperCase();
  for (int i = 0; i < _kClassOrder.length; i++) {
    if (n.contains(_kClassOrder[i])) return i;
  }
  return -1;
}

int _compareClasses(_ClassAgg a, _ClassAgg b) {
  final String an = a.className.toUpperCase();
  final String bn = b.className.toUpperCase();
  final int ra = _classRank(a.className);
  final int rb = _classRank(b.className);
  if (ra == -1 && rb == -1) return an.compareTo(bn);
  if (ra == -1) return 1;
  if (rb == -1) return -1;
  return ra - rb;
}

int _levelRank(String code) {
  final int i = _kLevelOrder.indexOf(code);
  return i == -1 ? _kLevelOrder.length : i;
}

// ═══════════════════════════════════════════════════════════════════════════
// Modèles d'agrégation (miroir LevelData / ClassData du web L34-61)
// ═══════════════════════════════════════════════════════════════════════════
class _ClassAgg {
  final String classId;
  final String className;
  final String levelCode;
  final String levelLabel;
  int effectif = 0;
  num montantTotalDu = 0;
  num montantPersonnalise = 0;
  num totalReduction = 0;
  num montantPercu = 0;
  num montantRestant = 0;
  num tauxRecouvrement = 0;
  int nombrePersonnalisations = 0;

  _ClassAgg({
    required this.classId,
    required this.className,
    required this.levelCode,
    required this.levelLabel,
  });

  void finalize() {
    montantTotalDu = montantPersonnalise + totalReduction;
    tauxRecouvrement = montantPersonnalise > 0
        ? ((montantPercu / montantPersonnalise) * 100).round()
        : 0;
  }
}

class _LevelAgg {
  final String levelCode;
  final String levelLabel;
  num montantTotalDu = 0;
  num montantPersonnalise = 0;
  num totalReduction = 0;
  num montantPercu = 0;
  num montantRestant = 0;
  num tauxRecouvrement = 0;
  int nombreEleves = 0;
  int nombrePersonnalisations = 0;
  final List<_ClassAgg> classes = <_ClassAgg>[];

  _LevelAgg({required this.levelCode, required this.levelLabel});

  void finalize() {
    montantTotalDu = montantPersonnalise + totalReduction;
    tauxRecouvrement = montantPersonnalise > 0
        ? ((montantPercu / montantPersonnalise) * 100).round()
        : 0;
  }
}

/// Totaux globaux (web L251-260 — mappés depuis GET /finance/reports/kpi).
class _Totals {
  final num montantTotalDu;
  final num montantPersonnalise;
  final num totalReduction;
  final num montantPercu;
  final num montantRestant;
  final int nombreEleves;
  final int nombrePersonnalisations;
  final num tauxRecouvrement;

  const _Totals({
    required this.montantTotalDu,
    required this.montantPersonnalise,
    required this.totalReduction,
    required this.montantPercu,
    required this.montantRestant,
    required this.nombreEleves,
    required this.nombrePersonnalisations,
    required this.tauxRecouvrement,
  });
}

class _MonthlyPoint {
  final String month;
  final num amount;
  const _MonthlyPoint({required this.month, required this.amount});
}

// ═══════════════════════════════════════════════════════════════════════════
// Onglet public
// ═══════════════════════════════════════════════════════════════════════════
class FinanceDashboardTab extends ConsumerStatefulWidget {
  const FinanceDashboardTab({super.key});

  @override
  ConsumerState<FinanceDashboardTab> createState() =>
      _FinanceDashboardTabState();
}

class _FinanceDashboardTabState extends ConsumerState<FinanceDashboardTab> {
  final _DashboardRepository _repo = _DashboardRepository(null);

  bool _loading = true;
  String? _error;

  _Totals? _totals;
  List<_LevelAgg> _levels = const <_LevelAgg>[];
  List<_ClassAgg> _allClasses = const <_ClassAgg>[];
  List<_MonthlyPoint> _monthly = const <_MonthlyPoint>[];
  String? _yearName;
  String? _expandedLevel;

  @override
  void initState() {
    super.initState();
    _repo.attach(ref.read(apiClientProvider).dio);
    _load();
  }

  // ── Chargement + agrégation (miroir du `load()` web L132-280) ─────────────
  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final String? enriched =
          ref.read(authControllerProvider).tenant?.academicYearId;
      String year = (enriched != null && enriched.isNotEmpty) ? enriched : '';
      _yearName = ref.read(authControllerProvider).tenant?.academicYearName;
      if (year.isEmpty) year = await _repo.activeYearId() ?? '';
      if (!mounted) return;
      if (year.isEmpty) {
        setState(() {
          _loading = false;
          _error =
              'Aucune année académique active — veuillez sélectionner une année scolaire.';
        });
        return;
      }

      // Comme le web : chaque appel échoue silencieusement (catch → vide).
      final List<dynamic> res = await Future.wait(<Future<dynamic>>[
        _repo.kpi(year),
        _repo.studentAccounts(year),
        _repo.overrides(year),
        _repo.monthlyEncaissements(year),
      ]);
      if (!mounted) return;

      final Map<String, dynamic>? kpi = res[0] as Map<String, dynamic>?;
      final List<_StudentAccount> accounts = <_StudentAccount>[];
      for (final Map<String, dynamic> row
          in (res[1] as List<Map<String, dynamic>>)) {
        accounts.add(_StudentAccount.fromJson(row, year));
      }
      final List<_Override> overrides = res[2] as List<_Override>;
      final List<_MonthlyPoint> monthly = res[3] as List<_MonthlyPoint>;

      final List<_LevelAgg> levels =
          _aggregateLevels(accounts, overrides);
      final List<_ClassAgg> classes = levels
          .expand((_LevelAgg l) => l.classes)
          .toList();
      final _Totals totals = _computeTotals(kpi, accounts, overrides);

      setState(() {
        _monthly = monthly;
        _levels = levels;
        _allClasses = classes;
        _totals = totals;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _DashboardRepository.messageOf(e);
      });
    }
  }

  /// Agrégation par niveau + par classe (miroir web L150-248) — pure, sans
  /// setState (l'appelant assigne le résultat dans un seul setState).
  List<_LevelAgg> _aggregateLevels(
      List<_StudentAccount> accounts, List<_Override> overrides) {
    // ─── Agréger par niveau ───
    final Map<String, _LevelAgg> levelMap = <String, _LevelAgg>{};
    _LevelAgg? getLevel(String rawCode) {
      final String c = rawCode.toUpperCase();
      if (c.isEmpty || c == 'ALL') return null;
      return levelMap.putIfAbsent(
        c,
        () => _LevelAgg(levelCode: c, levelLabel: _levelLabel(c)),
      );
    }

    for (final _StudentAccount sa in accounts) {
      final _LevelAgg? entry = getLevel(sa.levelCode);
      if (entry == null) continue;
      entry.montantPersonnalise += sa.totalDue;
      entry.montantPercu += sa.totalPaid;
      entry.montantRestant += sa.balance;
      entry.nombreEleves += 1;
    }

    for (final _Override o in overrides) {
      final _LevelAgg? entry = getLevel(o.levelCode);
      if (entry == null) continue;
      entry.nombrePersonnalisations += 1;
      entry.totalReduction += (o.originalAmount - o.customAmount) > 0
          ? (o.originalAmount - o.customAmount)
          : 0;
    }

    // ─── Agréger par classe ───
    final Map<String, _ClassAgg> classMap = <String, _ClassAgg>{};
    final Map<String, String> classLevelOfStudent = <String, String>{};
    for (final _StudentAccount sa in accounts) {
      final String levelCode = sa.levelCode.toUpperCase();
      if (levelCode.isEmpty || levelCode == 'ALL') continue;
      final String key = sa.classId.isNotEmpty
          ? sa.classId
          : 'noclass_$levelCode';
      final _ClassAgg entry = classMap.putIfAbsent(
        key,
        () => _ClassAgg(
          classId: key,
          className: sa.className,
          levelCode: levelCode,
          levelLabel: _levelLabel(levelCode),
        ),
      );
      entry.effectif += 1;
      entry.montantPersonnalise += sa.totalDue;
      entry.montantPercu += sa.totalPaid;
      entry.montantRestant += sa.balance;
      if (sa.studentId.isNotEmpty) {
        classLevelOfStudent[sa.studentId] = key;
      }
    }

    for (final _Override o in overrides) {
      final String? key = classLevelOfStudent[o.studentId];
      if (key == null) continue;
      final _ClassAgg? entry = classMap[key];
      if (entry == null) continue;
      entry.nombrePersonnalisations += 1;
      entry.totalReduction += (o.originalAmount - o.customAmount) > 0
          ? (o.originalAmount - o.customAmount)
          : 0;
    }

    final List<_ClassAgg> sortedClasses = classMap.values.toList()
      ..sort(_compareClasses);
    for (final _ClassAgg cls in sortedClasses) {
      cls.finalize();
      levelMap[cls.levelCode]?.classes.add(cls);
    }
    for (final _LevelAgg lvl in levelMap.values) {
      lvl.finalize();
    }
    final List<_LevelAgg> levels = levelMap.values.toList()
      ..sort((_LevelAgg a, _LevelAgg b) =>
          _levelRank(a.levelCode) - _levelRank(b.levelCode));
    return levels;
  }

  /// Totaux globaux (mapping exact web L251-260 depuis GET
  /// /finance/reports/kpi).
  _Totals _computeTotals(Map<String, dynamic>? kpi,
      List<_StudentAccount> accounts, List<_Override> overrides) {
    num n(dynamic v) => v is num ? v : 0;
    final num kpiTotalDue = n(kpi?['totalDue']);
    final num kpiTotalPaid = n(kpi?['totalPaid'] ?? kpi?['totalEncaissement']);
    final num kpiTotalReductions = n(kpi?['totalReductions']);
    final num previso =
        n(kpi?['previsonnementGlobal'] ?? kpi?['totalDue']);
    final num taux = n(kpi?['tauxRecouvrement']);
    return _Totals(
      montantTotalDu: previso,
      montantPersonnalise: kpiTotalDue,
      totalReduction: kpiTotalReductions,
      montantPercu: kpiTotalPaid,
      montantRestant: (kpiTotalDue - kpiTotalPaid) > 0
          ? (kpiTotalDue - kpiTotalPaid)
          : 0,
      nombreEleves: accounts.length,
      nombrePersonnalisations: overrides.length,
      tauxRecouvrement: taux,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null && !_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: <Widget>[ErrorPanel(message: _error!, onRetry: _load)],
      );
    }

    final _Totals t = _totals ??
        const _Totals(
          montantTotalDu: 0,
          montantPersonnalise: 0,
          totalReduction: 0,
          montantPercu: 0,
          montantRestant: 0,
          nombreEleves: 0,
          nombrePersonnalisations: 0,
          tauxRecouvrement: 0,
        );

    // Recouvrement par classe — top 10 à risque (taux croissant, web L268-272).
    final List<_ClassAgg> risky = _allClasses
        .where((_ClassAgg c) => c.className != 'Sans classe')
        .toList()
      ..sort((_ClassAgg a, _ClassAgg b) =>
          a.tauxRecouvrement.compareTo(b.tauxRecouvrement));
    final List<_ClassAgg> top10 = risky.take(10).toList();

    return RefreshIndicator(
      color: HelmPalette.navySite,
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Bannière d'en-tête (web L306-313) ──
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: <Color>[Color(0xFF172554), Color(0xFF1D4ED8)],
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const Icon(Icons.account_balance_wallet,
                        size: 20, color: Colors.white),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Tableau de bord financier',
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${_yearName ?? 'Année en cours'} · Vue d\u2019ensemble par niveau scolaire et par classe',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: const Color(0xFFBFDBFE),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // ── 4 KPIs (web L316-321) ──
          _KpiCard(
            loading: _loading,
            label: 'Montant dû (standard)',
            value: _fmtMoney(t.montantTotalDu),
            subtitle: '${_kNum.format(t.nombreEleves)} élèves',
            icon: Icons.payments_outlined,
            color: _Tw.indigo600,
            bg: const Color(0xFFEEF2FF),
          ),
          const SizedBox(height: 10),
          _KpiCard(
            loading: _loading,
            label: 'Après personnalisations',
            value: _fmtMoney(t.montantPersonnalise),
            subtitle:
                '${_kNum.format(t.nombrePersonnalisations)} personnalisations · -${_fmtMoney(t.totalReduction)}',
            icon: Icons.trending_down,
            color: _Tw.purple600,
            bg: const Color(0xFFFAF5FF),
          ),
          const SizedBox(height: 10),
          _KpiCard(
            loading: _loading,
            label: 'Montant perçu',
            value: _fmtMoney(t.montantPercu),
            subtitle: 'Taux de recouvrement : ${t.tauxRecouvrement}%',
            icon: Icons.trending_up,
            color: _Tw.emerald600,
            bg: const Color(0xFFECFDF5),
          ),
          const SizedBox(height: 10),
          _KpiCard(
            loading: _loading,
            label: 'Reste à recouvrer',
            value: _fmtMoney(t.montantRestant),
            subtitle: '${100 - t.tauxRecouvrement}% du montant dû',
            icon: Icons.error_outline,
            color: _Tw.red600,
            bg: const Color(0xFFFEF2F2),
          ),
          const SizedBox(height: 16),

          // ── Graphiques (web L323-329) ──
          FadeSlideIn(
            delay: const Duration(milliseconds: 60),
            child: _EvolutionCard(monthly: _monthly, loading: _loading),
          ),
          const SizedBox(height: 16),
          FadeSlideIn(
            delay: const Duration(milliseconds: 100),
            child: _ComparisonCard(levels: _levels, loading: _loading),
          ),
          const SizedBox(height: 16),
          FadeSlideIn(
            delay: const Duration(milliseconds: 140),
            child: _RecoveryCard(classes: top10, loading: _loading),
          ),
          const SizedBox(height: 16),
          FadeSlideIn(
            delay: const Duration(milliseconds: 180),
            child: _DonutCard(totals: t, loading: _loading),
          ),
          const SizedBox(height: 16),

          // ── Tableau récapitulatif par niveau (web L331-444) ──
          FadeSlideIn(
            delay: const Duration(milliseconds: 220),
            child: _LevelTableCard(
              levels: _levels,
              totals: t,
              classCount: _allClasses.length,
              expanded: _expandedLevel,
              onToggle: (String code) =>
                  setState(() => _expandedLevel = _expandedLevel == code ? null : code),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Carte KPI (web KpiCard L449-459 : icône en pastille, label gris, valeur XL,
// sous-titre 10px)
// ─────────────────────────────────────────────────────────────────────────────
class _KpiCard extends StatelessWidget {
  const _KpiCard({
    required this.loading,
    required this.label,
    required this.value,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.bg,
  });

  final bool loading;
  final String label;
  final String value;
  final String subtitle;
  final IconData icon;
  final Color color;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 18, color: color),
          ),
          const SizedBox(height: 10),
          Text(
            label,
            style: const TextStyle(fontSize: 11, color: _Tw.slate500),
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              loading ? '—' : value,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: _Tw.slate900,
                letterSpacing: -0.4,
              ),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            subtitle,
            style: const TextStyle(fontSize: 9.5, color: _Tw.slate400),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// « Évolution mensuelle des recettes » (web EvolutionChart L461-483) —
// axe scolaire Sep→Août, barres émeraude, valeur en k au-dessus.
// ─────────────────────────────────────────────────────────────────────────────
class _EvolutionCard extends StatelessWidget {
  const _EvolutionCard({required this.monthly, required this.loading});

  final List<_MonthlyPoint> monthly;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final num maxAmount = monthly.isEmpty
        ? 1
        : monthly.map((_MonthlyPoint m) => m.amount).reduce(
            (num a, num b) => a > b ? a : b);
    final double maxV = maxAmount <= 0 ? 1 : maxAmount.toDouble();
    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(Icons.trending_up, size: 16, color: _Tw.emerald600),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Évolution mensuelle des recettes',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: _Tw.slate700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (loading)
            const ShimmerBox(width: double.infinity, height: 180, radius: 12)
          else
            SizedBox(
              height: 170,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  for (final _MonthlyPoint m in monthly)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: <Widget>[
                            Text(
                              m.amount > 0
                                  ? '${(m.amount / 1000).round()}k'
                                  : '',
                              style: const TextStyle(
                                fontSize: 8,
                                fontWeight: FontWeight.w800,
                                color: _Tw.slate500,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Expanded(
                              child: Align(
                                alignment: Alignment.bottomCenter,
                                child: TweenAnimationBuilder<double>(
                                  tween: Tween<double>(
                                      begin: 0,
                                      end: (m.amount / maxV).clamp(0.02, 1.0).toDouble()),
                                  duration: HelmMotion.slow,
                                  curve: HelmMotion.ease,
                                  builder: (BuildContext c, double t, _) =>
                                      FractionallySizedBox(
                                    heightFactor: t,
                                    child: Container(
                                      decoration: const BoxDecoration(
                                        gradient: LinearGradient(
                                          begin: Alignment.bottomCenter,
                                          end: Alignment.topCenter,
                                          colors: <Color>[
                                            _Tw.emerald500,
                                            _Tw.emerald400,
                                          ],
                                        ),
                                        borderRadius: BorderRadius.vertical(
                                            top: Radius.circular(4)),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              m.month,
                              style: const TextStyle(
                                fontSize: 8,
                                color: _Tw.slate400,
                              ),
                            ),
                          ],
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
}

// ─────────────────────────────────────────────────────────────────────────────
// « Comparaison par niveau » (web ComparisonChart L485-515) — 4 segments par
// ligne (Dû / Personnalisé / Perçu / Restant) + légende.
// ─────────────────────────────────────────────────────────────────────────────
class _ComparisonCard extends StatelessWidget {
  const _ComparisonCard({required this.levels, required this.loading});

  final List<_LevelAgg> levels;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    num maxV = 1;
    for (final _LevelAgg l in levels) {
      for (final num v in <num>[
        l.montantTotalDu,
        l.montantPersonnalise,
        l.montantPercu,
        l.montantRestant,
      ]) {
        if (v > maxV) maxV = v;
      }
    }
    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(Icons.school, size: 16, color: Color(0xFF2563EB)),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Comparaison par niveau',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: _Tw.slate700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (loading)
            const ShimmerBox(width: double.infinity, height: 120, radius: 12)
          else if (levels.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text(
                  'Aucune donnée disponible',
                  style: TextStyle(fontSize: 12, color: _Tw.slate400),
                ),
              ),
            )
          else
            Column(
              children: <Widget>[
                for (final _LevelAgg l in levels) ...<Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          l.levelLabel,
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: _Tw.slate700,
                          ),
                        ),
                      ),
                      Text(
                        '${(l.montantPercu / 1000).round()}k / ${(l.montantPersonnalise / 1000).round()}k',
                        style: const TextStyle(
                            fontSize: 10, color: _Tw.slate500),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: <Widget>[
                      _bar(l.montantTotalDu / maxV, _Tw.indigo400,
                          const BorderRadius.horizontal(left: Radius.circular(6))),
                      _bar(l.montantPersonnalise / maxV, _Tw.purple400, null),
                      _bar(l.montantPercu / maxV, _Tw.emerald400, null),
                      _bar(l.montantRestant / maxV, _Tw.orange400,
                          const BorderRadius.horizontal(right: Radius.circular(6))),
                    ],
                  ),
                  const SizedBox(height: 10),
                ],
                Row(
                  children: <Widget>[
                    _legend(_Tw.indigo400, 'Dû'),
                    _legend(_Tw.purple400, 'Personnalisé'),
                    _legend(_Tw.emerald400, 'Perçu'),
                    _legend(_Tw.orange400, 'Restant'),
                  ],
                ),
              ],
            ),
        ],
      ),
    );
  }

  static Widget _bar(num ratio, Color color, BorderRadius? radius) {
    final double t = ratio <= 0 ? 0 : (ratio > 1 ? 1 : ratio.toDouble());
    return Expanded(
      child: Container(
        height: 18,
        margin: const EdgeInsets.symmetric(horizontal: 1),
        decoration: BoxDecoration(
          color: _Tw.slate100,
          borderRadius:
              radius ?? const BorderRadius.all(Radius.circular(2)),
        ),
        child: Align(
          alignment: Alignment.centerLeft,
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 0, end: t),
            duration: HelmMotion.slow,
            curve: HelmMotion.ease,
            builder: (BuildContext c, double v, _) => FractionallySizedBox(
              widthFactor: v,
              child: Container(
                decoration: BoxDecoration(
                  color: color,
                  borderRadius:
                      radius ?? const BorderRadius.all(Radius.circular(2)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static Widget _legend(Color color, String label) {
    return Expanded(
      child: Row(
        children: <Widget>[
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 9, color: _Tw.slate500),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// « Recouvrement par classe (top 10 à risque) » (web RecoveryChart L517-535)
// ─────────────────────────────────────────────────────────────────────────────
class _RecoveryCard extends StatelessWidget {
  const _RecoveryCard({required this.classes, required this.loading});

  final List<_ClassAgg> classes;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(Icons.error_outline, size: 16, color: _Tw.orange600),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Recouvrement par classe (top 10 à risque)',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: _Tw.slate700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (loading)
            const ShimmerBox(width: double.infinity, height: 120, radius: 12)
          else if (classes.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: Text(
                  'Aucune donnée disponible',
                  style: TextStyle(fontSize: 12, color: _Tw.slate400),
                ),
              ),
            )
          else
            Column(
              children: <Widget>[
                for (final _ClassAgg c in classes)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: <Widget>[
                        SizedBox(
                          width: 86,
                          child: Text(
                            c.className,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 10,
                              color: _Tw.slate600,
                            ),
                          ),
                        ),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: Container(
                              height: 14,
                              color: _Tw.slate100,
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: TweenAnimationBuilder<double>(
                                  tween: Tween<double>(
                                    begin: 0,
                                    end:
                                        (c.tauxRecouvrement / 100).clamp(0.02, 1.0).toDouble(),
                                  ),
                                  duration: HelmMotion.slow,
                                  curve: HelmMotion.ease,
                                  builder: (BuildContext cc, double t, _) =>
                                      FractionallySizedBox(
                                    widthFactor: t,
                                    child: Container(
                                      color: c.tauxRecouvrement >= 80
                                          ? _Tw.emerald500
                                          : c.tauxRecouvrement >= 50
                                              ? const Color(0xFFF59E0B)
                                              : _Tw.red500,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 34,
                          child: Text(
                            '${c.tauxRecouvrement}%',
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: _Tw.slate700,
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
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Donut « Répartition Perçu / Restant » (web DistributionDonut L537-563)
// ─────────────────────────────────────────────────────────────────────────────
class _DonutCard extends StatelessWidget {
  const _DonutCard({required this.totals, required this.loading});

  final _Totals totals;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final num percu = totals.montantPercu;
    final num restant = totals.montantRestant;
    final num total = percu + restant;
    final double percuRatio = total > 0
        ? (percu / total).clamp(0.0, 1.0).toDouble()
        : 0.0;
    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(Icons.account_balance_wallet,
                  size: 16, color: _Tw.indigo600),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Répartition Perçu / Restant',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: _Tw.slate700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              SizedBox(
                width: 128,
                height: 128,
                child: loading
                    ? const ShimmerBox(width: 128, height: 128, radius: 64)
                    : CustomPaint(
                        painter: _DonutPainter(percuRatio: percuRatio),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                '${totals.tauxRecouvrement}%',
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: _Tw.emerald600,
                                ),
                              ),
                              const Text(
                                'RECOUVREMENT',
                                style: TextStyle(
                                  fontSize: 7,
                                  color: _Tw.slate400,
                                  letterSpacing: 0.6,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    _legendRow(_Tw.emerald500, 'Perçu', _fmtMoney(percu)),
                    const SizedBox(height: 10),
                    _legendRow(_Tw.orange400, 'Restant', _fmtMoney(restant)),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static Widget _legendRow(Color color, String label, String value) {
    return Row(
      children: <Widget>[
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          label,
          style: const TextStyle(fontSize: 11.5, color: _Tw.slate500),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: color == _Tw.emerald500 ? _Tw.emerald600 : _Tw.orange700,
            ),
          ),
        ),
      ],
    );
  }
}

class _DonutPainter extends CustomPainter {
  const _DonutPainter({required this.percuRatio});

  final double percuRatio;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = Offset(size.width / 2, size.height / 2);
    final double radius = size.width / 2 - 9;
    final Paint base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 18
      ..color = _Tw.orange400;
    canvas.drawCircle(center, radius, base);
    if (percuRatio > 0) {
      final Rect rect = Rect.fromCircle(center: center, radius: radius);
      final Paint arc = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 18
        ..strokeCap = StrokeCap.round
        ..color = _Tw.emerald500;
      canvas.drawArc(rect, -3.14159 / 2, 2 * 3.14159 * percuRatio, false, arc);
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter oldDelegate) =>
      oldDelegate.percuRatio != percuRatio;
}

// ─────────────────────────────────────────────────────────────────────────────
// Tableau « Récapitulatif par niveau scolaire » (web L331-444) — colonnes
// Niveau | Élèves | Dû (standard) | Personnalisé | Réduction | Perçu |
// Restant | Taux | Classes — lignes de classes dépliables + TOTAL.
// ─────────────────────────────────────────────────────────────────────────────
class _LevelTableCard extends StatelessWidget {
  const _LevelTableCard({
    required this.levels,
    required this.totals,
    required this.classCount,
    required this.expanded,
    required this.onToggle,
  });

  final List<_LevelAgg> levels;
  final _Totals totals;
  final int classCount;
  final String? expanded;
  final ValueChanged<String> onToggle;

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
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // En-tête sombre (web : gradient slate-800 → slate-600).
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: <Color>[Color(0xFF1E293B), Color(0xFF475569)],
              ),
            ),
            child: Row(
              children: <Widget>[
                const Icon(Icons.school, size: 15, color: Colors.white),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Récapitulatif par niveau scolaire',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Ligne d'en-têtes de colonnes.
          Container(
            color: _Tw.slate50,
            padding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: const Row(
              children: <Widget>[
                Expanded(flex: 3, child: _HeadCell('Niveau')),
                Expanded(flex: 2, child: _HeadCell('Élèves', right: true)),
                Expanded(flex: 4, child: _HeadCell('Dû (standard)', right: true)),
                Expanded(flex: 4, child: _HeadCell('Personnalisé', right: true)),
                Expanded(flex: 4, child: _HeadCell('Réduction', right: true)),
              ],
            ),
          ),
          Container(
            color: _Tw.slate50,
            padding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: const Row(
              children: <Widget>[
                Expanded(flex: 3, child: _HeadCell('')),
                Expanded(flex: 2, child: _HeadCell('')),
                Expanded(flex: 4, child: _HeadCell('Perçu', right: true)),
                Expanded(flex: 4, child: _HeadCell('Restant', right: true)),
                Expanded(flex: 4, child: _HeadCell('Taux', right: true)),
                Expanded(flex: 2, child: _HeadCell('Classes', center: true)),
              ],
            ),
          ),
          if (levels.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 32, horizontal: 16),
              child: Column(
                children: <Widget>[
                  Icon(Icons.school, size: 40, color: _Tw.slate400),
                  SizedBox(height: 10),
                  Text(
                    'Aucune donnée financière disponible.',
                    style: TextStyle(fontSize: 12.5, color: _Tw.slate500),
                  ),
                ],
              ),
            )
          else
            for (final _LevelAgg lvl in levels) ...<Widget>[
              InkWell(
                onTap: () => onToggle(lvl.levelCode),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 10),
                  decoration: const BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: _Tw.slate100),
                    ),
                  ),
                  child: Column(
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            flex: 3,
                            child: Row(
                              children: <Widget>[
                                Icon(
                                  expanded == lvl.levelCode
                                      ? Icons.expand_more
                                      : Icons.chevron_right,
                                  size: 15,
                                  color: _Tw.slate600,
                                ),
                                const SizedBox(width: 4),
                                Container(
                                  width: 10,
                                  height: 10,
                                  decoration: BoxDecoration(
                                    color: _kLevelColors[lvl.levelCode] ??
                                        _Tw.slate400,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Expanded(
                                  child: Text(
                                    lvl.levelLabel,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                      color: _Tw.slate900,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          _Cell(_kNum.format(lvl.nombreEleves), flex: 2),
                          _Cell(_fmtMoney(lvl.montantTotalDu),
                              flex: 4, color: _Tw.indigo600),
                          _Cell(_fmtMoney(lvl.montantPersonnalise),
                              flex: 4, color: _Tw.purple600),
                          _Cell(_fmtMoney(lvl.totalReduction),
                              flex: 4, color: _Tw.red600),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: <Widget>[
                          const Spacer(flex: 5),
                          _Cell(_fmtMoney(lvl.montantPercu),
                              flex: 4, color: _Tw.emerald600, bold: true),
                          _Cell(_fmtMoney(lvl.montantRestant),
                              flex: 4, color: _Tw.orange600, bold: true),
                          Expanded(
                            flex: 4,
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: _TauxBadge(taux: lvl.tauxRecouvrement),
                            ),
                          ),
                          Expanded(
                            flex: 2,
                            child: Text(
                              '${lvl.classes.length}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 11,
                                color: _Tw.slate500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              // Lignes de classes dépliables (web L375-389).
              if (expanded == lvl.levelCode)
                for (final _ClassAgg cls in lvl.classes)
                  Container(
                    color: _Tw.slate50,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 7),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          flex: 4,
                          child: Padding(
                            padding: const EdgeInsets.only(left: 26),
                            child: Text(
                              '↳ ${cls.className}',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                color: _Tw.slate600,
                              ),
                            ),
                          ),
                        ),
                        _Cell('${cls.effectif}', flex: 2, dim: true),
                        _Cell(_fmtMoney(cls.montantPercu),
                            flex: 4, dim: true),
                        _Cell(_fmtMoney(cls.montantRestant),
                            flex: 4, dim: true),
                        Expanded(
                          flex: 4,
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: Text(
                              cls.nombrePersonnalisations > 0
                                  ? '${cls.nombrePersonnalisations} perso.'
                                  : '',
                              style: const TextStyle(
                                fontSize: 9,
                                color: _Tw.purple600,
                              ),
                            ),
                          ),
                        ),
                        const Expanded(flex: 2, child: SizedBox()),
                      ],
                    ),
                  ),
            ],
          // Ligne TOTAL (web tfoot L394-406).
          Container(
            color: _Tw.slate50,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            child: Column(
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const Expanded(
                      flex: 3,
                      child: Text(
                        'TOTAL',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: _Tw.slate900,
                        ),
                      ),
                    ),
                    _Cell(_kNum.format(totals.nombreEleves),
                        flex: 2, bold: true),
                    _Cell(_fmtMoney(totals.montantTotalDu),
                        flex: 4, color: _Tw.indigo600, bold: true),
                    _Cell(_fmtMoney(totals.montantPersonnalise),
                        flex: 4, color: _Tw.purple600, bold: true),
                    _Cell(_fmtMoney(totals.totalReduction),
                        flex: 4, color: _Tw.red600, bold: true),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  children: <Widget>[
                    const Spacer(flex: 5),
                    _Cell(_fmtMoney(totals.montantPercu),
                        flex: 4, color: _Tw.emerald600, bold: true),
                    _Cell(_fmtMoney(totals.montantRestant),
                        flex: 4, color: _Tw.orange600, bold: true),
                    Expanded(
                      flex: 4,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: Text(
                          '${totals.tauxRecouvrement}%',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: _Tw.slate900,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: Text(
                        '$classCount',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: _Tw.slate500,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HeadCell extends StatelessWidget {
  const _HeadCell(this.label, {this.right = false, this.center = false});

  final String label;
  final bool right;
  final bool center;

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      textAlign: right ? TextAlign.right : (center ? TextAlign.center : TextAlign.left),
      style: const TextStyle(
        fontSize: 9.5,
        fontWeight: FontWeight.w700,
        color: _Tw.slate600,
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell(this.text, {required this.flex, this.color, this.bold = false, this.dim = false});

  final String text;
  final int flex;
  final Color? color;
  final bool bold;
  final bool dim;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      flex: flex,
      child: Text(
        text,
        textAlign: TextAlign.right,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: dim ? 10.5 : 11,
          fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
          color: color ?? (dim ? _Tw.slate500 : _Tw.slate700),
        ),
      ),
    );
  }
}

class _TauxBadge extends StatelessWidget {
  const _TauxBadge({required this.taux});

  final num taux;

  @override
  Widget build(BuildContext context) {
    final Color bg;
    final Color fg;
    if (taux >= 80) {
      bg = const Color(0xFFD1FAE5);
      fg = const Color(0xFF047857);
    } else if (taux >= 50) {
      bg = const Color(0xFFFEF3C7);
      fg = _Tw.amber700;
    } else {
      bg = const Color(0xFFFEE2E2);
      fg = _Tw.red700;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        '$taux%',
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          color: fg,
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Repository privé — mêmes endpoints NestJS que la web-app (sans /api)
// ═══════════════════════════════════════════════════════════════════════════
class _DashboardRepository {
  _DashboardRepository(Dio? dio) : _dio = dio;

  Dio? _dio;

  void attach(Dio dio) => _dio = dio;

  Dio get dio {
    final Dio? d = _dio;
    if (d == null) {
      throw StateError('Dio non attaché au repository finances');
    }
    return d;
  }

  // GET /finance/reports/kpi?academicYearId=…
  Future<Map<String, dynamic>?> kpi(String yearId) async {
    final Map<String, dynamic>? data = await _get(
      '/finance/reports/kpi',
      query: <String, dynamic>{'academicYearId': yearId},
    );
    return data;
  }

  // GET /finance/accounts?academicYearId=…&exportAll=true (web getStudentAccounts)
  Future<List<Map<String, dynamic>>> studentAccounts(String yearId) async {
    final dynamic data = await _getRaw(
      '/finance/accounts',
      query: <String, dynamic>{'academicYearId': yearId, 'exportAll': 'true'},
    );
    return _asList(data)
        .whereType<Map<String, dynamic>>()
        .toList();
  }

  // GET /finance/fee-structures/overrides?academicYearId=…&limit=10000
  Future<List<_Override>> overrides(String yearId) async {
    final dynamic data = await _getRaw(
      '/finance/fee-structures/overrides',
      query: <String, dynamic>{'academicYearId': yearId, 'limit': '10000'},
    );
    final List<dynamic> list = _asList(data);
    return list
        .whereType<Map<String, dynamic>>()
        .map(_Override.fromJson)
        .toList();
  }

  // GET /finance/reports/monthly-encaissements?academicYearId=…
  // (écart documenté : le web laisse l'axe Sep→Août à zéro ; le mobile remplit
  //  le même axe avec les montants réels groupés par mois YYYY-MM).
  Future<List<_MonthlyPoint>> monthlyEncaissements(String yearId) async {
    const List<String> axis = <String>[
      'Sep', 'Oct', 'Nov', 'Déc', 'Jan', 'Fév', 'Mar', 'Avr', 'Mai', 'Juin',
      'Juil', 'Aoû',
    ];
    final dynamic data = await _getRaw(
      '/finance/reports/monthly-encaissements',
      query: <String, dynamic>{'academicYearId': yearId},
    );
    final Map<String, num> byKey = <String, num>{};
    for (final dynamic row in _asList(data)) {
      if (row is Map<String, dynamic>) {
        final String month = '${row['month'] ?? ''}';
        final num total = row['total'] is num ? row['total'] as num : 0;
        if (month.length >= 7) byKey[month.substring(5, 7)] = total;
      }
    }
    // Axe scolaire : septembre (09) → août (08) de l'année suivante.
    final List<_MonthlyPoint> out = <_MonthlyPoint>[];
    for (int m = 9; m <= 12; m++) {
      out.add(_MonthlyPoint(
        month: axis[m - 9],
        amount: byKey[m.toString().padLeft(2, '0')] ?? 0,
      ));
    }
    for (int m = 1; m <= 8; m++) {
      out.add(_MonthlyPoint(
        month: axis[m + 3],
        amount: byKey[m.toString().padLeft(2, '0')] ?? 0,
      ));
    }
    return out;
  }

  // Année académique active de secours — GET /academic-years/current
  Future<String?> activeYearId() async {
    final Map<String, dynamic>? data = await _get('/academic-years/current');
    if (data == null) return null;
    final Map<String, dynamic> node =
        data['year'] is Map<String, dynamic> ? data['year'] as Map<String, dynamic> : data;
    final String? id = (data['id'] ?? node['id'])?.toString();
    return (id == null || id.isEmpty) ? null : id;
  }

  static String messageOf(Object e) {
    if (e is DioException) {
      final dynamic data = e.response?.data;
      if (data is Map<String, dynamic>) {
        final dynamic msg = data['message'] ?? data['error'];
        if (msg != null && '$msg'.isNotEmpty) return '$msg';
      }
      return 'Erreur réseau (${e.response?.statusCode ?? 'connexion'}) — vérifiez la connexion puis réessayez.';
    }
    return 'Une erreur inattendue est survenue.';
  }

  // ── Bas niveau (pattern students_repository) ──
  Future<dynamic> _getRaw(
    String path, {
    Map<String, dynamic> query = const <String, dynamic>{},
  }) async {
    try {
      final Response<dynamic> res =
          await dio.get<dynamic>(path, queryParameters: _clean(query));
      return res.data;
    } catch (_) {
      return null; // échec silencieux — comme les catch(() => …) du web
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
      for (final String k in const <String>['items', 'data']) {
        final dynamic d = data[k];
        if (d is List) return d;
      }
    }
    return const <dynamic>[];
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Modèles privés (parsing JSON tolérant)
// ═══════════════════════════════════════════════════════════════════════════

/// Compte élève (GET /finance/accounts) — champs utilisés par l'agrégation
/// web L166-175 et L200-220 : student.schoolLevel.code, totalDue, totalPaid,
/// balance, studentId, inscription de l'année → classId / class.name.
class _StudentAccount {
  final String studentId;
  final num totalDue;
  final num totalPaid;
  final num balance;
  final String levelCode;
  final String classId;
  final String className;

  const _StudentAccount({
    required this.studentId,
    required this.totalDue,
    required this.totalPaid,
    required this.balance,
    required this.levelCode,
    required this.classId,
    required this.className,
  });

  factory _StudentAccount.fromJson(Map<String, dynamic> json, String yearId) {
    final Map<String, dynamic> student = json['student'] is Map<String, dynamic>
        ? json['student'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final Map<String, dynamic> level =
        student['schoolLevel'] is Map<String, dynamic>
            ? student['schoolLevel'] as Map<String, dynamic>
            : const <String, dynamic>{};
    // Inscription de l'année courante sinon la première (web L204).
    final dynamic enrollments = student['studentEnrollments'];
    String classId = '';
    String className = 'Sans classe';
    if (enrollments is List && enrollments.isNotEmpty) {
      dynamic picked;
      for (final dynamic e in enrollments) {
        if (e is Map<String, dynamic> &&
            '${e['academicYearId'] ?? ''}' == yearId) {
          picked = e;
          break;
        }
      }
      picked ??= enrollments.first;
      if (picked is Map<String, dynamic>) {
        classId = '${picked['classId'] ?? ''}';
        final dynamic cls = picked['class'];
        if (cls is Map<String, dynamic>) {
          classId = classId.isEmpty ? '${cls['id'] ?? ''}' : classId;
          className = '${cls['name'] ?? 'Sans classe'}';
        }
      }
    }
    return _StudentAccount(
      studentId: '${json['studentId'] ?? student['id'] ?? ''}',
      totalDue: _n(json['totalDue']),
      totalPaid: _n(json['totalPaid']),
      balance: _n(json['balance']),
      levelCode: _s(level['code']).toUpperCase(),
      classId: classId,
      className: className,
    );
  }
}

/// Personnalisation (GET /finance/fee-structures/overrides) — web L177-190 :
/// niveau via feeStructure.level.code || feeStructure.schoolLevel.code ||
/// student.schoolLevel.code ; réduction = max(0, totalAmount - customAmount).
class _Override {
  final String studentId;
  final String levelCode;
  final num originalAmount;
  final num customAmount;

  const _Override({
    required this.studentId,
    required this.levelCode,
    required this.originalAmount,
    required this.customAmount,
  });

  factory _Override.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> feeStructure =
        json['feeStructure'] is Map<String, dynamic>
            ? json['feeStructure'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final Map<String, dynamic> student =
        json['student'] is Map<String, dynamic>
            ? json['student'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final Map<String, dynamic> fsLevel =
        feeStructure['level'] is Map<String, dynamic>
            ? feeStructure['level'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final Map<String, dynamic> fsSchoolLevel =
        feeStructure['schoolLevel'] is Map<String, dynamic>
            ? feeStructure['schoolLevel'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final Map<String, dynamic> stLevel =
        student['schoolLevel'] is Map<String, dynamic>
            ? student['schoolLevel'] as Map<String, dynamic>
            : const <String, dynamic>{};
    String code = _s(fsLevel['code']);
    if (code.isEmpty) code = _s(fsSchoolLevel['code']);
    if (code.isEmpty) code = _s(stLevel['code']);
    return _Override(
      studentId: '${json['studentId'] ?? student['id'] ?? ''}',
      levelCode: code.toUpperCase(),
      originalAmount: _n(feeStructure['totalAmount']),
      customAmount: _n(json['customAmount']),
    );
  }
}

// ── Helpers de parsing tolérant ──
String _s(dynamic v) => v is String ? v : (v == null ? '' : '$v');

num _n(dynamic v, [num def = 0]) {
  if (v is num) return v;
  if (v is String) {
    final num? parsed = num.tryParse(v.replaceAll(' ', '').replaceAll(',', '.'));
    if (parsed != null) return parsed;
  }
  return def;
}
