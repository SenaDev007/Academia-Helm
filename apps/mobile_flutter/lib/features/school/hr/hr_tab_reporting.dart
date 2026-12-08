import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Rapports » (ReportingWorkspace web).
//   • GET /hr/overview/analytics?tenantId=&academicYearId=
//   Analytics RH consolidés : effectifs par catégorie, répartition par
//   département, turnover — lecture seule (l'impression se fait sur le web).
// ═══════════════════════════════════════════════════════════════════════════

class HrReportingTab extends ConsumerStatefulWidget {
  const HrReportingTab({super.key});

  @override
  ConsumerState<HrReportingTab> createState() => _HrReportingTabState();
}

class _HrReportingTabState extends ConsumerState<HrReportingTab> {
  HrRepository? _repo;
  bool _loading = true;
  Map<String, dynamic>? _analytics;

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
      final Map<String, dynamic>? analytics =
          await _repo!.overviewAnalytics(tenantId, yearId ?? '');
      if (!mounted) return;
      setState(() {
        _analytics = analytics;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Liste générique de séries « label: valeur » depuis la réponse analytics.
  List<(String, num)> _series(List<String> keys) {
    for (final String k in keys) {
      final dynamic v = _analytics?[k];
      if (v is List) {
        return v
            .whereType<Map<String, dynamic>>()
            .map(((Map<String, dynamic> row) {
          final String label = '${row['label'] ?? row['name'] ?? row['month'] ?? '—'}';
          final num value = row['value'] is num
              ? row['value'] as num
              : (row['count'] is num
                  ? row['count'] as num
                  : (row['total'] is num ? row['total'] as num : 0));
          return (label, value);
        }))
            .toList();
      }
      if (v is Map<String, dynamic>) {
        return v.entries.map(((MapEntry<String, dynamic> e) {
          final num value = e.value is num
              ? e.value as num
              : (num.tryParse('${e.value}') ?? 0);
          return (e.key, value);
        })).toList();
      }
    }
    return const <(String, num)>[];
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 4; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 150, radius: 14),
            const SizedBox(height: 10),
          ],
        ],
      );
    }
    final List<(String, num)> byRole =
        _series(<String>['staffByRoleType', 'byRoleType', 'staffByRole']);
    final List<(String, num)> byDepartment =
        _series(<String>['staffByDepartment', 'byDepartment']);
    final List<(String, num)> attendance =
        _series(<String>['attendanceRateByMonth', 'attendanceByMonth']);

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          HrSectionHeader(title: 'Effectifs par catégorie'),
          _SeriesCard(series: byRole, unit: ''),
          const SizedBox(height: 14),

          HrSectionHeader(title: 'Effectifs par département'),
          _SeriesCard(series: byDepartment, unit: ''),
          const SizedBox(height: 14),

          HrSectionHeader(title: 'Présence par mois'),
          _SeriesCard(series: attendance, unit: '%'),
          const SizedBox(height: 14),

          const HrEmptyState(
            message:
                'Rapports imprimables (annuaire, états de paie, CNSS) : '
                'générez-les depuis le module RH > Rapports du web.',
            icon: Icons.print_outlined,
          ),
        ],
      ),
    );
  }
}

class _SeriesCard extends StatelessWidget {
  const _SeriesCard({required this.series, this.unit = ''});

  final List<(String, num)> series;
  final String unit;

  @override
  Widget build(BuildContext context) {
    num maxVal = 1;
    for (final (String, num) s in series) {
      if (s.$2 > maxVal) maxVal = s.$2;
    }
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: series.isEmpty
          ? const Text(
              'Aucune donnée analytique pour cette année.',
              style: TextStyle(fontSize: 11.5, color: HelmPalette.graphite500),
            )
          : Column(
              children: <Widget>[
                for (final (String, num) s in series)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: <Widget>[
                        SizedBox(
                          width: 108,
                          child: Text(
                            s.$1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: HelmPalette.graphite500,
                            ),
                          ),
                        ),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: (s.$2 / maxVal).clamp(0.0, 1.0),
                              minHeight: 8,
                              backgroundColor: HelmPalette.mist,
                              valueColor: const AlwaysStoppedAnimation<Color>(
                                  HelmPalette.navySite),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 58,
                          child: Text(
                            '${s.$2}${unit.isEmpty ? '' : ' $unit'}',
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
    );
  }
}
