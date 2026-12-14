import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/academic_year_controller.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/auth/role_portal_map.dart';
import '../../core/auth/user_scope.dart';
import '../../core/auth/year_helpers.dart';
import '../../core/desktop/desktop_platform.dart';
import '../../core/models/models.dart';
import '../../core/theme/helm_motion.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/notifications/notification_center.dart';
import '../../shared/profile/profile_sheet.dart';
import '../../shared/about/about_sheet.dart';
import '../../shared/widgets/helm_desktop_scaffold.dart';
import '../../shared/widgets/helm_widgets.dart';
import '../../shared/widgets/offline_banner.dart';
import '../../shared/widgets/portal_switch.dart';
import '../school/connect/connect_screen.dart';
import '../school/educast/educast_module.dart';
import '../school/mypaie/mypaie_screen.dart';
import '../school/mypresence/mypresence_screen.dart';
import '../school/settings/teacher_signature_screen.dart';
import 'teacher_dashboard_screen.dart';
import 'teacher_examprep_screen.dart';
import 'teacher_exams_screen.dart';
import 'teacher_pedagogy_screen.dart';
import 'teacher_planning_screen.dart';
import '../../core/i18n/helm_l10n.dart';
import 'teacher_repository.dart';
import 'teacher_tasks_screen.dart';
import 'teacher_timetable_screen.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Portail Enseignant — shell complet, transposé de `layout.tsx` web
// (TEACHER_MODULES, 12 modules) :
//   top bar navy (HelmLogo + école + cloche notifications + avatar → tiroir),
//   tiroir 12 modules + « Mon profil » + « Se déconnecter », bascule d'écrans
//   via AnimatedSwitcher, NavigationBar 3 modules + « Plus ».
// Accent : HelmPalette.navy700.
// ⭐ lot 221 — « Planification annuelle » masquée pour un enseignant du seul
//    Secondaire (miroir useSecondaryOnlyUser : rôle SECOND + classes assignées).
// ═══════════════════════════════════════════════════════════════════════════

class TeacherModule {
  final String id;
  final String label;
  final String desc;
  final IconData icon;

  /// ⭐ 2026-12-14 (parité piste anglophone web) — libellé anglais du module
  ///    (miroir `labelEn` de TEACHER_MODULES, layout.tsx web) : un enseignant
  ///    mono-piste EN voit TOUTE la sidebar en anglais (règle useL web).
  final String labelEn;

  const TeacherModule({
    required this.id,
    required this.label,
    required this.desc,
    required this.icon,
    this.labelEn = '',
  });

  String labelFor(bool english) =>
      english && labelEn.isNotEmpty ? labelEn : label;
}

