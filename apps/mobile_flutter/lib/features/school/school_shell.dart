import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/auth/academic_year_controller.dart';
import '../../core/auth/role_portal_map.dart';
import '../../core/auth/school_modules.dart';
import '../../core/auth/user_scope.dart';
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
import 'dashboard/dashboard_screen.dart';
import 'canteen/canteen_screen.dart';
import 'censeur/censeur_screen.dart';
import 'cms/cms_screen.dart';
import 'connect/connect_screen.dart';
import 'discipline/discipline_screen.dart';
import 'federis/federis_screen.dart';
import 'exams/exams_screen.dart';
import 'finance/finance_screen.dart';
import 'hr/hr_screen.dart';
import 'educast/educast_module.dart';
import 'infirmary/infirmary_module.dart';
import 'library/library_module.dart';
import 'module_placeholder.dart';
import 'transport/transport_module.dart';
import 'examreception/examreception_screen.dart';
import 'mypaie/mypaie_screen.dart';
import 'oversight/oversight_screen.dart';
import 'mypresence/mypresence_screen.dart';
import 'portal/portal_home.dart';
import 'shop/shop_screen.dart';
import 'settings/settings_screen.dart';
import 'settings/director_signature_screen.dart';
import 'settings/staff_signature_screen.dart';
import 'pedagogy/pedagogy_screen.dart';
import 'students/students_screen.dart';

/// Shell école — transposé de `PilotageLayout` + `AdminPortalShell` :
/// top bar blanche (école, année, notifications, profil), tiroir complet
/// des modules du rôle, barre inférieure pour les 3 premiers modules.
class SchoolShell extends ConsumerStatefulWidget {
  const SchoolShell({super.key});

  @override
  ConsumerState<SchoolShell> createState() => _SchoolShellState();
}

