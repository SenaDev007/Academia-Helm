import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Présences » (AttendanceWorkspace web).
//   • GET /hr/attendance?tenantId=
//   • GET /hr/attendance/statistics?tenantId=
//   Pointage du personnel du jour (heure d'arrivée/départ, statut) + stats.
// ═══════════════════════════════════════════════════════════════════════════

const Map<String, ({String label, Color bg, Color fg})> kAttendanceBadges =
    <String, ({String label, Color bg, Color fg})>{
  'PRESENT': (label: 'Présent', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'LATE': (label: 'En retard', bg: Color(0xFFFEF3C7), fg: Color(0xFF92400E)),
  'ABSENT': (label: 'Absent', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
  'EXCUSED': (label: 'Excusé', bg: Color(0xFFDBEAFE), fg: Color(0xFF1E40AF)),
  'LEAVE': (label: 'En congé', bg: Color(0xFFE0E7FF), fg: Color(0xFF3730A3)),
};

class HrAttendanceTab extends ConsumerStatefulWidget {
  const HrAttendanceTab({super.key});

  @override
  ConsumerState<HrAttendanceTab> createState() => _HrAttendanceTabState();
}

class _HrAttendanceTabState extends ConsumerState<HrAttendanceTab> {
  HrRepository? _repo;
  bool _loading = true;
  List<HrAttendance> _rows = const <HrAttendance>[];
  Map<String, dynamic>? _stats;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? tenantId = hrTenantId(ref);
      if (tenantId == null || tenantId.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      _repo ??= HrRepository(ref.read(apiClientProvider).dio);
      final List<HrAttendance> rows = await _repo!.attendance(tenantId);
      final Map<String, dynamic>? stats =
          await _repo!.attendanceStatistics(tenantId);
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _stats = stats;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  int _countStatus(String status) => _rows
      .where((HrAttendance r) => r.status.toUpperCase() == status)
      .length;

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 6; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 62, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Statistiques du pointage ──
          Row(
            children: <Widget>[
              Expanded(
                child: HrStatCard(
                  label: 'Présents',
                  value: '${_countStatus('PRESENT')}',
                  icon: Icons.check_circle_outline,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HrStatCard(
                  label: 'Retards',
                  value: '${_countStatus('LATE')}',
                  icon: Icons.schedule,
                  bg: const Color(0xFFFEF3C7),
                  fg: const Color(0xFFB45309),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HrStatCard(
                  label: 'Absents',
                  value: '${_countStatus('ABSENT')}',
                  icon: Icons.person_off_outlined,
                  bg: const Color(0xFFFFF1F2),
                  fg: const Color(0xFFBE123C),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          HrSectionHeader(
            title: 'Pointage du personnel',
            trailing: Text(
              '${_rows.length} entrée(s)',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),
          if (_rows.isEmpty)
            const HrEmptyState(
              message:
                  'Aucun pointage enregistré — les pointages (portail « Ma '
                  'Présence » avec géolocalisation) apparaissent ici.',
              icon: Icons.fact_check_outlined,
            )
          else
            ..._rows.take(50).map(_AttendanceTile.new),
        ],
      ),
    );
  }
}

class _AttendanceTile extends StatelessWidget {
  const _AttendanceTile(this.row);

  final HrAttendance row;

  String _fmtTime(String? iso) {
    if (iso == null || iso.isEmpty) return '—';
    if (iso.length >= 16) return iso.substring(11, 16);
    return iso;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: HelmPalette.navySite.withValues(alpha: 0.07),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.person_pin_circle_outlined,
                size: 15, color: HelmPalette.navySite),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  row.staffName ?? 'Collaborateur',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  '${hrDate(row.date)} · arrivée ${_fmtTime(row.checkIn)} · départ ${_fmtTime(row.checkOut)}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          hrBadge(kAttendanceBadges, row.status.toUpperCase()),
        ],
      ),
    );
  }
}
