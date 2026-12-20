import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/academic_year_controller.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/auth/user_scope.dart';
import '../../core/i18n/helm_l10n.dart';
import '../../core/auth/year_helpers.dart';
import '../../core/models/models.dart';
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

/// ⭐ 2026-12-14 (parité piste anglophone web) — `labelEn` ajouté : un
/// enseignant mono-piste EN voit tous les onglets en anglais (règle useL).
const List<({String id, String label, String labelEn, IconData icon})>
    kTasksTabs = <({String id, String label, String labelEn, IconData icon})>[
  (
      id: 'dashboard',
      label: 'Tableau de bord',
      labelEn: 'Dashboard',
      icon: Icons.dashboard_outlined),
  (
      id: 'homework',
      label: 'Devoirs & Exercices',
      labelEn: 'Homework & Exercises',
      icon: Icons.assignment_outlined),
  (
      id: 'research',
      label: 'Recherches & Exposés',
      labelEn: 'Research & Presentations',
      icon: Icons.search_outlined),
  (
      id: 'notebooks',
      label: 'Cahiers & Copies',
      labelEn: 'Notebooks & Copies',
      icon: Icons.book_outlined),
  (
      id: 'lessons',
      label: 'Leçons & Récitations',
      labelEn: 'Lessons & Recitations',
      icon: Icons.menu_book_outlined),
  (
      id: 'practical',
      label: 'Activités pratiques',
      labelEn: 'Practical Activities',
      icon: Icons.palette_outlined),
  (
      id: 'student-followup',
      label: 'Suivi par élève',
      labelEn: 'Per-student Follow-up',
      icon: Icons.people_outline),
  (
      id: 'stats',
      label: 'Statistiques & Alertes',
      labelEn: 'Statistics & Alerts',
      icon: Icons.bar_chart_outlined),
];

class TeacherTasksScreen extends ConsumerStatefulWidget {
  const TeacherTasksScreen({super.key});

  @override
  ConsumerState<TeacherTasksScreen> createState() => _TeacherTasksScreenState();
}

class _TeacherTasksScreenState extends ConsumerState<TeacherTasksScreen> {

  /// ⭐ piste anglophone — UI EN (mono-piste EN du scope serveur).
  bool get _isEn => ref.watch(helmIsEnglishProvider);
  TeacherRepository? _repo;
  String _tab = 'dashboard';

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
              final ({String id, String label, String labelEn, IconData icon}) t = kTasksTabs[i];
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
                        _isEn ? t.labelEn : t.label,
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

  /// ⭐ FIX « rien ne s'affiche dans tous les onglets » (retour direction
  ///    2026-12-14, parité fix exam-prep) : le backend filtre par Teacher.id —
  ///    user.id ne suffit PAS pour les enseignants dont le compte User n'est
  ///    pas le profil Teacher (doubles casquettes, comptes créés depuis RH).
  ///    Ordre de résolution : profil Teacher de la session → scope serveur
  ///    (GET /context/bootstrap) → user.id (re-résolu côté serveur de toute
  ///    façon, anti-usurpation resolveTeacherId).
  String get _teacherId {
    final UserModel? user = ref.read(authControllerProvider).user;
    if (user?.teacherId != null && user!.teacherId!.isNotEmpty) {
      return user.teacherId!;
    }
    final UserScope? scope = ref.read(userScopeProvider);
    if (scope?.teacherId != null && scope!.teacherId!.isNotEmpty) {
      return scope!.teacherId!;
    }
    return user?.id ?? '';
  }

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
    // ⭐ Attend l'année scolaire résolue (parité teacher_exams_screen — élimine
    //    la course entre le premier rendu et la résolution réseau).
    final AcademicYearState ys = await ensureAcademicYearFrom(ref);
    final String? yearId = ys.yearId ?? academicYearIdFrom(ref);
    final String teacherId = _teacherId;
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
      useSafeArea: true,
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

  // ── CRUD activités (parité boutons web « Nouvelle activité / Modifier /
  //    Supprimer » — HomeworkFormModal + modale de suppression) ──────────────

  void _openTaskForm({TeacherTask? existing}) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(HelmRadius.sheet)),
      ),
      builder: (BuildContext ctx) => _TaskFormSheet(
        existing: existing,
        presetTaskType: existing?.taskType ?? _taskType ?? 'HOMEWORK',
        repo: _repo,
        teacherId: _teacherId,
        onSaved: _load,
      ),
    );
  }

  Future<void> _confirmDelete(TeacherTask task) async {
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Supprimer l\'activité',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: Text(
          'Supprimer définitivement « ${task.title} » ? Le suivi par élève '
          'associé sera également supprimé.',
          style: const TextStyle(fontSize: 13, height: 1.45),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
                backgroundColor: HelmPalette.crimson600),
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.delete_forever, size: 16),
            label: const Text('Supprimer définitivement'),
          ),
        ],
      ),
    );
    if (yes != true || _repo == null) return;
    try {
      await _repo!.deleteTask(task.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        content: const Text('Activité supprimée avec succès.',
            style: TextStyle(fontSize: 12.5)),
        backgroundColor: HelmPalette.emeraldDeep,
      ));
      _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('Suppression impossible : $e',
            style: const TextStyle(fontSize: 12.5)),
        backgroundColor: HelmPalette.crimson600,
      ));
    }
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
        return _FollowupTab(repo: _repo, teacherId: _teacherId, onChanged: _load);
      case 'notebooks':
        return _NotebooksTab(repo: _repo, onChanged: _load);
      case 'lessons':
        return _LessonsTab(repo: _repo, onChanged: _load);
      default:
        return _TaskListTab(
          tasks: _tasks,
          onOpenTask: _openTaskDetail,
          canCreate: widget.tab == 'homework' ||
              widget.tab == 'research' ||
              widget.tab == 'practical',
          onCreate: _openTaskForm,
          onEdit: (TeacherTask t) => _openTaskForm(existing: t),
          onDelete: _confirmDelete,
        );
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
  const _TaskListTab({
    required this.tasks,
    required this.onOpenTask,
    this.canCreate = false,
    this.onCreate,
    this.onEdit,
    this.onDelete,
  });

  final List<TeacherTask> tasks;
  final ValueChanged<TeacherTask> onOpenTask;

  /// Parité web : bouton « Nouvelle activité » (header) sur les onglets
  /// homework / research / practical ; actions Modifier / Supprimer par carte.
  final bool canCreate;
  final VoidCallback? onCreate;
  final ValueChanged<TeacherTask>? onEdit;
  final ValueChanged<TeacherTask>? onDelete;

  @override
  Widget build(BuildContext context) {
    if (tasks.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          HelmCard(
            padding: const EdgeInsets.all(28),
            child: Column(
              children: <Widget>[
                const Icon(Icons.assignment_outlined, size: 38, color: HelmPalette.borderInput),
                const SizedBox(height: 10),
                const Text(
                  'Aucune activité pour cet onglet',
                  style: TextStyle(fontSize: 13.5, color: HelmPalette.graphite700),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Créez votre première activité avec le bouton ci-dessous.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: HelmPalette.graphite500),
                ),
                if (canCreate && onCreate != null) ...<Widget>[
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                        backgroundColor: HelmPalette.navy700),
                    onPressed: onCreate,
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Créer une activité',
                        style: TextStyle(
                            fontSize: 12.5, fontWeight: FontWeight.w700)),
                  ),
                ],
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
          onEdit: onEdit == null ? null : () => onEdit!(tasks[i]),
          onDelete: onDelete == null ? null : () => onDelete!(tasks[i]),
        ),
      ),
    );
  }
}