class _SchoolShellState extends ConsumerState<SchoolShell> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  int _index = 0;

  /// ⭐ 2026-12-21 — Bloc bas du drawer REPLIABLE (retour promoteur : la
  ///    section « Page d’accueil · Mon profil · À propos · Paramètres ·
  ///    Donner mon avis · Se déconnecter » masquait les modules sur petits
  ///    écrans). Replié par défaut → la liste des modules occupe toute la
  ///    hauteur ; un appui sur « Mon compte » déplie le bloc complet.
  bool _accountMenuOpen = false;

  @override
  void initState() {
    super.initState();
    // ⭐ Périmètre serveur (niveaux/pistes du compte) — sert au BADGE DE
    //    NIVEAU de l'en-tête (« Niveau maternel et primaire », « Niveau
    //    secondaire »…) et au verrouillage de la piste. Silencieux.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(userScopeProvider.notifier).refresh();
      // ⭐ Année scolaire — résolution globale (miroir AcademicYearContext
      //    web) : sélection automatique de l'année active du tenant, persis-
      //    tance et header x-academic-year-id injecté sur toutes les requêtes
      //    → les données des modules se chargent (retour promoteur).
      ref.read(academicYearProvider.notifier).resolve();
    });
  }

  /// ⭐ Sélecteur d'année scolaire — réplique mobile du sélecteur d'en-tête
  ///    web (AcademicYearSelector) : liste des années du tenant, année
  ///    active cochée, sélection → rechargement des données du module via
  ///    la clé de génération du corps.
  Future<void> _showYearPicker(
      BuildContext context, AcademicYearState ys) async {
    final AcademicYearController ctrl =
        ref.read(academicYearProvider.notifier);
    List<AcademicYearOption> years = ys.years;
    if (years.isEmpty) {
      // Liste jamais chargée (année adoptée par sel) → fetch dédié.
      await ctrl.resolve(force: true);
      years = ref.read(academicYearProvider).years;
    }
    if (!context.mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (BuildContext sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const Padding(
              padding: EdgeInsets.fromLTRB(18, 16, 18, 6),
              child: Text(
                'Année scolaire',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 6),
              child: Text(
                'Sélectionnez l\u2019année scolaire à consulter.',
                style: TextStyle(
                  fontSize: 12,
                  color: HelmPalette.graphite500.withValues(alpha: 0.9),
                ),
              ),
            ),
            if (years.isEmpty)
              const Padding(
                padding: EdgeInsets.all(18),
                child: Text(
                  'Aucune année scolaire n\u2019est configurée pour cet établissement.',
                  style: TextStyle(
                    fontSize: 13,
                    color: HelmPalette.graphite500,
                  ),
                ),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(bottom: 8),
                  itemCount: years.length,
                  itemBuilder: (BuildContext c, int i) {
                    final AcademicYearOption y = years[i];
                    final bool current = y.id == ys.yearId;
                    return ListTile(
                      dense: true,
                      leading: Icon(
                        current
                            ? Icons.check_circle
                            : Icons.radio_button_off,
                        size: 20,
                        color: current
                            ? HelmPalette.emeraldDeep
                            : HelmPalette.graphite500,
                      ),
                      title: Text(
                        y.name.isEmpty ? y.id : y.name,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight:
                              current ? FontWeight.w800 : FontWeight.w600,
                          color: current
                              ? HelmPalette.navy900
                              : HelmPalette.graphite700,
                        ),
                      ),
                      trailing: y.isActive
                          ? Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: HelmPalette.emeraldDeep
                                    .withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Text(
                                'Active',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: HelmPalette.emeraldDeep,
                                ),
                              ),
                            )
                          : null,
                      onTap: () {
                        Navigator.of(sheetCtx).pop();
                        ctrl.setYear(y.id, y.name);
                      },
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Chips d'en-tête du périmètre : niveau (« Niveau maternel et primaire »,
  /// « Niveau secondaire »…) + piste mono (« Piste anglophone »…).
  /// Comptes transverses (promoteur, plateforme) : aucune chip — ils voient
  /// tout et basculent dans les sélecteurs des modules.
  /// ⭐ 2026-12-09 (double casquette promoteur) — ceinture de sécurité : même
  ///    si le scope serveur renvoyait encore un sous-ensemble (cache 2 min,
  ///    rôle raboté en cours de propagation), le badge de niveau n'est JAMAIS
  ///    affiché pour un promoteur : il n'a aucune restriction de niveau
  ///    scolaire, même porteur d'un poste de directeur.
  List<Widget> _scopeBadges(UserScope? scope, String role) {
    final String r = role.trim().toUpperCase();
    final bool isPromoteur =
        kPromoteurRoles.any((String p) => r.startsWith(p));
    final String? levelLabel = isPromoteur ? null : scope?.levelBadgeLabel;
    final String? trackLabel = scope?.trackBadgeLabel;
    final List<String> labels = <String>[
      if (levelLabel != null) levelLabel,
      if (trackLabel != null) trackLabel,
    ];
    return labels
        .map((String label) => Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                decoration: BoxDecoration(
                  color: HelmPalette.navy700.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: HelmPalette.navy700.withValues(alpha: 0.18),
                  ),
                ),
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.navy700,
                  ),
                ),
              ),
            ))
        .toList();
  }

  Future<void> _confirmLogout() async {
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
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

  @override
  Widget build(BuildContext context) {
    final AuthState auth = ref.watch(authControllerProvider);
    final TenantModel? tenant = auth.tenant;
    final String role = auth.user?.role ?? '';
    // ⭐ 2026-12-17 — le filtre `secondary` est ENFIN branché (avant :
    //    modulesForRole(role) sans l'argument → défaut true → les modules
    //    secondaryOnly (Espace Directeur, Vie Scolaire…) s'affichaient dès
    //    que la liste les contenait, même pour une école SANS secondaire).
    //    La source est le bootstrap (tenant.school.educationLevels), même
    //    règle que le web (AdminPortalShell.secondaryEnabled).
    final bool secondaryEnabled =
        ref.watch(userScopeProvider)?.schoolHasSecondary ?? true;
    final List<SchoolModule> modules = modulesForRole(role, secondary: secondaryEnabled);
    final Color accent = portalAccentForRole(role);
    final TenantBranding? branding = ref.watch(tenantBrandingProvider);
    // ⭐ 2026-12-13 — IDENTITÉ PAR NIVEAU (Paramètres > Identité) : un compte
    //    restreint au secondaire voit le nom/logo du secondaire ; maternelle/
    //    primaire et comptes transverses voient l'identité de l'établissement.
    final EffectiveSchoolIdentity schoolIdentity =
        ref.watch(effectiveSchoolIdentityProvider);
    final String? logoUrl = schoolIdentity.logoUrl ?? branding?.logoUrl;
    // ⭐ Année scolaire — chip d'en-tête alimentée par le CONTEXTE GLOBAL
    //    (année active résolue), repli sur l'année enrichie du tenant.
    final AcademicYearState yearState = ref.watch(academicYearProvider);
    final String? year = (yearState.yearName?.isNotEmpty ?? false)
        ? yearState.yearName
        : tenant?.academicYearName;

    final int selected = _index.clamp(0, modules.length - 1);
    final double topInset = MediaQuery.of(context).padding.top;

    // ⭐ 2026-12-13 — Version Windows installable : shell sidebar desktop
    //    (branding marine, sélecteur animé or, hover souris, sidebar
    //    rétractable Ctrl+B) dès que la fenêtre est assez large — le mobile
    //    et les fenêtres étroites gardent la NavigationBar d'origine.
    if (isDesktopWindow(context)) {
      return HelmDesktopScaffold(
        items: modules
            .map((SchoolModule m) =>
                HelmSidebarItem(label: m.label, icon: m.icon))
            .toList(),
        selectedIndex: selected,
        onSelect: (int i) => setState(() => _index = i),
        content: AnimatedSwitcher(
          duration: HelmMotion.normal,
          switchInCurve: HelmMotion.entrance,
          transitionBuilder: HelmMotion.switcherTransition,
          child: KeyedSubtree(
            key: ValueKey<String>(modules[selected].route),
            child: modules[selected].route == '/app/surveillant'
                ? PortalHomeScreen(
                    modules: modules,
                    currentIndex: selected,
                    onSelect: (int i) => setState(() => _index = i),
                  )
                : _moduleBody(modules[selected]),
          ),
        ),
        brandTitle: tenant?.name.isNotEmpty == true
            ? tenant!.name
            : (ref.watch(tenantBrandingProvider)?.name ?? 'Academia Helm'),
        yearBadge: year,
        roleLabel: roleDisplayLabel(role),
        headerBadges: _scopeBadges(ref.watch(userScopeProvider), role),
        logoUrl: logoUrl,
        accent: accent,
        userInitials: auth.user?.initials ?? 'AH',
        onOpenProfile: () => showProfileSheet(context),
        onLogout: _confirmLogout,
      );
    }

    return Scaffold(
      key: _scaffoldKey,
      drawer: _buildDrawer(modules, role, accent, logoUrl),
      backgroundColor: HelmPalette.cloud,
      appBar: PreferredSize(
        preferredSize: Size.fromHeight(64 + topInset),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: const Color(0xFF0F172A).withValues(alpha: 0.05),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          padding: EdgeInsets.only(top: topInset),
          child: SizedBox(
              height: 64,
              child: Row(
                children: <Widget>[
                  IconButton(
                    onPressed: () => _scaffoldKey.currentState?.openDrawer(),
                    icon: const Icon(Icons.menu, size: 22),
                    color: HelmPalette.navy900,
                  ),
                  // ⭐ 2026-12-13 (retour promoteur) — UN SEUL logo dans
                  //    l'application : le logo de l'ÉCOLE tenante. L'écusson
                  //    Academia Helm ne doit plus apparaître au sein de l'app
                  //    (il reste réservé au splash, au portail public et au
                  //    back-office plateforme). Résolution via
                  //    /tenants/:id/logo (tenantId passé) — plus d'icône
                  //    générique quand la liste publique n'a pas de logoUrl.
                  SchoolLogoAvatar(
                    logoUrl: logoUrl,
                    tenantId: tenant?.id ?? branding?.slug,
                    size: 36,
                    radius: 10,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        Text(
                          schoolIdentity.name.isNotEmpty == true
                              ? schoolIdentity.name
                              : (tenant?.name.isNotEmpty == true
                                  ? tenant!.name
                                  : (branding?.name ?? 'Academia Helm')),
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.navy900,
                            height: 1.1,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        // ⭐ 2026-12-12 — ANTI-CHEVAUCHEMENT (retour promoteur :
                        //    « des chevauchements de sections et de cartes ») :
                        //    la ligne de métadonnées de l'en-tête (année +
                        //    badges de niveau + rôle) déborde sur les petits
                        //    écrans.
                        //    ⭐ 2026-12-16 (retour promoteur : « le poste
                        //    secrétaire comptable chevauche le champ niveau
                        //    actif du module Examens ») — le Wrap passait sur
                        //    DEUX lignes dès que année + badge de niveau +
                        //    rôle coexistaient : la 2e ligne sortait du
                        //    SizedBox(height: 64) fixe et peignait PAR-DESSUS
                        //    le contenu du module (bandeau « Niveau actif »).
                        //    désormais : ligne UNIQUE scrollable horizontale
                        //    — le header ne déborde plus JAMAIS, quel que
                        //    soit le rôle ou le module affiché.
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: <Widget>[
                            if (year != null && year.isNotEmpty)
                              // ⭐ CHIP ANNÉE SCOLAIRE INTERACTIVE — miroir du
                              //    sélecteur d'année d'en-tête web
                              //    (AcademicYearSelector) : tap → feuille de
                              //    sélection, changement → rechargement des
                              //    données du module (clé de génération).
                              GestureDetector(
                                onTap: () => _showYearPicker(context, yearState),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 1.5),
                                  decoration: BoxDecoration(
                                    color: HelmPalette.gold500.withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      Text(
                                        year,
                                        style: const TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF9A6E00),
                                        ),
                                      ),
                                      const SizedBox(width: 3),
                                      const Icon(
                                        Icons.keyboard_arrow_down,
                                        size: 12,
                                        color: Color(0xFF9A6E00),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            // ⭐ BADGE DE NIVEAU DU PÉRIMÈTRE (exigence promoteur)
                            //    — « Niveau maternel et primaire », « Niveau
                            //    secondaire »… masqué pour un compte transverse.
                            if (year != null && year.isNotEmpty)
                              const SizedBox(width: 6),
                            ..._scopeBadges(ref.watch(userScopeProvider), role),
                            Text(
                              roleDisplayLabel(role),
                              style: TextStyle(
                                fontSize: 10.5,
                                color: HelmPalette.graphite500.withValues(alpha: 0.9),
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const NotificationBell(
                    iconColor: HelmPalette.graphite700,
                  ),
                  const SizedBox(width: 6),
                  // ⭐ 2026-12-12 — AVATAR UTILISATEUR (parité web) : la PHOTO
                  //    réelle (users.avatarUrl) s'affiche quand l'utilisateur
                  //    en a déposé une ; sinon repli sur les initiales.
                  GestureDetector(
                    onTap: () => showProfileSheet(context),
                    child: Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: _UserAvatar(
                        photoUrl: auth.user?.avatarUrl,
                        initials: auth.user?.initials ?? 'AH',
                        accent: accent,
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
                // ⭐ La clé inclut la GÉNÉRATION de l'année scolaire : un
                //    changement d'année re-crée l'écran du module →
                //    rechargement complet des données (miroir
                //    invalidateQueriesForYearChange du web).
                key: ValueKey<String>(
                    '${modules[selected].route}#${yearState.generation}'),
                child: modules[selected].route == '/app/surveillant'
                    ? PortalHomeScreen(
                        modules: modules,
                        currentIndex: selected,
                        onSelect: (int i) => setState(() => _index = i),
                      )
                    : _moduleBody(modules[selected]),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        height: 66,
        selectedIndex: selected >= 3 ? 3 : selected,
        backgroundColor: Colors.white,
        indicatorColor: accent.withValues(alpha: 0.14),
        onDestinationSelected: (int i) {
          if (i == 3) {
            _scaffoldKey.currentState?.openDrawer();
          } else {
            setState(() => _index = i);
          }
        },
        destinations: <Widget>[
          ...modules.take(3).map((SchoolModule m) => NavigationDestination(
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
    );
  }

  /// Aiguillage des modules portés — le reste garde son espace réservé
  /// (calendrier de portage module par module).
  Widget _moduleBody(SchoolModule m) {
    switch (m.route) {
      case '/app':
      case '/app/director':
      case '/app/secretaire':
      case '/app/secretaire-comptable':
        return const SchoolPilotageDashboard();
      case '/app/comptable':
        return const FinanceModuleScreen(initialTab: 'dashboard');
      case '/app/students':
        return const StudentsModuleScreen();
      case '/app/pedagogy':
        return const PedagogyModuleScreen();
      case '/app/discipline':
        return const DisciplineModuleScreen();
      case '/app/communication':
        return const ConnectModuleScreen();
      case '/app/federis':
        return const FederisModuleScreen();
      case '/app/cms':
        return const CmsModuleScreen();
      case '/app/settings':
        return const SettingsModuleScreen();
      // ⭐ 2026-12-18 (retour promoteur) — le « Paramètres » du portail
      //    directeur n'est PAS le paramétrage de l'application (réservé au
      //    promoteur) : c'est le module MA SIGNATURE (parité web
      //    /app/director/settings), récupérée pour bulletins et documents.
      case '/app/director/settings':
        return const DirectorSignatureModuleScreen();
      // ⭐ Parité web 2026-12-08 — modules Paramètres « Ma signature » des
      //    portails métier (/app/<portail>/settings côté web).
      case '/app/secretaire/settings':
        return const StaffSignatureModuleScreen(
          roleLabel: 'de secrétaire',
          applicationHint: 'sur les documents administratifs du secrétariat',
        );
      case '/app/secretaire-comptable/settings':
        return const StaffSignatureModuleScreen(
          roleLabel: 'de secrétaire-comptable',
          applicationHint:
              'sur les reçus de paiement et les reçus d\'achat Academia Shop',
        );
      case '/app/comptable/settings':
        return const StaffSignatureModuleScreen(
          roleLabel: 'de comptable',
          applicationHint:
              'sur les reçus de paiement et les reçus d\'achat Academia Shop',
        );
      case '/app/surveillant/settings':
        return const StaffSignatureModuleScreen(
          roleLabel: 'de surveillant',
          applicationHint: 'sur les documents officiels de la surveillance',
        );
      case '/app/censeur/settings':
        return const StaffSignatureModuleScreen(
          roleLabel: 'de censeur',
          applicationHint:
              'sur les documents officiels de la surveillance pédagogique',
        );
      case '/app/censeur':
        return const CenseurModuleScreen();
      case '/app/canteen':
        return const CanteenModuleScreen();
      case '/app/shop':
        return const ShopModuleScreen();
      case '/app/exams':
        return const ExamsModuleScreen();
      case '/app/finance':
        return const FinanceModuleScreen();
      case '/app/finance/payments':
        return const FinanceModuleScreen(initialTab: 'payments');
      case '/app/director/oversight':
        return const OversightModuleScreen();
      case '/app/exam-reception':
        return const ExamReceptionModuleScreen();
      case '/app/my-presence':
        return const MyPresenceModuleScreen();
      case '/app/my-paie':
        return const MyPayslipsModuleScreen();
      case '/app/library':
        return const LibraryModuleScreen();
      case '/app/transport':
        return const TransportModuleScreen();
      case '/app/educast':
        return const EduCastModuleScreen();
      case '/app/infirmary':
        return const InfirmaryModuleScreen();
      case '/app/hr':
        return const HrModuleScreen();
      default:
        return ModulePlaceholder(module: m);
    }
  }

  String _shortLabel(String label) {
    switch (label) {
      case 'Tableau de pilotage':
      case 'Tableau de bord':
        return 'Accueil';
      case 'Élèves & Scolarité':
        return 'Élèves';
      case 'Finances & Économat':
        return 'Finances';
      case 'Examens, Notes & Bulletins':
        return 'Examens';
      case 'Personnel, RH & Paie':
        return 'RH & Paie';
      case 'Organisation Pédagogique':
        return 'Pédagogie';
      case 'Helm Connect':
        return 'Connect';
      case 'Espace Censeur':
        return 'Censeur';
      default:
        if (label.length > 12) return '${label.substring(0, 11)}…';
        return label;
    }
  }

  /// ⭐ 2026-12-12 — TIRET GROUPÉ (parité web PilotageSidebar) :
  ///   • en-tête = logo de l'ÉCOLE (plus le logo Academia Helm) ;
  ///   • « Modules principaux » puis « Modules supplémentaires » (Cantine,
  ///     Academia Shop) dans DEUX sections séparées avec titres ;
  ///   • en bas, à part : Page d'accueil · Mon profil · Paramètres ·
  ///     Donner mon avis · Se déconnecter — comme la sidebar web.
  Widget _buildDrawer(
      List<SchoolModule> modules, String role, Color accent, String? logoUrl) {
    final AuthState auth = ref.read(authControllerProvider);
    final TenantModel? tenant = auth.tenant;
    final TenantBranding? branding = ref.watch(tenantBrandingProvider);
    // ⭐ 2026-12-13 — identité par niveau (voir build) : nom affiché du tiroir.
    final EffectiveSchoolIdentity schoolIdentity =
        ref.watch(effectiveSchoolIdentityProvider);
    final String schoolName = schoolIdentity.name.isNotEmpty == true
        ? schoolIdentity.name
        : (tenant?.name.isNotEmpty == true
            ? tenant!.name
            : (branding?.name ?? 'Academia Helm'));
    // Paramètres = entrée dédiée du bloc bas (comme le web), exclue des groupes.
    final int settingsIndex =
        modules.indexWhere((SchoolModule m) => m.route.endsWith('/settings'));
    final List<(int, SchoolModule)> mainEntries = <(int, SchoolModule)>[];
    final List<(int, SchoolModule)> supplEntries = <(int, SchoolModule)>[];
    for (int i = 0; i < modules.length; i++) {
      final SchoolModule m = modules[i];
      if (i == settingsIndex) continue;
      (m.isSupplementary ? supplEntries : mainEntries).add((i, m));
    }

    Widget drawerItem((int, SchoolModule) entry) {
      final (int i, SchoolModule m) = entry;
      final bool active = i == _index;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Material(
          color: active
              ? accent.withValues(alpha: 0.10)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () {
              setState(() => _index = i);
              Navigator.of(context).pop();
            },
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border(
                  left: BorderSide(
                    color: active ? accent : Colors.transparent,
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
                    color: active ? accent : HelmPalette.graphite500,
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
                  if (i != _index)
                    const Icon(Icons.chevron_right,
                        size: 15, color: HelmPalette.borderInput),
                ],
              ),
            ),
          ),
        ),
      );
    }

    Widget sectionTitle(String label) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 16, 4),
        child: Text(
          label.toUpperCase(),
          style: const TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.1,
            color: HelmPalette.graphite500,
          ),
        ),
      );
    }

    return Drawer(
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(right: Radius.circular(20)),
      ),
      child: SafeArea(
        child: Column(
          children: <Widget>[
            // ── En-tête : LOGO DE L'ÉCOLE (retour direction — plus le logo
            //    Academia Family/Helm) + nom de l'école + rôle ──
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
              decoration: const BoxDecoration(
                gradient: HelmPalette.brandGradient,
                borderRadius: BorderRadius.only(
                  bottomRight: Radius.circular(20),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    width: 52,
                    height: 52,
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(
                        color: HelmPalette.goldSite.withValues(alpha: 0.55),
                        width: 1.4,
                      ),
                    ),
                    child: SchoolLogoAvatar(
                      logoUrl: logoUrl,
                      tenantId: tenant?.id ?? branding?.slug,
                      size: 44,
                      radius: 9,
                    ),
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
                  const SizedBox(height: 4),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                          color: HelmPalette.goldSite.withValues(alpha: 0.5)),
                    ),
                    child: Text(
                      roleDisplayLabel(role),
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
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: <Widget>[
                  // ── Section 1 — Modules principaux ──
                  sectionTitle('Modules principaux'),
                  ...mainEntries.map(drawerItem),
                  // ── Section 2 — Modules supplémentaires ──
                  if (supplEntries.isNotEmpty) ...<Widget>[
                    sectionTitle('Modules supplémentaires'),
                    ...supplEntries.map(drawerItem),
                  ],
                ],
              ),
            ),
            const Divider(height: 1),
            // ── Bloc bas — À PART, REPLIABLE (comme la sidebar web) ──
            // ⭐ 2026-12-21 — REPLIER/DÉPLIER : le bloc complet (Page d'accueil,
            //    Mon profil, À propos, double casquette, Paramètres, Donner
            //    mon avis, Se déconnecter) est replié par défaut derrière
            //    « Mon compte » afin que la liste des modules reste
            //    entièrement visible sur tous les écrans.
            InkWell(
              onTap: () => setState(() => _accountMenuOpen = !_accountMenuOpen),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Row(
                  children: <Widget>[
                    const Icon(Icons.manage_accounts_outlined,
                        size: 20, color: HelmPalette.graphite700),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        'Mon compte',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: _accountMenuOpen
                              ? HelmPalette.navy900
                              : HelmPalette.graphite700,
                        ),
                      ),
                    ),
                    Icon(
                      _accountMenuOpen
                          ? Icons.keyboard_arrow_down
                          : Icons.keyboard_arrow_up,
                      size: 20,
                      color: HelmPalette.graphite500,
                    ),
                  ],
                ),
              ),
            ),
            if (_accountMenuOpen) ...<Widget>[
              // ⭐ 2026-12-12 — PAGE D'ACCUEIL : depuis l'application,
              //    l'utilisateur peut toujours revenir à la vitrine d'accueil
              //    puis REVENIR dans son espace (session conservée).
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
            // ⭐ DOUBLE CASQUETTE (parité web PortalSwitchButton target="TEACHER"
            //    dans AdminPortalShell) — secrétaire / comptable / secrétaire
            //    comptable qui enseignent aussi : bascule sans déconnexion.
            //    Visible UNIQUEMENT pour les comptes éligibles.
            PortalSwitchTile(
              target: 'TEACHER',
              onSwitched: () => goHomeForCurrentPortal(context, ref),
            ),
            if (settingsIndex >= 0)
              ListTile(
                leading: Icon(
                  modules[settingsIndex].icon,
                  size: 20,
                  color: _index == settingsIndex
                      ? HelmPalette.goldSite
                      : HelmPalette.graphite700,
                ),
                title: Text(
                  'Paramètres',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight:
                        _index == settingsIndex ? FontWeight.w800 : FontWeight.w600,
                    color: _index == settingsIndex
                        ? HelmPalette.navy900
                        : HelmPalette.graphite700,
                  ),
                ),
                onTap: () {
                  setState(() => _index = settingsIndex);
                  Navigator.of(context).pop();
                },
              ),
            // ⭐ 2026-12-12 — DONNER MON AVIS (parité web InAppReviewModal) :
            //    en tout dernier avant la déconnexion, style or.
            ListTile(
              leading: const Icon(Icons.star_rounded, size: 20),
              iconColor: HelmPalette.goldText,
              title: const Text('Donner mon avis',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.goldText)),
              subtitle: const Text('Partagez votre expérience',
                  style: TextStyle(
                      fontSize: 10, color: HelmPalette.goldText)),
              onTap: () {
                Navigator.of(context).pop();
                _showReviewDialog(context);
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
            ], // fin if (_accountMenuOpen)
          ],
        ),
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // « Donner mon avis » — parité web InAppReviewModal
  // POST /api/public/reviews {authorName, authorRole, schoolName, city,
  // rating, comment, tenantId} → auto-approuvé, visible sur la landing.
  // ═════════════════════════════════════════════════════════════════════════

  void _snack(BuildContext context, String message, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message,
            style: const TextStyle(fontSize: 12.5)),
        backgroundColor: error
            ? HelmPalette.crimson600
            : HelmPalette.emeraldDeep,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  Future<void> _showReviewDialog(BuildContext context) async {
    final AuthState auth = ref.read(authControllerProvider);
    final TenantModel? tenant = ref.read(authControllerProvider).tenant;
    final TenantBranding? branding = ref.read(tenantBrandingProvider);
    final TextEditingController commentCtrl = TextEditingController();
    int rating = 5;
    bool sending = false;

    await showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setD) =>
            AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: HelmPalette.gold500.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.star_rounded,
                    size: 20, color: HelmPalette.goldText),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text('Donner mon avis',
                    style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900)),
              ),
            ],
          ),
          content: SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text('Votre note',
                    style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite700)),
                const SizedBox(height: 6),
                Row(
                  children: <Widget>[
                    for (int i = 1; i <= 5; i++)
                      InkWell(
                        onTap: () => setD(() => rating = i),
                        child: Icon(
                          i <= rating
                              ? Icons.star_rounded
                              : Icons.star_outline_rounded,
                          size: 30,
                          color: HelmPalette.goldSite,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: commentCtrl,
                  maxLines: 4,
                  decoration: InputDecoration(
                    hintText:
                        'Partagez votre expérience avec Academia Helm…',
                    hintStyle: const TextStyle(
                        fontSize: 11.5, color: HelmPalette.borderInput),
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: const EdgeInsets.all(12),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide:
                          BorderSide(color: HelmPalette.borderLight),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide:
                          BorderSide(color: HelmPalette.borderLight),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Avis soumis au nom de ${auth.user?.fullName ?? '—'}'
                  '${branding?.name != null ? ' — ${branding!.name}' : ''}.',
                  style: const TextStyle(
                      fontSize: 10, color: HelmPalette.graphite500),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Annuler'),
            ),
            TextButton(
              onPressed: sending
                  ? null
                  : () async {
                      if (commentCtrl.text.trim().isEmpty) return;
                      setD(() => sending = true);
                      try {
                        final Dio dio =
                            ref.read(apiClientProvider).dio;
                        await dio.post<dynamic>('/public/reviews',
                            data: <String, dynamic>{
                              'authorName': auth.user?.fullName ?? 'Utilisateur',
                              'authorRole': roleDisplayLabel(
                                  auth.user?.role ?? ''),
                              'schoolName':
                                  branding?.name ?? tenant?.name ?? 'École',
                              if ((branding?.city ?? '').isNotEmpty)
                                'city': branding!.city,
                              'rating': rating,
                              'comment': commentCtrl.text.trim(),
                              if (tenant?.id?.isNotEmpty ?? false)
                                'tenantId': tenant!.id,
                            });
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        _snack(context,
                            'Merci ! Votre avis a été soumis et sera publié après validation.');
                      } catch (_) {
                        if (ctx.mounted) {
                          Navigator.of(ctx).pop();
                        }
                        _snack(context,
                            'Impossible de soumettre l\u2019avis — réessayez plus tard.',
                            error: true);
                      }
                    },
              child: const Text('Soumettre',
                  style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navy700)),
            ),
          ],
        ),
      ),
    );
  }
}

/// ⭐ 2026-12-12 — AVATAR UTILISATEUR (parité web) : affiche la PHOTO de
/// profil (users.avatarUrl) quand elle existe, sinon les initiales sur la
/// couleur d'accent du portail. Utilisé dans l'en-tête de la coque école.
class _UserAvatar extends StatelessWidget {
  const _UserAvatar({
    required this.photoUrl,
    required this.initials,
    required this.accent,
  });

  final String? photoUrl;
  final String initials;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final String? url = (photoUrl != null && photoUrl!.isNotEmpty)
        ? photoUrl
        : null;
    if (url != null) {
      return ClipOval(
        child: Container(
          width: 34,
          height: 34,
          color: accent.withValues(alpha: 0.15),
          child: Image.network(
            url,
            width: 34,
            height: 34,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => _initials(),
            loadingBuilder: (BuildContext c, Widget child, ImageChunkEvent? p) =>
                p == null ? child : _initials(),
          ),
        ),
      );
    }
    return _initials();
  }

  Widget _initials() => Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            colors: <Color>[accent, accent.withValues(alpha: 0.75)],
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          initials,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w800,
          ),
        ),
      );
}
