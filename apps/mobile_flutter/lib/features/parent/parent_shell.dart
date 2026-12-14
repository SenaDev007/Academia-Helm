import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/academic_year_controller.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/auth/user_scope.dart';
import '../../core/api/api_exception.dart';
import '../../core/desktop/desktop_platform.dart';
import '../../core/theme/helm_motion.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/notifications/notification_center.dart';
import '../../shared/profile/profile_sheet.dart';
import '../../shared/about/about_sheet.dart';
import '../../shared/widgets/helm_desktop_scaffold.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'parent_dashboard_screen.dart';
import 'parent_children_screen.dart';
import 'parent_timetable_screen.dart';
import 'parent_tasks_screen.dart';
import 'parent_cahier_screen.dart';
import 'parent_attendance_screen.dart';
import 'parent_payments_screen.dart';
import 'parent_results_screen.dart';
import 'parent_documents_screen.dart';
import 'parent_repository.dart';
import 'parent_state.dart';
import '../school/connect/connect_screen.dart';
import '../../shared/widgets/offline_banner.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Shell du Portail Parent — transposé du `ParentLayout` web (/app/parent)
// avec la mécanique du SchoolShell mobile :
//   top bar navy (logo, école, cloche notifications, avatar initiales)
//   drawer des 10 modules (labels identiques au web) + profil + déconnexion
//   barre inférieure : 3 premiers modules + « Plus » (ouvre le tiroir)
//   accent émeraude comme le portail parent web.
// Charge les enfants au démarrage (GET /parent/children) et les partage via
// [childrenProvider] — le sélecteur d'enfant vit dans tous les écrans.
// ═══════════════════════════════════════════════════════════════════════════

class _ParentModule {
  final String label;
  final IconData icon;
  final String route;

  const _ParentModule(this.label, this.icon, this.route);
}

const List<_ParentModule> _kModules = <_ParentModule>[
  _ParentModule('Tableau de bord', Icons.dashboard, '/app/parent'),
  _ParentModule('Mes Enfants', Icons.groups, '/app/parent/children'),
  _ParentModule('Emploi du Temps', Icons.calendar_month, '/app/parent/timetable'),
  _ParentModule('Travaux & Suivi', Icons.content_paste, '/app/parent/tasks'),
  _ParentModule('Cahier journal', Icons.menu_book, '/app/parent/cahier-journal'),
  _ParentModule('Présences', Icons.event_available, '/app/parent/attendance'),
  _ParentModule('Paiements', Icons.credit_card, '/app/parent/payments'),
  _ParentModule('Notes et Bulletins', Icons.description_outlined, '/app/parent/results'),
  _ParentModule('Messages', Icons.chat_bubble_outline, '/app/parent/messages'),
  _ParentModule('Documents', Icons.folder_outlined, '/app/parent/documents'),
];

class ParentShell extends ConsumerStatefulWidget {
  const ParentShell({super.key});

  @override
  ConsumerState<ParentShell> createState() => _ParentShellState();
}

