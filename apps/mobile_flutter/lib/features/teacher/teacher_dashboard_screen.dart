import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/auth/academic_year_controller.dart';
import '../../core/auth/user_scope.dart';
import '../../core/i18n/helm_l10n.dart';
import '../../core/auth/year_helpers.dart';
import '../../core/models/models.dart';
import '../../core/theme/helm_motion.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'teacher_repository.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Dashboard enseignant — réplique de `/app/teacher/page.tsx` :
//   • bandeau de bienvenue (dégradé bleu + avatar),
//   • bannière semainier (GET /pedagogy-space/seminar-config/my-assignment),
//   • stats réelles (GET /pedagogy-space/my-classes) — Mes Classes, Garçons,
//     Filles, Total élèves,
//   • cours du jour (même chaîne EDT que le web /timetables),
//   • « Mes classes assignées » + « Mes modules » (raccourcis 2 colonnes
//     tablette, masquage Planification annuelle si secondaire uniquement).
// ═══════════════════════════════════════════════════════════════════════════

class TeacherDashboardScreen extends ConsumerStatefulWidget {
  const TeacherDashboardScreen({super.key, required this.onOpenModule});

  final ValueChanged<String> onOpenModule;

  @override
  ConsumerState<TeacherDashboardScreen> createState() =>
      _TeacherDashboardScreenState();
}

class _TeacherDashboardScreenState extends ConsumerState<TeacherDashboardScreen> {
  TeacherRepository? _repo;
  bool _loading = true;
  String? _error;
  List<TeacherClass> _classes = const <TeacherClass>[];
  List<TeacherTimetableEntry> _today = const <TeacherTimetableEntry>[];
  SemainierAssignment? _semainier;
  bool _todayLoading = true;

  /// ⭐ 2026-12-14 (parité piste anglophone web) — UI anglaise pour un
  ///    compte mono-piste EN + filtrage piste des matières.
  bool get _monoEn {
    final UserScope? s = ref.watch(userScopeProvider);
    return s != null &&
        !s.allTracks &&
        s.trackCodes.length == 1 &&
        s.trackCodes.first == 'EN';
  }

