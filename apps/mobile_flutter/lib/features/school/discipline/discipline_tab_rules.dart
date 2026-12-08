import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'discipline_repository.dart';
import 'discipline_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Vie Scolaire — Onglet « Barème des fautes » (RulesTab web).
//   • GET /discipline/conduct/rules?academicYearId=
// Liste des règles : faute, description, heures de retenue, points déduits,
// gravité (Mineure / Modérée / Grave / Critique). Lecture seule sur mobile —
// la création/édition reste sur le web (référence unique).
// ═══════════════════════════════════════════════════════════════════════════

class DisciplineRulesTab extends ConsumerStatefulWidget {
  const DisciplineRulesTab({super.key});

  @override
  ConsumerState<DisciplineRulesTab> createState() => _DisciplineRulesTabState();
}

class _DisciplineRulesTabState extends ConsumerState<DisciplineRulesTab> {
  DisciplineRepository? _repo;
  bool _loading = true;
  List<DiscRule> _rules = const <DiscRule>[];

  int get _activeRulesCount =>
      _rules.where((DiscRule r) => r.isActive).length;

  int get _majorRulesCount => _rules
      .where((DiscRule r) =>
          r.severity == 'MAJOR' || r.severity == 'CRITICAL')
      .length;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? yearId = discAcademicYearId(ref);
      if (yearId == null || yearId.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      _repo ??= DisciplineRepository(ref.read(apiClientProvider).dio);
      final List<DiscRule> rules = await _repo!.rules(yearId);
      if (!mounted) return;
      setState(() {
        _rules = rules;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 5; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 64, radius: 12),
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
                child: DiscStatCard(
                  label: 'Règles',
                  value: '${_rules.length}',
                  sub: 'fautes référencées',
                  icon: Icons.rule_outlined,
                  bg: const Color(0xFFEFF6FF),
                  fg: const Color(0xFF1D4ED8),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DiscStatCard(
                  label: 'Actives',
                  value: '$_activeRulesCount',
                  icon: Icons.check_circle_outline,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DiscStatCard(
                  label: 'Graves+',
                  value: '$_majorRulesCount',
                  sub: 'MAJOR / CRITICAL',
                  icon: Icons.error_outline,
                  bg: const Color(0xFFFFE4E6),
                  fg: const Color(0xFF9F1239),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // ── Liste des règles ──
          DiscSectionHeader(
              title: 'Barème des fautes',
              trailing: DiscStatusBadge(
                label: '${_rules.length} règle(s)',
                bg: const Color(0xFFEFF6FF),
                fg: const Color(0xFF1D4ED8),
              )),
          if (_rules.isEmpty)
            const DiscEmptyState(
              message:
                  'Aucune règle configurée. Créez le barème des fautes depuis '
                  'la version web (bouton « Nouvelle règle »).',
              icon: Icons.rule_outlined,
            )
          else
            ..._rules.map(_RuleTile.new),
        ],
      ),
    );
  }
}

/// Tuile règle — faute, description, heures, points, gravité.
class _RuleTile extends StatelessWidget {
  const _RuleTile(this.rule);

  final DiscRule rule;

  @override
  Widget build(BuildContext context) {
    final ({String label, Color bg, Color fg, Color border}) severity =
        kDiscSeverityBadges[rule.severity] ??
            (
              label: rule.severity,
              bg: const Color(0xFFF1F5F9),
              fg: const Color(0xFF475569),
              border: const Color(0xFFE2E8F0),
            );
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
                  rule.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              DiscStatusBadge(
                label: severity.label,
                bg: severity.bg,
                fg: severity.fg,
                border: severity.border,
              ),
            ],
          ),
          if (rule.description != null && rule.description!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 3),
            Text(
              rule.description!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10.5,
                color: HelmPalette.graphite500,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${rule.hoursPenalty.toStringAsFixed(
                      rule.hoursPenalty == rule.hoursPenalty.roundToDouble() ? 0 : 1)}h de retenue',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF475569),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFE4E6),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '-${rule.pointsDeducted.toStringAsFixed(
                      rule.pointsDeducted == rule.pointsDeducted.roundToDouble() ? 0 : 1)} pts',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF9F1239),
                  ),
                ),
              ),
              const Spacer(),
              if (!rule.isActive)
                const DiscStatusBadge(
                  label: 'Inactive',
                  bg: Color(0xFFF1F5F9),
                  fg: Color(0xFF64748B),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
