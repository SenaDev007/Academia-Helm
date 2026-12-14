import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/academic_year_controller.dart';
import '../../core/i18n/helm_l10n.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/auth/year_helpers.dart';
import '../../core/theme/helm_motion.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'teacher_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Emploi du Temps enseignant — réplique de `/app/teacher/timetable/page.tsx` :
//   GET /pedagogy/teacher-profiles → matching user (email/matricule/userId)
//   GET /pedagogy/teacher-class-assignments → classes officielles
//   GET /timetables?academicYearId → GET /timetables/:id → entries filtrées
//   (classe du teacher OU entrée globale). Grille semaine empilée par jour.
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

  static const List<String> _dayNames = <String>[
    '', 'Lundi', 'Mardi', 'Mercredi', 'Jeudi', 'Vendredi', 'Samedi', 'Dimanche',
  ];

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
        // Auto-sélection web : une seule classe ⇒ sélectionnée par défaut.
        if (data.teacherClasses.length == 1) {
          _selectedClassId = data.teacherClasses.first.id;
        } else {
          _selectedClassId = null;
        }
        _loading = false;
      });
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
  const _TimetableGroupCard({required this.title, required this.entries});

  final String? title;
  final List<TeacherTimetableEntry> entries;

  Map<int, List<TeacherTimetableEntry>> get _byDay {
    final Map<int, List<TeacherTimetableEntry>> map =
        <int, List<TeacherTimetableEntry>>{};
    for (final TeacherTimetableEntry e in entries) {
      map.putIfAbsent(e.dayOfWeek, () => <TeacherTimetableEntry>[]);
      map[e.dayOfWeek]!.add(e);
    }
    final List<int> keys = map.keys.toList()..sort();
    return <int, List<TeacherTimetableEntry>>{
      for (final int k in keys) k: map[k]!,
    };
  }

  @override
  Widget build(BuildContext context) {
    return HelmCard(
      padding: const EdgeInsets.all(16),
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
          ..._byDay.entries.expand((MapEntry<int, List<TeacherTimetableEntry>> d) sync* {
            yield Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: <Widget>[
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: HelmPalette.navy700.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(HelmRadius.chip),
                    ),
                    child: Text(
                      _TeacherTimetableScreenState._dayNames[
                          d.key.clamp(1, 7)],
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Expanded(child: Divider(color: HelmPalette.borderLight)),
                ],
              ),
            );
            final List<TeacherTimetableEntry> list = d.value;
            for (int i = 0; i < list.length; i++) {
              final TeacherTimetableEntry e = list[i];
              yield Padding(
                padding: EdgeInsets.only(bottom: i == list.length - 1 ? 0 : 8),
                child: FadeSlideIn(
                  delay: Duration(milliseconds: (i * 40).clamp(0, 200)),
                  child: _SessionTile(
                    key: ValueKey<String>(e.id),
                    entry: e,
                    showClass: true,
                  ),
                ),
              );
            }
          }),
        ],
      ),
    );
  }
}

class _SessionTile extends StatelessWidget {
  const _SessionTile({super.key, required this.entry, required this.showClass});

  final TeacherTimetableEntry entry;
  final bool showClass;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: HelmPalette.cloud,
        borderRadius: BorderRadius.circular(HelmRadius.field),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 74,
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              color: HelmPalette.navy700,
              borderRadius: BorderRadius.circular(HelmRadius.chip),
            ),
            alignment: Alignment.center,
            child: Text(
              entry.timeRange,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  entry.subjectName ?? 'Matière',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  children: <Widget>[
                    if (showClass && entry.className != null)
                      _MiniTag(
                        icon: Icons.class_outlined,
                        label: entry.className!,
                      ),
                    if (entry.roomName != null && entry.roomName!.isNotEmpty)
                      _MiniTag(icon: Icons.room_outlined, label: entry.roomName!),
                    if (entry.step != null && entry.step!.isNotEmpty)
                      _MiniTag(icon: Icons.info_outline, label: entry.step!),
                  ],
                ),
                if (entry.notes != null && entry.notes!.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 6),
                  Text(
                    entry.notes!,
                    style: TextStyle(
                      fontSize: 11,
                      color: HelmPalette.graphite500.withValues(alpha: 0.9),
                      fontStyle: FontStyle.italic,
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

class _MiniTag extends StatelessWidget {
  const _MiniTag({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(icon, size: 12, color: HelmPalette.graphite500),
        const SizedBox(width: 3),
        Flexible(
          child: Text(
            label,
            style: const TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
