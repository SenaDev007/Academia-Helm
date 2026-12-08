import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'discipline_repository.dart';
import 'discipline_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Vie Scolaire — Onglet « Sanctions » (SanctionsTab web).
//   • GET /classes?academicYearId=&limit= → classes SECONDAIRE
//     (tri pédagogique 6e → Terminale, comme le web)
//   • GET /discipline/conduct/sanctions?academicYearId=
// Classes dépliables ; chaque classe liste ses sanctions (élève, faute,
// heures, points, date, statut, notification parent).
// ═══════════════════════════════════════════════════════════════════════════

class DisciplineSanctionsTab extends ConsumerStatefulWidget {
  const DisciplineSanctionsTab({super.key});

  @override
  ConsumerState<DisciplineSanctionsTab> createState() =>
      _DisciplineSanctionsTabState();
}

class _DisciplineSanctionsTabState extends ConsumerState<DisciplineSanctionsTab> {
  DisciplineRepository? _repo;
  bool _loading = true;
  List<DiscClass> _classes = const <DiscClass>[];
  List<DiscSanction> _sanctions = const <DiscSanction>[];
  final Set<String> _expanded = <String>{};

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
      final DisciplineRepository repo = _repo!;
      final List<dynamic> results = await Future.wait(<Future<dynamic>>[
        repo.secondaryClasses(yearId),
        repo.sanctions(yearId),
      ]);
      if (!mounted) return;
      setState(() {
        _classes = discSortClassesPedagogically<DiscClass>(
            results[0] as List<DiscClass>, (DiscClass c) => c.name);
        _sanctions = results[1] as List<DiscSanction>;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<DiscSanction> _sanctionsOf(DiscClass cls) =>
      _sanctions.where((DiscSanction s) => s.className == cls.name).toList();

  int get _activeCount => _sanctions.where((DiscSanction s) => s.isActive).length;

  int get _totalPointsDeducted =>
      _sanctions.where((DiscSanction s) => s.isActive).fold(0, (int n, DiscSanction s) => n + s.pointsDeducted.toInt());

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 6; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 52, radius: 12),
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
                  label: 'Classes 2nd',
                  value: '${_classes.length}',
                  icon: Icons.groups_outlined,
                  bg: const Color(0xFFEFF6FF),
                  fg: const Color(0xFF1D4ED8),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DiscStatCard(
                  label: 'Sanctions actives',
                  value: '$_activeCount',
                  icon: Icons.gavel_outlined,
                  bg: const Color(0xFFFFE4E6),
                  fg: const Color(0xFF9F1239),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DiscStatCard(
                  label: 'Points déduits',
                  value: '-$_totalPointsDeducted',
                  icon: Icons.trending_down_outlined,
                  bg: const Color(0xFFFEF3C7),
                  fg: const Color(0xFFB45309),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // ── Classes dépliables (mapping exact SanctionsTab web) ──
          DiscSectionHeader(
              title: 'Sanctions par classe',
              trailing: DiscStatusBadge(
                label: '${_sanctions.length} sanction(s)',
                bg: const Color(0xFFEFF6FF),
                fg: const Color(0xFF1D4ED8),
              )),
          if (_classes.isEmpty)
            const DiscEmptyState(
              message:
                  'Aucune classe secondaire disponible — les classes de niveau '
                  'SECONDAIRE apparaîtront ici une fois créées.',
              icon: Icons.groups_outlined,
            )
          else
            ..._classes.map(
              (DiscClass c) => _ClassCard(
                cls: c,
                expanded: _expanded.contains(c.id),
                sanctions: _sanctionsOf(c),
                onToggle: () => setState(() {
                  if (_expanded.contains(c.id)) {
                    _expanded.remove(c.id);
                  } else {
                    _expanded.add(c.id);
                  }
                }),
              ),
            ),
        ],
      ),
    );
  }
}

/// Carte de classe dépliable — nom, nb sanctions, liste au clic.
class _ClassCard extends StatelessWidget {
  const _ClassCard({
    required this.cls,
    required this.expanded,
    required this.sanctions,
    required this.onToggle,
  });

  final DiscClass cls;
  final bool expanded;
  final List<DiscSanction> sanctions;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: <Widget>[
          // ── En-tête cliquable (comme le web) ──
          InkWell(
            onTap: onToggle,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              color: const Color(0xFFF8FAFC),
              child: Row(
                children: <Widget>[
                  AnimatedRotation(
                    turns: expanded ? 0.25 : 0,
                    duration: const Duration(milliseconds: 160),
                    child: const Icon(Icons.chevron_right,
                        size: 18, color: HelmPalette.graphite500),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          cls.name,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite900,
                          ),
                        ),
                        if (cls.levelName != null)
                          Text(
                            cls.levelName!,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 9.5,
                                color: HelmPalette.graphite500),
                          ),
                      ],
                    ),
                  ),
                  Text(
                    '${sanctions.length} sanction(s)',
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.graphite500,
                    ),
                  ),
                ],
              ),
            ),
          ),

          // ── Contenu déplié : liste des sanctions de la classe ──
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: sanctions.isEmpty
                  ? const Text(
                      'Aucune sanction pour cette classe.',
                      style: TextStyle(
                          fontSize: 11.5, color: HelmPalette.graphite500),
                    )
                  : Column(
                      children: <Widget>[
                        ...sanctions.map(_SanctionTile.new),
                      ],
                    ),
            ),
        ],
      ),
    );
  }
}

/// Tuile sanction — élève, faute, heures, points, date, statut, notif parent.
class _SanctionTile extends StatelessWidget {
  const _SanctionTile(this.sanction);

  final DiscSanction sanction;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  sanction.studentName ?? 'Élève',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              discBadge(kDiscSanctionStatusBadges, sanction.status),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            sanction.faultName,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: HelmPalette.graphite700,
            ),
          ),
          const SizedBox(height: 5),
          Row(
            children: <Widget>[
              Text(
                '${sanction.hoursAttributed.toStringAsFixed(
                    sanction.hoursAttributed == sanction.hoursAttributed.roundToDouble() ? 0 : 1)}h',
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: HelmPalette.graphite700,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                '-${sanction.pointsDeducted.toStringAsFixed(
                    sanction.pointsDeducted == sanction.pointsDeducted.roundToDouble() ? 0 : 1)} pts',
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFFDC2626),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                discDate(sanction.sanctionDate),
                style: const TextStyle(
                  fontSize: 10,
                  color: HelmPalette.graphite500,
                ),
              ),
              const Spacer(),
              if (sanction.notificationStatus != null)
                discBadge(kDiscNotifBadges, sanction.notificationStatus!),
            ],
          ),
          if (sanction.comment != null && sanction.comment!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              sanction.comment!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10,
                fontStyle: FontStyle.italic,
                color: HelmPalette.graphite500,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