class _ParentShellState extends ConsumerState<ParentShell> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  int _index = 0;
  bool _loadingChildren = true;
  String _loadError = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadChildren());
  }

  Future<void> _loadChildren() async {
    // ⭐ Année scolaire — résolution GLOBALE avant tout appel (miroir
    //    AcademicYearContext web). Sans elle, « Année académique introu-
    //    vable » : le login PARENT ne renvoie pas l'année dans le tenant.
    final AcademicYearState ys =
        await ref.read(academicYearProvider.notifier).ensureResolved();
    final String yearId = ys.yearId ?? ref.read(parentAcademicYearIdProvider) ?? '';
    if (yearId.isEmpty) {
      if (!mounted) return;
      setState(() {
        _loadingChildren = false;
        _loadError = "Année académique introuvable pour cet établissement. "
            "Reconnectez-vous pour la récupérer.";
      });
      return;
    }
    setState(() {
      _loadingChildren = true;
      _loadError = '';
    });
    try {
      final List<ParentChild> list = await ParentRepository(
        ref.read(apiClientProvider).dio,
      ).children(yearId);
      final List<Map<String, dynamic>> raw = list
          .map((ParentChild c) => <String, dynamic>{
                'id': c.id,
                'firstName': c.firstName,
                'lastName': c.lastName,
                'gender': c.gender,
                'matricule': c.matricule,
                'dateOfBirth': c.dateOfBirth,
                'photoUrl': c.photoUrl,
                'classId': c.classId,
                'className': c.className,
                'academicClassId': c.academicClassId,
                'academicClassName': c.academicClassName,
                'levelName': c.levelName,
                'levelCode': c.levelCode,
                'enrollmentStatus': c.enrollmentStatus,
                'relationship': c.relationship,
                'isPrimary': c.isPrimary,
                'teacher': c.teacher,
                // ⭐ 2026-12-14 — BUG parité : ces deux champs étaient parsés
                //    par ParentChild (parent_repository.dart) mais PERDUS ici →
                //    `bilingualEnabled` toujours false dans les 5 écrans
                //    parents (filtre de piste FR/EN des Notes/Bulletins — dont
                //    l'onglet Examens nationaux — jamais affiché) et le
                //    titulaire de la piste anglophone absent du dashboard.
                'teacherEn': c.teacherEn,
                'bilingualEnabled': c.bilingualEnabled,
                'account': c.account,
              })
          .toList();
      if (!mounted) return;
      ref.read(childrenProvider.notifier).state = raw;
      ref.read(selectedChildIndexProvider.notifier).state =
          raw.isEmpty ? null : 0;
      setState(() => _loadingChildren = false);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingChildren = false;
        _loadError = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingChildren = false;
        _loadError = 'Impossible de charger vos enfants. Vérifiez votre connexion.';
      });
    }
  }

  Future<void> _confirmLogout() async {
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(HelmRadius.dialog),
        ),
        title: const Text('Se déconnecter ?', style: TextStyle(fontSize: 17)),
        content: const Text(
          'Votre session locale sera purgée de cet appareil.',
          style: TextStyle(fontSize: 13),
        ),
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

  Widget _moduleBody(_ParentModule m) {
    switch (m.route) {
      case '/app/parent':
        return ParentDashboardScreen(
          onOpenChildren: () => setState(() => _index = 1),
        );
      case '/app/parent/children':
        return const ParentChildrenScreen();
      case '/app/parent/timetable':
        return const ParentTimetableScreen();
      case '/app/parent/tasks':
        return const ParentTasksScreen();
      case '/app/parent/cahier-journal':
        return const ParentCahierScreen();
      case '/app/parent/attendance':
        return const ParentAttendanceScreen();
      case '/app/parent/payments':
        return const ParentPaymentsScreen();
      case '/app/parent/results':
        return const ParentResultsScreen();
      case '/app/parent/messages':
        return const ConnectModuleScreen();
      case '/app/parent/documents':
        return const ParentDocumentsScreen();
      default:
        return const SizedBox.shrink();
    }
  }

  @override
  Widget build(BuildContext context) {
    final AuthState auth = ref.watch(authControllerProvider);
    // ⭐ 2026-12-13 — IDENTITÉ PAR NIVEAU (Paramètres > Identité) : un parent
    //    dont les enfants sont uniquement au secondaire voit le nom du
    //    secondaire ; maternelle/primaire et comptes transverses voient
    //    l'identité de l'établissement (résolu serveur, même règle web).
    final String schoolName = ref
            .watch(effectiveSchoolIdentityProvider)
            .name
            .isNotEmpty ==
        true
        ? ref.watch(effectiveSchoolIdentityProvider).name
        : (ref.watch(tenantBrandingProvider)?.name ??
            auth.tenant?.name ??
            'Academia Helm');
    // ⭐ Année scolaire — chip d'en-tête alimentée par le CONTEXTE GLOBAL
    //    (année active résolue), repli sur l'année enrichie du tenant.
    final AcademicYearState yearState = ref.watch(academicYearProvider);
    final String? year = (yearState.yearName?.isNotEmpty ?? false)
        ? yearState.yearName
        : auth.tenant?.academicYearName;
    // ⭐ 2026-12-13 (retour promoteur) — UN SEUL logo dans l'app : celui de
    //    l'école de l'enfant (identité par niveau, sinon branding tenant ou
    //    endpoint public /tenants/:id/logo).
    final String? logoUrl = ref.watch(effectiveSchoolIdentityProvider).logoUrl ??
        ref.watch(tenantBrandingProvider)?.logoUrl;
    final String? tenantId = auth.tenant?.id;
    final double topInset = MediaQuery.of(context).padding.top;
    final _ParentModule selected = _kModules[_index];

    // ⭐ 2026-12-13 — Version Windows installable : shell sidebar desktop
    //    pour le portail Parent (une fois les enfants chargés) — même
    //    logo unique que le mobile (identité par niveau → branding tenant).
    //    Mobile, écrans de chargement et d'erreur : intouchés
    //    (AnnotatedRegion du header navy conservé, pas de barre d'état
    //    sur desktop).
    if (!_loadingChildren && _loadError.isEmpty && isDesktopWindow(context)) {
      return HelmDesktopScaffold(
        items: _kModules
            .map((_ParentModule m) =>
                HelmSidebarItem(label: m.label, icon: m.icon))
            .toList(),
        selectedIndex: _index,
        onSelect: (int i) => setState(() => _index = i),
        content: AnimatedSwitcher(
          duration: HelmMotion.normal,
          switchInCurve: HelmMotion.entrance,
          transitionBuilder: HelmMotion.switcherTransition,
          child: KeyedSubtree(
            key: ValueKey<String>(selected.route),
            child: _moduleBody(selected),
          ),
        ),
        brandTitle: schoolName,
        yearBadge: year,
        roleLabel: 'Parent',
        logoUrl: logoUrl,
        accent: HelmPalette.goldSite,
        userInitials: auth.user?.initials ?? 'P',
        onOpenProfile: () => showProfileSheet(context),
        onLogout: _confirmLogout,
      );
    }

    // ⭐ 2026-12-13 — BARRE D'ÉTAT SYSTÈME : header parent = dégradé navy
    //    (navyLegacy → navySite) derrière la barre d'état du téléphone.
    //    Icônes CLAIRES obligatoires (sinon invisibles sur fond navy), même
    //    pattern que promoteur_screen.dart / teacher_shell.dart. Le tiroir
    //    blanc reprend des icônes sombres pendant son ouverture.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Scaffold(
      key: _scaffoldKey,
      backgroundColor: HelmPalette.cloud,
      // Tiroir blanc → icônes de barre d'état SOMBRES le temps qu'il
      // couvre l'écran (sinon on inverserait le bug tiroir ouvert).
      drawer: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light.copyWith(
          statusBarColor: Colors.transparent,
        ),
        child: _buildDrawer(schoolName, auth, logoUrl, tenantId),
      ),
      appBar: PreferredSize(
        preferredSize: Size.fromHeight(64 + topInset),
        child: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[HelmPalette.navyLegacy, HelmPalette.navySite],
            ),
          ),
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
                // ⭐ 2026-12-13 — logo de l'école uniquement (plus d'écusson
                //    Academia Helm au sein de l'app).
                SchoolLogoAvatar(
                  logoUrl: logoUrl,
                  tenantId: tenantId,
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
                        schoolName,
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
                          if (year != null && year.isNotEmpty) ...<Widget>[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.12),
                                borderRadius:
                                    BorderRadius.circular(HelmRadius.chip),
                                border: Border.all(
                                  color:
                                      HelmPalette.goldSite.withValues(alpha: 0.5),
                                ),
                              ),
                              child: Text(
                                year,
                                style: const TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                  color: HelmPalette.goldSite,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          Text(
                            'Portail Parent',
                            style: TextStyle(
                              fontSize: 10.5,
                              color: Colors.white.withValues(alpha: 0.7),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const NotificationBell(
                  badgeOnDark: true,
                  iconColor: Colors.white,
                ),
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
                        color: Colors.white.withValues(alpha: 0.16),
                        border: Border.all(
                          color: HelmPalette.goldSite.withValues(alpha: 0.7),
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        auth.user?.initials ?? 'P',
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
            child: _loadingChildren
                ? const HelmLoaderScreen(
                    message: 'Chargement de vos enfants…',
                    detail: 'Portail Parent',
                  )
                : _loadError.isNotEmpty
                    ? SafeArea(
                        child: ListView(
                          padding: const EdgeInsets.all(16),
                          children: <Widget>[
                            const SizedBox(height: 24),
                            ErrorPanel(message: _loadError, onRetry: _loadChildren),
                          ],
                        ),
                      )
                    : AnimatedSwitcher(
                        duration: HelmMotion.normal,
                        switchInCurve: HelmMotion.entrance,
                        transitionBuilder: HelmMotion.switcherTransition,
                        child: KeyedSubtree(
                          key: ValueKey<String>(selected.route),
                          child: _moduleBody(selected),
                        ),
                      ),
          ),
        ],
      ),
      bottomNavigationBar: _loadingChildren || _loadError.isNotEmpty
          ? null
          : NavigationBar(
              height: 66,
              selectedIndex: _index >= 3 ? 3 : _index,
              backgroundColor: Colors.white,
              indicatorColor: HelmPalette.emerald.withValues(alpha: 0.14),
              onDestinationSelected: (int i) {
                if (i == 3) {
                  _scaffoldKey.currentState?.openDrawer();
                } else {
                  setState(() => _index = i);
                }
              },
              destinations: <Widget>[
                ..._kModules.take(3).map((_ParentModule m) => NavigationDestination(
                      icon: Icon(m.icon, size: 21),
                      selectedIcon: Icon(m.icon, size: 21),
                      label: _shortLabel(m.label),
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

  String _shortLabel(String label) {
    switch (label) {
      case 'Tableau de bord':
        return 'Accueil';
      case 'Emploi du Temps':
        return 'Emploi';
      case 'Travaux & Suivi':
        return 'Travaux';
      case 'Notes et Bulletins':
        return 'Notes';
      default:
        if (label.length > 14) return '${label.substring(0, 13)}…';
        return label;
    }
  }

  Widget _buildDrawer(
      String schoolName, AuthState auth, String? logoUrl, String? tenantId) {
    final String parentName = auth.user?.fullName ?? 'Parent';
    return Drawer(
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(
          right: Radius.circular(HelmRadius.sheet),
        ),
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
                  // ⭐ 2026-12-13 — logo de l'école uniquement (drawer).
                  SchoolLogoAvatar(
                    logoUrl: logoUrl,
                    tenantId: tenantId,
                    size: 40,
                    radius: 12,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    schoolName,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: <Widget>[
                      Container(
                        width: 34,
                        height: 34,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white.withValues(alpha: 0.15),
                          border: Border.all(
                            color: HelmPalette.goldSite.withValues(alpha: 0.6),
                          ),
                        ),
                        child: Text(
                          auth.user?.initials ?? 'P',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              parentName,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const Text(
                              'Parent / Tuteur',
                              style: TextStyle(
                                color: HelmPalette.goldSite,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: _kModules.length,
                itemBuilder: (BuildContext context, int i) {
                  final _ParentModule m = _kModules[i];
                  final bool active = i == _index;
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Material(
                      color: active
                          ? HelmPalette.emerald.withValues(alpha: 0.10)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(HelmRadius.field),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(HelmRadius.field),
                        onTap: () {
                          setState(() => _index = i);
                          Navigator.of(context).pop();
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius:
                                BorderRadius.circular(HelmRadius.field),
                            border: Border(
                              left: BorderSide(
                                color: active
                                    ? HelmPalette.emerald
                                    : Colors.transparent,
                                width: 3,
                              ),
                            ),
                          ),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 11),
                          child: Row(
                            children: <Widget>[
                              Icon(
                                m.icon,
                                size: 19,
                                color: active
                                    ? HelmPalette.emeraldDeep
                                    : HelmPalette.graphite500,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  m.label,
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
