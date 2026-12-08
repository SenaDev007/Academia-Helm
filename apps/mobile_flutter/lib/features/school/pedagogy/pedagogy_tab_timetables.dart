import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'pedagogy_repository.dart';
import 'pedagogy_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Pédagogie — Onglet « Emploi du temps » (page /app/pedagogy/timetables).
//   • GET /timetables?academicYearId= (liste des EDT de l'année)
//   • GET /pedagogy/academic-structure/classes (classes de référence)
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyTimetablesTab extends ConsumerStatefulWidget {
  const PedagogyTimetablesTab({super.key});

  @override
  ConsumerState<PedagogyTimetablesTab> createState() =>
      _PedagogyTimetablesTabState();
}

class _PedagogyTimetablesTabState extends ConsumerState<PedagogyTimetablesTab> {
  PedagogyRepository? _repo;
  bool _loading = true;
  List<PedaTimetable> _timetables = const <PedaTimetable>[];
  List<PedaClassroom> _classes = const <PedaClassroom>[];
  String _classFilter = '';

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
        repo.timetables(yearId),
        repo.classes(yearId),
      ]);
      if (!mounted) return;
      setState(() {
        _timetables = results[0] as List<PedaTimetable>;
        _classes = results[1] as List<PedaClassroom>;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<PedaTimetable> get _filtered {
    if (_classFilter.isEmpty) return _timetables;
    return _timetables
        .where((PedaTimetable t) => t.className == _classFilter)
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 5; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 56, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    final List<PedaTimetable> list = _filtered;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── KPIs ──
          Row(
            children: <Widget>[
              Expanded(
                child: PedaStatCard(
                  label: 'Emplois du temps',
                  value: '${_timetables.length}',
                  sub: _timetables.isNotEmpty ? 'Configurés' : 'Non configurés',
                  icon: Icons.calendar_month_outlined,
                  bg: const Color(0xFFEFF6FF),
                  fg: const Color(0xFF1D4ED8),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: PedaStatCard(
                  label: 'Classes',
                  value: '${_classes.length}',
                  icon: Icons.groups_outlined,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // ── Filtre classe (comme le web) ──
          if (_classes.isNotEmpty)
            PedaFilterRow(
              label: 'CLASSE',
              options: <(String, String)>[
                const ('', 'Toutes'),
                ..._classes.map((PedaClassroom c) =>
                    (c.id, c.name ?? 'Classe') as (String, String)),
              ],
              selectedId: _classFilter,
              onSelect: (String id) => setState(() => _classFilter = id),
            ),
          const SizedBox(height: 14),

          // ── Liste des EDT ──
          PedaSectionHeader(
              title: 'Emplois du temps de l\u2019année',
              trailing: PedaStatusBadge(
                label: '${list.length} EDT',
                bg: const Color(0xFFEFF6FF),
                fg: const Color(0xFF1D4ED8),
              )),
          if (list.isEmpty)
            const PedaEmptyState(
              message:
                  'Aucun emploi du temps pour cette année — générez et publiez '
                  'les EDT depuis la version web (moteur Emploi du temps).',
              icon: Icons.calendar_month_outlined,
            )
          else
            ...list.map(_TimetableTile.new),
        ],
      ),
    );
  }
}

/// Tuile EDT — classe, libellé, nombre de séances, statut.
class _TimetableTile extends StatelessWidget {
  const _TimetableTile(this.timetable);

  final PedaTimetable timetable;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.calendar_month_outlined,
                size: 17, color: Color(0xFF1D4ED8)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  timetable.className ?? timetable.label ?? 'Emploi du temps',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${timetable.entriesCount} séance(s) configurée(s)'
                  '${timetable.label != null && timetable.className != null ? ' — ${timetable.label}' : ''}',
                  style: const TextStyle(
                      fontSize: 10, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          pedaBadge(kPedaTimetableStatusBadges, timetable.status),
        ],
      ),
    );
  }
}
