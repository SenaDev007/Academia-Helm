import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/api_exception.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'parent_repository.dart';
import 'parent_state.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module 4 « Travaux & Suivi » — PARITÉ WEB COMPLÈTE (ParentTasksView) :
//   GET /parent/homeworks/:studentId?academicYearId=Y[&taskType=T]
// Onglets identiques au web : Tous · Devoirs & Exercices · Recherches &
// Exposés · Cahiers & Copies · Récitations · Activités pratiques.
// Filtres de statut : Tous / À faire / Faits / En retard + TRI
// (échéance / matière / statut). Cartes enrichies (parité web TaskCard) :
// badge type coloré, matière + classe, échéance + date de présentation,
// consigne / « Leçon / Retenons », observations de l'enseignant (ambre),
// pièces jointes cliquables, évaluation (badges « Cahier propre » /
// « Leçon copiée » pour LESSON, « Récitation réussie/échouée » pour
// RECITATION, note X/Y, appréciation, observation, « Évalué le … »).
// Lecture seule.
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

// Couleurs badges type — miroir TASK_TYPE_BADGE du web.
Color _typeColor(String? t) {
  switch (t) {
    case 'HOMEWORK':
      return HelmPalette.emeraldDeep;
    case 'RESEARCH':
      return HelmPalette.amber;
    case 'LESSON':
      return const Color(0xFF0D9488); // teal-600
    case 'RECITATION':
      return const Color(0xFF0891B2); // cyan-600
    case 'PRACTICAL':
      return const Color(0xFFF43F5E); // rose-500
    case 'PROJECT':
      return const Color(0xFF7C3AED); // violet-600
    default:
      return HelmPalette.graphite500;
  }
}

class ParentTasksScreen extends ConsumerStatefulWidget {
  const ParentTasksScreen({super.key});

  @override
  ConsumerState<ParentTasksScreen> createState() => _ParentTasksScreenState();
}

