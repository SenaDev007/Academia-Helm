import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Présences » (AttendanceWorkspace web).
//   • GET   /hr/attendance?tenantId=&date=        — pointages du jour / historique
//   • GET   /hr/attendance/statistics?tenantId=   — statistiques
//   • POST  /hr/attendance                        — pointage d'un collaborateur
//   • PUT   /hr/attendance/:id                    — correction d'un pointage
// Le pointage du jour liste tout le personnel actif avec puces
// Présent / Retard / Absent / Demi-journée / Mission (comme le semainier web).
// ═══════════════════════════════════════════════════════════════════════════

const Map<String, ({String label, Color bg, Color fg})> kAttendanceBadges =
    <String, ({String label, Color bg, Color fg})>{
  'PRESENT': (label: 'Présent', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'LATE': (label: 'En retard', bg: Color(0xFFFEF3C7), fg: Color(0xFF92400E)),
  'ABSENT': (label: 'Absent', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
  'EXCUSED': (label: 'Excusé', bg: Color(0xFFDBEAFE), fg: HelmPalette.navy800),
  'LEAVE': (label: 'En congé', bg: Color(0xFFE0E7FF), fg: Color(0xFF3730A3)),
  'HALF_DAY': (label: 'Demi-journée', bg: Color(0xFFE0E7FF), fg: Color(0xFF3730A3)),
  'MISSION': (label: 'Mission', bg: Color(0xFFDBEAFE), fg: HelmPalette.navy800),
};

/// Puces de pointage rapide (statuts acceptés par RecordAttendanceDto).
const List<(String, String)> kQuickStatuses = <(String, String)>[
  ('PRESENT', 'Présent'),
  ('LATE', 'Retard'),
  ('ABSENT', 'Absent'),
  ('HALF_DAY', 'Demi-j.'),
  ('MISSION', 'Mission'),
];

class HrAttendanceTab extends ConsumerStatefulWidget {
  const HrAttendanceTab({super.key});

  @override
  ConsumerState<HrAttendanceTab> createState() => _HrAttendanceTabState();
}

class _HrAttendanceTabState extends ConsumerState<HrAttendanceTab> {
  HrRepository? _repo;
  bool _loading = true;
  bool _busy = false;
  List<HrAttendance> _rows = const <HrAttendance>[];
  List<HrStaff> _staff = const <HrStaff>[];
  Map<String, dynamic>? _stats;
  String _date = DateTime.now().toIso8601String().substring(0, 10);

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
      final List<HrAttendance> rows =
          await _repo!.attendance(tenantId, date: _date);
      final List<HrStaff> staff = await _repo!.staff(tenantId, status: 'ACTIVE');
      final Map<String, dynamic>? stats =
          await _repo!.attendanceStatistics(tenantId);
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _staff = staff;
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

  // Appariement fiable par staffId (avec repli par nom si absent).
  Map<String, HrAttendance> _rowsByStaff() {
    final Map<String, HrAttendance> map = <String, HrAttendance>{};
    final Map<String, HrAttendance> byName = <String, HrAttendance>{};
    for (final HrAttendance r in _rows) {
      if (r.staffId != null) map[r.staffId!] = r;
      if (r.staffName != null) byName[r.staffName!] = r;
    }
    for (final HrStaff s in _staff) {
      if (!map.containsKey(s.id) && byName.containsKey(s.fullName)) {
        map[s.id] = byName[s.fullName]!;
      }
    }
    return map;
  }

  // ── Pointage : création (POST) ou correction (PUT) ──
  Future<void> _mark(HrStaff staff, String status, HrAttendance? existing) async {
    final String? tenantId = hrTenantId(ref);
    if (tenantId == null || _repo == null) return;
    setState(() => _busy = true);
    try {
      if (existing != null) {
        await _repo!.updateAttendance(
          existing.id,
          <String, dynamic>{'status': status},
        );
      } else {
        await _repo!.recordAttendance(<String, dynamic>{
          'staffId': staff.id,
          'date': '${_date}T08:00:00.000Z',
          'status': status,
          'academicYearId': hrAcademicYearId(ref),
        });
      }
      if (mounted) {
        hrToast(context,
            '${staff.fullName} — ${kQuickStatuses.firstWhere(((String, String) e) => e.$1 == status).$2} enregistré.');
      }
      await _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) {
        hrToast(context, 'Erreur lors du pointage.', error: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickDate() async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: DateTime.tryParse(_date) ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      builder: (BuildContext c, Widget? child) => Theme(
        data: Theme.of(c).copyWith(
          colorScheme: Theme.of(c).colorScheme.copyWith(primary: HelmPalette.navySite),
        ),
        child: child!,
      ),
    );
    if (picked != null) {
      setState(() => _date = picked.toIso8601String().substring(0, 10));
      _load();
    }
  }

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
    final Map<String, HrAttendance> byStaff = _rowsByStaff();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Sélecteur de date ──
          FadeSlideIn(
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: HelmPalette.borderLight),
                    ),
                    child: Row(
                      children: <Widget>[
                        const Icon(Icons.calendar_today_outlined,
                            size: 15, color: HelmPalette.navySite),
                        const SizedBox(width: 8),
                        Text(
                          'Journée du ${hrDate(_date)}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite900,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Material(
                  color: HelmPalette.navySite.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    onTap: _pickDate,
                    borderRadius: BorderRadius.circular(12),
                    child: const Padding(
                      padding: EdgeInsets.all(10),
                      child: Icon(Icons.edit_calendar_outlined,
                          size: 17, color: HelmPalette.navySite),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // ── Statistiques du jour ──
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

          // ── Pointage du jour (par collaborateur) ──
          HrSectionHeader(
            title: 'Pointage du jour',
            trailing: Text(
              _busy ? 'Enregistrement…' : '${_staff.length} actif(s)',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),
          if (_staff.isEmpty)
            const HrEmptyState(
              message:
                  'Aucun collaborateur actif — créez les fiches du personnel '
                  'dans l\'onglet Collaborateurs.',
              icon: Icons.people_outline,
            )
          else
            for (int i = 0; i < _staff.length; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 40) % 400),
                child: _MarkingTile(
                  staff: _staff[i],
                  existing: byStaff[_staff[i].id],
                  busy: _busy,
                  onMark: (String status) =>
                      _mark(_staff[i], status, byStaff[_staff[i].id]),
                ),
              ),

          const SizedBox(height: 14),
          HrSectionHeader(
            title: 'Historique du jour',
            trailing: Text(
              '${_rows.length} entrée(s)',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),
          if (_rows.isEmpty)
            const HrEmptyState(
              message: 'Aucun pointage pour cette journée — marquez la présence '
                  'ci-dessus (pointage manuel) ; les pointages géolocalisés du '
                  'portail « Ma Présence » apparaissent aussi ici.',
              icon: Icons.fact_check_outlined,
            )
          else
            for (int i = 0; i < _rows.length && i < 50; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 40) % 400),
                child: _AttendanceTile(_rows[i]),
              ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile de pointage rapide — statut actuel + puces de marquage.
// ─────────────────────────────────────────────────────────────────────────────
class _MarkingTile extends StatelessWidget {
  const _MarkingTile({
    required this.staff,
    required this.existing,
    required this.busy,
    required this.onMark,
  });

  final HrStaff staff;
  final HrAttendance? existing;
  final bool busy;
  final ValueChanged<String> onMark;

  @override
  Widget build(BuildContext context) {
    final ({String label, Color bg, Color fg})? badge = existing == null
        ? null
        : (kAttendanceBadges[existing!.status.toUpperCase()] ??
            (label: existing!.status,
                bg: kPayrollStatusBadges['DRAFT']!.bg,
                fg: kPayrollStatusBadges['DRAFT']!.fg));
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: badge == null
              ? HelmPalette.borderLight
              : badge.bg.withValues(alpha: 0.7),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: HelmPalette.navySite.withValues(alpha: 0.07),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.person_outline,
                    size: 13.5, color: HelmPalette.navySite),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  staff.fullName.isEmpty ? 'Collaborateur' : staff.fullName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              if (badge != null)
                HrStatusBadge(label: badge.label, bg: badge.bg, fg: badge.fg)
              else
                const Text(
                  'Non pointé',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.graphite500,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 30,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: kQuickStatuses.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (BuildContext context, int i) {
                final (String status, String label) = kQuickStatuses[i];
                final bool active =
                    existing != null && existing!.status.toUpperCase() == status;
                return Material(
                  color: active
                      ? HelmPalette.navySite
                      : HelmPalette.navySite.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(15),
                  child: InkWell(
                    onTap: busy ? null : () => onMark(status),
                    borderRadius: BorderRadius.circular(15),
                    child: Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(15),
                        border: Border.all(
                          color: active
                              ? HelmPalette.navySite
                              : HelmPalette.borderLight,
                        ),
                      ),
                      child: Center(
                        child: Text(
                          label,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: active
                                ? Colors.white
                                : HelmPalette.graphite700,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile d'historique (lecture).
// ─────────────────────────────────────────────────────────────────────────────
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
