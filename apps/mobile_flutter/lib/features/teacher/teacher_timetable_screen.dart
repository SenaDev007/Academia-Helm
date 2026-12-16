import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:collection/collection.dart';

import '../../core/auth/academic_year_controller.dart';
import '../../core/i18n/helm_l10n.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/auth/year_helpers.dart';
import '../../core/theme/helm_motion.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import '../../shared/widgets/timetable_grid.dart';
import 'teacher_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Emploi du Temps enseignant — réplique de `/app/teacher/timetable/page.tsx` :
//   GET /pedagogy/teacher-profiles → matching user (email/matricule/userId)
//   GET /pedagogy/teacher-class-assignments → classes officielles
//   GET /timetables?academicYearId → GET /timetables/:id → entries filtrées
//   (classe du teacher OU entrée globale).
// ⭐ 2026-12-16 — PARITÉ WEB STRICTE : la grille lecture-seule = TimetableView
//   web (TimetableGridView partagé) : « Horaire » + jours configurés +
//   créneaux de la config + cérémonial intégré + « 30min (8h15-8h45) » +
//   enseignant · salle. Une grille PAR classe (groupe officialClassId).
// ═══════════════════════════════════════════════════════════════════════════

class TeacherTimetableScreen extends ConsumerStatefulWidget {
  const TeacherTimetableScreen({super.key});

  @override
  ConsumerState<TeacherTimetableScreen> createState() =>
      _TeacherTimetableScreenState();
}

class _TeacherTimetableScreenState extends ConsumerState<TeacherTimetableScreen> {

  /// ⭐ piste anglophone — UI EN (mono-piste EN du scope serveur).
  bool get _isEn => ref.watch(helmIsEnglishProvider);
  TeacherRepository? _repo;
  bool _loading = true;
  String? _error;
  TeacherTimetableData? _data;
  String? _selectedClassId; // null = « Toutes mes classes »