class _ParentTasksScreenState extends ConsumerState<ParentTasksScreen> {
  String _tab = 'all';
  String _statusFilter = 'all';
  // ⭐ 2026-12-14 — piste (écoles bilingues) : 'all' | 'FR' | 'EN'.
  String _trackFilter = 'all';
  bool _bilingual = false;
  String _sortBy = 'dueDate'; // dueDate | subject | status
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
    // ⭐ 2026-12-14 — mode bilingue de l'école (payload /parent/children).
    _bilingual = children[idx]['bilingualEnabled'] == true;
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
    // ⭐ 2026-12-14 — écoles bilingues : filtre PAR PISTE sur la langue de
    //    la matière (subjectLanguage ; null = héritage FR).
    if (_bilingual && _trackFilter != 'all') {
      arr = arr.where((Map<String, dynamic> t) {
        final String lang =
            (t['subjectLanguage'] ?? 'FR').toString().toUpperCase();
        return lang == _trackFilter;
      }).toList();
    }
    if (f.statuses != null) {
      arr = arr.where((Map<String, dynamic> t) {
        final String st = _statusOf(t);
        return f.statuses!.contains(st);
      }).toList();
    }
    // ⭐ Tri parité web : échéance (défaut) / matière / statut.
    arr = <Map<String, dynamic>>[...arr];
    if (_sortBy == 'subject') {
      arr.sort((Map<String, dynamic> a, Map<String, dynamic> b) =>
          (a['subjectName'] ?? '').toString().compareTo((b['subjectName'] ?? '').toString()));
    } else if (_sortBy == 'status') {
      arr.sort((Map<String, dynamic> a, Map<String, dynamic> b) =>
          _statusOf(a).compareTo(_statusOf(b)));
    } else {
      arr.sort((Map<String, dynamic> a, Map<String, dynamic> b) =>
          (DateTime.tryParse((a['dueDate'] ?? '').toString()) ?? DateTime(2000))
              .compareTo(DateTime.tryParse((b['dueDate'] ?? '').toString()) ??
                  DateTime(2000)));
    }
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
                // ⭐ Parité web — cloche de notifications (compteur PENDING+LATE).
                Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: HelmPalette.emeraldDeep.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(HelmRadius.field),
                    border: Border.all(
                        color: HelmPalette.emeraldDeep.withValues(alpha: 0.25)),
                  ),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: <Widget>[
                      const Icon(Icons.notifications_outlined,
                          size: 18, color: HelmPalette.emeraldDeep),
                      if (_pendingCount > 0)
                        Positioned(
                          top: -6,
                          right: -8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: HelmPalette.crimson600,
                              borderRadius:
                                  BorderRadius.circular(HelmRadius.pill),
                              border: Border.all(color: Colors.white, width: 1.4),
                            ),
                            child: Text(
                              _pendingCount > 99 ? '99+' : '$_pendingCount',
                              style: const TextStyle(
                                fontSize: 8.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: _loading ? null : _load,
                  tooltip: 'Rafraîchir',
                  icon: const Icon(Icons.refresh, size: 20),
                  color: HelmPalette.graphite500,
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

            // ── Filtres de statut + tri (parité web) ──
            FadeSlideIn(
              delay: const Duration(milliseconds: 100),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: HelmPalette.emeraldDeep.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(HelmRadius.field),
                  border: Border.all(
                      color: HelmPalette.emeraldDeep.withValues(alpha: 0.22)),
                ),
                child: Column(
                  children: <Widget>[
                    // ⭐ 2026-12-14 — filtre PAR PISTE (écoles bilingues).
                    if (_bilingual)
                      SizedBox(
                        height: 32,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: <Widget>[
                            for (final (String, String) p in <(String, String)>[
                              ('all', 'Toutes pistes'),
                              ('FR', 'Piste francophone'),
                              ('EN', 'Piste anglophone'),
                            ])
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: InkWell(
                                  borderRadius:
                                      BorderRadius.circular(HelmRadius.pill),
                                  onTap: () =>
                                      setState(() => _trackFilter = p.$1),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 6),
                                    decoration: BoxDecoration(
                                      color: _trackFilter == p.$1
                                          ? HelmPalette.navySite
                                          : Colors.white,
                                      borderRadius: BorderRadius.circular(
                                          HelmRadius.pill),
                                      border: Border.all(
                                        color: _trackFilter == p.$1
                                            ? HelmPalette.navySite
                                            : HelmPalette.borderLight,
                                      ),
                                    ),
                                    child: Text(
                                      p.$2,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: _trackFilter == p.$1
                                            ? Colors.white
                                            : HelmPalette.graphite700,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    SizedBox(
                      height: 32,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _kStatusFilters.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 8),
                        itemBuilder: (BuildContext context, int i) {
                          final _StatusFilter f = _kStatusFilters[i];
                          final bool active = f.id == _statusFilter;
                          return InkWell(
                            borderRadius:
                                BorderRadius.circular(HelmRadius.pill),
                            onTap: () => setState(() => _statusFilter = f.id),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 6),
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
                              child: Text(
                                f.label,
                                style: TextStyle(
                                  fontSize: 11,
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
                    const SizedBox(height: 6),
                    Row(
                      children: <Widget>[
                        Text(
                          'TRIER PAR',
                          style: TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                            color: HelmPalette.graphite500.withValues(alpha: 0.9),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Container(
                            height: 30,
                            padding:
                                const EdgeInsets.symmetric(horizontal: 10),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius:
                                  BorderRadius.circular(HelmRadius.chip),
                              border: Border.all(
                                  color: HelmPalette.borderLight),
                            ),
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<String>(
                                value: _sortBy,
                                isExpanded: true,
                                icon: const Icon(Icons.expand_more,
                                    size: 16, color: HelmPalette.graphite500),
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: HelmPalette.graphite700,
                                ),
                                items: const <DropdownMenuItem<String>>[
                                  DropdownMenuItem<String>(
                                      value: 'dueDate',
                                      child: Text("Date d'échéance")),
                                  DropdownMenuItem<String>(
                                      value: 'subject',
                                      child: Text('Matière')),
                                  DropdownMenuItem<String>(
                                      value: 'status',
                                      child: Text('Statut')),
                                ],
                                onChanged: (String? v) {
                                  if (v != null) {
                                    setState(() => _sortBy = v);
                                  }
                                },
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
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
      final bool isAll = _tab == 'all';
      final _TaskTab tab = _kTabs.firstWhere(
        (_TaskTab t) => t.id == _tab,
        orElse: () => _kTabs.first,
      );
      return ParentEmptyState(
        icon: Icons.inbox_outlined,
        title: isAll
            ? 'Aucun devoir/exercice pour cette période'
            : 'Aucune tâche de ce type (${tab.label.toLowerCase()})',
        message: isAll
            ? 'Les prochains travaux donnés par les enseignants apparaîtront ici automatiquement.'
            : "Aucune activité de cette catégorie n'a été programmée pour le moment.",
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

  // ═════════════════════════════════════════════════════════════════════
  // TaskCard — parité web (read-only)
  // ═════════════════════════════════════════════════════════════════════

  Widget _taskCard(Map<String, dynamic> t) {
    final Map<String, dynamic> st =
        t['taskStatus'] is Map<String, dynamic>
            ? t['taskStatus'] as Map<String, dynamic>
            : const <String, dynamic>{};
    final String status = (st['status'] ?? t['hwStatus'] ?? 'PENDING').toString();
    final String? description = _plainText(t['description']);
    final String observations = _plainText(t['observations']) ?? '';
    final List<Map<String, dynamic>> attachments = _attachmentsOf(t['attachments']);
    final String taskType = (t['taskType'] ?? 'HOMEWORK').toString();
    final num? score = st['score'] is num ? st['score'] as num : null;
    final num? maxScore = _numOrNull(t['maxScore']);
    final String? appreciation =
        (st['appreciation'] ?? '').toString().isEmpty
            ? null
            : (st['appreciation'] ?? '').toString();
    final String? observation =
        (st['observation'] ?? '').toString().isEmpty
            ? null
            : (st['observation'] ?? '').toString();
    final String? evaluatedAt = (st['evaluatedAt'] ?? '').toString().isEmpty
        ? null
        : (st['evaluatedAt'] ?? '').toString();
    final String? presentationDate =
        (t['presentationDate'] ?? '').toString().isEmpty
            ? null
            : (t['presentationDate'] ?? '').toString();
    final bool hasEvaluation = evaluatedAt != null ||
        appreciation != null ||
        observation != null ||
        (score != null && maxScore != null);
    final Color tColor = _typeColor(taskType);

    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // ── Badges type + statut ──
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: tColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(HelmRadius.chip),
                ),
                child: Text(
                  taskTypeLabel(taskType).toUpperCase(),
                  style: TextStyle(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                    color: tColor,
                  ),
                ),
              ),
              const Spacer(),
              statusBadge(taskStatusLabel(status), taskStatusColor(status),
                  fontSize: 9.5),
            ],
          ),
          const SizedBox(height: 7),
          // ── Titre ──
          Text(
            (t['title'] ?? 'Sans titre').toString(),
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: HelmPalette.navy900,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          // ── Matière · classe ──
          if ((t['subjectName'] ?? '').toString().isNotEmpty ||
              (t['className'] ?? '').toString().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: 10,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  if ((t['subjectName'] ?? '').toString().isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(Icons.menu_book_outlined,
                            size: 12, color: HelmPalette.emeraldDeep),
                        const SizedBox(width: 4),
                        Text(
                          (t['subjectName'] ?? '').toString(),
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: HelmPalette.graphite700,
                          ),
                        ),
                        if ((t['subjectCode'] ?? '').toString().isNotEmpty)
                          Text(
                            ' · ${(t['subjectCode'] ?? '').toString()}',
                            style: TextStyle(
                                fontSize: 10,
                                color: HelmPalette.graphite500
                                    .withValues(alpha: 0.9)),
                          ),
                      ],
                    ),
                  if ((t['className'] ?? '').toString().isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(Icons.school_outlined,
                            size: 12, color: HelmPalette.emeraldDeep),
                        const SizedBox(width: 4),
                        Text(
                          (t['className'] ?? '').toString(),
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: HelmPalette.graphite700,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          // ── Dates : échéance + présentation ──
          Wrap(
            spacing: 14,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(Icons.event_outlined,
                      size: 12, color: HelmPalette.emeraldDeep),
                  const SizedBox(width: 4),
                  Text(
                    'Échéance : ${fmtDate(t['dueDate']?.toString())}',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: HelmPalette.graphite700.withValues(alpha: 0.95),
                    ),
                  ),
                ],
              ),
              if (presentationDate != null)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(Icons.co_present_outlined,
                        size: 12, color: HelmPalette.amber),
                    const SizedBox(width: 4),
                    Text(
                      'Présentation : ${fmtDate(presentationDate)}',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: HelmPalette.graphite700.withValues(alpha: 0.95),
                      ),
                    ),
                  ],
                ),
            ],
          ),
          // ── Consigne / Leçon / Retenons ──
          if (description != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              taskType == 'LESSON' ? 'LEÇON / RETENONS' : 'CONSIGNE',
              style: TextStyle(
                fontSize: 8.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
                color: HelmPalette.graphite500.withValues(alpha: 0.85),
              ),
            ),
            const SizedBox(height: 3),
            Text(
              description,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.45,
                color: HelmPalette.graphite700.withValues(alpha: 0.95),
              ),
            ),
          ],
          // ── Observations de l'enseignant (ambre — parité web) ──
          if (observations.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: HelmPalette.amber.withValues(alpha: 0.09),
                border:
                    Border.all(color: HelmPalette.amber.withValues(alpha: 0.35)),
                borderRadius: BorderRadius.circular(HelmRadius.chip),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      const Icon(Icons.sticky_note_2_outlined,
                          size: 12, color: HelmPalette.goldText),
                      const SizedBox(width: 5),
                      const Text(
                        "OBSERVATIONS DE L'ENSEIGNANT",
                        style: TextStyle(
                          fontSize: 8.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                          color: HelmPalette.goldText,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    observations,
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.4,
                      color: HelmPalette.graphite700.withValues(alpha: 0.95),
                    ),
                  ),
                ],
              ),
            ),
          ],
          // ── Pièces jointes (cliquables — parité web) ──
          if (attachments.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              'PIÈCES JOINTES',
              style: TextStyle(
                fontSize: 8.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
                color: HelmPalette.graphite500.withValues(alpha: 0.85),
              ),
            ),
            const SizedBox(height: 5),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (int i = 0; i < attachments.length; i++)
                  _attachmentChip(attachments[i], i),
              ],
            ),
          ],
          // ── Évaluation (emerald — parité web) ──
          if (hasEvaluation) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: HelmPalette.emeraldDeep.withValues(alpha: 0.07),
                border: Border.all(
                    color: HelmPalette.emeraldDeep.withValues(alpha: 0.3)),
                borderRadius: BorderRadius.circular(HelmRadius.chip),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      const Icon(Icons.check_circle_outline,
                          size: 12, color: HelmPalette.emeraldDeep),
                      const SizedBox(width: 5),
                      Text(
                        taskType == 'LESSON' ? 'CONTRÔLE DU CAHIER' : 'ÉVALUATION',
                        style: const TextStyle(
                          fontSize: 8.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                          color: HelmPalette.emeraldDeep,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  // Badges LESSON : Cahier propre / à refaire · leçon copiée…
                  if (taskType == 'LESSON' && status != 'PENDING')
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: <Widget>[
                        _evalBadge(
                          status == 'TO_REDO' ? 'Cahier à refaire' : 'Cahier propre',
                          status == 'TO_REDO',
                        ),
                        if (status == 'DONE')
                          _evalBadge('Leçon copiée', false),
                        if (status == 'INCOMPLETE')
                          _evalBadge('Copie partielle', true),
                        if (status == 'NOT_DONE')
                          _evalBadge('Leçon non copiée', true),
                        if (status == 'TO_REDO') _evalBadge('À refaire', true),
                      ],
                    ),
                  // Badges RECITATION : réussie / échouée
                  if (taskType == 'RECITATION' && status != 'PENDING')
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: <Widget>[
                        if (status == 'RECITED')
                          _evalBadge('Récitation réussie', false),
                        if (status == 'NOT_RECITED')
                          _evalBadge('Récitation échouée', true),
                      ],
                    ),
                  if (score != null && maxScore != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'Note : ${_scoreText(score)}/${_scoreText(maxScore)}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF065F46),
                        ),
                      ),
                    ),
                  if (appreciation != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        'Appréciation : $appreciation',
                        style: TextStyle(
                          fontSize: 10.5,
                          color:
                              HelmPalette.graphite700.withValues(alpha: 0.95),
                        ),
                      ),
                    ),
                  if (observation != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        'Observation : $observation',
                        style: TextStyle(
                          fontSize: 10.5,
                          color:
                              HelmPalette.graphite700.withValues(alpha: 0.95),
                        ),
                      ),
                    ),
                  if (evaluatedAt != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'Évalué le ${fmtDateLong(evaluatedAt)}',
                        style: TextStyle(
                          fontSize: 9.5,
                          color:
                              HelmPalette.emeraldDeep.withValues(alpha: 0.85),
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

  Widget _evalBadge(String label, bool negative) {
    final Color color = negative ? HelmPalette.crimson600 : HelmPalette.emeraldDeep;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(HelmRadius.pill),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }

  Widget _attachmentChip(Map<String, dynamic> att, int idx) {
    final String url = att['url']?.toString() ?? '';
    final String name = (att['name'] ?? '').toString().isEmpty
        ? 'Pièce ${idx + 1}'
        : att['name'].toString();
    return InkWell(
      borderRadius: BorderRadius.circular(HelmRadius.chip),
      onTap: url.isEmpty
          ? null
          : () async {
              final Uri uri = Uri.tryParse(url) ?? Uri();
              final bool ok = await launchUrl(
                uri,
                mode: LaunchMode.externalApplication,
              ).catchError((Object _) => false);
              if (!ok && mounted) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                  content: Text("Impossible d'ouvrir la pièce jointe."),
                  backgroundColor: HelmPalette.crimson600,
                ));
              }
            },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: HelmPalette.cloud,
          borderRadius: BorderRadius.circular(HelmRadius.chip),
          border: Border.all(color: HelmPalette.borderLight),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.download_outlined,
                size: 13, color: HelmPalette.navySite),
            const SizedBox(width: 5),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 170),
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: HelmPalette.graphite700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ─── Parsing (miroir web parseAttachments / parseText) ──────────────────

  List<Map<String, dynamic>> _attachmentsOf(dynamic raw) {
    dynamic list;
    if (raw is List) {
      list = raw;
    } else if (raw is String && raw.isNotEmpty) {
      try {
        final dynamic p = jsonDecode(raw);
        if (p is List) {
          list = p;
        } else {
          return const <Map<String, dynamic>>[];
        }
      } catch (_) {
        return const <Map<String, dynamic>>[];
      }
    } else {
      return const <Map<String, dynamic>>[];
    }
    final List<Map<String, dynamic>> out = <Map<String, dynamic>>[];
    for (int i = 0; i < list.length; i++) {
      final dynamic att = list[i];
      String url = '';
      String name = '';
      if (att is String) {
        url = att;
        final List<String> seg = att.split('/');
        name = seg.isNotEmpty ? seg.last : att;
      } else if (att is Map<String, dynamic>) {
        url = (att['url'] ?? att['path'] ?? att['link'] ?? att['downloadUrl'] ?? '')
            .toString();
        name = (att['name'] ??
                att['fileName'] ??
                att['originalName'] ??
                '')
            .toString();
        if (name.isEmpty && url.isNotEmpty) {
          final List<String> seg = url.split('/');
          name = seg.isNotEmpty ? seg.last : '';
        }
      }
      if (url.isEmpty) continue;
      out.add(<String, dynamic>{'url': url, 'name': name});
    }
    return out;
  }

  String? _plainText(dynamic raw) {
    if (raw == null) return null;
    if (raw is num) return raw.toString();
    if (raw is String) {
      final String s = raw.replaceAll(RegExp(r'<br\s*/?>'), '\n')
          .replaceAll(RegExp(r'</(p|div|li|h[1-6])>'), '\n')
          .replaceAll(RegExp(r'<[^>]*>'), '')
          .replaceAll('&nbsp;', ' ')
          .replaceAll('&amp;', '&')
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>')
          .trim();
      if (s.isEmpty) return null;
      return s;
    }
    if (raw is List) {
      final List<String> parts = <String>[];
      for (final dynamic r in raw) {
        if (r is String) {
          parts.add(r);
        } else if (r is Map<String, dynamic>) {
          parts.add((r['text'] ?? r['content'] ?? r['message'] ?? r.toString())
              .toString());
        } else {
          parts.add(r.toString());
        }
      }
      final String s = parts
          .where((String p) => p.isNotEmpty)
          .join('\n')
          .trim();
      return s.isEmpty ? null : s;
    }
    final String s = raw.toString();
    return s.isEmpty ? null : s;
  }

  String _scoreText(num v) =>
      v == v.truncateToDouble() ? v.truncate().toString() : v.toString();
}

num? _numOrNull(dynamic v) {
  if (v is num) return v;
  if (v is String) return num.tryParse(v);
  return null;
}
