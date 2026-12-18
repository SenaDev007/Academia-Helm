import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/auth/year_helpers.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'oversight_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Espace Directeur — réplique de `DirectorRiskDashboard.tsx` +
// `DropoutDashboard.tsx` (web, page /app/director/oversight).
//   2 volets : Risques scolaires (distribution par niveau, moyennes des 4
//   scores, recalcul, liste des élèves avec badges) et Décrochage (stats,
//   tendances, élèves signalés).
// ═══════════════════════════════════════════════════════════════════════════

const List<({String id, String label})> kOversightTabs =
    <({String id, String label})>[
  (id: 'risk', label: 'Risques scolaires'),
  (id: 'dropout', label: 'Décrochage'),
];

/// Couleurs par niveau de risque — palette du web.
const Map<String, ({Color bg, Color fg, String label})> kRiskLevels =
    <String, ({Color bg, Color fg, String label})>{
  'LOW': (bg: Color(0xFFECFDF5), fg: Color(0xFF059669), label: 'Faible'),
  'MODERATE': (bg: Color(0xFFFEF3C7), fg: Color(0xFF92400E), label: 'Modéré'),
  'HIGH': (bg: Color(0xFFFFEDD5), fg: Color(0xFF9A3412), label: 'Élevé'),
  'CRITICAL': (bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239), label: 'Critique'),
};

class OversightModuleScreen extends ConsumerStatefulWidget {
  const OversightModuleScreen({super.key});

  @override
  ConsumerState<OversightModuleScreen> createState() =>
      _OversightModuleScreenState();
}

class _OversightModuleScreenState extends ConsumerState<OversightModuleScreen> {
  OversightRepository? _repo;
  String _tab = 'risk';
  bool _loading = true;
  bool _recalculating = false;
  OversightData? _data;
  bool _autoRecalcDone = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final AuthState auth = ref.read(authControllerProvider);
    final String? tenantId = auth.tenant?.id;
    final String? yearId = academicYearIdFrom(ref) ?? auth.tenant?.academicYearId;
    if (tenantId == null ||
        tenantId.isEmpty ||
        yearId == null ||
        yearId.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    _repo ??= OversightRepository(ref.read(apiClientProvider).dio);
    final OversightData data =
        await _repo!.load(tenantId: tenantId, academicYearId: yearId);
    if (!mounted) return;
    setState(() {
      _data = data;
      _loading = false;
    });
    // ⭐ 2026-12-18 — AUTO-RECALCUL (parité web DirectorRiskDashboard) : si
    //    aucun score n'est encore calculé pour le périmètre, un recalcul est
    //    déclenché AUTOMATIQUEMENT à l'ouverture (une seule fois par session
    //    de page) — l'espace directeur se remplit sans clic.
    if (!_autoRecalcDone &&
        tenantId.isNotEmpty &&
        yearId.isNotEmpty &&
        (data.dashboard?.total ?? 0) == 0 &&
        !_recalculating) {
      _autoRecalcDone = true;
      await _recalculate(silent: true);
    }
  }

