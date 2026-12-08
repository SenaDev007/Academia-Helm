import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'pedagogy_repository.dart';
import 'pedagogy_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Pédagogie — Onglet « Planification annuelle »
// (page /app/pedagogy/annual-planning — réservé Maternelle/Primaire côté web).
//   • GET /pedagogy/annual-plans/classes?academicYearId= (classes disponibles)
//   • GET /pedagogy/annual-plans?academicYearId=&classLevel= (plans par classe)
// ═══════════════════════════════════════════════════════════════════════════

class PedagogyAnnualPlanningTab extends ConsumerStatefulWidget {
  const PedagogyAnnualPlanningTab({super.key});

  @override
  ConsumerState<PedagogyAnnualPlanningTab> createState() =>
      _PedagogyAnnualPlanningTabState();
}

class _PedagogyAnnualPlanningTabState
    extends ConsumerState<PedagogyAnnualPlanningTab> {
  PedagogyRepository? _repo;
  bool _loading = true;
  List<PedaAnnualPlanClass> _planClasses = const <PedaAnnualPlanClass>[];
  List<PedaAnnualPlan> _plans = const <PedaAnnualPlan>[];
  String? _selectedClass;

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
      final List<PedaAnnualPlanClass> classes =
          await repo.annualPlanClasses(yearId);
      final String selected =
          _selectedClass ?? (classes.isNotEmpty ? classes.first.classLevel : '');
      final List<PedaAnnualPlan> plans =
          selected.isEmpty ? const <PedaAnnualPlan>[] : await repo.annualPlans(yearId, selected);
      if (!mounted) return;
      setState(() {
        _planClasses = classes;
        _plans = plans;
        _selectedClass = selected.isEmpty ? null : selected;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _selectClass(String classLevel) async {
    setState(() => _selectedClass = classLevel);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _planClasses.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 4; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 56, radius: 12),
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
          // ── KPIs ──
          Row(
            children: <Widget>[
              Expanded(
                child: PedaStatCard(
                  label: 'Classes planifiées',
                  value: '${_planClasses.length}',
                  sub: 'Maternelle + Primaire (CI → CM2)',
                  icon: Icons.event_note_outlined,
                  bg: const Color(0xFFEFF6FF),
                  fg: const Color(0xFF1D4ED8),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: PedaStatCard(
                  label: 'Plans de la classe',
                  value: '${_plans.length}',
                  sub: _selectedClass ?? '—',
                  icon: Icons.view_timeline_outlined,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // ── Sélecteur de classe (comme le web) ──
          if (_planClasses.isNotEmpty)
            PedaFilterRow(
              label: 'CLASSE',
              options: _planClasses
                  .map((PedaAnnualPlanClass c) =>
                      (c.classLevel, c.label ?? c.classLevel) as (String, String))
                  .toList(),
              selectedId: _selectedClass,
              onSelect: _selectClass,
            ),
          const SizedBox(height: 14),

          // ── Plans mensuels / trimestres ──
          PedaSectionHeader(title: 'Planification de l\u2019année'),
          if (_plans.isEmpty)
            const PedaEmptyState(
              message:
                  'Aucun plan pour cette classe — utilisez « Initialiser la '
                  'planification » (seed) depuis la version web pour générer '
                  'le programme annuel type.',
              icon: Icons.event_note_outlined,
            )
          else
            ..._plans.map(_PlanTile.new),
        ],
      ),
    );
  }
}

/// Tuile plan — mois, trimestre, thème, contenu.
class _PlanTile extends StatelessWidget {
  const _PlanTile(this.plan);

  final PedaAnnualPlan plan;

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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(Icons.event_note_outlined,
                    size: 16, color: Color(0xFF1D4ED8)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  plan.month ?? 'Mois',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              if (plan.trimester > 0)
                PedaStatusBadge(
                  label: 'T${plan.trimester}',
                  bg: const Color(0xFFE0E7FF),
                  fg: const Color(0xFF3730A3),
                ),
            ],
          ),
          if (plan.theme != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              plan.theme!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: HelmPalette.graphite700,
              ),
            ),
          ],
          if (plan.content != null && plan.content!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              plan.content!,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10.5,
                color: HelmPalette.graphite500,
                height: 1.35,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
