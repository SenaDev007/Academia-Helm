import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/theme/helm_motion.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'teacher_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Travaux & Suivi — réplique de `/app/teacher/tasks` (TeacherTasksWorkspace) :
//   8 onglets (labels exacts) — Tableau de bord, Devoirs & Exercices,
//   Recherches & Exposés, Cahiers & Copies, Leçons & Récitations,
//   Activités pratiques, Suivi par élève, Statistiques & Alertes.
//   • GET /pedagogy-space/activity-stats + /homeworks (+taskType) + /notebook-checks
//   • GET /pedagogy-space/homeworks/:id/students → suivi par élève
//   • PUT /pedagogy-space/task-students/:id (marquer fait / non fait…)
// ═══════════════════════════════════════════════════════════════════════════

const Map<String, String> kTaskStatusLabels = <String, String>{
  'PENDING': 'En attente',
  'DONE': 'Fait',
  'NOT_DONE': 'Non fait',
  'INCOMPLETE': 'Incomplet',
  'LATE': 'En retard',
  'TO_REDO': 'À refaire',
  'RECITED': 'Récitée',
  'NOT_RECITED': 'Non récitée',
  'PRESENTED': 'Présenté',
  'NOT_PRESENTED': 'Non présenté',
};

const Map<String, String> kTaskTypeLabels = <String, String>{
  'HOMEWORK': 'Devoir / Exercice',
  'RESEARCH': 'Recherche / Exposé',
  'LESSON': 'Leçon à recopier',
  'RECITATION': 'Récitation',
  'PRACTICAL': 'Activité pratique',
  'PROJECT': 'Projet',
};

/// Statuts pertinents par type (miroir `STATUS_BY_TASK_TYPE` web).
const Map<String, List<String>> kStatusByTaskType = <String, List<String>>{
  'HOMEWORK': <String>['PENDING', 'DONE', 'NOT_DONE', 'INCOMPLETE', 'LATE', 'TO_REDO'],
  'RESEARCH': <String>['PENDING', 'PRESENTED', 'NOT_PRESENTED', 'LATE', 'TO_REDO'],
  'LESSON': <String>['PENDING', 'DONE', 'NOT_DONE', 'INCOMPLETE', 'TO_REDO'],
  'RECITATION': <String>['PENDING', 'RECITED', 'NOT_RECITED', 'LATE', 'TO_REDO'],
  'PRACTICAL': <String>['PENDING', 'DONE', 'NOT_DONE', 'LATE', 'TO_REDO'],
  'PROJECT': <String>['PENDING', 'PRESENTED', 'NOT_PRESENTED', 'LATE', 'TO_REDO'],
};

const List<({String id, String label, IconData icon})> kTasksTabs =
    <({String id, String label, IconData icon})>[
  (id: 'dashboard', label: 'Tableau de bord', icon: Icons.dashboard_outlined),
  (id: 'homework', label: 'Devoirs & Exercices', icon: Icons.assignment_outlined),
  (id: 'research', label: 'Recherches & Exposés', icon: Icons.search_outlined),
  (id: 'notebooks', label: 'Cahiers & Copies', icon: Icons.book_outlined),
  (id: 'lessons', label: 'Leçons & Récitations', icon: Icons.menu_book_outlined),
  (id: 'practical', label: 'Activités pratiques', icon: Icons.palette_outlined),
  (id: 'student-followup', label: 'Suivi par élève', icon: Icons.people_outline),
  (id: 'stats', label: 'Statistiques & Alertes', icon: Icons.bar_chart_outlined),
];

class TeacherTasksScreen extends ConsumerStatefulWidget {
  const TeacherTasksScreen({super.key});

  @override
  ConsumerState<TeacherTasksScreen> createState() => _TeacherTasksScreenState();
}

class _TeacherTasksScreenState extends ConsumerState<TeacherTasksScreen> {
  TeacherRepository? _repo;
  String _tab = 'dashboard';