  /// ⭐ PARITÉ WEB : configs de grille par schoolLevelId (TimetableView
  ///    fetch /timetable-engine/config pour CHAQUE timetable).
  final Map<String, (List<int>, List<TimetableGridBlock>)> _gridConfigs =
      <String, (List<int>, List<TimetableGridBlock>)>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final AuthState auth = ref.read(authControllerProvider);
    final String userId = auth.user?.id ?? '';
    // ⭐ Attend l'année scolaire résolue (parité teacher_exams_screen — élimine
    //    la course entre le premier rendu et la résolution réseau).
    final AcademicYearState ys = await ensureAcademicYearFrom(ref);
    final String? yearId = ys.yearId ?? academicYearIdFrom(ref) ?? auth.tenant?.academicYearId;
    if (userId.isEmpty || yearId == null || yearId.isEmpty) {
      setState(() {
        _loading = false;
        _error = 'Année scolaire introuvable — reconnectez-vous.';
      });
      return;
    }
    _repo ??= TeacherRepository(ref.read(apiClientProvider).dio);
    try {
      final TeacherTimetableData data = await _repo!.myTimetable(
        academicYearId: yearId,
        userId: userId,
        email: auth.user?.email,
        // ⭐ Matricule : 4ᵉ branche du matching web (profils matricule-only).
        matricule: auth.user?.teacherMatricule,
      );
      if (!mounted) return;
      setState(() {
        _data = data;
        _gridConfigs.clear();
        // Auto-sélection web : une seule classe ⇒ sélectionnée par défaut.
        if (data.teacherClasses.length == 1) {
          _selectedClassId = data.teacherClasses.first.id;
        } else {
          _selectedClassId = null;
        }
        _loading = false;
      });
      await _loadGridConfigs();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  List<TeacherTimetableEntry> get _filtered {
    final List<TeacherTimetableEntry> all = _data?.entries ?? const <TeacherTimetableEntry>[];
    if (_selectedClassId == null) return all;
    return all
        .where((TeacherTimetableEntry e) =>
            e.isGlobal || e.officialClassId == _selectedClassId)
        .toList();
  }

  /// Fetch des configs de grille (miroir TimetableView web) — silencieux :
  /// la grille retombe sur les défauts web si la config est absente.
  Future<void> _loadGridConfigs() async {
    final Set<String> levelIds = <String>{
      for (final TeacherTimetableEntry e in _data?.entries ?? const <TeacherTimetableEntry>[])
        if (e.schoolLevelId != null && e.schoolLevelId!.isNotEmpty) e.schoolLevelId!,
    };
    final String? yearId = academicYearIdFrom(ref) ?? ref.read(authControllerProvider).tenant?.academicYearId;
    if (_repo == null || yearId == null || levelIds.isEmpty) return;
    for (final String levelId in levelIds) {
      if (_gridConfigs.containsKey(levelId)) continue;
      try {
        final (List<int>, List<({String start, String end, String type, List<int> activeDays})>) res =
            await _repo!.timetableConfig(schoolLevelId: levelId, academicYearId: yearId);
        if (!mounted) return;
        setState(() {
          _gridConfigs[levelId] = (
            res.$1,
            [
              for (final ({String start, String end, String type, List<int> activeDays}) b in res.$2)
                TimetableGridBlock(
                    start: b.start,
                    end: b.end,
                    type: b.type,
                    activeDays: b.activeDays),
            ],
          );
        });
      } catch (_) {
        // Silencieux — défauts web.
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool multiClasses = (_data?.teacherClasses.length ?? 0) > 1;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              FadeSlideIn(
                child: HelmCard(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: HelmPalette.navy700.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(HelmRadius.field),
                        ),
                        child: const Icon(Icons.calendar_month_outlined,
                            size: 20, color: HelmPalette.navy700),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            const Text(
                              'Mon Emploi du Temps',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.navy900,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              _filtered.isNotEmpty
                                  ? '${_filtered.length} créneau(x) cette semaine'
                                  : 'Aucun emploi du temps configuré pour le moment',
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: HelmPalette.graphite500,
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
              ),

              // ── Switcher de classe (2+ classes, comme le web) ──
              if (multiClasses) ...<Widget>[
                const SizedBox(height: 12),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: <Widget>[
                      _ClassChip(
                        label: helmL(_isEn)('Toutes mes classes', 'All my classes'),
                        selected: _selectedClassId == null,
                        onTap: () => setState(() => _selectedClassId = null),
                      ),
                      ...(_data?.teacherClasses ?? const <({String id, String name})>[]).map(
                        (({String id, String name}) c) => _ClassChip(
                          label: c.name,
                          selected: _selectedClassId == c.id,
                          onTap: () => setState(() => _selectedClassId = c.id),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 12),

              if (_error != null) ...<Widget>[
                ErrorPanel(message: 'Chargement impossible : $_error', onRetry: _load),
              ] else if (_loading) ...<Widget>[
                ...List<Widget>.generate(
                  3,
                  (int i) => const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: HelmCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          ShimmerBox(width: 110, height: 14),
                          SizedBox(height: 12),
                          ShimmerBox(height: 46, radius: HelmRadius.field),
                          SizedBox(height: 8),
                          ShimmerBox(height: 46, radius: HelmRadius.field),
                        ],
                      ),
                    ),
                  ),
                ),
              ] else if (_filtered.isEmpty) ...<Widget>[
                HelmCard(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    children: <Widget>[
                      const Icon(Icons.calendar_month_outlined,
                          size: 38, color: HelmPalette.borderInput),
                      const SizedBox(height: 10),
                      const Text(
                        'Aucun emploi du temps disponible',
                        textAlign: TextAlign.center,
                        style:
                            TextStyle(fontSize: 13.5, color: HelmPalette.graphite700),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'La direction n\u2019a pas encore configuré votre emploi du temps.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 12,
                            color: HelmPalette.graphite500.withValues(alpha: 0.85)),
                      ),
                    ],
                  ),
                ),
              ] else ...<Widget>[
                ..._buildGroups(),
                const SizedBox(height: 12),
                FadeSlideIn(
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: HelmPalette.gold500.withValues(alpha: 0.10),
                      border: Border.all(
                          color: HelmPalette.gold500.withValues(alpha: 0.45)),
                      borderRadius: BorderRadius.circular(HelmRadius.field),
                    ),
                    child: const Text(
                      'Note : l\u2019emploi du temps est configuré par la direction de l\u2019école. '
                      'Pour toute modification ou question, contactez l\u2019administration.',
                      style: TextStyle(
                          fontSize: 11.5,
                          height: 1.4,
                          color: HelmPalette.goldText),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Groupement : « toutes mes classes » → une section PAR classe ;
  /// une classe sélectionnée → une seule section (miroir web).
  List<Widget> _buildGroups() {
    final Map<String, List<TeacherTimetableEntry>> groups =
        <String, List<TeacherTimetableEntry>>{};
    if (_selectedClassId != null) {
      groups[''] = _filtered;
    } else {
      for (final TeacherTimetableEntry e in _filtered) {
        final String key = e.officialClassId ?? 'global';
        groups.putIfAbsent(key, () => <TeacherTimetableEntry>[]);
        groups[key]!.add(e);
      }
    }
    final List<Widget> out = <Widget>[];
    int i = 0;
    groups.forEach((String key, List<TeacherTimetableEntry> entries) {
      final String? name = key.isEmpty
          ? null
          : (entries.firstWhere(
                  (TeacherTimetableEntry e) =>
                      (e.officialClassId ?? 'global') == key,
                  orElse: () => entries.first)
              .className);
      out.add(FadeSlideIn(
        delay: Duration(milliseconds: i * 40),
        child: _TimetableGroupCard(
          title: name,
          entries: entries,
          // ⭐ PARITÉ WEB : config de grille du schoolLevelId du groupe
          //    (TimetableView fetch la config par timetable).
          gridConfig: entries
              .map((TeacherTimetableEntry e) => e.schoolLevelId)
              .whereType<String>()
              .map((String l) => _gridConfigs[l])
              .whereType<(List<int>, List<TimetableGridBlock>)>()
              .firstOrNull,
        ),
      ));
      out.add(const SizedBox(height: 12));
      i++;
    });
    if (out.isNotEmpty) out.removeLast();
    return out;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sous-composants
// ─────────────────────────────────────────────────────────────────────────────

class _ClassChip extends StatelessWidget {
  const _ClassChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: selected ? HelmPalette.navy700 : Colors.white,
        borderRadius: BorderRadius.circular(HelmRadius.pill),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(HelmRadius.pill),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(HelmRadius.pill),
              border: Border.all(
                color: selected
                    ? HelmPalette.navy700
                    : HelmPalette.navy700.withValues(alpha: 0.25),
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: selected ? Colors.white : HelmPalette.graphite700,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TimetableGroupCard extends StatelessWidget {
  const _TimetableGroupCard({
    required this.title,
    required this.entries,
    required this.gridConfig,
  });

  final String? title;
  final List<TeacherTimetableEntry> entries;

  /// (schoolDays, blocks) résolus pour le schoolLevelId du groupe.
  final (List<int>, List<TimetableGridBlock>)? gridConfig;

  @override
  Widget build(BuildContext context) {
    // ⭐ 2026-12-16 — PARITÉ WEB (TimetableView) : la grille lecture-seule
    //    IDENTIQUE au web — en-tête « Horaire » + jours configurés, créneaux
    //    de la config, cérémonial intégré aux cellules, séance = matière +
    //    durée/plage + enseignant · salle.
    return HelmCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (title != null && title!.isNotEmpty) ...<Widget>[
            Container(
              decoration: const BoxDecoration(
                border: Border(left: BorderSide(color: HelmPalette.navy700, width: 4)),
              ),
              padding: const EdgeInsets.only(left: 10),
              child: Text(
                title!,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite700,
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          TimetableGridView(
            slots: <TimetableGridSlot>[
              for (final TeacherTimetableEntry e in entries)
                TimetableGridSlot(
                  dayOfWeek: e.dayOfWeek,
                  startTime: e.startTime,
                  endTime: e.endTime,
                  subjectName: e.subjectName,
                  subjectId: e.subjectId,
                  className: e.className,
                  officialClassId: e.officialClassId,
                  isGlobal: e.isGlobal,
                  roomName: e.roomName,
                  teacherName: e.teacherName,
                  notes: e.notes,
                  step: e.step,
                ),
            ],
            schoolDays: gridConfig?.$1 ?? const <int>[1, 2, 3, 4, 5],
            blocks: gridConfig?.$2 ?? const <TimetableGridBlock>[],
            showClass: true,
          ),
        ],
      ),
    );
  }
}