  Future<void> _recalculate({bool silent = false}) async {
    final OversightRepository? repo = _repo;
    final String? tenantId = ref.read(authControllerProvider).tenant?.id;
    final String? yearId =
        academicYearIdFrom(ref) ?? ref.read(authControllerProvider).tenant?.academicYearId;
    if (repo == null || tenantId == null || yearId == null || _recalculating) return;
    setState(() => _recalculating = true);
    try {
      await repo.recalculate(tenantId, yearId);
      await _load();
      if (!mounted) return;
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('✅ Scores de risque recalculés.',
              style: TextStyle(fontSize: 12.5)),
        ));
      }
    } catch (e) {
      if (!mounted) return;
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Recalcul impossible : $e',
              style: const TextStyle(fontSize: 12.5)),
          backgroundColor: HelmPalette.crimson600,
        ));
      }
    } finally {
      if (mounted) setState(() => _recalculating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'Espace Directeur — Surveillance',
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 3),
              const Text(
                'Scores de risque et détection du décrochage scolaire',
                style: TextStyle(
                    fontSize: 11.5, color: HelmPalette.graphite500),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ── Onglets ──
        SizedBox(
          height: 38,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: kOversightTabs.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (BuildContext context, int i) {
              final ({String id, String label}) t = kOversightTabs[i];
              final bool active = t.id == _tab;
              return Material(
                color: active ? HelmPalette.navySite : Colors.white,
                borderRadius: BorderRadius.circular(19),
                child: InkWell(
                  onTap: () => setState(() => _tab = t.id),
                  borderRadius: BorderRadius.circular(19),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(19),
                      border: Border.all(
                        color: active
                            ? HelmPalette.navySite
                            : HelmPalette.navySite.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Text(
                      t.label,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight:
                            active ? FontWeight.w800 : FontWeight.w600,
                        color:
                            active ? Colors.white : HelmPalette.graphite700,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),

        Expanded(
          child: _loading
              ? ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  children: <Widget>[
                    for (int i = 0; i < 5; i++) ...<Widget>[
                      const ShimmerBox(
                          width: double.infinity, height: 70, radius: 12),
                      const SizedBox(height: 8),
                    ],
                  ],
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: _TabBody(state: this),
                ),
        ),
      ],
    );
  }
}

class _TabBody extends StatelessWidget {
  const _TabBody({required this.state});

  final _OversightModuleScreenState state;

  @override
  Widget build(BuildContext context) {
    switch (state._tab) {
      case 'dropout':
        return _DropoutTab(state: state);
      default:
        return _RiskTab(state: state);
    }
  }
}

// ─── Volet Risques scolaires ────────────────────────────────────────────────

class _RiskTab extends StatelessWidget {
  const _RiskTab({required this.state});

  final _OversightModuleScreenState state;

  @override
  Widget build(BuildContext context) {
    final OversightData? data = state._data;
    final RiskDashboard? dash = data?.dashboard;
    final List<RiskStudent> students = data?.students ?? const <RiskStudent>[];
    if (dash == null && students.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: const <Widget>[
          _EmptyCard(
            message:
                'Scores de risque indisponibles. Lancez un recalcul ou '
                'attendez le calcul automatique trimestriel.',
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        GradientButton(
          label: state._recalculating
              ? 'Recalcul en cours…'
              : 'Recalculer les scores',
          icon: Icons.refresh,
          height: 44,
          onPressed: state._recalculating ? null : () => state._recalculate(),
        ),
        const SizedBox(height: 12),

        // Distribution par niveau (miroir byLevel du web)
        if (dash != null) ...<Widget>[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('${dash.total} élève(s) évalué(s)',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.graphite900,
                    )),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    _LevelCell(
                        level: 'LOW', value: dash.low, label: 'Faible'),
                    _LevelCell(
                        level: 'MODERATE',
                        value: dash.moderate,
                        label: 'Modéré'),
                    _LevelCell(
                        level: 'HIGH', value: dash.high, label: 'Élevé'),
                    _LevelCell(
                        level: 'CRITICAL',
                        value: dash.critical,
                        label: 'Critique'),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        'Moyennes — Conduite ${_f(dash.avgConduct)} · '
                        'Pédagogie ${_f(dash.avgPedagogy)} · '
                        'Assiduité ${_f(dash.avgAttendance)} · '
                        'Total ${_f(dash.avgTotal)}',
                        style: const TextStyle(
                            fontSize: 10.5,
                            height: 1.4,
                            color: HelmPalette.graphite500),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${dash.dropoutCount} élève(s) signalé(s) en risque de '
                  'décrochage',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF9A3412),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],

        const Text(
          'ÉLÈVES À RISQUE',
          style: TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w900,
            color: HelmPalette.graphite500,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 8),
        if (students.isEmpty)
          const _EmptyCard(message: 'Aucun score de risque calculé.')
        else
          ...students.map(_RiskStudentTile.new),
      ],
    );
  }
}

class _LevelCell extends StatelessWidget {
  const _LevelCell({
    required this.level,
    required this.value,
    required this.label,
  });

  final String level;
  final int value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final ({Color bg, Color fg, String label}) style = kRiskLevels[level]!;
    return Expanded(
      child: Container(
        margin: const EdgeInsets.only(right: 6),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: style.bg,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          children: <Widget>[
            Text('$value',
                style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                    color: style.fg)),
            Text(label,
                style: TextStyle(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w700,
                    color: style.fg)),
          ],
        ),
      ),
    );
  }
}

