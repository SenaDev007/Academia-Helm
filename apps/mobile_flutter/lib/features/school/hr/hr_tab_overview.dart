import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Tableau de bord » (HROverview.tsx web).
//   • GET /hr/overview/dashboard
//   KPIs : Effectif Total (+ ens./admin), En attente signature (contrats),
//   Masse Salariale (dernier mois validé), Charges Sociales (CNSS estimées)
//   + Évolution de la masse salariale (6 derniers mois) + Alertes ORION RH.
// ═══════════════════════════════════════════════════════════════════════════

class HrOverviewTab extends ConsumerStatefulWidget {
  const HrOverviewTab({super.key});

  @override
  ConsumerState<HrOverviewTab> createState() => _HrOverviewTabState();
}

class _HrOverviewTabState extends ConsumerState<HrOverviewTab> {
  HrRepository? _repo;
  bool _loading = true;
  HrSnapshot? _snapshot;
  List<PayrollEvolutionPoint> _evolution = const <PayrollEvolutionPoint>[];
  List<Map<String, dynamic>> _orionAlerts = const <Map<String, dynamic>>[];
  int _maxEvolution = 1;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? tenantId = hrTenantId(ref);
      final String? yearId = hrAcademicYearId(ref);
      if (tenantId == null || tenantId.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      _repo ??= HrRepository(ref.read(apiClientProvider).dio);
      final Map<String, dynamic>? data = await _repo!.overviewDashboard(
          tenantId, yearId ?? '');
      if (!mounted) return;
      final Map<String, dynamic> snap = data?['snapshot'] is Map<String, dynamic>
          ? data!['snapshot'] as Map<String, dynamic>
          : const <String, dynamic>{};
      final List<PayrollEvolutionPoint> evolution =
          _asPoints(data?['evolution']);
      num maxVal = 1;
      for (final PayrollEvolutionPoint p in evolution) {
        if (p.total > maxVal) maxVal = p.total;
      }
      setState(() {
        _snapshot = HrSnapshot.fromJson(snap);
        _evolution = evolution;
        _maxEvolution = maxVal <= 0 ? 1 : maxVal.toInt();
        _orionAlerts = data?['orionAlerts'] is List
            ? (data!['orionAlerts'] as List)
                .whereType<Map<String, dynamic>>()
                .toList()
            : const <Map<String, dynamic>>[];
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<PayrollEvolutionPoint> _asPoints(dynamic raw) {
    final List<dynamic> list = raw is List ? raw : const <dynamic>[];
    return list
        .whereType<Map<String, dynamic>>()
        .map(PayrollEvolutionPoint.fromJson)
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 4; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 74, radius: 14),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    final HrSnapshot snap = _snapshot ??
        const HrSnapshot(
          totalStaff: 0,
          totalTeachers: 0,
          totalAdmin: 0,
          monthlyPayroll: 0,
          cnssCharges: 0,
          leaveCount: 0,
          pendingSignatureContracts: 0,
        );
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── KPIs (mapping exact HROverview.tsx) ──
          Row(
            children: <Widget>[
              Expanded(
                child: HrStatCard(
                  label: 'Effectif Total',
                  value: '${snap.totalStaff}',
                  sub: '${snap.totalTeachers} ens. · ${snap.totalAdmin} admin',
                  icon: Icons.groups_2,
                  bg: const Color(0xFFEFF6FF),
                  fg: const Color(0xFF1D4ED8),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HrStatCard(
                  label: 'En attente signature',
                  value: '${snap.pendingSignatureContracts}',
                  sub: 'Contrats non signés',
                  icon: Icons.draw_outlined,
                  bg: const Color(0xFFFEF3C7),
                  fg: const Color(0xFFB45309),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: HrStatCard(
                  label: 'Masse Salariale',
                  value: hrMoney(snap.monthlyPayroll),
                  sub: 'Dernier mois validé',
                  icon: Icons.payments_outlined,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HrStatCard(
                  label: 'Charges Sociales',
                  value: hrMoney(snap.cnssCharges),
                  sub: 'Cotisations CNSS estimées',
                  icon: Icons.shield_outlined,
                  bg: const Color(0xFFF5F3FF),
                  fg: const Color(0xFF6D28D9),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // ── Évolution de la masse salariale (6 derniers mois) ──
          HrSectionHeader(title: 'Évolution de la masse salariale'),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: _evolution.isEmpty
                ? const Text(
                    'Aucune paie validée pour l\u2019instant — l\u2019historique '
                    'se remplira au fil des périodes clôturées.',
                    style: TextStyle(
                        fontSize: 11.5, color: HelmPalette.graphite500),
                  )
                : Column(
                    children: <Widget>[
                      for (final PayrollEvolutionPoint p in _evolution)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            children: <Widget>[
                              SizedBox(
                                width: 64,
                                child: Text(
                                  p.month ?? '—',
                                  style: const TextStyle(
                                      fontSize: 9.5,
                                      color: HelmPalette.graphite500,
                                      fontWeight: FontWeight.w700),
                                ),
                              ),
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: LinearProgressIndicator(
                                    value: (p.total / _maxEvolution)
                                        .clamp(0.0, 1.0),
                                    minHeight: 8,
                                    backgroundColor: HelmPalette.mist,
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                        HelmPalette.navySite),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 96,
                                child: Text(
                                  hrMoney(p.total),
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    color: HelmPalette.graphite900,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 16),

          // ── Congés en cours (compteur du snapshot) ──
          HrSectionHeader(title: 'Congés & absences en cours'),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.event_busy,
                      size: 17, color: Color(0xFF1D4ED8)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${snap.leaveCount} demande(s) de congé enregistrée(s)',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.graphite900,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // ── Alertes ORION RH ──
          HrSectionHeader(title: 'Cockpit ORION & alertes IA'),
          if (_orionAlerts.isEmpty)
            const HrEmptyState(
              message:
                  'Aucune alerte ORION — la vigilance RH (contrats, fin de '
                  'période d\u2019essai, anniversaires de contrat) s\u2019affiche ici.',
              icon: Icons.psychology_alt_outlined,
            )
          else
            ..._orionAlerts.take(5).map(_OrionAlertTile.new),
        ],
      ),
    );
  }
}

class _OrionAlertTile extends StatelessWidget {
  const _OrionAlertTile(this.alert);

  final Map<String, dynamic> alert;

  @override
  Widget build(BuildContext context) {
    final String title = '${alert['title'] ?? alert['type'] ?? 'Alerte'}';
    final String message = '${alert['message'] ?? alert['description'] ?? ''}';
    final String severity =
        '${alert['severity'] ?? alert['level'] ?? 'INFO'}'.toUpperCase();
    final Color fg = severity == 'CRITICAL' || severity == 'HIGH'
        ? const Color(0xFFBE123C)
        : severity == 'MEDIUM' || severity == 'WARNING'
            ? const Color(0xFFB45309)
            : const Color(0xFF1D4ED8);
    final Color bg = severity == 'CRITICAL' || severity == 'HIGH'
        ? const Color(0xFFFFF1F2)
        : severity == 'MEDIUM' || severity == 'WARNING'
            ? const Color(0xFFFEF3C7)
            : const Color(0xFFEFF6FF);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(Icons.insights, size: 15, color: fg),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                if (message.isNotEmpty)
                  Text(
                    message,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 9.5, color: HelmPalette.graphite500),
                  ),
              ],
            ),
          ),
          HrStatusBadge(label: severity, bg: bg, fg: fg),
        ],
      ),
    );
  }
}
