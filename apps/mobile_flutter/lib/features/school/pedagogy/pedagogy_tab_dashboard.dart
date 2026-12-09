import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'pedagogy_repository.dart';
import 'pedagogy_shared.dart';
import '../../../core/auth/auth_controller.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Pédagogie — Onglet « Dashboard » (PedagogyModuleDashboard.tsx web).
//   • GET /pedagogy/control/dashboard (taux de production pédagogique)
//   • GET /pedagogy/control/snapshots (historique du taux global)
//   • GET /pedagogy/academic-structure/levels (niveaux + cycles)
//   • GET /timetables (emplois du temps configurés)
//   • GET /rooms (salles de classe)
//   • GET /pedagogy-space/director/pedagogy-dashboard (validations en attente)
// Vue direction : KPIs structure + production pédagogique + validations.
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyDashboardTab extends ConsumerStatefulWidget {
  const PedagogyDashboardTab({super.key, this.onNavigateTab});

  /// Navigation « Accès rapides » → bascule l'onglet du module
  /// (parité des cartes cliquables du web PedagogyModuleDashboard.tsx).
  final ValueChanged<String>? onNavigateTab;

  @override
  ConsumerState<PedagogyDashboardTab> createState() => _PedagogyDashboardTabState();
}

class _PedagogyDashboardTabState extends ConsumerState<PedagogyDashboardTab> {
  PedagogyRepository? _repo;
  bool _loading = true;
  PedaControlSnapshot? _control;
  List<PedaKpiPoint> _snapshots = const <PedaKpiPoint>[];
  List<PedaLevel> _levels = const <PedaLevel>[];
  List<PedaTimetable> _timetables = const <PedaTimetable>[];
  List<PedaRoom> _rooms = const <PedaRoom>[];
  PedaDirectorCounts _director = const PedaDirectorCounts.zero();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? yearId = pedaAcademicYearId(ref);
      if (yearId == null || yearId.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      _repo ??= PedagogyRepository(ref.read(apiClientProvider).dio);
      final PedagogyRepository repo = _repo!;
      final List<dynamic> results = await Future.wait(<Future<dynamic>>[
        repo.controlDashboard(yearId),
        repo.controlSnapshots(yearId),
        repo.structureLevels(yearId, pedaTenantId(ref)),
        repo.timetables(yearId),
        repo.rooms(yearId),
        repo.directorPedagogyDashboard(yearId),
      ]);
      if (!mounted) return;
      setState(() {
        _control = results[0] is Map<String, dynamic>
            ? PedaControlSnapshot.fromJson(results[0] as Map<String, dynamic>)
            : null;
        _snapshots = (results[1] as List<PedaKpiPoint>);
        _levels = (results[2] as List<PedaLevel>);
        _timetables = (results[3] as List<PedaTimetable>);
        _rooms = (results[4] as List<PedaRoom>);
        _director = results[5] is Map<String, dynamic>
            ? PedaDirectorCounts.fromJson(results[5] as Map<String, dynamic>)
            : const PedaDirectorCounts.zero();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  int get _cyclesCount =>
      _levels.fold(0, (int n, PedaLevel l) => n + l.cyclesCount);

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
    final PedaControlSnapshot control = _control ??
        const PedaControlSnapshot(
          overallRate: 0,
          lessonPlanRate: 0,
          journalRate: 0,
          classLogRate: 0,
          weeklyReportRate: 0,
          totalActiveAssignments: 0,
          totalActiveProfiles: 0,
        );
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── KPIs structure (mapping exact PedagogyModuleDashboard.tsx) ──
          Row(
            children: <Widget>[
              Expanded(
                child: PedaStatCard(
                  label: 'Niveaux scolaires',
                  value: '${_levels.length}',
                  sub: _cyclesCount > 0 ? '$_cyclesCount cycles' : null,
                  icon: Icons.layers_outlined,
                  bg: const Color(0xFFEFF6FF),
                  fg: HelmPalette.navy700,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: PedaStatCard(
                  label: 'Emplois du temps',
                  value: '${_timetables.length}',
                  sub: _timetables.isNotEmpty ? 'Configurés' : 'Non configurés',
                  icon: Icons.calendar_month_outlined,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: PedaStatCard(
                  label: 'Salles de classe',
                  value: '${_rooms.length}',
                  sub: _rooms.isNotEmpty ? 'Disponibles' : 'Non configurées',
                  icon: Icons.meeting_room_outlined,
                  bg: const Color(0xFFF5F3FF),
                  fg: const Color(0xFF6D28D9),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: PedaStatCard(
                  label: 'En attente validation',
                  value: '${_director.totalPending}',
                  sub:
                      '${_director.totalValidated} validés · ${_director.totalRejected} rejetés',
                  icon: Icons.pending_actions_outlined,
                  bg: const Color(0xFFFEF3C7),
                  fg: const Color(0xFFB45309),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // ── Production pédagogique (taux de contrôle) ──
          PedaSectionHeader(title: 'Production pédagogique'),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Column(
              children: <Widget>[
                PedaRateBar(
                    label: 'Taux global de production', rate: control.overallRate),
                PedaRateBar(
                    label: 'Fiches pédagogiques', rate: control.lessonPlanRate),
                PedaRateBar(label: 'Cahiers journal', rate: control.journalRate),
                PedaRateBar(
                    label: 'Cahiers de textes', rate: control.classLogRate),
                PedaRateBar(
                    label: 'Semainiers (rapports hebdo)',
                    rate: control.weeklyReportRate),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // ── Historique du taux global (snapshots) ──
          PedaSectionHeader(title: 'Historique du taux global'),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: _snapshots.isEmpty
                ? const Text(
                    'Aucun historique — les points de mesure apparaissent au fil '
                    'des calculs du moteur KPI pédagogique.',
                    style: TextStyle(
                        fontSize: 11.5, color: HelmPalette.graphite500),
                  )
                : Column(
                    children: <Widget>[
                      for (final PedaKpiPoint p in _snapshots.take(8))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            children: <Widget>[
                              SizedBox(
                                width: 84,
                                child: Text(
                                  pedaDate(p.date),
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
                                    value: (p.rate / 100).clamp(0.0, 1.0).toDouble(),
                                    minHeight: 8,
                                    backgroundColor: HelmPalette.mist,
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                        HelmPalette.navySite),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 44,
                                child: Text(
                                  '${p.rate.toStringAsFixed(0)}%',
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

          // ── Détail des validations par catégorie ──
          PedaSectionHeader(title: 'Validations par catégorie'),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Column(
              children: <Widget>[
                _CategoryRow(
                  icon: Icons.menu_book_outlined,
                  label: 'Cahiers journal',
                  pending: _director.pendingCahierJournals,
                  total: _director.totalCahierJournals,
                ),
                _CategoryRow(
                  icon: Icons.description_outlined,
                  label: 'Fiches pédagogiques',
                  pending: _director.pendingFiches,
                  total: _director.totalFiches,
                ),
                _CategoryRow(
                  icon: Icons.fact_check_outlined,
                  label: 'Registres d\u2019appel',
                  pending: _director.pendingAttendanceRegisters,
                  total: _director.totalAttendanceRegisters,
                ),
                _CategoryRow(
                  icon: Icons.quiz_outlined,
                  label: 'Évaluations mensuelles',
                  pending: _director.pendingMonthlyEvaluations,
                  total: _director.totalMonthlyEvaluations,
                ),
                _CategoryRow(
                  icon: Icons.event_note_outlined,
                  label: 'Rapports hebdomadaires',
                  pending: _director.pendingWeeklyLogs +
                      _director.pendingWeeklySummaries +
                      _director.pendingCahierTests,
                  total: null,
                ),
                _CategoryRow(
                  icon: Icons.view_timeline_outlined,
                  label: 'Planifications mensuelles',
                  pending: _director.pendingMonthlyPlans,
                  total: null,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // ── Synthèse globale (direction) ──
          PedaSectionHeader(title: 'Synthèse globale'),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: PedaStatCard(
                    label: 'Documents validés',
                    value: '${_director.totalValidated}',
                    sub: 'Documents validés au total',
                    icon: Icons.check_circle_outline_rounded,
                    bg: const Color(0xFFDCFCE7),
                    fg: const Color(0xFF166534),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: PedaStatCard(
                    label: 'Documents rejetés',
                    value: '${_director.totalRejected}',
                    sub: 'Documents rejetés (à corriger)',
                    icon: Icons.cancel_outlined,
                    bg: const Color(0xFFFFF1F2),
                    fg: const Color(0xFF9F1239),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: PedaStatCard(
                    label: 'Total traités',
                    value: '${_director.totalProcessed > 0 ? _director.totalProcessed : _director.totalValidated + _director.totalRejected}',
                    sub: 'Documents traités (toutes catégories)',
                    icon: Icons.done_all_outlined,
                    bg: const Color(0xFFEFF6FF),
                    fg: HelmPalette.navy700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // ── Accès rapides (cartes navigables, parité du web) ──
          PedaSectionHeader(title: 'Accès rapides'),
          Text(
            'Naviguez vers les sous-modules',
            style: const TextStyle(
                fontSize: 10.5, color: HelmPalette.graphite500),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: <Widget>[
              for (final (String tabId, String label, IconData icon) in const <(String, String, IconData)>[
                ('subjects', 'Matières & programmes', Icons.menu_book_outlined),
                ('teachers-academic', 'Enseignants & Affectations', Icons.co_present_outlined),
                ('timetables', 'Emploi du temps', Icons.calendar_month_outlined),
                ('annual-planning', 'Planification annuelle', Icons.event_note_outlined),
                ('pedagogical-materials', 'Matériel Pédagogique', Icons.inventory_2_outlined),
                ('teacher-space', 'Espace Pédagogie', Icons.menu_book_outlined),
                ('director-space', 'Validation Direction', Icons.verified_outlined),
              ])
                Material(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(11),
                  child: InkWell(
                    onTap: () => widget.onNavigateTab?.call(tabId),
                    borderRadius: BorderRadius.circular(11),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 11, vertical: 8),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(color: HelmPalette.borderLight),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(icon, size: 14, color: HelmPalette.navy700),
                          const SizedBox(width: 6),
                          Text(
                            label,
                            style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.graphite700),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Rangée « catégorie : N en attente / total ».
class _CategoryRow extends StatelessWidget {
  const _CategoryRow({
    required this.icon,
    required this.label,
    required this.pending,
    this.total,
  });

  final IconData icon;
  final String label;
  final int pending;
  final int? total;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, size: 15, color: HelmPalette.navy700),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: HelmPalette.graphite900,
              ),
            ),
          ),
          Text(
            total != null
                ? '$pending en attente · $total au total'
                : '$pending en attente',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: pending > 0 ? const Color(0xFFB45309) : HelmPalette.graphite500,
            ),
          ),
        ],
      ),
    );
  }
}