/// Les 12 modules du web — labels et descriptions EXACTS (`TEACHER_MODULES`).
const List<TeacherModule> kTeacherModules = <TeacherModule>[
  TeacherModule(
      id: 'dashboard',
      label: 'Dashboard',
      labelEn: 'Dashboard',
            desc: 'Cours du jour, classes assignées',
      icon: Icons.dashboard_outlined),
  TeacherModule(
      id: 'presence',
      label: 'Présence & Absences',
      labelEn: 'Attendance & Absences',
            desc: 'Pointer ma présence, heures sup, congés et absences',
      icon: Icons.event_available_outlined),
  TeacherModule(
      id: 'paie',
      label: 'Ma Paie',
      labelEn: 'My Payroll',
            desc: 'Mes fiches de paie et états de paiement — téléchargement PDF',
      icon: Icons.account_balance_wallet_outlined),
  TeacherModule(
      id: 'timetable',
      label: 'Emploi du Temps',
      labelEn: 'Timetable',
            desc: 'Mon emploi du temps',
      icon: Icons.calendar_month_outlined),
  TeacherModule(
      id: 'annual-planning',
      label: 'Planification annuelle',
      labelEn: 'Annual Planning',
            desc: 'Planification pédagogique officielle (CI à CM2 + Maternelle)',
      icon: Icons.list_alt_outlined),
  TeacherModule(
      id: 'pedagogy',
      label: 'Espace Pédagogique',
      labelEn: 'Pedagogical Space',
            desc: 'Cahier journal, fiches, registre d\u2019appel, cahier de texte, devoirs',
      icon: Icons.menu_book_outlined),
  TeacherModule(
      id: 'tasks',
      label: 'Travaux & Suivi',
      labelEn: 'Assignments & Follow-up',
            desc: 'Tâches assignées et suivi',
      icon: Icons.fact_check_outlined),
  TeacherModule(
      id: 'exam-preparation',
      label: 'Préparation d\u2019examen',
      labelEn: 'Exam Preparation',
            desc: 'Épreuves d\u2019évaluation : signal, préparation, validation et envoi au secrétariat',
      icon: Icons.history_edu_outlined),
  TeacherModule(
      id: 'exams',
      label: 'Examens & Notes',
      labelEn: 'Exams & Grades',
            desc: 'Mes évaluations et saisie de notes',
      icon: Icons.edit_note_outlined),
  TeacherModule(
      id: 'educast',
      label: 'EduCast',
      labelEn: 'EduCast',
            desc: 'Vidéos et contenus pédagogiques',
      icon: Icons.videocam_outlined),
  TeacherModule(
      id: 'communication',
      label: 'Helm Connect',
      labelEn: 'Helm Connect',
            desc: 'Communiquez. Collaborez. Restez connectés.',
      icon: Icons.chat_bubble_outline),
  TeacherModule(
      id: 'parametres',
      label: 'Paramètres',
      labelEn: 'Settings',
            desc: 'Ma signature numérique — enregistrée et injectée automatiquement dans les bulletins',
      icon: Icons.settings_outlined),
];

/// Rôles transverses — voient tout quel que soit le niveau (miroir web).
const Set<String> _kGlobalAccessRoles = <String>{
  'PROMOTER',
  'PROMOTEUR',
  'PLATFORM_OWNER',
  'PLATFORM_SUPER_ADMIN',
  'PLATFORM_ADMIN',
  'SUPER_ADMIN',
  'SCHOOL_OWNER',
  'SCHOOL_ADMIN',
  'SUPER_DIRECTOR',
  'DIRECTOR_GENERAL',
  'DIRECTEUR_GENERAL',
};

class TeacherShell extends ConsumerStatefulWidget {
  const TeacherShell({super.key});

  @override
  ConsumerState<TeacherShell> createState() => _TeacherShellState();
}