  HelmL get _l => helmL(_monoEn);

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
    // ⭐ FIX « chargement impossible — année scolaire introuvable » + cartes
    //    à zéro (retour direction 2026-12-12) : l'année scolaire était lue
    //    de façon SYNCHRONE alors que la résolution réseau était encore en
    //    cours au premier montage (le login TEACHER ne renvoie pas de
    //    tenant) → yearId null → erreur et jamais de retry. On ATTEND
    //    maintenant la résolution (miroir AcademicYearContext web qui
    //    bloque le rendu du layout teacher tant que l'année n'est pas là).
    final AcademicYearState ys = await ensureAcademicYearFrom(ref);
    // ⭐ Parité web (`user?.teacherId || user.id`) — le PROFIL Teacher prime
    //    (indispensable aux doubles casquettes : user.id ≠ Teacher.id).
    final UserScope? scope = ref.read(userScopeProvider);
    final String teacherId = auth.user?.teacherId ??
        (scope?.teacherId != null && scope!.teacherId!.isNotEmpty
            ? scope!.teacherId!
            : auth.user?.id) ??
        '';
    final String? yearId = ys.yearId ??
        academicYearIdFrom(ref) ??
        auth.tenant?.academicYearId;
    if (teacherId.isEmpty || yearId == null || yearId.isEmpty) {
      setState(() {
        _loading = false;
        _error = 'Année scolaire introuvable — reconnectez-vous.';
      });
      return;
    }
    _repo ??= TeacherRepository(ref.read(apiClientProvider).dio);
    try {
      // ⭐ 2026-12-14 (parité piste anglophone web) — mono-piste EN :
      //    &language=EN sur my-classes (web MyClassesTab :82-100).
      final bool monoEn = scope != null &&
          !scope.allTracks &&
          scope.trackCodes.length == 1 &&
          scope.trackCodes.first == 'EN';
      final List<TeacherClass> classes = await _repo!.myClasses(
        teacherId: teacherId,
        academicYearId: yearId,
        language: monoEn ? 'EN' : null,
      );
      if (!mounted) return;
      setState(() {
        _classes = classes;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
    _loadSemainier(teacherId, yearId);
    _loadToday(teacherId, yearId);
  }

  Future<void> _loadSemainier(String teacherId, String yearId) async {
    final (SemainierAssignment? current, SemainierAssignment? next) =
        await _repo!.semainier(teacherId: teacherId, academicYearId: yearId);
    if (!mounted) return;
    setState(() {
      _semainier = current ?? next;
    });
  }

  /// Cours du jour — même chaîne de chargement que l'écran EDT (web).
  Future<void> _loadToday(String teacherId, String yearId) async {
    setState(() => _todayLoading = true);
    try {
      final TeacherTimetableData data = await _repo!.myTimetable(
        academicYearId: yearId,
        userId: teacherId,
        email: ref.read(authControllerProvider).user?.email,
      );
      if (!mounted) return;
      final int today = DateTime.now().weekday; // 1 = lundi, comme dayOfWeek
      setState(() {
        _today = data.entries
            .where((TeacherTimetableEntry e) => e.dayOfWeek == today)
            .toList();
        _todayLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _todayLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AuthState auth = ref.watch(authControllerProvider);
    final UserModel? user = auth.user;
    final String teacherName = (user != null && user.fullName.trim().isNotEmpty)
        ? user.fullName.trim()
        : _l('Enseignant', 'Teacher');
    final String school =
        auth.tenant?.name.isNotEmpty == true ? auth.tenant!.name : _l('École', 'School');
    // ⭐ Année affichée dans le bandeau — CONTEXTE GLOBAL résolu (et non
    //    plus seulement tenant.academicYearName qui reste null sur les
    //    logins TEACHER).
    final AcademicYearState yearState = ref.watch(academicYearProvider);
    final String? year = (yearState.yearName?.isNotEmpty ?? false)
        ? yearState.yearName
        : auth.tenant?.academicYearName;

    final int totalStudents = _classes.fold<int>(
        0, (int s, TeacherClass c) => s + c.totalStudents);
    final int totalBoys =
        _classes.fold<int>(0, (int s, TeacherClass c) => s + c.boys);
    final int totalGirls =
        _classes.fold<int>(0, (int s, TeacherClass c) => s + c.girls);
    final bool secondaryOnly =
        _classes.isNotEmpty && _classes.every((TeacherClass c) => c.isSecondary);
    // ⭐ Demande direction (2026-12-14) : afficher sous le nom la (les)
    //    matière(s) enseignée(s) au SECONDaire — lues dynamiquement depuis
    //    GET /pedagogy-space/my-classes (champ `subjects` par classe,
    //    alim. par class-subject). Union sans doublon, ordre d'assignation.
    // ⭐ 2026-12-14 — piste anglophone : filtre piste sur les matières
    //    (web MyClassesTab : garde subjectLanguage 'EN' ou null).
    final bool monoEn = _monoEn;
    final List<String> secondarySubjects = _classes
        .where((TeacherClass c) => c.isSecondary)
        .expand((TeacherClass c) => monoEn ? c.subjectsForTrack('EN') : c.subjects)
        .map((({String id, String name, String? language}) s) => s.name)
        .where((String n) => n.trim().isNotEmpty)
        .toSet()
        .toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // ── Bandeau de bienvenue ──
              FadeSlideIn(
                delay: Duration.zero,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: <Color>[HelmPalette.navy600, HelmPalette.navy800],
                    ),
                    borderRadius: BorderRadius.circular(HelmRadius.card),
                    boxShadow: HelmPalette.cardShadow,
                  ),
                  child: Row(
                    children: <Widget>[
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white.withValues(alpha: 0.2),
                          border: Border.all(
                              color: Colors.white.withValues(alpha: 0.3), width: 2),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          user?.initials ?? 'EH',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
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
                              'Bienvenue, $teacherName',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            // ⭐ Matières enseignées (secondaire) — juste
                            //    sous le nom, masqué si aucune (mat/prim).
                            if (secondarySubjects.isNotEmpty) ...<Widget>[
                              const SizedBox(height: 4),
                              Row(
                                children: <Widget>[
                                  Icon(Icons.menu_book_rounded,
                                      size: 13,
                                      color: Colors.white.withValues(alpha: 0.85)),
                                  const SizedBox(width: 5),
                                  Expanded(
                                    child: Text(
                                      'Matières : ${secondarySubjects.join(', ')}',
                                      style: TextStyle(
                                        color:
                                            Colors.white.withValues(alpha: 0.9),
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 3),
                            Text(
                              year == null || year.isEmpty
                                  ? school
                                  : '$school · $year',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.8),
                                fontSize: 12,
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
              ),

              // ── Bannière semainier (signal réel, sinon rien) ──
              if (_semainier != null) ...<Widget>[
                const SizedBox(height: 12),
                FadeSlideIn(
                  delay: const Duration(milliseconds: 40),
                  child: _SemainierBanner(assignment: _semainier!, english: monoEn),
                ),
              ],

              const SizedBox(height: 16),

              // ── Stats rapides ──
              if (_loading)
                _StatsSkeleton()
              else
                LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints c) {
                    final bool wide = c.maxWidth >= 600;
                    return GridView.count(
                      crossAxisCount: wide ? 4 : 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: wide ? 2.4 : 1.9,
                      children: <Widget>[
                        _StatCard(
                            icon: Icons.groups_2_outlined,
                            label: _l('Mes Classes', 'My Classes'),
                            value: _classes.length.toString()),
                        _StatCard(
                            icon: Icons.boy_outlined,
                            label: _l('Garçons', 'Boys'),
                            value: totalBoys.toString(),
                            accent: HelmPalette.navy700),
                        _StatCard(
                            icon: Icons.girl_outlined,
                            label: _l('Filles', 'Girls'),
                            value: totalGirls.toString(),
                            accent: HelmPalette.navy700),
                        _StatCard(
                            icon: Icons.school_outlined,
                            label: _l('Total élèves', 'Total students'),
                            value: totalStudents.toString(),
                            accent: HelmPalette.navy700),
                      ],
                    );
                  },
                ),

              if (_error != null) ...<Widget>[
                const SizedBox(height: 12),
                ErrorPanel(message: 'Chargement impossible : $_error', onRetry: _load),
              ],

              // ── Cours du jour ──
              const SizedBox(height: 16),
              FadeSlideIn(
                delay: const Duration(milliseconds: 80),
                child: _TodaySection(
                  loading: _todayLoading,
                  entries: _today,
                  english: monoEn,
                ),
              ),

              // ── Mes classes assignées ──
              const SizedBox(height: 16),
              Text(
                _l('MES CLASSES ASSIGNÉES', 'MY ASSIGNED CLASSES'),
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.4,
                  color: HelmPalette.graphite700,
                ),
              ),
              const SizedBox(height: 10),
              if (!_loading && _classes.isEmpty)
                const HelmCard(
                  child: SizedBox(
                    width: double.infinity,
                    child: Column(
                      children: <Widget>[
                        Icon(Icons.class_outlined,
                            color: HelmPalette.borderInput, size: 34),
                        SizedBox(height: 8),
                        Text(
                          'Aucune classe assignée pour le moment',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 13.5, color: HelmPalette.graphite500),
                        ),
                      ],
                    ),
                  ),
                )
              else
                LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints c) {
                    final bool wide = c.maxWidth >= 600;
                    return GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: wide ? 3 : 2,
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                        childAspectRatio: wide ? 2.6 : 1.7,
                      ),
                      itemCount: _classes.length,
                      itemBuilder: (BuildContext context, int i) {
                        final TeacherClass cls = _classes[i];
                        return FadeSlideIn(
                          delay: Duration(milliseconds: i * 40),
                          child: HelmCard(
                            onTap: () => widget.onOpenModule('pedagogy'),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: <Widget>[
                                Text(
                                  cls.className,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: HelmPalette.navy900,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  cls.schoolLevelName.isEmpty
                                      ? '—'
                                      : cls.schoolLevelName,
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    color: HelmPalette.graphite500,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 4,
                                  children: <Widget>[
                                    Text(
                                      '${cls.totalStudents} élèves',
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: HelmPalette.graphite700,
                                      ),
                                    ),
                                    Text(
                                      '${cls.boys}G',
                                      style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: HelmPalette.navy700),
                                    ),
                                    Text(
                                      '${cls.girls}F',
                                      style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: HelmPalette.crimson500),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),

              // ── Mes modules ──
              const SizedBox(height: 20),
              const Text(
                'Mes modules',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                ),
              ),
              const SizedBox(height: 10),
              LayoutBuilder(
                builder: (BuildContext context, BoxConstraints c) {
                  final bool wide = c.maxWidth >= 600;
                  final List<({String id, String label, String desc, IconData icon, bool gold})>
                      modules = <({String id, String label, String desc, IconData icon, bool gold})>[
                    (
                      id: 'timetable',
                      label: _l('Emploi du Temps', 'Timetable'),
                      desc: 'Consulter votre emploi du temps',
                      icon: Icons.calendar_month_outlined,
                      gold: false
                    ),
                    if (!secondaryOnly)
                      (
                        id: 'annual-planning',
                        label: _l('Planification annuelle', 'Annual Planning'),
                        desc: 'Planification pédagogique officielle de chaque niveau (CI à CM2 + Maternelle)',
                        icon: Icons.list_alt_outlined,
                        gold: true
                      ),
                    (
                      id: 'pedagogy',
                      label: _l('Espace Pédagogique', 'Pedagogical Space'),
                      desc: 'Cahier journal, fiches pédagogiques, registre d\u2019appel, cahier de texte, devoirs',
                      icon: Icons.menu_book_outlined,
                      gold: false
                    ),
                    (
                      id: 'tasks',
                      label: _l('Travaux & Suivi', 'Assignments & Follow-up'),
                      desc: 'Tâches assignées, suivi pédagogique',
                      icon: Icons.fact_check_outlined,
                      gold: true
                    ),
                    (
                      id: 'exams',
                      label: _l('Examens & Notes', 'Exams & Grades'),
                      desc: 'Mes évaluations, saisie des notes, bulletins',
                      icon: Icons.edit_note_outlined,
                      gold: false
                    ),
                    (
                      id: 'educast',
                      label: _l('EduCast', 'EduCast'),
                      desc: 'Vidéos pédagogiques, podcasts',
                      icon: Icons.videocam_outlined,
                      gold: true
                    ),
                    (
                      id: 'communication',
                      label: _l('Helm Connect', 'Helm Connect'),
                      desc: 'Communiquez. Collaborez. Restez connectés.',
                      icon: Icons.chat_bubble_outline,
                      gold: false
                    ),
                  ];
                  return GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: wide ? 3 : 2,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: wide ? 2.2 : 1.45,
                    ),
                    itemCount: modules.length,
                    itemBuilder: (BuildContext context, int i) {
                      final (:id, :label, :desc, :icon, :gold) = modules[i];
                      return FadeSlideIn(
                        delay: Duration(milliseconds: i * 40),
                        child: HelmCard(
                          onTap: () => widget.onOpenModule(id),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              Icon(icon,
                                  size: 26,
                                  color: gold
                                      ? HelmPalette.goldText
                                      : HelmPalette.navy700),
                              const SizedBox(height: 8),
                              Text(
                                label,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: HelmPalette.navy900,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 3),
                              Text(
                                desc,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: HelmPalette.graphite500
                                      .withValues(alpha: 0.9),
                                  height: 1.25,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Cartes internes
// ─────────────────────────────────────────────────────────────────────────────

class _StatCard extends StatelessWidget {
  const _StatCard({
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
              Icon(icon, size: 18, color: HelmPalette.navy700),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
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
              fontSize: 22,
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

class _StatsSkeleton extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
      childAspectRatio: 1.9,
      children: List<Widget>.generate(
        4,
        (int i) => const HelmCard(
          padding: EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              ShimmerBox(width: 90, height: 10),
              SizedBox(height: 8),
              ShimmerBox(width: 52, height: 22, radius: HelmRadius.chip),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bannière semainier — miroir `SemainierNotificationBanner` web.
class _SemainierBanner extends StatelessWidget {
  const _SemainierBanner({required this.assignment, this.english = false});

  final SemainierAssignment assignment;
  final bool english; // ⭐ piste anglophone

  @override
  Widget build(BuildContext context) {
    final bool current = assignment.isCurrent;
    final String when = english
        ? (current ? 'this week' : 'next week')
        : (current ? 'cette semaine' : 'la semaine prochaine');
    final String status = assignment.status;
    final bool done =
        status == 'SIGNED' || status == 'SUBMITTED' || status == 'VALIDATED';
    return HelmCard(
      borderColor: (current ? HelmPalette.navy700 : HelmPalette.goldSite)
          .withValues(alpha: 0.4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: (current ? HelmPalette.navy700 : HelmPalette.gold500)
                  .withValues(alpha: 0.16),
            ),
            child: Icon(
              Icons.calendar_month,
              size: 20,
              color: current ? HelmPalette.navy700 : HelmPalette.goldText,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${english ? 'You are on weekly duty' : 'Vous êtes le semainier'} $when',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                ),
                if (assignment.weekLabel != null &&
                    assignment.weekLabel!.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 3),
                  Text(
                    assignment.weekLabel!,
                    style: const TextStyle(
                        fontSize: 12, color: HelmPalette.graphite700),
                  ),
                ],
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: done
                  ? HelmPalette.emerald.withValues(alpha: 0.12)
                  : HelmPalette.gold500.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(HelmRadius.chip),
            ),
            child: Text(
              done ? 'Cahier signé' : 'À préparer',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                color: done ? HelmPalette.emeraldDeep : HelmPalette.goldText,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Section « Cours du jour » — sessions réelles du jour (EDT).
class _TodaySection extends StatelessWidget {
  const _TodaySection({required this.loading, required this.entries, this.english = false});

  final bool loading;
  final List<TeacherTimetableEntry> entries;
  final bool english; // ⭐ piste anglophone (UI EN)

  static const List<String> _days = <String>[
    '', 'Lundi', 'Mardi', 'Mercredi', 'Jeudi', 'Vendredi', 'Samedi', 'Dimanche',
  ];
  static const List<String> _daysEn = <String>[
    '', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday',
  ];

  @override
  Widget build(BuildContext context) {
    final String day = (english ? _daysEn : _days)[DateTime.now().weekday.clamp(1, 7)];
    return HelmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Icon(Icons.today_outlined,
                  size: 18, color: HelmPalette.navy700),
              const SizedBox(width: 8),
              Text(
                english ? 'Today\'s classes' : 'Cours du jour',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                ),
              ),
              const Spacer(),
              Text(
                day,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: HelmPalette.graphite500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (loading)
            const Column(
              children: <Widget>[
                ShimmerBox(height: 34, radius: HelmRadius.field),
                SizedBox(height: 8),
                ShimmerBox(height: 34, radius: HelmRadius.field),
              ],
            )
          else if (entries.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Text(
                'Aucun cours programmé aujourd\u2019hui',
                style: TextStyle(fontSize: 12.5, color: HelmPalette.graphite500),
              ),
            )
          else
            ...entries.take(6).map(
                  (TeacherTimetableEntry e) => Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: HelmPalette.mist,
                      borderRadius: BorderRadius.circular(HelmRadius.field),
                    ),
                    child: Row(
                      children: <Widget>[
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: HelmPalette.navy700.withValues(alpha: 0.10),
                            borderRadius:
                                BorderRadius.circular(HelmRadius.chip),
                          ),
                          child: Text(
                            e.timeRange,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.navy700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                e.subjectName ?? 'Matière',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: HelmPalette.navy900,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (e.className != null) ...<Widget>[
                                const SizedBox(height: 2),
                                Text(
                                  e.className!,
                                  style: const TextStyle(
                                      fontSize: 10.5,
                                      color: HelmPalette.graphite500),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (e.roomName != null &&
                            e.roomName!.isNotEmpty) ...<Widget>[
                          const SizedBox(width: 8),
                          Icon(Icons.room_outlined,
                              size: 14, color: HelmPalette.graphite500),
                          const SizedBox(width: 3),
                          Flexible(
                            child: Text(
                              e.roomName!,
                              style: const TextStyle(
                                  fontSize: 10.5,
                                  color: HelmPalette.graphite500),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
        ],
      ),
    );
  }
}
