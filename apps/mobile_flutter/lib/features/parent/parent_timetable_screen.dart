import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'parent_repository.dart';
import 'parent_state.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module 3 « Emploi du Temps » — transposition mobile de ParentTimetablePage
// (web /app/parent/timetable) :
//   GET /pedagogy/academic-structure/classes?academicYearId=  (résolution
//        classId physique → officialClassId)
//   GET /timetables?academicYearId= puis GET /timetables/:id
//   entries globales (sans classe) ou de la classe de l'enfant uniquement.
// Affichage adapté mobile : sections empilées par jour, chips de créneaux
// (heures + matière + salle + enseignant). Lecture seule, comme le web.
// ═══════════════════════════════════════════════════════════════════════════

class ParentTimetableScreen extends ConsumerStatefulWidget {
  const ParentTimetableScreen({super.key});

  @override
  ConsumerState<ParentTimetableScreen> createState() =>
      _ParentTimetableScreenState();
}

class _ParentTimetableScreenState extends ConsumerState<ParentTimetableScreen> {
  bool _loading = true;
  String _error = '';
  List<TimetableSlot> _slots = const <TimetableSlot>[];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final List<Map<String, dynamic>> children = ref.read(childrenProvider);
    final String? yearId = ref.read(parentAcademicYearIdProvider);
    final int idx =
        clampIdx(ref.read(selectedChildIndexProvider) ?? 0, children.length - 1);
    if (children.isEmpty || yearId == null) {
      if (!mounted) return;
      setState(() => _loading = false);
      return;
    }
    final Map<String, dynamic> raw = children[idx];
    final ParentChild child = ParentChild.fromJson(raw);
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final List<TimetableSlot> slots = await ParentRepository(
        ref.read(apiClientProvider).dio,
      ).childTimetableSlots(child, yearId);
      if (!mounted) return;
      setState(() {
        _slots = slots;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = "Impossible de charger l'emploi du temps. Vérifiez votre connexion.";
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> children = ref.watch(childrenProvider);
    final int? selected = ref.watch(selectedChildIndexProvider);

    ref.listen<int?>(selectedChildIndexProvider, (int? prev, int? next) {
      if (prev != next) _load();
    });

    final int idx = clampIdx(selected ?? 0, children.length - 1);
    final Map<String, dynamic> child =
        children.isNotEmpty ? children[idx] : const <String, dynamic>{};
    final String className = (child['className'] ?? child['academicClassName'] ?? '—')
        .toString();
    final String childName =
        '${(child['firstName'] ?? '').toString()} ${(child['lastName'] ?? '').toString()}';

    // Regroupement par jour (1 = lundi … 6 = samedi, 0/7 = dimanche).
    final Map<int, List<TimetableSlot>> byDay = <int, List<TimetableSlot>>{};
    for (final TimetableSlot s in _slots) {
      byDay.putIfAbsent(s.dayOfWeek, () => <TimetableSlot>[]).add(s);
    }

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: <Widget>[
          FadeSlideIn(
            child: Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: HelmPalette.emeraldDeep.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(HelmRadius.field),
                  ),
                  child: const Icon(Icons.calendar_month,
                      size: 20, color: HelmPalette.emeraldDeep),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Emploi du temps',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                      Text(
                        '$childName — $className',
                        style: TextStyle(
                          fontSize: 12,
                          color: HelmPalette.graphite500.withValues(alpha: 0.95),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (children.length > 1)
            FadeSlideIn(
              delay: const Duration(milliseconds: 40),
              child: ChildSelectorChips(),
            ),
          if (children.length > 1) const SizedBox(height: 14),
          _body(byDay),
        ],
      ),
    );
  }

