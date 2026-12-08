import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/auth/role_portal_map.dart';
import '../../core/auth/school_modules.dart';
import '../../core/models/models.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import 'module_placeholder.dart';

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
    final List<SchoolModule> modules = modulesForRole(role);
    final Color accent = portalAccentForRole(role);
    final String? logoUrl = ref.watch(tenantBrandingProvider)?.logoUrl;
    final String? year = tenant?.academicYearName;

    final int selected = _index.clamp(0, modules.length - 1);
    final double topInset = MediaQuery.of(context).padding.top;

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
                  SchoolLogoAvatar(logoUrl: logoUrl, size: 36, radius: 10),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        Text(
                          tenant?.name.isNotEmpty == true
                              ? tenant!.name
                              : (ref.watch(tenantBrandingProvider)?.name ??
                                  'Academia Helm'),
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
                        Row(
                          children: <Widget>[
                            if (year != null && year.isNotEmpty) ...<Widget>[
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: HelmPalette.gold500.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  year,
                                  style: const TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF9A6E00),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                            Text(
                              roleDisplayLabel(role),
                              style: TextStyle(
                                fontSize: 10.5,
                                color: HelmPalette.graphite500.withValues(alpha: 0.9),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text(
                            'Les notifications arrivent avec le module Helm Connect.'),
                      ));
                    },
                    icon: Stack(
                      alignment: Alignment.topRight,
                      children: <Widget>[
                        const Icon(Icons.notifications_outlined, size: 21),
                        Container(
                          width: 7,
                          height: 7,
                          decoration: const BoxDecoration(
                            color: HelmPalette.crimson500,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ),
                    color: HelmPalette.graphite700,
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
                          gradient: LinearGradient(
                            colors: <Color>[accent, accent.withValues(alpha: 0.75)],
                          ),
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
      body: selected == 0
          ? SchoolDashboard(modules: modules, accent: accent)
          : ModulePlaceholder(module: modules[selected]),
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

  Widget _buildDrawer(
      List<SchoolModule> modules, String role, Color accent, String? logoUrl) {
    return Drawer(
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(right: Radius.circular(20)),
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
                  bottomRight: Radius.circular(20),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const HelmLogo(size: 40),
                  const SizedBox(height: 12),
                  Text(
                    ref.watch(tenantBrandingProvider)?.name ??
                        ref.read(authControllerProvider).tenant?.name ??
                        'Academia Helm',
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
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: modules.length,
                itemBuilder: (BuildContext context, int i) {
                  final SchoolModule m = modules[i];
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
                                color: active
                                    ? accent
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
                              if (i != _index)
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
            ListTile(
              leading: const Icon(Icons.person_outline, size: 20),
              iconColor: HelmPalette.graphite700,
              title: const Text('Mon profil',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              onTap: () {},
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

/// Tableau de bord d'accueil du shell école — salutation + accès rapide
/// aux modules du rôle (vitrine avant le portage de PilotageDashboardV2).
class SchoolDashboard extends ConsumerWidget {
  const SchoolDashboard({super.key, required this.modules, required this.accent});

  final List<SchoolModule> modules;
  final Color accent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AuthState auth = ref.watch(authControllerProvider);
    final String firstName = (auth.user?.firstName ?? '').trim();
    final String? year = auth.tenant?.academicYearName;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      firstName.isEmpty
                          ? 'Bonjour'
                          : 'Bonjour, $firstName',
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Tableau de bord ${roleDisplayLabel(auth.user?.role ?? '')}',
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
          if (year != null && year.isNotEmpty) ...<Widget>[
            const SizedBox(height: 14),
            HelmCard(
              padding: const EdgeInsets.all(13),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      color: HelmPalette.gold500.withValues(alpha: 0.16),
                    ),
                    child: const Icon(Icons.calendar_month,
                        size: 18, color: Color(0xFF9A6E00)),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          'Année académique active',
                          style: TextStyle(
                            fontSize: 11,
                            color: HelmPalette.graphite500,
                          ),
                        ),
                        Text(
                          year,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: HelmPalette.navy900,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 18),
          Row(
            children: <Widget>[
              Container(width: 3, height: 15, color: accent),
              const SizedBox(width: 8),
              const Text(
                'Accès rapide aux modules',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 1.45,
            ),
            itemCount: modules.length,
            itemBuilder: (BuildContext context, int i) {
              final SchoolModule m = modules[i];
              return _QuickModuleCard(
                module: m,
                accent: accent,
                onTap: () {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(
                        '« ${m.label} » sera activé au fil du portage module par module.'),
                  ));
                },
              );
            },
          ),
        ],
      ),
    );
  }
}

class _QuickModuleCard extends StatelessWidget {
  const _QuickModuleCard({
    required this.module,
    required this.accent,
    required this.onTap,
  });

  final SchoolModule module;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Ink(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.10)),
            boxShadow: HelmPalette.cardShadow,
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(9),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: <Color>[accent.withValues(alpha: 0.16), accent.withValues(alpha: 0.07)],
                    ),
                  ),
                  child: Icon(module.icon, size: 17, color: accent),
                ),
                const SizedBox(height: 8),
                Text(
                  module.label,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: HelmPalette.navy900,
                    height: 1.15,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