class _TaskCard extends StatelessWidget {
  const _TaskCard({
    required this.task,
    required this.onOpen,
    this.onEdit,
    this.onDelete,
  });

  final TeacherTask task;
  final VoidCallback onOpen;

  /// Actions parité web (tooltips « Modifier » / « Supprimer »).
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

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
          if (onEdit != null || onDelete != null) ...<Widget>[
            const SizedBox(height: 6),
            const Divider(height: 1, color: HelmPalette.borderLight),
            const SizedBox(height: 2),
            Row(
              children: <Widget>[
                if (onEdit != null)
                  TextButton.icon(
                    onPressed: onEdit,
                    style: TextButton.styleFrom(
                        foregroundColor: HelmPalette.navy700,
                        padding: const EdgeInsets.symmetric(horizontal: 8)),
                    icon: const Icon(Icons.edit_outlined, size: 15),
                    label: const Text('Modifier',
                        style: TextStyle(
                            fontSize: 11.5, fontWeight: FontWeight.w700)),
                  ),
                if (onDelete != null)
                  TextButton.icon(
                    onPressed: onDelete,
                    style: TextButton.styleFrom(
                        foregroundColor: HelmPalette.crimson600,
                        padding: const EdgeInsets.symmetric(horizontal: 8)),
                    icon: const Icon(Icons.delete_outline, size: 15),
                    label: const Text('Supprimer',
                        style: TextStyle(
                            fontSize: 11.5, fontWeight: FontWeight.w700)),
                  ),
                const Spacer(),
                const Text(
                  'Voir le suivi élèves',
                  style: TextStyle(
                      fontSize: 10.5, color: HelmPalette.graphite500),
                ),
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right,
                    size: 15, color: HelmPalette.graphite500),
              ],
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
  const _FollowupTab({
    required this.repo,
    required this.teacherId,
    required this.onChanged,
  });

  final TeacherRepository? repo;

  /// ⭐ teacherId résolu par le parent (chaîne user.teacherId → scope →
  ///    user.id) — même fix que les onglets liste (2026-12-14).
  final String teacherId;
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
    final AcademicYearState ys = await ensureAcademicYearFrom(ref);
    final String? yearId = ys.yearId ?? academicYearIdFrom(ref);
    final String teacherId = widget.teacherId;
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
    final String? yearId = academicYearIdFrom(ref);
    if (_classId == null || yearId == null) return;
    setState(() => _loading = true);
    try {
      final List<TeacherTask> tasks = await widget.repo!.tasks(
        teacherId: widget.teacherId,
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
      useSafeArea: true,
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
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(HelmRadius.sheet)),
      ),
      builder: (BuildContext ctx) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.86,
          ),
          child: SingleChildScrollView(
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
      padding: EdgeInsets.fromLTRB(0, topInset + 10, 0,
          MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        // ⭐ P2 — hauteur réduite du viewInsets pour éviter l'overflow quand
        //    le clavier virtuel s'ouvre (les champs restent accessibles).
        height: MediaQuery.of(context).size.height * 0.82 -
            MediaQuery.of(context).viewInsets.bottom,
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

// ═══════════════════════════════════════════════════════════════════════════
// FORMULAIRE ACTIVITÉ — miroir HomeworkFormModal web (TeacherTasksWorkspace) :
// champs Type d'activité / Titre* / Consigne-Description / Classe* /
// Matière (« Aucune (générale) ») / Date d'échéance* / Note maximale (opt.) /
// Date de présentation (RESEARCH·RECITATION·PRACTICAL·PROJECT) /
// Observations pédagogiques (opt.). Footer web : Annuler / Créer·Enregistrer.
// ═══════════════════════════════════════════════════════════════════════════

class _TaskFormSheet extends ConsumerStatefulWidget {
  const _TaskFormSheet({
    required this.existing,
    required this.presetTaskType,
    required this.repo,
    required this.teacherId,
    required this.onSaved,
  });

  final TeacherTask? existing;
  final String presetTaskType;
  final TeacherRepository? repo;
  final String teacherId;
  final VoidCallback onSaved;

  @override
  ConsumerState<_TaskFormSheet> createState() => _TaskFormSheetState();
}

class _TaskFormSheetState extends ConsumerState<_TaskFormSheet> {
  late final TextEditingController _title =
      TextEditingController(text: widget.existing?.title ?? '');
  late final TextEditingController _description =
      TextEditingController(text: widget.existing?.description ?? '');
  late final TextEditingController _maxScore = TextEditingController(
      text: widget.existing?.maxScore == null
          ? ''
          : _trimNum(widget.existing!.maxScore!));
  late final TextEditingController _observations =
      TextEditingController(text: widget.existing?.observations ?? '');

  late String _taskType = widget.presetTaskType;
  // ⭐ Initialisés dans initState — les initialisateurs de champs d'instance
  //    ne peuvent pas accéder à `widget` (membre d'instance).
  String? _classId;
  String? _subjectId;
  DateTime? _dueDate;
  DateTime? _presentationDate;

  List<TeacherClass> _classes = const <TeacherClass>[];
  List<({String id, String name})> _subjects = const <({String id, String name})>[];
  bool _loadingClasses = true;
  bool _saving = false;
  String? _yearId;

  static String _trimNum(num v) {
    final double d = v.toDouble();
    return d == d.truncateToDouble() ? d.toInt().toString() : d.toString();
  }

  bool get _needsPresentationDate =>
      _taskType == 'RESEARCH' ||
      _taskType == 'RECITATION' ||
      _taskType == 'PRACTICAL' ||
      _taskType == 'PROJECT';

  @override
  void initState() {
    super.initState();
    // ⭐ Initialisation des champs dépendant de `widget` (cf. déclaration).
    _classId = widget.existing?.classId;
    _subjectId = widget.existing?.subjectId;
    // DateTime.tryParse renvoie DateTime? — fallback DateTime.now() pour la
    // date d'échéance (jamais nulle), null conservé pour la présentation.
    final DateTime? parsedDue = widget.existing?.dueDate != null
        ? DateTime.tryParse(widget.existing!.dueDate!)
        : null;
    _dueDate = _dateOnly(parsedDue ?? DateTime.now());
    final DateTime? parsedPresentation =
        widget.existing?.presentationDate != null
            ? DateTime.tryParse(widget.existing!.presentationDate!)
            : null;
    _presentationDate =
        parsedPresentation == null ? null : _dateOnly(parsedPresentation);
    _init();
  }

  static DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  Future<void> _init() async {
    final AcademicYearState ys = await ensureAcademicYearFrom(ref);
    final String? yearId = ys.yearId ?? academicYearIdFrom(ref);
    if (!mounted) return;
    setState(() => _yearId = yearId);
    if (yearId == null || yearId.isEmpty || widget.repo == null) {
      setState(() => _loadingClasses = false);
      return;
    }
    try {
      final List<TeacherClass> classes = await widget.repo!.myClasses(
        teacherId: widget.teacherId,
        academicYearId: yearId,
      );
      if (!mounted) return;
      setState(() {
        _classes = classes;
        // Pré-sélection : la classe de l'activité si connue, sinon la 1re.
        if (_classId == null || !_classes.any((TeacherClass c) => c.classId == _classId)) {
          _classId = classes.isNotEmpty ? classes.first.classId : null;
        }
        _loadingClasses = false;
      });
      _loadSubjects();
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingClasses = false);
    }
  }

  /// Matières : d'abord celles embarquées dans my-classes, sinon l'API
  /// subjects/available (miroir du fallback web).
  Future<void> _loadSubjects() async {
    TeacherClass? selected;
    for (final TeacherClass c in _classes) {
      if (c.classId == _classId) {
        selected = c;
        break;
      }
    }
    final TeacherClass? selectedClass =
        (selected != null && selected.subjects.isNotEmpty) ? selected : null;
    if (selectedClass != null) {
      // Mappage hors du setState : enregistrements 3 champs (id, name,
      // language?) vers les 2 champs attendus par _subjects.
      final List<({String id, String name})> mapped = selectedClass.subjects
          .map((({String id, String name, String? language}) s) =>
              (id: s.id, name: s.name))
          .toList();
      if (!mounted) return;
      setState(() {
        _subjects = mapped;
      });
      return;
    }
    if (_classId == null || _yearId == null || widget.repo == null) {
      if (mounted) setState(() => _subjects = const <({String id, String name})>[]);
      return;
    }
    try {
      final List<({String id, String name})> subs = await widget.repo!.availableSubjects(
        academicYearId: _yearId!,
        classId: _classId!,
        teacherId: widget.teacherId,
      );
      if (!mounted) return;
      setState(() => _subjects = subs);
    } catch (_) {
      if (mounted) setState(() => _subjects = const <({String id, String name})>[]);
    }
    // Réinitialiser la matière si elle n'existe plus pour la nouvelle classe.
    if (_subjectId != null &&
        _subjects.isNotEmpty &&
        !_subjects.any((({String id, String name}) s) => s.id == _subjectId)) {
      if (mounted) setState(() => _subjectId = null);
    }
  }

  Future<void> _pickDate({required bool isPresentation}) async {
    final DateTime now = DateTime.now();
    final DateTime initial = (isPresentation ? _presentationDate : _dueDate) ?? now;
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 2),
      builder: (BuildContext ctx, Widget? child) => Theme(
        data: Theme.of(ctx).copyWith(colorScheme: Theme.of(ctx).colorScheme.copyWith(primary: HelmPalette.navy700)),
        child: child!,
      ),
    );
    if (picked == null) return;
    if (!mounted) return;
    setState(() {
      if (isPresentation) {
        _presentationDate = picked;
      } else {
        _dueDate = picked;
      }
    });
  }