class _TeacherShellState extends ConsumerState<TeacherShell> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  String _moduleId = 'dashboard';

  /// ⭐ 2026-12-14 (parité piste anglophone web) — UI en ANGLAIS pour un
  ///    compte mono-piste EN (locale='en' du bootstrap, règle I18nContext
  ///    web) : modules, drawer et en-têtes affichés en anglais.
  bool get _isEn => ref.watch(helmIsEnglishProvider);

  /// Périmètre niveau résolu de façon async (classes assignées du profil
  /// Teacher) — null tant que non résolu : la Planification reste visible.
  bool _classesAllSecondary = false;

  /// ⭐ FIX « enseignant primaire affiché maternel » (retour direction
  ///    2026-12-12) : le badge de niveau de l'en-tête est déduit des CLASSES
  ///    ASSIGNÉES (schoolLevelCode/Name de /pedagogy-space/my-classes),
  ///    comme `useSecondaryOnlyUser` côté web — le scope serveur
  ///    (Teacher.schoolLevelId, souvent périmé ou absent) ne fait PAS foi
  ///    pour un enseignant : c'est son affectation réelle qui compte.
  String? _classesLevelBadge;
  TeacherRepository? _repo;

  @override
  void initState() {
    super.initState();
    // ⭐ Périmètre serveur (niveaux/pistes) — BADGE de niveau de l'en-tête
    //    (« Niveau maternel et primaire », « Niveau secondaire »…) + piste.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(userScopeProvider.notifier).refresh();
      // ⭐ Année scolaire — résolution globale (miroir AcademicYearContext
      //    web) : sélection automatique de l'année active + header global.
      ref.read(academicYearProvider.notifier).resolve();
    });
    // ⭐ lot 221 — résolution « enseignant du seul Secondaire » (masquage
    //    de la Planification annuelle, miroir useSecondaryOnlyUser).
    _resolveSecondaryOnly();
  }

  /// Chips d'en-tête du périmètre (fond navy → style clair adapté).
  List<Widget> _scopeBadges(UserScope? scope) {
    // ⭐ Le niveau RÉEL (classes assignées) prime sur le scope serveur.
    final String? levelLabel = _classesLevelBadge ?? scope?.levelBadgeLabel;
    final String? trackLabel = scope?.trackBadgeLabel;
    final List<String> labels = <String>[if (levelLabel != null) levelLabel, if (trackLabel != null) trackLabel];
    return labels
        .map((String label) => Padding(
              padding: const EdgeInsets.only(left: 6),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(HelmRadius.chip),
                ),
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
            ))
        .toList();
  }

  bool get _isSecondaryOnly {
    final AuthState auth = ref.read(authControllerProvider);
    final String role = (auth.user?.role ?? '').toUpperCase();
    if (_kGlobalAccessRoles.contains(role)) return false;
    // Rôle explicite « secondaire » (ex. TEACHER_SECONDARY).
    if (RegExp('SECOND|COLLEGE|LYCEE', caseSensitive: false).hasMatch(role)) {
      return true;
    }
    // Sinon : périmètre = SES classes assignées (résolution async en cache).
    return _classesAllSecondary;
  }

  List<TeacherModule> get _visibleModules => kTeacherModules
      .where((TeacherModule m) => !(_isSecondaryOnly && m.id == 'annual-planning'))
      .toList();

  /// Miroir `useSecondaryOnlyUser` (enseignant) : toutes les classes
  /// assignées SECOND ⇒ la Planification annuelle disparaît du portail.
  Future<void> _resolveSecondaryOnly() async {
    final AuthState auth = ref.read(authControllerProvider);
    final UserModel? user = auth.user;
    if (user == null) return;
    // ⭐ Attente de la résolution de l'année (le login TEACHER ne renvoie
    //    pas de tenant → la lecture synchrone tombait sur null).
    final AcademicYearState ys = await ensureAcademicYearFrom(ref);
    final String? yearId = ys.yearId ?? academicYearIdFrom(ref) ?? auth.tenant?.academicYearId;
    if (yearId == null || yearId.isEmpty) return;
    // ⭐ Parité web (`user?.teacherId || user.id`) — profil Teacher prioritaire.
    final String teacherId = user.teacherId ?? user.id;
    try {
      _repo ??= TeacherRepository(ref.read(apiClientProvider).dio);
      final List<TeacherClass> classes = await _repo!.myClasses(
        teacherId: teacherId,
        academicYearId: yearId,
      );
      if (!mounted) return;
      setState(() {
        _classesAllSecondary =
            classes.isNotEmpty && classes.every((TeacherClass c) => c.isSecondary);
        _classesLevelBadge = _deriveLevelBadge(classes);
      });
      if (_classesAllSecondary && _moduleId == 'annual-planning') {
        setState(() => _moduleId = 'dashboard');
      }
    } catch (_) {
      // Silencieux — à défaut, tout reste visible (comportement web).
    }
  }

  /// ⭐ Badge de niveau dérivé des classes assignées — mêmes libellés que
  ///    `UserScope.levelBadgeLabel` (« Niveau Maternelle », « Niveau
  ///    Primaire », combos…) mais basés sur l'affectation RÉELLE.
  String? _deriveLevelBadge(List<TeacherClass> classes) {
    if (classes.isEmpty) return null;
    bool has(bool Function(String) test) => classes
        .any((TeacherClass c) =>
            test('${c.schoolLevelCode ?? ''} ${c.schoolLevelName ?? ''}'.toUpperCase()));
    final bool mat = has((String s) => s.contains('MATERN'));
    final bool pri =
        has((String s) => s.contains('PRIMAIRE') || s.contains('PRIMARY'));
    final bool sec =
        has((String s) => RegExp('SECOND|COLLEGE|LYCEE').hasMatch(s));
    if (mat && pri && !sec) return 'Niveau Maternel & Primaire';
    if (mat && !pri && !sec) return 'Niveau Maternelle';
    if (!mat && pri && !sec) return 'Niveau Primaire';
    if (!mat && !pri && sec) return 'Niveau Secondaire';
    if (pri && sec && !mat) return 'Niveau Primaire & Secondaire';
    if (mat && sec && !pri) return 'Niveau Maternel & Secondaire';
    return null; // périmètre complet → pas de badge (parité UserScope)
  }

  Future<void> _confirmLogout() async {
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(HelmRadius.dialog)),
        title: const Text('Se déconnecter ?', style: TextStyle(fontSize: 17)),
        content: const Text('Votre session locale sera purgée de cet appareil.',
            style: TextStyle(fontSize: 13)),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Déconnexion',
                style: TextStyle(color: HelmPalette.crimson600)),
          ),
        ],
      ),
    );
    if (yes == true && mounted) {
      await ref.read(authControllerProvider.notifier).logout();
      if (mounted) context.go('/portal');
    }
  }

  Widget _moduleBody(TeacherModule m, void Function(String) openModule) {
    switch (m.id) {
      case 'dashboard':
        return TeacherDashboardScreen(onOpenModule: openModule);
      case 'presence':
        return const MyPresenceModuleScreen();
      case 'paie':
        return const MyPayslipsModuleScreen();
      case 'timetable':
        return const TeacherTimetableScreen();
      case 'annual-planning':
        return const TeacherPlanningScreen();
      case 'pedagogy':
        return const TeacherPedagogyScreen();
      case 'tasks':
        return const TeacherTasksScreen();
      case 'exam-preparation':
        return const TeacherExamPrepScreen();
      case 'exams':
        return const TeacherExamsScreen();
      case 'educast':
        return const EduCastModuleScreen();
      case 'communication':
        return const ConnectModuleScreen();
      case 'parametres':
        // ⭐ FIX 2026-12-14 — signature enseignant : écran dédié sur
        //    /pedagogy-space/teacher-signature (teachers.signatureUrl, miroir
        //    web /app/teacher/parametres LOT 217). L'ancien
        //    StaffSignatureModuleScreen (/hr/my-signature, table staff)
        //    affichait « Aucun dossier personnel (staff) n'est relié à votre
        //    compte » pour TOUS les enseignants — leurs comptes User n'ont
        //    pas de fiche staff.userId. Il reste utilisé par les autres
        //    portails métier (secrétaire, comptable, surveillant, censeur).
        return const TeacherSignatureScreen();
      default:
        return TeacherDashboardScreen(onOpenModule: openModule);
    }
  }

  String _shortLabel(String label) {
    switch (label) {
      case 'Dashboard':
        return 'Accueil';
      case 'Présence & Absences':
        return 'Présence';
      case 'Ma Paie':
        return 'Paie';
      case 'Emploi du Temps':
        return 'EDT';
      default:
        if (label.length > 12) return '${label.substring(0, 11)}…';
        return label;
    }
  }

  @override
  Widget build(BuildContext context) {
    final AuthState auth = ref.watch(authControllerProvider);
    final TenantModel? tenant = auth.tenant;
    // ⭐ Année scolaire — chip d'en-tête alimentée par le CONTEXTE GLOBAL
    //    (année active résolue), repli sur l'année enrichie du tenant.
    final AcademicYearState yearState = ref.watch(academicYearProvider);
    final String? year = (yearState.yearName?.isNotEmpty ?? false)
        ? yearState.yearName
        : tenant?.academicYearName;
    final List<TeacherModule> modules = _visibleModules;
    final int selected =
        modules.indexWhere((TeacherModule m) => m.id == _moduleId).clamp(0, modules.length - 1);
    final TeacherModule active = modules[selected];
    final double topInset = MediaQuery.of(context).padding.top;
    // ⭐ 2026-12-13 — IDENTITÉ PAR NIVEAU (Paramètres > Identité) : un
    //    enseignant dont TOUTES les classes sont au secondaire voit le nom et
    //    le logo du secondaire ; maternelle/primaire et comptes transverses
    //    voient l'identité de l'établissement (résolu serveur, même règle web).
    final EffectiveSchoolIdentity schoolIdentity =
        ref.watch(effectiveSchoolIdentityProvider);

    // ⭐ 2026-12-13 — Version Windows installable : shell sidebar desktop
    //    pour le portail Enseignant (12 modules affichés d'un coup d'œil,
    //    plus de « Plus » caché dans le drawer) — MÊME identité par niveau
    //    que la barre mobile (Paramètres > Identité). Mobile : intouché,
    //    l'AnnotatedRegion du header navy est conservé (pas de barre
    //    d'état sur desktop).
    if (isDesktopWindow(context)) {
      return HelmDesktopScaffold(
        items: modules
            .map((TeacherModule m) =>
                HelmSidebarItem(label: m.labelFor(_isEn), icon: m.icon))
            .toList(),
        selectedIndex: selected,
        onSelect: (int i) => setState(() => _moduleId = modules[i].id),
        content: AnimatedSwitcher(
          duration: HelmMotion.normal,
          switchInCurve: HelmMotion.entrance,
          transitionBuilder: HelmMotion.switcherTransition,
          child: KeyedSubtree(
            key: ValueKey<String>(active.id),
            child: _moduleBody(
              active,
              (String id) => setState(() => _moduleId = id),
            ),
          ),
        ),
        brandTitle: schoolIdentity.name.isNotEmpty == true
            ? schoolIdentity.name
            : (tenant?.name.isNotEmpty == true
                ? tenant!.name
                : (ref.watch(tenantBrandingProvider)?.name ?? 'Academia Helm')),
        yearBadge: year,
        roleLabel: roleDisplayLabel(auth.user?.role ?? ''),
        headerBadges: _scopeBadges(ref.watch(userScopeProvider)),
        logoUrl: schoolIdentity.logoUrl ??
            ref.watch(tenantBrandingProvider)?.logoUrl,
        accent: HelmPalette.navy700,
        userInitials: auth.user?.initials ?? 'AH',
        onOpenProfile: () => showProfileSheet(context),
        onLogout: _confirmLogout,
      );
    }

    // ⭐ 2026-12-13 — BARRE D'ÉTAT SYSTÈME (heure, batterie, réseau, Bluetooth)
    //    : le header enseignant est un dégradé navy sombre
    //    (HelmPalette.brandGradient) qui s'étend derrière la barre d'état du
    //    téléphone. Sans AnnotatedRegion local, le style global (fond clair →
    //    icônes sombres, cf. main.dart) rendait ces icônes INVISIBLES sur le
    //    fond navy — contrairement au portail École (header blanc, icônes
    //    sombres OK) et aux portails Promoteur / Parent qui posent déjà leur
    //    propre overlay. Parité de rendu : icônes CLAIRES sur header sombre,
    //    même pattern que promoteur_screen.dart et portal_screen.dart.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Scaffold(
      key: _scaffoldKey,
      // Tiroir blanc → icônes de barre d'état SOMBRES le temps qu'il
      // couvre l'écran (sinon on inverserait le bug tiroir ouvert).
      drawer: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light.copyWith(
          statusBarColor: Colors.transparent,
        ),
        child: _buildDrawer(modules, auth, tenant),
      ),
      backgroundColor: HelmPalette.cloud,
      appBar: PreferredSize(
        preferredSize: Size.fromHeight(64 + topInset),
        child: Container(
          decoration: const BoxDecoration(gradient: HelmPalette.brandGradient),
          padding: EdgeInsets.only(top: topInset),
          child: SizedBox(
            height: 64,
            child: Row(
              children: <Widget>[
                IconButton(
                  onPressed: () => _scaffoldKey.currentState?.openDrawer(),
                  icon: const Icon(Icons.menu, size: 22),
                  color: Colors.white,
                ),
                // ⭐ 2026-12-12 — LOGO DE L'ÉCOLE dans le header enseignant
                //    (retour direction, parité layout.tsx web : le sidebar
                //    enseignant affiche school.logoUrl, PAS l'écusson
                //    Academia Helm). Repli : endpoint public du logo tenant.
                SchoolLogoAvatar(
                  logoUrl: schoolIdentity.logoUrl ??
                      ref.watch(tenantBrandingProvider)?.logoUrl,
                  tenantId: tenant?.id ?? ref.watch(tenantBrandingProvider)?.slug,
                  size: 34,
                  radius: 10,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Text(
                        active.labelFor(_isEn),
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                          height: 1.1,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              schoolIdentity.name.isNotEmpty == true
                                  ? schoolIdentity.name
                                  : (tenant?.name.isNotEmpty == true
                                      ? tenant!.name
                                      : (ref.watch(tenantBrandingProvider)?.name ??
                                          'Academia Helm')),
                              style: TextStyle(
                                fontSize: 10.5,
                                color: Colors.white.withValues(alpha: 0.75),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (year != null && year.isNotEmpty) ...<Widget>[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(HelmRadius.chip),
                              ),
                              child: Text(
                                year,
                                style: const TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                  color: HelmPalette.gold400,
                                ),
                              ),
                            ),
                          ],
                          // ⭐ BADGE DE NIVEAU + PISTE du périmètre serveur.
                          ..._scopeBadges(ref.watch(userScopeProvider)),
                        ],
                      ),
                    ],
                  ),
                ),
                const NotificationBell(badgeOnDark: true),
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: () => _scaffoldKey.currentState?.openDrawer(),
                  child: Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.4),
                          width: 1.4,
                        ),
                        color: Colors.white.withValues(alpha: 0.14),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        auth.user?.initials ?? 'AH',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      body: Column(
        children: <Widget>[
          // ⭐ Offline-first : bandeau hors-ligne / écritures en attente.
          const OfflineBanner(),
          Expanded(
            child: AnimatedSwitcher(
              duration: HelmMotion.normal,
              switchInCurve: HelmMotion.entrance,
              transitionBuilder: HelmMotion.switcherTransition,
              child: KeyedSubtree(
                key: ValueKey<String>(active.id),
                child: _moduleBody(
                  active,
                  (String id) => setState(() => _moduleId = id),
                ),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        height: 66,
        selectedIndex: selected >= 3 ? 3 : selected,
        backgroundColor: Colors.white,
        indicatorColor: HelmPalette.navy700.withValues(alpha: 0.14),
        onDestinationSelected: (int i) {
          if (i == 3) {
            _scaffoldKey.currentState?.openDrawer();
          } else {
            setState(() => _moduleId = modules[i].id);
          }
        },
        destinations: <Widget>[
          ...modules.take(3).map((TeacherModule m) => NavigationDestination(
                icon: Icon(m.icon, size: 21),
                selectedIcon: Icon(m.icon, size: 21),
                label: _shortLabel(m.labelFor(_isEn)),
              )),
          const NavigationDestination(
            icon: Icon(Icons.apps_outlined, size: 21),
            selectedIcon: Icon(Icons.apps, size: 21),
            label: 'Plus',
          ),
        ],
      ),
      ),
    );
  }

  Widget _buildDrawer(
      List<TeacherModule> modules, AuthState auth, TenantModel? tenant) {
    // ⭐ 2026-12-13 — identité par niveau : nom/logo du tiroir (voir build).
    final EffectiveSchoolIdentity schoolIdentity =
        ref.watch(effectiveSchoolIdentityProvider);
    return Drawer(
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(right: Radius.circular(HelmRadius.sheet)),
      ),
      child: SafeArea(
        child: Column(
          children: <Widget>[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
              decoration: const BoxDecoration(
                gradient: HelmPalette.brandGradient,
                borderRadius: BorderRadius.only(
                  bottomRight: Radius.circular(HelmRadius.sheet),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  // ⭐ 2026-12-12 — LOGO DE L'ÉCOLE dans l'en-tête du tiroir
                  //    enseignant (parité web — même source que le header).
                  SchoolLogoAvatar(
                    logoUrl: schoolIdentity.logoUrl ??
                        ref.watch(tenantBrandingProvider)?.logoUrl,
                    tenantId: tenant?.id ?? ref.watch(tenantBrandingProvider)?.slug,
                    size: 40,
                    radius: 12,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    schoolIdentity.name.isNotEmpty == true
                        ? schoolIdentity.name
                        : (tenant?.name.isNotEmpty == true
                            ? tenant!.name
                            : (ref.watch(tenantBrandingProvider)?.name ??
                                auth.tenant?.name ??
                                'Academia Helm')),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(HelmRadius.chip),
                      border: Border.all(
                          color: HelmPalette.goldSite.withValues(alpha: 0.5)),
                    ),
                    child: Text(
                      roleDisplayLabel(auth.user?.role ?? ''),
                      style: const TextStyle(
                        color: HelmPalette.goldSite,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: modules.length,
                itemBuilder: (BuildContext context, int i) {
                  final TeacherModule m = modules[i];
                  final bool active = m.id == _moduleId;
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Material(
                      color: active
                          ? HelmPalette.navy700.withValues(alpha: 0.10)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(HelmRadius.field),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(HelmRadius.field),
                        onTap: () {
                          setState(() => _moduleId = m.id);
                          Navigator.of(context).pop();
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(HelmRadius.field),
                            border: Border(
                              left: BorderSide(
                                color: active ? HelmPalette.navy700 : Colors.transparent,
                                width: 3,
                              ),
                            ),
                          ),
                          padding:
                              const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                          child: Row(
                            children: <Widget>[
                              Icon(
                                m.icon,
                                size: 19,
                                color: active
                                    ? HelmPalette.navy700
                                    : HelmPalette.graphite500,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  m.labelFor(_isEn),
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: active
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: active
                                        ? HelmPalette.navy900
                                        : HelmPalette.graphite700,
                                  ),
                                ),
                              ),
                              if (!active)
                                const Icon(Icons.chevron_right,
                                    size: 15, color: HelmPalette.borderInput),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const Divider(height: 1),
            // ⭐ 2026-12-12 — PAGE D'ACCUEIL (retour direction) : depuis
            //    l'application, l'utilisateur peut toujours revenir à la
            //    vitrine d'accueil puis REVENIR dans son espace (session
            //    conservée — le routeur laisse /home accessible connecté).
            ListTile(
              leading: const Icon(Icons.home_outlined, size: 20),
              iconColor: HelmPalette.graphite700,
              title: const Text("Page d'accueil",
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              onTap: () {
                Navigator.of(context).pop();
                context.push('/home');
              },
            ),
            ListTile(
              leading: const Icon(Icons.person_outline, size: 20),
              iconColor: HelmPalette.graphite700,
              title: const Text('Mon profil',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              onTap: () {
                Navigator.of(context).pop();
                showProfileSheet(context);
              },
            ),
            // ⭐ 2026-12-14 — À PROPOS : éditeur YEHI OR Tech (logo officiel
            //    + contacts clés du site public) — même feuille sur mobile
            //    et Windows (un seul code).
            ListTile(
              leading: const Icon(Icons.info_outline, size: 20),
              iconColor: HelmPalette.graphite700,
              title: const Text('À propos',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              onTap: () {
                Navigator.of(context).pop();
                showAboutSheet(context);
              },
            ),
            // ⭐ DOUBLE CASQUETTE (parité web PortalSwitchButton target="SCHOOL")
            //    — visible UNIQUEMENT pour les comptes éligibles.
            PortalSwitchTile(
              target: 'SCHOOL',
              onSwitched: () => goHomeForCurrentPortal(context, ref),
            ),
            ListTile(
              leading: const Icon(Icons.logout, size: 20),
              iconColor: HelmPalette.crimson500,
              title: const Text('Se déconnecter',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: HelmPalette.crimson600)),
              onTap: _confirmLogout,
            ),
          ],
        ),
      ),
    );
  }
}
