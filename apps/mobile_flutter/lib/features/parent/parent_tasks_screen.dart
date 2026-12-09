import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'parent_repository.dart';
import 'parent_state.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module 4 « Travaux & Suivi » — miroir de ParentTasksView (web) :
//   GET /parent/homeworks/:studentId?academicYearId=Y[&taskType=T]
// Onglets identiques au web : Tous · Devoirs & Exercices · Recherches &
// Exposés · Cahiers & Copies · Récitations · Activités pratiques.
// Filtres de statut : Tous / À faire / Faits / En retard. Lecture seule.
// ═══════════════════════════════════════════════════════════════════════════

class _TaskTab {
  final String id;
  final String label;
  final IconData icon;
  final List<String>? taskTypes;

  const _TaskTab(this.id, this.label, this.icon, this.taskTypes);
}

const List<_TaskTab> _kTabs = <_TaskTab>[
  _TaskTab('all', 'Tous', Icons.content_paste, null),
  _TaskTab('homework', 'Devoirs & Exercices', Icons.assignment_outlined, <String>['HOMEWORK']),
  _TaskTab('research', 'Recherches & Exposés', Icons.search, <String>['RESEARCH']),
  _TaskTab('notebooks', 'Cahiers & Copies', Icons.menu_book, <String>['LESSON']),
  _TaskTab('lessons', 'Récitations', Icons.record_voice_over, <String>['RECITATION']),
  _TaskTab('practical', 'Activités pratiques', Icons.palette_outlined, <String>['PRACTICAL', 'PROJECT']),
];

class _StatusFilter {
  final String id;
  final String label;
  final List<String>? statuses;

  const _StatusFilter(this.id, this.label, this.statuses);
}

const List<_StatusFilter> _kStatusFilters = <_StatusFilter>[
  _StatusFilter('all', 'Tous', null),
  _StatusFilter('pending', 'À faire', <String>['PENDING', 'INCOMPLETE', 'TO_REDO']),
  _StatusFilter('done', 'Faits', <String>['DONE', 'RECITED', 'PRESENTED']),
  _StatusFilter('late', 'En retard', <String>['LATE', 'NOT_DONE', 'NOT_RECITED', 'NOT_PRESENTED']),
];

class ParentTasksScreen extends ConsumerStatefulWidget {
  const ParentTasksScreen({super.key});

  @override
  ConsumerState<ParentTasksScreen> createState() => _ParentTasksScreenState();
}

