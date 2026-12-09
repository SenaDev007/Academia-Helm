import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'parent_repository.dart';
import 'parent_state.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module 5 « Cahier journal » — miroir du web /app/parent/cahier-journal :
//   GET /parent/weeks/:classId?academicYearId=          (semaines dispo)
//   GET /parent/cahier-journal/:classId?academicYearId=&weekStart=YYYY-MM-DD
// Navigation semaines (précédent / suivant / chips des semaines existantes),
// statut de validation, entrées par jour → matière (clés identiques au JSON
// backend : « lundi », « mardi »…).
// ═══════════════════════════════════════════════════════════════════════════

class ParentCahierScreen extends ConsumerStatefulWidget {
  const ParentCahierScreen({super.key});

  @override
  ConsumerState<ParentCahierScreen> createState() => _ParentCahierScreenState();
}

class _ParentCahierScreenState extends ConsumerState<ParentCahierScreen> {
  bool _loading = true;
  String _error = '';
  String _weekStart = currentWeekStart();
  Map<String, dynamic> _data = const <String, dynamic>{};
  List<Map<String, dynamic>> _weeks = const <Map<String, dynamic>>[];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _load();
      _loadWeeks();
    });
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
    final String? classId = (children[idx]['classId'] ?? '').toString();
    if (classId.isEmpty) {
      if (!mounted) return;
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final ParentRepository repo =
          ParentRepository(ref.read(apiClientProvider).dio);
      final Map<String, dynamic> data =
          await repo.cahierJournal(classId, yearId, weekStart: _weekStart);
      if (!mounted) return;
      setState(() {
        _data = data;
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
        _error = 'Impossible de charger le cahier journal de cette semaine.';
        _loading = false;
      });
    }
  }

  Future<void> _loadWeeks() async {
    final List<Map<String, dynamic>> children = ref.read(childrenProvider);
    final String? yearId = ref.read(parentAcademicYearIdProvider);
    final int idx =
        clampIdx(ref.read(selectedChildIndexProvider) ?? 0, children.length - 1);
    if (children.isEmpty || yearId == null) return;
    final String? classId = (children[idx]['classId'] ?? '').toString();
    if (classId.isEmpty) return;
    try {
      final List<Map<String, dynamic>> weeks = await ParentRepository(
        ref.read(apiClientProvider).dio,
      ).weeks(classId, yearId);
      if (!mounted || weeks.isEmpty) return;
      setState(() => _weeks = weeks);
    } catch (_) {
      // Silencieux : la navigation par chips reste optionnelle.
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> children = ref.watch(childrenProvider);
    final int? selected = ref.watch(selectedChildIndexProvider);

    ref.listen<int?>(selectedChildIndexProvider, (int? prev, int? next) {
      if (prev != next) {
        _load();
        _loadWeeks();
      }
    });

    final int idx = clampIdx(selected ?? 0, children.length - 1);
    final Map<String, dynamic> child =
        children.isNotEmpty ? children[idx] : const <String, dynamic>{};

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
                  child: const Icon(Icons.menu_book,
                      size: 20, color: HelmPalette.emeraldDeep),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Cahier journal',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                      Text(
                        (child['className'] ?? 'Classe non assignée').toString(),
                        style: TextStyle(
                          fontSize: 12,
                          color: HelmPalette.graphite500.withValues(alpha: 0.95),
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
          else if ((child['classId'] ?? '').toString().isEmpty)
            const ParentEmptyState(
              icon: Icons.class_outlined,
              title: 'Aucune classe rattachée',
              message:
                  "Cet enfant n'est pas encore rattaché à une classe pour l'année courante.",
            )
          else ...<Widget>[
            if (children.length > 1)
              FadeSlideIn(
                delay: const Duration(milliseconds: 40),
                child: ChildSelectorChips(),
              ),
            if (children.length > 1) const SizedBox(height: 14),

            // ── Navigation semaines ──
            FadeSlideIn(
              delay: const Duration(milliseconds: 80),
              child: HelmCard(
                padding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 10),
                child: Row(
                  children: <Widget>[
                    IconButton(
                      onPressed: () {
                        setState(
                            () => _weekStart = shiftWeek(_weekStart, -7));
                        _load();
                      },
                      icon: const Icon(Icons.chevron_left, size: 20),
                      color: HelmPalette.graphite700,
                      tooltip: 'Semaine précédente',
                    ),
                    Expanded(
                      child: Column(
                        children: <Widget>[
                          Text(
                            'Semaine du ${fmtDayMonth(_weekStart)}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.navy900,
                            ),
                          ),
                          Text(
                            'au ${fmtDayMonth(shiftWeek(_weekStart, 4))}',
                            style: TextStyle(
                              fontSize: 11,
                              color:
                                  HelmPalette.graphite500.withValues(alpha: 0.95),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () {
                        setState(
                            () => _weekStart = shiftWeek(_weekStart, 7));
                        _load();
                      },
                      icon: const Icon(Icons.chevron_right, size: 20),
                      color: HelmPalette.graphite700,
                      tooltip: 'Semaine suivante',
                    ),
                  ],
                ),
              ),
            ),

            // ── Chips des semaines disponibles ──
            if (_weeks.isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              SizedBox(
                height: 34,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _weeks.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (BuildContext context, int i) {
                    final String ws =
                        (_weeks[i]['weekStart'] ?? '').toString();
                    final bool active = ws == _weekStart;
                    return InkWell(
                      borderRadius: BorderRadius.circular(HelmRadius.chip),
                      onTap: () {
                        if (ws.isEmpty) return;
                        setState(() => _weekStart = ws);
                        _load();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: active
                              ? HelmPalette.emeraldDeep
                              : Colors.white,
                          borderRadius:
                              BorderRadius.circular(HelmRadius.chip),
                          border: Border.all(
                            color: active
                                ? HelmPalette.emeraldDeep
                                : HelmPalette.borderLight,
                          ),
                        ),
                        child: Text(
                          fmtDayMonth(ws),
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
            ],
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
            const ShimmerBox(width: 200, height: 12),
            const SizedBox(height: 10),
            for (int i = 0; i < 3; i++) ...<Widget>[
              const ShimmerBox(width: double.infinity, height: 40, radius: HelmRadius.field),
              const SizedBox(height: 8),
            ],
          ],
        ),
      );
    }
    if (_error.isNotEmpty) {
      return ErrorPanel(message: _error, onRetry: _load);
    }
    // Le backend renvoie available=false avec un message quand la semaine
    // n'a pas de cahier (jamais 404) — même logique que le web.
    if (_data.isEmpty || _data['available'] != true) {
      return ParentEmptyState(
        icon: Icons.menu_book_outlined,
        title: _data['message']?.toString() ??
            'Cahier journal non disponible pour cette semaine.',
        message:
            "Le cahier journal est rempli chaque semaine par l'enseignant titulaire.",
      );
    }

    final String className = (_data['className'] ?? '—').toString();
    final String? teacherName = _data['teacherName']?.toString();
    final String status = (_data['status'] ?? '').toString();
    final Map<String, dynamic> entries = _parseEntries(_data['entries']);

    return FadeSlideIn(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // ── En-tête cahier ──
          HelmCard(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const Icon(Icons.auto_stories,
                        size: 15, color: HelmPalette.graphite500),
                    const SizedBox(width: 6),
                    const Text('Classe : ',
                        style: TextStyle(
                            fontSize: 12.5, color: HelmPalette.graphite500)),
                    Text(
                      className,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                    const Spacer(),
                    statusBadge(_statusLabel(status), _statusColor(status),
                        fontSize: 10.5),
                  ],
                ),
                if (teacherName != null && teacherName.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Titulaire : $teacherName',
                      style: TextStyle(
                        fontSize: 11,
                        color: HelmPalette.graphite500.withValues(alpha: 0.95),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // ── Entrées par jour ──
          if (entries.isEmpty)
            const ParentEmptyState(
              icon: Icons.menu_book_outlined,
              title: 'Aucune entrée enregistrée',
              message: "L'enseignant n'a pas encore rempli le cahier cette semaine.",
            )
          else
            ..._buildDays(entries),
        ],
      ),
    );
  }

  List<Widget> _buildDays(Map<String, dynamic> entries) {
    final List<String> order = <String>[
      'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche',
    ];
    final List<String> keys = entries.keys
        .where((String k) => entries[k] is Map<String, dynamic>)
        .toList()
      ..sort((String a, String b) {
        final int ia = order.indexOf(a.toLowerCase());
        final int ib = order.indexOf(b.toLowerCase());
        return (ia < 0 ? 99 : ia) - (ib < 0 ? 99 : ib);
      });
    if (keys.isEmpty) {
      return <Widget>[
        const ParentEmptyState(
          icon: Icons.menu_book_outlined,
          title: 'Aucune entrée enregistrée',
          message:
              "L'enseignant n'a pas encore rempli le cahier cette semaine.",
        ),
      ];
    }
    final List<Widget> widgets = <Widget>[];
    for (int i = 0; i < keys.length; i++) {
      final String day = keys[i];
      final Map<String, dynamic> subjects =
          entries[day] as Map<String, dynamic>;
      final List<String> subjectKeys = subjects.keys
          .where((String k) =>
              k != 'observations' &&
              k != 'directorObservation' &&
              k != '_key' &&
              (subjects[k] != null && subjects[k].toString().isNotEmpty))
          .toList();
      widgets.add(
        FadeSlideIn(
          delay: Duration(milliseconds: i * 40),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: HelmPalette.navySite.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(HelmRadius.chip),
                    border: Border(
                      left: BorderSide(
                          color: HelmPalette.emerald, width: 3),
                    ),
                  ),
                  child: Text(
                    _cap(day),
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navy900,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                if (subjectKeys.isEmpty)
                  HelmCard(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      'Rien enregistré pour ce jour.',
                      style: TextStyle(
                        fontSize: 12,
                        fontStyle: FontStyle.italic,
                        color: HelmPalette.graphite500.withValues(alpha: 0.9),
                      ),
                    ),
                  )
                else
                  HelmCard(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(
                      children: <Widget>[
                        for (int j = 0; j < subjectKeys.length; j++) ...<Widget>[
                          Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 8),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                SizedBox(
                                  width: 112,
                                  child: Text(
                                    _cap(subjectKeys[j]),
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: HelmPalette.emeraldDeep,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Text(
                                    _plain(subjects[subjectKeys[j]]),
                                    style: TextStyle(
                                      fontSize: 12,
                                      height: 1.4,
                                      color: HelmPalette.graphite700
                                          .withValues(alpha: 0.92),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (j < subjectKeys.length - 1)
                            const Divider(height: 1, indent: 12, endIndent: 12),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }
    return widgets;
  }

  Map<String, dynamic> _parseEntries(dynamic raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is String && raw.isNotEmpty) {
      try {
        final dynamic parsed = jsonDecode(raw);
        if (parsed is Map<String, dynamic>) return parsed;
      } catch (_) {
        return const <String, dynamic>{};
      }
    }
    return const <String, dynamic>{};
  }

  String _plain(dynamic v) {
    String s = v?.toString() ?? '';
    s = s.replaceAll(RegExp(r'<[^>]*>'), ' ').trim();
    return s.isEmpty ? '—' : s;
  }

  String _cap(String s) => s.isEmpty
      ? s
      : '${s.substring(0, 1).toUpperCase()}${s.substring(1).toLowerCase()}';

  String _statusLabel(String status) {
    switch (status) {
      case 'VALIDATED':
        return 'Validé';
      case 'SUBMITTED':
        return 'En attente de validation';
      default:
        return status.isEmpty ? 'Brouillon' : status;
    }
  }

  Color _statusColor(String status) {
    switch (status) {
      case 'VALIDATED':
        return HelmPalette.emeraldDeep;
      case 'SUBMITTED':
        return HelmPalette.amber;
      default:
        return HelmPalette.graphite500;
    }
  }
}