  Widget _body(Map<int, List<TimetableSlot>> byDay) {
    if (_loading) {
      return HelmCard(
        child: Column(
          children: <Widget>[
            for (int i = 0; i < 4; i++) ...<Widget>[
              const ShimmerBox(width: 90, height: 12),
              const SizedBox(height: 8),
              const ShimmerBox(width: double.infinity, height: 44, radius: HelmRadius.field),
              const SizedBox(height: 12),
            ],
          ],
        ),
      );
    }
    if (_error.isNotEmpty) {
      return ErrorPanel(message: _error, onRetry: _load);
    }
    if (_slots.isEmpty) {
      return const ParentEmptyState(
        icon: Icons.calendar_today_outlined,
        title: 'Aucun emploi du temps disponible',
        message:
            "La direction n'a pas encore configuré l'emploi du temps de cette classe.",
      );
    }

    // Ordre semaine : lundi (1) → samedi (6), dimanche (0/7) en dernier —
    // même convention que la grille web (TimetableView).
    final List<int> days = byDay.keys.toList()
      ..sort((int a, int b) => _dayOrder(a) - _dayOrder(b));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (int i = 0; i < days.length; i++) ...<Widget>[
          FadeSlideIn(
            delay: Duration(milliseconds: i * 40),
            child: _daySection(days[i], byDay[days[i]]!),
          ),
          if (i < days.length - 1) const SizedBox(height: 14),
        ],
      ],
    );
  }

  Widget _daySection(int day, List<TimetableSlot> slots) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: HelmPalette.navySite.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(HelmRadius.chip),
            border: Border(
              left: BorderSide(color: HelmPalette.emerald, width: 3),
            ),
          ),
          child: Text(
            _dayLabel(day),
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              color: HelmPalette.navy900,
            ),
          ),
        ),
        const SizedBox(height: 8),
        for (int i = 0; i < slots.length; i++) ...<Widget>[
          _slotChip(slots[i]),
          if (i < slots.length - 1) const SizedBox(height: 8),
        ],
      ],
    );
  }

  Widget _slotChip(TimetableSlot s) {
    return HelmCard(
      radius: HelmRadius.field,
      padding: const EdgeInsets.all(12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: HelmPalette.emeraldDeep.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(HelmRadius.chip),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  s.startTime,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.emeraldDeep,
                  ),
                ),
                Text(
                  s.endTime,
                  style: TextStyle(
                    fontSize: 9.5,
                    color: HelmPalette.graphite500.withValues(alpha: 0.9),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  s.subjectName ?? 'Matière non précisée',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.navy900,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 3),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    if (s.roomName != null && s.roomName!.isNotEmpty)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(Icons.meeting_room_outlined,
                              size: 12, color: HelmPalette.graphite500),
                          const SizedBox(width: 3),
                          Text(
                            s.roomName!,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: HelmPalette.graphite500.withValues(alpha: 0.95),
                            ),
                          ),
                        ],
                      ),
                    if (s.teacherName != null && s.teacherName!.isNotEmpty)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(Icons.person_outline,
                              size: 12, color: HelmPalette.graphite500),
                          const SizedBox(width: 3),
                          Text(
                            s.teacherName!,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: HelmPalette.graphite500.withValues(alpha: 0.95),
                            ),
                          ),
                        ],
                      ),
                    if (s.className != null && s.className!.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: HelmPalette.navySite.withValues(alpha: 0.08),
                          borderRadius:
                              BorderRadius.circular(HelmRadius.chip),
                        ),
                        child: Text(
                          s.className!,
                          style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: HelmPalette.navySite,
                          ),
                        ),
                      ),
                  ],
                ),
                if (s.notes != null && s.notes!.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 4),
                  Text(
                    s.notes!,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontStyle: FontStyle.italic,
                      color: HelmPalette.graphite500.withValues(alpha: 0.9),
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _dayLabel(int d) {
  switch (d) {
    case 0:
      return 'Dimanche';
    case 1:
      return 'Lundi';
    case 2:
      return 'Mardi';
    case 3:
      return 'Mercredi';
    case 4:
      return 'Jeudi';
    case 5:
      return 'Vendredi';
    case 6:
      return 'Samedi';
    default:
      return 'Jour $d';
  }
}

/// Clé de tri hebdomadaire : lundi d'abord, dimanche (0/7) en dernier.
int _dayOrder(int d) => (d == 0 || d == 7) ? 8 : d;