class _ParentTasksScreenState extends ConsumerState<ParentTasksScreen> {
  String _tab = 'all';
  String _statusFilter = 'all';
  bool _loading = true;
  String _error = '';
  List<Map<String, dynamic>> _tasks = const <Map<String, dynamic>>[];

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
    final String studentId = (children[idx]['id'] ?? '').toString();
    final _TaskTab tab = _kTabs.firstWhere((_TaskTab t) => t.id == _tab,
        orElse: () => _kTabs.first);
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final ParentRepository repo =
          ParentRepository(ref.read(apiClientProvider).dio);
      final List<Map<String, dynamic>> results;
      if (tab.taskTypes == null) {
        results = await repo.homeworks(studentId, yearId);
      } else {
        // Plusieurs types → fetchs parallèles fusionnés (comme le web).
        final List<List<Map<String, dynamic>>> parts = await Future.wait(
          tab.taskTypes!.map(
            (String t) async {
              try {
                return await repo.homeworks(studentId, yearId, taskType: t);
              } on ApiException {
                return const <Map<String, dynamic>>[];
              }
            },
          ),
        );
        results = parts.expand((List<Map<String, dynamic>> p) => p).toList();
      }
      if (!mounted) return;
      setState(() {
        _tasks = results;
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
        _error = 'Erreur lors du chargement des travaux.';
        _loading = false;
      });
    }
  }

  List<Map<String, dynamic>> get _visibleTasks {
    final _StatusFilter f = _kStatusFilters.firstWhere(
      (_StatusFilter f) => f.id == _statusFilter,
      orElse: () => _kStatusFilters.first,
    );
    List<Map<String, dynamic>> arr = _tasks;
    if (f.statuses != null) {
      arr = arr.where((Map<String, dynamic> t) {
        final String st = _statusOf(t);
        return f.statuses!.contains(st);
      }).toList();
    }
    // Tri par échéance (défaut web).
    arr = <Map<String, dynamic>>[...arr]..sort(
        (Map<String, dynamic> a, Map<String, dynamic> b) =>
            (DateTime.tryParse((a['dueDate'] ?? '').toString()) ?? DateTime(2000))
                .compareTo(DateTime.tryParse((b['dueDate'] ?? '').toString()) ??
                    DateTime(2000)));
    return arr;
  }

  String _statusOf(Map<String, dynamic> t) {
    final Map<String, dynamic> st =
        t['taskStatus'] is Map<String, dynamic> ? t['taskStatus'] as Map<String, dynamic> : const <String, dynamic>{};
    return (st['status'] ?? t['hwStatus'] ?? 'PENDING').toString();
  }

  int get _pendingCount => _tasks
      .where((Map<String, dynamic> t) =>
          _statusOf(t) == 'PENDING' || _statusOf(t) == 'LATE')
      .length;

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
    final String childName =
        '${(child['firstName'] ?? '').toString()} ${(child['lastName'] ?? '').toString()}';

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
                  child: const Icon(Icons.content_paste,
                      size: 20, color: HelmPalette.emeraldDeep),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Travaux & Suivi',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                      Text(
                        children.isEmpty ? 'Aucun enfant' : childName,
                        style: TextStyle(
                          fontSize: 12,
                          color: HelmPalette.graphite500.withValues(alpha: 0.95),
                        ),
                      ),
                    ],
                  ),
                ),
                if (!_loading && _pendingCount > 0)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    decoration: BoxDecoration(
                      color: HelmPalette.amber.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(HelmRadius.chip),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(Icons.notifications_active,
                            size: 13, color: HelmPalette.amber),
                        const SizedBox(width: 5),
                        Text(
                          '$_pendingCount à suivre',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: HelmPalette.amber,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (children.isEmpty)
            const ParentEmptyState(
              icon: Icons.groups,
              title: 'Aucun enfant lié à votre compte',
              message:
                  "Contactez l'administration de l'école pour lier vos enfants à votre compte.",
            )
          else ...<Widget>[
            if (children.length > 1)
              FadeSlideIn(
                delay: const Duration(milliseconds: 40),
                child: ChildSelectorChips(),
              ),
            if (children.length > 1) const SizedBox(height: 14),

            // ── Onglets types de travaux ──
            FadeSlideIn(
              delay: const Duration(milliseconds: 80),
              child: SizedBox(
                height: 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _kTabs.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (BuildContext context, int i) {
                    final _TaskTab t = _kTabs[i];
                    final bool active = t.id == _tab;
                    return InkWell(
                      borderRadius: BorderRadius.circular(HelmRadius.pill),
                      onTap: () {
                        setState(() => _tab = t.id);
                        _load();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: active
                              ? HelmPalette.emeraldDeep
                              : Colors.white,
                          borderRadius:
                              BorderRadius.circular(HelmRadius.pill),
                          border: Border.all(
                            color: active
                                ? HelmPalette.emeraldDeep
                                : HelmPalette.borderLight,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(t.icon,
                                size: 14,
                                color: active
                                    ? Colors.white
                                    : HelmPalette.graphite500),
                            const SizedBox(width: 6),
                            Text(
                              t.label,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: active
                                    ? Colors.white
                                    : HelmPalette.graphite700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 10),

            // ── Filtres de statut ──
            FadeSlideIn(
              delay: const Duration(milliseconds: 100),
              child: SizedBox(
                height: 34,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _kStatusFilters.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (BuildContext context, int i) {
                    final _StatusFilter f = _kStatusFilters[i];
                    final bool active = f.id == _statusFilter;
                    return InkWell(
                      borderRadius: BorderRadius.circular(HelmRadius.pill),
                      onTap: () => setState(() => _statusFilter = f.id),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: active
                              ? HelmPalette.navySite
                              : HelmPalette.cloud,
                          borderRadius:
                              BorderRadius.circular(HelmRadius.pill),
                          border: Border.all(
                            color: active
                                ? HelmPalette.navySite
                                : HelmPalette.borderLight,
                          ),
                        ),
                        child: Text(
                          f.label,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: active
                                ? Colors.white
                                : HelmPalette.graphite700,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 14),
            _body(),
          ],
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return HelmCard(
        child: Column(
          children: <Widget>[
            for (int i = 0; i < 4; i++) ...<Widget>[
              const ShimmerBox(width: double.infinity, height: 52, radius: HelmRadius.field),
              const SizedBox(height: 10),
            ],
          ],
        ),
      );
    }
    if (_error.isNotEmpty) {
      return ErrorPanel(message: _error, onRetry: _load);
    }
    final List<Map<String, dynamic>> visible = _visibleTasks;
    if (visible.isEmpty) {
      return ParentEmptyState(
        icon: Icons.inbox_outlined,
        title: 'Aucun travail dans cette catégorie',
        message:
            "Les devoirs et travaux donnés par les enseignants apparaîtront ici.",
      );
    }
    return Column(
      children: <Widget>[
        for (int i = 0; i < visible.length; i++)
          FadeSlideIn(
            delay: Duration(milliseconds: clampIdx(i * 40, 400)),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _taskCard(visible[i]),
            ),
          ),
      ],
    );
  }

  Widget _taskCard(Map<String, dynamic> t) {
    final Map<String, dynamic> st =
        t['taskStatus'] is Map<String, dynamic> ? t['taskStatus'] as Map<String, dynamic> : const <String, dynamic>{};
    final String status = (st['status'] ?? t['hwStatus'] ?? 'PENDING').toString();
    final String? description = _cleanDescription(t['description']);
    final num? score = st['score'] is num ? st['score'] as num : null;
    final String? appreciation = st['appreciation']?.toString();
    final bool evaluated = st['evaluatedAt'] != null;

    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Text(
                  (t['title'] ?? 'Sans titre').toString(),
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              statusBadge(taskStatusLabel(status), taskStatusColor(status),
                  fontSize: 10.5),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: HelmPalette.emeraldDeep.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(HelmRadius.chip),
                ),
                child: Text(
                  taskTypeLabel(t['taskType']?.toString()),
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.emeraldDeep,
                  ),
                ),
              ),
              if ((t['subjectName'] ?? '').toString().isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: HelmPalette.navySite.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(HelmRadius.chip),
                  ),
                  child: Text(
                    (t['subjectName'] ?? '').toString(),
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.navySite,
                    ),
                  ),
                ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(Icons.event_outlined,
                      size: 12, color: HelmPalette.amber),
                  const SizedBox(width: 3),
                  Text(
                    'À rendre : ${fmtDateLong(t['dueDate']?.toString())}',
                    style: TextStyle(
                      fontSize: 10.5,
                      color: HelmPalette.graphite500.withValues(alpha: 0.95),
                    ),
                  ),
                ],
              ),
            ],
          ),
          if (description != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              description,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.4,
                color: HelmPalette.graphite700.withValues(alpha: 0.9),
              ),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          if (evaluated) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: HelmPalette.cloud,
                borderRadius: BorderRadius.circular(HelmRadius.chip),
              ),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.grading_outlined,
                      size: 14, color: HelmPalette.emeraldDeep),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      score != null
                          ? 'Évaluation : $score/${t['maxScore'] ?? 20}${appreciation != null && appreciation.isNotEmpty ? ' — $appreciation' : ''}'
                          : 'Évalué par l\'enseignant',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: HelmPalette.graphite700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  String? _cleanDescription(dynamic raw) {
    if (raw == null) return null;
    String s = raw.toString();
    // Le web insère le HTML — on affiche le texte brut épuré.
    s = s.replaceAll(RegExp(r'<[^>]*>'), ' ').trim();
    if (s.isEmpty) return null;
    return s.length > 220 ? '${s.substring(0, 220)}…' : s;
  }
}