class _RiskStudentTile extends StatelessWidget {
  const _RiskStudentTile(this.s);

  final RiskStudent s;

  @override
  Widget build(BuildContext context) {
    final ({Color bg, Color fg, String label}) style =
        kRiskLevels[s.riskLevel] ?? kRiskLevels['LOW']!;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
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
              Expanded(
                child: Text(
                  s.studentName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: style.bg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${style.label} · ${s.totalScore}',
                  style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w900,
                      color: style.fg),
                ),
              ),
            ],
          ),
          Text(
            [s.className, s.studentMatricule]
                .whereType<String>()
                .join(' • '),
            style: const TextStyle(
                fontSize: 10, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 4),
          Text(
            'Conduite ${_f(s.conductScore)} · Pédagogie ${_f(s.pedagogyScore)} · '
            'Assiduité ${_f(s.attendanceScore)}'
            '${s.scoreDelta != null ? ' • Δ trimestre : ${s.scoreDelta! > 0 ? '+' : ''}${s.scoreDelta}' : ''}',
            style: const TextStyle(
                fontSize: 10, color: HelmPalette.graphite500),
          ),
          if (s.dropoutRiskFlag) ...<Widget>[
            const SizedBox(height: 5),
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0xFFFFEDD5),
                borderRadius: BorderRadius.circular(999),
              ),
              child: const Text(
                'Risque de décrochage',
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF9A3412),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ─── Volet Décrochage ───────────────────────────────────────────────────────

class _DropoutTab extends StatelessWidget {
  const _DropoutTab({required this.state});

  final _OversightModuleScreenState state;

  @override
  Widget build(BuildContext context) {
    final OversightData? data = state._data;
    final DropoutStats? stats = data?.dropoutStats;
    final List<RiskStudent> students =
        data?.dropoutStudents ?? const <RiskStudent>[];
    final List<DropoutTrend> trends = data?.trends ?? const <DropoutTrend>[];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: <Widget>[
        // Stats (champs défensifs)
        if (stats != null)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Row(
              children: <Widget>[
                _DropStat(label: 'Évalués', value: '${stats.total}'),
                _DropStat(label: 'À risque', value: '${stats.atRisk}'),
                _DropStat(label: 'Confirmés', value: '${stats.confirmed}'),
                _DropStat(label: 'Taux', value: '${stats.rate}%'),
              ],
            ),
          ),
        if (stats == null) ...<Widget>[
          const _EmptyCard(
            message:
                'Statistiques de décrochage indisponibles pour cette année.',
          ),
          const SizedBox(height: 10),
        ],

        // Tendances
        if (trends.isNotEmpty) ...<Widget>[
          const SizedBox(height: 14),
          const Text(
            'TENDANCES',
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w900,
              color: HelmPalette.graphite500,
              letterSpacing: 1.4,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Column(
              children: <Widget>[
                for (final DropoutTrend t in trends.take(8))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(t.label,
                              style: const TextStyle(
                                  fontSize: 11,
                                  color: HelmPalette.graphite700)),
                        ),
                        Text('${t.value}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF9A3412),
                            )),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],

        const SizedBox(height: 14),
        const Text(
          'ÉLÈVES SIGNALÉS',
          style: TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w900,
            color: HelmPalette.graphite500,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 8),
        if (students.isEmpty)
          const _EmptyCard(
              message: 'Aucun élève signalé en risque de décrochage.')
        else
          ...students.map(_RiskStudentTile.new),
      ],
    );
  }
}

class _DropStat extends StatelessWidget {
  const _DropStat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: <Widget>[
          Text(value,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w900,
                color: Color(0xFF9A3412),
              )),
          Text(label,
              style: const TextStyle(
                  fontSize: 9, color: HelmPalette.graphite500)),
        ],
      ),
    );
  }
}

// ─── Utilitaires ────────────────────────────────────────────────────────────

class _EmptyCard extends StatelessWidget {
  const _EmptyCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontSize: 11.5,
          color: HelmPalette.graphite500,
          height: 1.45,
        ),
      ),
    );
  }
}

String _f(num? v) {
  if (v == null) return '—';
  final double d = v.toDouble();
  return d == d.truncateToDouble()
      ? d.toInt().toString()
      : d.toStringAsFixed(1);
}