  String _fmt(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  Future<void> _save() async {
    if (widget.repo == null) return;
    final String title = _title.text.trim();
    if (title.isEmpty || _classId == null || _classId!.isEmpty || _dueDate == null) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(
            'Veuillez remplir tous les champs obligatoires (titre, classe, date).',
            style: TextStyle(fontSize: 12.5)),
        backgroundColor: HelmPalette.crimson600,
      ));
      return;
    }
    if (_yearId == null || _yearId!.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('Contexte manquant (année académique ou enseignant).',
            style: TextStyle(fontSize: 12.5)),
        backgroundColor: HelmPalette.crimson600,
      ));
      return;
    }
    final num? maxScore = num.tryParse(_maxScore.text.trim().replaceAll(',', '.'));
    setState(() => _saving = true);
    try {
      if (widget.existing == null) {
        await widget.repo!.createTask(
          academicYearId: _yearId!,
          // schoolLevelId re-résolu côté serveur depuis la classe (FIX P2003).
          schoolLevelId: '',
          teacherId: widget.teacherId,
          classId: _classId!,
          title: title,
          description: _description.text.trim(),
          dueDate: DateTime(_dueDate!.year, _dueDate!.month, _dueDate!.day)
              .toIso8601String(),
          subjectId: _subjectId,
          maxScore: maxScore,
          taskType: _taskType,
          presentationDate: _presentationDate?.toIso8601String(),
          observations: _observations.text.trim(),
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('Activité créée avec succès.',
              style: TextStyle(fontSize: 12.5)),
          backgroundColor: HelmPalette.emeraldDeep,
        ));
      } else {
        await widget.repo!.updateTask(
          widget.existing!.id,
          title: title,
          description: _description.text.trim(),
          classId: _classId!,
          dueDate: DateTime(_dueDate!.year, _dueDate!.month, _dueDate!.day)
              .toIso8601String(),
          subjectId: _subjectId,
          maxScore: maxScore,
          taskType: _taskType,
          presentationDate: _presentationDate?.toIso8601String(),
          observations: _observations.text.trim(),
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('Activité mise à jour avec succès.',
              style: TextStyle(fontSize: 12.5)),
          backgroundColor: HelmPalette.emeraldDeep,
        ));
      }
      Navigator.of(context).pop();
      widget.onSaved();
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('Erreur lors de la sauvegarde : $e',
            style: const TextStyle(fontSize: 12.5)),
        backgroundColor: HelmPalette.crimson600,
      ));
    }
  }

  InputDecoration _deco(String label, {Widget? suffix}) => InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(fontSize: 12, color: HelmPalette.graphite500),
        filled: true,
        fillColor: HelmPalette.cloud,
        isDense: true,
        suffixIcon: suffix,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(HelmRadius.field),
          borderSide: BorderSide(color: HelmPalette.borderInput.withValues(alpha: 0.6)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(HelmRadius.field),
          borderSide: const BorderSide(color: HelmPalette.navy700),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final double topInset = MediaQuery.of(context).padding.top;
    final String title = widget.existing == null
        ? 'Nouvelle activité — ${kTaskTypeLabels[_taskType] ?? 'Activité'}'
        : 'Modifier l\u2019activité';
    return Padding(
      padding: EdgeInsets.fromLTRB(
          0,
          topInset + 8,
          0,
          MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        // ⭐ P2 — hauteur réduite du clavier virtuel : les champs et le bouton
        //    d'enregistrement restent accessibles quand le clavier s'ouvre.
        height: MediaQuery.of(context).size.height * 0.88 -
            MediaQuery.of(context).viewInsets.bottom,
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 6, 18, 10),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _loadingClasses
                  ? const Center(child: HelmLoaderInline())
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
                      children: <Widget>[
                        // Type d'activité
                        DropdownButtonFormField<String>(
                          value: _taskType,
                          decoration: _deco('Type d\u2019activité'),
                          items: kTaskTypeLabels.entries
                              .map((MapEntry<String, String> e) =>
                                  DropdownMenuItem<String>(
                                      value: e.key,
                                      child: Text(e.value,
                                          style: const TextStyle(fontSize: 13))))
                              .toList(),
                          onChanged: (String? v) {
                            if (v == null) return;
                            setState(() => _taskType = v);
                          },
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _title,
                          decoration: _deco('Titre *'),
                          style: const TextStyle(fontSize: 13),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _description,
                          maxLines: 3,
                          decoration: _deco('Consigne / Description'
                              '${_taskType == 'LESSON' ? ' (contenu à recopier)' : ''}'),
                          style: const TextStyle(fontSize: 13),
                        ),
                        const SizedBox(height: 10),
                        DropdownButtonFormField<String>(
                          value: _classes.any((TeacherClass c) => c.classId == _classId)
                              ? _classId
                              : null,
                          decoration: _deco('Classe *'),
                          hint: const Text('Choisir une classe',
                              style: TextStyle(fontSize: 13)),
                          items: _classes
                              .map((TeacherClass c) => DropdownMenuItem<String>(
                                  value: c.classId,
                                  child: Text(c.className,
                                      style: const TextStyle(fontSize: 13))))
                              .toList(),
                          onChanged: (String? v) {
                            setState(() {
                              _classId = v;
                              _subjectId = null;
                              _subjects = const <({String id, String name})>[];
                            });
                            _loadSubjects();
                          },
                        ),
                        const SizedBox(height: 10),
                        DropdownButtonFormField<String>(
                          value: (_subjectId == '' ||
                                  _subjects.any((({String id, String name}) s) =>
                                      s.id == _subjectId))
                              ? _subjectId
                              : null,
                          decoration: _deco('Matière'),
                          hint: const Text('Aucune (générale)',
                              style: TextStyle(fontSize: 13)),
                          items: <DropdownMenuItem<String>>[
                            DropdownMenuItem<String>(
                                value: '',
                                child: Text('Aucune (générale)',
                                    style: const TextStyle(fontSize: 13))),
                            ..._subjects
                                .map((({String id, String name}) s) =>
                                    DropdownMenuItem<String>(
                                        value: s.id,
                                        child: Text(s.name,
                                            style: const TextStyle(fontSize: 13))))
                              ,
                          ],
                          onChanged: (String? v) {
                            setState(() {
                              _subjectId = (v == null || v.isEmpty) ? null : v;
                            });
                          },
                        ),
                        const SizedBox(height: 10),
                        // Date d'échéance
                        InkWell(
                          onTap: () => _pickDate(isPresentation: false),
                          borderRadius: BorderRadius.circular(HelmRadius.field),
                          child: InputDecorator(
                            decoration: _deco('Date d\u2019échéance *',
                                suffix: const Icon(Icons.calendar_today_outlined,
                                    size: 16, color: HelmPalette.graphite500)),
                            child: Text(
                              _dueDate == null ? 'Choisir une date' : _fmt(_dueDate!),
                              style: TextStyle(
                                  fontSize: 13,
                                  color: _dueDate == null
                                      ? HelmPalette.graphite500
                                      : HelmPalette.navy900),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _maxScore,
                          keyboardType:
                              const TextInputType.numberWithOptions(decimal: true),
                          decoration: _deco('Note maximale (optionnel)'),
                          style: const TextStyle(fontSize: 13),
                        ),
                        if (_needsPresentationDate) ...<Widget>[
                          const SizedBox(height: 10),
                          InkWell(
                            onTap: () => _pickDate(isPresentation: true),
                            borderRadius:
                                BorderRadius.circular(HelmRadius.field),
                            child: InputDecorator(
                              decoration: _deco('Date de présentation',
                                  suffix: const Icon(
                                      Icons.calendar_today_outlined,
                                      size: 16,
                                      color: HelmPalette.graphite500)),
                              child: Text(
                                _presentationDate == null
                                    ? 'Choisir une date (optionnel)'
                                    : _fmt(_presentationDate!),
                                style: TextStyle(
                                    fontSize: 13,
                                    color: _presentationDate == null
                                        ? HelmPalette.graphite500
                                        : HelmPalette.navy900),
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        TextField(
                          controller: _observations,
                          maxLines: 2,
                          decoration: _deco('Observations pédagogiques (optionnel)'),
                          style: const TextStyle(fontSize: 13),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: OutlinedButton(
                                onPressed: _saving
                                    ? null
                                    : () => Navigator.of(context).pop(),
                                child: const Text('Annuler',
                                    style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700)),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              flex: 2,
                              child: FilledButton.icon(
                                style: FilledButton.styleFrom(
                                    backgroundColor: HelmPalette.navy700),
                                onPressed: _saving ? null : _save,
                                icon: _saving
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.white))
                                    : const Icon(Icons.save_outlined, size: 16),
                                label: Text(
                                    widget.existing == null
                                        ? 'Créer'
                                        : (_saving
                                            ? 'Enregistrement…'
                                            : 'Enregistrer'),
                                    style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700)),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _maxScore.dispose();
    _observations.dispose();
    super.dispose();
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// CAHIERS & COPIES — miroir NotebooksChecksTab web :
//   1. « Nouvelle leçon du jour » (taskType LESSON — contenu = description) ;
//   2. liste des leçons par classe avec contenu « retenons » ;
//   3. « Vérifier les copies » → par élève : Cahier propre (Oui/Non) ×
//      Leçon copiée (Oui/Non/Partiel) + observation libre ;
//   mapping web : (oui,oui)→DONE (oui,non)→NOT_DONE (oui,partiel)→INCOMPLETE
//                 (non,*)→TO_REDO (—,—)→PENDING ;
//   4. « Enregistrer » → batch PUT /pedagogy-space/task-students/:id.
// ═══════════════════════════════════════════════════════════════════════════

const Map<String, ({String cahier, String lecon})> kStatusToNotebookDraft =
    <String, ({String cahier, String lecon})>{
  'DONE': (cahier: 'oui', lecon: 'oui'),
  'NOT_DONE': (cahier: 'oui', lecon: 'non'),
  'INCOMPLETE': (cahier: 'oui', lecon: 'partiel'),
  'TO_REDO': (cahier: 'non', lecon: 'non'),
};

String? _notebookStatusFrom(String? cahier, String? lecon) {
  if (cahier == null && lecon == null) return null;
  if (cahier == 'non') return 'TO_REDO';
  if (cahier == 'oui' && lecon == 'oui') return 'DONE';
  if (cahier == 'oui' && lecon == 'non') return 'NOT_DONE';
  if (cahier == 'oui' && lecon == 'partiel') return 'INCOMPLETE';
  return 'PENDING';
}

class _NotebooksTab extends ConsumerStatefulWidget {
  const _NotebooksTab({required this.repo, required this.onChanged});

  final TeacherRepository? repo;
  final VoidCallback onChanged;

  @override
  ConsumerState<_NotebooksTab> createState() => _NotebooksTabState();
}

class _NotebooksTabState extends ConsumerState<_NotebooksTab> {
  List<TeacherClass> _classes = const <TeacherClass>[];
  String? _classId;
  List<TeacherTask> _lessons = const <TeacherTask>[];
  bool _loading = true;
  String? _error;
  String? _yearId;

  String get _teacherId {
    final UserModel? user = ref.read(authControllerProvider).user;
    if (user?.teacherId != null && user!.teacherId!.isNotEmpty) {
      return user.teacherId!;
    }
    final UserScope? scope = ref.read(userScopeProvider);
    if (scope?.teacherId != null && scope!.teacherId!.isNotEmpty) {
      return scope!.teacherId!;
    }
    return user?.id ?? '';
  }

  @override
  void initState() {
    super.initState();
    _loadClasses();
  }

  Future<void> _loadClasses() async {
    final AcademicYearState ys = await ensureAcademicYearFrom(ref);
    final String? yearId = ys.yearId ?? academicYearIdFrom(ref);
    if (!mounted) return;
    setState(() => _yearId = yearId);
    if (_teacherId.isEmpty || yearId == null || yearId.isEmpty) {
      setState(() {
        _loading = false;
        _error = 'Année scolaire introuvable — reconnectez-vous.';
      });
      return;
    }
    try {
      final List<TeacherClass> classes = await widget.repo!.myClasses(
        teacherId: _teacherId,
        academicYearId: yearId,
      );
      if (!mounted) return;
      setState(() {
        _classes = classes;
        _classId = classes.isNotEmpty ? classes.first.classId : null;
        _loading = false;
      });
      if (_classId != null) _loadLessons();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _loadLessons() async {
    if (_classId == null || _yearId == null || widget.repo == null) return;
    setState(() => _loading = true);
    try {
      final List<TeacherTask> lessons = await widget.repo!.tasks(
        teacherId: _teacherId,
        academicYearId: _yearId!,
        classId: _classId,
        taskType: 'LESSON',
      );
      if (!mounted) return;
      setState(() {
        _lessons = lessons;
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

  void _openCheckSheet(TeacherTask lesson) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(HelmRadius.sheet)),
      ),
      builder: (BuildContext ctx) => _NotebookCheckSheet(
        lesson: lesson,
        repo: widget.repo,
        onSaved: _loadLessons,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: <Widget>[
        // Bandeau d'usage (miroir bandeau web)
        const HelmCard(
          padding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: <Widget>[
              Icon(Icons.menu_book_outlined, size: 16, color: HelmPalette.navy700),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Créez la leçon du jour, vérifiez la tenue du cahier et la '
                  'copie de la leçon pour chaque élève.',
                  style: TextStyle(fontSize: 11.5, color: HelmPalette.graphite700),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: <Widget>[
              ..._classes.map((TeacherClass c) => Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: _FollowClassChip(
                      label: c.className,
                      selected: _classId == c.classId,
                      onTap: () {
                        setState(() => _classId = c.classId);
                        _loadLessons();
                      },
                    ),
                  )),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // Bouton « Nouvelle leçon du jour » (miroir bouton web)
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: HelmPalette.navy700),
            onPressed: () {
              showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                backgroundColor: Colors.white,
                shape: const RoundedRectangleBorder(
                  borderRadius:
                      BorderRadius.vertical(top: Radius.circular(HelmRadius.sheet)),
                ),
                builder: (BuildContext ctx) => _TaskFormSheet(
                  existing: null,
                  presetTaskType: 'LESSON',
                  repo: widget.repo,
                  teacherId: _teacherId,
                  onSaved: _loadLessons,
                ),
              );
            },
            icon: const Icon(Icons.post_add, size: 16),
            label: const Text('Nouvelle leçon du jour',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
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
          ErrorPanel(message: 'Chargement impossible : $_error', onRetry: _loadClasses)
        else if (_lessons.isEmpty)
          const HelmCard(
            padding: EdgeInsets.all(28),
            child: Column(
              children: <Widget>[
                Icon(Icons.menu_book_outlined, size: 38, color: HelmPalette.borderInput),
                SizedBox(height: 10),
                Text(
                  'Aucune leçon pour cette classe',
                  style: TextStyle(fontSize: 13.5, color: HelmPalette.graphite700),
                ),
                SizedBox(height: 4),
                Text(
                  'Créez la leçon du jour avec le bouton ci-dessus.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: HelmPalette.graphite500),
                ),
              ],
            ),
          )
        else
          ..._lessons.map((TeacherTask l) => FadeSlideIn(
                child: _NotebookLessonCard(
                  lesson: l,
                  onCheck: () => _openCheckSheet(l),
                ),
              )),
      ],
    );
  }
}

class _NotebookLessonCard extends StatelessWidget {
  const _NotebookLessonCard({
    required this.lesson,
    required this.onCheck,
  });

  final TeacherTask lesson;
  final VoidCallback onCheck;

  @override
  Widget build(BuildContext context) {
    return HelmCard(
      margin: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  lesson.title,
                  style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navy900),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: HelmPalette.emeraldDeep.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(HelmRadius.chip),
                ),
                child: Text(
                  '${lesson.done}/${lesson.totalStudents} fait',
                  style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.emeraldDeep),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${_TaskCard._dateFR(lesson.dueDate)}'
            '${lesson.subjectName != null ? ' · ${lesson.subjectName}' : ''}',
            style: const TextStyle(fontSize: 11, color: HelmPalette.graphite500),
          ),
          // Contenu « retenons » (description) — repliable.
          if ((lesson.description ?? '').isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            _ExpandableContent(text: lesson.description!),
          ],
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: HelmPalette.navy700),
              onPressed: onCheck,
              icon: const Icon(Icons.fact_check_outlined, size: 16),
              label: const Text('Vérifier les copies',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Contenu « retenons » repliable (miroir « Voir le contenu » web).
class _ExpandableContent extends StatefulWidget {
  const _ExpandableContent({required this.text});

  final String text;

  @override
  State<_ExpandableContent> createState() => _ExpandableContentState();
}

class _ExpandableContentState extends State<_ExpandableContent> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        InkWell(
          onTap: () => setState(() => _open = !_open),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(_open ? Icons.expand_less : Icons.expand_more,
                    size: 15, color: HelmPalette.navy700),
                const SizedBox(width: 4),
                Text(_open ? 'Masquer le contenu' : 'Voir le contenu',
                    style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: HelmPalette.navy700)),
              ],
            ),
          ),
        ),
        if (_open)
          Container(
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: HelmPalette.cloud,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Text(
              widget.text,
              style: const TextStyle(
                  fontSize: 12, height: 1.45, color: HelmPalette.graphite700),
            ),
          ),
      ],
    );
  }
}

/// Feuille « Vérifier les copies » — toggles cahier/copie par élève.
class _NotebookCheckSheet extends ConsumerStatefulWidget {
  const _NotebookCheckSheet({
    required this.lesson,
    required this.repo,
    required this.onSaved,
  });

  final TeacherTask lesson;
  final TeacherRepository? repo;
  final VoidCallback onSaved;

  @override
  ConsumerState<_NotebookCheckSheet> createState() =>
      _NotebookCheckSheetState();
}

class _NotebookCheckSheetState extends ConsumerState<_NotebookCheckSheet> {
  bool _loading = true;
  String? _error;
  bool _saving = false;
  List<TaskStudentRow> _rows = const <TaskStudentRow>[];

  /// brouillons par élève : {cahier: oui|non|null, lecon: oui|non|partiel|null,
  /// observation: String}
  final Map<String, Map<String, String?>> _drafts =
      <String, Map<String, String?>>{};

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
          await widget.repo!.taskStudents(widget.lesson.id);
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _drafts.clear();
        for (final TaskStudentRow r in rows) {
          final ({String cahier, String lecon})? init =
              kStatusToNotebookDraft[r.status];
          _drafts[r.id] = <String, String?>{
            'cahier': init?.cahier,
            'lecon': init?.lecon,
            'observation': r.observation ?? '',
          };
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

  int _countByStatus(List<String> statuses) {
    int n = 0;
    for (final TaskStudentRow r in _rows) {
      final Map<String, String?> d = _drafts[r.id] ??
          const <String, String?>{'cahier': null, 'lecon': null};
      final String? st =
          _notebookStatusFrom(d['cahier'], d['lecon']) ?? r.status;
      if (statuses.contains(st)) n++;
    }
    return n;
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      for (final TaskStudentRow r in _rows) {
        final Map<String, String?> d = _drafts[r.id]!;
        final String? status =
            _notebookStatusFrom(d['cahier'], d['lecon']);
        // Non-nullable : le RHS (d['observation'] ?? '').trim() n'est jamais
        // nul — déclaré String, la null-check promotion reste possible.
        final String observation =
            (d['observation'] ?? '').trim();
        final bool changed = (status != null && status != r.status) ||
            (observation.isNotEmpty && observation != (r.observation ?? ''));
        if (!changed) continue;
        await widget.repo!.updateTaskStudent(
          r.id,
          status: status ?? r.status,
          observation: observation.isEmpty ? null : observation,
        );
      }
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('Contrôle des cahiers enregistré.',
            style: TextStyle(fontSize: 12.5)),
        backgroundColor: HelmPalette.emeraldDeep,
      ));
      Navigator.of(context).pop();
      widget.onSaved();
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('Enregistrement impossible : $e',
            style: const TextStyle(fontSize: 12.5)),
        backgroundColor: HelmPalette.crimson600,
      ));
    }
  }

  void _setDraft(String id, {String? cahier, String? lecon, String? observation}) {
    setState(() {
      final Map<String, String?> d = _drafts[id]!;
      if (cahier != null) d['cahier'] = d['cahier'] == cahier ? null : cahier;
      if (lecon != null) d['lecon'] = d['lecon'] == lecon ? null : lecon;
      if (observation != null) d['observation'] = observation;
    });
  }

  @override
  Widget build(BuildContext context) {
    final double topInset = MediaQuery.of(context).padding.top;
    final int done = _countByStatus(<String>['DONE']);
    final int incomplete = _countByStatus(<String>['INCOMPLETE']);
    final int toRedo = _countByStatus(<String>['TO_REDO']);
    return Padding(
      padding: EdgeInsets.fromLTRB(
          0,
          topInset + 10,
          0,
          MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        // ⭐ P2 — hauteur réduite du clavier virtuel : champs d'observation et
        //    boutons restent accessibles quand le clavier s'ouvre.
        height: MediaQuery.of(context).size.height * 0.86 -
            MediaQuery.of(context).viewInsets.bottom,
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Vérifier les copies — ${widget.lesson.title}',
                    style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$done fait · $incomplete incomplet · $toRedo à refaire',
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
                                Text('Aucun élève rattaché à cette leçon',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                        fontSize: 13,
                                        color: HelmPalette.graphite500)),
                              ],
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.all(16),
                              itemCount: _rows.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: 10),
                              itemBuilder: (BuildContext context, int i) {
                                final TaskStudentRow row = _rows[i];
                                final Map<String, String?> d = _drafts[row.id]!;
                                return Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: HelmPalette.cloud,
                                    borderRadius:
                                        BorderRadius.circular(HelmRadius.field),
                                    border:
                                        Border.all(color: HelmPalette.borderLight),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Text(
                                        row.fullName,
                                        style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w800,
                                            color: HelmPalette.navy900),
                                      ),
                                      const SizedBox(height: 8),
                                      Row(
                                        children: <Widget>[
                                          const Text('Cahier propre :',
                                              style: TextStyle(
                                                  fontSize: 11.5,
                                                  color: HelmPalette.graphite700)),
                                          const SizedBox(width: 6),
                                          _NotebookToggle(
                                            label: 'Oui',
                                            selected: d['cahier'] == 'oui',
                                            color: HelmPalette.emeraldDeep,
                                            onTap: () => _setDraft(row.id, cahier: 'oui'),
                                          ),
                                          const SizedBox(width: 6),
                                          _NotebookToggle(
                                            label: 'Non',
                                            selected: d['cahier'] == 'non',
                                            color: HelmPalette.crimson500,
                                            onTap: () => _setDraft(row.id, cahier: 'non'),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      Row(
                                        children: <Widget>[
                                          const Text('Leçon copiée :',
                                              style: TextStyle(
                                                  fontSize: 11.5,
                                                  color: HelmPalette.graphite700)),
                                          const SizedBox(width: 6),
                                          _NotebookToggle(
                                            label: 'Oui',
                                            selected: d['lecon'] == 'oui',
                                            color: HelmPalette.emeraldDeep,
                                            onTap: () => _setDraft(row.id, lecon: 'oui'),
                                          ),
                                          const SizedBox(width: 6),
                                          _NotebookToggle(
                                            label: 'Non',
                                            selected: d['lecon'] == 'non',
                                            color: HelmPalette.crimson500,
                                            onTap: () => _setDraft(row.id, lecon: 'non'),
                                          ),
                                          const SizedBox(width: 6),
                                          _NotebookToggle(
                                            label: 'Partiel',
                                            selected: d['lecon'] == 'partiel',
                                            color: HelmPalette.amber,
                                            onTap: () => _setDraft(row.id, lecon: 'partiel'),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      TextFormField(
                                        initialValue: d['observation'] ?? '',
                                        onChanged: (String v) =>
                                            _drafts[row.id]!['observation'] = v,
                                        style: const TextStyle(fontSize: 12),
                                        maxLines: 1,
                                        decoration: const InputDecoration(
                                          hintText: 'Observation libre…',
                                          hintStyle: TextStyle(fontSize: 11.5),
                                          isDense: true,
                                          contentPadding: EdgeInsets.symmetric(
                                              horizontal: 10, vertical: 8),
                                          filled: true,
                                          fillColor: Colors.white,
                                          border: OutlineInputBorder(),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                      backgroundColor: HelmPalette.navy700),
                  onPressed: (_saving || _rows.isEmpty) ? null : _save,
                  icon: _saving
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.save_outlined, size: 16),
                  label: const Text('Enregistrer',
                      style:
                          TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Toggle pill Oui/Non/Partiel.
class _NotebookToggle extends StatelessWidget {
  const _NotebookToggle({
    required this.label,
    required this.selected,
    required this.color,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? color : Colors.white,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
                color: selected ? color : HelmPalette.borderInput),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: selected ? Colors.white : HelmPalette.graphite700,
            ),
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// LEÇONS & RÉCITATIONS — miroir LessonsTrackingTab web : sélection d'une
// leçon (taskType LESSON) par classe → par élève : Récitation (Réussie =
// RECITED / Échouée = NOT_RECITED / Non évaluée = PENDING), Note /20,
// Appréciation → bouton « Enregistrer les évaluations » (batch PUT).
// ═══════════════════════════════════════════════════════════════════════════

class _LessonsTab extends ConsumerStatefulWidget {
  const _LessonsTab({required this.repo, required this.onChanged});

  final TeacherRepository? repo;
  final VoidCallback onChanged;

  @override
  ConsumerState<_LessonsTab> createState() => _LessonsTabState();
}

class _LessonsTabState extends ConsumerState<_LessonsTab> {
  List<TeacherClass> _classes = const <TeacherClass>[];
  String? _classId;
  List<TeacherTask> _lessons = const <TeacherTask>[];
  bool _loading = true;
  String? _error;
  String? _yearId;

  String get _teacherId {
    final UserModel? user = ref.read(authControllerProvider).user;
    if (user?.teacherId != null && user!.teacherId!.isNotEmpty) {
      return user.teacherId!;
    }
    final UserScope? scope = ref.read(userScopeProvider);
    if (scope?.teacherId != null && scope!.teacherId!.isNotEmpty) {
      return scope!.teacherId!;
    }
    return user?.id ?? '';
  }

  @override
  void initState() {
    super.initState();
    _loadClasses();
  }

  Future<void> _loadClasses() async {
    final AcademicYearState ys = await ensureAcademicYearFrom(ref);
    final String? yearId = ys.yearId ?? academicYearIdFrom(ref);
    if (!mounted) return;
    setState(() => _yearId = yearId);
    if (_teacherId.isEmpty || yearId == null || yearId.isEmpty) {
      setState(() {
        _loading = false;
        _error = 'Année scolaire introuvable — reconnectez-vous.';
      });
      return;
    }
    try {
      final List<TeacherClass> classes = await widget.repo!.myClasses(
        teacherId: _teacherId,
        academicYearId: yearId,
      );
      if (!mounted) return;
      setState(() {
        _classes = classes;
        _classId = classes.isNotEmpty ? classes.first.classId : null;
        _loading = false;
      });
      if (_classId != null) _loadLessons();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _loadLessons() async {
    if (_classId == null || _yearId == null || widget.repo == null) return;
    setState(() => _loading = true);
    try {
      final List<TeacherTask> lessons = await widget.repo!.tasks(
        teacherId: _teacherId,
        academicYearId: _yearId!,
        classId: _classId,
        taskType: 'LESSON',
      );
      if (!mounted) return;
      setState(() {
        _lessons = lessons;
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

  void _openEvalSheet(TeacherTask lesson) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(HelmRadius.sheet)),
      ),
      builder: (BuildContext ctx) => _LessonEvalSheet(
        lesson: lesson,
        repo: widget.repo,
        onSaved: _loadLessons,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: <Widget>[
        const HelmCard(
          padding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: <Widget>[
              Icon(Icons.mic_none, size: 16, color: HelmPalette.navy700),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Sélectionnez une leçon puis évaluez la récitation de chaque '
                  'élève : réussie, échouée, note et appréciation.',
                  style: TextStyle(fontSize: 11.5, color: HelmPalette.graphite700),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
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
                          _loadLessons();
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
          ErrorPanel(message: 'Chargement impossible : $_error', onRetry: _loadClasses)
        else if (_lessons.isEmpty)
          const HelmCard(
            padding: EdgeInsets.all(28),
            child: Column(
              children: <Widget>[
                Icon(Icons.menu_book_outlined, size: 38, color: HelmPalette.borderInput),
                SizedBox(height: 10),
                Text(
                  'Aucune leçon pour cette classe',
                  style: TextStyle(fontSize: 13.5, color: HelmPalette.graphite700),
                ),
                SizedBox(height: 4),
                Text(
                  'Les leçons se créent dans l\u2019onglet Cahiers & Copies.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: HelmPalette.graphite500),
                ),
              ],
            ),
          )
        else
          ..._lessons.map((TeacherTask l) => FadeSlideIn(
                child: HelmCard(
                  margin: const EdgeInsets.only(bottom: 10),
                  onTap: () => _openEvalSheet(l),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              l.title,
                              style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                  color: HelmPalette.navy900),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: HelmPalette.emeraldDeep.withValues(alpha: 0.10),
                              borderRadius:
                                  BorderRadius.circular(HelmRadius.chip),
                            ),
                            child: Text(
                              '${l.recited}/${l.totalStudents} réussie',
                              style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: HelmPalette.emeraldDeep),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${_TaskCard._dateFR(l.dueDate)}'
                        '${l.subjectName != null ? ' · ${l.subjectName}' : ''}',
                        style: const TextStyle(
                            fontSize: 11, color: HelmPalette.graphite500),
                      ),
                      const SizedBox(height: 6),
                      const Row(
                        children: <Widget>[
                          Icon(Icons.mic_none, size: 13, color: HelmPalette.navy700),
                          SizedBox(width: 4),
                          Text(
                            'Évaluer la récitation',
                            style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: HelmPalette.navy700),
                          ),
                          Spacer(),
                          Icon(Icons.chevron_right,
                              size: 15, color: HelmPalette.graphite500),
                        ],
                      ),
                    ],
                  ),
                ),
              )),
      ],
    );
  }
}

/// Feuille d'évaluation de récitation (miroir écran de saisie web).
class _LessonEvalSheet extends ConsumerStatefulWidget {
  const _LessonEvalSheet({
    required this.lesson,
    required this.repo,
    required this.onSaved,
  });

  final TeacherTask lesson;
  final TeacherRepository? repo;
  final VoidCallback onSaved;

  @override
  ConsumerState<_LessonEvalSheet> createState() => _LessonEvalSheetState();
}

class _LessonEvalSheetState extends ConsumerState<_LessonEvalSheet> {
  bool _loading = true;
  String? _error;
  bool _saving = false;
  List<TaskStudentRow> _rows = const <TaskStudentRow>[];

  /// brouillons : {recitation: RECITED|NOT_RECITED|PENDING|null,
  /// score: String, appreciation: String}
  final Map<String, Map<String, String?>> _drafts =
      <String, Map<String, String?>>{};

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
          await widget.repo!.taskStudents(widget.lesson.id);
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _drafts.clear();
        for (final TaskStudentRow r in rows) {
          _drafts[r.id] = <String, String?>{
            'recitation': null,
            'score': r.score == null ? '' : _trimNumStr(r.score!),
            'appreciation': r.appreciation ?? '',
          };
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

  static String _trimNumStr(num v) {
    final double d = v.toDouble();
    return d == d.truncateToDouble() ? d.toInt().toString() : d.toString();
  }

  int _countRecited() {
    int n = 0;
    for (final TaskStudentRow r in _rows) {
      final String? st = _drafts[r.id]?['recitation'] ?? r.status;
      if (st == 'RECITED') n++;
    }
    return n;
  }

  int _countNotRecited() {
    int n = 0;
    for (final TaskStudentRow r in _rows) {
      final String? st = _drafts[r.id]?['recitation'] ?? r.status;
      if (st == 'NOT_RECITED') n++;
    }
    return n;
  }

  ({int scored, double? avg}) _scoreStats() {
    int scored = 0;
    double sum = 0;
    for (final TaskStudentRow r in _rows) {
      final Map<String, String?> d = _drafts[r.id]!;
      final num? parsed =
          num.tryParse((d['score'] ?? '').trim().replaceAll(',', '.'));
      final num? v = parsed ?? r.score;
      if (v != null) {
        scored++;
        sum += v.toDouble();
      }
    }
    return (scored: scored, avg: scored > 0 ? sum / scored : null);
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      for (final TaskStudentRow r in _rows) {
        final Map<String, String?> d = _drafts[r.id]!;
        final String? recitation = d['recitation'];
        final String scoreTxt = (d['score'] ?? '').trim();
        final String appreciation = (d['appreciation'] ?? '').trim();
        final num? parsedScore =
            scoreTxt.isEmpty ? null : num.tryParse(scoreTxt.replaceAll(',', '.'));
        final bool scoreChanged = parsedScore?.toDouble() != r.score?.toDouble();
        final bool apprChanged = appreciation != (r.appreciation ?? '');
        final bool statusChanged = recitation != null && recitation != r.status;
        if (!statusChanged && !scoreChanged && !apprChanged) continue;
        await widget.repo!.updateTaskStudent(
          r.id,
          status: recitation ?? r.status,
          score: parsedScore,
          appreciation: appreciation.isEmpty ? null : appreciation,
        );
      }
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('Évaluations enregistrées.',
            style: TextStyle(fontSize: 12.5)),
        backgroundColor: HelmPalette.emeraldDeep,
      ));
      Navigator.of(context).pop();
      widget.onSaved();
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('Enregistrement impossible : $e',
            style: const TextStyle(fontSize: 12.5)),
        backgroundColor: HelmPalette.crimson600,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final double topInset = MediaQuery.of(context).padding.top;
    final int recited = _countRecited();
    final int notRecited = _countNotRecited();
    final ({int scored, double? avg}) stats = _scoreStats();
    return Padding(
      padding: EdgeInsets.fromLTRB(
          0,
          topInset + 10,
          0,
          MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        // ⭐ P2 — hauteur réduite du clavier virtuel : champs de note et
        //    boutons restent accessibles quand le clavier s'ouvre.
        height: MediaQuery.of(context).size.height * 0.86 -
            MediaQuery.of(context).viewInsets.bottom,
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Évaluer la récitation — ${widget.lesson.title}',
                    style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$recited réussie · $notRecited échouée · '
                    '${stats.scored} notée(s)'
                    '${stats.avg != null ? ' · moyenne ${stats.avg!.toStringAsFixed(1)}' : ''}',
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
                                Text('Aucun élève rattaché à cette leçon',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                        fontSize: 13,
                                        color: HelmPalette.graphite500)),
                              ],
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.all(16),
                              itemCount: _rows.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: 10),
                              itemBuilder: (BuildContext context, int i) {
                                final TaskStudentRow row = _rows[i];
                                final Map<String, String?> d = _drafts[row.id]!;
                                return Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: HelmPalette.cloud,
                                    borderRadius:
                                        BorderRadius.circular(HelmRadius.field),
                                    border:
                                        Border.all(color: HelmPalette.borderLight),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Text(
                                        row.fullName,
                                        style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w800,
                                            color: HelmPalette.navy900),
                                      ),
                                      const SizedBox(height: 8),
                                      Row(
                                        children: <Widget>[
                                          _NotebookToggle(
                                            label: 'Réussie',
                                            selected: d['recitation'] == 'RECITED',
                                            color: HelmPalette.emeraldDeep,
                                            onTap: () => setState(() =>
                                                d['recitation'] =
                                                    d['recitation'] == 'RECITED'
                                                        ? null
                                                        : 'RECITED'),
                                          ),
                                          const SizedBox(width: 6),
                                          _NotebookToggle(
                                            label: 'Échouée',
                                            selected:
                                                d['recitation'] == 'NOT_RECITED',
                                            color: HelmPalette.crimson500,
                                            onTap: () => setState(() =>
                                                d['recitation'] =
                                                    d['recitation'] == 'NOT_RECITED'
                                                        ? null
                                                        : 'NOT_RECITED'),
                                          ),
                                          const SizedBox(width: 6),
                                          _NotebookToggle(
                                            label: 'Non évaluée',
                                            selected: d['recitation'] == 'PENDING',
                                            color: HelmPalette.graphite500,
                                            onTap: () => setState(() =>
                                                d['recitation'] =
                                                    d['recitation'] == 'PENDING'
                                                        ? null
                                                        : 'PENDING'),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      Row(
                                        children: <Widget>[
                                          SizedBox(
                                            width: 76,
                                            child: TextFormField(
                                              initialValue: d['score'] ?? '',
                                              onChanged: (String v) =>
                                                  _drafts[row.id]!['score'] = v,
                                              keyboardType: const TextInputType
                                                  .numberWithOptions(
                                                  decimal: true),
                                              textAlign: TextAlign.center,
                                              style: const TextStyle(fontSize: 12),
                                              decoration: const InputDecoration(
                                                hintText: '/20',
                                                hintStyle:
                                                    TextStyle(fontSize: 11),
                                                isDense: true,
                                                contentPadding:
                                                    EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 8),
                                                filled: true,
                                                fillColor: Colors.white,
                                                border: OutlineInputBorder(),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: TextFormField(
                                              initialValue:
                                                  d['appreciation'] ?? '',
                                              onChanged: (String v) =>
                                                  _drafts[row.id]![
                                                      'appreciation'] = v,
                                              style: const TextStyle(
                                                  fontSize: 12),
                                              maxLines: 1,
                                              decoration: const InputDecoration(
                                                hintText: 'Appréciation…',
                                                hintStyle:
                                                    TextStyle(fontSize: 11.5),
                                                isDense: true,
                                                contentPadding:
                                                    EdgeInsets.symmetric(
                                                        horizontal: 10,
                                                        vertical: 8),
                                                filled: true,
                                                fillColor: Colors.white,
                                                border: OutlineInputBorder(),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                      backgroundColor: HelmPalette.navy700),
                  onPressed: (_saving || _rows.isEmpty) ? null : _save,
                  icon: _saving
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.save_outlined, size: 16),
                  label: const Text('Enregistrer les évaluations',
                      style:
                          TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
