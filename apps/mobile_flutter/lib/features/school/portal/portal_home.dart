import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/auth/role_portal_map.dart';
import '../../../core/auth/school_modules.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Home de portail administratif — réplique de `AdminPortalHome.tsx` (web).
// Bannière d'accueil au dégradé PRIMAIRE de l'école (blue-700→blue-900)
// + grille de cartes d'accès rapide vers les modules du métier.
// Utilisée par le portail Surveillant (/app/surveillant) ; les autres rôles
// ont une home-outil dédiée (pilotage, finance, censeur).
// ═══════════════════════════════════════════════════════════════════════════

class PortalHomeScreen extends ConsumerWidget {
  const PortalHomeScreen({
    super.key,
    required this.modules,
    required this.currentIndex,
    required this.onSelect,
  });

  final List<SchoolModule> modules;
  final int currentIndex;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AuthState auth = ref.watch(authControllerProvider);
    final String userName = auth.user?.fullName ??
        auth.user?.email ??
        roleDisplayLabel(auth.user?.role ?? '');
    final String schoolName =
        auth.tenant?.name ?? 'École';
    final String year = auth.tenant?.academicYearName ?? '';
    // Cartes d'accès rapide : tous les modules du métier sauf la home elle-même
    final List<({int index, SchoolModule module})> cards = <({int index, SchoolModule module})>[
      for (int i = 0; i < modules.length; i++)
        if (i != currentIndex) (index: i, module: modules[i]),
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: <Widget>[
        // ── Bannière d'accueil (miroir du web) ──
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: const LinearGradient(
              colors: <Color>[HelmPalette.navy700, HelmPalette.navy900],
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white.withValues(alpha: 0.2),
                      border: Border.all(
                          color: Colors.white.withValues(alpha: 0.3),
                          width: 2),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      auth.user?.initials ?? 'AH',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('Bienvenue,',
                            style: TextStyle(
                                fontSize: 12,
                                color: Colors.white.withValues(alpha: 0.8))),
                        Text(
                          userName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 18,
                runSpacing: 6,
                children: <Widget>[
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(Icons.business_outlined,
                          size: 14, color: Colors.white.withValues(alpha: 0.9)),
                      const SizedBox(width: 5),
                      Text(schoolName,
                          style: TextStyle(
                              fontSize: 12,
                              color: Colors.white.withValues(alpha: 0.9))),
                    ],
                  ),
                  if (year.isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(Icons.calendar_today_outlined,
                            size: 14, color: Colors.white.withValues(alpha: 0.9)),
                        const SizedBox(width: 5),
                        Text(year,
                            style: TextStyle(
                                fontSize: 12,
                                color: Colors.white.withValues(alpha: 0.9))),
                      ],
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        // ── Cartes d'accès rapide (modules du métier) ──
        Text(
          'ACCÈS RAPIDE',
          style: TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w900,
            color: HelmPalette.graphite500,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 10),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.65,
          children: <Widget>[
            for (final ({int index, SchoolModule module}) c in cards)
              FadeSlideIn(
                child: _PortalCard(
                  module: c.module,
                  onTap: () => onSelect(c.index),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _PortalCard extends StatelessWidget {
  const _PortalCard({required this.module, required this.onTap});

  final SchoolModule module;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.borderLight),
            boxShadow: HelmPalette.cardShadow,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: HelmPalette.navySite.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(module.icon, size: 18, color: HelmPalette.navySite),
              ),
              const Spacer(),
              Text(
                module.label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.graphite900,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 3),
              Row(
                children: <Widget>[
                  Text(
                    'Ouvrir',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.navySite.withValues(alpha: 0.85),
                    ),
                  ),
                  const Spacer(),
                  Icon(Icons.chevron_right,
                      size: 14, color: HelmPalette.graphite500),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