  String get _teacherId => ref.read(authControllerProvider).user?.id ?? '';
  String? get _yearId => ref.read(authControllerProvider).tenant?.academicYearId;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'Travaux & Suivi',
                style: TextStyle(
                  fontSize: 18.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 3),
              const Text(
                'Tâches assignées et suivi pédagogique',
                style: TextStyle(fontSize: 11.5, color: HelmPalette.graphite500),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 38,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: kTasksTabs.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (BuildContext context, int i) {
              final ({String id, String label, IconData icon}) t = kTasksTabs[i];
              final bool isActive = t.id == _tab;
              return Material(
                color: isActive ? HelmPalette.navy700 : Colors.white,
                borderRadius: BorderRadius.circular(HelmRadius.pill),
                child: InkWell(
                  onTap: () => setState(() => _tab = t.id),
                  borderRadius: BorderRadius.circular(HelmRadius.pill),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(HelmRadius.pill),
                      border: Border.all(
                        color: isActive
                            ? HelmPalette.navy700
                            : HelmPalette.navy700.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Center(
                      child: Text(
                        t.label,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                          color: isActive ? Colors.white : HelmPalette.graphite700,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: AnimatedSwitcher(
            duration: HelmMotion.normal,
            switchInCurve: HelmMotion.entrance,
            transitionBuilder: HelmMotion.switcherTransition,
            child: KeyedSubtree(
              key: ValueKey<String>(_tab),
              child: _TabBody(tab: _tab, onSwitchTab: (String id) => setState(() => _tab = id)),
            ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Corps d'onglet
// ─────────────────────────────────────────────────────────────────────────────

class _TabBody extends ConsumerStatefulWidget {
  const _TabBody({required this.tab, required this.onSwitchTab});

  final String tab;
  final ValueChanged<String> onSwitchTab;

  @override
  ConsumerState<_TabBody> createState() => _TabBodyState();
}

class _TabBodyState extends ConsumerState<_TabBody> {
  TeacherRepository? _repo;
  bool _loading = true;
  String? _error;
  TaskActivityStats? _stats;
  List<TeacherTask> _tasks = const <TeacherTask>[];
  List<StudentEngagement> _engagement = const <StudentEngagement>[];

  String? get _taskType {
    switch (widget.tab) {
      case 'homework':
        return 'HOMEWORK';
      case 'research':
        return 'RESEARCH';
      case 'lessons':
        return 'LESSON';
      case 'practical':
        return 'PRACTICAL';
      default:
        return null;
    }
  }

  Future<void> _load() async {
    final String teacherId = ref.read(authControllerProvider).user?.id ?? '';
    final String? yearId = ref.read(authControllerProvider).tenant?.academicYearId;
    if (teacherId.isEmpty || yearId == null || yearId.isEmpty) {
      setState(() {
        _loading = false;
        _error = 'Année scolaire introuvable — reconnectez-vous.';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    _repo ??= TeacherRepository(ref.read(apiClientProvider).dio);
    try {
      final List<TeacherTask> tasks = await _repo!.tasks(
        teacherId: teacherId,
        academicYearId: yearId,
        taskType: _taskType,
      );
      TaskActivityStats? stats;
      List<StudentEngagement> engagement = const <StudentEngagement>[];
      if (widget.tab == 'dashboard') {
        stats = await _repo!.activityStats(teacherId: teacherId, academicYearId: yearId);
      }
      if (widget.tab == 'stats') {
        engagement =
            await _repo!.studentEngagement(teacherId: teacherId, academicYearId: yearId);
      }
      if (!mounted) return;
      setState(() {
        _tasks = tasks;
        _stats = stats;
        _engagement = engagement;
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

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _openTaskDetail(TeacherTask task) async {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(HelmRadius.sheet)),
      ),
      builder: (BuildContext ctx) => _TaskStudentsSheet(
        task: task,
        repo: _repo,
        onChanged: _load,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          const HelmCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                ShimmerBox(width: 150, height: 14),
                SizedBox(height: 10),
                ShimmerBox(height: 52, radius: HelmRadius.field),
                SizedBox(height: 8),
                ShimmerBox(height: 52, radius: HelmRadius.field),
                SizedBox(height: 8),
                ShimmerBox(height: 52, radius: HelmRadius.field),
              ],
            ),
          ),
        ],
      );
    }
    if (_error != null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          ErrorPanel(message: 'Chargement impossible : $_error', onRetry: _load),
        ],
      );
    }

    switch (widget.tab) {
      case 'dashboard':
        return _DashboardTab(
          stats: _stats,
          tasks: _tasks,
          onOpenTask: _openTaskDetail,
          onSwitchTab: widget.onSwitchTab,
        );
      case 'stats':
        return _StatsTab(engagement: _engagement);
      case 'student-followup':
        return _FollowupTab(repo: _repo, onChanged: _load);
      default:
        return _TaskListTab(tasks: _tasks, onOpenTask: _openTaskDetail);
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Onglet 1 — Tableau de bord (stats réelles + échéances + alertes)
// ─────────────────────────────────────────────────────────────────────────────

class _DashboardTab extends StatelessWidget {
  const _DashboardTab({
    required this.stats,
    required this.tasks,
    required this.onOpenTask,
    required this.onSwitchTab,
  });

  final TaskActivityStats? stats;
  final List<TeacherTask> tasks;
  final ValueChanged<TeacherTask> onOpenTask;
  final ValueChanged<String> onSwitchTab;

  List<TeacherTask> get _upcoming {
    final DateTime now = DateTime.now();
    final List<TeacherTask> list = tasks
        .where((TeacherTask t) =>
            t.dueDate != null &&
            DateTime.tryParse(t.dueDate!) != null &&
            DateTime.tryParse(t.dueDate!)!.isAfter(now.subtract(const Duration(days: 1))))
        .toList()
      ..sort((TeacherTask a, TeacherTask b) =>
          (DateTime.tryParse(a.dueDate!) ?? now)
              .compareTo(DateTime.tryParse(b.dueDate!) ?? now));
    return list.take(5).toList();
  }

  @override
  Widget build(BuildContext context) {
    final TaskActivityStats s = stats ??
        const TaskActivityStats(
            totalTasks: 0,
            totalStudents: 0,
            averageParticipation: 0,
            studentsAtRiskCount: 0,
            studentsAtRisk: <({String name, num participation, num? averageScore, List<String> alerts})>[]);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: <Widget>[
        LayoutBuilder(
          builder: (BuildContext context, BoxConstraints c) {
            final bool wide = c.maxWidth >= 600;
            return GridView.count(
              crossAxisCount: wide ? 4 : 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: wide ? 2.6 : 1.6,
              children: <Widget>[
                _StatMini(
                    icon: Icons.fact_check_outlined,
                    label: 'Activités totales',
                    value: '${s.totalTasks}'),
                _StatMini(
                    icon: Icons.people_outline,
                    label: 'Élèves concernés',
                    value: '${s.totalStudents}',
                    accent: HelmPalette.navy700),
                _StatMini(
                    icon: Icons.check_circle_outline,
                    label: 'Participation moyenne',
                    value: '${s.averageParticipation}%',
                    accent: HelmPalette.emeraldDeep),
                _StatMini(
                    icon: Icons.warning_amber_outlined,
                    label: 'Élèves à risque',
                    value: '${s.studentsAtRiskCount}',
                    accent: HelmPalette.crimson500),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        Row(
          children: <Widget>[
            const Expanded(
              child: Text(
                'Échéances à venir',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                ),
              ),
            ),
            TextButton(
              onPressed: () => onSwitchTab('homework'),
              child: const Text('Tout voir', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_upcoming.isEmpty)
          const HelmCard(
            child: Row(
              children: <Widget>[
                Icon(Icons.event_available, color: HelmPalette.borderInput),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Aucune échéance à venir pour vos tâches',
                    style: TextStyle(fontSize: 12.5, color: HelmPalette.graphite500),
                  ),
                ),
              ],
            ),
          )
        else
          ..._upcoming.map(
            (TeacherTask t) => FadeSlideIn(
              child: _TaskCard(task: t, onOpen: () => onOpenTask(t)),
            ),
          ),
        const SizedBox(height: 16),
        const Text(
          'Alertes — élèves à risque',
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w800,
            color: HelmPalette.navy900,
          ),
        ),
        const SizedBox(height: 8),
        if (s.studentsAtRisk.isEmpty)
          const HelmCard(
            child: Row(
              children: <Widget>[
                Icon(Icons.verified_outlined, color: HelmPalette.emerald),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Aucun élève en alerte — tout va bien',
                    style: TextStyle(fontSize: 12.5, color: HelmPalette.graphite500),
                  ),
                ),
              ],
            ),
          )
        else
          ...s.studentsAtRisk.take(5).map(
                (({String name, num participation, num? averageScore, List<String> alerts}) a) =>
                    FadeSlideIn(
                  child: HelmCard(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: <Widget>[
                        const Icon(Icons.person_pin_circle_outlined,
                            color: HelmPalette.crimson500, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                a.name,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: HelmPalette.navy900,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Participation ${a.participation}%',
                                style: const TextStyle(
                                    fontSize: 11, color: HelmPalette.graphite500),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Onglets 2-6 — liste des tâches par type
// ─────────────────────────────────────────────────────────────────────────────

class _TaskListTab extends StatelessWidget {
  const _TaskListTab({required this.tasks, required this.onOpenTask});

  final List<TeacherTask> tasks;
  final ValueChanged<TeacherTask> onOpenTask;

  @override
  Widget build(BuildContext context) {
    if (tasks.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: const <Widget>[
          HelmCard(
            padding: EdgeInsets.all(28),
            child: Column(
              children: <Widget>[
                Icon(Icons.assignment_outlined, size: 38, color: HelmPalette.borderInput),
                SizedBox(height: 10),
                Text(
                  'Aucune tâche pour cet onglet',
                  style: TextStyle(fontSize: 13.5, color: HelmPalette.graphite700),
                ),
                SizedBox(height: 4),
                Text(
                  'Créez vos devoirs, leçons et activités depuis l\u2019Espace Pédagogique.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
        ],
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      itemCount: tasks.length,
      itemBuilder: (BuildContext context, int i) => FadeSlideIn(
        delay: Duration(milliseconds: (i * 40).clamp(0, 240)),
        child: _TaskCard(
          task: tasks[i],
          onOpen: () => onOpenTask(tasks[i]),
        ),
      ),
    );
  }
}

class _TaskCard extends StatelessWidget {
  const _TaskCard({required this.task, required this.onOpen});

  final TeacherTask task;
  final VoidCallback onOpen;

  Color _statusColor(String label) {
    switch (task.taskType) {
      case 'RESEARCH':
        return task.presented > 0 ? HelmPalette.emeraldDeep : HelmPalette.amber;
      case 'RECITATION':
        return task.recited > 0 ? HelmPalette.emeraldDeep : HelmPalette.amber;
      case 'LESSON':
        return task.done > 0 ? HelmPalette.emeraldDeep : HelmPalette.amber;
      default:
        return task.done > 0 ? HelmPalette.emeraldDeep : HelmPalette.amber;
    }
  }

  @override
  Widget build(BuildContext context) {
    final String due = _dateFR(task.dueDate);
    return HelmCard(
      margin: const EdgeInsets.only(bottom: 10),
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  task.title,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: _statusColor('').withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(HelmRadius.chip),
                ),
                child: Text(
                  '${task.done}/${task.totalStudents} fait',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: _statusColor(''),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 10,
            runSpacing: 4,
            children: <Widget>[
              _MiniInfo(
                  icon: Icons.category_outlined,
                  label: kTaskTypeLabels[task.taskType] ?? task.taskType),
              if (task.className != null)
                _MiniInfo(icon: Icons.class_outlined, label: task.className!),
              if (task.subjectName != null)
                _MiniInfo(icon: Icons.book_outlined, label: task.subjectName!),
              if (due.isNotEmpty)
                _MiniInfo(icon: Icons.event_outlined, label: due),
            ],
          ),
          if (task.late > 0) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              '${task.late} en retard · ${task.notDone} non fait · ${task.pending} en attente',
              style: const TextStyle(fontSize: 11, color: HelmPalette.crimson500),
            ),
          ],
        ],
      ),
    );
  }

  static String _dateFR(String? iso) {
    if (iso == null || iso.isEmpty) return '';
    final DateTime? d = DateTime.tryParse(iso);
    if (d == null) return '';
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  }
}

class _MiniInfo extends StatelessWidget {
  const _MiniInfo({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(icon, size: 12, color: HelmPalette.graphite500),
        const SizedBox(width: 3),
        Text(
          label,
          style: const TextStyle(fontSize: 10.5, color: HelmPalette.graphite500),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Onglet 7 — Suivi par élève (classe → tâche → statuts, PUT réel)
// ─────────────────────────────────────────────────────────────────────────────

class _FollowupTab extends ConsumerStatefulWidget {
  const _FollowupTab({required this.repo, required this.onChanged});

  final TeacherRepository? repo;
  final VoidCallback onChanged;

  @override
  ConsumerState<_FollowupTab> createState() => _FollowupTabState();
}

class _FollowupTabState extends ConsumerState<_FollowupTab> {
  List<TeacherClass> _classes = const <TeacherClass>[];
  String? _classId;
  List<TeacherTask> _tasks = const <TeacherTask>[];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadClasses();
  }

  Future<void> _loadClasses() async {
    final String teacherId = ref.read(authControllerProvider).user?.id ?? '';
    final String? yearId = ref.read(authControllerProvider).tenant?.academicYearId;
    if (teacherId.isEmpty || yearId == null || yearId.isEmpty) {
      setState(() {
        _loading = false;
        _error = 'Année scolaire introuvable.';
      });
      return;
    }
    setState(() => _loading = true);
    try {
      final List<TeacherClass> classes = await widget.repo!.myClasses(
        teacherId: teacherId,
        academicYearId: yearId,
      );
      if (!mounted) return;
      setState(() {
        _classes = classes;
        _classId = classes.isNotEmpty ? classes.first.classId : null;
        _loading = false;
      });
      if (_classId != null) _loadTasks();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _loadTasks() async {
    final String teacherId = ref.read(authControllerProvider).user?.id ?? '';
    final String? yearId = ref.read(authControllerProvider).tenant?.academicYearId;
    if (_classId == null || yearId == null) return;
    setState(() => _loading = true);
    try {
      final List<TeacherTask> tasks = await widget.repo!.tasks(
        teacherId: teacherId,
        academicYearId: yearId,
        classId: _classId,
      );
      if (!mounted) return;
      setState(() {
        _tasks = tasks;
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

  void _openTask(TeacherTask task) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(HelmRadius.sheet)),
      ),
      builder: (BuildContext ctx) => _TaskStudentsSheet(
        task: task,
        repo: widget.repo,
        onChanged: widget.onChanged,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: <Widget>[
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: _classes
                .map((TeacherClass c) => Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _FollowClassChip(
                        label: c.className,
                        selected: _classId == c.classId,
                        onTap: () {
                          setState(() => _classId = c.classId);
                          _loadTasks();
                        },
                      ),
                    ))
                .toList(),
          ),
        ),
        const SizedBox(height: 12),
        if (_loading)
          const HelmCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                ShimmerBox(width: 150, height: 14),
                SizedBox(height: 10),
                ShimmerBox(height: 52, radius: HelmRadius.field),
              ],
            ),
          )
        else if (_error != null)
          ErrorPanel(message: 'Chargement impossible : $_error', onRetry: _loadTasks)
        else if (_tasks.isEmpty)
          const HelmCard(
            padding: EdgeInsets.all(28),
            child: Column(
              children: <Widget>[
                Icon(Icons.people_outline, size: 38, color: HelmPalette.borderInput),
                SizedBox(height: 10),
                Text(
                  'Aucune tâche enregistrée pour cette classe',
                  style: TextStyle(fontSize: 13.5, color: HelmPalette.graphite700),
                ),
              ],
            ),
          )
        else
          ..._tasks.map((TeacherTask t) => _TaskCard(
                task: t,
                onOpen: () => _openTask(t),
              )),
      ],
    );
  }
}

class _FollowClassChip extends StatelessWidget {
  const _FollowClassChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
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
    );
  }
}

/// Feuille « Suivi par élève » — statuts réels (GET students + PUT task-students).
class _TaskStudentsSheet extends ConsumerStatefulWidget {
  const _TaskStudentsSheet({
    required this.task,
    required this.repo,
    required this.onChanged,
  });

  final TeacherTask task;
  final TeacherRepository? repo;
  final VoidCallback onChanged;

  @override
  ConsumerState<_TaskStudentsSheet> createState() => _TaskStudentsSheetState();
}

class _TaskStudentsSheetState extends ConsumerState<_TaskStudentsSheet> {
  bool _loading = true;
  String? _error;
  List<TaskStudentRow> _rows = const <TaskStudentRow>[];
  String? _savingId;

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
    try {
      final List<TaskStudentRow> rows =
          await widget.repo!.taskStudents(widget.task.id);
      if (!mounted) return;
      setState(() {
        _rows = rows;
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

  Future<void> _changeStatus(TaskStudentRow row, String status) async {
    setState(() => _savingId = row.id);
    try {
      await widget.repo!.updateTaskStudent(row.id, status: status);
      if (!mounted) return;
      setState(() => _savingId = null);
      widget.onChanged();
      _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _savingId = null);
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('Mise à jour impossible : $e',
            style: const TextStyle(fontSize: 12.5)),
        backgroundColor: HelmPalette.crimson600,
      ));
    }
  }

  Future<void> _pickStatus(TaskStudentRow row) async {
    final List<String> options =
        kStatusByTaskType[widget.task.taskType] ?? kStatusByTaskType['HOMEWORK']!;
    final String? picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(HelmRadius.sheet)),
      ),
      builder: (BuildContext ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                'Statut de ${row.fullName}',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                ),
              ),
            ),
            ...options.map((String opt) => ListTile(
                  dense: true,
                  leading: Icon(
                    opt == row.status
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    size: 18,
                    color: HelmPalette.navy700,
                  ),
                  title: Text(
                    kTaskStatusLabels[opt] ?? opt,
                    style: const TextStyle(fontSize: 13),
                  ),
                  onTap: () => Navigator.of(ctx).pop(opt),
                )),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked != null && picked != row.status) await _changeStatus(row, picked);
  }

  Color _statusColor(String status) {
    switch (status) {
      case 'DONE':
      case 'RECITED':
      case 'PRESENTED':
        return HelmPalette.emeraldDeep;
      case 'NOT_DONE':
      case 'NOT_RECITED':
      case 'NOT_PRESENTED':
        return HelmPalette.crimson500;
      case 'LATE':
      case 'INCOMPLETE':
      case 'TO_REDO':
        return HelmPalette.amber;
      default:
        return HelmPalette.graphite500;
    }
  }

  @override
  Widget build(BuildContext context) {
    final double topInset = MediaQuery.of(context).padding.top;
    return Padding(
      padding: EdgeInsets.fromLTRB(0, topInset + 10, 0, 0),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.82,
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Suivi — ${widget.task.title}',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navy900,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${widget.task.className ?? ''} · '
                    '${kTaskTypeLabels[widget.task.taskType] ?? widget.task.taskType}',
                    style: const TextStyle(
                        fontSize: 12, color: HelmPalette.graphite500),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _loading
                  ? const Center(child: HelmLoaderInline())
                  : _error != null
                      ? ListView(
                          padding: const EdgeInsets.all(16),
                          children: <Widget>[
                            ErrorPanel(
                                message: 'Chargement impossible : $_error',
                                onRetry: _load),
                          ],
                        )
                      : _rows.isEmpty
                          ? ListView(
                              padding: const EdgeInsets.all(24),
                              children: const <Widget>[
                                Icon(Icons.people_outline,
                                    size: 38, color: HelmPalette.borderInput),
                                SizedBox(height: 10),
                                Text(
                                  'Aucun élève rattaché à cette tâche',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                      fontSize: 13,
                                      color: HelmPalette.graphite500),
                                ),
                              ],
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.all(16),
                              itemCount: _rows.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (BuildContext context, int i) {
                                final TaskStudentRow row = _rows[i];
                                return Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 10),
                                  decoration: BoxDecoration(
                                    color: HelmPalette.cloud,
                                    borderRadius: BorderRadius.circular(
                                        HelmRadius.field),
                                    border: Border.all(
                                        color: HelmPalette.borderLight),
                                  ),
                                  child: Row(
                                    children: <Widget>[
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: <Widget>[
                                            Text(
                                              row.fullName,
                                              style: const TextStyle(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w700,
                                                color: HelmPalette.navy900,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            if (row.matricule != null &&
                                                row.matricule!.isNotEmpty) ...<Widget>[
                                              const SizedBox(height: 2),
                                              Text(
                                                row.matricule!,
                                                style: const TextStyle(
                                                    fontSize: 10.5,
                                                    color:
                                                        HelmPalette.graphite500),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                      if (_savingId == row.id)
                                        const SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                              strokeWidth: 2),
                                        )
                                      else
                                        Material(
                                          color: Colors.transparent,
                                          child: InkWell(
                                            onTap: () => _pickStatus(row),
                                            borderRadius: BorderRadius.circular(
                                                HelmRadius.chip),
                                            child: Container(
                                              padding: const EdgeInsets
                                                  .symmetric(
                                                  horizontal: 10, vertical: 6),
                                              decoration: BoxDecoration(
                                                color: _statusColor(row.status)
                                                    .withValues(alpha: 0.10),
                                                borderRadius:
                                                    BorderRadius.circular(
                                                        HelmRadius.chip),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: <Widget>[
                                                  Text(
                                                    kTaskStatusLabels[
                                                            row.status] ??
                                                        row.status,
                                                    style: TextStyle(
                                                      fontSize: 11,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      color: _statusColor(
                                                          row.status),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 4),
                                                  const Icon(
                                                      Icons.expand_more,
                                                      size: 13,
                                                      color: HelmPalette
                                                          .graphite500),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Onglet 8 — Statistiques & Alertes (engagement par élève)
// ─────────────────────────────────────────────────────────────────────────────

class _StatsTab extends StatelessWidget {
  const _StatsTab({required this.engagement});

  final List<StudentEngagement> engagement;

  @override
  Widget build(BuildContext context) {
    if (engagement.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: const <Widget>[
          HelmCard(
            padding: EdgeInsets.all(28),
            child: Column(
              children: <Widget>[
                Icon(Icons.bar_chart_outlined, size: 38, color: HelmPalette.borderInput),
                SizedBox(height: 10),
                Text(
                  'Aucune donnée d\u2019engagement pour le moment',
                  style: TextStyle(fontSize: 13.5, color: HelmPalette.graphite700),
                ),
              ],
            ),
          ),
        ],
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      itemCount: engagement.length,
      itemBuilder: (BuildContext context, int i) {
        final StudentEngagement s = engagement[i];
        final bool atRisk = s.alerts.isNotEmpty;
        return FadeSlideIn(
          delay: Duration(milliseconds: (i * 40).clamp(0, 240)),
          child: HelmCard(
            margin: const EdgeInsets.only(bottom: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        s.fullName,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: (atRisk
                                ? HelmPalette.crimson500
                                : HelmPalette.emeraldDeep)
                            .withValues(alpha: 0.10),
                        borderRadius:
                            BorderRadius.circular(HelmRadius.chip),
                      ),
                      child: Text(
                        '${s.participationRate}%',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: atRisk
                              ? HelmPalette.crimson500
                              : HelmPalette.emeraldDeep,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${s.totalTasks} tâche(s) · ${s.done} fait · ${s.pending} en attente · ${s.late} en retard',
                  style: const TextStyle(
                      fontSize: 11, color: HelmPalette.graphite500),
                ),
                if (s.averageScore != null) ...<Widget>[
                  const SizedBox(height: 4),
                  Text(
                    'Score moyen : ${s.averageScore}',
                    style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: HelmPalette.navy700),
                  ),
                ],
                if (atRisk) ...<Widget>[
                  const SizedBox(height: 6),
                  ...s.alerts.map((String a) => Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Row(
                          children: <Widget>[
                            const Icon(Icons.warning_amber_outlined,
                                size: 13, color: HelmPalette.crimson500),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                a,
                                style: const TextStyle(
                                    fontSize: 11, color: HelmPalette.crimson500),
                              ),
                            ),
                          ],
                        ),
                      )),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Petit indicateur de chargement inline (feuilles modales).
class HelmLoaderInline extends StatelessWidget {
  const HelmLoaderInline({super.key});

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          ShimmerBox(width: 200, height: 14),
          SizedBox(height: 8),
          ShimmerBox(width: 160, height: 14),
        ],
      ),
    );
  }
}

class _StatMini extends StatelessWidget {
  const _StatMini({
    required this.icon,
    required this.label,
    required this.value,
    this.accent = HelmPalette.graphite700,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return HelmCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, size: 16, color: accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.2,
                    color: HelmPalette.graphite500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: accent,
              height: 1.0,
            ),
          ),
        ],
      ),
    );
  }
}
