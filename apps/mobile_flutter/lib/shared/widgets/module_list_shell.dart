import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/auth/role_portal_map.dart';
import '../../core/models/models.dart';
import '../../core/theme/helm_palette.dart';
import 'offline_banner.dart';
import 'helm_widgets.dart';

/// Shell « liste de modules » — utilisé par les portails Enseignant,
/// Parent et Plateforme pendant le portage module par module.
/// Chaque module conserve son label web exact et son icône.
class ModuleListShell extends ConsumerWidget {
  const ModuleListShell({
    super.key,
    required this.portalTitle,
    required this.subtitle,
    required this.modules,
    required this.accent,
    this.showOfflineBanner = false,
  });

  final String portalTitle;
  final String subtitle;
  final List<SimpleModule> modules;
  final Color accent;

  /// ⭐ Parité shells 2026-12-09 : les shells école / parent / enseignant
  /// affichent le bandeau hors-ligne ; le back-office plateforme l'avait
  /// manquant. Opt-in pour ne pas impacter les autres usages du shell.
  final bool showOfflineBanner;

  Future<void> _logout(BuildContext context, WidgetRef ref) async {
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Se déconnecter ?', style: TextStyle(fontSize: 17)),
        content:
            const Text('Votre session locale sera purgée de cet appareil.',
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
    if (yes == true) {
      await ref.read(authControllerProvider.notifier).logout();
      if (context.mounted) context.go('/portal');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AuthState auth = ref.watch(authControllerProvider);
    final TenantModel? tenant = auth.tenant;
    final double topInset = MediaQuery.of(context).padding.top;

    // ⭐ 2026-12-13 — BARRE D'ÉTAT SYSTÈME : header navySite sombre derrière
    //    la barre d'état du téléphone → icônes CLAIRES obligatoires (sinon
    //    invisibles), même pattern que promoteur_screen.dart.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Scaffold(
      backgroundColor: HelmPalette.cloud,
      appBar: PreferredSize(
        preferredSize: Size.fromHeight(60 + topInset),
        child: Container(
          color: HelmPalette.navySite,
          padding: EdgeInsets.only(top: topInset),
          child: SizedBox(
            height: 60,
              child: Row(
                children: <Widget>[
                  const SizedBox(width: 14),
                  const HelmLogo(size: 34),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        Text(
                          portalTitle,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          tenant?.name.isNotEmpty == true
                              ? tenant!.name
                              : subtitle,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.6),
                            fontSize: 10.5,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => _logout(context, ref),
                    tooltip: 'Déconnexion',
                    icon: const Icon(Icons.logout, size: 19),
                    color: Colors.white.withValues(alpha: 0.85),
                  ),
                ],
              ),
          ),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (showOfflineBanner) ...<Widget>[
              const OfflineBanner(),
              const SizedBox(height: 12),
            ],
            Row(
              children: <Widget>[
                Container(
                  width: 40,
                  height: 40,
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
                      fontSize: 13,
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
                        auth.user?.fullName ?? '',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy900,
                        ),
                      ),
                      Text(
                        roleDisplayLabel(auth.user?.role ?? ''),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: HelmPalette.graphite500.withValues(alpha: 0.95),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: <Widget>[
                Container(width: 3, height: 15, color: accent),
                const SizedBox(width: 8),
                const Text(
                  'Vos modules',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ...modules.map((SimpleModule m) => Padding(
                  padding: const EdgeInsets.only(bottom: 9),
                  child: FadeSlideIn(
                    child: HelmCard(
                      padding: const EdgeInsets.all(13),
                      onTap: () {
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                          content: Text(
                              '« ${m.label} » sera activé au fil du portage module par module.'),
                        ));
                      },
                      child: Row(
                        children: <Widget>[
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(10),
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: <Color>[
                                  accent.withValues(alpha: 0.16),
                                  accent.withValues(alpha: 0.07),
                                ],
                              ),
                            ),
                            child: Icon(m.icon, size: 18, color: accent),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              m.label,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: HelmPalette.navy900,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: HelmPalette.gold500.withValues(alpha: 0.13),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                  color: HelmPalette.gold500.withValues(alpha: 0.3)),
                            ),
                            child: const Text(
                              'À venir',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF9A6E00),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )),
          ],
        ),
      ),
      ),
    );
  }
}

/// Module simplifié pour les shells listés.
class SimpleModule {
  const SimpleModule(this.label, this.icon);
  final String label;
  final IconData icon;
}
